#include "Types.h"
#include "Error.h"

#include <algorithm>
#include <charconv>
#include <stdexcept>

#ifdef _WINDOWS_
#error "core must not include Win32 headers"
#endif

namespace qg {
namespace {

bool separator(wchar_t ch) {
#ifdef _WIN32
    return ch == L'\\' || ch == L'/';
#else
    return ch == L'/';
#endif
}

} // namespace

bool equalAsciiFolded(std::wstring_view left, std::wstring_view right) {
    const auto fold = [](wchar_t ch) { return ch >= L'A' && ch <= L'Z' ? ch + (L'a' - L'A') : ch; };
    return std::ranges::equal(left, right, {}, fold, fold);
}

void fail(const char* message) {
    throw std::runtime_error(message);
}

void appendNumber(std::wstring& text, uint64_t value, unsigned minDigits) {
    char digits[20]; // UINT64_MAX has 20 decimal digits.
    const auto end = std::to_chars(digits, digits + sizeof(digits), value).ptr;
    const auto length = static_cast<unsigned>(end - digits);
    if (length < minDigits) text.append(minDigits - length, L'0');
    text.append(digits, end);
}

std::wstring_view pathRoot(std::wstring_view path) {
#ifndef _WIN32
    return path.starts_with(L'/') ? path.substr(0, 1) : std::wstring_view{};
#else
    if (path.size() >= 3 && path[1] == L':' && separator(path[2])) return path.substr(0, 3);
    if (path.size() >= 2 && separator(path[0]) && separator(path[1])) {
        const auto serverEnd = path.find_first_of(L"\\/", 2);
        if (serverEnd == path.npos || serverEnd == 2 || serverEnd + 1 == path.size()) return {};
        const auto shareEnd = path.find_first_of(L"\\/", serverEnd + 1);
        if (shareEnd == serverEnd + 1) return {};
        return path.substr(0, shareEnd);
    }
    return {};
#endif
}

std::wstring joinPath(std::wstring_view parent, std::wstring_view child) {
    if (parent.empty() || !pathRoot(child).empty()) return std::wstring(child);
    std::wstring result(parent);
    if (child.empty()) return result;
#ifdef _WIN32
    if (!separator(parent.back())) result += L'\\';
#else
    if (!separator(parent.back())) result += L'/';
#endif
    result += child;
    return result;
}

std::wstring joinText(std::initializer_list<std::wstring_view> parts) {
    size_t length = 0;
    for (const auto text : parts) length += text.size();
    std::wstring result;
    result.reserve(length);
    for (const auto text : parts) result += text;
    return result;
}

std::wstring parentPath(std::wstring_view path) {
    const auto root = pathRoot(path);
    if (!root.empty() && path.size() <= root.size()) return std::wstring(root);
#ifdef _WIN32
    const auto split = path.find_last_of(L"\\/");
#else
    const auto split = path.rfind(L'/');
#endif
    if (split == path.npos) return {};
    return std::wstring(path.substr(0, std::max(split, root.size())));
}

std::wstring_view fileName(std::wstring_view path) {
    if (path == pathRoot(path)) return {};
#ifdef _WIN32
    const auto split = path.find_last_of(L"\\/");
#else
    const auto split = path.rfind(L'/');
#endif
    return path.substr(split == path.npos ? 0 : split + 1);
}

std::wstring_view fileExtension(std::wstring_view path) {
    const auto name = fileName(path);
    const auto dot = name.find_last_of(L'.');
    return dot == name.npos || dot == 0 || name == L".." ? std::wstring_view{} : name.substr(dot);
}

AccountSpec::AccountSpec(ProviderKind provider, std::wstring_view profile)
    : provider(provider), profileDir(profile) {}

QuotaWindow::QuotaWindow(std::string_view name, double usedPercent, int64_t resetEpoch)
    : name(name), usedPercent(usedPercent), resetEpoch(resetEpoch) {}

bool AccountSpec::operator==(const AccountSpec& other) const {
#ifdef _WIN32
    return provider == other.provider && equalAsciiFolded(profileDir, other.profileDir);
#else
    return provider == other.provider && profileDir == other.profileDir;
#endif
}

std::string_view providerName(ProviderKind provider) {
    switch (provider) {
    case ProviderKind::Codex:
        return "Codex";
    case ProviderKind::Claude:
        return "Claude";
    case ProviderKind::Antigravity:
        return "Antigravity";
    }
    fail("Invalid provider");
}

QuotaPeriod quotaPeriod(std::string_view name) {
    const auto separator = name.rfind(' ');
    if (separator != name.npos) name.remove_prefix(separator + 1);
    if (name == "5h") return QuotaPeriod::FiveHour;
    if (name == "Week" || name == "Weekly" || name == "Wk" || name == "7d") return QuotaPeriod::Weekly;
    return QuotaPeriod::Other;
}

std::string_view quotaPool(std::string_view name) {
    if (name == "Gemini" || name.starts_with("Gemini ")) return "Gemini";
    if (name == "Claude" || name.starts_with("Claude ") || name == "Claude/GPT" || name.starts_with("Claude/GPT "))
        return "Claude";
    return {};
}

unsigned quotaWindowOrder(std::string_view name) {
    const auto pool = quotaPool(name);
    const unsigned base = pool == "Claude" ? 3 : (pool.empty() && name.find(' ') != name.npos ? 6 : 0);
    return base + static_cast<unsigned>(quotaPeriod(name));
}

void orderQuotaWindows(AccountQuota& quota) {
    std::ranges::stable_sort(quota.windows, {}, [](const QuotaWindow& window) {
        return quotaWindowOrder(window.name);
    });
}

} // namespace qg
