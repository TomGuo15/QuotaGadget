#import <AppKit/AppKit.h>
#import "MacApp.h"
#include <algorithm>
#include <stdexcept>

namespace qg::test {
int runAll();
namespace {
void checkPopoverControls() {
    [NSApplication sharedApplication];
    [NSApp setActivationPolicy:NSApplicationActivationPolicyAccessory];
    [NSApp finishLaunching];
    MacApp* app = [MacApp new];
    const auto home = joinPath(temporaryDirectory(), L"quota-ui-" + randomPathId());
    app->model.emplace(AppOptions{joinPath(home, L"accounts.json"), true});
    struct Cleanup {
        MacApp* app;
        ~Cleanup() {
            [app->timer invalidate];
            [app->animation invalidate];
            [app hideQuickMenu];
            [app->popover close];
            [NSStatusBar.systemStatusBar removeStatusItem:app->statusItem];
            removeTemporaryTree(app->model->home);
        }
    } cleanup{app};
    app->model->config.rows.push_back({{ProviderKind::Antigravity, {}}, {}});
    [app applicationDidFinishLaunching:[NSNotification notificationWithName:NSApplicationDidFinishLaunchingNotification
                                                                    object:NSApp]];
    app->popover.animates = NO;
    auto button = app->statusItem.button;
    auto settle = [] {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.15]];
    };
    settle();
    auto clickStatus = [&] {
        if (![NSApp sendAction:button.action to:button.target from:button])
            throw std::runtime_error("status button has no action target");
        settle();
    };
    if (!button.image.isTemplate) throw std::runtime_error("menu bar lacks a template image");
    if (app->layout.width != 156) throw std::runtime_error("Normal face width");
    if (app->popover.behavior != NSPopoverBehaviorTransient) throw std::runtime_error("outside click dismissal");
    clickStatus();
    if (!app->popover.shown) throw std::runtime_error("status action did not present popover");
    if (app->layout.glass) throw std::runtime_error("Normal popover draws a second glass background");
    auto surface = app->popover.contentViewController.view.subviews.firstObject;
    auto click = [](NSView* target, NSPoint point, NSEventType type, NSInteger count) {
        return [NSEvent mouseEventWithType:type location:[target convertPoint:point toView:nil] modifierFlags:0
                  timestamp:NSProcessInfo.processInfo.systemUptime windowNumber:target.window.windowNumber
                  context:nil eventNumber:1 clickCount:count pressure:1];
    };
    [surface mouseDown:click(surface, NSMakePoint(25, 25), NSEventTypeLeftMouseDown, 2)];
    if (!app->model->config.compact || !loadConfigFile(app->model->options.config).compact)
        throw std::runtime_error("double click persists Compact mode");
    if (app->layout.glass) throw std::runtime_error("Compact popover draws a second glass background");
    [surface rightMouseDown:click(surface, NSMakePoint(40, 20), NSEventTypeRightMouseDown, 1)];
    settle();
    if (!app->menuPanel.visible || app->menuLayout.glass || app->menuPanel.parentWindow != surface.window ||
        !NSContainsRect(surface.window.screen.visibleFrame, app->menuPanel.frame))
        throw std::runtime_error("card quick menu placement and native glass");
    auto menuView = app->menuPanel.contentView.subviews.lastObject;
    const NSPoint settingsRow = NSMakePoint(50, 80);
    [menuView mouseMoved:click(menuView, settingsRow, NSEventTypeMouseMoved, 0)];
    if (!app->menuLayout.items.front().rect.contains(settingsRow.x, settingsRow.y))
        throw std::runtime_error("menu hover missed Settings");
    [menuView mouseDown:click(menuView, settingsRow, NSEventTypeLeftMouseDown, 1)];
    [menuView mouseUp:click(menuView, settingsRow, NSEventTypeLeftMouseUp, 1)];
    if (app->menuPanel.visible || app->model->view.face != Face::Settings)
        throw std::runtime_error("Settings click did not activate and dismiss the menu");
    const NSPoint done = NSMakePoint(28, 24);
    [surface mouseDown:click(surface, done, NSEventTypeLeftMouseDown, 1)];
    [surface mouseUp:click(surface, done, NSEventTypeLeftMouseUp, 1)];
    if (app->model->view.face != Face::Gadget || !app->jobs.empty())
        throw std::runtime_error("Settings Done hit target and isolated work suppression");
    clickStatus();
    if (app->popover.shown) throw std::runtime_error("second status click closes the popover");
    [app quickMenu:click(button, NSZeroPoint, NSEventTypeRightMouseUp, 1) inView:button];
    if (!app->menuPanel.visible || !NSContainsRect(button.window.screen.visibleFrame, app->menuPanel.frame))
        throw std::runtime_error("status quick menu placement");
    auto esc = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0 timestamp:0
        windowNumber:app->menuPanel.windowNumber context:nil characters:@"\033" charactersIgnoringModifiers:@"\033"
        isARepeat:NO keyCode:53];
    [app->menuPanel.firstResponder keyDown:esc];
    if (app->menuPanel.visible || app->popover.shown) throw std::runtime_error("Escape did not dismiss just the menu");
}
}
void macPresentationTests() {
    testMacRenderer();
    const AppConfig config;
    const auto settings = makeSettingsLayout(config, {});
    if (std::any_of(settings.items.begin(), settings.items.end(), [](const Item& i) { return i.text == L"Close"; }))
        throw std::runtime_error("redundant Close in macOS Settings");
    for (const auto* label : {L"Settings", L"Launch at login", L"Auto-update", L"v1.2.2", L"Check", L"Quit"})
        if (std::none_of(settings.items.begin(), settings.items.end(), [&](const Item& i){ return i.text == label; }))
            throw std::runtime_error("macOS Settings labels");
    for (bool compact : {false, true}) {
        const auto menu = macQuickMenu(compact);
        if (menu.size() != 5 || menu[3].label || menu[3].action != Action::Surface ||
            menu[1].action != Action::ToggleCompact || menu[1].checked != compact ||
            menu.back().action != Action::Quit || !menu.back().destructive)
            throw std::runtime_error("quick menu entries or state");
        const std::wstring_view labels[]{L"Refresh", L"Compact", L"Settings", L"", L"Quit"};
        for (size_t i = 0; i < menu.size(); ++i)
            if (i != 3 && (!menu[i].label || menu[i].label != labels[i])) throw std::runtime_error("quick menu label");
        const auto popup = makeMacPopupMenuLayout(menu, false, 0);
        for (auto mark : {Mark::Refresh, Mark::Gear, Mark::Close, compact ? Mark::Expand : Mark::Collapse})
            if (std::none_of(popup.items.begin(), popup.items.end(), [&](const Item& item) { return item.mark == mark; }))
                throw std::runtime_error("quick menu missing vector icon");
        const auto& hover = popup.items.front();
        if (hover.mark != Mark::Box || hover.radius <= 0 || !hover.rect.contains(40, 20) ||
            std::any_of(popup.items.begin(), popup.items.end(), [](const Item& i) {
                return i.text == L"✓" && i.ink == Ink::Accent;
            }) != compact) throw std::runtime_error("quick menu hover or checkmark");
        const auto tip = makeMacTooltipLayout(L"Codex · Pro\nfixture@example.test\n5h · 90%", false, 800, 600);
        const CGRect owner = CGRectMake(-180, 540, 156, 40), screen = CGRectMake(-800, 0, 800, 600);
        const CGRect placed{macTooltipOrigin(owner, screen, {tip.width, tip.height}, compact), {tip.width, tip.height}};
        if (!CGRectContainsRect(screen, placed) || CGRectIntersectsRect(placed, owner))
            throw std::runtime_error("tooltip screen placement");
    }
    const auto quotaTip = makeMacTooltipLayout(L"Antigravity · Ultra Lite\ndemo@example.com\n"
                                               L"Gemini 5h · 92% · in 2h01m (Dec 2 01:22)\n"
                                               L"Gemini Wk · 98% · in 6d14h (Dec 8 14:04)\n"
                                               L"Claude Wk · 61% · in 6d13h (Dec 8 12:21)", false, 800, 600);
    if (quotaTip.items.size() != 5 ||
        !std::all_of(quotaTip.items.begin() + 2, quotaTip.items.end(), [](const Item& item) {
            return !item.wrap && item.rect.h == 18.0f;
        }))
        throw std::runtime_error("Antigravity quota tooltip lines must not wrap");
    checkPopoverControls();
}
}
int main(int argc, char** argv) {
    @autoreleasepool {
        if (argc == 3 && std::string_view(argv[1]) == "--render-previews") return qg::renderMacPreviews(argv[2]);
        return argc == 1 ? qg::test::runAll() : 2;
    }
}
