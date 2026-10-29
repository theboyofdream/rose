#include "common/net.hpp"
#include "common/paths.hpp"
#include "constants.hpp"

#include <windows.h>
#include <winhttp.h>
#include <fstream>
#include <vector>
#include <iostream>

namespace rose::net {

namespace fs = std::filesystem;

struct HttpUrlComponents {
    std::wstring host;
    std::wstring path;
    INTERNET_PORT port;
    bool is_https;
};

static bool parse_url(std::string_view url_str, HttpUrlComponents& out) {
    std::wstring wide_url(url_str.begin(), url_str.end());

    URL_COMPONENTS urlComp;
    ZeroMemory(&urlComp, sizeof(urlComp));
    urlComp.dwStructSize = sizeof(urlComp);
    urlComp.dwHostNameLength = (DWORD)-1;
    urlComp.dwUrlPathLength = (DWORD)-1;
    urlComp.dwExtraInfoLength = (DWORD)-1;

    if (!WinHttpCrackUrl(wide_url.c_str(), (DWORD)wide_url.length(), 0, &urlComp)) {
        return false;
    }

    out.host = std::wstring(urlComp.lpszHostName, urlComp.dwHostNameLength);
    std::wstring path = std::wstring(urlComp.lpszUrlPath, urlComp.dwUrlPathLength);
    if (urlComp.dwExtraInfoLength > 0) {
        path += std::wstring(urlComp.lpszExtraInfo, urlComp.dwExtraInfoLength);
    }
    if (path.empty()) path = L"/";
    out.path = path;
    out.port = urlComp.nPort;
    out.is_https = (urlComp.nScheme == INTERNET_SCHEME_HTTPS);
    return true;
}

static Result<std::string> http_get_internal(std::string_view url, const fs::path* dest_file) {
    std::string current_url = std::string(url);
    const int max_redirects = 5;

    for (int redirect_count = 0; redirect_count < max_redirects; ++redirect_count) {
        HttpUrlComponents parts;
        if (!parse_url(current_url, parts)) {
            return Error(Code::Network, "invalid URL: " + current_url);
        }

        HINTERNET hSession = WinHttpOpen(
            L"rose/0.0.1",
            WINHTTP_ACCESS_TYPE_DEFAULT_PROXY,
            WINHTTP_NO_PROXY_NAME,
            WINHTTP_NO_PROXY_BYPASS,
            0
        );

        if (!hSession) {
            return Error(Code::Network, "failed to open WinHTTP session");
        }

        HINTERNET hConnect = WinHttpConnect(hSession, parts.host.c_str(), parts.port, 0);
        if (!hConnect) {
            WinHttpCloseHandle(hSession);
            return Error(Code::Network, "failed to connect to host: " + std::string(parts.host.begin(), parts.host.end()));
        }

        DWORD flags = parts.is_https ? WINHTTP_FLAG_SECURE : 0;
        HINTERNET hRequest = WinHttpOpenRequest(
            hConnect,
            L"GET",
            parts.path.c_str(),
            NULL,
            WINHTTP_NO_REFERER,
            WINHTTP_DEFAULT_ACCEPT_TYPES,
            flags
        );

        if (!hRequest) {
            WinHttpCloseHandle(hConnect);
            WinHttpCloseHandle(hSession);
            return Error(Code::Network, "failed to open HTTP request");
        }

        // Set timeouts (15 seconds)
        DWORD timeout_ms = static_cast<DWORD>(rose::CONNECT_TIMEOUT_SECS * 1000);
        WinHttpSetTimeouts(hRequest, timeout_ms, timeout_ms, timeout_ms, timeout_ms);

        // Auto-redirect
        DWORD option = WINHTTP_OPTION_REDIRECT_POLICY_ALWAYS;
        WinHttpSetOption(hRequest, WINHTTP_OPTION_REDIRECT_POLICY, &option, sizeof(option));

        if (!WinHttpSendRequest(hRequest, WINHTTP_NO_ADDITIONAL_HEADERS, 0, WINHTTP_NO_REQUEST_DATA, 0, 0, 0)) {
            WinHttpCloseHandle(hRequest);
            WinHttpCloseHandle(hConnect);
            WinHttpCloseHandle(hSession);
            return Error(Code::Network, "failed to send HTTP request to " + current_url);
        }

        if (!WinHttpReceiveResponse(hRequest, NULL)) {
            WinHttpCloseHandle(hRequest);
            WinHttpCloseHandle(hConnect);
            WinHttpCloseHandle(hSession);
            return Error(Code::Network, "failed to receive HTTP response from " + current_url);
        }

        DWORD statusCode = 0;
        DWORD statusCodeSize = sizeof(statusCode);
        WinHttpQueryHeaders(
            hRequest,
            WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
            WINHTTP_HEADER_NAME_BY_INDEX,
            &statusCode,
            &statusCodeSize,
            WINHTTP_NO_HEADER_INDEX
        );

        // Handle redirect if policy didn't catch it
        if (statusCode == 301 || statusCode == 302 || statusCode == 307 || statusCode == 308) {
            DWORD locSize = 0;
            WinHttpQueryHeaders(hRequest, WINHTTP_QUERY_LOCATION, NULL, NULL, &locSize, NULL);
            if (GetLastError() == ERROR_INSUFFICIENT_BUFFER) {
                std::vector<wchar_t> locBuf(locSize / sizeof(wchar_t) + 1);
                if (WinHttpQueryHeaders(hRequest, WINHTTP_QUERY_LOCATION, NULL, locBuf.data(), &locSize, NULL)) {
                    std::wstring wideLoc(locBuf.data());
                    current_url = std::string(wideLoc.begin(), wideLoc.end());
                    WinHttpCloseHandle(hRequest);
                    WinHttpCloseHandle(hConnect);
                    WinHttpCloseHandle(hSession);
                    continue;
                }
            }
        }

        if (statusCode < 200 || statusCode >= 300) {
            WinHttpCloseHandle(hRequest);
            WinHttpCloseHandle(hConnect);
            WinHttpCloseHandle(hSession);
            return Error(Code::Network, "HTTP error status " + std::to_string(statusCode) + " for " + current_url);
        }

        // Stream body
        std::ofstream out_file;
        if (dest_file != nullptr) {
            std::string err;
            if (dest_file->has_parent_path()) {
                paths::ensure_dir(dest_file->parent_path(), &err);
            }
            out_file.open(*dest_file, std::ios::binary);
            if (!out_file.is_open()) {
                WinHttpCloseHandle(hRequest);
                WinHttpCloseHandle(hConnect);
                WinHttpCloseHandle(hSession);
                return Error(Code::Store, "failed to open output file: " + dest_file->string());
            }
        }

        std::string body_text;
        DWORD bytesRead = 0;
        char buffer[32768];

        do {
            if (!WinHttpReadData(hRequest, buffer, sizeof(buffer), &bytesRead)) {
                WinHttpCloseHandle(hRequest);
                WinHttpCloseHandle(hConnect);
                WinHttpCloseHandle(hSession);
                if (dest_file) {
                    out_file.close();
                    fs::remove(*dest_file);
                }
                return Error(Code::DownloadFailed, "error reading HTTP response data from " + current_url);
            }

            if (bytesRead > 0) {
                if (dest_file) {
                    out_file.write(buffer, bytesRead);
                } else {
                    body_text.append(buffer, bytesRead);
                }
            }
        } while (bytesRead > 0);

        WinHttpCloseHandle(hRequest);
        WinHttpCloseHandle(hConnect);
        WinHttpCloseHandle(hSession);

        if (dest_file) {
            out_file.close();
            return std::string{};
        }
        return body_text;
    }

    return Error(Code::Network, "too many redirects encountered for " + std::string(url));
}

Result<std::string> fetch_text(std::string_view url) {
    return http_get_internal(url, nullptr);
}

Result<nlohmann::json> fetch_json(std::string_view url, Code error_code) {
    auto text_res = fetch_text(url);
    if (!text_res.ok()) {
        return text_res.error();
    }
    try {
        return nlohmann::json::parse(text_res.value());
    } catch (const std::exception& e) {
        return Error(error_code, "failed to parse JSON from " + std::string(url)).detail(e.what());
    }
}

Result<void> download_to(std::string_view url, const fs::path& dest) {
    auto res = http_get_internal(url, &dest);
    if (!res.ok()) {
        return res.error();
    }
    return Result<void>();
}

} // namespace rose::net
