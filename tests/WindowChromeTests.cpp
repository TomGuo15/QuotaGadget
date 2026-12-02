#include "ui/GadgetWindow.h"
#include <dwmapi.h>
#include <objbase.h>
#include <stdexcept>

namespace qg::test {

void windowChrome() {
    const auto require = [](bool condition, const char* message) {
        if (!condition) throw std::runtime_error(message);
    };
    require(SUCCEEDED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED)), "initialize COM for native surfaces");
    struct Apartment { ~Apartment() { CoUninitialize(); } } apartment;
    struct Popup {
        HWND hwnd = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOREDIRECTIONBITMAP, L"STATIC", L"", WS_POPUP, -3200,
                                    -3200, 128, 128, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
        ~Popup() {
            if (hwnd) DestroyWindow(hwnd);
        }
    } popup;
    require(popup.hwnd && !IsWindowVisible(popup.hwnd), "create hidden popup for the DWM test");
    for (bool light : {false, true}) {
        applyFramelessChrome(popup.hwnd, light);
        require((GetWindowLongPtrW(popup.hwnd, GWL_EXSTYLE) & WS_EX_NOREDIRECTIONBITMAP) != 0,
                "chrome preserves the DirectComposition no-redirection style");
        BOOL enabled = TRUE;
        require(
            SUCCEEDED(DwmGetWindowAttribute(popup.hwnd, DWMWA_NCRENDERING_ENABLED, &enabled, sizeof(enabled))) &&
                enabled == FALSE,
            "DWM non-client rendering is disabled");
    }

    TooltipWindow tooltip;
    HoverBarWindow bar(tooltip);
    const UINT dpi = GetDpiForWindow(popup.hwnd);
    bar.show(popup.hwnd, dpi, false, 0, false);
    HWND toolbar = GetWindow(popup.hwnd, GW_HWNDPREV);
    while (toolbar && !bar.ownsPointWindow(toolbar)) toolbar = GetWindow(toolbar, GW_HWNDPREV);
    require(toolbar && bar.visible(), "create native toolbar for a hidden test owner");
    const auto point = [dpi](int x) { return MAKELPARAM(MulDiv(x, dpi, 96), MulDiv(12, dpi, 96)); };
    const auto settings = point(60), refresh = point(16);
    const auto selection = [&] {
        MSG msg{};
        return PeekMessageW(&msg, popup.hwnd, HoverBarWindow::selected, HoverBarWindow::selected, PM_REMOVE)
                   ? static_cast<Action>(msg.wParam) : Action::Surface;
    };
    SendMessageW(toolbar, WM_MOUSEMOVE, 0, settings);
    SendMessageW(toolbar, WM_LBUTTONUP, 0, settings);
    SendMessageW(toolbar, WM_LBUTTONDOWN, MK_LBUTTON, settings);
    SendMessageW(toolbar, WM_MOUSEMOVE, MK_LBUTTON, refresh);
    SendMessageW(toolbar, WM_LBUTTONUP, 0, settings);
    SendMessageW(toolbar, WM_LBUTTONDOWN, MK_LBUTTON, settings);
    SendMessageW(toolbar, WM_CANCELMODE, 0, 0);
    SendMessageW(toolbar, WM_LBUTTONUP, 0, settings);
    SendMessageW(toolbar, WM_LBUTTONDOWN, MK_LBUTTON, settings);
    SendMessageW(toolbar, WM_MOUSELEAVE, 0, 0);
    SendMessageW(toolbar, WM_LBUTTONUP, 0, settings);
    require(selection() == Action::Surface, "toolbar rejects unpaired, dragged-off and cancelled releases");
    SendMessageW(toolbar, WM_LBUTTONDOWN, MK_LBUTTON, settings);
    SendMessageW(toolbar, WM_LBUTTONUP, 0, settings);
    require(selection() == Action::Settings, "toolbar posts the matching Settings click");
    bar.hide();

    const auto config = joinPath(joinPath(temporaryDirectory(), randomPathId()), L"accounts.json");
    GadgetWindow card({config, true, true});
    card.hwnd = popup.hwnd;
    card.model.config.rows.push_back({{ProviderKind::Codex, {}}, {}});
    const auto hoverAction = [&](Action action) {
        card.layout = makeLayout(card.model.config, card.model.view);
        for (const auto& region : card.layout.regions) {
            if (region.hit.action != action) continue;
            const auto& r = region.rect;
            const auto point = MAKELPARAM(card.pixels(r.x + r.w / 2), card.pixels(r.y + r.h / 2));
            require(card.hit(point).action == action, "hover point hits the test action");
            card.message(WM_MOUSEHOVER, 0, point);
            return;
        }
        throw std::runtime_error("missing test account region");
    };
    hoverAction(Action::Detail);
    require(card.tooltip.visible() && card.layout.maxScroll == 0, "account tooltip opens on a short Normal card");
    card.message(WM_MOUSEWHEEL, MAKEWPARAM(0, -WHEEL_DELTA), 0);
    require(card.tooltip.visible(), "scrolling an unscrollable Normal card preserves its open tooltip");
    card.model.view.setFace(Face::Settings);
    hoverAction(Action::ReorderAccount);
    require(!card.tooltip.visible(), "Settings reorder-row hover dismisses account detail");

    MONITORINFO monitor{sizeof(monitor), {}, {}, 0};
    require(GetMonitorInfoW(MonitorFromWindow(popup.hwnd, MONITOR_DEFAULTTONEAREST), &monitor) != FALSE,
            "query monitor work area for Settings anchor test");
    card.model.view.setFace(Face::Gadget);
    card.dpi = dpi;
    const auto gadgetLayout = makeLayout(card.model.config, card.model.view);
    const int cornerX = monitor.rcWork.right - card.pixels(gadgetLayout.width);
    const int cornerY = monitor.rcWork.bottom - card.pixels(gadgetLayout.height);
    SetWindowPos(popup.hwnd, nullptr, cornerX, cornerY, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    card.arrange(true);
    RECT before{}, inSettings{}, after{};
    GetWindowRect(popup.hwnd, &before);
    require(before.left == cornerX && before.top == cornerY, "Gadget starts at the bottom-right corner");
    card.model.view.setFace(Face::Settings);
    card.arrange(true);
    GetWindowRect(popup.hwnd, &inSettings);
    require(inSettings.left < before.left && inSettings.top < before.top,
            "Settings shifts inward to stay on screen");
    card.model.view.setFace(Face::Gadget);
    card.arrange(true);
    GetWindowRect(popup.hwnd, &after);
    require(after.left == before.left && after.top == before.top,
            "closing Settings restores the pre-Settings corner position");

    card.model.view.setFace(Face::Settings);
    card.arrange(true);
    const int movedX = monitor.rcWork.left + 40;
    const int movedY = monitor.rcWork.top + 40;
    SetWindowPos(popup.hwnd, nullptr, movedX, movedY, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    card.arrange();
    card.model.view.setFace(Face::Gadget);
    card.arrange(true);
    GetWindowRect(popup.hwnd, &after);
    require(after.left == movedX && after.top == movedY,
            "moving Settings updates the anchor instead of snapping back");
}

} // namespace qg::test
