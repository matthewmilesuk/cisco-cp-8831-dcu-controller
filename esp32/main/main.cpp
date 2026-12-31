// Softkey on an ESP32-S3: runs the dial pad by itself. This starts the parts and joins them up.
#include "built_in.h"
#include "esp_app_desc.h"
#include "esp_attr.h"
#include "esp_littlefs.h"
#include "esp_log.h"
#include "esp_system.h"
#include "esp_task_wdt.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "machine.h"
#include "nvs_flash.h"
#include "pad.h"
#include "platform.h"
#include "server.h"
#include "update.h"

using namespace softkey;

// Kept through a crash, but not through the power going
RTC_NOINIT_ATTR static uint32_t crashes, crashes_check;

/// How many times in a row it has crashed soon after starting
static uint32_t count_crashes() {
    auto why = esp_reset_reason();
    bool crashed = why == ESP_RST_PANIC || why == ESP_RST_INT_WDT || why == ESP_RST_TASK_WDT || why == ESP_RST_WDT;
    if (!crashed || crashes_check != ~crashes) crashes = 0;
    else crashes++;
    crashes_check = ~crashes;
    return crashes;
}

extern "C" void app_main() {
    platform::seed_random();
    if (nvs_flash_init() != ESP_OK) {       // only the radio's own measurements are in it
        ESP_ERROR_CHECK(nvs_flash_erase());
        ESP_ERROR_CHECK(nvs_flash_init());
    }
    esp_vfs_littlefs_conf_t storage{};
    storage.base_path = "/storage";
    storage.partition_label = "storage";
    storage.format_if_mount_failed = true;
    ESP_ERROR_CHECK(esp_vfs_littlefs_register(&storage));

    static Board board;
    board.begin();
    static App app("/storage", built_ins(), board, esp_app_get_description()->version);
    if (count_crashes() >= 3) app.start_carefully();
    static Web web(app, web_files());
    board.connect(app);
    start_pad(app, board, web);
    start_server(app, web);
    watch_new_version(app);

    // The app saves to flash, so its stack has to be in the fast memory
    xTaskCreate([](void *) {
        esp_task_wdt_add(nullptr);
        app.on_tick = [] { esp_task_wdt_reset(); if (crashes && platform::now_ms() > 120000) { crashes = 0; crashes_check = ~crashes; } };
        app.run();
        vTaskDelete(nullptr);
    }, "app", 16 * 1024, nullptr, 5, nullptr);

#if CONFIG_SOFTKEY_BROKEN
    vTaskDelay(pdMS_TO_TICKS(5000));
    abort();
#endif
}
