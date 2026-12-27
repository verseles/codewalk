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
// The most a bitmap may hold: 64 million pixels, as in clipboard_bitmap.dart,
// of 4 bytes, and its header.
constexpr uint64_t kMaxBitmapBytes = 256ull * 1000 * 1000 + 64 * 1024;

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
// hold half a character. With no |flags| that half becomes a mark instead.
std::string Utf8(const std::wstring& text,
                 DWORD flags = WC_ERR_INVALID_CHARS) {
  const int length = static_cast<int>(text.size());
  const int needed =
      ::WideCharToMultiByte(CP_UTF8, flags, text.data(), length,
                            nullptr, 0, nullptr, nullptr);
  if (length == 0 || needed <= 0) {
    return std::string();
  }
  std::string utf8(static_cast<size_t>(needed), '\0');
  ::WideCharToMultiByte(CP_UTF8, flags, text.data(), length,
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

enum class Copied { kDone, kEmpty, kTooLarge, kFailed };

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
      return total == 0 ? Copied::kEmpty : Copied::kDone;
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
// its size, or 0 when the source does not know it: then it must come as a
// stream, which ends at the limit, and never whole in memory.
Copied CopyContents(IDataObject* data, LONG index, uint64_t declared,
                    const std::wstring& path) {
  FORMATETC format = Format(ContentsFormat(), index, TYMED_ISTREAM);
  STGMEDIUM medium = {};
  if (FAILED(data->GetData(&format, &medium))) {
    format.tymed = TYMED_HGLOBAL;
    medium = {};
    if (declared == 0 || declared > kMaxBlockBytes ||
        FAILED(data->GetData(&format, &medium))) {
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
      } else if (size == 0) {
        result = Copied::kEmpty;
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
      copies++;
      file[EncodableValue("path")] = EncodableValue(Utf8(path));
    } else {
      // Dart refuses it for its size, with the same message as any other.
      // What the source declares may not fit a Dart number.
      file[EncodableValue("size")] = EncodableValue(static_cast<int64_t>(
          result == Copied::kEmpty ? 0 : kMaxFileBytes + 1));
    }
    files->push_back(EncodableValue(std::move(file)));
  }
  return folder;
}

struct Picture {
  CLIPFORMAT format;
  const char* mime;
};

// The best picture |data| offers, or one with no format. Windows makes a
// bitmap of any other kind it knows.
Picture FindPicture(IDataObject* data) {
  static const Picture pictures[] = {
      {static_cast<CLIPFORMAT>(::RegisterClipboardFormatW(L"PNG")),
       "image/png"},
      {static_cast<CLIPFORMAT>(::RegisterClipboardFormatW(L"image/png")),
       "image/png"},
      {static_cast<CLIPFORMAT>(::RegisterClipboardFormatW(L"JFIF")),
       "image/jpeg"},
      {static_cast<CLIPFORMAT>(::RegisterClipboardFormatW(L"GIF")),
       "image/gif"},
      {CF_DIB, "image/x-dib"},
  };
  for (const Picture& picture : pictures) {
    if (picture.format != 0 && Offers(data, picture.format)) {
      return picture;
    }
  }
  return {0, nullptr};
}

// Adds |picture|, whose bytes the clipboard holds whole.
void ReadPicture(IDataObject* data, const Picture& picture,
                 EncodableList* files, EncodableList* refused) {
  STGMEDIUM medium = {};
  if (!GetBlock(data, picture.format, &medium)) {
    AddRefusal(refused, "unreadable");
    return;
  }
  const uint64_t size = ::GlobalSize(medium.hGlobal);
  const uint64_t most =
      picture.format == CF_DIB ? kMaxBitmapBytes : kMaxFileBytes;
  EncodableMap file;
  file[EncodableValue("mime")] = EncodableValue(std::string(picture.mime));
  const auto* bytes = static_cast<const uint8_t*>(::GlobalLock(medium.hGlobal));
  if (bytes == nullptr || size == 0) {
    AddRefusal(refused, "unreadable");
  } else {
    if (size > most) {
      file[EncodableValue("size")] =
          EncodableValue(static_cast<int64_t>(size));
    } else {
      file[EncodableValue("bytes")] = EncodableValue(
          std::vector<uint8_t>(bytes, bytes + static_cast<size_t>(size)));
    }
    files->push_back(EncodableValue(std::move(file)));
  }
  if (bytes != nullptr) {
    ::GlobalUnlock(medium.hGlobal);
  }
  ::ReleaseStgMedium(&medium);
}

// The text of |data|, empty without one.
std::string ReadText(IDataObject* data) {
  std::string text;
  STGMEDIUM medium = {};
  if (!GetBlock(data, CF_UNICODETEXT, &medium)) {
    return text;
  }
  const auto* units =
      static_cast<const wchar_t*>(::GlobalLock(medium.hGlobal));
  if (units != nullptr) {
    const size_t room = ::GlobalSize(medium.hGlobal) / sizeof(wchar_t);
    const std::wstring wide(units, ::wcsnlen(units, room));
    text = Utf8(wide, 0);
    ::GlobalUnlock(medium.hGlobal);
  }
  ::ReleaseStgMedium(&medium);
  return text;
}

// The files |data| holds, as Dart reads them. The one reader of a data
// object's files. |folder| is then the caller's to delete, if not empty.
EncodableMap ReadFiles(IDataObject* data, std::wstring* folder) {
  EncodableList files;
  EncodableList refused;
  // What HasFiles calls none, as a browser's shortcut, may have a picture.
  if (!ReadPaths(data, &files, &refused) && HasFiles(data)) {
    *folder = ReadDescribed(data, &files, &refused);
  }
  if (files.empty() && refused.empty()) {
    const Picture picture = FindPicture(data);
    if (picture.format != 0) {
      ReadPicture(data, picture, &files, &refused);
    }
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
    } else if (call.method_name() == "clipboard") {
      EncodableValue found;
      // Nothing of this object is used once the window closed meanwhile.
      if (LookAtClipboard(&found)) {
        result->Success(found);
      }
    } else if (call.method_name() == "attach") {
      const auto* id = std::get_if<int32_t>(call.arguments());
      if (id == nullptr || pastes_.count(*id) == 0) {
        result->Error("gone");
      } else {
        // Answered first: the window may close while the files are read.
        result->Success();
        Attach(*id);
      }
    } else {
      result->NotImplemented();
    }
  });
  // Drag and drop needs more of COM than main() sets up.
  if (SUCCEEDED(::OleInitialize(nullptr))) {
    ole_ = std::shared_ptr<void>(this, [](void*) { ::OleUninitialize(); });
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
  // OLE itself ends with |ole_|, which a look still under way holds too.
  pastes_.clear();
}

void IncomingFiles::Release(int32_t drop) {
  pastes_.erase(drop);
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

bool IncomingFiles::LookAtClipboard(EncodableValue* found) {
  // Another app may run at every call to |data|, and the window close: only
  // locals are used until the end. OLE outlives |data|.
  const std::weak_ptr<bool> alive = alive_;
  const std::shared_ptr<void> ole = ole_;
  ComPtr<IDataObject> data;
  const DWORD sequence = ::GetClipboardSequenceNumber();
  if (ole == nullptr || FAILED(::OleGetClipboard(&data))) {
    return !alive.expired();
  }
  const bool files = HasFiles(data.Get());
  if (!files && FindPicture(data.Get()).format == 0) {
    return !alive.expired();
  }
  EncodableList names;
  EncodableList paths;
  EncodableList refused;
  if (files && ReadPaths(data.Get(), &paths, &refused)) {
    for (const EncodableValue& file : paths) {
      names.push_back(std::get<EncodableMap>(file).at(EncodableValue("path")));
    }
  } else if (files) {
    for (const FILEDESCRIPTORW& item : ReadDescriptors(data.Get())) {
      names.push_back(EncodableValue(Utf8(NameOf(item))));
    }
  }
  EncodableMap value;
  value[EncodableValue("text")] = EncodableValue(ReadText(data.Get()));
  value[EncodableValue("names")] = EncodableValue(std::move(names));
  value[EncodableValue("files")] = EncodableValue(files);
  value[EncodableValue("image")] = EncodableValue(!files);
  if (alive.expired()) {
    return false;
  }
  const int32_t id = ++last_drop_;
  value[EncodableValue("id")] = EncodableValue(id);
  pastes_[id] = Paste{std::move(data), sequence};
  *found = EncodableValue(std::move(value));
  return true;
}

void IncomingFiles::Attach(int32_t id) {
  const auto held = pastes_.find(id);
  if (held == pastes_.end()) {
    return;
  }
  // Kept here too: another app may run while its files are read.
  const std::shared_ptr<void> ole = ole_;
  const ComPtr<IDataObject> data = held->second.data;
  const std::weak_ptr<bool> alive = alive_;
  std::wstring folder;
  EncodableMap files;
  if (held->second.sequence == ::GetClipboardSequenceNumber()) {
    files = ReadFiles(data.Get(), &folder);
  } else {
    // Another copy came in between: it is not what was pasted.
    EncodableList refused;
    AddRefusal(&refused, "unreadable");
    files[EncodableValue("refused")] = EncodableValue(std::move(refused));
  }
  if (alive.expired()) {
    DeleteFolder(folder);
    return;
  }
  if (!folder.empty()) {
    folders_[id] = folder;
  }
  files[EncodableValue("id")] = EncodableValue(id);
  Tell("files", std::move(files));
}
