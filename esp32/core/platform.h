// What the rest needs from the machine it is on. main/ has these for the ESP32, and tests/host.cpp for a computer.
#pragma once
#include <cstdint>
#include <functional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace softkey::platform {

int64_t now_ms();                   // since starting, never goes back
int64_t clock();                    // seconds since 1970, or 0 if the time isn't known yet
void seed_random();                 // once, before the first
std::string random(size_t bytes);   // fit for secrets
std::string sha256(std::string_view data);
std::string pbkdf2(std::string_view password, std::string_view salt, int rounds);
/// Undo "deflate". `out` is already the right size, and it is false unless exactly that much comes out.
bool inflate(std::string_view in, std::string &out);

/// For threads that never touch the flash, so their stack can be in the large, slower memory
void start_thread(const char *name, size_t stack, std::function<void()> work);

/// Memory for scripts, from the large, slower kind
void *allocate(size_t size);
void *reallocate(void *old, size_t size);
void release(void *memory);
size_t size_of(const void *memory);

struct HttpRequest {
    std::string method = "GET", url;
    std::vector<std::pair<std::string, std::string>> headers;
    std::string body;
    int timeout_ms = 10000;
};
struct HttpReply {
    int status = 0;                 // 0 if there wasn't one, and then `error` says why
    std::vector<std::pair<std::string, std::string>> headers;       // names in small letters
    std::string body, error;
    std::string header(std::string_view name) const {
        for (auto &[key, value] : headers) if (key == name) return value;
        return "";
    }
};
/// One request. A redirect comes back as it is, and is never followed.
HttpReply fetch(const HttpRequest &request, size_t longest);
bool connect(const std::string &host, int port, int timeout_ms);
bool ping(const std::string &host, int timeout_ms);

}  // namespace softkey::platform
