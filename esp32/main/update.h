// New versions of this firmware, and going back when one doesn't work
#pragma once
#include <functional>
#include <string>

#include "app.h"
#include "esp_http_server.h"
#include "web.h"

/// Checks a new version while storing it, to start next time. Returns what is wrong, or null.
const char *store_update(softkey::App &app, size_t size, const std::function<int(char *to, size_t most)> &read);
/// The rest of a POST with the new firmware as its body. Answers it.
esp_err_t receive_update(httpd_req_t *request, softkey::App &app);
/// Reads and drops the rest of a request that has been refused
esp_err_t throw_away(httpd_req_t *request, size_t left, size_t most);
/// Watches a new version for a while, then keeps it. Going back is by restarting, which the bootloader sees to.
void watch_new_version(softkey::App &app);
/// Something the website should mention, or empty
std::string update_news();
