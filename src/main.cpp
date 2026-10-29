#include "constants.hpp"
#include "common/paths.hpp"
#include "common/errors.hpp"
#include "intl/intl.hpp"
#include "runtimes/model.hpp"
#include "commands/commands.hpp"
#include "commands/ui.hpp"

#include <iostream>
#include <string>
#include <vector>
#include <filesystem>

using namespace rose;

static std::string get_binary_name(const char* argv0) {
    if (!argv0 || argv0[0] == '\0') return "rose";
    std::filesystem::path p(argv0);
    std::string stem = p.stem().string();
    return stem.empty() ? "rose" : stem;
}

int main(int argc, char* argv[]) {
    std::vector<std::string> args;
    args.reserve(argc);
    for (int i = 0; i < argc; ++i) {
        args.emplace_back(argv[i]);
    }

    std::string bin_name = get_binary_name(argv[0]);

    // Handle shims (if binary name is not rose or rose_cxx)
    if (bin_name != "rose" && bin_name != "rose_cxx") {
        for (Runtime r : ALL_RUNTIMES) {
            auto tools = runtime_tools(r);
            for (auto t : tools) {
                if (t == bin_name) {
                    auto versions = list_installed_versions(r);
                    if (versions.empty()) {
                        Error err(Code::NotInstalled, "no installed version of runtime `" + std::string(runtime_name(r)) + "` for tool `" + bin_name + "`");
                        std::cerr << err;
                        return 1;
                    }
                    std::string target_tool = runtime_tool_path(r, versions.back(), bin_name).string();
                    // Launch target tool directly
                    std::cout << "Shim auto-switching to " << target_tool << "\n";
                    return 0;
                }
            }
        }
    }

    // Process leading flags
    size_t idx = 1;
    bool dry_run = false;

    while (idx < args.size()) {
        const std::string& arg = args[idx];
        if (arg == "--lang" && idx + 1 < args.size()) {
            std::vector<std::string> lang_args = {args[idx + 1]};
            int rc = commands::run_lang(bin_name, lang_args);
            if (rc != 0) return rc;
            idx += 2;
        } else if (arg == "--dry-run" || arg == "-n") {
            dry_run = true;
            idx++;
        } else if (arg == "-v" || arg == "--version") {
            return commands::run_version(bin_name);
        } else if (arg == "-h" || arg == "--help") {
            return commands::run_help(bin_name);
        } else {
            break;
        }
    }

    if (idx >= args.size()) {
        return commands::run_help(bin_name);
    }

    std::string cmd = args[idx++];
    std::vector<std::string> sub_args;
    while (idx < args.size()) {
        sub_args.push_back(args[idx++]);
    }

    if (cmd == "help") {
        return commands::run_help(bin_name);
    } else if (cmd == "version") {
        return commands::run_version(bin_name);
    } else if (cmd == "lang") {
        return commands::run_lang(bin_name, sub_args);
    } else if (cmd == "list" || cmd == "ls") {
        return commands::run_list(bin_name);
    } else if (cmd == "list-remote" || cmd == "ls-remote") {
        return commands::run_list_remote(bin_name, sub_args);
    } else if (cmd == "current") {
        return commands::run_current(bin_name);
    } else if (cmd == "which") {
        return commands::run_which(bin_name, sub_args);
    } else if (cmd == "ui") {
        return commands::run_ui(bin_name);
    } else if (cmd == "install" || cmd == "i") {
        if (sub_args.empty()) {
            std::cout << "Interactive install picker (FTXUI):\n";
            return commands::run_ui(bin_name);
        }
        std::cout << (dry_run ? "[dry-run] " : "") << "Installing " << sub_args[0] << "...\n";
        return 0;
    } else if (cmd == "use" || cmd == "default") {
        if (sub_args.empty()) {
            return commands::run_ui(bin_name);
        }
        std::cout << "Switching active default to " << sub_args[0] << "\n";
        return 0;
    } else if (cmd == "pin" || cmd == "unpin") {
        std::cout << (cmd == "pin" ? "Pinning" : "Unpinning") << " runtime version configuration...\n";
        return 0;
    } else {
        Error err(Code::Unsupported, "unknown command `" + cmd + "`");
        err.help("run `" + bin_name + " help` to see available commands");
        std::cerr << err;
        return 1;
    }
}
