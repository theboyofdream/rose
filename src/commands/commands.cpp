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

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#endif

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
                {"supported", nlohmann::json::array({"en"})}
            });
            return 0;
        }
        std::cout << intl::tf(intl::Key::LangCurrent, {{"lang", intl::lang_code(intl::current_lang())}}) << "\n";
        return 0;
    }

    auto parsed = intl::parse_lang(args[0]);
    if (!parsed) {
        Error err(Code::InvalidLocale, intl::tf(intl::Key::LangUnknown, {{"lang", args[0]}, {"supported", "en"}}));
        ctx.output_error(err);
        return 1;
    }

    intl::set_lang(*parsed);
    auto cfg = Config::load();
    cfg.set_language(std::string(intl::lang_code(*parsed)));
    cfg.save();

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

int run_alias(const CliContext& ctx, const std::vector<std::string>& args) {
    auto cfg = Config::load();
    if (args.empty()) {
        if (ctx.json_mode) {
            ctx.output_success({{"aliases", cfg.aliases}});
            return 0;
        }
        if (cfg.aliases.empty()) {
            std::cout << "No aliases configured\n";
            return 0;
        }
        for (const auto& [name, target] : cfg.aliases) {
            std::cout << name << " -> " << target << "\n";
        }
        return 0;
    }

    if (args.size() == 1) {
        std::string name = args[0];
        auto it = cfg.aliases.find(name);
        if (it == cfg.aliases.end()) {
            Error err(Code::NotInstalled, "alias `" + name + "` does not exist");
            err.help("run `rose alias` to list configured aliases");
            ctx.output_error(err);
            return 1;
        }
        if (ctx.json_mode) {
            ctx.output_success({{"alias", name}, {"target", it->second}});
            return 0;
        }
        std::cout << name << " -> " << it->second << "\n";
        return 0;
    }

    std::string name = args[0];
    std::string target = args[1];

    if (ctx.dry_run) {
        std::string old_val = cfg.aliases.count(name) ? cfg.aliases[name] : "(none)";
        if (ctx.json_mode) {
            ctx.output_success({{"dry_run", true}, {"alias", name}, {"old_target", old_val}, {"new_target", target}});
            return 0;
        }
        std::cout << "[dry-run] alias " << name << ": " << old_val << " -> " << target << "\n";
        return 0;
    }

    cfg.set_alias(name, target);
    if (!cfg.save()) {
        Error err(Code::Store, "failed to save updated aliases to " + paths::config_path().string());
        ctx.output_error(err);
        return 1;
    }

    if (ctx.json_mode) {
        ctx.output_success({{"alias", name}, {"target", target}, {"set", true}});
        return 0;
    }
    std::cout << "Alias " << name << " -> " << target << "\n";
    return 0;
}

int run_unalias(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "unalias requires alias name (e.g. `rose unalias default`)");
        ctx.output_error(err);
        return 1;
    }

    std::string name = args[0];
    auto cfg = Config::load();
    auto it = cfg.aliases.find(name);
    if (it == cfg.aliases.end()) {
        Error err(Code::NotInstalled, "alias `" + name + "` does not exist");
        ctx.output_error(err);
        return 1;
    }

    std::string old_target = it->second;

    if (ctx.dry_run) {
        if (ctx.json_mode) {
            ctx.output_success({{"dry_run", true}, {"alias", name}, {"removed_target", old_target}});
            return 0;
        }
        std::cout << "[dry-run] would remove alias " << name << " (" << old_target << ")\n";
        return 0;
    }

    cfg.remove_alias(name);
    if (!cfg.save()) {
        Error err(Code::Store, "failed to save updated aliases to " + paths::config_path().string());
        ctx.output_error(err);
        return 1;
    }

    if (ctx.json_mode) {
        ctx.output_success({{"alias", name}, {"unaliased", true}});
        return 0;
    }

    std::cout << "Removed alias " << name << "\n";
    return 0;
}

int run_cache(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty() || args[0] == "dir") {
        if (ctx.json_mode) {
            ctx.output_success({{"cache_dir", paths::cache_dir().string()}});
            return 0;
        }
        std::cout << paths::cache_dir().string() << "\n";
        return 0;
    }

    if (args[0] == "clean") {
        size_t file_count = 0;
        uintmax_t total_bytes = 0;
        std::vector<fs::path> to_delete;

        std::error_code ec;
        if (fs::exists(paths::dist_dir(), ec)) {
            for (const auto& entry : fs::recursive_directory_iterator(paths::dist_dir(), ec)) {
                if (entry.is_regular_file(ec)) {
                    file_count++;
                    total_bytes += entry.file_size(ec);
                }
            }
            to_delete.push_back(paths::dist_dir());
        }

        if (fs::exists(paths::tmp_dir(), ec)) {
            for (const auto& entry : fs::recursive_directory_iterator(paths::tmp_dir(), ec)) {
                if (entry.is_regular_file(ec)) {
                    file_count++;
                    total_bytes += entry.file_size(ec);
                }
            }
            to_delete.push_back(paths::tmp_dir());
        }

        if (fs::exists(paths::cache_dir(), ec)) {
            for (const auto& entry : fs::directory_iterator(paths::cache_dir(), ec)) {
                if (entry.is_regular_file(ec) && entry.path().extension() == ".json") {
                    file_count++;
                    total_bytes += entry.file_size(ec);
                    to_delete.push_back(entry.path());
                }
            }
        }

        if (ctx.dry_run) {
            if (ctx.json_mode) {
                ctx.output_success({{"dry_run", true}, {"items", file_count}, {"bytes", total_bytes}});
                return 0;
            }
            std::cout << "[dry-run] Cache clean would remove " << file_count << " items ("
                      << (total_bytes / 1024) << " KB)\n";
            return 0;
        }

        for (const auto& p : to_delete) {
            fs::remove_all(p, ec);
        }

        std::string err;
        paths::ensure_dir(paths::dist_dir(), &err);

        if (ctx.json_mode) {
            ctx.output_success({{"cleaned", true}, {"items", file_count}, {"bytes", total_bytes}});
            return 0;
        }

        std::cout << "Cleaned download cache (" << file_count << " items, "
                  << (total_bytes / 1024) << " KB freed)\n";
        return 0;
    }

    Error err(Code::Unsupported, "unknown cache operation `" + args[0] + "`");
    err.help("supported cache operations are `rose cache dir` and `rose cache clean`");
    ctx.output_error(err);
    return 1;
}

int run_setup(const CliContext& ctx, const std::vector<std::string>& args) {
    (void)args;
    std::string err;
    if (!paths::ensure_dir(paths::bin_dir(), &err)) {
        Error e(Code::Store, "failed to create bin directory: " + paths::bin_dir().string());
        ctx.output_error(e);
        return 1;
    }

    // Determine current executable path on Windows
    std::filesystem::path current_exe;
#if defined(_WIN32)
    wchar_t exe_buf[MAX_PATH];
    DWORD len = GetModuleFileNameW(NULL, exe_buf, MAX_PATH);
    if (len > 0) {
        current_exe = std::filesystem::path(exe_buf);
    }
#endif
    if (current_exe.empty()) {
        current_exe = fs::current_path() / (ctx.bin_name + ".exe");
    }

    std::vector<std::string> tools_installed;
    std::error_code ec;

    for (Runtime r : ALL_RUNTIMES) {
        for (auto t : runtime_tools(r)) {
            fs::path target_shim = paths::bin_dir() / (std::string(t) + ".exe");
            if (ctx.dry_run) {
                tools_installed.push_back(std::string(t));
                continue;
            }

            fs::copy_file(current_exe, target_shim, fs::copy_options::overwrite_existing, ec);
            if (!ec) {
                tools_installed.push_back(std::string(t));
            }
        }
    }

    // Check if %ROSE_HOME%\bin is on PATH
    bool on_path = false;
    const char* path_env = std::getenv("PATH");
    if (path_env) {
        std::string pstr = path_env;
        std::string bin_str = paths::bin_dir().string();
        std::string pstr_lower = pstr;
        std::string bin_str_lower = bin_str;
        std::transform(pstr_lower.begin(), pstr_lower.end(), pstr_lower.begin(), [](unsigned char c){ return std::tolower(c); });
        std::transform(bin_str_lower.begin(), bin_str_lower.end(), bin_str_lower.begin(), [](unsigned char c){ return std::tolower(c); });
        on_path = (pstr_lower.find(bin_str_lower) != std::string::npos);
    }

    if (ctx.dry_run) {
        if (ctx.json_mode) {
            ctx.output_success({
                {"dry_run", true},
                {"bin_dir", paths::bin_dir().string()},
                {"tools", tools_installed},
                {"on_path", on_path}
            });
            return 0;
        }
        std::cout << "[dry-run] Setup would install " << tools_installed.size() << " shims into "
                  << paths::bin_dir().string() << "\n";
        return 0;
    }

    if (ctx.json_mode) {
        ctx.output_success({
            {"installed_shims", tools_installed},
            {"bin_dir", paths::bin_dir().string()},
            {"on_path", on_path}
        });
        return 0;
    }

    std::cout << "Installed " << tools_installed.size() << " shims into " << paths::bin_dir().string() << ":\n";
    for (const auto& t : tools_installed) {
        std::cout << "  - " << t << ".exe\n";
    }

    if (on_path) {
        std::cout << "\n[OK] " << paths::bin_dir().string() << " is already on your PATH.\n";
    } else {
        std::cout << "\n[!] Notice: " << paths::bin_dir().string() << " is not yet on your PATH.\n"
                  << "To enable auto-switching across your system, add it to your PATH:\n"
                  << "  powershell: [Environment]::SetEnvironmentVariable(\"Path\", $env:Path + \";"
                  << paths::bin_dir().string() << "\", [EnvironmentVariableTarget]::User)\n";
    }

    return 0;
}

int run_doctor(const CliContext& ctx) {
    nlohmann::json checks = nlohmann::json::array();
    bool all_ok = true;

    // Check 1: Home directory
    bool home_ok = fs::exists(paths::home());
    checks.push_back({
        {"name", "ROSE_HOME"},
        {"status", home_ok ? "pass" : "fail"},
        {"detail", paths::home().string()}
    });
    if (!home_ok) all_ok = false;

    // Check 2: PATH configuration
    bool on_path = false;
    bool shadowed = false;
    std::string shadow_detail;

    const char* path_env = std::getenv("PATH");
    if (path_env) {
        std::string pstr = path_env;
        std::string bin_str = paths::bin_dir().string();
        std::string pstr_lower = pstr;
        std::string bin_str_lower = bin_str;
        std::transform(pstr_lower.begin(), pstr_lower.end(), pstr_lower.begin(), [](unsigned char c){ return std::tolower(c); });
        std::transform(bin_str_lower.begin(), bin_str_lower.end(), bin_str_lower.begin(), [](unsigned char c){ return std::tolower(c); });

        auto bin_pos = pstr_lower.find(bin_str_lower);
        if (bin_pos != std::string::npos) {
            on_path = true;
            // Check if any path before bin_pos contains a node.exe
            std::istringstream stream(pstr.substr(0, bin_pos));
            std::string dir;
            std::error_code ec;
            while (std::getline(stream, dir, ';')) {
                if (dir.empty()) continue;
                fs::path pnode = fs::path(dir) / "node.exe";
                if (fs::exists(pnode, ec)) {
                    shadowed = true;
                    shadow_detail = pnode.string();
                    break;
                }
            }
        }
    }

    checks.push_back({
        {"name", "PATH Shims Present"},
        {"status", on_path ? "pass" : "warn"},
        {"detail", on_path ? paths::bin_dir().string() : "not found on PATH"}
    });

    if (shadowed) {
        all_ok = false;
        checks.push_back({
            {"name", "Foreign Node Shadow"},
            {"status", "fail"},
            {"detail", "Foreign node appears before Rose on PATH: " + shadow_detail}
        });
    }

    // Check 3: Foreign version managers
    std::vector<std::string> foreign_vms;
    if (std::getenv("NVM_HOME") || std::getenv("NVM_SYMLINK")) foreign_vms.push_back("nvm-windows");
    if (std::getenv("VOLTA_HOME")) foreign_vms.push_back("Volta");
    if (std::getenv("FNM_DIR")) foreign_vms.push_back("fnm");

    if (!foreign_vms.empty()) {
        std::string fv_str;
        for (size_t i = 0; i < foreign_vms.size(); ++i) {
            if (i > 0) fv_str += ", ";
            fv_str += foreign_vms[i];
        }
        checks.push_back({
            {"name", "Foreign Version Managers"},
            {"status", "warn"},
            {"detail", "Detected: " + fv_str}
        });
    }

    // Check 4: Installed runtimes
    for (Runtime r : ALL_RUNTIMES) {
        auto vers = list_installed_versions(r);
        checks.push_back({
            {"name", std::string(runtime_name(r)) + " versions"},
            {"status", "pass"},
            {"detail", std::to_string(vers.size()) + " installed"}
        });
    }

    if (ctx.json_mode) {
        ctx.output_success({
            {"healthy", all_ok},
            {"checks", checks}
        });
        return all_ok ? 0 : 1;
    }

    std::cout << "Rose Environment Doctor:\n";
    for (const auto& c : checks) {
        std::string status = c["status"].get<std::string>();
        std::cout << "  [" << (status == "pass" ? "OK" : (status == "warn" ? "WARN" : "FAIL")) << "] "
                  << c["name"].get<std::string>() << ": " << c["detail"].get<std::string>() << "\n";
    }

    if (all_ok) {
        std::cout << "\nAll checks passed! Rose environment is in good standing.\n";
    } else {
        std::cout << "\nSome checks reported warnings or conflicts. Review the details above.\n";
    }

    return all_ok ? 0 : 1;
}

int run_help(const CliContext& ctx, const std::vector<std::string>& args) {
    if (!args.empty()) {
        const std::string& cmd = args[0];
        if (ctx.json_mode) {
            ctx.output_success({{"command", cmd}, {"help", "Help details for " + cmd}});
            return 0;
        }
        std::cout << "Usage: " << ctx.bin_name << " " << cmd;
        if (cmd == "install" || cmd == "i") {
            std::cout << " [TARGET...]\n\n" << intl::t(intl::Key::CmdInstall) << "\n\n"
                      << "Arguments:\n  TARGET   One or more version specs (e.g. `node@20`, `bun@1.2`, `deno`). Bare = interactive picker.\n";
        } else if (cmd == "use" || cmd == "default") {
            std::cout << " [TARGET]\n\n" << intl::t(intl::Key::CmdUse) << "\n\n"
                      << "Arguments:\n  TARGET   Target spec (e.g. `20` or `bun@1.2`). Omitted = interactive picker.\n";
        } else if (cmd == "list-remote" || cmd == "lsr") {
            std::cout << " [FILTER]\n\n" << intl::t(intl::Key::CmdListRemote) << "\n\n"
                      << "Arguments:\n  FILTER   Optional target filter (e.g. `20`, `bun`, `bun@1.2`, `lts/iron`).\n";
        } else if (cmd == "pin") {
            std::cout << " [SPECS...] [--to FILE] [--yes]\n\n" << intl::t(intl::Key::CmdPin) << "\n";
        } else if (cmd == "unpin") {
            std::cout << " [TARGETS...] [--to FILE] [--yes]\n\n" << intl::t(intl::Key::CmdUnpin) << "\n";
        } else if (cmd == "run") {
            std::cout << " <TARGET> [ARGS...]\n\n" << intl::t(intl::Key::CmdRun) << "\n";
        } else if (cmd == "exec") {
            std::cout << " <TARGET> [--] <COMMAND> [ARGS...]\n\n" << intl::t(intl::Key::CmdExec) << "\n";
        } else if (cmd == "alias") {
            std::cout << " [NAME] [TARGET]\n\n" << intl::t(intl::Key::CmdAlias) << "\n";
        } else if (cmd == "unalias") {
            std::cout << " <NAME>\n\n" << intl::t(intl::Key::CmdUnalias) << "\n";
        } else if (cmd == "cache") {
            std::cout << " <dir|clean>\n\n" << intl::t(intl::Key::CmdCache) << "\n";
        } else if (cmd == "setup") {
            std::cout << " [--force]\n\n" << intl::t(intl::Key::CmdSetup) << "\n";
        } else if (cmd == "doctor") {
            std::cout << "\n\n" << intl::t(intl::Key::CmdDoctor) << "\n";
        } else if (cmd == "lang") {
            std::cout << " [LOCALE]\n\n" << intl::t(intl::Key::CmdLang) << "\n";
        } else {
            std::cout << "\n\nRefer to `rose help` for full overview of all commands.\n";
        }
        return 0;
    }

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
                {"list-remote", "Available versions on remote index (aliases: lsr)"},
                {"current", "Configured runtime defaults"},
                {"which", "Absolute path executed for a tool"},
                {"run", "Run a runtime binary ad hoc"},
                {"exec", "Run command with runtime bin on PATH"},
                {"alias", "Define custom alias pointer"},
                {"unalias", "Remove custom alias"},
                {"cache", "Manage download and index cache (dir, clean)"},
                {"setup", "Install shims and check PATH configuration"},
                {"doctor", "Inspect environment health and diagnostics"},
                {"ui", "Launch full-screen TUI dashboard"},
                {"uninstall", "Uninstall version or rose itself (aliases: rm, un)"},
                {"version", "Print version info (aliases: -v)"},
                {"lang", "View or set interface language"},
                {"dry-run", "Preview actions without disk modifications"},
                {"help", "Print help documentation"}
            }},
            {"options", {
                {"--json", "Output structured JSON to stdout"},
                {"-y, --yes", "Skip confirmation prompts"},
                {"-n, --dry-run", "Preview actions without disk modifications"},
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
              << "  list-remote, lsr   " << intl::t(intl::Key::CmdListRemote) << "\n"
              << "  current            " << intl::t(intl::Key::CmdCurrent) << "\n"
              << "  which              " << intl::t(intl::Key::CmdWhich) << "\n"
              << "  run                " << intl::t(intl::Key::CmdRun) << "\n"
              << "  exec               " << intl::t(intl::Key::CmdExec) << "\n"
              << "  alias              " << intl::t(intl::Key::CmdAlias) << "\n"
              << "  unalias            " << intl::t(intl::Key::CmdUnalias) << "\n"
              << "  cache              " << intl::t(intl::Key::CmdCache) << "\n"
              << "  setup              " << intl::t(intl::Key::CmdSetup) << "\n"
              << "  doctor             " << intl::t(intl::Key::CmdDoctor) << "\n"
              << "  ui                 " << intl::t(intl::Key::CmdUi) << "\n"
              << "  uninstall, rm, un  " << intl::t(intl::Key::CmdUninstall) << "\n"
              << "  version, -v        " << intl::t(intl::Key::CmdVersion) << "\n"
              << "  lang               " << intl::t(intl::Key::CmdLang) << "\n"
              << "  dry-run            " << intl::t(intl::Key::CmdDryRun) << "\n"
              << "  help               Print this message or the help of the given subcommand(s)\n\n"
              << "Options:\n"
              << "      --json         Output structured JSON to stdout\n"
              << "  -y, --yes          Skip confirmation prompts\n"
              << "  -n, --dry-run      " << intl::t(intl::Key::CliDryRun) << "\n"
              << "  -v, --version      " << intl::t(intl::Key::CmdVersion) << "\n"
              << "  -h, --help         Print help\n\n"
              << "Note: Running bare `" << ctx.bin_name << "` in an interactive terminal launches the TUI dashboard.\n";
    return 0;
}

} // namespace rose::commands
