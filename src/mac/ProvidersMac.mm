#include "providers/ProviderCommon.h"
#include "platform/Process.h"
#include <filesystem>
#include <ranges>

namespace qg {
namespace {
std::wstring executableIn(std::wstring_view path, std::wstring_view name) {
    for (const auto part : path | std::views::split(L':')) {
        const std::wstring_view dir(part.begin(), part.end());
        if (dir.starts_with(L'/')) {
            auto candidate = joinPath(dir, name);
            if (isExecutable(candidate)) return candidate;
        }
    }
    return {};
}
} // namespace

std::wstring provider::findExecutableOnPath(std::wstring_view name) {
    return executableIn(cliSearchPath(), name);
}

std::wstring provider::findProviderCli(ProviderKind p) {
    const auto name = p == ProviderKind::Codex ? L"codex" : p == ProviderKind::Claude ? L"claude" : L"agy";
    const auto home = environment(L"HOME");
    const bool useSystemPaths = p != ProviderKind::Antigravity ||
                                (home.starts_with(L"/Users/") && isSafeIsolatedPath(home));
    const auto cli = useSystemPaths ? findExecutableOnPath(name) : executableIn(environment(L"PATH"), name);
    if (!cli.empty()) return cli;
    if (p == ProviderKind::Claude) {
        auto local = under(L"HOME", L".local/bin/claude");
        return isExecutable(local) ? local : findDesktopClaude();
    }
    if (p == ProviderKind::Antigravity) {
        auto local = under(L"HOME", L".antigravity/bin/agy");
        if (isExecutable(local)) return local;
        if (!useSystemPaths) return {};
    }
    const std::wstring bundled = p == ProviderKind::Codex ? L"/Applications/Codex.app/Contents/Resources/codex"
                                       : L"/Applications/Antigravity.app/Contents/Resources/app/bin/agy";
    return isExecutable(bundled) ? bundled : std::wstring{};
}

bool provider::desktopManaged(const std::wstring& cli) {
    std::error_code error;
    const auto resolved = std::filesystem::canonical(wideToUtf8(cli), error);
    if (error) return false;
    const auto path = utf8ToWide(resolved.native());
    auto claude = provider::under(L"HOME", L"Library/Application Support/Claude/claude-code");
    return path.find(L".app/Contents/") != path.npos ||
           (!claude.empty() && path.starts_with(claude + L'/'));
}

std::optional<std::string> provider::runCodexUpdate(const std::wstring& cli, const std::wstring& dir,
                                                    CancelToken stop, uint64_t deadline) {
    const auto prefix = parentPath(dir);
    const auto package = joinPath(prefix, L"lib/node_modules/@openai/codex/bin/codex.js");
    std::error_code error;
    if (fileName(dir) == L"bin" && std::filesystem::equivalent(wideToUtf8(cli), wideToUtf8(package), error)) {
        const auto npm = findExecutableOnPath(L"npm");
        if (npm.empty()) return {};
        return runHiddenProcess(npm, ProcessMode::Update, dir, {{L"npm_config_prefix", prefix}},
                                L"install -g @openai/codex@latest", stop, deadline);
    }
    return runHiddenProcess(cli, ProcessMode::Update, dir, {}, L"update", stop, deadline);
}

} // namespace qg
