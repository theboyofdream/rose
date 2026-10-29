#pragma once

#include "common/errors.hpp"
#include <string>
#include <string_view>
#include <nlohmann/json.hpp>

namespace rose {

struct CliContext {
    bool json_mode = false;
    bool yes_mode = false;
    bool dry_run = false;
    std::string bin_name = "rose";

    bool is_interactive() const;
    void emit_event(std::string_view event, const nlohmann::json& payload = nlohmann::json::object()) const;
    void output_success(const nlohmann::json& data) const;
    void output_error(const Error& err) const;
    Result<bool> confirm(std::string_view prompt_message) const;
};

} // namespace rose
