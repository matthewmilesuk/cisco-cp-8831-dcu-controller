#include "web_address.h"

#include <algorithm>

#include "text.h"

namespace softkey {

static bool is_host(std::string_view host) {
    if (host.empty() || host.size() > 253 || host[0] == '-') return false;
    bool numbers = host.find(':') != host.npos;     // IPv6
    return std::all_of(host.begin(), host.end(), [&](char c) {
        if (numbers) return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || c == ':' || c == '.';
        return (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_';
    });
}

std::optional<WebAddress> WebAddress::parse(std::string_view text) {
    WebAddress out;
    auto start = lower(text.substr(0, 8));
    if (starts_with(start, "https://")) { out.secure = true; text.remove_prefix(8); }
    else if (starts_with(start, "http://")) { out.secure = false; text.remove_prefix(7); }
    else return std::nullopt;
    for (char &c : std::string(text)) if (static_cast<unsigned char>(c) <= ' ' || c == '\\' || c == 127) return std::nullopt;

    size_t end = std::min(text.find_first_of("/?#"), text.size());
    auto place = text.substr(0, end);
    text = text.substr(end);
    text = text.substr(0, text.find('#'));
    out.path = text.empty() || text[0] != '/' ? "/" + std::string(text) : std::string(text);

    std::string_view port;
    if (!place.empty() && place[0] == '[') {
        size_t close = place.find(']');
        if (close == place.npos || (close + 1 < place.size() && place[close + 1] != ':')) return std::nullopt;
        port = place.substr(std::min(close + 2, place.size()));
        place = place.substr(1, close - 1);
        if (place.find(':') == place.npos) return std::nullopt;
    } else if (size_t colon = place.find(':'); colon != place.npos) {
        port = place.substr(colon + 1);
        place = place.substr(0, colon);
        if (port.find(':') != port.npos) return std::nullopt;
    }
    out.host = lower(place);
    if (ends_with(out.host, ".")) out.host.pop_back();
    if (!is_host(out.host)) return std::nullopt;
    out.port = port.empty() ? (out.secure ? 443 : 80) : 0;
    if (port.size() > 5) return std::nullopt;
    for (char c : port) {
        if (c < '0' || c > '9') return std::nullopt;
        out.port = out.port * 10 + c - '0';
    }
    if (out.port < 1 || out.port > 65535) return std::nullopt;
    return out;
}

std::string WebAddress::text() const {
    std::string out = secure ? "https://" : "http://";
    out += host.find(':') == host.npos ? host : "[" + host + "]";
    if (port != (secure ? 443 : 80)) out += ":" + std::to_string(port);
    return out + path;
}

std::optional<WebAddress> WebAddress::follow(std::string_view location) const {
    auto start = lower(location.substr(0, 8));
    if (starts_with(start, "http://") || starts_with(start, "https://")) return parse(location);
    if (starts_with(location, "//")) return parse((secure ? "https:" : "http:") + std::string(location));
    size_t colon = location.find(':');
    if (colon != location.npos && colon < location.find_first_of("/?#")) return std::nullopt;     // another kind of address
    WebAddress base = *this;
    base.path = "";
    auto front = base.text();
    if (starts_with(location, "/")) return parse(front + std::string(location));
    auto folder = path.substr(0, path.find('?'));
    if (starts_with(location, "?")) return parse(front + folder + std::string(location));
    return parse(front + folder.substr(0, folder.rfind('/') + 1) + std::string(location));
}

std::string host_in(std::string_view text) {
    auto trimmed = trim(text);
    if (trimmed.find("://") == trimmed.npos) {
        if (std::count(trimmed.begin(), trimmed.end(), ':') > 1 && trimmed[0] != '[') trimmed = "[" + trimmed + "]";
        trimmed = "http://" + trimmed;
    }
    auto address = WebAddress::parse(trimmed);
    return address ? address->host : "";
}

platform::HttpReply fetch(platform::HttpRequest request, size_t longest, const std::function<std::string(const WebAddress &)> &why_not, std::string *ended_at) {
    platform::HttpReply reply;
    auto address = WebAddress::parse(request.url);
    int64_t ends = platform::now_ms() + request.timeout_ms;
    for (int hops = 0;; hops++) {
        auto fail = [&](std::string why) { platform::HttpReply failed; failed.error = std::move(why); return failed; };
        if (!address) return fail(hops ? "It was sent on to something that isn't a web address" : "That is not a web address");
        if (auto why = why_not(*address); !why.empty()) return fail(why);
        request.url = address->text();
        request.timeout_ms = int(ends - platform::now_ms());
        if (request.timeout_ms <= 0) return fail("No answer in time");
        reply = platform::fetch(request, longest);
        if (ended_at) *ended_at = request.url;
        int status = reply.status;
        auto location = reply.header("location");
        if (location.empty() || (status != 301 && status != 302 && status != 303 && status != 307 && status != 308)) return reply;
        if (hops == 5) return fail("It was sent round in circles");
        auto next = address->follow(location);
        if (next && address->secure && !next->secure) return fail("It was sent from a secure address to one that isn't");
        // A key is only for the place it was meant for
        if (next && !next->same_place(*address)) std::erase_if(request.headers, [](auto &header) {
            auto name = lower(header.first);
            return name == "authorization" || name == "cookie" || name == "x-api-key";
        });
        if (status == 303 || (status < 303 && request.method == "POST")) {
            request.method = "GET";
            request.body.clear();
            std::erase_if(request.headers, [](auto &header) { return lower(header.first) == "content-type"; });
        }
        address = next;
    }
}

}  // namespace softkey
