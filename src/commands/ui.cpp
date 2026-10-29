#include "commands/ui.hpp"
#include "commands/commands.hpp"
#include "constants.hpp"
#include "common/paths.hpp"
#include "runtimes/model.hpp"
#include "intl/intl.hpp"

#ifndef ROSE_NO_TUI

#include <ftxui/dom/elements.hpp>
#include <ftxui/screen/screen.hpp>
#include <ftxui/component/component.hpp>
#include <ftxui/component/screen_interactive.hpp>

#include <vector>
#include <string>
#include <sstream>

namespace rose::commands {

int run_dashboard(const CliContext& ctx) {
    (void)ctx;
    using namespace ftxui;

    auto screen = ScreenInteractive::Fullscreen();

    // Query installed versions
    std::vector<std::string> node_versions = list_installed_versions(Runtime::Node);
    std::vector<std::string> bun_versions = list_installed_versions(Runtime::Bun);
    std::vector<std::string> deno_versions = list_installed_versions(Runtime::Deno);

    if (node_versions.empty()) node_versions.push_back("(none installed)");
    if (bun_versions.empty()) bun_versions.push_back("(none installed)");
    if (deno_versions.empty()) deno_versions.push_back("(none installed)");

    int selected_runtime = 0;
    std::vector<std::string> runtime_tabs = {"Node.js", "Bun", "Deno", "System & Paths"};

    auto tab_menu = Menu(&runtime_tabs, &selected_runtime);

    int selected_version = 0;
    auto version_menu_node = Menu(&node_versions, &selected_version);
    auto version_menu_bun = Menu(&bun_versions, &selected_version);
    auto version_menu_deno = Menu(&deno_versions, &selected_version);

    auto tab_container = Container::Tab({
        version_menu_node,
        version_menu_bun,
        version_menu_deno,
        Renderer([] {
            return vbox({
                text("ROSE_HOME: " + paths::home().string()) | bold,
                separator(),
                text("Bin Dir:    " + paths::bin_dir().string()),
                text("Cache Dir:  " + paths::cache_dir().string()),
                text("Config:     " + paths::config_path().string()),
                text("Dist Mirror:" + paths::node_mirror()),
                separator(),
                text("Interface Language: " + std::string(intl::lang_code(intl::current_lang()))),
            });
        }),
    }, &selected_runtime);

    auto main_container = Container::Vertical({
        tab_menu,
        tab_container,
    });

    auto renderer = Renderer(main_container, [&] {
        return vbox({
            // Header
            hbox({
                text(" ROSE ") | bold | bgcolor(Color::Cyan) | color(Color::Black),
                text(" JS Runtime Manager Dashboard ") | bold | color(Color::Cyan),
                filler(),
                text("v0.0.1 (C++17 + FTXUI)") | dim,
            }),
            separator(),

            // Body
            hbox({
                vbox({
                    text(" Runtimes ") | bold,
                    separator(),
                    tab_menu->Render(),
                }) | size(WIDTH, GREATER_THAN, 20) | border,

                vbox({
                    text(runtime_tabs[selected_runtime] + " Versions") | bold,
                    separator(),
                    tab_container->Render(),
                }) | flex | border,
            }) | flex,

            separator(),

            // Footer
            hbox({
                text(" [Tab / Up / Down] Navigate ") | dim,
                text(" [q / Esc] Quit ") | bold | color(Color::Red),
                filler(),
                text("Auto-switching active") | color(Color::Green),
            }),
        });
    });

    auto event_handler = CatchEvent(renderer, [&](Event event) {
        if (event == Event::Character('q') || event == Event::Escape) {
            screen.ExitLoopClosure()();
            return true;
        }
        return false;
    });

    screen.Loop(event_handler);
    return 0;
}

} // namespace rose::commands

#else

namespace rose::commands {

int run_dashboard(const CliContext& ctx) {
    return run_help(ctx);
}

} // namespace rose::commands

#endif
