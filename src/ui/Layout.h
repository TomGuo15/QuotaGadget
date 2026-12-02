#pragma once
#include "core/Config.h"
#include "Theme.h"
#include <array>
#include "Reorder.h"

namespace qg {

enum class Face { Gadget, Settings };
enum class Action {
    Surface,
    Refresh,
    Settings,
    ToggleCompact,
    Done,
    ReorderAccount,
    Detail,
    Remove,
    AddCodex,
    AddClaude,
    AddAntigravity,
    Cancel,
    AlwaysOnTop,
    ToggleStartup,
    ThemeAuto,
    ThemeDark,
    ThemeLight,
    AutoUpdateClis,
    UpdateClis,
    Hide,
    Show,
    Quit
};

struct Hit {
    Action action = Action::Surface;
    int index = -1;
    std::wstring_view tip;
};

struct View {
    Face face = Face::Gadget;
    bool light = false, signingIn = false, hovered = false;
    Action hoveredAction = Action::Surface, pressedAction = Action::Surface;
    int hoveredIndex = -1, pressedIndex = -1, hoveredRow = -1;
    bool setPointer(Hit target, Hit down = {});
    std::wstring_view tooltip(Hit target) const;
    void setFace(Face next);
    ProviderKind signingInProvider = ProviderKind::Codex;
    bool manualUpdateFeedback = false;
    std::wstring status;
    std::wstring cliUpdateStatus;
    bool updatingClis = false, cliUpdateAvailable = true;
    ReorderState reorder;
    float spin = 0, scroll = 0, maxHeight = 960, maxWidth = 1920;
    int64_t now = 0;
};
struct Rect {
    float x{}, y{}, w{}, h{};
    bool contains(float px, float py) const;
};
enum class Mark {
    Box,
    Shadow,
    Text,
    Codex,
    Claude,
    Antigravity,
    Refresh,
    Gear,
    Collapse,
    Expand,
    Close,
    Back,
    Grip,
    TrayDark,
    TrayLight,
    Arc
};
enum class Align { Left, Center, Right };
struct Item {
    Item();
    Item(const Item&);
    Item(Item&&) noexcept;
    Item& operator=(const Item&);
    Item& operator=(Item&&) noexcept;
    ~Item();
    Mark mark{};
    Rect rect;
    Ink ink{};
    float radius{}, opacity = 1, size = 12, angle{};
    bool clipped{}, bold{};
    Align align{};
    std::wstring text;
    bool mono{};
    bool wrap{};
    float sweep{}, fraction{};
    std::optional<uint32_t> rgb;
};
struct Region {
    Rect rect;
    Hit hit;
    bool clipped{};
};
struct Layout {
    Layout();
    Layout(Layout&&) noexcept;
    Layout& operator=(Layout&&) noexcept;
    ~Layout();
    float width = 286, height{}, maxScroll{}, scroll{};
    bool light{}, glass = true;
    float cornerRadius = 16;
    Rect viewport;
    std::vector<Item> items;
    std::vector<Region> regions;
    std::vector<Rect> cards;
    Hit hit(float x, float y) const;
    bool togglesOnDoubleClick(float x, float y, Face face) const;
};
Layout makeLayout(const AppConfig&, const View&);

struct MenuItem {
    Action action;
    const wchar_t* label;
    bool checked = false;
    bool destructive = false;
};
using MenuItems = std::array<MenuItem, 6>;
MenuItems buildWidgetContextMenu(bool compact);
MenuItems buildTrayContextMenu(bool visible, bool compact);
std::wstring formatAccountTooltip(const AccountRow&, int64_t now);
std::wstring formatTraySummary(const std::vector<AccountRow>&, int64_t now, size_t maxChars = 127);
std::wstring quotaWindowLabel(std::string_view name);
Layout makeSettingsLayout(const AppConfig&, const View&);

} // namespace qg
