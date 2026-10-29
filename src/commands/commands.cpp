#include "commands/commands.hpp"
#include "constants.hpp"
#include "intl/intl.hpp"
#include "runtimes/model.hpp"
#include "runtimes/spec.hpp"
#include "runtimes/index_cache.hpp"
#include "runtimes/install.hpp"
#include "runtimes/selection.hpp"
#include "common/config.hpp"
#include "common/process.hpp"
#include "common/paths.hpp"

#include <iostream>
#include <iomanip>

namespace rose::commands {

namespace fs = std::filesystem;

int run_list(const CliContext& ctx) {
    if (ctx.json_mode) {
        nlohmann::json data = nlohmann::json::object();
        for (Runtime r : ALL_RUNTIMES) {
            data[std::string(runtime_name(r))] = list_installed_versions(r);
        }
        ctx.output_success(data);
        return 0;
    }

    for (Runtime r : ALL_RUNTIMES) {
        std::cout << runtime_name(r) << ":\n";
        auto versions = list_installed_versions(r);
        if (versions.empty()) {
            std::cout << "  (none installed)\n";
        } else {
            for (const auto& v : versions) {
                std::cout << "  " << v << "\n";
            }
        }
    }
    return 0;
}

int run_list_remote(const CliContext& ctx, const std::vector<std::string>& args) {
    Runtime target_rt = Runtime::Node;
    std::optional<Spec> filter_spec;

    if (!args.empty()) {
        auto parsed = TargetSpec::parse(args[0]);
        if (!parsed.ok()) {
            ctx.output_error(parsed.error());
            return 1;
        }
        target_rt = parsed.value().runtime;
        if (!parsed.value().bare_runtime) {
            filter_spec = parsed.value().spec;
        }
    }

    std::vector<Runtime> runtimes_to_check;
    if (args.empty()) {
        runtimes_to_check = {Runtime::Node, Runtime::Bun, Runtime::Deno};
    } else {
        runtimes_to_check = {target_rt};
    }

    nlohmann::json json_results = nlohmann::json::array();

    for (Runtime r : runtimes_to_check) {
        if (!ctx.json_mode) {
            std::cout << runtime_name(r) << " (remote versions):\n";
        }

        auto index_res = index_cache::get_index(r);
        if (!index_res.ok()) {
            ctx.output_error(index_res.error());
            continue;
        }

        const auto& entries = index_res.value();
        size_t shown = 0;
        const size_t max_display = (filter_spec.has_value()) ? 50 : 15;

        nlohmann::json rt_entry;
        rt_entry["runtime"] = std::string(runtime_name(r));
        nlohmann::json ver_list = nlohmann::json::array();

        for (const auto& entry : entries) {
            if (shown >= max_display) break;

            if (filter_spec.has_value()) {
                auto resolved = resolve_version(*filter_spec, {entry}, r == Runtime::Node);
                if (!resolved.has_value()) continue;
            }

            if (ctx.json_mode) {
                nlohmann::json item;
                item["version"] = entry.version;
                if (entry.lts.has_value()) item["lts"] = *entry.lts;
                ver_list.push_back(item);
            } else {
                std::cout << "  " << entry.version;
                if (entry.lts.has_value()) {
                    std::cout << " (LTS: " << *entry.lts << ")";
                }
                std::cout << "\n";
            }
            shown++;
        }

        if (ctx.json_mode) {
            rt_entry["versions"] = ver_list;
            json_results.push_back(rt_entry);
        } else if (shown == 0) {
            std::cout << "  (no matching remote versions found)\n";
        }
    }

    if (ctx.json_mode) {
        ctx.output_success(json_results);
    }

    return 0;
}

int run_current(const CliContext& ctx) {
    auto cfg = Config::load();
    if (ctx.json_mode) {
        nlohmann::json defaults_obj = nlohmann::json::object();
        for (Runtime r : ALL_RUNTIMES) {
            auto def = cfg.default_version(runtime_name(r));
            auto versions = list_installed_versions(r);
            nlohmann::json rt_info;
            if (def.has_value()) {
                rt_info["version"] = *def;
                rt_info["installed"] = std::find(versions.begin(), versions.end(), *def) != versions.end();
            } else if (!versions.empty()) {
                rt_info["version"] = versions.back();
                rt_info["installed"] = true;
            } else {
                rt_info["version"] = nullptr;
                rt_info["installed"] = false;
            }
            defaults_obj[std::string(runtime_name(r))] = rt_info;
        }
        ctx.output_success({{"defaults", defaults_obj}});
        return 0;
    }

    std::cout << "Configured runtime defaults:\n";
    for (Runtime r : ALL_RUNTIMES) {
        auto def = cfg.default_version(runtime_name(r));
        auto versions = list_installed_versions(r);
        std::cout << "  " << std::left << std::setw(6) << runtime_name(r) << ": ";
        if (def.has_value()) {
            bool is_installed = std::find(versions.begin(), versions.end(), *def) != versions.end();
            std::cout << *def << " (" << (is_installed ? intl::t(intl::Key::VersionInstalled) : "not installed") << ")\n";
        } else if (!versions.empty()) {
            std::cout << versions.back() << " (" << intl::t(intl::Key::VersionInstalled) << ")\n";
        } else {
            std::cout << "(none installed)\n";
        }
    }
    return 0;
}

int run_version(const CliContext& ctx) {
    if (ctx.json_mode) {
        ctx.output_success({
            {"name", ctx.bin_name},
            {"version", APP_VERSION}
        });
        return 0;
    }

    std::cout << ctx.bin_name << " " << APP_VERSION << "\n";
    return 0;
}

int run_lang(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        if (ctx.json_mode) {
            ctx.output_success({
                {"language", std::string(intl::lang_code(intl::current_lang()))},
                {"supported", nlohmann::json::array({"en-IN"})}
            });
            return 0;
        }
        std::cout << intl::tf(intl::Key::LangCurrent, {{"lang", intl::lang_code(intl::current_lang())}}) << "\n";
        return 0;
    }

    auto parsed = intl::parse_lang(args[0]);
    if (!parsed) {
        Error err(Code::InvalidLocale, intl::tf(intl::Key::LangUnknown, {{"lang", args[0]}, {"supported", "en-IN"}}));
        ctx.output_error(err);
        return 1;
    }

    intl::set_lang(*parsed);
    if (ctx.json_mode) {
        ctx.output_success({
            {"language", std::string(intl::lang_code(*parsed))},
            {"set", true}
        });
        return 0;
    }

    std::cout << intl::tf(intl::Key::LangSet, {{"lang", intl::lang_code(*parsed)}}) << "\n";
    return 0;
}

int run_which(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "which requires a tool name (e.g. node, npm, bun, deno)");
        ctx.output_error(err);
        return 1;
    }

    std::string tool = args[0];
    for (Runtime r : ALL_RUNTIMES) {
        auto tools = runtime_tools(r);
        for (auto t : tools) {
            if (t == tool) {
                auto versions = list_installed_versions(r);
                if (versions.empty()) {
                    Error err(Code::NotInstalled, "no installed version for tool `" + tool + "`");
                    ctx.output_error(err);
                    return 1;
                }
                auto p = runtime_tool_path(r, versions.back(), tool);
                if (ctx.json_mode) {
                    ctx.output_success({
                        {"tool", tool},
                        {"runtime", std::string(runtime_name(r))},
                        {"version", versions.back()},
                        {"path", p.string()}
                    });
                    return 0;
                }
                std::cout << p.string() << "\n";
                return 0;
            }
        }
    }

    Error err(Code::Unsupported, "unknown tool `" + tool + "`");
    ctx.output_error(err);
    return 1;
}

int run_uninstall(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "uninstall requires target version(s) or `self`");
        err.help("run `rose uninstall <runtime>@<version>` (e.g. `rose uninstall node@20.11.1`)")
           .help("or run `rose uninstall self` to remove rose completely");
        ctx.output_error(err);
        return 1;
    }

    if (args[0] == "self") {
        if (ctx.dry_run) {
            if (ctx.json_mode) {
                ctx.output_success({
                    {"dry_run", true},
                    {"target", "self"},
                    {"path", paths::home().string()}
                });
                return 0;
            }
            std::cout << "[dry-run] " << intl::t(intl::Key::SelfDryRunHeader) << "\n"
                      << "  " << paths::home().string() << "\n";
            return 0;
        }

        auto confirm_res = ctx.confirm("Permanently remove rose and all managed runtimes in " + paths::home().string() + "?");
        if (!confirm_res.ok()) {
            ctx.output_error(confirm_res.error());
            return 1;
        }
        if (!confirm_res.value()) {
            if (ctx.json_mode) {
                ctx.output_success({{"cancelled", true}});
                return 0;
            }
            std::cout << intl::t(intl::Key::SelfCancelled) << "\n";
            return 0;
        }

        std::error_code ec;
        std::filesystem::remove_all(paths::home(), ec);
        if (ec) {
            Error err(Code::StoreBusy, "failed to remove ROSE_HOME directory");
            err.detail(ec.message());
            ctx.output_error(err);
            return 1;
        }

        if (ctx.json_mode) {
            ctx.output_success({{"uninstalled", "self"}, {"path", paths::home().string()}});
            return 0;
        }
        std::cout << intl::t(intl::Key::SelfSuccess) << "\n";
        return 0;
    }

    std::vector<std::string> uninstalled;
    for (const auto& arg : args) {
        auto parsed = TargetSpec::parse(arg);
        if (!parsed.ok()) {
            ctx.output_error(parsed.error());
            return 1;
        }

        std::string version = parsed.value().spec.text;
        if (version.empty()) {
            Error err(Code::InvalidSpec, "uninstall requires specific version");
            ctx.output_error(err);
            return 1;
        }

        auto vdir = runtime_version_dir(parsed.value().runtime, version);
        if (!std::filesystem::exists(vdir)) {
            Error err(Code::NotInstalled, std::string(runtime_name(parsed.value().runtime)) + "@" + version + " is not installed");
            ctx.output_error(err);
            return 1;
        }

        if (ctx.dry_run) {
            if (!ctx.json_mode) {
                std::cout << "[dry-run] would remove " << vdir.string() << "\n";
            }
            uninstalled.push_back(std::string(runtime_name(parsed.value().runtime)) + "@" + version);
            continue;
        }

        std::error_code ec;
        std::filesystem::remove_all(vdir, ec);
        if (ec) {
            Error err(Code::StoreBusy, "failed to delete version directory: " + vdir.string());
            err.detail(ec.message());
            ctx.output_error(err);
            return 1;
        }

        uninstalled.push_back(std::string(runtime_name(parsed.value().runtime)) + "@" + version);
        if (!ctx.json_mode) {
            std::cout << "Uninstalled " << runtime_name(parsed.value().runtime) << "@" << version << "\n";
        }
    }

    if (ctx.json_mode) {
        ctx.output_success({{"uninstalled", uninstalled}, {"dry_run", ctx.dry_run}});
    }

    return 0;
}

int run_install(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "install requires target version spec (e.g. node@20, bun, deno)");
        ctx.output_error(err);
        return 1;
    }

    if (ctx.dry_run) {
        nlohmann::json dry_run_plans = nlohmann::json::array();
        for (const auto& arg : args) {
            auto parsed = TargetSpec::parse(arg);
            if (!parsed.ok()) {
                ctx.output_error(parsed.error());
                return 1;
            }

            auto plan_res = installer::plan_install(parsed.value().runtime, parsed.value().spec);
            if (!plan_res.ok()) {
                ctx.output_error(plan_res.error());
                return 1;
            }

            const auto& plan = plan_res.value();
            if (ctx.json_mode) {
                dry_run_plans.push_back({
                    {"runtime", runtime_name(plan.runtime)},
                    {"version", plan.version},
                    {"asset", plan.asset},
                    {"url", plan.url},
                    {"cached", plan.cached},
                    {"installed", plan.installed},
                    {"dest", plan.dest.string()}
                });
            } else {
                std::cout << "[dry-run] Plan for " << arg << ":\n"
                          << "  Version: " << plan.version << "\n";
                if (plan.installed) {
                    std::cout << "  Status:  already installed (skip)\n";
                } else {
                    std::cout << "  Archive: " << plan.asset << "\n"
                              << "  URL:     " << plan.url << "\n"
                              << "  Cache:   " << (plan.cached ? "hit" : "miss") << "\n"
                              << "  Dest:    " << plan.dest.string() << "\n";
                }
            }
        }

        if (ctx.json_mode) {
            ctx.output_success({{"dry_run", true}, {"plans", dry_run_plans}});
        }
        return 0;
    }

    nlohmann::json json_installed = nlohmann::json::array();
    nlohmann::json json_skipped = nlohmann::json::array();
    size_t failed_count = 0;

    for (const auto& arg : args) {
        auto parsed = TargetSpec::parse(arg);
        if (!parsed.ok()) {
            ctx.output_error(parsed.error());
            failed_count++;
            continue;
        }

        auto plan_res = installer::plan_install(parsed.value().runtime, parsed.value().spec);
        if (plan_res.ok() && plan_res.value().installed) {
            if (ctx.json_mode) {
                json_skipped.push_back({
                    {"runtime", runtime_name(parsed.value().runtime)},
                    {"version", plan_res.value().version},
                    {"reason", "already installed"}
                });
            } else {
                std::cout << runtime_name(parsed.value().runtime) << "@" << plan_res.value().version
                          << " is already installed (" << plan_res.value().dest.string() << ")\n";
            }
            continue;
        }

        auto install_res = installer::install_version(ctx, parsed.value().runtime, parsed.value().spec);
        if (!install_res.ok()) {
            ctx.output_error(install_res.error());
            failed_count++;
            continue;
        }

        std::string installed_ver = install_res.value();
        fs::path dest = runtime_version_dir(parsed.value().runtime, installed_ver);

        if (ctx.json_mode) {
            json_installed.push_back({
                {"runtime", runtime_name(parsed.value().runtime)},
                {"version", installed_ver},
                {"path", dest.string()}
            });
        } else {
            std::cout << "Installed " << runtime_name(parsed.value().runtime) << "@" << installed_ver
                      << " to " << dest.string() << "\n";
        }
    }

    if (ctx.json_mode) {
        if (failed_count > 0 && json_installed.empty() && json_skipped.empty()) {
            return 1;
        }
        ctx.output_success({
            {"installed", json_installed},
            {"skipped", json_skipped},
            {"failed", failed_count}
        });
    } else if (failed_count > 0) {
        std::cerr << failed_count << " of " << args.size() << " targets failed\n";
    }

    return failed_count > 0 ? 1 : 0;
}

int run_use(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "use requires target version spec (e.g. node@20, bun, 20)");
        ctx.output_error(err);
        return 1;
    }

    auto parsed = TargetSpec::parse(args[0]);
    if (!parsed.ok()) {
        ctx.output_error(parsed.error());
        return 1;
    }

    Runtime rt = parsed.value().runtime;
    auto ver_res = selection::resolve_prefer_installed(rt, parsed.value().spec, parsed.value().bare_runtime);
    if (!ver_res.ok()) {
        ctx.output_error(ver_res.error());
        return 1;
    }

    std::string version = ver_res.value();
    fs::path vdir = runtime_version_dir(rt, version);
    if (!fs::exists(vdir)) {
        Error err(Code::NotInstalled, std::string(runtime_name(rt)) + "@" + version + " is not installed");
        err.help("run `rose install " + std::string(runtime_name(rt)) + "@" + version + "` to install it first");
        ctx.output_error(err);
        return 1;
    }

    auto cfg = Config::load();
    std::string old_ver = cfg.default_version(runtime_name(rt)).value_or("(none)");

    if (ctx.dry_run) {
        if (ctx.json_mode) {
            ctx.output_success({
                {"dry_run", true},
                {"runtime", runtime_name(rt)},
                {"old_version", old_ver},
                {"new_version", version}
            });
            return 0;
        }
        std::cout << "[dry-run] default for " << runtime_name(rt) << ": " << old_ver << " -> " << version << "\n";
        return 0;
    }

    cfg.set_default_version(runtime_name(rt), version);
    if (!cfg.save()) {
        Error err(Code::Store, "failed to save updated config to " + paths::config_path().string());
        ctx.output_error(err);
        return 1;
    }

    if (ctx.json_mode) {
        ctx.output_success({
            {"runtime", runtime_name(rt)},
            {"version", version},
            {"default", true}
        });
        return 0;
    }

    std::cout << "Default for " << runtime_name(rt) << " set to " << version << "\n";
    return 0;
}

int run_run(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "run requires target runtime spec and optional arguments (e.g. `rose run node -v`)");
        ctx.output_error(err);
        return 1;
    }

    auto parsed = TargetSpec::parse(args[0]);
    if (!parsed.ok()) {
        ctx.output_error(parsed.error());
        return 1;
    }

    Runtime rt = parsed.value().runtime;
    auto ver_res = selection::run_exec_version(rt, parsed.value().spec, parsed.value().bare_runtime);
    if (!ver_res.ok()) {
        ctx.output_error(ver_res.error());
        return 1;
    }

    std::string version = ver_res.value();
    fs::path vdir = runtime_version_dir(rt, version);
    if (!fs::exists(vdir)) {
        Error err(Code::NotInstalled, std::string(runtime_name(rt)) + "@" + version + " is not installed");
        err.help("run `rose install " + std::string(runtime_name(rt)) + "@" + version + "` to install it");
        ctx.output_error(err);
        return 1;
    }

    fs::path exe = runtime_primary_tool_path(rt, version);
    if (!fs::exists(exe)) {
        Error err(Code::NotInstalled, "primary tool `" + exe.string() + "` not found");
        ctx.output_error(err);
        return 1;
    }

    std::vector<std::string> sub_args;
    for (size_t i = 1; i < args.size(); ++i) {
        if (i == 1 && args[i] == "--") continue;
        sub_args.push_back(args[i]);
    }

    auto prepend_dirs = runtime_version_path_dirs(rt, version);
    return process::spawn_and_forward(exe, sub_args, prepend_dirs);
}

int run_exec(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.size() < 2) {
        Error err(Code::Unsupported, "exec requires target runtime and command (e.g. `rose exec node -- npm -v`)");
        ctx.output_error(err);
        return 1;
    }

    auto parsed = TargetSpec::parse(args[0]);
    if (!parsed.ok()) {
        ctx.output_error(parsed.error());
        return 1;
    }

    Runtime rt = parsed.value().runtime;
    auto ver_res = selection::run_exec_version(rt, parsed.value().spec, parsed.value().bare_runtime);
    if (!ver_res.ok()) {
        ctx.output_error(ver_res.error());
        return 1;
    }

    std::string version = ver_res.value();
    fs::path vdir = runtime_version_dir(rt, version);
    if (!fs::exists(vdir)) {
        Error err(Code::NotInstalled, std::string(runtime_name(rt)) + "@" + version + " is not installed");
        err.help("run `rose install " + std::string(runtime_name(rt)) + "@" + version + "` to install it");
        ctx.output_error(err);
        return 1;
    }

    size_t cmd_idx = 1;
    if (cmd_idx < args.size() && args[cmd_idx] == "--") {
        cmd_idx++;
    }
    if (cmd_idx >= args.size()) {
        Error err(Code::Unsupported, "exec requires a command after target");
        ctx.output_error(err);
        return 1;
    }

    std::string cmd = args[cmd_idx];
    std::vector<std::string> cmd_args;
    for (size_t i = cmd_idx + 1; i < args.size(); ++i) {
        cmd_args.push_back(args[i]);
    }

    auto prepend_dirs = runtime_version_path_dirs(rt, version);
    return process::spawn_and_forward(cmd, cmd_args, prepend_dirs);
}

int run_help(const CliContext& ctx) {
    if (ctx.json_mode) {
        ctx.output_success({
            {"app", ctx.bin_name},
            {"version", APP_VERSION},
            {"description", intl::t(intl::Key::CliAbout)},
            {"commands", {
                {"install", "Install a runtime version (aliases: i)"},
                {"use", "Switch the global default version"},
                {"default", "Synonym of use"},
                {"pin", "Write version into project config"},
                {"unpin", "Remove what rose pin wrote"},
                {"list", "Installed versions (aliases: ls)"},
                {"list-remote", "Available versions on remote index (aliases: ls-remote)"},
                {"current", "Configured runtime defaults"},
                {"which", "Absolute path executed for a tool"},
                {"uninstall", "Uninstall version or rose itself (aliases: rm, un)"},
                {"version", "Print version info (aliases: -v)"},
                {"lang", "View or set interface language"},
                {"help", "Print help documentation"}
            }},
            {"options", {
                {"--json", "Output structured JSON to stdout"},
                {"-y, --yes", "Skip confirmation prompts"},
                {"-n, --dry-run", "Preview actions without disk modifications"},
                {"--lang <LOCALE>", "Set interface language"},
                {"-v, --version", "Print version"},
                {"-h, --help", "Print help"}
            }}
        });
        return 0;
    }

    std::cout << ctx.bin_name << " " << APP_VERSION << "\n"
              << intl::t(intl::Key::CliAbout) << "\n\n"
              << "Usage: " << ctx.bin_name << " [OPTIONS] [COMMAND]\n\n"
              << "Commands:\n"
              << "  install, i         " << intl::t(intl::Key::CmdInstall) << "\n"
              << "  use                " << intl::t(intl::Key::CmdUse) << "\n"
              << "  default            " << intl::t(intl::Key::CmdDefault) << "\n"
              << "  pin                " << intl::t(intl::Key::CmdPin) << "\n"
              << "  unpin              " << intl::t(intl::Key::CmdUnpin) << "\n"
              << "  list, ls           " << intl::t(intl::Key::CmdList) << "\n"
              << "  list-remote, ls-remote " << intl::t(intl::Key::CmdListRemote) << "\n"
              << "  current            " << intl::t(intl::Key::CmdCurrent) << "\n"
              << "  which              " << intl::t(intl::Key::CmdWhich) << "\n"
              << "  uninstall, rm, un  " << intl::t(intl::Key::CmdUninstall) << "\n"
              << "  version, -v        " << intl::t(intl::Key::CmdVersion) << "\n"
              << "  lang               " << intl::t(intl::Key::CmdLang) << "\n"
              << "  help               Print this message or the help of the given subcommand(s)\n\n"
              << "Options:\n"
              << "      --json         Output structured JSON to stdout\n"
              << "  -y, --yes          Skip confirmation prompts\n"
              << "  -n, --dry-run      " << intl::t(intl::Key::CliDryRun) << "\n"
              << "      --lang <LOCALE> " << intl::t(intl::Key::CliLang) << "\n"
              << "  -v, --version      " << intl::t(intl::Key::CmdVersion) << "\n"
              << "  -h, --help         Print help\n\n"
              << "Note: Running bare `" << ctx.bin_name << "` in an interactive terminal launches the TUI dashboard.\n";
    return 0;
}

} // namespace rose::commands
