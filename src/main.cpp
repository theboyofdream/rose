#include "constants.hpp"
#include "common/paths.hpp"
#include "common/config.hpp"
#include "common/process.hpp"
#include "common/errors.hpp"
#include "common/context.hpp"
#include "intl/intl.hpp"
#include "runtimes/model.hpp"
#include "commands/commands.hpp"
#include "commands/pin.hpp"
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

    CliContext ctx;
    ctx.bin_name = get_binary_name(argv[0]);

    // Load saved interface language from config
    auto startup_cfg = Config::load();
    if (startup_cfg.language.has_value()) {
        auto parsed_lang = intl::parse_lang(*startup_cfg.language);
        if (parsed_lang.has_value()) {
            intl::set_lang(*parsed_lang);
        }
    }

    // Handle shims (if binary name is not rose or rose_cxx)
    if (ctx.bin_name != "rose" && ctx.bin_name != "rose_cxx") {
        for (Runtime r : ALL_RUNTIMES) {
            auto tools = runtime_tools(r);
            for (auto t : tools) {
                if (t == ctx.bin_name) {
                    auto cfg = Config::load();
                    auto def = cfg.default_version(runtime_name(r));
                    auto versions = list_installed_versions(r);
                    std::string active_ver;
                    if (def.has_value() && std::find(versions.begin(), versions.end(), *def) != versions.end()) {
                        active_ver = *def;
                    } else if (!versions.empty()) {
                        active_ver = versions.back();
                    } else {
                        Error err(Code::NotInstalled, "no installed version of runtime `" + std::string(runtime_name(r)) + "` for tool `" + ctx.bin_name + "`");
                        err.help("run `rose install " + std::string(runtime_name(r)) + "` to install one");
                        ctx.output_error(err);
                        return 1;
                    }

                    auto target_tool = runtime_tool_path(r, active_ver, ctx.bin_name);
                    if (!std::filesystem::exists(target_tool)) {
                        Error err(Code::NotInstalled, "tool `" + target_tool.string() + "` not found");
                        ctx.output_error(err);
                        return 1;
                    }

                    std::vector<std::string> forward_args;
                    for (size_t i = 1; i < args.size(); ++i) {
                        forward_args.push_back(args[i]);
                    }
                    auto prepend_dirs = runtime_version_path_dirs(r, active_ver);
                    return process::spawn_and_forward(target_tool, forward_args, prepend_dirs);
                }
            }
        }
    }

    // Process global flags and extract command
    size_t idx = 1;
    std::string command;
    std::vector<std::string> sub_args;

    while (idx < args.size()) {
        const std::string& arg = args[idx];
        if (!command.empty() && (command == "run" || command == "exec")) {
            sub_args.push_back(arg);
            idx++;
            continue;
        }
        if (arg == "--json") {
            ctx.json_mode = true;
            idx++;
        } else if (arg == "--yes" || arg == "-y") {
            ctx.yes_mode = true;
            idx++;
        } else if (arg == "--dry-run" || arg == "-n") {
            ctx.dry_run = true;
            idx++;
        } else if (arg == "-v" || arg == "--version") {
            return commands::run_version(ctx);
        } else if (arg == "-h" || arg == "--help") {
            return commands::run_help(ctx);
        } else if (!arg.empty() && arg[0] == '-') {
            Error err(Code::Unsupported, "unknown flag `" + arg + "`");
            ctx.output_error(err);
            return 1;
        } else {
            // First non-flag token is the subcommand
            if (command.empty()) {
                command = arg;
            } else {
                sub_args.push_back(arg);
            }
            idx++;
        }
    }

    // Bare rose invocation: human gets TUI dashboard, agent/pipe gets help or schema
    if (command.empty()) {
        if (ctx.is_interactive() && !ctx.json_mode) {
            return commands::run_dashboard(ctx);
        }
        return commands::run_help(ctx);
    }

    // Subcommand form of dry-run: e.g. `rose dry-run install node@20`
    if (command == "dry-run") {
        ctx.dry_run = true;
        if (sub_args.empty()) {
            Error err(Code::Unsupported, "dry-run requires a command to preview (e.g. `rose dry-run install node@20`)");
            ctx.output_error(err);
            return 1;
        }
        command = sub_args[0];
        sub_args.erase(sub_args.begin());
    }

    // Subcommand dispatch
    if (command == "help") {
        return commands::run_help(ctx, sub_args);
    } else if (command == "version") {
        return commands::run_version(ctx);
    } else if (command == "ui") {
        return commands::run_dashboard(ctx);
    } else if (command == "lang") {
        return commands::run_lang(ctx, sub_args);
    } else if (command == "list" || command == "ls") {
        return commands::run_list(ctx);
    } else if (command == "list-remote" || command == "lsr") {
        return commands::run_list_remote(ctx, sub_args);
    } else if (command == "current") {
        return commands::run_current(ctx);
    } else if (command == "which") {
        return commands::run_which(ctx, sub_args);
    } else if (command == "uninstall" || command == "rm" || command == "un") {
        return commands::run_uninstall(ctx, sub_args);
    } else if (command == "install" || command == "i") {
        if (sub_args.empty() && ctx.is_interactive() && !ctx.json_mode) {
            return commands::run_dashboard(ctx);
        }
        return commands::run_install(ctx, sub_args);
    } else if (command == "use" || command == "default") {
        if (sub_args.empty() && ctx.is_interactive() && !ctx.json_mode) {
            return commands::run_dashboard(ctx);
        }
        return commands::run_use(ctx, sub_args);
    } else if (command == "run") {
        return commands::run_run(ctx, sub_args);
    } else if (command == "exec") {
        return commands::run_exec(ctx, sub_args);
    } else if (command == "alias") {
        return commands::run_alias(ctx, sub_args);
    } else if (command == "unalias") {
        return commands::run_unalias(ctx, sub_args);
    } else if (command == "cache") {
        return commands::run_cache(ctx, sub_args);
    } else if (command == "setup") {
        return commands::run_setup(ctx, sub_args);
    } else if (command == "doctor") {
        return commands::run_doctor(ctx);
    } else if (command == "pin") {
        return commands::run_pin(ctx, sub_args);
    } else if (command == "unpin") {
        return commands::run_unpin(ctx, sub_args);
    } else {
        Error err(Code::Unsupported, "unknown command `" + command + "`");
        err.help("run `" + ctx.bin_name + " help` to see available commands");
        ctx.output_error(err);
        return 1;
    }
}
