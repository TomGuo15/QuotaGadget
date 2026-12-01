#include "ui/GadgetWindow.h"
#include <objbase.h>
#include <shellapi.h>

namespace qg {

int runApplication(HINSTANCE instance) {
    int argc = 0;
    auto argv = CommandLineToArgvW(GetCommandLineW(), &argc);
    if (!argv) return 1;
    AppOptions options;
    try {
        options = parseAppOptions(argc, argv);
    } catch (...) {
        LocalFree(argv);
        return 2;
    }
    LocalFree(argv);
    if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 1;
    int result = 1;
    const bool interactive = !options.isolated;
    try {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
        KernelHandle mutex(options.isolated ? nullptr
                                            : CreateMutexW(nullptr, FALSE, L"Local\\QuotaGadget.Desktop"));
        if (!options.isolated && (!mutex || GetLastError() == ERROR_ALREADY_EXISTS))
            result = mutex ? 0 : 1;
        else {
            const auto path = installedAppPath();
            if (interactive && !path.empty()) DeleteFileW((path + L".old").c_str());
            GadgetWindow app(std::move(options));
            result = app.show(instance);
            if (app.relaunchOnExit) {
                mutex = {};
                STARTUPINFOW startup{};
                startup.cb = sizeof(startup);
                PROCESS_INFORMATION child{};
                if (CreateProcessW(path.c_str(), nullptr, nullptr, nullptr, FALSE, 0, nullptr, nullptr, &startup, &child)) {
                    CloseHandle(child.hThread);
                    CloseHandle(child.hProcess);
                } else result = 1;
            }
        }
    } catch (...) {
        if (interactive)
            MessageBoxW(nullptr, L"Could not load gadget settings. Check accounts.json and reopen the gadget.",
                        L"QuotaGadget", MB_OK | MB_ICONERROR);
    }
    CoUninitialize();
    return result;
}

} // namespace qg

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    return qg::runApplication(instance);
}
