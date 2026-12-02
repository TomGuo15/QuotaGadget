#import "MacApp.h"
#import <QuartzCore/CALayer.h>
#include "platform/System.h"
#include <algorithm>
#include <cmath>

using namespace qg;

@interface QuickMenuPanel : NSPanel
@end
@implementation QuickMenuPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

namespace {
NSString* stringValue(std::wstring_view s) {
    const auto bytes = wideToUtf8(s);
    return [[NSString alloc] initWithBytes:bytes.data() length:bytes.size() encoding:NSUTF8StringEncoding];
}
NSPanel* panel(NSView* content, BOOL interactive, Class panelClass = [NSPanel class]) {
    NSPanel* p = [[panelClass alloc] initWithContentRect:content.bounds
        styleMask:NSWindowStyleMaskBorderless | NSWindowStyleMaskNonactivatingPanel
        backing:NSBackingStoreBuffered defer:NO];
    p.opaque = NO;
    p.backgroundColor = NSColor.clearColor;
    p.releasedWhenClosed = NO;
    p.hasShadow = YES;
    p.hidesOnDeactivate = NO;
    p.ignoresMouseEvents = !interactive;
    p.contentView = content;
    return p;
}
void hideChild(NSPanel* p) {
    [p.parentWindow removeChildWindow:p];
    [p orderOut:nil];
}
}

@interface DrawingView : NSView {
@public
    Layout* drawing;
}
@end
@implementation DrawingView
- (BOOL)isFlipped { return YES; }
- (void)drawRect:(NSRect)dirty {
    (void)dirty;
    if (drawing) drawLayout(NSGraphicsContext.currentContext.CGContext, *drawing);
}
@end

@interface TrackedView : DrawingView {
@public
    __weak MacApp* app;
    NSTrackingArea* tracking;
}
@end
@implementation TrackedView
- (BOOL)acceptsFirstResponder { return YES; }
- (BOOL)acceptsFirstMouse:(NSEvent*)event { (void)event; return YES; }
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (tracking) [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingInVisibleRect |
        NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways owner:self userInfo:nil];
    [self addTrackingArea:tracking];
}
@end

@interface QuickMenuView : TrackedView {
    Hit pressed;
}
@end
@implementation QuickMenuView
- (Hit)hitForEvent:(NSEvent*)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    return drawing->hit(p.x, p.y);
}
- (void)mouseMoved:(NSEvent*)event {
    const int row = [self hitForEvent:event].index;
    drawing->items.front().rect = row < 0 ? qg::Rect{} : drawing->regions[row].rect;
    self.needsDisplay = YES;
}
- (void)mouseEntered:(NSEvent*)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent*)event {
    (void)event;
    drawing->items.front().rect = {};
    self.needsDisplay = YES;
}
- (void)mouseDown:(NSEvent*)event { pressed = [self hitForEvent:event]; }
- (void)mouseUp:(NSEvent*)event {
    const auto hit = [self hitForEvent:event];
    const bool activate = hit.index >= 0 && hit.index == pressed.index;
    pressed = {};
    if (activate) {
        auto owner = app;
        [owner hideQuickMenu];
        [owner activate:hit];
    }
}
- (void)cancelOperation:(id)sender { (void)sender; [app hideQuickMenu]; }
- (void)keyDown:(NSEvent*)event {
    if (event.keyCode == 53) [self cancelOperation:self];
    else [super keyDown:event];
}
@end

@interface GadgetView : TrackedView {
@public
    BOOL isBar;
    Hit pressed;
    float grab;
}
@end
@implementation GadgetView
- (void)mouseEntered:(NSEvent*)event { (void)event; [app pointerChanged]; }
- (void)mouseMoved:(NSEvent*)event { (void)event; [app pointerChanged]; }
- (void)mouseExited:(NSEvent*)event {
    (void)event;
    [NSCursor.arrowCursor set];
    if (app->model->view.face == Face::Settings) { [app pointerChanged]; return; }
    // Let the pointer cross between the attached toolbar and the card.
    [app performSelector:@selector(pointerChanged) withObject:nil afterDelay:0.08];
}
- (void)rightMouseDown:(NSEvent*)event { [app quickMenu:event inView:self]; }
- (void)mouseDown:(NSEvent*)event {
    auto owner = app;
    if (event.modifierFlags & NSEventModifierFlagControl) {
        [self rightMouseDown:event];
        return;
    }
    [self.window makeFirstResponder:self];
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    pressed = drawing->hit(p.x, p.y);
    if (!isBar && event.clickCount == 2 && drawing->togglesOnDoubleClick(p.x, p.y, owner->model->view.face)) {
        pressed = {};
        [owner activate:{Action::ToggleCompact, -1, {}}];
    } else if (pressed.action == Action::ReorderAccount) {
        const auto i = pressed.index;
        grab = p.y - drawing->cards.at(i).y - owner->model->view.reorder.offset(i);
        owner->model->view.reorder.begin(owner->model->config.rows.size(), i);
        [owner animate];
    }
    [owner pointerChanged];
}
- (void)mouseDragged:(NSEvent*)event {
    auto owner = app;
    if (owner->model->view.reorder.dragging() && !drawing->cards.empty()) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        owner->model->view.reorder.move(p.y - drawing->cards.front().y, grab, steadyMillis());
        [owner arrange];
    } else [owner pointerChanged];
}
- (void)mouseUp:(NSEvent*)event {
    auto owner = app;
    const Hit down = pressed;
    pressed = {};
    [owner pointerChanged];
    auto& drag = owner->model->view.reorder;
    if (drag.dragging()) {
        owner->model->commitAccountReorder(steadyMillis());
        [owner arrange];
    } else {
        const NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        const Hit hit = drawing->hit(p.x, p.y);
        if (hit.action == down.action && hit.index == down.index) [owner activate:hit];
    }
}
- (void)cancelOperation:(id)sender {
    (void)sender;
    auto owner = app;
    if (owner->model->view.reorder.dragging()) {
        owner->model->view.reorder.finish(false, steadyMillis());
        pressed = {};
        [owner animate];
        [owner arrange];
    } else if (pressed.action != Action::Surface) {
        pressed = {};
        [owner pointerChanged];
    } else if (owner->model->view.face == Face::Settings) [owner activate:{Action::Done, -1, {}}];
    else [owner closeCard];
}
- (void)keyDown:(NSEvent*)event {
    if (event.keyCode == 53) [self cancelOperation:self];
    else [super keyDown:event];
}
- (void)scrollWheel:(NSEvent*)event {
    auto owner = app;
    auto delta = event.scrollingDeltaY;
    if (owner->model->config.compact && owner->model->view.face == Face::Gadget && fabs(event.scrollingDeltaX) > fabs(delta))
        delta = event.scrollingDeltaX;
    owner->model->view.scroll -= delta * (event.hasPreciseScrollingDeltas ? 1 : 12);
    [owner arrange];
    [owner pointerChanged];
}
- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [app setNeedsThemeUpdate];
}
@end

@implementation MacApp {
    Layout detail;
    id localClicks, globalClicks;
    int64_t nextRefresh;
}
- (void)setNeedsThemeUpdate {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(arrange) object:nil];
    [self performSelector:@selector(arrange) withObject:nil afterDelay:0];
}
- (void)applicationDidFinishLaunching:(NSNotification*)notification {
    (void)notification;
    card = [GadgetView new];
    card->app = self;
    card->drawing = &layout;
    auto effect = [NSVisualEffectView new];
    effect.material = NSVisualEffectMaterialPopover;
    effect.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    effect.state = NSVisualEffectStateActive;
    [effect addSubview:card];
    card.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    bar = [GadgetView new];
    bar->app = self;
    bar->isBar = YES;
    bar->drawing = &toolbar;
    barPanel = panel(bar, YES);
    DrawingView* tip = [DrawingView new];
    tip->drawing = &detail;
    tooltip = panel(tip, NO);
    if (model->options.noTray) {
        isolatedPanel = panel(effect, YES);
        [self arrange];
        [isolatedPanel center];
        [isolatedPanel orderFrontRegardless];
    } else {
        statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSStatusBarButton* button = statusItem.button;
        button.image = [NSImage imageWithSystemSymbolName:@"gauge.medium" accessibilityDescription:@"QuotaGadget"];
        [button.image setTemplate:YES];
        button.target = self;
        button.action = @selector(statusClick:);
        [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
        popover = [NSPopover new];
        popover.behavior = NSPopoverBehaviorTransient;
        popover.delegate = self;
        popover.contentViewController = [NSViewController new];
        popover.contentViewController.view = effect;
        [self arrange];
    }
    if (!fileExists(model->options.config) && !model->options.isolated) [self startJob:DiscoverResult{}];
    [self refresh:NO];
    nextRefresh = nowEpochSeconds() + 300;
    timer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer* t) {
        (void)t;
        if (nowEpochSeconds() >= self->nextRefresh) {
            self->nextRefresh = nowEpochSeconds() + 300;
            [self refresh:NO];
        }
        [self updateClis:NO];
        [self arrange];
    }];
}
- (void)animate {
    if (animation) return;
    animation = [NSTimer timerWithTimeInterval:1./30 repeats:YES block:^(NSTimer* t) {
        bool moving = self->model->view.reorder.advance(steadyMillis());
        bool spinning = self->model->view.signingIn || self->model->view.updatingClis ||
            std::any_of(self->jobs.begin(), self->jobs.end(), [](const auto& job) {
                return std::holds_alternative<FetchResult>(job->result);
            });
        self->model->view.spin = spinning ? std::fmod(self->model->view.spin + 12.f, 360.f) : 0;
        if (!moving && !spinning) {
            [t invalidate];
            self->animation = nil;
        }
        [self arrange];
    }];
    [NSRunLoop.mainRunLoop addTimer:animation forMode:NSRunLoopCommonModes];
}
- (void)arrange {
    if (!card || closing) return;
    auto& state = model->view;
    const auto& config = model->config;
    auto screen = statusItem.button.window.screen ?: card.window.screen ?: NSScreen.mainScreen;
    NSRect work = screen.visibleFrame;
    state.maxWidth = std::max(95., work.size.width - 32);
    state.maxHeight = std::max(94., work.size.height - 62);
    state.now = nowEpochSeconds();
    auto appearance = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    state.light = config.lightTheme([appearance isEqualToString:NSAppearanceNameAqua]);
    NSAppearance* appearanceForTheme = [NSAppearance appearanceNamed:state.light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    if (popover.appearance != appearanceForTheme) popover.appearance = appearanceForTheme;
    layout = makeLayout(config, state);
    if (popover) layout.glass = false;  // AppKit already draws the popover background.
    state.scroll = layout.scroll;
    const NSSize size = NSMakeSize(layout.width, layout.height);
    if (!NSEqualSizes(size, card.frame.size)) {
        popover.contentSize = size;
        [isolatedPanel setContentSize:size];
        [card setFrame:NSMakeRect(0, 0, size.width, size.height)];
    }
    card.needsDisplay = YES;
    statusItem.button.toolTip = stringValue(formatTraySummary(config.rows, state.now));
    [self pointerChanged];
}
- (void)pointerChanged {
    if (menuPanel.visible || !card.window.visible || (!popover.shown && !isolatedPanel.visible) || closing) {
        hideChild(barPanel);
        hideChild(tooltip);
        return;
    }
    auto& state = model->view;
    const auto& config = model->config;
    NSPoint mouse = NSEvent.mouseLocation;
    NSPoint inCard = [card convertPoint:[card.window convertPointFromScreen:mouse] fromView:nil];
    const bool inside = NSPointInRect(inCard, card.bounds);
    const bool inBar = barPanel.visible && NSPointInRect(mouse, barPanel.frame);
    const auto hit = inside ? layout.hit(inCard.x, inCard.y) : Hit{};
    const auto tip = hit.action == Action::UpdateClis && state.manualUpdateFeedback && !state.cliUpdateStatus.empty()
        ? std::wstring_view(state.cliUpdateStatus) : hit.tip;
    card.toolTip = tip.empty() ? nil : stringValue(tip);
    if (state.setPointer(hit, card->pressed)) {
        layout = makeLayout(config, state);
        if (popover) layout.glass = false;
        card.needsDisplay = YES;
    }
    const NSRect owner = [card.window convertRectToScreen:[card convertRect:card.bounds toView:nil]];
    const NSRect work = card.window.screen.visibleFrame;
    auto cursorAction = hit.action;
    if (state.face == Face::Gadget && !config.compact && (inside || inBar)) {
        const NSPoint p = [bar convertPoint:[barPanel convertPointFromScreen:mouse] fromView:nil];
        auto action = inBar ? toolbar.hit(p.x, p.y).action : Action::Surface;
        if (inBar) cursorAction = action;
        toolbar = makeHoverBarLayout(state.light, true, config.compact, state.spin, action);
        NSRect r = NSMakeRect(std::clamp(NSMaxX(owner) - toolbar.width, NSMinX(work), NSMaxX(work) - toolbar.width),
                              std::max(NSMinY(work), NSMinY(owner) - toolbar.height), toolbar.width, toolbar.height);
        [barPanel setFrame:r display:YES];
        if (!barPanel.parentWindow) [card.window addChildWindow:barPanel ordered:NSWindowAbove];
        [barPanel orderFront:nil];
        bar.needsDisplay = YES;
    } else hideChild(barPanel);
    if (state.reorder.dragging()) [NSCursor.closedHandCursor set];
    else if (inside || inBar) {
        NSCursor* cursor = cursorAction == Action::ReorderAccount ? NSCursor.openHandCursor :
            cursorAction == Action::Surface || cursorAction == Action::Detail ? NSCursor.arrowCursor : NSCursor.pointingHandCursor;
        [cursor set];
    }
    const int hovered = state.hoveredRow;
    if (hovered >= 0 && static_cast<size_t>(hovered) < config.rows.size()) {
        detail = makeMacTooltipLayout(formatAccountTooltip(config.rows[hovered], state.now), state.light,
                                      NSWidth(work), NSHeight(work));
        const auto size = CGSizeMake(detail.width, detail.height);
        const auto origin = macTooltipOrigin(owner, work, size, config.compact);
        [tooltip setFrame:{origin, size} display:YES];
        if (!tooltip.parentWindow) [card.window addChildWindow:tooltip ordered:NSWindowAbove];
        [tooltip orderFront:nil];
        tooltip.contentView.needsDisplay = YES;
    } else hideChild(tooltip);
}
- (void)showCard {
    if (popover && !popover.shown) {
        [self arrange];
        [popover showRelativeToRect:statusItem.button.bounds ofView:statusItem.button preferredEdge:NSMinYEdge];
    }
    [card.window makeFirstResponder:card];
}
- (void)closeCard {
    [popover performClose:nil];
    if (isolatedPanel) [NSApp terminate:nil];
}
- (void)popoverDidClose:(NSNotification*)notification {
    (void)notification;
    model->view.reorder.clear();
    card->pressed = {};
    model->view.setPointer({});
    model->view.manualUpdateFeedback = false;
    [self hideQuickMenu];
    hideChild(tooltip);
    hideChild(barPanel);
}
- (void)statusClick:(id)sender {
    (void)sender;
    NSEvent* event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        [self quickMenu:event inView:statusItem.button];
    } else if (popover.shown) [self closeCard];
    else [self showCard];
}
- (void)quickMenu:(NSEvent*)event inView:(NSView*)source {
    [self hideQuickMenu];
    const NSRect work = source.window.screen.visibleFrame;
    const NSRect button = [source.window convertRectToScreen:[source convertRect:source.bounds toView:nil]];
    const NSPoint anchor = source == statusItem.button ? NSMakePoint(NSMinX(button), NSMinY(button))
                                                       : [source.window convertPointToScreen:event.locationInWindow];
    hideChild(tooltip);
    hideChild(barPanel);
    menuLayout = makeMacPopupMenuLayout(macQuickMenu(model->config.compact), model->view.light);
    menuLayout.glass = false;
    auto view = [[QuickMenuView alloc] initWithFrame:NSMakeRect(0, 0, menuLayout.width, menuLayout.height)];
    view->app = self;
    view->drawing = &menuLayout;
    auto effect = [[NSVisualEffectView alloc] initWithFrame:view.bounds];
    effect.material = NSVisualEffectMaterialMenu;
    effect.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    effect.state = NSVisualEffectStateActive;
    effect.wantsLayer = YES;
    effect.layer.cornerRadius = menuLayout.cornerRadius;
    effect.layer.masksToBounds = YES;
    [effect addSubview:view];
    menuPanel = panel(effect, YES, [QuickMenuPanel class]);
    menuPanel.appearance = [NSAppearance appearanceNamed:menuLayout.light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    menuPanel.level = NSPopUpMenuWindowLevel;
    menuPanel.acceptsMouseMovedEvents = YES;
    const CGFloat x = std::clamp(anchor.x, NSMinX(work), std::max(NSMinX(work), NSMaxX(work) - menuLayout.width));
    const CGFloat y = std::clamp(anchor.y - menuLayout.height, NSMinY(work), std::max(NSMinY(work), NSMaxY(work) - menuLayout.height));
    [menuPanel setFrameOrigin:NSMakePoint(x, y)];
    if (popover.shown || isolatedPanel.visible) [card.window addChildWindow:menuPanel ordered:NSWindowAbove];
    [menuPanel makeKeyAndOrderFront:nil];
    [menuPanel makeFirstResponder:view];
    const auto clicks = NSEventMaskLeftMouseDown | NSEventMaskRightMouseDown | NSEventMaskOtherMouseDown;
    localClicks = [NSEvent addLocalMonitorForEventsMatchingMask:clicks handler:^NSEvent*(NSEvent* e) {
        if (e.window != self->menuPanel) [self hideQuickMenu];
        return e;
    }];
    globalClicks = [NSEvent addGlobalMonitorForEventsMatchingMask:clicks handler:^(NSEvent*) { [self hideQuickMenu]; }];
}
- (void)hideQuickMenu {
    if (localClicks) [NSEvent removeMonitor:localClicks];
    if (globalClicks) [NSEvent removeMonitor:globalClicks];
    localClicks = globalClicks = nil;
    hideChild(menuPanel);
    menuPanel = nil;
}
- (void)applicationDidResignActive:(NSNotification*)notification {
    (void)notification;
    [self hideQuickMenu];
}
- (void)activate:(Hit)hit {
    switch (hit.action) {
    case Action::Refresh: [self refresh:YES]; break;
    case Action::ToggleCompact:
        model->toggleSetting(model->config.compact);
        [[fallthrough]];
    case Action::Settings:
    case Action::Done:
        model->view.setFace(hit.action == Action::Settings ? Face::Settings : Face::Gadget);
        model->view.reorder.clear();
        [self showCard];
        break;
    case Action::Remove:
        model->removeAccountRow(hit.index);
        break;
    case Action::AddCodex: [self add:ProviderKind::Codex]; break;
    case Action::AddClaude: [self add:ProviderKind::Claude]; break;
    case Action::AddAntigravity: [self add:ProviderKind::Antigravity]; break;
    case Action::Cancel:
        for (const auto& j : jobs)
            if (std::holds_alternative<AddAccountResult>(j->result)) j->cancel.requestStop();
        model->view.status = L"Cancelling sign-in…";
        break;
    case Action::ToggleStartup:
        model->toggleStartup(setLaunchAtStartup, L"Check Login Items in System Settings.");
        break;
    case Action::ThemeAuto:
    case Action::ThemeDark:
    case Action::ThemeLight:
        model->setTheme(hit.action, true);
        break;
    case Action::AutoUpdateClis:
        model->toggleAutoUpdate();
        break;
    case Action::UpdateClis: [self updateClis:YES]; break;
    case Action::Hide: [self closeCard]; return;
    case Action::Quit: [NSApp terminate:nil]; return;
    default: return;
    }
    [self arrange];
}
- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication*)sender {
    (void)sender;
    closing = true;
    [self hideQuickMenu];
    [timer invalidate];
    [animation invalidate];
    for (const auto& job : jobs) job->cancel.requestStop();
    return jobs.empty() ? NSTerminateNow : NSTerminateLater;
}
@end
