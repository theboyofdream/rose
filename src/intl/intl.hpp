#pragma once

#include <string>
#include <string_view>
#include <optional>
#include <initializer_list>
#include <utility>

namespace rose::intl {

enum class Lang {
    EnIn,
};

enum class Key {
    // intl
    LangUnknown,
    LangSet,
    LangCurrent,

    // cli
    CliAbout,
    CliLang,
    CliDryRun,
    CmdInstall,
    ArgInstallSpec,
    CmdUse,
    ArgUseSpec,
    CmdDefault,
    ArgDefaultSpec,
    ArgDefaultYes,
    CmdPin,
    ArgPinSpecs,
    ArgPinTo,
    ArgPinYes,
    CmdUnpin,
    ArgUnpinTarget,
    CmdList,
    CmdListRemote,
    ArgListRemoteSpec,
    CmdCurrent,
    CmdWhich,
    ArgWhichTool,
    CmdRun,
    ArgRunSpec,
    ArgRunArgs,
    CmdExec,
    ArgExecSpec,
    ArgExecCmd,
    CmdUninstall,
    ArgUninstallSpec,
    ArgUninstallYes,
    BatchFailed,
    CmdAlias,
    ArgAliasName,
    ArgAliasSpec,
    CmdUnalias,
    ArgUnaliasName,
    CmdCache,
    CmdCacheDir,
    CmdCacheClean,
    CmdSetup,
    ArgSetupForce,
    CmdDoctor,
    CmdUi,
    CmdVersion,
    CmdLang,
    ArgLangLocale,
    CmdDryRun,
    ArgDryRunArgs,

    // errors
    ErrLabel,
    HelpLabel,

    // common/paths
    PathCreateDir,

    // commands/util
    UtilSpawn,
    UtilTodo,
    UtilTodoDetail,
    UtilTodoHelp1,
    UtilTodoHelp2,

    // commands/uninstall
    SelfConfirmPrompt,
    SelfDryRunHeader,
    SelfExeOutside,
    SelfExeScheduled,
    SelfSuccess,
    SelfCancelled,

    // general
    VersionInstalled,
    VersionNotInstalled,
};

void set_lang(Lang l);
Lang current_lang();
std::optional<Lang> parse_lang(std::string_view tag);
std::string_view lang_code(Lang l);

std::string_view t(Key k);
std::string tf(Key k, std::initializer_list<std::pair<std::string_view, std::string_view>> args);

} // namespace rose::intl
