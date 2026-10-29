#include "commands/commands.hpp"
#include "constants.hpp"
#include "intl/intl.hpp"
#include "runtimes/model.hpp"
#include "runtimes/spec.hpp"
#include "runtimes/index_cache.hpp"
#include "common/paths.hpp"

#include <iostream>
#include <iomanip>

namespace rose::commands {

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
    if (ctx.json_mode) {
        nlohmann::json defaults_obj = nlohmann::json::object();
        for (Runtime r : ALL_RUNTIMES) {
            auto versions = list_installed_versions(r);
            nlohmann::json rt_info;
            if (versions.empty()) {
                rt_info["version"] = nullptr;
                rt_info["installed"] = false;
            } else {
                rt_info["version"] = versions.back();
                rt_info["installed"] = true;
            }
            defaults_obj[std::string(runtime_name(r))] = rt_info;
        }
        ctx.output_success({{"defaults", defaults_obj}});
        return 0;
    }

    std::cout << "Configured runtime defaults:\n";
    for (Runtime r : ALL_RUNTIMES) {
        auto versions = list_installed_versions(r);
        std::cout << "  " << std::left << std::setw(6) << runtime_name(r) << ": ";
        if (versions.empty()) {
            std::cout << "(none installed)\n";
        } else {
            std::cout << versions.back() << " (" << intl::t(intl::Key::VersionInstalled) << ")\n";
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
