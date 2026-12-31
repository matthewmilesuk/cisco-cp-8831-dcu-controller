// Stands in for the dial pad when there isn't one. It only knows what the real packets tell it.
// Lines on the console: "key 5" presses a key, "unplug" and "plug" move the cable, "screen" prints what it shows, in hex.
#include <cstdio>
#include <memory>

#include "driver/uart.h"
#include "esp_heap_caps.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "pad.h"
#include "platform.h"
#include "text.h"

using namespace softkey;

static App *app;

static void run(void *) {
    auto pad = std::make_unique<PretendPad>();
    auto screen = std::make_unique<Screen>();
    auto frame = std::make_unique<App::Frame>();
    KeyReader keys;
    std::string line;
    bool plugged = true;
    app->pad_changed(true, "Pretend dial pad");
    ESP_ERROR_CHECK(uart_driver_install(UART_NUM_0, 1024, 0, 0, nullptr, 0));
    for (;;) {
        if (app->frame(*frame, frame->number, 0)) screen->want(frame->bitmap, frame->lit, frame->contrast);
        while (plugged) {
            auto packet = screen->next();
            if (!packet) break;
            if (!pad->take(*packet)) printf("pad: that packet makes no sense\n");
            screen->sent();
        }
        char c;
        if (uart_read_bytes(UART_NUM_0, &c, 1, pdMS_TO_TICKS(20)) != 1) continue;
        if (c != '\n') { line += c; continue; }
        line = trim(line);
        if (starts_with(line, "key ")) {
            uint8_t packet[64] = {0x30, 0, 8, 0, uint8_t(key_code(line.substr(4))), 0, 1};
            if (auto key = plugged ? keys.read(packet, 64, platform::now_ms()) : std::nullopt) app->key_pressed(*key);
        } else if (line == "screen") {
            printf("screen %d %s\n", pad->lit, hex({reinterpret_cast<char *>(pad->bitmap.bytes.data()), pad->bitmap.bytes.size()}).c_str());
        } else if (line == "unplug" || line == "plug") {
            plugged = line == "plug";
            *pad = {};
            screen->forget();
            app->pad_changed(plugged, plugged ? "Pretend dial pad" : "Not plugged in");
        }
        line.clear();
    }
}

void start_pad(App &an_app, Board &) {
    app = &an_app;
    xTaskCreate(run, "pad", 6144, nullptr, 6, nullptr);
}
