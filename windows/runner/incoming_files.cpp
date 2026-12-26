#include "incoming_files.h"

#include <flutter/standard_method_codec.h>
#include <flutter_windows.h>

#include <algorithm>
#include <cstddef>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#include <objidl.h>
#include <ole2.h>
#include <shellapi.h>
#include <shlobj.h>
#include <wrl/client.h>

namespace {

using flutter::EncodableList;
using flutter::EncodableMap;
using flutter::EncodableValue;
using Microsoft::WRL::ComPtr;

// The most an attachment may hold; keep in step with maxAttachmentFileBytes.
constexpr uint64_t kMaxFileBytes = 100ull * 1024 * 1024;
// One more than a message takes, so that Dart still says that some are over.
constexpr UINT kMaxCopies = 9;
// How many described files are looked at to find those, since some may fail.
constexpr size_t kMaxLooked = 64;
// The largest file taken as one block of memory rather than as a stream.
constexpr uint64_t kMaxBlockBytes = 16ull * 1024 * 1024;
constexpr ULONG kPiece = 256 * 1024;

FORMATETC Format(CLIPFORMAT format, LONG index, DWORD medium) {
  FORMATETC value = {};
  value.cfFormat = format;
  value.dwAspect = DVASPECT_CONTENT;
  value.lindex = index;
  value.tymed = medium;
  return value;
}

CLIPFORMAT DescriptorFormat() {
  static const UINT format =
      ::RegisterClipboardFormatW(CFSTR_FILEDESCRIPTORW);
  return static_cast<CLIPFORMAT>(format);
}

CLIPFORMAT ContentsFormat() {
  static const UINT format = ::RegisterClipboardFormatW(CFSTR_FILECONTENTS);
  return static_cast<CLIPFORMAT>(format);
}

bool Offers(IDataObject* data, CLIPFORMAT format) {
  FORMATETC value = Format(format, -1, TYMED_HGLOBAL);
  return data->QueryGetData(&value) == S_OK;
}

// Gets |format| as a block of memory; false, with nothing to release, when the
// source answers with anything else.
bool GetBlock(IDataObject* data, CLIPFORMAT format, STGMEDIUM* medium) {
  FORMATETC value = Format(format, -1, TYMED_HGLOBAL);
  if (FAILED(data->GetData(&value, medium))) {
    return false;
  }
  if (medium->tymed != TYMED_HGLOBAL || medium->hGlobal == nullptr) {
    ::ReleaseStgMedium(medium);
    return false;
  }
  return true;
}

std::vector<FILEDESCRIPTORW> ReadDescriptors(IDataObject* data) {
  std::vector<FILEDESCRIPTORW> items;
  STGMEDIUM medium = {};
  if (!GetBlock(data, DescriptorFormat(), &medium)) {
    return items;
  }
  const SIZE_T size = ::GlobalSize(medium.hGlobal);
  const auto* group =
      static_cast<const FILEGROUPDESCRIPTORW*>(::GlobalLock(medium.hGlobal));
  if (group != nullptr) {
    const size_t header = offsetof(FILEGROUPDESCRIPTORW, fgd);
    if (size >= header) {
      const size_t room = (size - header) / sizeof(FILEDESCRIPTORW);
      const size_t count = std::min<size_t>(group->cItems, room);
      items.assign(group->fgd, group->fgd + count);
    }
    ::GlobalUnlock(medium.hGlobal);
  }
  ::ReleaseStgMedium(&medium);
  return items;
}

std::wstring NameOf(const FILEDESCRIPTORW& item) {
  return std::wstring(item.cFileName, ::wcsnlen(item.cFileName, MAX_PATH));
}

// Whether |data| comes with a web address, as what browsers let go of does.
bool OffersLink(IDataObject* data) {
  static const UINT wide = ::RegisterClipboardFormatW(CFSTR_INETURLW);
  static const UINT narrow = ::RegisterClipboardFormatW(CFSTR_INETURLA);
  return Offers(data, static_cast<CLIPFORMAT>(wide)) ||
         Offers(data, static_cast<CLIPFORMAT>(narrow));
}

// Whether a file called |name| is the shortcut a browser makes of a link.
bool IsShortcut(const std::wstring& name) {
  return name.size() >= 4 &&
         ::_wcsicmp(name.c_str() + name.size() - 4, L".url") == 0;
}

bool HasFiles(IDataObject* data) {
  if (data == nullptr) {
    return false;
  }
  if (Offers(data, CF_HDROP)) {
    return true;
  }
  if (!Offers(data, DescriptorFormat())) {
    return false;
  }
  if (!OffersLink(data)) {
    return true;
  }
  // A picture dragged from a browser has an address too, a link only that.
  for (const FILEDESCRIPTORW& item : ReadDescriptors(data)) {
    if (!IsShortcut(NameOf(item))) {
      return true;
    }
  }
  return false;
}

// |text| in UTF-8, or empty when it has no such form: a name on Windows may
// hold half a character.
std::string Utf8(const std::wstring& text) {
  const int length = static_cast<int>(text.size());
  const int needed =
      ::WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text.data(), length,
                            nullptr, 0, nullptr, nullptr);
  if (length == 0 || needed <= 0) {
    return std::string();
  }
  std::string utf8(static_cast<size_t>(needed), '\0');
  ::WideCharToMultiByte(CP_UTF8, WC_ERR_INVALID_CHARS, text.data(), length,
                        utf8.data(), needed, nullptr, nullptr);
  return utf8;
}

void AddRefusal(EncodableList* refused, const char* reason) {
  refused->push_back(EncodableValue(std::string(reason)));
}

// Adds the paths of a CF_HDROP, whatever their length; Dart tells folders
// from files.
bool ReadPaths(IDataObject* data, EncodableList* files,
               EncodableList* refused) {
  STGMEDIUM medium = {};
  if (!GetBlock(data, CF_HDROP, &medium)) {
    return false;
  }
  const HDROP drop = static_cast<HDROP>(medium.hGlobal);
  const UINT count = ::DragQueryFileW(drop, 0xFFFFFFFF, nullptr, 0);
  for (UINT i = 0; i < count; i++) {
    const UINT length = ::DragQueryFileW(drop, i, nullptr, 0);
    std::wstring path(static_cast<size_t>(length) + 1, L'\0');
    const UINT copied = ::DragQueryFileW(drop, i, path.data(), length + 1);
    path.resize(copied);
    std::string text = Utf8(path);
    if (text.empty()) {
      AddRefusal(refused, "unreadable");
      continue;
    }
    files->push_back(EncodableValue(EncodableMap{
        {EncodableValue("path"), EncodableValue(std::move(text))}}));
  }
  ::ReleaseStgMedium(&medium);
  return count > 0;
}

// A new folder of this user's own temporary folder, empty when none could be
// made. DeleteFolder ends it; Dart sweeps those of runs that ended abruptly at
// its start, by this prefix.
std::wstring MakeFolder() {
  wchar_t base[MAX_PATH + 1] = {};
  const DWORD length = ::GetTempPathW(MAX_PATH + 1, base);
  GUID id = {};
  wchar_t name[64] = {};
  if (length == 0 || length > MAX_PATH || FAILED(::CoCreateGuid(&id)) ||
      ::StringFromGUID2(id, name, 64) == 0) {
    return std::wstring();
  }
  std::wstring folder =
      std::wstring(base, length) + L"cw2_incoming_" + std::wstring(name);
  return ::CreateDirectoryW(folder.c_str(), nullptr) ? folder
                                                     : std::wstring();
}

// Deletes a folder made by MakeFolder, which holds files alone.
void DeleteFolder(const std::wstring& folder) {
  if (folder.empty()) {
    return;
  }
  WIN32_FIND_DATAW entry = {};
  const HANDLE search = ::FindFirstFileW((folder + L"\\*").c_str(), &entry);
  if (search != INVALID_HANDLE_VALUE) {
    do {
      if ((entry.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) == 0) {
        ::DeleteFileW((folder + L"\\" + entry.cFileName).c_str());
      }
    } while (::FindNextFileW(search, &entry));
    ::FindClose(search);
  }
  ::RemoveDirectoryW(folder.c_str());
}

enum class Copied { kDone, kTooLarge, kFailed };

bool WritePiece(HANDLE file, const void* bytes, DWORD size) {
  DWORD written = 0;
  return ::WriteFile(file, bytes, size, &written, nullptr) && written == size;
}

Copied CopyStream(IStream* stream, HANDLE file) {
  // Some sources hand the stream over at its end.
  LARGE_INTEGER start = {};
  stream->Seek(start, STREAM_SEEK_SET, nullptr);
  std::vector<BYTE> piece(kPiece);
  uint64_t total = 0;
  while (true) {
    ULONG read = 0;
    const HRESULT hr = stream->Read(piece.data(), kPiece, &read);
    if (FAILED(hr)) {
      return Copied::kFailed;
    }
    if (read == 0) {
      return Copied::kDone;
    }
    total += read;
    if (total > kMaxFileBytes) {
      return Copied::kTooLarge;
    }
    if (!WritePiece(file, piece.data(), read)) {
      return Copied::kFailed;
    }
  }
}

// Writes the contents of the described file |index| to |path|. |declared| is
// its size, or 0 when the source does not know it; |block| allows for a source
// that gives no stream, only all of it in memory.
Copied CopyContents(IDataObject* data, LONG index, uint64_t declared,
                    bool block, const std::wstring& path) {
  FORMATETC format = Format(ContentsFormat(), index, TYMED_ISTREAM);
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) {
    format.tymed = TYMED_HGLOBAL;
    medium = {};
    if (!block || FAILED(data->GetData(&format, &medium))) {
      return Copied::kFailed;
    }
  }
  Copied result = Copied::kFailed;
  const HANDLE file =
      ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW,
                    FILE_ATTRIBUTE_TEMPORARY, nullptr);
  if (file != INVALID_HANDLE_VALUE) {
    if (medium.tymed == TYMED_ISTREAM && medium.pstm != nullptr) {
      result = CopyStream(medium.pstm, file);
    } else if (medium.tymed == TYMED_HGLOBAL && medium.hGlobal != nullptr) {
      // The block may be longer than the file.
      uint64_t size = ::GlobalSize(medium.hGlobal);
      if (declared > 0) {
        size = std::min(size, declared);
      }
      const void* bytes = ::GlobalLock(medium.hGlobal);
      if (size > kMaxFileBytes) {
        result = Copied::kTooLarge;
      } else if (bytes != nullptr &&
                 WritePiece(file, bytes, static_cast<DWORD>(size))) {
        result = Copied::kDone;
      }
      if (bytes != nullptr) {
        ::GlobalUnlock(medium.hGlobal);
      }
    }
    ::CloseHandle(file);
    if (result != Copied::kDone) {
      ::DeleteFileW(path.c_str());
    }
  }
  ::ReleaseStgMedium(&medium);
  return result;
}

// Copies files that exist nowhere yet, as a mail's attachment or a browser's
// image, to a folder of their own, which it returns.
std::wstring ReadDescribed(IDataObject* data, EncodableList* files,
                           EncodableList* refused) {
  std::wstring folder;
  UINT copies = 0;
  const bool from_link = OffersLink(data);
  const std::vector<FILEDESCRIPTORW> items = ReadDescriptors(data);
  for (size_t i = 0; i < items.size() && copies < kMaxCopies; i++) {
    if (i == kMaxLooked) {
      AddRefusal(refused, "unreadable");
      break;
    }
    const FILEDESCRIPTORW& item = items[i];
    const std::wstring name = NameOf(item);
    if (from_link && IsShortcut(name)) {
      AddRefusal(refused, "notAFile");
      continue;
    }
    // What a folder holds is named after it.
    if (((item.dwFlags & FD_ATTRIBUTES) != 0 &&
         (item.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) ||
        name.find(L'\\') != std::wstring::npos) {
      AddRefusal(refused, "folder");
      continue;
    }
    const uint64_t declared =
        (item.dwFlags & FD_FILESIZE) != 0
            ? (static_cast<uint64_t>(item.nFileSizeHigh) << 32) |
                  item.nFileSizeLow
            : 0;
    Copied result = Copied::kTooLarge;
    std::wstring path;
    if (declared <= kMaxFileBytes) {
      if (folder.empty()) {
        folder = MakeFolder();
      }
      path = folder + L"\\" + std::to_wstring(i);
      // A browser's picture comes as a block with no size told, but the
      // browser holds it in memory already.
      const bool block =
          declared > 0 ? declared <= kMaxBlockBytes : from_link;
      result = folder.empty() ? Copied::kFailed
                              : CopyContents(data, static_cast<LONG>(i),
                                             declared, block, path);
    }
    EncodableMap file{
        {EncodableValue("name"), EncodableValue(Utf8(name))}};
    if (result == Copied::kFailed) {
      AddRefusal(refused, "unreadable");
      continue;
    }
    if (result == Copied::kDone) {
      copies++;
      file[EncodableValue("path")] = EncodableValue(Utf8(path));
    } else {
      // Dart refuses it for its size, with the same message as any other.
      // What the source declares may not fit a Dart number.
      file[EncodableValue("size")] =
          EncodableValue(static_cast<int64_t>(kMaxFileBytes + 1));
    }
    files->push_back(EncodableValue(std::move(file)));
  }
  return folder;
}

// The files |data| holds, as Dart reads them. The one reader of a data
// object's files. |folder| is then the caller's to delete, if not empty.
EncodableMap ReadFiles(IDataObject* data, std::wstring* folder) {
  EncodableList files;
  EncodableList refused;
  if (!ReadPaths(data, &files, &refused)) {
    *folder = ReadDescribed(data, &files, &refused);
  }
  if (files.empty() && refused.empty()) {
    AddRefusal(&refused, "notAFile");
  }
  EncodableMap value;
  value[EncodableValue("files")] = EncodableValue(std::move(files));
  value[EncodableValue("refused")] = EncodableValue(std::move(refused));
  return value;
}

}  // namespace

class IncomingFiles::DropTarget final : public IDropTarget {
 public:
  explicit DropTarget(IncomingFiles* owner) : owner_(owner) {}

  // The view is going away; a drop still being read then ends in nothing.
  void Leave() { owner_ = nullptr; }

  HRESULT STDMETHODCALLTYPE QueryInterface(REFIID id, void** object) override {
    if (object == nullptr) {
      return E_POINTER;
    }
    if (IsEqualIID(id, IID_IUnknown) || IsEqualIID(id, IID_IDropTarget)) {
      *object = static_cast<IDropTarget*>(this);
      AddRef();
      return S_OK;
    }
    *object = nullptr;
    return E_NOINTERFACE;
  }

  ULONG STDMETHODCALLTYPE AddRef() override {
    return static_cast<ULONG>(::InterlockedIncrement(&references_));
  }

  ULONG STDMETHODCALLTYPE Release() override {
    const LONG left = ::InterlockedDecrement(&references_);
    if (left == 0) {
      delete this;
    }
    return static_cast<ULONG>(left);
  }

  HRESULT STDMETHODCALLTYPE DragEnter(IDataObject* data, DWORD keys,
                                      POINTL point, DWORD* effect) override {
    has_files_ = HasFiles(data);
    return DragOver(keys, point, effect);
  }

  HRESULT STDMETHODCALLTYPE DragOver(DWORD keys, POINTL point,
                                     DWORD* effect) override {
    if (owner_ != nullptr && has_files_) {
      owner_->Tell("over", owner_->Position(point));
    }
    Answer(effect);
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE DragLeave() override {
    if (owner_ != nullptr && has_files_) {
      owner_->Tell("left", EncodableMap());
    }
    has_files_ = false;
    return S_OK;
  }

  HRESULT STDMETHODCALLTYPE Drop(IDataObject* data, DWORD keys, POINTL point,
                                 DWORD* effect) override {
    if (!Answer(effect)) {
      return DragLeave();
    }
    has_files_ = false;
    const int32_t drop = ++owner_->last_drop_;
    const EncodableValue id(drop);
    EncodableMap dropped = owner_->Position(point);
    dropped[EncodableValue("id")] = id;
    owner_->Tell("dropped", std::move(dropped));
    // Another app may run meanwhile, and the window close: what is used next
    // is looked up again.
    ComPtr<DropTarget> self(this);
    std::wstring folder;
    EncodableMap files = ReadFiles(data, &folder);
    files[EncodableValue("id")] = id;
    if (owner_ == nullptr) {
      DeleteFolder(folder);
      return S_OK;
    }
    if (!folder.empty()) {
      owner_->folders_[drop] = folder;
    }
    owner_->Tell("files", std::move(files));
    return S_OK;
  }

 private:
  ~DropTarget() = default;

  // Says whether a drop now would go in; files are only ever copied.
  bool Answer(DWORD* effect) const {
    const bool takes = owner_ != nullptr && has_files_ && owner_->accepted_ &&
                       (*effect & DROPEFFECT_COPY) != 0;
    *effect = takes ? DROPEFFECT_COPY : DROPEFFECT_NONE;
    return takes;
  }

  IncomingFiles* owner_;
  LONG references_ = 1;
  bool has_files_ = false;
};

IncomingFiles::IncomingFiles(flutter::BinaryMessenger* messenger, HWND view)
    : view_(view) {
  channel_ = std::make_unique<flutter::MethodChannel<EncodableValue>>(
      messenger, "com.verseles.codewalk/v2-incoming-files",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() == "accept") {
      const auto* accepted = std::get_if<bool>(call.arguments());
      accepted_ = accepted != nullptr && *accepted;
      result->Success();
    } else if (call.method_name() == "release") {
      if (const auto* drop = std::get_if<int32_t>(call.arguments())) {
        Release(*drop);
      }
      result->Success();
    } else {
      result->NotImplemented();
    }
  });
  // Drag and drop needs more of COM than main() sets up.
  ole_ready_ = SUCCEEDED(::OleInitialize(nullptr));
  if (ole_ready_) {
    target_ = new DropTarget(this);
    if (FAILED(::RegisterDragDrop(view_, target_))) {
      target_->Release();
      target_ = nullptr;
    }
  }
}

IncomingFiles::~IncomingFiles() {
  if (target_ != nullptr) {
    target_->Leave();
    ::RevokeDragDrop(view_);
    target_->Release();
  }
  channel_->SetMethodCallHandler(nullptr);
  while (!folders_.empty()) {
    Release(folders_.begin()->first);
  }
  if (ole_ready_) {
    ::OleUninitialize();
  }
}

void IncomingFiles::Release(int32_t drop) {
  const auto held = folders_.find(drop);
  if (held != folders_.end()) {
    DeleteFolder(held->second);
    folders_.erase(held);
  }
}

void IncomingFiles::Tell(const char* method, EncodableMap arguments) {
  channel_->InvokeMethod(
      method, std::make_unique<EncodableValue>(std::move(arguments)));
}

EncodableMap IncomingFiles::Position(POINTL point) const {
  POINT at = {point.x, point.y};
  ::ScreenToClient(view_, &at);
  const double scale = ::FlutterDesktopGetDpiForHWND(view_) / 96.0;
  return EncodableMap{
      {EncodableValue("x"), EncodableValue(at.x / scale)},
      {EncodableValue("y"), EncodableValue(at.y / scale)},
  };
}
