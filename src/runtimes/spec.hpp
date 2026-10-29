#pragma once

#include "common/errors.hpp"
#include "runtimes/model.hpp"
#include <string>
#include <string_view>
#include <vector>
#include <optional>

namespace rose {

struct IndexEntry {
    std::string version; // e.g. "v20.11.1" or "1.4.4"
    std::optional<std::string> lts; // e.g. "Iron"
    std::string date;
    std::vector<std::string> files;
};

enum class SpecKind {
    Major,
    Minor,
    Patch,
    Lts,
    LtsLatest,
    Latest,
};

struct Spec {
    SpecKind kind;
    uint64_t major = 0;
    uint64_t minor = 0;
    std::string text;

    static Result<Spec> parse(std::string_view input);
};

struct TargetSpec {
    Runtime runtime;
    Spec spec;
    bool bare_runtime = false;

    static Result<TargetSpec> parse(std::string_view input);
};

std::optional<std::string> resolve_version(
    const Spec& spec,
    const std::vector<IndexEntry>& index,
    bool is_node
);

} // namespace rose
