#include "update.h"

#include <algorithm>
#include <cstring>

#include "esp_app_format.h"
#include "esp_log.h"
#include "esp_ota_ops.h"
#include "esp_system.h"
#include "esp_timer.h"
#include "platform.h"

using namespace softkey;

static bool being_watched;

static esp_err_t say(httpd_req_t *request, const char *status, const std::string &problem) {
    httpd_resp_set_status(request, status);
    httpd_resp_set_type(request, "application/json");
    auto text = problem.empty() ? "{}" : Json::object({{"problem", problem}}).write();
    return httpd_resp_send(request, text.data(), text.size());
}

/// Hanging up on a browser that is still sending means it never sees the answer. So let it finish, within reason.
esp_err_t throw_away(httpd_req_t *request, size_t left, size_t most) {
    std::string part(4096, 0);
    for (int64_t ends = platform::now_ms() + 20000; left && most && platform::now_ms() < ends;) {
        int n = httpd_req_recv(request, part.data(), std::min({part.size(), left, most}));
        if (n <= 0) break;
        left -= n;
        most -= n;
    }
    return left ? ESP_FAIL : ESP_OK;        // ESP_FAIL hangs up
}

const char *store_update(App &app, size_t size, const std::function<int(char *to, size_t most)> &read) {
    if (being_watched) return "The last update is still being checked. Try again in a minute.";
    auto *place = esp_ota_get_next_update_partition(nullptr);
    if (!place || size > place->size) return "That file is too big.";
    constexpr size_t START = sizeof(esp_image_header_t) + sizeof(esp_image_segment_header_t), ENOUGH = START + sizeof(esp_app_desc_t);
    if (size < ENOUGH) return "That isn't Softkey's firmware.";

    std::string part(8192, 0);
    size_t have = 0, done = 0;
    esp_ota_handle_t update = 0;
    const char *problem = nullptr;
    while (done + have < size) {
        int n = read(part.data() + have, std::min(part.size() - have, size - done - have));
        if (n <= 0) { problem = "It stopped half way, so nothing was changed."; break; }
        have += n;
        if (!update) {
            if (have < ENOUGH) continue;
            esp_image_header_t head;
            esp_app_desc_t about;
            memcpy(&head, part.data(), sizeof head);
            memcpy(&about, part.data() + START, sizeof about);
            if (head.magic != ESP_IMAGE_HEADER_MAGIC || head.chip_id != ESP_CHIP_ID_ESP32S3 || about.magic_word != ESP_APP_DESC_MAGIC_WORD || strncmp(about.project_name, "softkey", sizeof about.project_name))
                return "That isn't Softkey's firmware for this board. The file is called softkey.bin.";
            if (esp_ota_begin(place, OTA_WITH_SEQUENTIAL_WRITES, &update) != ESP_OK) return "The new version could not be stored.";
            app.machine().log("Storing version " + std::string(about.version, strnlen(about.version, sizeof about.version)));
        }
        if (esp_ota_write(update, part.data(), have) != ESP_OK) { problem = "The new version could not be stored."; break; }
        if ((done + have) / 524288 != done / 524288) app.machine().log(std::to_string((done + have) / 1024) + " KB stored");
        done += have;
        have = 0;
    }
    // This checks the whole file against the checksum inside it
    if (problem) { esp_ota_abort(update); return problem; }
    if (esp_ota_end(update) != ESP_OK || esp_ota_set_boot_partition(place) != ESP_OK) return "The file is damaged, so nothing was changed.";
    return nullptr;
}

esp_err_t receive_update(httpd_req_t *request, App &app) {
    size_t left = request->content_len;
    int64_t ends = platform::now_ms() + 300000;
    auto problem = store_update(app, left, [&](char *to, size_t most) {
        int n;
        do n = httpd_req_recv(request, to, most); while (n == HTTPD_SOCK_ERR_TIMEOUT && platform::now_ms() < ends);
        if (n > 0) left -= n;
        return n;
    });
    if (problem) {
        say(request, "400 Bad Request", problem);
        return throw_away(request, left, 8 * 1024 * 1024);
    }
    say(request, "200 OK", "");
    app.post([&app] { app.machine().restart(); });
    return ESP_OK;
}

void watch_new_version(App &app) {
    esp_ota_img_states_t state;
    if (esp_ota_get_state_partition(esp_ota_get_running_partition(), &state) != ESP_OK || state != ESP_OTA_IMG_PENDING_VERIFY) return;
    being_watched = true;
    app.machine().log("This is a new version. Checking that it works before keeping it.");
    esp_timer_create_args_t args{};
    args.arg = &app;
    args.name = "new version";
    args.callback = [](void *given) {
        auto &app = *static_cast<App *>(given);
        if (!being_watched) return;
        // On the app's thread, so a stuck app never says yes
        app.post([&app] {
            int64_t up = platform::now_ms();
            bool reachable = app.network().kind() != Network::Offline || app.network().is_hotspot();
            if (being_watched && reachable && up > 30000) {
                being_watched = false;
                esp_ota_mark_app_valid_cancel_rollback();
                app.machine().log("The new version works, so it stays");
            }
        });
        if (platform::now_ms() > 300000 && being_watched) {
            app.machine().log("The new version can't be reached, so going back to the one before");
            esp_ota_mark_app_invalid_rollback_and_reboot();
        }
    };
    esp_timer_handle_t timer;
    ESP_ERROR_CHECK(esp_timer_create(&args, &timer));
    ESP_ERROR_CHECK(esp_timer_start_periodic(timer, 5000000));
}

std::string update_news() {
    if (being_watched) return "This version is new. It will be kept once it has worked for half a minute.";
    esp_app_desc_t about;
    auto *failed = esp_ota_get_last_invalid_partition();
    if (failed && esp_ota_get_partition_description(failed, &about) == ESP_OK)
        return "Version " + std::string(about.version, strnlen(about.version, sizeof about.version)) + " didn't work, so this one was put back.";
    return "";
}
