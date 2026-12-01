#pragma once
#include "core/Types.h"
#include "platform/Handles.h"

namespace qg {

inline KernelHandle launchReplacement(const std::wstring& path) {
    STARTUPINFOW startup{};
    startup.cb = sizeof(startup);
    PROCESS_INFORMATION child{};
    auto command = joinText({L"\"", path, L"\""});
    if (!CreateProcessW(path.c_str(), command.data(), nullptr, nullptr, FALSE, 0, nullptr, nullptr, &startup, &child))
        return {};
    CloseHandle(child.hThread);
    return KernelHandle(child.hProcess);
}

} // namespace qg
