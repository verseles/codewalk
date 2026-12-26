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

bool HasFiles(IDataObject* data) {
  if (data == nullptr) {
    return false;
  }
  FORMATETC files = Format(CF_HDROP, -1, TYMED_HGLOBAL);
  FORMATETC described = Format(DescriptorFormat(), -1, TYMED_HGLOBAL);
  return data->QueryGetData(&files) == S_OK ||
         data->QueryGetData(&described) == S_OK;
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
  FORMATETC format = Format(CF_HDROP, -1, TYMED_HGLOBAL);
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) {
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
// made. Dart deletes it with the batch, and sweeps older ones at its start by
// this prefix.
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
// its size, or 0 when the source does not know it.
Copied CopyContents(IDataObject* data, LONG index, uint64_t declared,
                    const std::wstring& path) {
  FORMATETC format =
      Format(ContentsFormat(), index, TYMED_ISTREAM | TYMED_HGLOBAL);
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) {
    return Copied::kFailed;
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

std::vector<FILEDESCRIPTORW> ReadDescriptors(IDataObject* data) {
  std::vector<FILEDESCRIPTORW> items;
  FORMATETC format = Format(DescriptorFormat(), -1, TYMED_HGLOBAL);
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) {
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

// Copies files that exist nowhere yet, as a mail's attachment or a browser's
// image, to a folder of their own, which it returns.
std::wstring ReadDescribed(IDataObject* data, EncodableList* files,
                           EncodableList* refused) {
  std::wstring folder;
  UINT copies = 0;
  const std::vector<FILEDESCRIPTORW> items = ReadDescriptors(data);
  for (size_t i = 0; i < items.size() && copies < kMaxCopies; i++) {
    const FILEDESCRIPTORW& item = items[i];
    const std::wstring name(item.cFileName,
                            ::wcsnlen(item.cFileName, MAX_PATH));
    // What a folder holds is named after it.
    if (((item.dwFlags & FD_ATTRIBUTES) != 0 &&
         (item.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0) ||
        name.find(L'\\') != std::wstring::npos) {
      AddRefusal(refused, "folder");
      continue;
    }
    copies++;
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
      result = folder.empty() ? Copied::kFailed
                              : CopyContents(data, static_cast<LONG>(i),
                                             declared, path);
    }
    EncodableMap file{
        {EncodableValue("name"), EncodableValue(Utf8(name))}};
    if (result == Copied::kFailed) {
      AddRefusal(refused, "unreadable");
      continue;
    }
    if (result == Copied::kDone) {
      file[EncodableValue("path")] = EncodableValue(Utf8(path));
    } else {
      // Dart refuses it for its size, with the same message as any other.
      file[EncodableValue("size")] = EncodableValue(
          static_cast<int64_t>(std::max(declared, kMaxFileBytes + 1)));
    }
    files->push_back(EncodableValue(std::move(file)));
  }
  return folder;
}

// The files |data| holds, as Dart reads them. The one reader of a data
// object's files.
EncodableMap ReadFiles(IDataObject* data) {
  EncodableList files;
  EncodableList refused;
  std::wstring folder;
  if (!ReadPaths(data, &files, &refused)) {
    folder = ReadDescribed(data, &files, &refused);
  }
  if (files.empty() && refused.empty()) {
    AddRefusal(&refused, "notAFile");
  }
  EncodableMap value;
  value[EncodableValue("files")] = EncodableValue(std::move(files));
  value[EncodableValue("refused")] = EncodableValue(std::move(refused));
  if (!folder.empty()) {
    value[EncodableValue("folder")] =
        EncodableValue(Utf8(folder));
  }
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
    const EncodableValue id(++owner_->last_drop_);
    EncodableMap dropped = owner_->Position(point);
    dropped[EncodableValue("id")] = id;
    owner_->Tell("dropped", std::move(dropped));
    // Another app may run meanwhile, and the window close: what is used next
    // is looked up again.
    ComPtr<DropTarget> self(this);
    EncodableMap files = ReadFiles(data);
    files[EncodableValue("id")] = id;
    if (owner_ != nullptr) {
      owner_->Tell("files", std::move(files));
    }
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
      // Dart deletes the copies itself, so nothing is held here.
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
  if (ole_ready_) {
    ::OleUninitialize();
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
