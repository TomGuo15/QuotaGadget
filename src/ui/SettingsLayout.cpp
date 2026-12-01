#include "LayoutBuilder.h"
#include "core/Version.h"

namespace qg {

namespace {
std::wstring footerText(const View& v) {
    if (!v.cliUpdateAvailable) return std::wstring(appVersionWide);
    std::wstring_view status = v.cliUpdateStatus;
    if (v.updatingClis) status = L"Checking…";
    else if (status.empty()) status = L"Update";
    else if (status == L"CLIs up to date") status = L"Up to date";
    else if (status == L"Run installer to update") status = L"Run installer";
    else if (status == L"Move to Applications to update") status = L"Move to Applications";
    else if (status.ends_with(L"check failed")) status = L"Check failed";
    return joinText({appVersionWide, L" · ", status});
}

struct SettingsBuilder : Builder {
    const AppConfig& cfg;
    const View& v;
    SettingsBuilder(const AppConfig& config, const View& view) : Builder(view.light), cfg(config), v(view) {}
    void accountRow(int i, bool lifted) {
        const auto& row = cfg.rows[static_cast<size_t>(i)];
        auto r = out.cards[static_cast<size_t>(i)];
        r.y += v.reorder.offset(i);
        if (lifted) add(Mark::Shadow, r, Ink::Elevated, 8);
        box(r, lifted ? Ink::Elevated : Ink::Tonal, 8);
        add(Mark::Grip, {20, r.y + 6, 16, 22}, Ink::Secondary);
        add(providerMark(row.account.provider), {43, r.y + 9, 16, 16});
        text({67, r.y, 169, 34}, utf8ToWide(shortAccountLabel(cfg.rows, static_cast<size_t>(i))), 12, Ink::Primary,
             true);
        region(r, Action::ReorderAccount, {}, i);
        Rect remove{240, r.y + 4, 28, 26};
        add(Mark::Close, remove, Ink::Secondary);
        region(remove, Action::Remove, L"Remove account", i);
    }
    void themeRow(float y) {
        struct ThemeChoice { const wchar_t* name; Action action; };
        static constexpr ThemeChoice choices[] = {
            {L"Auto", Action::ThemeAuto}, {L"Dark", Action::ThemeDark}, {L"Light", Action::ThemeLight},
        };
        const auto selected = cfg.theme == "dark" ? Action::ThemeDark :
                              cfg.theme == "light" ? Action::ThemeLight : Action::ThemeAuto;
        text({16, y, 62, 34}, L"Theme");
        Rect group{101, y + 4, 171, 26};
        box(group, Ink::Tonal, 8);
        const float width = (group.w - 5) / std::size(choices);
        for (size_t j = 0; j < std::size(choices); ++j) {
            Rect r{group.x + 2 + static_cast<float>(j) * width, group.y + 2, width, 22};
            const bool chosen = choices[j].action == selected;
            if (chosen) box(r, Ink::Elevated, 6);
            text(r, choices[j].name, 11, chosen ? Ink::Primary : Ink::SecondaryText, chosen, Align::Center);
            region(r, choices[j].action);
        }
    }
    void preference(float y, const wchar_t* label, bool on, Action action) {
        text({16, y, 208, 34}, label);
        box({240, y + 8, 32, 18}, on ? Ink::Accent : Ink::Track, 9);
        box({on ? 256.0f : 243.0f, y + 11, 12, 12}, on && !v.light ? Ink::DarkInk : Ink::White, 6);
        box({16, y + 33, 256, 1}, Ink::Divider);
        region({16, y, 256, 34}, action);
    }
    void button(Rect rect, const wchar_t* label, Action action, bool enabled = true) {
        chip(rect, label, enabled ? Ink::Primary : Ink::Secondary);
        if (enabled) region(rect, action);
    }
    void settings() {
        text({16, 10, 150, 29}, L"Settings", 20, Ink::Primary, true);
        button({220, 12, 52, 25}, L"Done", Action::Done);
        clipped = true;
        float y = 50;
        const int lifted = v.reorder.lifted(), count = static_cast<int>(cfg.rows.size());
        for (int i = 0; i < count; ++i) {
            out.cards.push_back({14, y, 258, ReorderState::height});
            if (i != lifted) accountRow(i, false);
            y += ReorderState::pitch;
        }
        if (lifted >= 0 && lifted < count) accountRow(lifted, true);
        if (cfg.rows.empty()) {
            text({16, y, 250, 22}, L"No accounts", 12, Ink::SecondaryText);
            y += 22;
        } else y -= ReorderState::pitch - ReorderState::height;
        y += 6;
        const bool hasAg = cfg.hasAntigravity();
        struct AddButton { float width; const wchar_t* label; Action action; };
        static constexpr AddButton buttons[] = {
            {69, L"+ Codex", Action::AddCodex}, {74, L"+ Claude", Action::AddClaude},
            {103, L"+ Antigravity", Action::AddAntigravity},
        };
        float x = 14;
        for (const auto& add : buttons) {
            const bool alreadyAdded = add.action == Action::AddAntigravity && hasAg;
            button({x, y, add.width, 27}, alreadyAdded ? L"Antigravity ✓" : add.label, add.action,
                   !v.signingIn && !alreadyAdded);
            x += add.width + 6;
        }
        y += 27;
        if (v.signingIn || !v.status.empty()) {
            y += 4;
            const std::wstring_view status = v.status.empty() ? L"Signing in…" : std::wstring_view(v.status);
            text({16, y, v.signingIn ? 186.f : 250.f, 27}, status, 11, Ink::SecondaryText);
            if (v.signingIn) button({214, y, 58, 25}, L"Cancel", Action::Cancel);
            y += 27;
        }
        y += 12;
#ifdef __APPLE__
        constexpr auto startupLabel = L"Launch at login";
#else
        constexpr auto startupLabel = L"Start with Windows";
        preference(y, L"Always on top", cfg.alwaysOnTop, Action::AlwaysOnTop);
        y += 34;
#endif
        preference(y, startupLabel, cfg.launchAtStartup, Action::ToggleStartup);
        y += 34;
        preference(y, L"Auto-update", cfg.autoUpdateClis, Action::AutoUpdateClis);
        y += 34;
        themeRow(y);
        y += 34 + 14;
#ifdef __APPLE__
        Rect update{16, y, 202, 24}, quit{226, y, 46, 24};
#else
        Rect update{16, y, 162, 24}, hide{184, y, 40, 24}, quit{230, y, 42, 24};
        text(hide, L"Hide", 11, Ink::SecondaryText, false, Align::Right);
        region(hide, Action::Hide);
#endif
        text(update, footerText(v), 11, Ink::SecondaryText);
        if (v.cliUpdateAvailable && !v.updatingClis) region(update, Action::UpdateClis);
        text(quit, L"Quit", 11, Ink::SecondaryText, false, Align::Right);
        region(quit, Action::Quit);
        vertical(44, y + 38, v);
    }
};
} // namespace

Layout makeSettingsLayout(const AppConfig& config, const View& view) {
    SettingsBuilder builder(config, view);
    builder.settings();
    return std::move(builder.out);
}

} // namespace qg
