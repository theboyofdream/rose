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

int run_list(std::string_view bin_name) {
    (void)bin_name;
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

int run_list_remote(std::string_view bin_name, const std::vector<std::string>& args) {
    (void)bin_name;
    Runtime target_rt = Runtime::Node;
    std::optional<Spec> filter_spec;

    if (!args.empty()) {
        auto parsed = TargetSpec::parse(args[0]);
        if (!parsed.ok()) {
            std::cerr << parsed.error();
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

    for (Runtime r : runtimes_to_check) {
        std::cout << runtime_name(r) << " (remote versions):\n";
        auto index_res = index_cache::get_index(r);
        if (!index_res.ok()) {
            std::cerr << index_res.error();
            continue;
        }

        const auto& entries = index_res.value();
        size_t shown = 0;
        const size_t max_display = (filter_spec.has_value()) ? 50 : 15;

        for (const auto& entry : entries) {
            if (shown >= max_display) break;

            if (filter_spec.has_value()) {
                auto resolved = resolve_version(*filter_spec, {entry}, r == Runtime::Node);
                if (!resolved.has_value()) continue;
            }

            std::cout << "  " << entry.version;
            if (entry.lts.has_value()) {
                std::cout << " (LTS: " << *entry.lts << ")";
            }
            std::cout << "\n";
            shown++;
        }

        if (shown == 0) {
            std::cout << "  (no matching remote versions found)\n";
        }
    }

    return 0;
}

int run_current(std::string_view bin_name) {
    (void)bin_name;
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

int run_version(std::string_view bin_name) {
    std::cout << bin_name << " " << APP_VERSION << "\n";
    return 0;
}

int run_lang(std::string_view bin_name, const std::vector<std::string>& args) {
    (void)bin_name;
    if (args.empty()) {
        std::cout << intl::tf(intl::Key::LangCurrent, {{"lang", intl::lang_code(intl::current_lang())}}) << "\n";
        return 0;
    }

    auto parsed = intl::parse_lang(args[0]);
    if (!parsed) {
        Error err(Code::InvalidLocale, intl::tf(intl::Key::LangUnknown, {{"lang", args[0]}, {"supported", "en-IN"}}));
        std::cerr << err;
        return 1;
    }

    intl::set_lang(*parsed);
    std::cout << intl::tf(intl::Key::LangSet, {{"lang", intl::lang_code(*parsed)}}) << "\n";
    return 0;
}

int run_which(std::string_view bin_name, const std::vector<std::string>& args) {
    (void)bin_name;
    if (args.empty()) {
        Error err(Code::Unsupported, "which requires a tool name (e.g. node, npm, bun, deno)");
        std::cerr << err;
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
                    std::cerr << err;
                    return 1;
                }
                auto p = runtime_tool_path(r, versions.back(), tool);
                std::cout << p.string() << "\n";
                return 0;
            }
        }
    }

    Error err(Code::Unsupported, "unknown tool `" + tool + "`");
    std::cerr << err;
    return 1;
}

int run_help(std::string_view bin_name) {
    std::cout << bin_name << " " << APP_VERSION << "\n"
              << intl::t(intl::Key::CliAbout) << "\n\n"
              << "Usage: " << bin_name << " [OPTIONS] [COMMAND]\n\n"
              << "Commands:\n"
              << "  install, i       " << intl::t(intl::Key::CmdInstall) << "\n"
              << "  use              " << intl::t(intl::Key::CmdUse) << "\n"
              << "  default          " << intl::t(intl::Key::CmdDefault) << "\n"
              << "  pin              " << intl::t(intl::Key::CmdPin) << "\n"
              << "  unpin            " << intl::t(intl::Key::CmdUnpin) << "\n"
              << "  list, ls         " << intl::t(intl::Key::CmdList) << "\n"
              << "  list-remote      " << intl::t(intl::Key::CmdListRemote) << "\n"
              << "  current          " << intl::t(intl::Key::CmdCurrent) << "\n"
              << "  which            " << intl::t(intl::Key::CmdWhich) << "\n"
              << "  run              " << intl::t(intl::Key::CmdRun) << "\n"
              << "  exec             " << intl::t(intl::Key::CmdExec) << "\n"
              << "  uninstall, rm    " << intl::t(intl::Key::CmdUninstall) << "\n"
              << "  ui               " << intl::t(intl::Key::CmdUi) << "\n"
              << "  version, -v      " << intl::t(intl::Key::CmdVersion) << "\n"
              << "  lang             " << intl::t(intl::Key::CmdLang) << "\n"
              << "  help             Print this message or the help of the given subcommand(s)\n\n"
              << "Options:\n"
              << "      --lang <LOCALE>  " << intl::t(intl::Key::CliLang) << "\n"
              << "  -n, --dry-run        " << intl::t(intl::Key::CliDryRun) << "\n"
              << "  -v, --version        " << intl::t(intl::Key::CmdVersion) << "\n"
              << "  -h, --help           Print help\n";
    return 0;
}

} // namespace rose::commands
