#pragma once

#include "common/context.hpp"
#include <string>
#include <vector>

namespace rose::commands {

int run_pin(const CliContext& ctx, const std::vector<std::string>& args);
int run_unpin(const CliContext& ctx, const std::vector<std::string>& args);

} // namespace rose::commands
