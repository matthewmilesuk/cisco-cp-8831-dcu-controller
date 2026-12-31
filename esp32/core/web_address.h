// Web addresses, and keeping plugins to the places they said they would go
#pragma once
#include <functional>
#include <optional>
#include <string>
#include <string_view>

#include "platform.h"

namespace softkey {

struct WebAddress {
    bool secure;
    std::string host;       // in small letters, without [ ] or a last dot
    int port;
    std::string path;       // and query

    static std::optional<WebAddress> parse(std::string_view text);
    /// Where a redirect from here goes
    std::optional<WebAddress> follow(std::string_view location) const;
    /// Written out from its parts, so nothing else can read it differently
    std::string text() const;
    bool same_place(const WebAddress &other) const { return secure == other.secure && host == other.host && port == other.port; }
};

/// The host in "nas.local", "nas.local:8080" or "http://nas.local:8080/path". Empty if there isn't one.
std::string host_in(std::string_view text);

/// Fetch, following redirects only where `why_not` returns nothing. It is asked before every step.
platform::HttpReply fetch(platform::HttpRequest request, size_t longest, const std::function<std::string(const WebAddress &)> &why_not,
                          std::string *ended_at = nullptr);

}  // namespace softkey
