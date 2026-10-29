#include "runtimes/spec.hpp"
#include <sstream>
#include <algorithm>
#include <cctype>

namespace rose {

static std::string trim(std::string_view sv) {
    while (!sv.empty() && (sv.front() == ' ' || sv.front() == '\t')) sv.remove_prefix(1);
    while (!sv.empty() && (sv.back() == ' ' || sv.back() == '\t')) sv.remove_suffix(1);
    return std::string(sv);
}

Result<Spec> Spec::parse(std::string_view input) {
    std::string s = trim(input);
    if (s.empty()) {
        return Error(Code::InvalidSpec, "version spec cannot be empty");
    }

    std::string lower = s;
    std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c){ return std::tolower(c); });

    if (lower == "latest" || lower == "node" || lower == "current") {
        return Spec{SpecKind::Latest, 0, 0, s};
    }

    if (lower == "lts" || lower == "lts/*") {
        return Spec{SpecKind::LtsLatest, 0, 0, s};
    }

    if (lower.rfind("lts/", 0) == 0) {
        return Spec{SpecKind::Lts, 0, 0, s.substr(4)};
    }

    // Strip leading 'v' if present (e.g. v20.11.1)
    std::string num_part = (lower.front() == 'v') ? lower.substr(1) : lower;

    // Check if it's purely dot-separated numbers
    std::vector<std::string> parts;
    std::istringstream stream(num_part);
    std::string part;
    bool all_numeric = true;

    while (std::getline(stream, part, '.')) {
        if (part.empty()) { all_numeric = false; break; }
        for (char c : part) {
            if (!std::isdigit(static_cast<unsigned char>(c))) {
                all_numeric = false;
                break;
            }
        }
        parts.push_back(part);
    }

    if (all_numeric && !parts.empty()) {
        if (parts.size() == 1) {
            uint64_t maj = std::stoull(parts[0]);
            return Spec{SpecKind::Major, maj, 0, s};
        } else if (parts.size() == 2) {
            uint64_t maj = std::stoull(parts[0]);
            uint64_t min = std::stoull(parts[1]);
            return Spec{SpecKind::Minor, maj, min, s};
        } else {
            return Spec{SpecKind::Patch, 0, 0, num_part};
        }
    }

    return Spec{SpecKind::Patch, 0, 0, s};
}

Result<TargetSpec> TargetSpec::parse(std::string_view input) {
    std::string s = trim(input);
    auto at_pos = s.find('@');

    if (at_pos != std::string::npos) {
        std::string rt_part = s.substr(0, at_pos);
        std::string spec_part = s.substr(at_pos + 1);

        std::string rt_lower = rt_part;
        std::transform(rt_lower.begin(), rt_lower.end(), rt_lower.begin(), [](unsigned char c){ return std::tolower(c); });

        if (rt_lower == "pnpm" || rt_lower == "yarn" || rt_lower == "npm" || rt_lower == "corepack") {
            return Error(Code::InvalidSpec, "package managers (" + rt_part + ") cannot be target runtimes");
        }

        auto rt = parse_runtime(rt_lower);
        if (!rt) {
            return Error(Code::InvalidSpec, "unknown runtime `" + rt_part + "`");
        }

        auto spec_res = Spec::parse(spec_part);
        if (!spec_res.ok()) return spec_res.error();

        return TargetSpec{*rt, spec_res.value(), false};
    }

    // Bare runtime (e.g. "bun", "deno") -> defaults to Latest
    auto rt = parse_runtime(s);
    if (rt) {
        return TargetSpec{*rt, Spec{SpecKind::Latest, 0, 0, "latest"}, true};
    }

    // Otherwise, implies Node runtime with given version spec
    auto spec_res = Spec::parse(s);
    if (!spec_res.ok()) return spec_res.error();
    return TargetSpec{Runtime::Node, spec_res.value(), false};
}

static bool version_matches(const std::string& ver, const Spec& spec, const std::optional<std::string>& lts, bool is_node) {
    std::string num = (ver.front() == 'v') ? ver.substr(1) : ver;

    switch (spec.kind) {
        case SpecKind::Latest:
            return true;
        case SpecKind::LtsLatest:
            return is_node && lts.has_value() && !lts->empty();
        case SpecKind::Lts: {
            if (!is_node || !lts.has_value()) return false;
            std::string lts_lower = *lts;
            std::string want_lower = spec.text;
            std::transform(lts_lower.begin(), lts_lower.end(), lts_lower.begin(), [](unsigned char c){ return std::tolower(c); });
            std::transform(want_lower.begin(), want_lower.end(), want_lower.begin(), [](unsigned char c){ return std::tolower(c); });
            return lts_lower == want_lower;
        }
        case SpecKind::Major: {
            auto dot1 = num.find('.');
            if (dot1 == std::string::npos) return false;
            try {
                return std::stoull(num.substr(0, dot1)) == spec.major;
            } catch (...) { return false; }
        }
        case SpecKind::Minor: {
            auto dot1 = num.find('.');
            if (dot1 == std::string::npos) return false;
            auto dot2 = num.find('.', dot1 + 1);
            if (dot2 == std::string::npos) return false;
            try {
                uint64_t maj = std::stoull(num.substr(0, dot1));
                uint64_t min = std::stoull(num.substr(dot1 + 1, dot2 - dot1 - 1));
                return (maj == spec.major && min == spec.minor);
            } catch (...) { return false; }
        }
        case SpecKind::Patch: {
            std::string want = spec.text;
            if (want.front() == 'v') want = want.substr(1);
            return num == want;
        }
    }
    return false;
}

std::optional<std::string> resolve_version(
    const Spec& spec,
    const std::vector<IndexEntry>& index,
    bool is_node
) {
    for (const auto& entry : index) {
        if (version_matches(entry.version, spec, entry.lts, is_node)) {
            std::string v = entry.version;
            if (v.front() == 'v') v = v.substr(1);
            return v;
        }
    }
    return std::nullopt;
}

} // namespace rose
