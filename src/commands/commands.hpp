#pragma once

#include "common/errors.hpp"
#include <string_view>
#include <vector>

namespace rose::commands {

int run_list(std::string_view bin_name);
int run_list_remote(std::string_view bin_name, const std::vector<std::string>& args);
int run_current(std::string_view bin_name);
int run_version(std::string_view bin_name);
int run_lang(std::string_view bin_name, const std::vector<std::string>& args);
int run_which(std::string_view bin_name, const std::vector<std::string>& args);
int run_help(std::string_view bin_name);

} // namespace rose::commands
