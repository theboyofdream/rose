#include "commands/pin.hpp"
#include "common/paths.hpp"
#include "common/errors.hpp"
#include "runtimes/model.hpp"
#include "runtimes/spec.hpp"
#include "runtimes/selection.hpp"
#include <nlohmann/json.hpp>

#include <iostream>
#include <fstream>
#include <sstream>
#include <algorithm>
#include <cctype>

namespace rose::commands {

namespace fs = std::filesystem;

enum class FileType {
    Nvmrc,
    NodeVersion,
    BunVersion,
    DenoVersion,
    ToolVersions,
    PackageJson,
};

static std::string trim(std::string_view sv) {
    while (!sv.empty() && (sv.front() == ' ' || sv.front() == '\t' || sv.front() == '\r' || sv.front() == '\n')) {
        sv.remove_prefix(1);
    }
    while (!sv.empty() && (sv.back() == ' ' || sv.back() == '\t' || sv.back() == '\r' || sv.back() == '\n')) {
        sv.remove_suffix(1);
    }
    return std::string(sv);
}

static std::optional<FileType> detect_file_type(const fs::path& p) {
    std::string name = p.filename().string();
    if (name == ".nvmrc" || (name.size() >= 6 && name.rfind(".nvmrc") == name.size() - 6)) return FileType::Nvmrc;
    if (name == ".node-version" || (name.size() >= 13 && name.rfind(".node-version") == name.size() - 13)) return FileType::NodeVersion;
    if (name == ".bun-version" || (name.size() >= 12 && name.rfind(".bun-version") == name.size() - 12)) return FileType::BunVersion;
    if (name == ".deno-version" || (name.size() >= 13 && name.rfind(".deno-version") == name.size() - 13)) return FileType::DenoVersion;
    if (name == ".tool-versions" || (name.size() >= 14 && name.rfind(".tool-versions") == name.size() - 14)) return FileType::ToolVersions;
    if (name == "package.json" || (name.size() >= 12 && name.rfind("package.json") == name.size() - 12)) return FileType::PackageJson;
    return std::nullopt;
}

struct PinTarget {
    bool is_pm = false;
    Runtime runtime = Runtime::Node;
    std::string name; // "node", "bun", "deno", "pnpm", "yarn", "npm"
    std::string version;
};

static Result<PinTarget> parse_pin_target(std::string_view input) {
    std::string s = trim(input);
    if (s.empty()) {
        return Error(Code::InvalidSpec, "pin target cannot be empty");
    }

    auto at_pos = s.find('@');
    std::string name_part = (at_pos != std::string::npos) ? s.substr(0, at_pos) : s;
    std::string ver_part = (at_pos != std::string::npos) ? s.substr(at_pos + 1) : "";

    std::string lower = name_part;
    std::transform(lower.begin(), lower.end(), lower.begin(), [](unsigned char c){ return std::tolower(c); });

    if (lower == "pnpm" || lower == "yarn" || lower == "npm") {
        if (ver_part.empty()) {
            return Error(Code::InvalidSpec, "package manager pin requires exact version (e.g. `pnpm@9.0.0`)");
        }
        return PinTarget{true, Runtime::Node, lower, ver_part};
    }

    auto parsed_spec = TargetSpec::parse(input);
    if (!parsed_spec.ok()) return parsed_spec.error();

    const auto& ts = parsed_spec.value();
    auto resolved_res = selection::resolve_prefer_installed(ts.runtime, ts.spec, ts.bare_runtime);
    if (!resolved_res.ok()) return resolved_res.error();

    return PinTarget{false, ts.runtime, std::string(runtime_name(ts.runtime)), resolved_res.value()};
}

static fs::path select_destination_file(const PinTarget& pt, const std::string& explicit_to) {
    if (!explicit_to.empty()) {
        return fs::path(explicit_to);
    }

    if (pt.is_pm) {
        return fs::path("package.json");
    }

    if (pt.runtime == Runtime::Node) {
        if (fs::exists(".nvmrc")) return fs::path(".nvmrc");
        if (fs::exists(".node-version")) return fs::path(".node-version");
        if (fs::exists(".tool-versions")) return fs::path(".tool-versions");
        if (fs::exists("package.json")) return fs::path("package.json");
        return fs::path(".nvmrc");
    } else if (pt.runtime == Runtime::Bun) {
        if (fs::exists(".bun-version")) return fs::path(".bun-version");
        if (fs::exists(".tool-versions")) return fs::path(".tool-versions");
        return fs::path(".bun-version");
    } else if (pt.runtime == Runtime::Deno) {
        if (fs::exists(".deno-version")) return fs::path(".deno-version");
        if (fs::exists(".tool-versions")) return fs::path(".tool-versions");
        return fs::path(".deno-version");
    }

    return fs::path(".nvmrc");
}

static Result<void> write_atomic(const fs::path& target_file, const std::string& content) {
    fs::path tmp_file = target_file.string() + ".tmp";
    std::ofstream out(tmp_file, std::ios::binary);
    if (!out.is_open()) {
        return Error(Code::Store, "failed to open temporary file for writing: " + tmp_file.string());
    }
    out.write(content.data(), content.size());
    out.close();

    std::error_code ec;
    fs::rename(tmp_file, target_file, ec);
    if (ec) {
        fs::copy_file(tmp_file, target_file, fs::copy_options::overwrite_existing, ec);
        fs::remove(tmp_file, ec);
        if (ec) {
            return Error(Code::Store, "failed to atomic-rename " + tmp_file.string() + " to " + target_file.string())
                .detail(ec.message());
        }
    }
    return Result<void>();
}

int run_pin(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "pin requires target specification (e.g. `rose pin node@20`, `rose pin bun`, `rose pin pnpm@9`)");
        ctx.output_error(err);
        return 1;
    }

    std::vector<std::string> specs;
    std::string explicit_to;
    bool force_yes = ctx.yes_mode;

    for (size_t i = 0; i < args.size(); ++i) {
        if (args[i] == "--to" && i + 1 < args.size()) {
            explicit_to = args[i + 1];
            i++;
        } else if (args[i] == "--yes" || args[i] == "-y") {
            force_yes = true;
        } else if (!args[i].empty() && args[i][0] != '-') {
            specs.push_back(args[i]);
        }
    }

    if (specs.empty()) {
        Error err(Code::Unsupported, "no pin targets specified");
        ctx.output_error(err);
        return 1;
    }

    nlohmann::json diff_list = nlohmann::json::array();
    struct PendingEdit {
        fs::path file_path;
        FileType type;
        std::string target_name;
        std::string old_val;
        std::string new_val;
        std::string new_content;
    };
    std::vector<PendingEdit> pending_edits;

    for (const auto& spec_str : specs) {
        auto parsed = parse_pin_target(spec_str);
        if (!parsed.ok()) {
            ctx.output_error(parsed.error());
            return 1;
        }

        const auto& pt = parsed.value();
        fs::path dest = select_destination_file(pt, explicit_to);
        auto ftype_opt = detect_file_type(dest);
        if (!ftype_opt.has_value()) {
            Error err(Code::InvalidSpec, "unsupported pin destination file: " + dest.string());
            err.help("supported files are .nvmrc, .node-version, .bun-version, .deno-version, .tool-versions, package.json");
            ctx.output_error(err);
            return 1;
        }

        FileType ftype = *ftype_opt;
        std::string old_content;
        if (fs::exists(dest)) {
            std::ifstream in(dest, std::ios::binary);
            if (in.is_open()) {
                std::stringstream buffer;
                buffer << in.rdbuf();
                old_content = buffer.str();
            }
        }

        std::string old_val = "(none)";
        std::string new_val = pt.version;
        std::string new_content;

        if (ftype == FileType::Nvmrc || ftype == FileType::NodeVersion ||
            ftype == FileType::BunVersion || ftype == FileType::DenoVersion) {
            old_val = trim(old_content);
            if (old_val.empty()) old_val = "(none)";
            new_content = pt.version + "\n";
        } else if (ftype == FileType::ToolVersions) {
            std::string tool_key = (pt.runtime == Runtime::Node) ? "nodejs" : pt.name;
            std::istringstream stream(old_content);
            std::string line;
            std::vector<std::string> lines;
            bool found = false;

            while (std::getline(stream, line)) {
                std::string tline = trim(line);
                if (tline.rfind(tool_key + " ", 0) == 0 || tline.rfind(tool_key + "\t", 0) == 0) {
                    old_val = trim(tline.substr(tool_key.size()));
                    lines.push_back(tool_key + " " + pt.version);
                    found = true;
                } else if (!tline.empty()) {
                    lines.push_back(line);
                }
            }

            if (!found) {
                lines.push_back(tool_key + " " + pt.version);
            }

            std::ostringstream out;
            for (const auto& l : lines) {
                out << l << "\n";
            }
            new_content = out.str();
        } else if (ftype == FileType::PackageJson) {
            nlohmann::json j = nlohmann::json::object();
            if (!old_content.empty()) {
                try {
                    j = nlohmann::json::parse(old_content);
                } catch (const std::exception& e) {
                    Error err(Code::Store, "failed to parse existing package.json: " + std::string(e.what()));
                    ctx.output_error(err);
                    return 1;
                }
            }

            if (pt.is_pm) {
                if (j.contains("packageManager")) {
                    old_val = j["packageManager"].get<std::string>();
                }
                new_val = pt.name + "@" + pt.version;
                j["packageManager"] = new_val;
            } else {
                if (j.contains("engines") && j["engines"].contains("node")) {
                    old_val = j["engines"]["node"].get<std::string>();
                }
                if (!j.contains("engines") || !j["engines"].is_object()) {
                    j["engines"] = nlohmann::json::object();
                }
                j["engines"]["node"] = pt.version;
            }

            new_content = j.dump(2) + "\n";
        }

        PendingEdit edit;
        edit.file_path = dest;
        edit.type = ftype;
        edit.target_name = pt.name;
        edit.old_val = old_val;
        edit.new_val = new_val;
        edit.new_content = new_content;
        pending_edits.push_back(edit);

        diff_list.push_back({
            {"file", dest.string()},
            {"target", pt.name},
            {"old_version", old_val},
            {"new_version", new_val}
        });
    }

    if (ctx.dry_run) {
        if (ctx.json_mode) {
            ctx.output_success({{"dry_run", true}, {"changes", diff_list}});
            return 0;
        }

        std::cout << "[dry-run] Planned pin changes:\n";
        for (const auto& edit : pending_edits) {
            std::cout << "  File:   " << edit.file_path.string() << "\n"
                      << "  Target: " << edit.target_name << "\n"
                      << "  Change: " << edit.old_val << " -> " << edit.new_val << "\n\n";
        }
        return 0;
    }

    if (!force_yes) {
        if (!ctx.is_interactive()) {
            Error err(Code::Unsupported, "pin requires --yes flag in non-interactive environment");
            ctx.output_error(err);
            return 1;
        }

        std::cout << "Planned pin changes:\n";
        for (const auto& edit : pending_edits) {
            std::cout << "  " << edit.file_path.string() << " (" << edit.target_name << "): "
                      << edit.old_val << " -> " << edit.new_val << "\n";
        }

        auto confirm_res = ctx.confirm("Apply pin configuration changes?");
        if (!confirm_res.ok()) {
            ctx.output_error(confirm_res.error());
            return 1;
        }
        if (!confirm_res.value()) {
            if (ctx.json_mode) {
                ctx.output_success({{"cancelled", true}});
                return 0;
            }
            std::cout << "Pin cancelled.\n";
            return 0;
        }
    }

    for (const auto& edit : pending_edits) {
        auto write_res = write_atomic(edit.file_path, edit.new_content);
        if (!write_res.ok()) {
            ctx.output_error(write_res.error());
            return 1;
        }
        if (!ctx.json_mode) {
            std::cout << "Pinned " << edit.target_name << " " << edit.new_val
                      << " in " << edit.file_path.string() << "\n";
        }
    }

    if (ctx.json_mode) {
        ctx.output_success({{"pinned", diff_list}});
    }

    return 0;
}

int run_unpin(const CliContext& ctx, const std::vector<std::string>& args) {
    if (args.empty()) {
        Error err(Code::Unsupported, "unpin requires target name (e.g. `rose unpin node`, `rose unpin pnpm`)");
        ctx.output_error(err);
        return 1;
    }

    std::vector<std::string> targets;
    std::string explicit_to;
    bool force_yes = ctx.yes_mode;

    for (size_t i = 0; i < args.size(); ++i) {
        if (args[i] == "--to" && i + 1 < args.size()) {
            explicit_to = args[i + 1];
            i++;
        } else if (args[i] == "--yes" || args[i] == "-y") {
            force_yes = true;
        } else if (!args[i].empty() && args[i][0] != '-') {
            targets.push_back(args[i]);
        }
    }

    if (targets.empty()) {
        Error err(Code::Unsupported, "no unpin targets specified");
        ctx.output_error(err);
        return 1;
    }

    std::vector<fs::path> candidate_files;
    if (!explicit_to.empty()) {
        candidate_files.push_back(fs::path(explicit_to));
    } else {
        std::vector<std::string> defaults = {
            ".nvmrc", ".node-version", ".bun-version", ".deno-version", ".tool-versions", "package.json"
        };
        for (const auto& f : defaults) {
            if (fs::exists(f)) candidate_files.push_back(fs::path(f));
        }
    }

    if (candidate_files.empty()) {
        Error err(Code::NotInstalled, "no project configuration files found to unpin from");
        ctx.output_error(err);
        return 1;
    }

    nlohmann::json unpinned_list = nlohmann::json::array();
    struct PendingUnpin {
        fs::path file_path;
        bool delete_file;
        std::string new_content;
        std::string target;
        std::string removed_version;
    };
    std::vector<PendingUnpin> pending_unpins;

    for (const auto& target_str : targets) {
        std::string target = target_str;
        auto at_pos = target.find('@');
        if (at_pos != std::string::npos) target = target.substr(0, at_pos);
        std::transform(target.begin(), target.end(), target.begin(), [](unsigned char c){ return std::tolower(c); });

        bool found_target = false;
        for (const auto& file_path : candidate_files) {
            auto ftype_opt = detect_file_type(file_path);
            if (!ftype_opt.has_value()) continue;
            FileType ftype = *ftype_opt;

            std::string content;
            std::ifstream in(file_path, std::ios::binary);
            if (in.is_open()) {
                std::stringstream buffer;
                buffer << in.rdbuf();
                content = buffer.str();
            }

            if ((ftype == FileType::Nvmrc || ftype == FileType::NodeVersion) && target == "node") {
                std::string removed_ver = trim(content);
                pending_unpins.push_back({file_path, true, "", target, removed_ver});
                unpinned_list.push_back({{"file", file_path.string()}, {"target", target}, {"removed", removed_ver}});
                found_target = true;
            } else if (ftype == FileType::BunVersion && target == "bun") {
                std::string removed_ver = trim(content);
                pending_unpins.push_back({file_path, true, "", target, removed_ver});
                unpinned_list.push_back({{"file", file_path.string()}, {"target", target}, {"removed", removed_ver}});
                found_target = true;
            } else if (ftype == FileType::DenoVersion && target == "deno") {
                std::string removed_ver = trim(content);
                pending_unpins.push_back({file_path, true, "", target, removed_ver});
                unpinned_list.push_back({{"file", file_path.string()}, {"target", target}, {"removed", removed_ver}});
                found_target = true;
            } else if (ftype == FileType::ToolVersions) {
                std::string tool_key = (target == "node") ? "nodejs" : target;
                std::istringstream stream(content);
                std::string line;
                std::vector<std::string> remaining_lines;
                std::string removed_ver;

                while (std::getline(stream, line)) {
                    std::string tline = trim(line);
                    if (tline.rfind(tool_key + " ", 0) == 0 || tline.rfind(tool_key + "\t", 0) == 0) {
                        removed_ver = trim(tline.substr(tool_key.size()));
                        found_target = true;
                    } else if (!tline.empty()) {
                        remaining_lines.push_back(line);
                    }
                }

                if (!removed_ver.empty()) {
                    if (remaining_lines.empty()) {
                        pending_unpins.push_back({file_path, true, "", target, removed_ver});
                    } else {
                        std::ostringstream out;
                        for (const auto& l : remaining_lines) out << l << "\n";
                        pending_unpins.push_back({file_path, false, out.str(), target, removed_ver});
                    }
                    unpinned_list.push_back({{"file", file_path.string()}, {"target", target}, {"removed", removed_ver}});
                }
            } else if (ftype == FileType::PackageJson) {
                try {
                    auto j = nlohmann::json::parse(content);
                    if (target == "node" && j.contains("engines") && j["engines"].contains("node")) {
                        std::string removed_ver = j["engines"]["node"].get<std::string>();
                        j["engines"].erase("node");
                        if (j["engines"].empty()) j.erase("engines");
                        pending_unpins.push_back({file_path, false, j.dump(2) + "\n", target, removed_ver});
                        unpinned_list.push_back({{"file", file_path.string()}, {"target", target}, {"removed", removed_ver}});
                        found_target = true;
                    } else if ((target == "pnpm" || target == "yarn" || target == "npm") && j.contains("packageManager")) {
                        std::string pm_str = j["packageManager"].get<std::string>();
                        if (pm_str.rfind(target + "@", 0) == 0) {
                            j.erase("packageManager");
                            pending_unpins.push_back({file_path, false, j.dump(2) + "\n", target, pm_str});
                            unpinned_list.push_back({{"file", file_path.string()}, {"target", target}, {"removed", pm_str}});
                            found_target = true;
                        }
                    }
                } catch (...) {}
            }
        }

        if (!found_target) {
            Error err(Code::NotInstalled, "no pin found for target `" + target + "` in project files");
            ctx.output_error(err);
            return 1;
        }
    }

    if (ctx.dry_run) {
        if (ctx.json_mode) {
            ctx.output_success({{"dry_run", true}, {"unpinned", unpinned_list}});
            return 0;
        }
        std::cout << "[dry-run] Planned unpin changes:\n";
        for (const auto& u : pending_unpins) {
            std::cout << "  File:   " << u.file_path.string() << "\n"
                      << "  Target: " << u.target << " (" << u.removed_version << ")\n"
                      << "  Action: " << (u.delete_file ? "delete file" : "remove entry") << "\n\n";
        }
        return 0;
    }

    if (!force_yes) {
        if (!ctx.is_interactive()) {
            Error err(Code::Unsupported, "unpin requires --yes flag in non-interactive environment");
            ctx.output_error(err);
            return 1;
        }

        std::cout << "Planned unpin changes:\n";
        for (const auto& u : pending_unpins) {
            std::cout << "  " << u.file_path.string() << " (" << u.target << " " << u.removed_version << ")\n";
        }

        auto confirm_res = ctx.confirm("Remove pinned configurations?");
        if (!confirm_res.ok()) {
            ctx.output_error(confirm_res.error());
            return 1;
        }
        if (!confirm_res.value()) {
            if (ctx.json_mode) {
                ctx.output_success({{"cancelled", true}});
                return 0;
            }
            std::cout << "Unpin cancelled.\n";
            return 0;
        }
    }

    for (const auto& u : pending_unpins) {
        if (u.delete_file) {
            std::error_code ec;
            fs::remove(u.file_path, ec);
            if (!ctx.json_mode) {
                std::cout << "Removed " << u.file_path.string() << " (unpinned " << u.target << ")\n";
            }
        } else {
            auto write_res = write_atomic(u.file_path, u.new_content);
            if (!write_res.ok()) {
                ctx.output_error(write_res.error());
                return 1;
            }
            if (!ctx.json_mode) {
                std::cout << "Unpinned " << u.target << " from " << u.file_path.string() << "\n";
            }
        }
    }

    if (ctx.json_mode) {
        ctx.output_success({{"unpinned", unpinned_list}});
    }

    return 0;
}

} // namespace rose::commands
