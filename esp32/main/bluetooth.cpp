#include "bluetooth.h"

#include <algorithm>
#include <cstring>
#include <memory>

#include "esp_event.h"
#include "esp_heap_caps.h"
#include "esp_log.h"
#include "esp_srp.h"
#include "freertos/FreeRTOS.h"
#include "freertos/queue.h"
#include "freertos/task.h"
#include "platform.h"
#include "protocomm.h"
#include "protocomm_security2.h"
#if CONFIG_SOFTKEY_BLUETOOTH
#include "protocomm_ble.h"
#else
#include "esp_http_server.h"
#include "protocomm_httpd.h"
static httpd_handle_t server;
#endif
#include "text.h"
#include "wifi_provisioning/wifi_config.h"
#include "wifi_provisioning/wifi_scan.h"
extern "C" {
#include "wifi_ctrl.h"
}

using namespace softkey;

static const char *TAG = "bluetooth";
static const char USER[] = "wifiprov";      // the name that Espressif's apps give

struct Order { bool open; App *app; std::string name, code; std::function<void()> done; };

// One at a time. The app's thread never waits for Bluetooth's, as Bluetooth's waits for the app's.
static App *app;
static protocomm_t *link_;
static char *salt, *verifier;
static std::string code;                    // of this time
static int wrong;

// The session: only someone with the code gets any further

/// Counts here, on the same thread as the answer, so nobody gets a fourth try by being quick
static esp_err_t check_code(protocomm_security_handle_t handle, const void *params, uint32_t session, const uint8_t *in, ssize_t in_size, uint8_t **out, ssize_t *out_size, void *data) {
    if (wrong >= Network::WRONG_CODES) return ESP_FAIL;
    esp_err_t error = protocomm_security2.security_req_handler(handle, params, session, in, in_size, out, out_size, data);
    if (error != ESP_OK && ++wrong == Network::WRONG_CODES) app->post([mine = code] { app->network().bluetooth(mine, Network::Refused); });
    return error;
}

// What the phone can ask for. These come from Bluetooth's thread, and only after the code was right.

static bool with_network(const std::function<void(Network &network, int64_t now)> &work) {
    bool open = false;
    app->call([&] {
        auto &network = app->network();
        open = network.bluetooth() == Network::Open && network.bluetooth_code() == code;
        if (open) work(network, platform::now_ms());
    });
    return open;
}

static std::vector<WifiPlace> places;       // as they were when the phone asked how many

static esp_err_t start_scan(bool wait, bool, uint8_t, uint32_t, wifi_prov_scan_ctx_t **) {
    bool looking = with_network([](Network &network, int64_t now) { network.look(now); });
    if (!looking) return ESP_FAIL;
    for (int i = 0; wait && looking && i < 40; i++) {
        vTaskDelay(pdMS_TO_TICKS(200));
        looking = false;
        with_network([&](Network &network, int64_t) { looking = network.is_scanning(); });
    }
    return ESP_OK;
}

static esp_err_t scan_status(bool *finished, uint16_t *count, wifi_prov_scan_ctx_t **) {
    places.clear();
    bool there = with_network([&](Network &network, int64_t) {
        *finished = !network.is_scanning();
        for (auto &place : network.places()) if (place.cannot.empty()) places.push_back(place);
    });
    *count = places.size();
    return there ? ESP_OK : ESP_FAIL;
}

static esp_err_t scan_result(uint16_t at, wifi_prov_scan_result_t *out, wifi_prov_scan_ctx_t **) {
    *out = {};      // blank for one that isn't there: an error here would leave gaps that the library trips over
    if (at >= places.size()) return ESP_OK;
    auto &place = places[at];
    memcpy(out->ssid, place.name.data(), std::min(place.name.size(), sizeof out->ssid));
    out->rssi = place.signal;
    out->auth = place.locked ? WIFI_AUTH_WPA2_PSK : WIFI_AUTH_OPEN;
    return ESP_OK;
}

static wifi_prov_config_set_data_t chosen;
static int successes = -1;                  // before this try, or -1 before any

static esp_err_t set_wifi(const wifi_prov_config_set_data_t *given, wifi_prov_ctx_t **) {
    size_t name = strlen(given->ssid), password = strlen(given->password);
    if (!name || (password && password < 8)) return ESP_FAIL;
    chosen = *given;
    return ESP_OK;
}

static esp_err_t join(wifi_prov_ctx_t **) {
    if (!chosen.ssid[0]) return ESP_FAIL;
    bool there = with_network([](Network &network, int64_t now) {
        successes = network.successes();
        network.try_wifi({chosen.ssid, chosen.password}, now);
    });
    chosen = {};        // it isn't needed again
    return there ? ESP_OK : ESP_FAIL;
}

static esp_err_t how_it_went(wifi_prov_config_get_data_t *out, wifi_prov_ctx_t **) {
    *out = {};
    out->wifi_state = WIFI_PROV_STA_CONNECTING;
    with_network([&](Network &network, int64_t) {
        if (successes < 0 || network.is_trying()) return;
        if (network.successes() > successes) {
            out->wifi_state = WIFI_PROV_STA_CONNECTED;
            auto &info = out->conn_info;
            snprintf(info.ip_addr, sizeof info.ip_addr, "%s", network.address().c_str());
            snprintf(info.ssid, sizeof info.ssid, "%s", network.wifi_name().c_str());
            memset(info.bssid, 0xff, sizeof info.bssid);        // not told. The library reads past the end if it is 0.
        } else {
            out->wifi_state = WIFI_PROV_STA_DISCONNECTED;
            out->fail_reason = starts_with(network.trial_problem(), "That password") ? WIFI_PROV_STA_AUTH_ERROR : WIFI_PROV_STA_AP_NOT_FOUND;
        }
    });
    return ESP_OK;
}

// Starting and stopping

static void stop() {
    if (link_) {
#if CONFIG_SOFTKEY_BLUETOOTH
        protocomm_ble_stop(link_);
#else
        protocomm_httpd_stop(link_);
        httpd_stop(server);
#endif
        protocomm_delete(link_);
    }
    link_ = nullptr;
    free(salt);
    free(verifier);
    salt = verifier = nullptr;
    places = {};
    chosen = {};
}

static esp_err_t start(const std::string &name) {
    wrong = 0;
    successes = -1;
    static protocomm_security2_params_t params;
    params = {};
    int verifier_size = 0;
    params.salt_len = 16;
    esp_err_t error = esp_srp_gen_salt_verifier(USER, sizeof USER - 1, code.data(), code.size(), &salt, params.salt_len, &verifier, &verifier_size);
    if (error != ESP_OK) return error;
    params.salt = salt;
    params.verifier = verifier;
    params.verifier_len = verifier_size;

    link_ = protocomm_new();
    if (!link_) return ESP_ERR_NO_MEM;
#if CONFIG_SOFTKEY_BLUETOOTH
    static protocomm_ble_name_uuid_t parts[] = {{"prov-ctrl", 0xff4f}, {"prov-scan", 0xff50}, {"prov-session", 0xff51}, {"prov-config", 0xff52}, {"proto-ver", 0xff53}};
    protocomm_ble_config_t config{};
    snprintf(config.device_name, sizeof config.device_name, "%s", name.c_str());
    const uint8_t service[] = {0x07, 0xed, 0x9b, 0x2d, 0x0f, 0x06, 0x7c, 0x87, 0x9b, 0x43, 0x43, 0x6b, 0x4d, 0x24, 0x75, 0x17};
    memcpy(config.service_uuid, service, sizeof service);
    config.nu_lookup = parts;
    config.nu_lookup_count = std::size(parts);
    config.ble_sm_sc = 1;
    error = protocomm_ble_start(link_, &config);
#else
    protocomm_httpd_config_t config{};
    httpd_config_t own = HTTPD_DEFAULT_CONFIG();
    own.server_port = 8032;
    own.ctrl_port++;        // the website has the usual one
    own.stack_size = 6144;
    config.ext_handle_provided = true;
    config.data.handle = &server;
    error = httpd_start(&server, &own);
    if (error == ESP_OK) error = protocomm_httpd_start(link_, &config);
#endif
    if (error != ESP_OK) {      // so there is nothing to stop
        protocomm_delete(link_);
        link_ = nullptr;
        return error;
    }
    static protocomm_security_t locked;
    locked = protocomm_security2;
    locked.security_req_handler = check_code;
    static wifi_prov_scan_handlers_t scan = {start_scan, scan_status, scan_result, nullptr};
    static wifi_prov_config_handlers_t wifi = {how_it_went, set_wifi, join, nullptr};
    static wifi_ctrl_handlers_t control = {[]() -> esp_err_t { return ESP_OK; }, []() -> esp_err_t { return ESP_FAIL; }};      // after a failure, it can simply choose again
    if ((error = protocomm_set_version(link_, "proto-ver", R"({"prov":{"ver":"v1.1","sec_ver":2,"sec_patch_ver":1,"cap":["wifi_scan"]}})")) != ESP_OK) return error;
    if ((error = protocomm_set_security(link_, "prov-session", &locked, &params)) != ESP_OK) return error;
    if ((error = protocomm_add_endpoint(link_, "prov-scan", wifi_prov_scan_handler, &scan)) != ESP_OK) return error;
    if ((error = protocomm_add_endpoint(link_, "prov-ctrl", wifi_ctrl_handler, &control)) != ESP_OK) return error;
    return protocomm_add_endpoint(link_, "prov-config", wifi_prov_config_data_handler, &wifi);
}

static void say_memory(const char *when) {
    ESP_LOGI(TAG, "%s: %u KB of fast memory free, %u KB in one piece", when, unsigned(heap_caps_get_free_size(MALLOC_CAP_INTERNAL) / 1024),
             unsigned(heap_caps_get_largest_free_block(MALLOC_CAP_INTERNAL) / 1024));
}

static void run(void *given) {
    auto orders = static_cast<QueueHandle_t>(given);
    for (Order *next; xQueueReceive(orders, &next, portMAX_DELAY);) {
        std::unique_ptr<Order> order(next);
        stop();
        if (order->open) {
            app = order->app;
            code = order->code;
            say_memory("Before starting");
            esp_err_t error = start(order->name);
            if (error != ESP_OK) {
                ESP_LOGW(TAG, "Couldn't start: %s", esp_err_to_name(error));
                stop();
            } else {
                say_memory("Started");
            }
            app->post([mine = code, state = error == ESP_OK ? Network::Open : Network::Broken] { app->network().bluetooth(mine, state); });
        } else {
            say_memory("Stopped");
            if (app && order->done) app->post(order->done);
        }
    }
}

static void put(Order *order) {
    static QueueHandle_t orders;
    if (!orders) {
        orders = xQueueCreate(8, sizeof(Order *));
        auto guest = [](void *, esp_event_base_t base, int32_t id, void *) {
            if (app && base == PROTOCOMM_SECURITY_SESSION_EVENT && id == PROTOCOMM_SECURITY_SESSION_SETUP_OK) app->post([] { app->network().bluetooth_guest(true); });
#if CONFIG_SOFTKEY_BLUETOOTH
            if (app && base == PROTOCOMM_TRANSPORT_BLE_EVENT && id == PROTOCOMM_TRANSPORT_BLE_DISCONNECTED) app->post([] { app->network().bluetooth_guest(false); });
#endif
        };
        esp_event_handler_register(PROTOCOMM_SECURITY_SESSION_EVENT, ESP_EVENT_ANY_ID, guest, nullptr);
#if CONFIG_SOFTKEY_BLUETOOTH
        esp_event_handler_register(PROTOCOMM_TRANSPORT_BLE_EVENT, ESP_EVENT_ANY_ID, guest, nullptr);
#endif
        xTaskCreate(run, "bluetooth", 6144, orders, 5, nullptr);
    }
    xQueueSend(orders, &order, portMAX_DELAY);
}

void open_bluetooth(App &an_app, const std::string &name, const std::string &code) { put(new Order{true, &an_app, name, code, {}}); }
void close_bluetooth(std::function<void()> done) { put(new Order{false, nullptr, "", "", std::move(done)}); }
