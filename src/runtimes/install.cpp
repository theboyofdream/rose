#include "runtimes/install.hpp"
#include "constants.hpp"
#include "common/paths.hpp"
#include "common/checksum.hpp"
#include "common/net.hpp"
#include "common/fs.hpp"
#include "runtimes/index_cache.hpp"

#include <iostream>
#include <fstream>
#include <sstream>
#include <algorithm>
#include <cctype>

namespace rose::installer {

namespace fs = std::filesystem;

static std::string get_asset_name(Runtime r, const std::string& version) {
    switch (r) {
        case Runtime::Node:
            return "node-v" + version + "-win-x64.zip";
        case Runtime::Bun:
            return "bun-windows-x64.zip";
        case Runtime::Deno:
            return "deno-x86_64-pc-windows-msvc.zip";
    }
    return "";
}

static std::string get_asset_url(Runtime r, const std::string& version, const std::string& asset) {
    switch (r) {
        case Runtime::Node:
            return paths::node_mirror() + "/v" + version + "/" + asset;
        case Runtime::Bun:
            return "https://github.com/" + std::string(BUN_REPO) + "/releases/download/" +
                   std::string(BUN_TAG_PREFIX) + version + "/" + asset;
        case Runtime::Deno:
            return "https://github.com/" + std::string(DENO_REPO) + "/releases/download/" +
                   std::string(DENO_TAG_PREFIX) + version + "/" + asset;
    }
    return "";
}

static std::string get_checksum_url(Runtime r, const std::string& version, const std::string& asset) {
    switch (r) {
        case Runtime::Node:
            return paths::node_mirror() + "/v" + version + "/SHASUMS256.txt";
        case Runtime::Bun:
            return "https://github.com/" + std::string(BUN_REPO) + "/releases/download/" +
                   std::string(BUN_TAG_PREFIX) + version + "/SHASUMS256.txt";
        case Runtime::Deno:
            return "https://github.com/" + std::string(DENO_REPO) + "/releases/download/" +
                   std::string(DENO_TAG_PREFIX) + version + "/" + asset + ".sha256sum";
    }
    return "";
}

Result<std::string> resolve_install_version(Runtime r, const Spec& spec) {
    if (spec.kind == SpecKind::Patch) {
        std::string v = spec.text;
        if (!v.empty() && v.front() == 'v') v = v.substr(1);
        return v;
    }

    if ((spec.kind == SpecKind::Lts || spec.kind == SpecKind::LtsLatest) && !runtime_supports_lts(r)) {
        return Error(Code::InvalidSpec, "runtime `" + std::string(runtime_name(r)) + "` does not have LTS lines");
    }

    auto idx_res = index_cache::get_index(r);
    if (!idx_res.ok()) {
        return idx_res.error();
    }

    auto resolved = resolve_version(spec, idx_res.value(), r == Runtime::Node);
    if (!resolved.has_value()) {
        return Error(Code::VersionNotFound, "no matching version found for `" + std::string(runtime_name(r)) + "@" + spec.text + "`");
    }

    return *resolved;
}

Result<InstallPlan> plan_install(Runtime r, const Spec& spec) {
    auto ver_res = resolve_install_version(r, spec);
    if (!ver_res.ok()) return ver_res.error();

    std::string version = ver_res.value();
    std::string asset = get_asset_name(r, version);
    std::string url = get_asset_url(r, version, asset);
    std::string chk_url = get_checksum_url(r, version, asset);
    fs::path dest = runtime_version_dir(r, version);
    fs::path dist_file = paths::dist_dir() / (std::string(runtime_name(r)) + "-v" + version + "-" + asset);

    InstallPlan plan;
    plan.runtime = r;
    plan.version = version;
    plan.asset = asset;
    plan.url = url;
    plan.checksum_url = chk_url;
    plan.dest = dest;
    plan.installed = fs::exists(dest);
    plan.cached = fs::exists(dist_file);

    return plan;
}

static Result<void> verify_archive(Runtime r, const fs::path& archive_file, const std::string& asset, const std::string& checksum_url) {
    auto chk_text_res = net::fetch_text(checksum_url);
    if (!chk_text_res.ok()) {
        return chk_text_res.error();
    }
    const std::string& chk_text = chk_text_res.value();

    if (r == Runtime::Node || r == Runtime::Bun) {
        return checksum::verify_node_style(archive_file, asset, chk_text);
    } else if (r == Runtime::Deno) {
        // Deno format:
        // Algorithm : SHA256
        // Hash      : <hex>
        // Path      : ...
        std::istringstream stream(chk_text);
        std::string line;
        std::string want_hash;

        while (std::getline(stream, line)) {
            auto colon = line.find(':');
            if (colon != std::string::npos) {
                std::string key = line.substr(0, colon);
                std::string val = line.substr(colon + 1);
                // trim
                key.erase(0, key.find_first_not_of(" \t\r\n"));
                key.erase(key.find_last_not_of(" \t\r\n") + 1);
                val.erase(0, val.find_first_not_of(" \t\r\n"));
                val.erase(val.find_last_not_of(" \t\r\n") + 1);

                std::transform(key.begin(), key.end(), key.begin(), [](unsigned char c){ return std::tolower(c); });
                if (key == "hash") {
                    want_hash = val;
                    std::transform(want_hash.begin(), want_hash.end(), want_hash.begin(), [](unsigned char c){ return std::tolower(c); });
                    break;
                }
            }
        }

        if (want_hash.empty()) {
            return Error(Code::ChecksumMismatch, "could not find hash in Deno checksum file for " + asset);
        }

        auto actual_res = checksum::sha256_file(archive_file);
        if (!actual_res.ok()) return actual_res.error();

        if (actual_res.value() != want_hash) {
            std::error_code ec;
            fs::remove(archive_file, ec);
            return Error(Code::ChecksumMismatch, "checksum mismatch for " + asset)
                .detail("expected: " + want_hash)
                .detail("actual:   " + actual_res.value());
        }
        return Result<void>();
    }

    return Result<void>();
}

Result<std::string> install_version(const CliContext& ctx, Runtime r, const Spec& spec) {
    auto plan_res = plan_install(r, spec);
    if (!plan_res.ok()) return plan_res.error();
    const auto& plan = plan_res.value();

    if (plan.installed) {
        return plan.version;
    }

    fs::path dist_file = paths::dist_dir() / (std::string(runtime_name(r)) + "-v" + plan.version + "-" + plan.asset);
    std::string err;
    if (!paths::ensure_dir(paths::dist_dir(), &err)) {
        return Error(Code::Store, "failed to create dist cache directory").detail(err);
    }

    bool need_download = true;
    if (fs::exists(dist_file)) {
        auto verify_res = verify_archive(r, dist_file, plan.asset, plan.checksum_url);
        if (verify_res.ok()) {
            need_download = false;
        } else {
            std::error_code ec;
            fs::remove(dist_file, ec);
        }
    }

    if (need_download) {
        ctx.emit_event("downloading", {
            {"runtime", std::string(runtime_name(r))},
            {"version", plan.version},
            {"asset", plan.asset},
            {"url", plan.url}
        });

        auto dl_res = net::download_to(plan.url, dist_file);
        if (!dl_res.ok()) return dl_res.error();

        ctx.emit_event("verifying", {
            {"runtime", std::string(runtime_name(r))},
            {"version", plan.version},
            {"asset", plan.asset}
        });

        auto verify_res = verify_archive(r, dist_file, plan.asset, plan.checksum_url);
        if (!verify_res.ok()) return verify_res.error();
    }

    ctx.emit_event("extracting", {
        {"runtime", std::string(runtime_name(r))},
        {"version", plan.version}
    });

    if (!paths::ensure_dir(paths::tmp_dir(), &err)) {
        return Error(Code::Store, "failed to create tmp directory").detail(err);
    }

    fs::path staging_dir = paths::tmp_dir() / (std::string(runtime_name(r)) + "-v" + plan.version);
    std::error_code ec;
    fs::remove_all(staging_dir, ec);

    auto unpack_res = fs_util::unpack(dist_file, staging_dir);
    if (!unpack_res.ok()) {
        fs::remove_all(staging_dir, ec);
        return unpack_res.error();
    }

    // Determine extracted directory structure
    fs::path src_dir = staging_dir;
    if (r == Runtime::Node) {
        for (const auto& entry : fs::directory_iterator(staging_dir, ec)) {
            if (entry.is_directory(ec) && entry.path().filename().string().rfind("node-v", 0) == 0) {
                src_dir = entry.path();
                break;
            }
        }
    } else if (r == Runtime::Bun) {
        std::vector<fs::path> subdirs;
        for (const auto& entry : fs::directory_iterator(staging_dir, ec)) {
            if (entry.is_directory(ec)) {
                subdirs.push_back(entry.path());
            }
        }
        if (subdirs.size() == 1) {
            src_dir = subdirs[0];
        }
    }

    fs::path target_dir = plan.dest;
    if (!paths::ensure_dir(runtime_versions_dir(r), &err)) {
        fs::remove_all(staging_dir, ec);
        return Error(Code::Store, "failed to create runtime versions directory").detail(err);
    }

    // Move or copy to target directory
    fs::remove_all(target_dir, ec);
    fs::rename(src_dir, target_dir, ec);
    if (ec) {
        // Fallback to recursive copy if rename fails across partitions or locks
        ec.clear();
        fs::copy(src_dir, target_dir, fs::copy_options::recursive | fs::copy_options::overwrite_existing, ec);
        if (ec) {
            fs::remove_all(staging_dir, ec);
            return Error(Code::Store, "failed to finalize runtime installation to " + target_dir.string())
                .detail(ec.message());
        }
    }

    fs::remove_all(staging_dir, ec);

    ctx.emit_event("installed", {
        {"runtime", std::string(runtime_name(r))},
        {"version", plan.version},
        {"path", target_dir.string()}
    });

    return plan.version;
}

} // namespace rose::installer
