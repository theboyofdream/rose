#include "common/process.hpp"
#include <iostream>

#if defined(_WIN32)
#define WIN32_LEAN_AND_MEAN
#include <windows.h>

namespace rose::process {

static std::wstring to_wide(const std::string& str) {
    if (str.empty()) return L"";
    int size_needed = MultiByteToWideChar(CP_UTF8, 0, str.c_str(), (int)str.size(), NULL, 0);
    std::wstring wstr(size_needed, 0);
    MultiByteToWideChar(CP_UTF8, 0, str.c_str(), (int)str.size(), &wstr[0], size_needed);
    return wstr;
}

static std::string quote_arg(const std::string& arg) {
    if (arg.empty()) return "\"\"";
    if (arg.find_first_of(" \t\n\v\"") == std::string::npos) return arg;

    std::string s = "\"";
    for (size_t i = 0; i < arg.size(); ++i) {
        size_t num_backslashes = 0;
        while (i < arg.size() && arg[i] == '\\') {
            num_backslashes++;
            i++;
        }
        if (i == arg.size()) {
            s.append(num_backslashes * 2, '\\');
            break;
        } else if (arg[i] == '"') {
            s.append(num_backslashes * 2 + 1, '\\');
            s.push_back('"');
        } else {
            s.append(num_backslashes, '\\');
            s.push_back(arg[i]);
        }
    }
    s.push_back('"');
    return s;
}

int spawn_and_forward(
    const std::filesystem::path& exe,
    const std::vector<std::string>& args,
    const std::vector<std::filesystem::path>& prepend_paths
) {
    // 1. Prepend paths to PATH environment variable
    std::wstring orig_path;
    DWORD buf_size = GetEnvironmentVariableW(L"PATH", NULL, 0);
    if (buf_size > 0) {
        orig_path.resize(buf_size - 1);
        GetEnvironmentVariableW(L"PATH", &orig_path[0], buf_size);
    }

    std::wstring new_path;
    for (const auto& p : prepend_paths) {
        if (!new_path.empty()) new_path += L";";
        new_path += p.wstring();
    }
    if (!orig_path.empty()) {
        if (!new_path.empty()) new_path += L";";
        new_path += orig_path;
    }

    SetEnvironmentVariableW(L"PATH", new_path.c_str());

    // 2. Build quoted command line
    std::string cmdline = quote_arg(exe.string());
    for (const auto& arg : args) {
        cmdline += " ";
        cmdline += quote_arg(arg);
    }

    std::wstring wcmd = to_wide(cmdline);
    std::wstring wexe = exe.wstring();

    STARTUPINFOW si;
    PROCESS_INFORMATION pi;
    ZeroMemory(&si, sizeof(si));
    si.cb = sizeof(si);
    ZeroMemory(&pi, sizeof(pi));

    BOOL ok = CreateProcessW(
        wexe.c_str(),
        &wcmd[0],
        NULL,
        NULL,
        TRUE,
        0,
        NULL,
        NULL,
        &si,
        &pi
    );

    if (!ok) {
        // Fallback: try with NULL application name
        ok = CreateProcessW(
            NULL,
            &wcmd[0],
            NULL,
            NULL,
            TRUE,
            0,
            NULL,
            NULL,
            &si,
            &pi
        );
    }

    if (!ok) {
        DWORD err = GetLastError();
        std::cerr << "error: failed to spawn process `" << exe.string() << "` (error " << err << ")\n";
        return 1;
    }

    WaitForSingleObject(pi.hProcess, INFINITE);
    DWORD exit_code = 1;
    GetExitCodeProcess(pi.hProcess, &exit_code);

    CloseHandle(pi.hProcess);
    CloseHandle(pi.hThread);

    return static_cast<int>(exit_code);
}

} // namespace rose::process

#else // Non-Windows fallback

#include <unistd.h>
#include <sys/wait.h>
#include <cstdlib>

namespace rose::process {

int spawn_and_forward(
    const std::filesystem::path& exe,
    const std::vector<std::string>& args,
    const std::vector<std::filesystem::path>& prepend_paths
) {
    std::string orig_path = std::getenv("PATH") ? std::getenv("PATH") : "";
    std::string new_path;
    for (const auto& p : prepend_paths) {
        if (!new_path.empty()) new_path += ":";
        new_path += p.string();
    }
    if (!orig_path.empty()) {
        if (!new_path.empty()) new_path += ":";
        new_path += orig_path;
    }
    setenv("PATH", new_path.c_str(), 1);

    pid_t pid = fork();
    if (pid == 0) {
        std::vector<char*> c_args;
        std::string exe_str = exe.string();
        c_args.push_back(const_cast<char*>(exe_str.c_str()));
        for (const auto& arg : args) {
            c_args.push_back(const_cast<char*>(arg.c_str()));
        }
        c_args.push_back(nullptr);
        execv(exe_str.c_str(), c_args.data());
        _exit(1);
    } else if (pid > 0) {
        int status = 0;
        waitpid(pid, &status, 0);
        if (WIFEXITED(status)) return WEXITSTATUS(status);
        return 1;
    }
    return 1;
}

} // namespace rose::process

#endif
