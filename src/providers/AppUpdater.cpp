#include "AppUpdater.h"
#include "core/Scheduler.h"
#include "core/Version.h"

namespace qg::appUpdate {
namespace {
constexpr std::string_view base = "https://github.com/TomGuo15/QuotaGadget/releases/download/";
std::wstring assetUrl(const Json& release, std::string_view name) {
    std::wstring url;
    for (const auto& asset : release["assets"].items()) {
        if (asset["name"].stringView() != name) continue;
        const auto link = asset["browser_download_url"].stringView();
        if (!url.empty() || !link.starts_with(base)) return {};
        auto rest = link.substr(base.size());
        auto slash = rest.find('/');
        if (slash == rest.npos || rest.substr(0, slash) != release["tag_name"].stringView() ||
            rest.substr(slash + 1) != name) return {};
        url = utf8ToWide(link);
    }
    return url;
}
std::string_view checksum(std::string_view lines) {
    std::string_view result;
    while (!lines.empty()) {
        auto end = lines.find('\n');
        auto line = lines.substr(0, end);
        lines.remove_prefix(end == lines.npos ? lines.size() : end + 1);
        if (line.ends_with('\r')) line.remove_suffix(1);
        if (line.size() < 66 || line[64] != ' ' || (line[65] != ' ' && line[65] != '*') ||
            line.substr(66) != assetName) continue;
        if (!result.empty()) return {};
        result = line.substr(0, 64);
        if (result.find_first_not_of("0123456789abcdefABCDEF") != result.npos) return {};
    }
    return result;
}
}
Result run(CancelToken stop, const std::wstring& target, decltype(&httpsGetRaw) get) {
    auto fetch = [&](std::wstring_view url, size_t cap, const wchar_t* headers = L"") {
        if (stop.stop_requested()) return RawHttpReply{};
        return get(url, headers, cap, stop, 15000, 60000);
    };
    auto release = fetch(L"https://api.github.com/repos/TomGuo15/QuotaGadget/releases/latest", 262144,
                         L"Accept: application/vnd.github+json").json();
    if (release.status != 200) return Result::Failed;
    const auto& data = release.data;
    if (data["draft"].flag(true) || data["prerelease"].flag(true)) return Result::Current;
    auto version = data["tag_name"].stringView();
    if (version.starts_with('v') || version.starts_with('V')) version.remove_prefix(1);
    if (!cliUpdate::validSemVer(version)) return Result::Failed;
    if (cliUpdate::compareSemVer(version, appVersion) <= 0) return Result::Current;
    const auto sums = assetUrl(data, "SHA256SUMS.txt"), asset = assetUrl(data, assetName);
    if (sums.empty() || asset.empty()) return Result::Failed;
    AppInstall stage(target);
    if (!stage.prepare()) return Result::NotWritable;
    auto manifest = fetch(sums, 65536);
    const auto hash = checksum(manifest.body);
    if (manifest.status != 200 || hash.empty()) return Result::Failed;
    auto binary = fetch(asset, 16 * 1024 * 1024);
    if (binary.status != 200 || binary.body.size() < 65536 || stop.stop_requested()) return Result::Failed;
#ifdef _WIN32
    if (!binary.body.starts_with("MZ")) return Result::Failed;
#endif
    unsigned char digest[32];
    if (!sha256(binary.body, digest)) return Result::Failed;
    constexpr char hex[] = "0123456789abcdef";
    for (size_t i = 0; i < hash.size(); ++i) {
        char c = hash[i];
        if (c >= 'A' && c <= 'F') c += 'a' - 'A';
        if (c != hex[(digest[i / 2] >> (i % 2 ? 0 : 4)) & 15]) return Result::Failed;
    }
    return stage.replace(binary.body, stop) ? Result::Installed : Result::Failed;
}
}
