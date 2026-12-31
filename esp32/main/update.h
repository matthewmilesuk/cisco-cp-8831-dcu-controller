// New versions of this firmware, and going back when one doesn't work
#pragma once
#include <string>

#include "app.h"
#include "esp_http_server.h"
#include "web.h"

/// The rest of a POST with the new firmware as its body. Answers it.
esp_err_t receive_update(httpd_req_t *request, softkey::App &app);
/// Watches a new version for a while, then keeps it. Going back is by restarting, which the bootloader sees to.
void watch_new_version(softkey::App &app);
/// Something the website should mention, or empty
std::string update_news();
