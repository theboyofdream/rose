#include "constants.hpp"
#include "common/paths.hpp"
#include "common/config.hpp"
#include "common/errors.hpp"
#include "intl/intl.hpp"
#include "runtimes/model.hpp"

#include <cassert>
#include <iostream>

using namespace rose;

void test_paths() {
    auto h = paths::home();
    assert(!h.empty());
    assert(paths::bin_dir() == h / "bin");
    assert(paths::cache_dir() == h / "cache");
    assert(paths::dist_dir() == h / "cache" / "dist");
    assert(paths::config_path() == h / "config.json");
    std::cout << "[PASS] test_paths\n";
}

void test_errors() {
    assert(code_id(Code::PathCollision) == "ROSE-E1002");
    assert(code_id(Code::ForeignNvm) == "ROSE-E1003");
    assert(code_id(Code::InvalidLocale) == "ROSE-E1004");
    assert(code_id(Code::InvalidSpec) == "ROSE-E2000");

    assert(code_category(Code::PathCollision) == Category::SetupPath);
    assert(code_category(Code::Network) == Category::Network);
    assert(code_category(Code::Store) == Category::Store);

    Error err(Code::PathCollision, "another Node.js install shadows rose's shims");
    err.detail("`C:\\Program Files\\nodejs\\node.exe` appears BEFORE `%ROSE_HOME%\\bin` on PATH")
       .help("uninstall the other Node.js")
       .help("then run `rose setup` again");

    std::string out = err.to_string();
    assert(out.find("error[ROSE-E1002]: another Node.js install shadows rose's shims") != std::string::npos);
    assert(out.find("`C:\\Program Files\\nodejs\\node.exe`") != std::string::npos);
    assert(out.find("1. uninstall the other Node.js") != std::string::npos);
    assert(out.find("2. then run `rose setup` again") != std::string::npos);
    std::cout << "[PASS] test_errors\n";
}

void test_intl() {
    auto lang = intl::parse_lang("en-IN");
    assert(lang.has_value());
    assert(*lang == intl::Lang::EnIn);

    auto lang_us = intl::parse_lang("en_US.UTF-8");
    assert(lang_us.has_value());
    assert(*lang_us == intl::Lang::EnIn);

    auto unknown = intl::parse_lang("fr-FR");
    assert(!unknown.has_value());

    std::string s = intl::tf(intl::Key::LangSet, {{"lang", "en-IN"}});
    assert(s == "interface language set to en-IN");
    std::cout << "[PASS] test_intl\n";
}

void test_runtimes() {
    assert(runtime_name(Runtime::Node) == "node");
    assert(runtime_name(Runtime::Bun) == "bun");
    assert(runtime_name(Runtime::Deno) == "deno");

    assert(runtime_primary_tool(Runtime::Node) == "node");
    assert(runtime_primary_tool(Runtime::Bun) == "bun");
    assert(runtime_primary_tool(Runtime::Deno) == "deno");

    auto tools = runtime_tools(Runtime::Node);
    assert(tools.size() == 3);
    assert(tools[0] == "node");
    assert(tools[1] == "npm");
    assert(tools[2] == "npx");
    std::cout << "[PASS] test_runtimes\n";
}

void test_config() {
    auto tmp = std::filesystem::temp_directory_path() / "rose_test_config.json";
    std::filesystem::remove(tmp);

    Config cfg;
    cfg.set_language("en-IN");
    cfg.set_default_version("node", "20.19.0");
    cfg.set_alias("lts", "20");

    assert(cfg.save_to(tmp));

    auto loaded = Config::load_from(tmp);
    assert(loaded.has_value());
    assert(loaded->language.has_value());
    assert(*loaded->language == "en-IN");
    assert(loaded->default_version("node").has_value());
    assert(*loaded->default_version("node") == "20.19.0");
    assert(loaded->aliases.find("lts") != loaded->aliases.end());
    assert(loaded->aliases["lts"] == "20");

    std::filesystem::remove(tmp);
    std::cout << "[PASS] test_config (JSON)\n";
}

int main() {
    std::cout << "Running Rose C++17 unit tests...\n";
    test_paths();
    test_config();
    test_errors();
    test_intl();
    test_runtimes();
    std::cout << "All unit tests passed successfully!\n";
    return 0;
}
