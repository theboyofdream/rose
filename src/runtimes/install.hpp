#pragma once

#include "common/errors.hpp"
#include "common/context.hpp"
#include "runtimes/model.hpp"
#include "runtimes/spec.hpp"
#include <string>
#include <filesystem>

namespace rose::installer {

struct InstallPlan {
    Runtime runtime;
    std::string version;
    std::string asset;
    std::string url;
    std::string checksum_url;
    bool cached = false;
    bool installed = false;
    std::filesystem::path dest;
};

Result<std::string> resolve_install_version(Runtime r, const Spec& spec);
Result<InstallPlan> plan_install(Runtime r, const Spec& spec);
Result<std::string> install_version(const CliContext& ctx, Runtime r, const Spec& spec);

} // namespace rose::installer
