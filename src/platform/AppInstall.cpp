#include "AppInstall.h"
#include "FileSystem.h"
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

std::wstring canonicalAppPath() {
    auto dir = environment(L"QUOTAGADGET_INSTALL_DIR");
    if (dir.empty()) {
        dir = environment(L"LOCALAPPDATA");
        if (dir.empty()) return {};
        dir = joinPath(dir, L"Programs\\QuotaGadget");
    }
    return normalizeFullPath(joinPath(dir, L"QuotaGadget.exe"));
}

std::wstring installScopeSuffix() {
    const auto dir = environment(L"QUOTAGADGET_INSTALL_DIR");
    if (dir.empty()) return {};
    auto path = parentPath(normalizeFullPath(joinPath(dir, L"QuotaGadget.exe")));
    wchar_t longPath[32768];
    const auto n = GetLongPathNameW(path.c_str(), longPath, static_cast<DWORD>(std::size(longPath)));
    if (n && n < std::size(longPath)) path.assign(longPath, n);
    CharLowerBuffW(path.data(), static_cast<DWORD>(path.size()));
    uint32_t hash = 2166136261u;
    for (const unsigned char byte : std::string_view(reinterpret_cast<const char*>(path.data()),
                                                     path.size() * sizeof(wchar_t))) {
        hash = (hash ^ byte) * 16777619u;
    }
    wchar_t suffix[] = L".00000000";
    for (int i = 8; i > 0; --i, hash >>= 4) suffix[i] = L"0123456789abcdef"[hash & 15];
    return suffix;
}

bool sameAppFile(const std::wstring& left, const std::wstring& right) {
    auto info = [](const std::wstring& path, BY_HANDLE_FILE_INFORMATION& id) {
        KernelHandle file(CreateFileW(path.c_str(), FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr, OPEN_EXISTING, 0, nullptr));
        return file && GetFileInformationByHandle(file.value, &id);
    };
    BY_HANDLE_FILE_INFORMATION a{}, b{};
    if (info(left, a) && info(right, b))
        return a.dwVolumeSerialNumber == b.dwVolumeSerialNumber && a.nFileIndexHigh == b.nFileIndexHigh &&
               a.nFileIndexLow == b.nFileIndexLow;
    return equalPath(normalizeFullPath(left), normalizeFullPath(right));
}

void cleanInstallSiblings(const std::wstring& target) {
    DeleteFileW((target + L".old").c_str());
    DeleteFileW((target + L".new").c_str());
}

bool AppInstall::installCopy(const std::wstring& source) {
    try {
        createDirectories(parentPath(target));
        DeleteFileW((target + L".new").c_str());
        if (!prepare() || !writeStage(readFileBytes(source)) ||
            !MoveFileExW(staged.c_str(), target.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH))
            return false;
        staged.clear();
        DeleteFileW((target + L".old").c_str());
        return true;
    } catch (const std::exception&) {
        return false;
    }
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
bool AppInstall::writeStage(std::string_view bytes) {
    DWORD written{};
    if (!WriteFile(file.value, bytes.data(), static_cast<DWORD>(bytes.size()), &written, nullptr) ||
        written != bytes.size() || !FlushFileBuffers(file.value)) return false;
    file.close();
    return true;
}
bool AppInstall::replace(std::string_view bytes, CancelToken stop) {
    if (!writeStage(bytes)) return false;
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
