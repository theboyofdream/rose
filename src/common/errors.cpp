#include "common/errors.hpp"
#include "intl/intl.hpp"
#include <sstream>

namespace rose {

std::string_view code_id(Code code) {
    switch (code) {
        case Code::PathCollision: return "ROSE-E1002";
        case Code::ForeignNvm: return "ROSE-E1003";
        case Code::InvalidLocale: return "ROSE-E1004";
        case Code::InvalidSpec: return "ROSE-E2000";
        case Code::VersionNotFound: return "ROSE-E2001";
        case Code::Unsupported: return "ROSE-E2002";
        case Code::IndexUnavailable: return "ROSE-E3001";
        case Code::ChecksumMismatch: return "ROSE-E3002";
        case Code::DownloadFailed: return "ROSE-E3003";
        case Code::Network: return "ROSE-E3004";
        case Code::NetGeneric: return "ROSE-E3999";
        case Code::NotInstalled: return "ROSE-E4001";
        case Code::StoreBusy: return "ROSE-E4002";
        case Code::Store: return "ROSE-E4999";
    }
    return "ROSE-E4999";
}

Category code_category(Code code) {
    std::string_view id = code_id(code);
    if (id.rfind("ROSE-E1", 0) == 0) return Category::SetupPath;
    if (id.rfind("ROSE-E2", 0) == 0) return Category::Resolution;
    if (id.rfind("ROSE-E3", 0) == 0) return Category::Network;
    return Category::Store;
}

Error::Error(Code code, std::string title)
    : code_(code), title_(std::move(title)) {}

Error& Error::detail(std::string line) {
    details_.push_back(std::move(line));
    return *this;
}

Error& Error::help(std::string step) {
    help_.push_back(std::move(step));
    return *this;
}

std::string Error::to_string() const {
    std::ostringstream ss;
    ss << intl::t(intl::Key::ErrLabel) << "[" << id() << "]: " << title_ << "\n";
    if (!details_.empty() || !help_.empty()) {
        ss << "  |\n";
        for (const auto& d : details_) {
            ss << "  |  " << d << "\n";
        }
        if (!help_.empty()) {
            ss << "  |\n";
            ss << "  " << intl::t(intl::Key::HelpLabel) << "\n";
            for (size_t i = 0; i < help_.size(); ++i) {
                ss << "  " << (i + 1) << ". " << help_[i] << "\n";
            }
        }
    }
    return ss.str();
}

std::ostream& operator<<(std::ostream& os, const Error& err) {
    return os << err.to_string();
}

} // namespace rose
