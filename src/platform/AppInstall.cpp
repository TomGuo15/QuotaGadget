#include "AppInstall.h"
#include <bcrypt.h>

namespace qg {
std::wstring installedAppPath() {
    wchar_t path[32768];
    const auto n = GetModuleFileNameW(nullptr, path, static_cast<DWORD>(std::size(path)));
    return n && n < std::size(path) ? std::wstring(path, n) : std::wstring{};
}

bool sha256(std::string_view bytes, unsigned char (&digest)[32]) {
    return BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, reinterpret_cast<PUCHAR>(const_cast<char*>(bytes.data())),
                      static_cast<ULONG>(bytes.size()), digest, sizeof(digest)) == 0;
}

bool AppInstall::prepare() {
    if (target.empty()) return false;
    staged = target + L".new";
    file.value = CreateFileW(staged.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (!file) staged.clear();
    return !!file;
}
AppInstall::~AppInstall() {
    file.close();
    if (!staged.empty()) DeleteFileW(staged.c_str());
}
bool AppInstall::replace(std::string_view bytes, CancelToken stop) {
    DWORD written{};
    if (!WriteFile(file.value, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr) ||
        written != bytes.size() || !FlushFileBuffers(file.value)) return false;
    file.close();
    const auto old = target + L".old";
    for (int i = 0; ; ++i) {
        if (stop.stop_requested()) return false;
        if (MoveFileExW(target.c_str(), old.c_str(), MOVEFILE_REPLACE_EXISTING)) break;
        if (GetLastError() != ERROR_ACCESS_DENIED || i == 4) return false;
        stop.wait(100);
    }
    if (!MoveFileExW(staged.c_str(), target.c_str(), 0)) {
        MoveFileExW(old.c_str(), target.c_str(), MOVEFILE_REPLACE_EXISTING);
        return false;
    }
    staged.clear();
    return true;
}
}
