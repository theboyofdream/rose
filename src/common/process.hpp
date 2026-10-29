#pragma once

#include <string>
#include <vector>
#include <filesystem>

namespace rose::process {

int spawn_and_forward(
    const std::filesystem::path& exe,
    const std::vector<std::string>& args,
    const std::vector<std::filesystem::path>& prepend_paths
);

} // namespace rose::process
