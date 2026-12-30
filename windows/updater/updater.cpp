// Puts a prepared CodeWalk in the place of the installed one.
//
// The app downloads, checks and unpacks a release to `CodeWalk.update\payload`,
// beside the installation, and starts a copy of this program from
// `CodeWalk.update`. It waits for the app to close and swaps the two folders by
// renaming them, which happens whole or not at all. The old folder stays until
// the new version shows its first frame, and comes back when it does not.
//
//   codewalk_updater --apply <pid of the app> <release tag>
//   codewalk_updater --recover    after a power cut, at the next sign-in
//
// It has no window, uses no network and never ends a process that it did not
// start. Every path comes from where the program is, never from an argument.
// install.ps1 uses the same folders and the same lock.

#include <windows.h>

#include <shellapi.h>
#include <tlhelp32.h>

#include <string>

namespace {

constexpr wchar_t kRunOnceKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\RunOnce";
constexpr wchar_t kRunOnceValue[] = L"CodeWalkUpdate";
// Windows ignores a longer RunOnce command.
constexpr size_t kMaxRunOnce = 260;
constexpr DWORD kParentTimeout = 60 * 1000;
constexpr DWORD kRenameTimeout = 15 * 1000;
constexpr DWORD kRestoreTimeout = 30 * 1000;
constexpr DWORD kFirstFrameTimeout = 120 * 1000;

struct Paths {
  std::wstring self;      // this program
  std::wstring root;      // the folder that holds the others
  std::wstring update;    // CodeWalk.update
  std::wstring payload;   // the version that comes
  std::wstring rejected;  // the version that did not start
  std::wstring install;   // CodeWalk
  std::wstring backup;    // CodeWalk.old
  std::wstring lock;
};

std::wstring Parent(const std::wstring& path) {
  const size_t slash = path.find_last_of(L'\\');
  return slash == std::wstring::npos ? std::wstring() : path.substr(0, slash);
}

bool ResolvePaths(Paths* paths) {
  std::wstring self(32768, L'\0');
  const DWORD length = ::GetModuleFileNameW(nullptr, &self[0],
                                            static_cast<DWORD>(self.size()));
  if (length == 0 || length >= self.size()) return false;
  self.resize(length);
  paths->self = self;
  paths->update = Parent(self);
  paths->root = Parent(paths->update);
  if (paths->root.empty() ||
      ::lstrcmpiW(paths->update.c_str(),
                  (paths->root + L"\\CodeWalk.update").c_str()) != 0) {
    return false;
  }
  paths->payload = paths->update + L"\\payload";
  paths->rejected = paths->update + L"\\rejected";
  paths->install = paths->root + L"\\CodeWalk";
  paths->backup = paths->install + L".old";
  paths->lock = paths->update + L".lock";
  return true;
}

bool Exists(const std::wstring& path) {
  return ::GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
}

// The start of a small text file, without the spaces around it.
std::string ReadSmall(const std::wstring& path) {
  const HANDLE file =
      ::CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr,
                    OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return std::string();
  char buffer[256];
  DWORD read = 0;
  if (!::ReadFile(file, buffer, sizeof(buffer), &read, nullptr)) read = 0;
  ::CloseHandle(file);
  std::string text(buffer, read);
  const size_t first = text.find_first_not_of(" \r\n\t");
  if (first == std::string::npos) return std::string();
  return text.substr(first, text.find_last_not_of(" \r\n\t") - first + 1);
}

// Written aside and renamed, so that a reader never sees half of it.
void WriteSmall(const std::wstring& path, const std::string& text) {
  const std::wstring part = path + L".part";
  const HANDLE file =
      ::CreateFileW(part.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_ALWAYS,
                    FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) return;
  DWORD written = 0;
  const bool whole = ::WriteFile(file, text.data(),
                                 static_cast<DWORD>(text.size()), &written,
                                 nullptr) &&
                     written == text.size() && ::FlushFileBuffers(file);
  ::CloseHandle(file);
  if (whole) {
    ::MoveFileExW(part.c_str(), path.c_str(),
                  MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
  }
}

// Antivirus and the search index may hold a new file for a moment.
bool Rename(const std::wstring& from, const std::wstring& to, DWORD timeout) {
  const ULONGLONG deadline = ::GetTickCount64() + timeout;
  for (;;) {
    if (::MoveFileExW(from.c_str(), to.c_str(), MOVEFILE_WRITE_THROUGH)) {
      return true;
    }
    if (::GetTickCount64() >= deadline) return false;
    ::Sleep(250);
  }
}

// Best effort, and never through a link.
void RemoveTree(const std::wstring& path) {
  const DWORD attributes = ::GetFileAttributesW(path.c_str());
  if (attributes == INVALID_FILE_ATTRIBUTES) return;
  if (attributes & FILE_ATTRIBUTE_READONLY) {
    ::SetFileAttributesW(path.c_str(), attributes & ~FILE_ATTRIBUTE_READONLY);
  }
  if (!(attributes & FILE_ATTRIBUTE_DIRECTORY)) {
    ::DeleteFileW(path.c_str());
    return;
  }
  if (!(attributes & FILE_ATTRIBUTE_REPARSE_POINT)) {
    WIN32_FIND_DATAW entry;
    const HANDLE find = ::FindFirstFileW((path + L"\\*").c_str(), &entry);
    if (find != INVALID_HANDLE_VALUE) {
      do {
        const std::wstring name = entry.cFileName;
        if (name != L"." && name != L"..") RemoveTree(path + L"\\" + name);
      } while (::FindNextFileW(find, &entry));
      ::FindClose(find);
    }
  }
  ::RemoveDirectoryW(path.c_str());
}

// Whether a CodeWalk other than [except] runs from the installation. One whose
// path cannot be read, as an elevated one, counts: it may be there.
bool OtherRunning(const Paths& paths, DWORD except) {
  const HANDLE snapshot = ::CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
  if (snapshot == INVALID_HANDLE_VALUE) return true;
  const std::wstring prefix = paths.install + L"\\";
  bool found = false;
  PROCESSENTRY32W entry;
  entry.dwSize = sizeof(entry);
  for (BOOL more = ::Process32FirstW(snapshot, &entry); more && !found;
       more = ::Process32NextW(snapshot, &entry)) {
    if (entry.th32ProcessID == except ||
        ::lstrcmpiW(entry.szExeFile, L"codewalk.exe") != 0) {
      continue;
    }
    const HANDLE process = ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,
                                         FALSE, entry.th32ProcessID);
    if (!process) {
      // It may also have just ended.
      found = ::GetLastError() == ERROR_ACCESS_DENIED;
      continue;
    }
    std::wstring image(32768, L'\0');
    DWORD size = static_cast<DWORD>(image.size());
    if (::QueryFullProcessImageNameW(process, 0, &image[0], &size)) {
      image.resize(size);
      found = image.size() > prefix.size() &&
              ::CompareStringOrdinal(
                  image.c_str(), static_cast<int>(prefix.size()),
                  prefix.c_str(), static_cast<int>(prefix.size()),
                  TRUE) == CSTR_EQUAL;
    } else {
      found = ::WaitForSingleObject(process, 0) == WAIT_TIMEOUT;
    }
    ::CloseHandle(process);
  }
  ::CloseHandle(snapshot);
  return found;
}

// Only while the folders are being swapped: a power cut between the two
// renames would leave nothing for the shortcut to open.
bool SetRecovery(const Paths& paths, bool on) {
  HKEY key;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kRunOnceKey, 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &key, nullptr) !=
      ERROR_SUCCESS) {
    return false;
  }
  bool done = false;
  const std::wstring command = L"\"" + paths.self + L"\" --recover";
  if (!on) {
    done = ::RegDeleteValueW(key, kRunOnceValue) == ERROR_SUCCESS;
  } else if (command.size() < kMaxRunOnce) {
    done = ::RegSetValueExW(
               key, kRunOnceValue, 0, REG_SZ,
               reinterpret_cast<const BYTE*>(command.c_str()),
               static_cast<DWORD>((command.size() + 1) * sizeof(wchar_t))) ==
               ERROR_SUCCESS &&
           ::RegFlushKey(key) == ERROR_SUCCESS;
  }
  ::RegCloseKey(key);
  return done;
}

// Starts the installed CodeWalk. With [first_frame], waits for it to show
// itself and tells whether it did; it is never ended for being slow.
bool Launch(const Paths& paths, bool first_frame) {
  std::wstring command = L"\"" + paths.install + L"\\codewalk.exe\"";
  // Not the installation itself: programs that the app opens inherit it, and
  // would keep the folder from being renamed by the next update.
  wchar_t home[MAX_PATH];
  const DWORD length = ::GetEnvironmentVariableW(L"USERPROFILE", home, MAX_PATH);
  STARTUPINFOW startup = {};
  startup.cb = sizeof(startup);
  PROCESS_INFORMATION process = {};
  if (!::CreateProcessW((paths.install + L"\\codewalk.exe").c_str(),
                        &command[0], nullptr, nullptr, FALSE, CREATE_SUSPENDED,
                        nullptr, length > 0 && length < MAX_PATH ? home : nullptr,
                        &startup, &process)) {
    return false;
  }
  bool shown = true;
  HANDLE event = nullptr;
  if (first_frame) {
    // windows/runner/flutter_window.cpp sets it.
    event = ::CreateEventW(
        nullptr, TRUE, FALSE,
        (L"Local\\CodeWalkFirstFrame-" + std::to_wstring(process.dwProcessId))
            .c_str());
  }
  ::ResumeThread(process.hThread);
  if (event) {
    const HANDLE handles[] = {event, process.hProcess};
    shown = ::WaitForMultipleObjects(2, handles, FALSE, kFirstFrameTimeout) !=
            WAIT_OBJECT_0 + 1;
    ::CloseHandle(event);
  }
  ::CloseHandle(process.hThread);
  ::CloseHandle(process.hProcess);
  return shown;
}

HANDLE Lock(const Paths& paths) {
  return ::CreateFileW(paths.lock.c_str(), GENERIC_READ | GENERIC_WRITE, 0,
                       nullptr, OPEN_ALWAYS,
                       FILE_ATTRIBUTE_NORMAL | FILE_FLAG_DELETE_ON_CLOSE,
                       nullptr);
}

// The next start of CodeWalk tells it.
void TellFailure(const Paths& paths, const std::string& tag) {
  WriteSmall(paths.update + L"\\failed", tag);
}

// Puts the previous version back, whatever is in its place.
bool Restore(const Paths& paths) {
  if (!Exists(paths.backup)) return Exists(paths.install);
  if (Exists(paths.install)) {
    RemoveTree(paths.rejected);
    if (!Rename(paths.install, paths.rejected, kRestoreTimeout)) return false;
  }
  return Rename(paths.backup, paths.install, kRestoreTimeout);
}

int Apply(const Paths& paths, DWORD pid, const std::wstring& approved) {
  const std::wstring answer = paths.update + L"\\answer";
  const std::string tag = ReadSmall(paths.update + L"\\.pending-version");
  const HANDLE parent = ::OpenProcess(SYNCHRONIZE, FALSE, pid);
  // The folders are shared: this must be the release the user approved.
  if (!parent || tag.empty() || std::wstring(tag.begin(), tag.end()) != approved ||
      ReadSmall(paths.payload + L"\\.installed-version") != tag ||
      !Exists(paths.payload + L"\\codewalk.exe") || !Exists(paths.install)) {
    WriteSmall(answer, "refused");
    return 2;
  }
  // The app closes only after a yes.
  if (OtherRunning(paths, pid)) {
    WriteSmall(answer, "busy");
    return 3;
  }
  WriteSmall(answer, "ready");
  const bool closed =
      ::WaitForSingleObject(parent, kParentTimeout) == WAIT_OBJECT_0;
  ::CloseHandle(parent);
  if (!closed) {
    TellFailure(paths, tag);
    return 4;
  }
  if (OtherRunning(paths, 0)) {
    // Opened meanwhile: it is the CodeWalk the user has now.
    TellFailure(paths, tag);
    return 3;
  }

  // Of an earlier attempt. The new version reads it as it starts.
  ::DeleteFileW((paths.update + L"\\failed").c_str());
  RemoveTree(paths.backup);
  bool updated = false;
  bool whole = true;
  if (!Exists(paths.backup) && SetRecovery(paths, true) &&
      Rename(paths.install, paths.backup, kRenameTimeout)) {
    updated = Rename(paths.payload, paths.install, kRenameTimeout) &&
              Launch(paths, true);
    if (!updated) whole = Restore(paths);
  }
  if (!whole) {
    // Something holds a folder. The backup, the pending mark and the entry for
    // the next sign-in stay: they say that the previous version is owed.
    return 5;
  }
  // From here the installation is final: Recover reads this mark.
  ::DeleteFileW((paths.update + L"\\.pending-version").c_str());
  if (updated) {
    RemoveTree(paths.backup);
  } else {
    TellFailure(paths, tag);
    Launch(paths, false);
    RemoveTree(paths.rejected);
  }
  SetRecovery(paths, false);
  return updated ? 0 : 5;
}

int Recover(const Paths& paths) {
  const std::wstring pending = paths.update + L"\\.pending-version";
  const std::string tag = ReadSmall(pending);
  // With the mark there and the payload moved into place, the new version never
  // showed its first frame. A mark beside its payload was not applied yet.
  const bool unconfirmed = !tag.empty() && !Exists(paths.payload);
  if (Exists(paths.backup) && (unconfirmed || !Exists(paths.install))) {
    if (!Restore(paths)) {
      SetRecovery(paths, true);
      return 5;
    }
    if (!tag.empty()) TellFailure(paths, tag);
    RemoveTree(paths.rejected);
  }
  ::DeleteFileW(pending.c_str());
  RemoveTree(paths.backup);
  return 0;
}

}  // namespace

int APIENTRY wWinMain(HINSTANCE, HINSTANCE, wchar_t*, int) {
  Paths paths;
  if (!ResolvePaths(&paths)) return 1;
  // Not the folder it was started from.
  ::SetCurrentDirectoryW(paths.root.c_str());

  int count = 0;
  wchar_t** arguments = ::CommandLineToArgvW(::GetCommandLineW(), &count);
  if (!arguments) return 1;
  const std::wstring mode = count > 1 ? arguments[1] : L"";
  const DWORD pid = count > 2 ? ::wcstoul(arguments[2], nullptr, 10) : 0;
  const std::wstring tag = count > 3 ? arguments[3] : L"";
  ::LocalFree(arguments);

  const HANDLE lock = Lock(paths);
  if (lock == INVALID_HANDLE_VALUE) {
    if (mode == L"--apply") WriteSmall(paths.update + L"\\answer", "refused");
    return 1;
  }
  int code = 1;
  if (mode == L"--apply" && pid != 0) {
    code = Apply(paths, pid, tag);
  } else if (mode == L"--recover") {
    code = Recover(paths);
  }
  ::CloseHandle(lock);
  return code;
}
