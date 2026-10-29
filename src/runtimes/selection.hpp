#pragma once

#include "common/errors.hpp"
#include "runtimes/model.hpp"
#include "runtimes/spec.hpp"
#include <string>

namespace rose::selection {

Result<std::string> resolve_prefer_installed(Runtime r, const Spec& spec, bool bare_runtime);
Result<std::string> run_exec_version(Runtime r, const Spec& spec, bool bare_runtime);

} // namespace rose::selection
