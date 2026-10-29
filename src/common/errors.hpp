#pragma once

#include <string>
#include <string_view>
#include <vector>
#include <iostream>

namespace rose {

enum class Code {
    PathCollision,
    ForeignNvm,
    InvalidLocale,
    InvalidSpec,
    VersionNotFound,
    Unsupported,
    IndexUnavailable,
    ChecksumMismatch,
    DownloadFailed,
    Network,
    NetGeneric,
    NotInstalled,
    StoreBusy,
    Store,
};

enum class Category {
    SetupPath,
    Resolution,
    Network,
    Store,
};

std::string_view code_id(Code code);
Category code_category(Code code);

class Error {
public:
    Error(Code code, std::string title);

    Error& detail(std::string line);
    Error& help(std::string step);

    Code code() const { return code_; }
    std::string_view id() const { return code_id(code_); }
    const std::string& title() const { return title_; }
    const std::vector<std::string>& details() const { return details_; }
    const std::vector<std::string>& help_steps() const { return help_; }

    std::string to_string() const;

private:
    Code code_;
    std::string title_;
    std::vector<std::string> details_;
    std::vector<std::string> help_;
};

std::ostream& operator<<(std::ostream& os, const Error& err);

template <typename T>
class Result {
public:
    Result(T val) : has_val_(true), val_(std::move(val)), err_(Code::Store, "") {}
    Result(Error err) : has_val_(false), err_(std::move(err)) {}

    bool ok() const { return has_val_; }
    explicit operator bool() const { return has_val_; }

    T& value() { return val_; }
    const T& value() const { return val_; }

    const Error& error() const { return err_; }

private:
    bool has_val_;
    T val_{};
    Error err_;
};

template <>
class Result<void> {
public:
    Result() : has_val_(true), err_(Code::Store, "") {}
    Result(Error err) : has_val_(false), err_(std::move(err)) {}

    bool ok() const { return has_val_; }
    explicit operator bool() const { return has_val_; }

    const Error& error() const { return err_; }

private:
    bool has_val_;
    Error err_;
};

} // namespace rose
