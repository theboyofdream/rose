#include "common/context.hpp"
#include <iostream>

#if defined(_WIN32)
#include <io.h>
#define ISATTY(fd) _isatty(fd)
#define FILENO(f) _fileno(f)
#else
#include <unistd.h>
#define ISATTY(fd) isatty(fd)
#define FILENO(f) fileno(f)
#endif

namespace rose {

bool CliContext::is_interactive() const {
    return ISATTY(FILENO(stdin)) && ISATTY(FILENO(stdout));
}

void CliContext::emit_event(std::string_view event, const nlohmann::json& payload) const {
    nlohmann::json j = payload;
    j["event"] = event;
    std::cerr << j.dump() << "\n" << std::flush;
}

void CliContext::output_success(const nlohmann::json& data) const {
    if (json_mode) {
        nlohmann::json root;
        root["success"] = true;
        root["data"] = data;
        std::cout << root.dump(2) << "\n";
    }
}

void CliContext::output_error(const Error& err) const {
    if (json_mode) {
        nlohmann::json root;
        root["success"] = false;
        nlohmann::json err_obj;
        err_obj["code"] = std::string(err.id());
        err_obj["message"] = err.title();
        err_obj["details"] = err.details();
        err_obj["help"] = err.help_steps();
        root["error"] = err_obj;
        std::cout << root.dump(2) << "\n";
    } else {
        std::cerr << err;
    }
}

Result<bool> CliContext::confirm(std::string_view prompt_message) const {
    if (yes_mode) {
        return true;
    }

    if (!is_interactive() || json_mode) {
        return Error(Code::Unsupported, "action requires confirmation, but session is non-interactive")
            .help("pass `--yes` or `-y` to confirm automatically in non-interactive / agent workflows");
    }

    std::cout << prompt_message << " [y/N]: " << std::flush;
    std::string line;
    if (!std::getline(std::cin, line)) {
        return false;
    }

    while (!line.empty() && (line.front() == ' ' || line.front() == '\t')) line.erase(line.begin());
    while (!line.empty() && (line.back() == ' ' || line.back() == '\t')) line.pop_back();

    return (line == "y" || line == "Y" || line == "yes" || line == "YES");
}

} // namespace rose
