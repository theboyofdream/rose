#include "constants.hpp"
#include "common/paths.hpp"
#include "common/config.hpp"
#include "common/checksum.hpp"
#include "common/fs.hpp"
#include "common/process.hpp"
#include "common/errors.hpp"
#include "common/context.hpp"
#include "intl/intl.hpp"
#include "runtimes/model.hpp"
#include "runtimes/spec.hpp"
#include "runtimes/install.hpp"
#include "runtimes/selection.hpp"
#include "commands/commands.hpp"
#include "commands/pin.hpp"
#include <miniz/miniz.h>
#include <fstream>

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
    auto lang = intl::parse_lang("en");
    assert(lang.has_value());
    assert(*lang == intl::Lang::EnIn);
    assert(intl::lang_code(*lang) == "en");

    auto lang_in = intl::parse_lang("en-IN");
    assert(lang_in.has_value());
    assert(*lang_in == intl::Lang::EnIn);

    auto lang_us = intl::parse_lang("en_US.UTF-8");
    assert(lang_us.has_value());
    assert(*lang_us == intl::Lang::EnIn);

    auto unknown = intl::parse_lang("fr-FR");
    assert(!unknown.has_value());

    std::string s = intl::tf(intl::Key::LangSet, {{"lang", "en"}});
    assert(s == "interface language set to en");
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
    cfg.set_language("en");
    cfg.set_default_version("node", "20.19.0");
    cfg.set_alias("lts", "20");

    assert(cfg.save_to(tmp));

    auto loaded = Config::load_from(tmp);
    assert(loaded.has_value());
    assert(loaded->language.has_value());
    assert(*loaded->language == "en");
    assert(loaded->default_version("node").has_value());
    assert(*loaded->default_version("node") == "20.19.0");
    assert(loaded->aliases.find("lts") != loaded->aliases.end());
    assert(loaded->aliases["lts"] == "20");

    std::filesystem::remove(tmp);
    std::cout << "[PASS] test_config (JSON)\n";
}

void test_checksum() {
    std::string text = "hello world";
    auto hash_res = checksum::sha256_bytes(text.data(), text.size());
    assert(hash_res.ok());
    assert(hash_res.value() == "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9");

    auto tmp = std::filesystem::temp_directory_path() / "rose_sha_test.txt";
    {
        std::ofstream out(tmp, std::ios::binary);
        out << "hello world";
    }

    auto file_res = checksum::sha256_file(tmp);
    assert(file_res.ok());
    assert(file_res.value() == "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9");

    std::string shasums = "b94d27b9934d3e08a52e52d7da7dabfac484efe37a5380ee9088f7ace2efcde9  rose_sha_test.txt\n";
    auto verify_ok = checksum::verify_node_style(tmp, "rose_sha_test.txt", shasums);
    assert(verify_ok.ok());

    std::filesystem::remove(tmp);
    std::cout << "[PASS] test_checksum (BCrypt SHA256)\n";
}

void test_fs() {
    auto tmp_zip = std::filesystem::temp_directory_path() / "rose_test_archive.zip";
    auto tmp_out = std::filesystem::temp_directory_path() / "rose_test_extracted";
    std::filesystem::remove(tmp_zip);
    std::filesystem::remove_all(tmp_out);

    // Create a zip with miniz
    mz_zip_archive zip;
    memset(&zip, 0, sizeof(zip));
    assert(mz_zip_writer_init_file(&zip, tmp_zip.string().c_str(), 0));
    const char* sample_content = "Hello from inside zip archive";
    assert(mz_zip_writer_add_mem(&zip, "pkg/sample.txt", sample_content, strlen(sample_content), MZ_DEFAULT_COMPRESSION));
    assert(mz_zip_writer_finalize_archive(&zip));
    assert(mz_zip_writer_end(&zip));

    assert(fs_util::is_zip(tmp_zip));
    auto unpack_res = fs_util::unpack_zip(tmp_zip, tmp_out);
    assert(unpack_res.ok());
    assert(std::filesystem::exists(tmp_out / "pkg" / "sample.txt"));

    std::filesystem::remove(tmp_zip);
    std::filesystem::remove_all(tmp_out);
    std::cout << "[PASS] test_fs (Miniz Archive Unpack)\n";
}

void test_specs() {
    auto t1 = TargetSpec::parse("node@20");
    assert(t1.ok());
    assert(t1.value().runtime == Runtime::Node);
    assert(t1.value().spec.kind == SpecKind::Major);
    assert(t1.value().spec.major == 20);

    auto t2 = TargetSpec::parse("bun@1.2");
    assert(t2.ok());
    assert(t2.value().runtime == Runtime::Bun);
    assert(t2.value().spec.kind == SpecKind::Minor);
    assert(t2.value().spec.major == 1 && t2.value().spec.minor == 2);

    auto t3 = TargetSpec::parse("deno");
    assert(t3.ok());
    assert(t3.value().runtime == Runtime::Deno);
    assert(t3.value().bare_runtime == true);

    auto t4 = TargetSpec::parse("pnpm@9");
    assert(!t4.ok());
    assert(t4.error().code() == Code::InvalidSpec);

    std::vector<IndexEntry> entries = {
        {"v20.11.1", std::nullopt, "2024-01-01", {}},
        {"v20.10.0", "Iron", "2023-11-01", {}},
        {"v18.19.0", "Hydrogen", "2023-10-01", {}},
    };

    auto resolved_maj = resolve_version(t1.value().spec, entries, true);
    assert(resolved_maj.has_value());
    assert(*resolved_maj == "20.11.1");

    auto lts_spec = Spec::parse("lts/iron");
    assert(lts_spec.ok());
    auto resolved_lts = resolve_version(lts_spec.value(), entries, true);
    assert(resolved_lts.has_value());
    assert(*resolved_lts == "20.10.0");

    std::cout << "[PASS] test_specs (TargetSpec & Resolver)\n";
}

void test_context() {
    CliContext ctx;
    ctx.yes_mode = true;
    auto yes_res = ctx.confirm("Delete directory?");
    assert(yes_res.ok());
    assert(yes_res.value() == true);

    // In JSON mode without --yes, confirm must safely fail with error instead of hanging/prompting
    CliContext ctx_json;
    ctx_json.json_mode = true;
    ctx_json.yes_mode = false;
    auto prompt_res = ctx_json.confirm("Delete directory?");
    assert(!prompt_res.ok());
    assert(prompt_res.error().code() == Code::Unsupported);

    std::cout << "[PASS] test_context (Agent-friendly noninteractive & confirmation)\n";
}

void test_phase4() {
    // 1. Installer plan tests
    auto p1 = installer::plan_install(Runtime::Node, Spec{SpecKind::Patch, 0, 0, "20.11.1"});
    assert(p1.ok());
    assert(p1.value().version == "20.11.1");
    assert(p1.value().asset == "node-v20.11.1-win-x64.zip");
    assert(p1.value().url.find("nodejs.org") != std::string::npos);
    assert(p1.value().checksum_url.find("SHASUMS256.txt") != std::string::npos);

    auto p2 = installer::plan_install(Runtime::Bun, Spec{SpecKind::Patch, 0, 0, "1.2.0"});
    assert(p2.ok());
    assert(p2.value().version == "1.2.0");
    assert(p2.value().asset == "bun-windows-x64.zip");
    assert(p2.value().url.find("github.com/oven-sh/bun") != std::string::npos);

    auto p3 = installer::plan_install(Runtime::Deno, Spec{SpecKind::Patch, 0, 0, "2.0.0"});
    assert(p3.ok());
    assert(p3.value().version == "2.0.0");
    assert(p3.value().asset == "deno-x86_64-pc-windows-msvc.zip");
    assert(p3.value().url.find("github.com/denoland/deno") != std::string::npos);
    assert(p3.value().checksum_url.find(".sha256sum") != std::string::npos);

    // 2. Selection resolution tests
    auto s1 = selection::resolve_prefer_installed(Runtime::Node, Spec{SpecKind::Patch, 0, 0, "20.11.1"}, false);
    assert(s1.ok());
    assert(s1.value() == "20.11.1");

    // 3. Process execution and exit code forwarding
    int code0 = process::spawn_and_forward("cmd.exe", {"/c", "exit 0"}, {});
    assert(code0 == 0);

    int code42 = process::spawn_and_forward("cmd.exe", {"/c", "exit 42"}, {});
    assert(code42 == 42);

    std::cout << "[PASS] test_phase4 (Installer Plan, Selection, & Process Spawning)\n";
}

void test_phase5() {
    CliContext ctx;
    ctx.json_mode = true;
    ctx.yes_mode = true;

    // 1. Alias tests
    int rc_alias = commands::run_alias(ctx, {"test_alias", "20.19.0"});
    assert(rc_alias == 0);
    auto cfg = Config::load();
    assert(cfg.aliases.find("test_alias") != cfg.aliases.end());
    assert(cfg.aliases["test_alias"] == "20.19.0");

    int rc_unalias = commands::run_unalias(ctx, {"test_alias"});
    assert(rc_unalias == 0);
    auto cfg2 = Config::load();
    assert(cfg2.aliases.find("test_alias") == cfg2.aliases.end());

    // 2. Cache dir test
    int rc_cache = commands::run_cache(ctx, {"dir"});
    assert(rc_cache == 0);

    // 3. Pin tests
    auto tmp_nvmrc = std::filesystem::temp_directory_path() / "rose_test_pin.nvmrc";
    std::filesystem::remove(tmp_nvmrc);

    int rc_pin = commands::run_pin(ctx, {"node@20.11.1", "--to", tmp_nvmrc.string()});
    assert(rc_pin == 0);
    assert(std::filesystem::exists(tmp_nvmrc));
    {
        std::ifstream in(tmp_nvmrc);
        std::string line;
        std::getline(in, line);
        assert(line == "20.11.1");
    }

    int rc_unpin = commands::run_unpin(ctx, {"node", "--to", tmp_nvmrc.string()});
    assert(rc_unpin == 0);
    assert(!std::filesystem::exists(tmp_nvmrc));

    // 4. Doctor test
    int rc_doc = commands::run_doctor(ctx);
    (void)rc_doc;

    std::cout << "[PASS] test_phase5 (Alias, Cache, Pin/Unpin, Doctor)\n";
}

int main() {
    std::cout << "Running Rose C++17 unit tests...\n";
    test_paths();
    test_config();
    test_checksum();
    test_fs();
    test_errors();
    test_intl();
    test_runtimes();
    test_specs();
    test_context();
    test_phase4();
    test_phase5();
    std::cout << "All unit tests passed successfully!\n";
    return 0;
}
