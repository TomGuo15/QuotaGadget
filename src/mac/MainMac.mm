#import "MacApp.h"
#include "RendererMac.h"
#import <CoreServices/CoreServices.h>
#import <QuartzCore/CALayer.h>
#include "platform/System.h"
#include <algorithm>
#include <cmath>

using namespace qg;

@interface InteractivePanel : NSPanel
@end
@implementation InteractivePanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

namespace {
NSString* stringValue(std::wstring_view s) {
    const auto bytes = wideToUtf8(s);
    return [[NSString alloc] initWithBytes:bytes.data() length:bytes.size() encoding:NSUTF8StringEncoding];
}
NSPanel* panel(NSView* content, BOOL interactive) {
    Class panelClass = interactive ? [InteractivePanel class] : [NSPanel class];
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
Layout cardLayout(const AppConfig& config, const View& state) {
    auto layout = makeLayout(config, state);
    // Native glass supplies the background through 88%. Tint above it up to solid,
    // or retain a single alpha step at zero so the window still receives input.
    layout.glass = state.face == Face::Gadget && (config.opacity == 0 || config.opacity > 88);
    if (layout.glass) layout.glassOpacity = config.opacity == 0 ? 1.f / 255.f : (config.opacity - 88) / 12.f;
    return layout;
}
NSPoint menuOrigin(NSPoint anchor, NSRect work, const Layout& menu, NSWindow* compactCard) {
    CGFloat y = anchor.y - menu.height;
    if (compactCard) {
        y = NSMinY(compactCard.frame) - 6 - menu.height;
        if (y < NSMinY(work)) y = NSMaxY(compactCard.frame) + 6;
    }
    return NSMakePoint(std::clamp(anchor.x, NSMinX(work), std::max(NSMinX(work), NSMaxX(work) - menu.width)),
                       std::clamp(y, NSMinY(work), std::max(NSMinY(work), NSMaxY(work) - menu.height)));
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
- (void)mouseEntered:(NSEvent*)event { [self mouseMoved:event]; }
- (void)keyDown:(NSEvent*)event {
    if (event.keyCode == 53) [self cancelOperation:self];
    else [super keyDown:event];
}
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (tracking) [self removeTrackingArea:tracking];
    tracking = [[NSTrackingArea alloc] initWithRect:NSZeroRect options:NSTrackingInVisibleRect |
        NSTrackingMouseEnteredAndExited | NSTrackingMouseMoved | NSTrackingActiveAlways owner:self userInfo:nil];
    [self addTrackingArea:tracking];
}
@end

@interface MacApp ()
- (void)pointerChangedAt:(NSPoint)mouse;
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
    [(row < 0 ? NSCursor.arrowCursor : NSCursor.pointingHandCursor) set];
    self.needsDisplay = YES;
}
- (void)mouseDragged:(NSEvent*)event { [self mouseMoved:event]; }
- (void)mouseExited:(NSEvent*)event {
    (void)event;
    drawing->items.front().rect = {};
    [NSCursor.arrowCursor set];
    self.needsDisplay = YES;
}
- (void)mouseDown:(NSEvent*)event { pressed = [self hitForEvent:event]; }
- (void)mouseUp:(NSEvent*)event {
    const auto hit = [self hitForEvent:event];
    const bool activate = self.window.visible && hit.index >= 0 && hit.index == pressed.index;
    pressed = {};
    if (activate) {
        auto owner = app;
        if (hit.action != Action::UseReset) [owner hideQuickMenu];
        [owner activate:hit];
    }
}
- (void)cancelOperation:(id)sender { (void)sender; pressed = {}; [app hideQuickMenu]; }
@end

@interface GadgetView : TrackedView {
@public
    BOOL isBar;
    bool trackingPress, moved;
    NSPoint start, originAtPress;
    Hit pressed;
    float grab;
}
@end
@implementation GadgetView
- (void)mouseMoved:(NSEvent*)event { [app pointerChangedAt:[self.window convertPointToScreen:event.locationInWindow]]; }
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
    trackingPress = true;
    moved = false;
    start = [self.window convertPointToScreen:event.locationInWindow];
    originAtPress = self.window.frame.origin;
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    pressed = drawing->hit(p.x, p.y);
    if (pressed.action == Action::SetOpacity) {
        owner->model->beginOpacity(p.x);
        [owner arrange];
    } else if (pressed.action == Action::ReorderAccount) {
        const auto i = pressed.index;
        grab = p.y - drawing->cards.at(i).y - owner->model->view.reorder.offset(i);
        owner->model->view.reorder.begin(owner->model->config.rows.size(), i);
        [owner animate];
    }
    [self mouseMoved:event];
}
- (void)mouseDragged:(NSEvent*)event {
    if (!trackingPress) return;
    auto owner = app;
    if (pressed.action == Action::SetOpacity) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        if (owner->model->dragOpacity(p.x)) [owner arrange];
    } else if (owner->model->view.reorder.dragging() && !drawing->cards.empty()) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        owner->model->view.reorder.move(p.y - drawing->cards.front().y, grab, steadyMillis());
        [owner arrange];
    } else if (!isBar && (owner->model->view.face == Face::Gadget || pressed.action == Action::Surface)) {
        const NSPoint now = [self.window convertPointToScreen:event.locationInWindow];
        const CGFloat dx = now.x - start.x, dy = now.y - start.y;
        if (!moved && std::abs(dx) <= 4 && std::abs(dy) <= 4) return;
        moved = true;
        [self.window setFrameOrigin:NSMakePoint(originAtPress.x + dx, originAtPress.y + dy)];
        [owner pointerChanged];
    } else [self mouseMoved:event];
}
- (void)mouseUp:(NSEvent*)event {
    if (!trackingPress) return;
    trackingPress = false;
    auto owner = app;
    const Hit down = pressed;
    pressed = {};
    if (down.action == Action::SetOpacity) {
        NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        owner->model->dragOpacity(p.x);
        owner->model->finishOpacity(true);
        [owner arrange];
        [self mouseMoved:event];
        return;
    }
    if (moved) {
        moved = false;
        owner->placedTopLeft.reset();
        [owner arrange];
        const NSRect frame = self.window.frame;
        owner->model->config.left = NSMinX(frame);
        owner->model->config.top = NSMaxY(NSScreen.screens.firstObject.frame) - NSMaxY(frame);
        owner->model->saveConfigChecked();
        return;
    }
    [self mouseMoved:event];
    auto& drag = owner->model->view.reorder;
    if (drag.dragging()) {
        owner->model->commitAccountReorder(steadyMillis());
        [owner arrange];
    } else {
        const NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
        const Hit hit = drawing->hit(p.x, p.y);
        if (hit.action == down.action && hit.index == down.index) {
            if (!isBar && event.clickCount == 2 && drawing->togglesOnDoubleClick(p.x, p.y, owner->model->view.face))
                [owner activate:{Action::ToggleCompact, -1, {}}];
            else [owner activate:hit];
        }
    }
}
- (void)cancelOperation:(id)sender {
    (void)sender;
    auto owner = app;
    if (moved) [self.window setFrameOrigin:originAtPress];
    if (pressed.action == Action::SetOpacity) owner->model->finishOpacity(false);
    if (owner->model->view.reorder.dragging()) {
        owner->model->view.reorder.finish(false, steadyMillis());
        [owner animate];
    } else if (!trackingPress) {
        if (owner->model->view.face == Face::Settings) [owner activate:{Action::Done, -1, {}}];
        else [owner setCardVisible:NO];
        return;
    }
    trackingPress = moved = false;
    pressed = {};
    [owner arrange];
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
    NSVisualEffectView* cardEffect;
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
    NSView* container = [NSView new];
    container.wantsLayer = YES;
    container.layer.masksToBounds = YES;
    cardEffect = [NSVisualEffectView new];
    cardEffect.material = NSVisualEffectMaterialPopover;
    cardEffect.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    cardEffect.state = NSVisualEffectStateActive;
    [container addSubview:cardEffect];
    [container addSubview:card];
    card.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    cardEffect.autoresizingMask = card.autoresizingMask;
    cardPanel = panel(container, YES);
    cardPanel.level = model->config.alwaysOnTop ? NSFloatingWindowLevel : NSNormalWindowLevel;
    cardPanel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary;
    bar = [GadgetView new];
    bar->app = self;
    bar->isBar = YES;
    bar->drawing = &toolbar;
    barPanel = panel(bar, YES);
    DrawingView* tip = [DrawingView new];
    tip->drawing = &detail;
    tooltip = panel(tip, NO);
    if (!model->options.noTray) {
        statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
        NSStatusBarButton* button = statusItem.button;
        button.image = [NSImage imageWithSystemSymbolName:@"gauge.medium" accessibilityDescription:@"QuotaGadget"];
        [button.image setTemplate:YES];
        button.target = self;
        button.action = @selector(statusClick:);
        [button sendActionOn:NSEventMaskLeftMouseUp | NSEventMaskRightMouseUp];
    }
    [self arrange];
    // Login Items launches the app with an Apple event instead of the --startup argument.
    auto event = NSAppleEventManager.sharedAppleEventManager.currentAppleEvent;
    const bool startup = model->options.startup || (event.eventID == kAEOpenApplication &&
        [event paramDescriptorForKeyword:keyAEPropData].enumCodeValue == keyAELaunchedAsLogInItem);
    if (!(startup && model->config.launchAtStartup && model->config.hidden && statusItem)) {
        if (model->config.hidden && !startup) {
            model->config.hidden = false;
            model->saveConfigChecked();
        }
        [cardPanel orderFrontRegardless];
        [cardPanel makeFirstResponder:card];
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
        [self arrange];
    }];
    [self scheduleAppUpdate];
}
- (void)animate {
    if (animation) return;
    animation = [NSTimer timerWithTimeInterval:1./30 repeats:YES block:^(NSTimer* t) {
        bool moving = self->model->view.reorder.advance(steadyMillis());
        bool spinning = self->model->view.resetting || self->model->view.signingIn || self->model->view.updatingApp ||
            std::ranges::any_of(self->jobs, [](const auto& job) {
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
    if (!cardPanel || closing) return;
    auto& state = model->view;
    const auto& config = model->config;
    const bool firstLayout = layout.height == 0;
    auto primary = NSScreen.screens.firstObject;
    auto screen = firstLayout ? primary : (cardPanel.screen ?: primary);
    const NSPoint currentTopLeft = NSMakePoint(NSMinX(cardPanel.frame), NSMaxY(cardPanel.frame));
    NSPoint topLeft = currentTopLeft;
    if (firstLayout && config.left && config.top) {
        topLeft = NSMakePoint(*config.left, NSMaxY(primary.frame) - *config.top);
        for (NSScreen* candidate in NSScreen.screens) {
            if (NSMouseInRect(topLeft, candidate.frame, NO)) {
                screen = candidate;
                break;
            }
        }
    }
    NSRect work = screen.visibleFrame;
    state.maxWidth = std::max(95., work.size.width - 32);
    state.maxHeight = std::max(94., work.size.height - 62);
    state.now = nowEpochSeconds();
    auto appearance = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    state.light = config.lightTheme([appearance isEqualToString:NSAppearanceNameAqua]);
    NSAppearance* appearanceForTheme = [NSAppearance appearanceNamed:state.light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    if (cardPanel.appearance != appearanceForTheme) cardPanel.appearance = appearanceForTheme;
    layout = cardLayout(config, state);
    cardEffect.alphaValue = state.face == Face::Settings ? 1.0 : std::min(1.0, config.opacity / 88.0);
    state.scroll = layout.scroll;
    if (firstLayout && (!config.left || !config.top))
        topLeft = NSMakePoint(NSMaxX(work) - layout.width - 20, NSMaxY(work) - 20);
    const bool movedExternally = firstLayout || !placedTopLeft || !anchorTopLeft ||
        std::abs(currentTopLeft.x - placedTopLeft->x) > 0.5 ||
        std::abs(currentTopLeft.y - placedTopLeft->y) > 0.5;
    if (!card->moved && !movedExternally) topLeft = *anchorTopLeft;
    NSRect frame = NSMakeRect(topLeft.x, topLeft.y - layout.height, layout.width, layout.height);
    if (!card->moved) {
        frame.origin.x = std::clamp(frame.origin.x, NSMinX(work), std::max(NSMinX(work), NSMaxX(work) - layout.width));
        frame.origin.y = std::clamp(frame.origin.y, NSMinY(work), std::max(NSMinY(work), NSMaxY(work) - layout.height));
        const NSPoint clampedTopLeft = NSMakePoint(NSMinX(frame), NSMaxY(frame));
        if (movedExternally) anchorTopLeft = clampedTopLeft;
        placedTopLeft = clampedTopLeft;
    }
    const bool resized = !NSEqualSizes(frame.size, cardPanel.frame.size);
    if (!NSEqualRects(frame, cardPanel.frame)) [cardPanel setFrame:frame display:YES];
    const BOOL shadow = state.face == Face::Settings || config.opacity > 0;
    if (resized || cardPanel.contentView.layer.cornerRadius != layout.cornerRadius || cardPanel.hasShadow != shadow) {
        cardPanel.contentView.layer.cornerRadius = layout.cornerRadius;
        cardPanel.hasShadow = shadow;
        [cardPanel invalidateShadow];
    }
    card.needsDisplay = YES;
    statusItem.button.toolTip = stringValue(formatTraySummary(config.rows, 1024));
    [self pointerChanged];
}
- (void)pointerChanged {
    [self pointerChangedAt:NSEvent.mouseLocation];
}
- (void)pointerChangedAt:(NSPoint)mouse {
    if (menuPanel.visible || !cardPanel.visible || card->moved || closing) {
        card.toolTip = nil;
        hideChild(barPanel);
        hideChild(tooltip);
        return;
    }
    auto& state = model->view;
    const auto& config = model->config;
    NSPoint inCard = [card convertPoint:[card.window convertPointFromScreen:mouse] fromView:nil];
    const bool inside = NSPointInRect(inCard, card.bounds);
    const bool inBar = barPanel.visible && NSPointInRect(mouse, barPanel.frame);
    const auto hit = inside ? layout.hit(inCard.x, inCard.y) : Hit{};
    const auto tip = state.tooltip(hit);
    card.toolTip = tip.empty() ? nil : stringValue(tip);
    if (state.setPointer(hit, card->pressed)) {
        layout = cardLayout(config, state);
        card.needsDisplay = YES;
    }
    const NSRect owner = [card.window convertRectToScreen:[card convertRect:card.bounds toView:nil]];
    const NSRect work = card.window.screen.visibleFrame;
    auto cursorAction = hit.action;
    if (state.face == Face::Gadget && !config.compact && (inside || inBar || bar->trackingPress)) {
        const NSPoint p = [bar convertPoint:[barPanel convertPointFromScreen:mouse] fromView:nil];
        auto action = inBar ? toolbar.hit(p.x, p.y).action : Action::Surface;
        if (inBar) cursorAction = action;
        const bool below = NSMaxY(owner) + hoverBarHeight > NSMaxY(work);
        toolbar = makeHoverBarLayout(state.light, below, config.compact, state.spin, action, bar->pressed.action);
        NSRect r = NSMakeRect(std::clamp(NSMaxX(owner) - toolbar.width, NSMinX(work), NSMaxX(work) - toolbar.width),
                              below ? std::max(NSMinY(work), NSMinY(owner) - toolbar.height) : NSMaxY(owner),
                              toolbar.width, toolbar.height);
        [barPanel setFrame:r display:YES];
        if (!barPanel.parentWindow) [card.window addChildWindow:barPanel ordered:NSWindowAbove];
        [barPanel orderFront:nil];
        bar.needsDisplay = YES;
    } else hideChild(barPanel);
    if (state.reorder.dragging()) [NSCursor.closedHandCursor set];
    else if (inside || inBar || bar->trackingPress) {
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
- (void)setCardVisible:(BOOL)visible {
    const bool hidden = !visible;
    if (hidden && card->pressed.action == Action::SetOpacity) model->finishOpacity(false);
    if (statusItem && model->config.hidden != hidden) {
        model->config.hidden = hidden;
        model->saveConfigChecked();
    }
    if (visible) {
        [self arrange];
        [cardPanel orderFrontRegardless];
        [cardPanel makeFirstResponder:card];
        return;
    }
    model->view.reorder.clear();
    if (card->moved) [cardPanel setFrameOrigin:card->originAtPress];
    card->trackingPress = false;
    card->moved = false;
    bar->trackingPress = false;
    card->pressed = {};
    bar->pressed = {};
    card.toolTip = nil;
    model->view.setPointer({});
    model->view.manualUpdateFeedback = false;
    [self hideQuickMenu];
    hideChild(tooltip);
    hideChild(barPanel);
    [cardPanel orderOut:nil];
    if (!statusItem) [NSApp terminate:nil];
}
- (void)statusClick:(id)sender {
    (void)sender;
    NSEvent* event = NSApp.currentEvent;
    if (event.type == NSEventTypeRightMouseUp || (event.modifierFlags & NSEventModifierFlagControl)) {
        [self quickMenu:event inView:statusItem.button];
    } else [self setCardVisible:!cardPanel.visible];
}
- (BOOL)fetchingRow:(const AccountRow*)row {
    return row && std::ranges::any_of(jobs, [&](const auto& job) {
        return mergeRefresh(job->result, row->account, false);
    });
}
- (void)showResetStatus {
    if (model->view.status.empty() || !cardPanel.visible) return;
    const NSRect work = cardPanel.screen.visibleFrame;
    detail = makeMacTooltipLayout(model->view.status, model->view.light, NSWidth(work), NSHeight(work));
    const auto size = CGSizeMake(detail.width, detail.height);
    const auto origin = macTooltipOrigin(cardPanel.frame, work, size, model->config.compact);
    [tooltip setFrame:{origin, size} display:YES];
    if (!tooltip.parentWindow) [cardPanel addChildWindow:tooltip ordered:NSWindowAbove];
    [tooltip orderFront:nil];
    tooltip.contentView.needsDisplay = YES;
}
- (void)quickMenu:(NSEvent*)event inView:(NSView*)source {
    [self hideQuickMenu];
    const BOOL fromStatusItem = source == statusItem.button;
    NSScreen* screen = source.window.screen ?: NSScreen.mainScreen;
    const NSRect work = screen.visibleFrame;
    const NSRect button = [source.window convertRectToScreen:[source convertRect:source.bounds toView:nil]];
    const NSPoint anchor = fromStatusItem ? NSMakePoint(NSMinX(button), NSMinY(button))
                                          : [source.window convertPointToScreen:event.locationInWindow];
    hideChild(tooltip);
    hideChild(barPanel);
    const NSPoint point = [source convertPoint:event.locationInWindow fromView:nil];
    const auto* row = model->selectResetRow(source == card ? layout.hit(point.x, point.y) : Hit{});
    const bool busy = model->view.resetting || [self fetchingRow:row];
    const auto items = fromStatusItem ? buildTrayContextMenu(cardPanel.visible, model->config.compact)
                                      : buildWidgetContextMenu(model->config.compact, row, busy);
    menuLayout = makeMacPopupMenuLayout(items, model->view.light);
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
    menuPanel = panel(effect, YES);
    menuPanel.appearance = [NSAppearance appearanceNamed:menuLayout.light ? NSAppearanceNameAqua : NSAppearanceNameDarkAqua];
    menuPanel.level = NSPopUpMenuWindowLevel;
    menuPanel.acceptsMouseMovedEvents = YES;
    [menuPanel setFrameOrigin:menuOrigin(anchor, work, menuLayout, !fromStatusItem && model->config.compact ? cardPanel : nil)];
    if (!fromStatusItem) [cardPanel addChildWindow:menuPanel ordered:NSWindowAbove];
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
    if (menuPanel.visible) [NSCursor.arrowCursor set];
    hideChild(menuPanel);
    menuPanel = nil;
}
- (void)applicationDidResignActive:(NSNotification*)notification {
    (void)notification;
    [self hideQuickMenu];
}
- (void)activate:(Hit)hit {
    switch (hit.action) {
    case Action::UseReset: {
        const auto* row = model->selectedResetRow();
        if (!row || !canUseSavedReset(*row) || model->view.resetting || [self fetchingRow:row]) {
            [self hideQuickMenu];
            return;
        }
        menuLayout = makeMacPopupMenuLayout(buildResetConfirmation(*row), model->view.light);
        menuLayout.glass = false;
        const NSRect old = menuPanel.frame, work = menuPanel.screen.visibleFrame;
        const auto origin = menuOrigin(NSMakePoint(NSMinX(old), NSMaxY(old)), work, menuLayout,
                                       model->config.compact ? menuPanel.parentWindow : nil);
        [menuPanel setFrame:{origin, {menuLayout.width, menuLayout.height}} display:NO];
        auto content = menuPanel.contentView.subviews.lastObject;
        content.frame = menuPanel.contentView.bounds;
        content.needsDisplay = YES;
        return;
    }
    case Action::ConfirmReset: {
        if (auto task = model->prepareReset([self fetchingRow:model->selectedResetRow()]))
            [self startJob:std::move(*task)];
        return;
    }
    case Action::Refresh: [self refresh:YES]; break;
    case Action::ToggleCompact:
        model->toggleSetting(model->config.compact);
        [[fallthrough]];
    case Action::Settings:
    case Action::Done:
        model->view.setFace(hit.action == Action::Settings ? Face::Settings : Face::Gadget);
        model->view.reorder.clear();
        if (!cardPanel.visible) [self setCardVisible:YES];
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
    case Action::AlwaysOnTop:
        model->toggleSetting(model->config.alwaysOnTop);
        cardPanel.level = model->config.alwaysOnTop ? NSFloatingWindowLevel : NSNormalWindowLevel;
        break;
    case Action::ToggleStartup:
        model->toggleStartup(setLaunchAtStartup, L"Check Login Items in System Settings.");
        break;
    case Action::ThemeAuto:
    case Action::ThemeDark:
    case Action::ThemeLight:
        model->setTheme(hit.action, true);
        break;
    case Action::AutoUpdateApp:
        if (model->toggleSetting(model->config.autoUpdateApp)) [self scheduleAppUpdate];
        break;
    case Action::UpdateApp: [self checkAppUpdate:YES]; break;
    case Action::Hide: [self setCardVisible:NO]; return;
    case Action::Show: [self setCardVisible:YES]; return;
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
    [appUpdateTimer invalidate];
    [animation invalidate];
    for (const auto& job : jobs) job->cancel.requestStop();
    return jobs.empty() ? NSTerminateNow : NSTerminateLater;
}
@end
