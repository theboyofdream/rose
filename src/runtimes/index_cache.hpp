#pragma once

#include "common/errors.hpp"
#include "runtimes/model.hpp"
#include "runtimes/spec.hpp"
#include <vector>

namespace rose::index_cache {

Result<std::vector<IndexEntry>> fetch_remote(Runtime r);
Result<std::vector<IndexEntry>> get_index(Runtime r, bool force_refresh = false);

} // namespace rose::index_cache
