// Stands in for the dial pad when there isn't one. It only knows what the real packets tell it.
// Lines on the console:
//   key 5            presses a key, and "unplug" and "plug" move its cable
//   screen           prints what it shows, in hex, but not while a real Wi-Fi password is being typed
//   health           memory, temperature and so on
//   lookup NAME      finds its address, which shows whether names work
//   zones            how many time zones can be found, which should be all of them
//   networks         how many Wi-Fi networks were found, without naming them
//   rest             Wi-Fi and hotspot off, and still off after a restart. "wake" undoes it, from the next restart.
//   update           stores a copy of this version as if it were a new one, and restarts
//   crash            does, to see that the version before comes back
//   ask POST /api/login {"password":"…"}     uses the website without a network. It stays logged in.
#include <arpa/inet.h>
#include <netdb.h>
#include <unistd.h>

#include <cstdio>
#include <ctime>
#include <memory>
#include <utility>

#include "driver/temperature_sensor.h"
#include "driver/uart.h"
#include "driver/usb_serial_jtag.h"
#include "driver/usb_serial_jtag_vfs.h"
#include "esp_ota_ops.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "pad.h"
#include "platform.h"
#include "text.h"
#include "update.h"
#include "zones.h"

using namespace softkey;

static const char *const RESTING = "/storage/resting";      // a file, whose being there is what counts
static App *app;
static Web *web;

static int read_console(char *to, int most) {
#if CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG
    return usb_serial_jtag_read_bytes(to, most, pdMS_TO_TICKS(20));
#else
    return uart_read_bytes(UART_NUM_0, to, most, pdMS_TO_TICKS(20));
#endif
}

static void ask(const std::string &line) {
    static std::string cookie;
    auto first = line.find(' '), second = std::min(line.find(' ', first + 1), line.size());
    WebRequest request;
    request.method = line.substr(0, first);
    auto uri = line.substr(first + 1, second - first - 1);
    request.path = uri.substr(0, uri.find('?'));
    if (auto mark = uri.find('?'); mark != uri.npos) request.query = uri.substr(mark + 1);
    if (second < line.size()) request.body = line.substr(second + 1);
    request.from = "console";
    request.header = [](const char *name) -> std::string {
        std::string_view header = name;
        return header == "host" ? "127.0.0.1" : header == "x-softkey" ? "1" : header == "cookie" ? cookie : "";
    };
    int64_t start = platform::now_ms();
    auto reply = web->handle(request);
    int took = int(platform::now_ms() - start);
    for (auto &[name, value] : reply.headers) if (name == "Set-Cookie") cookie = value.substr(0, value.find(';'));
    // Names of nearby networks say where someone lives, so they stay here
    if (auto json = Json::parse(reply.body); json && json->is(Json::Object)) {
        auto hide = [](Json &from) { if (from.has("places")) from.set("places", int(from["places"].items().size())); };
        hide(*json);
        if (json->has("network")) { auto network = (*json)["network"]; hide(network); json->set("network", network); }
        reply.body = json->write();
    } else if (reply.type != "text/plain") {
        reply.body = std::to_string(reply.body.size()) + " bytes";
    }
    printf("answer %d %d ms %s\n", reply.status, took, reply.body.c_str());
}

static void run(void *) {
    auto pad = std::make_unique<PretendPad>();
    auto screen = std::make_unique<Screen>();
    auto frame = std::make_unique<App::Frame>();
    KeyReader keys;
    std::string line;
    bool plugged = true;
    temperature_sensor_handle_t warmth = nullptr;
    temperature_sensor_config_t range = TEMPERATURE_SENSOR_CONFIG_DEFAULT(-10, 80);
#if CONFIG_ESP_CONSOLE_USB_SERIAL_JTAG
    usb_serial_jtag_driver_config_t config = USB_SERIAL_JTAG_DRIVER_CONFIG_DEFAULT();
    config.tx_buffer_size = config.rx_buffer_size = 4096;
    ESP_ERROR_CHECK(usb_serial_jtag_driver_install(&config));
    usb_serial_jtag_vfs_use_driver();
    if (temperature_sensor_install(&range, &warmth) == ESP_OK) temperature_sensor_enable(warmth);
#else
    ESP_ERROR_CHECK(uart_driver_install(UART_NUM_0, 1024, 0, 0, nullptr, 0));
#endif
    app->pad_changed(true, "Pretend dial pad");
    if (read_file(RESTING)) app->post([] { app->network().rest(); });
    for (;;) {
        if (app->frame(*frame, frame->number, 0)) screen->want(frame->bitmap, frame->lit, frame->contrast);
        while (plugged) {
            auto packet = screen->next();
            if (!packet) break;
            if (!pad->take(*packet)) printf("pad: that packet makes no sense\n");
            screen->sent();
        }
        char part[64];
        for (int i = 0, n = read_console(part, sizeof part); i < n; i++) {
            if (part[i] != '\n') { line += part[i]; continue; }
            line = trim(line);
            if (starts_with(line, "key ")) {
                uint8_t packet[64] = {0x30, 0, 8, 0, uint8_t(key_code(line.substr(4))), 0, 1};
                if (auto key = plugged ? keys.read(packet, 64, platform::now_ms()) : std::nullopt) app->key_pressed(key->key);
#if !CONFIG_SOFTKEY_PRETEND_WIFI
            } else if (line == "screen" && frame->typing) {
                printf("screen hidden, as someone is typing a real Wi-Fi password\n");
#endif
            } else if (line == "screen") {
                printf("screen %d %s\n", pad->lit, hex({reinterpret_cast<char *>(pad->bitmap.bytes.data()), pad->bitmap.bytes.size()}).c_str());
            } else if (line == "unplug" || line == "plug") {
                plugged = line == "plug";
                *pad = {};
                screen->forget();
                app->pad_changed(plugged, plugged ? "Pretend dial pad" : "Not plugged in");
            } else if (line == "health") {
                float degrees = 0;
                if (warmth) temperature_sensor_get_celsius(warmth, &degrees);
                Json about;
                std::string shown;
                app->call([&] { about = app->machine().about(); shown = app->clock_text(); });
                printf("health %.1f C, clock %lld shown as \"%s\" %s\n", degrees, static_cast<long long>(time(nullptr)), shown.c_str(), about.write().c_str());
            } else if (starts_with(line, "lookup ")) {
                addrinfo want{}, *found = nullptr;
                want.ai_family = AF_INET;
                char text[16] = "";
                int64_t start = platform::now_ms();
                int problem = getaddrinfo(line.substr(7).c_str(), nullptr, &want, &found);
                if (found) inet_ntoa_r(reinterpret_cast<sockaddr_in *>(found->ai_addr)->sin_addr, text, sizeof text);
                if (found) freeaddrinfo(found);
                printf("lookup %s in %d ms\n", problem ? ("failed " + std::to_string(problem)).c_str() : text, int(platform::now_ms() - start));
            } else if (line == "zones") {
                auto names = zone_names();
                int found = 0, all = 0;
                for (auto &name : split(names, '\n')) if (!name.empty()) all++, found += !zone_rule(name).empty();
                printf("zones %d of %d\n", found, all);
            } else if (line == "networks") {
                app->call([] { printf("networks %d%s\n", int(app->network().places().size()), app->network().is_scanning() ? " and still looking" : ""); });
            } else if (line == "rest") {
                app->call([] { app->network().rest(); });
                printf("resting%s\n", write_file(RESTING, "") ? "" : ", but only until it restarts");
            } else if (line == "wake") {
                unlink(RESTING);
            } else if (line == "update") {
                auto *running = esp_ota_get_running_partition();
                size_t at = 0;
                int64_t start = platform::now_ms();
                auto problem = store_update(*app, 2560 * 1024, [&](char *to, size_t most) { return esp_partition_read(running, std::exchange(at, at + most), to, most) == ESP_OK ? int(most) : -1; });
                printf("update %s in %d ms\n", problem ? problem : "stored", int(platform::now_ms() - start));
                if (!problem) app->post([] { app->machine().restart(); });
            } else if (line == "crash") {
                abort();
            } else if (starts_with(line, "ask ")) {
                ask(line.substr(4));
            }
            line.clear();
        }
    }
}

void start_pad(App &an_app, Board &, Web &a_web) {
    app = &an_app;
    web = &a_web;
    xTaskCreate(run, "pad", 12 * 1024, nullptr, 6, nullptr);
}
