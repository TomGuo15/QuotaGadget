#include "GadgetWindow.h"
#include <algorithm>

namespace qg {

void GadgetWindow::fetch(const AccountSpec& a, bool manual) {
    if (model.options.isolated || closing || model.view.resetting == a) return;
    if (jobs.mergeRefresh(a, manual)) return;
    jobs.start(hwnd, FetchResult{a, model.home, manual, false, {}});
    SetTimer(hwnd, spinTimer, 33, nullptr);
}
void GadgetWindow::refresh(bool manual) {
    for (auto& row : model.config.rows) fetch(row.account, manual);
    arrange();
}
void GadgetWindow::scheduleClis() {
    KillTimer(hwnd, cliTimer);
    if (!model.options.isolated && (model.config.autoUpdateClis || model.config.autoUpdateApp) && !model.view.updatingClis) {
        const auto seconds = std::clamp<int64_t>(model.nextUpdateDue() - nowEpochSeconds(), 1, cliUpdate::interval);
        SetTimer(hwnd, cliTimer, static_cast<UINT>(seconds * 1000), nullptr);
    }
}
void GadgetWindow::updateClis(bool manual) {
    if (closing) return;
    const auto now = nowEpochSeconds();
    if (auto task = model.prepareCliUpdate(manual, now)) {
        try {
            jobs.start(hwnd, std::move(*task));
            SetTimer(hwnd, spinTimer, 33, nullptr);
        } catch (...) {
            WorkerResult failed = std::move(*task);
            model.acceptWorkerResult(failed, now);
        }
    }
    scheduleClis();
    if (model.view.face == Face::Settings) arrange();
}

void GadgetWindow::done(LPARAM message) {
    auto result = jobs.finish(message);
    if (!result) return;
    if (closing) {
        if (jobs.empty()) DestroyWindow(hwnd);
        return;
    }
    const bool reorder = model.view.reorder.lifted() >= 0 || (captured && pressed.action == Action::ReorderAccount);
    const auto effects = model.acceptWorkerResult(*result, nowEpochSeconds());
    if (effects.relaunch) {
        relaunchOnExit = true;
        close();
        return;
    }
    if (reorder && effects.cancelReorder) settings.stopReorder();
    for (const auto& account : effects.fetch) fetch(account, effects.manual);
    if (std::holds_alternative<CliUpdateTaskResult>(*result)) scheduleClis();
    if (!jobs.fetching() && !model.view.resetting && !model.view.signingIn && !model.view.updatingClis) {
        KillTimer(hwnd, spinTimer);
        model.view.spin = 0;
    }
    arrange();
    if (std::holds_alternative<ConsumeResetTask>(*result) && !model.view.status.empty() && IsWindowVisible(hwnd)) {
        POINT anchor{};
        GetCursorPos(&anchor);
        tooltip.show(hwnd, anchor, dpi, model.view.light, model.view.status, TooltipPlacement::SideWing);
    }
    updateTray();
}

} // namespace qg
