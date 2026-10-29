#pragma once

#include "common/context.hpp"
#include <string_view>
#include <vector>

namespace rose::commands {

int run_list(const CliContext& ctx);
int run_list_remote(const CliContext& ctx, const std::vector<std::string>& args);
int run_current(const CliContext& ctx);
int run_version(const CliContext& ctx);
int run_lang(const CliContext& ctx, const std::vector<std::string>& args);
int run_which(const CliContext& ctx, const std::vector<std::string>& args);
int run_uninstall(const CliContext& ctx, const std::vector<std::string>& args);
int run_install(const CliContext& ctx, const std::vector<std::string>& args);
int run_use(const CliContext& ctx, const std::vector<std::string>& args);
int run_run(const CliContext& ctx, const std::vector<std::string>& args);
int run_exec(const CliContext& ctx, const std::vector<std::string>& args);
int run_alias(const CliContext& ctx, const std::vector<std::string>& args);
int run_unalias(const CliContext& ctx, const std::vector<std::string>& args);
int run_cache(const CliContext& ctx, const std::vector<std::string>& args);
int run_setup(const CliContext& ctx, const std::vector<std::string>& args);
int run_doctor(const CliContext& ctx);
int run_help(const CliContext& ctx, const std::vector<std::string>& args = {});

} // namespace rose::commands
