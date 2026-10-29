#include "common/net.hpp"
#include "common/paths.hpp"
#include "constants.hpp"

#include <curl/curl.h>
#include <fstream>
#include <iostream>

namespace rose::net {

namespace fs = std::filesystem;

static size_t write_string_callback(void* contents, size_t size, size_t nmemb, void* userp) {
    size_t total = size * nmemb;
    auto* str = static_cast<std::string*>(userp);
    str->append(static_cast<char*>(contents), total);
    return total;
}

static size_t write_file_callback(void* contents, size_t size, size_t nmemb, void* userp) {
    size_t total = size * nmemb;
    auto* f = static_cast<std::ofstream*>(userp);
    f->write(static_cast<char*>(contents), total);
    return total;
}

Result<std::string> fetch_text(std::string_view url) {
    CURL* curl = curl_easy_init();
    if (!curl) {
        return Error(Code::Network, "failed to initialize libcurl");
    }

    std::string response;
    std::string s_url(url);

    curl_easy_setopt(curl, CURLOPT_URL, s_url.c_str());
    curl_easy_setopt(curl, CURLOPT_USERAGENT, std::string(rose::USER_AGENT).c_str());
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, write_string_callback);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &response);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, static_cast<long>(rose::CONNECT_TIMEOUT_SECS));
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);

    CURLcode res = curl_easy_perform(curl);
    long http_code = 0;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &http_code);
    curl_easy_cleanup(curl);

    if (res != CURLE_OK) {
        return Error(Code::Network, "libcurl request failed for " + s_url)
            .detail(curl_easy_strerror(res));
    }

    if (http_code < 200 || http_code >= 300) {
        return Error(Code::Network, "HTTP status " + std::to_string(http_code) + " for " + s_url);
    }

    return response;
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
    std::string err;
    if (dest.has_parent_path()) {
        paths::ensure_dir(dest.parent_path(), &err);
    }

    std::ofstream out_file(dest, std::ios::binary);
    if (!out_file.is_open()) {
        return Error(Code::Store, "failed to open output file: " + dest.string());
    }

    CURL* curl = curl_easy_init();
    if (!curl) {
        return Error(Code::Network, "failed to initialize libcurl");
    }

    std::string s_url(url);
    curl_easy_setopt(curl, CURLOPT_URL, s_url.c_str());
    curl_easy_setopt(curl, CURLOPT_USERAGENT, std::string(rose::USER_AGENT).c_str());
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, write_file_callback);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &out_file);
    curl_easy_setopt(curl, CURLOPT_CONNECTTIMEOUT, static_cast<long>(rose::CONNECT_TIMEOUT_SECS));
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYPEER, 1L);
    curl_easy_setopt(curl, CURLOPT_SSL_VERIFYHOST, 2L);

    CURLcode res = curl_easy_perform(curl);
    long http_code = 0;
    curl_easy_getinfo(curl, CURLINFO_RESPONSE_CODE, &http_code);
    curl_easy_cleanup(curl);
    out_file.close();

    if (res != CURLE_OK) {
        fs::remove(dest);
        return Error(Code::DownloadFailed, "libcurl download failed for " + s_url)
            .detail(curl_easy_strerror(res));
    }

    if (http_code < 200 || http_code >= 300) {
        fs::remove(dest);
        return Error(Code::DownloadFailed, "HTTP status " + std::to_string(http_code) + " for " + s_url);
    }

    return Result<void>();
}

} // namespace rose::net
