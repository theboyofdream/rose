#include "intl/intl.hpp"
#include <algorithm>
#include <cctype>

namespace rose::intl {

static Lang g_current_lang = Lang::EnIn;

void set_lang(Lang l) {
    g_current_lang = l;
}

Lang current_lang() {
    return g_current_lang;
}

std::string_view lang_code(Lang l) {
    switch (l) {
        case Lang::EnIn: return "en";
    }
    return "en";
}

std::optional<Lang> parse_lang(std::string_view tag) {
    auto dot_pos = tag.find_first_of(".@");
    std::string base = (dot_pos == std::string_view::npos) ? std::string(tag) : std::string(tag.substr(0, dot_pos));
    while (!base.empty() && (base.front() == ' ' || base.front() == '\t')) base.erase(base.begin());
    while (!base.empty() && (base.back() == ' ' || base.back() == '\t')) base.pop_back();

    std::string norm;
    norm.reserve(base.size());
    for (char c : base) {
        if (c == '_') norm.push_back('-');
        else norm.push_back(static_cast<char>(std::tolower(static_cast<unsigned char>(c))));
    }

    if (norm == "en" || norm.rfind("en-", 0) == 0 || norm.rfind("en_", 0) == 0) {
        return Lang::EnIn;
    }
    return std::nullopt;
}

std::string_view t(Key k) {
    switch (k) {
        case Key::LangUnknown: return "unsupported language `{lang}` (supported: {supported})";
        case Key::LangSet: return "interface language set to {lang}";
        case Key::LangCurrent: return "interface language: {lang}";
        case Key::CliAbout: return "JS runtime version manager (node/bun/deno) - volta-style auto-switching, nvm-style CLI";
        case Key::CliLang: return "Interface language (e.g. `en`); saved for future runs by `rose lang [LOCALE]`";
        case Key::CliDryRun: return "Print the plan (versions, URLs, paths, config changes) without changing anything";
        case Key::CmdInstall: return "Install a runtime version (e.g. `rose install node@20`, `bun@1.2`, `deno`)";
        case Key::ArgInstallSpec: return "One or more target specs; bare = interactive picker";
        case Key::CmdUse: return "Switch the GLOBAL default version (nvm semantics)";
        case Key::ArgUseSpec: return "Target spec, e.g. `20` or `bun@1.2`; interactive picker if omitted";
        case Key::CmdDefault: return "Synonym of `use` (explicit intent, scriptable)";
        case Key::ArgDefaultSpec: return "Target spec; interactive picker if omitted";
        case Key::ArgDefaultYes: return "Skip confirmation prompts (non-interactive)";
        case Key::CmdPin: return "Write the version into the project's own config, with explicit consent";
        case Key::ArgPinSpecs: return "Specs to pin, e.g. `node@20.11.1 pnpm@9`";
        case Key::ArgPinTo: return "Force a destination file (e.g. `.nvmrc`)";
        case Key::ArgPinYes: return "Skip the consent prompt (non-interactive; diff is still printed)";
        case Key::CmdUnpin: return "Remove what `rose pin` wrote";
        case Key::ArgUnpinTarget: return "What to unpin: node | bun | deno | pnpm | yarn | npm";
        case Key::CmdList: return "Installed versions, grouped by runtime";
        case Key::CmdListRemote: return "Versions available on the remote index";
        case Key::ArgListRemoteSpec: return "Optional target filter (e.g. `20`, `bun`, `bun@1.2`, `lts/iron`)";
        case Key::CmdCurrent: return "Configured defaults per runtime and whether they are installed";
        case Key::CmdWhich: return "Absolute path that would be executed for a tool";
        case Key::ArgWhichTool: return "Tool name (node, npm, npx, bun, bunx, deno)";
        case Key::CmdRun: return "Run a runtime binary of a given version ad hoc";
        case Key::ArgRunSpec: return "Target spec, e.g. `node@20`";
        case Key::ArgRunArgs: return "Arguments passed to the runtime (trailing, may start with `-`)";
        case Key::CmdExec: return "Run any command with that version's bin on PATH";
        case Key::ArgExecSpec: return "Target spec, e.g. `20` or `bun@1.2`";
        case Key::ArgExecCmd: return "Command and arguments (trailing, may start with `-`)";
        case Key::CmdUninstall: return "Uninstall one or more versions, or rose itself (`self`)";
        case Key::ArgUninstallSpec: return "Versions to uninstall (e.g. `node@20.11.1`), or `self`";
        case Key::ArgUninstallYes: return "Skip confirmation prompt (required in non-interactive sessions)";
        case Key::BatchFailed: return "{failed} of {total} targets failed";
        case Key::CmdAlias: return "Name an alias pointing to a version (nvm compatibility)";
        case Key::ArgAliasName: return "Alias name (e.g. `default`, `lts/iron`)";
        case Key::ArgAliasSpec: return "Target spec, e.g. `20.11.1`";
        case Key::CmdUnalias: return "Remove a user-defined alias";
        case Key::ArgUnaliasName: return "Alias name to remove";
        case Key::CmdCache: return "Manage download and index cache";
        case Key::CmdCacheDir: return "Print the absolute path to the cache directory";
        case Key::CmdCacheClean: return "Delete downloaded archives and refresh cached indices";
        case Key::CmdSetup: return "Install shims into `<ROSE_HOME>/bin` and print PATH instructions";
        case Key::ArgSetupForce: return "Overwrite existing shims without prompting";
        case Key::CmdDoctor: return "Inspect environment, PATH order, shims, and foreign managers";
        case Key::CmdUi: return "Full-screen TUI dashboard (opt-in)";
        case Key::CmdVersion: return "Print version information";
        case Key::CmdLang: return "View or set interface language";
        case Key::ArgLangLocale: return "Locale tag to activate and save (e.g. `en`)";
        case Key::CmdDryRun: return "Preview actions without modifying disk";
        case Key::ArgDryRunArgs: return "Command and arguments to preview";
        case Key::ErrLabel: return "error";
        case Key::HelpLabel: return "help:";
        case Key::PathCreateDir: return "failed to create directory `{path}`";
        case Key::UtilSpawn: return "failed to spawn `{program}`";
        case Key::UtilTodo: return "command `{bin} {name}` is not implemented yet";
        case Key::UtilTodoDetail: return "This command is planned for an upcoming milestone.";
        case Key::UtilTodoHelp1: return "check `rose help` for available commands";
        case Key::UtilTodoHelp2: return "consult docs/ARCHITECTURE.md for the implementation roadmap";
        case Key::SelfConfirmPrompt: return "Permanently remove rose and all managed runtimes in `{home}`? [y/N] ";
        case Key::SelfDryRunHeader: return "Dry-run: rose uninstall self would remove:";
        case Key::SelfExeOutside: return "Current binary is outside ROSE_HOME: `{path}` (will not be deleted)";
        case Key::SelfExeScheduled: return "Scheduled self-deletion of `{path}` on exit";
        case Key::SelfSuccess: return "Rose has been successfully uninstalled.";
        case Key::SelfCancelled: return "Uninstall cancelled.";
        case Key::VersionInstalled: return "installed";
        case Key::VersionNotInstalled: return "not installed";
    }
    return "";
}

std::string tf(Key k, std::initializer_list<std::pair<std::string_view, std::string_view>> args) {
    std::string result(t(k));
    for (const auto& [param, val] : args) {
        std::string placeholder = "{" + std::string(param) + "}";
        size_t pos = 0;
        while ((pos = result.find(placeholder, pos)) != std::string::npos) {
            result.replace(pos, placeholder.length(), val);
            pos += val.length();
        }
    }
    return result;
}

} // namespace rose::intl
