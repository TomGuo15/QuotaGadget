#pragma once
#include "Handles.h"
#include <string>

namespace qg {
std::wstring installedAppPath();
bool sha256(std::string_view bytes, unsigned char (&digest)[32]);

// Owns only files created by this update attempt, never a pre-existing staging file.
struct AppInstall {
    explicit AppInstall(const std::wstring& path) : target(path) {}
    AppInstall(const AppInstall&) = delete;
    ~AppInstall();
    bool prepare();
    bool replace(std::string_view bytes, CancelToken stop);
private:
    const std::wstring& target;
#ifdef _WIN32
    KernelHandle file;
    std::wstring staged;
#endif
};
}
