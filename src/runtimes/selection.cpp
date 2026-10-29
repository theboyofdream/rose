#include "runtimes/selection.hpp"
#include "common/config.hpp"
#include "common/paths.hpp"
#include "runtimes/index_cache.hpp"

#include <algorithm>
#include <cctype>

namespace rose::selection {

static bool parse_ver_triplet(std::string_view ver, uint64_t& maj, uint64_t& min) {
    if (!ver.empty() && ver.front() == 'v') ver.remove_prefix(1);
    auto dot1 = ver.find('.');
    if (dot1 == std::string_view::npos) return false;
    auto dot2 = ver.find('.', dot1 + 1);
    if (dot2 == std::string_view::npos) return false;

    try {
        maj = std::stoull(std::string(ver.substr(0, dot1)));
        min = std::stoull(std::string(ver.substr(dot1 + 1, dot2 - dot1 - 1)));
        return true;
    } catch (...) {
        return false;
    }
}

Result<std::string> resolve_prefer_installed(Runtime r, const Spec& spec, bool bare_runtime) {
    auto installed = list_installed_versions(r);

    if (bare_runtime) {
        auto cfg = Config::load();
        auto def = cfg.default_version(runtime_name(r));
        if (def.has_value() && std::find(installed.begin(), installed.end(), *def) != installed.end()) {
            return *def;
        }
        if (!installed.empty()) {
            return installed.back();
        }
        return Error(Code::NotInstalled, "no installed version of runtime `" + std::string(runtime_name(r)) + "`")
            .help("run `rose install " + std::string(runtime_name(r)) + "` to install one");
    }

    if (spec.kind == SpecKind::Patch) {
        std::string v = spec.text;
        if (!v.empty() && v.front() == 'v') v = v.substr(1);
        return v;
    }

    if (spec.kind == SpecKind::Major || spec.kind == SpecKind::Minor) {
        // Search installed from newest to oldest
        for (auto it = installed.rbegin(); it != installed.rend(); ++it) {
            uint64_t m = 0, n = 0;
            if (parse_ver_triplet(*it, m, n)) {
                if (spec.kind == SpecKind::Major && m == spec.major) {
                    return *it;
                }
                if (spec.kind == SpecKind::Minor && m == spec.major && n == spec.minor) {
                    return *it;
                }
            }
        }
    } else if (spec.kind == SpecKind::Latest) {
        if (!installed.empty()) {
            return installed.back();
        }
    } else if ((spec.kind == SpecKind::Lts || spec.kind == SpecKind::LtsLatest) && runtime_supports_lts(r)) {
        auto idx_res = index_cache::get_index(r);
        if (idx_res.ok()) {
            const auto& entries = idx_res.value();
            for (auto it = installed.rbegin(); it != installed.rend(); ++it) {
                const std::string& ver = *it;
                for (const auto& entry : entries) {
                    std::string ev = (entry.version.front() == 'v') ? entry.version.substr(1) : entry.version;
                    if (ev == ver) {
                        if (spec.kind == SpecKind::LtsLatest && entry.lts.has_value() && !entry.lts->empty()) {
                            return ver;
                        }
                        if (spec.kind == SpecKind::Lts && entry.lts.has_value()) {
                            std::string want = spec.text;
                            std::string have = *entry.lts;
                            std::transform(want.begin(), want.end(), want.begin(), [](unsigned char c){ return std::tolower(c); });
                            std::transform(have.begin(), have.end(), have.begin(), [](unsigned char c){ return std::tolower(c); });
                            if (want == have) {
                                return ver;
                            }
                        }
                    }
                }
            }
        }
    }

    // Fall back to resolving against remote index
    auto idx_res = index_cache::get_index(r);
    if (!idx_res.ok()) return idx_res.error();

    auto resolved = resolve_version(spec, idx_res.value(), r == Runtime::Node);
    if (!resolved.has_value()) {
        return Error(Code::VersionNotFound, "no version found matching `" + std::string(runtime_name(r)) + "@" + spec.text + "`");
    }

    return *resolved;
}

Result<std::string> run_exec_version(Runtime r, const Spec& spec, bool bare_runtime) {
    if (bare_runtime) {
        auto cfg = Config::load();
        auto def = cfg.default_version(runtime_name(r));
        auto installed = list_installed_versions(r);
        if (def.has_value() && std::find(installed.begin(), installed.end(), *def) != installed.end()) {
            return *def;
        }
        if (!installed.empty()) {
            return installed.back();
        }
        return Error(Code::NotInstalled, "no installed version of runtime `" + std::string(runtime_name(r)) + "`")
            .help("run `rose install " + std::string(runtime_name(r)) + "` to install one");
    }

    return resolve_prefer_installed(r, spec, false);
}

} // namespace rose::selection
