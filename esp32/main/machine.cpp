#include "machine.h"

#include <sys/socket.h>

#include <algorithm>
#include <cstring>
#include <memory>

#include "bluetooth.h"
#include "driver/gpio.h"
#include "driver/spi_master.h"
#include "esp_eth.h"
#include "esp_heap_caps.h"
#include "esp_littlefs.h"
#include "esp_log.h"
#include "esp_mac.h"
#include "esp_netif_sntp.h"
#include "esp_system.h"
#include "esp_wifi.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "platform.h"
#if CONFIG_SOFTKEY_PRETEND_WIFI
#include "../tests/pretend_wifi.h"
#endif
#include "text.h"
#include "update.h"

using namespace softkey;

static const char *TAG = "softkey";

// The W5500 network chip on the Waveshare ESP32-S3-ETH, from its circuit diagram
enum { ETH_MISO = 12, ETH_MOSI = 11, ETH_SCLK = 13, ETH_CS = 14, ETH_RESET = 9, ETH_INTERRUPT = 10 };

void Board::log(const std::string &text) { ESP_LOGI(TAG, "%s", text.c_str()); }

void Board::begin() {
    ESP_ERROR_CHECK(esp_netif_init());
    ESP_ERROR_CHECK(esp_event_loop_create_default());
#if !CONFIG_SOFTKEY_QEMU_NETWORK        // which has no sensor
    temperature_sensor_config_t range = TEMPERATURE_SENSOR_CONFIG_DEFAULT(-10, 80);
    if (temperature_sensor_install(&range, &warmth_) != ESP_OK || temperature_sensor_enable(warmth_) != ESP_OK) warmth_ = nullptr;
#endif
}

void Board::connect(App &app) {
    app_ = &app;
    auto listen = [](void *board, esp_event_base_t base, int32_t id, void *data) { static_cast<Board *>(board)->on_event(base, id, data); };
    ESP_ERROR_CHECK(esp_event_handler_register(IP_EVENT, ESP_EVENT_ANY_ID, listen, this));
    ESP_ERROR_CHECK(esp_event_handler_register(ETH_EVENT, ESP_EVENT_ANY_ID, listen, this));
#if CONFIG_SOFTKEY_WIFI
    ESP_ERROR_CHECK(esp_event_handler_register(WIFI_EVENT, ESP_EVENT_ANY_ID, listen, this));
    start_wifi();
#endif
    start_wired();
}

static std::string text_of(const esp_ip4_addr_t &ip) {
    char text[16];
    esp_ip4addr_ntoa(&ip, text, sizeof text);
    return text;
}

/// Comes from the event thread, so everything is passed on to the app's own
void Board::on_event(esp_event_base_t base, int32_t id, void *data) {
    auto tell = [this](auto what) { app_->post([this, what] { what(app_->network(), platform::now_ms()); }); };
    if (base == IP_EVENT && (id == IP_EVENT_ETH_GOT_IP || id == IP_EVENT_STA_GOT_IP)) {
        auto address = text_of(static_cast<ip_event_got_ip_t *>(data)->ip_info.ip);
        if (id == IP_EVENT_ETH_GOT_IP) tell([address](Network &network, int64_t now) { network.wired(address, now); });
        else tell([address](Network &network, int64_t now) { network.joined(address, now); });
        app_->post([this] { start_time(); });       // it waits longer after each try, so don't leave it waiting
    } else if ((base == ETH_EVENT && id == ETHERNET_EVENT_DISCONNECTED) || (base == IP_EVENT && id == IP_EVENT_ETH_LOST_IP)) {
        tell([](Network &network, int64_t now) { network.wired("", now); });
    }
#if CONFIG_SOFTKEY_WIFI
    if (base != WIFI_EVENT) return;
    if (id == WIFI_EVENT_STA_DISCONNECTED) {
        auto &left = *static_cast<wifi_event_sta_disconnected_t *>(data);
        int reason = left.reason;
        std::string name(reinterpret_cast<char *>(left.ssid), left.ssid_len);
        if (reason == WIFI_REASON_ASSOC_LEAVE) return;      // it was asked to
        std::string why;
        switch (reason) {
        case WIFI_REASON_NO_AP_FOUND: why = "It couldn't be found. Is it in range?"; break;
        case WIFI_REASON_AUTH_EXPIRE: case WIFI_REASON_4WAY_HANDSHAKE_TIMEOUT: case WIFI_REASON_AUTH_FAIL:
        case WIFI_REASON_HANDSHAKE_TIMEOUT: case WIFI_REASON_MIC_FAILURE: why = "That password didn't work"; break;
        case WIFI_REASON_NO_AP_FOUND_W_COMPATIBLE_SECURITY: case WIFI_REASON_NO_AP_FOUND_IN_AUTHMODE_THRESHOLD: why = "Its security is too old, or it needs a password."; break;
        default: why = "It wouldn't let Softkey join (reason " + std::to_string(reason) + ").";
        }
        tell([why, name](Network &network, int64_t now) { network.lost(why, now, name); });
    } else if (id == WIFI_EVENT_AP_STACONNECTED || id == WIFI_EVENT_AP_STADISCONNECTED) {
        tell([](Network &network, int64_t) {
            wifi_sta_list_t list{};
            esp_wifi_ap_get_sta_list(&list);
            network.guests(list.num);
        });
    } else if (id == WIFI_EVENT_SCAN_DONE) {
        uint16_t count = 0;
        esp_wifi_scan_get_ap_num(&count);
        std::vector<wifi_ap_record_t> found(std::min<int>(count, 40));
        count = found.size();
        esp_wifi_scan_get_ap_records(&count, found.data());
        std::vector<WifiPlace> places;
        for (int i = 0; i < count; i++) {
            std::string raw = reinterpret_cast<const char *>(found[i].ssid), name = clean_utf8(raw), cannot;
            switch (found[i].authmode) {
            case WIFI_AUTH_OPEN: case WIFI_AUTH_WPA2_PSK: case WIFI_AUTH_WPA_WPA2_PSK: case WIFI_AUTH_WPA3_PSK: case WIFI_AUTH_WPA2_WPA3_PSK: break;
            case WIFI_AUTH_WEP: case WIFI_AUTH_WPA_PSK: cannot = "Its security is too old to be safe.\nIts owner should change it to WPA2"; break;
            case WIFI_AUTH_WPA2_ENTERPRISE: case WIFI_AUTH_WPA3_ENTERPRISE: case WIFI_AUTH_WPA2_WPA3_ENTERPRISE: case WIFI_AUTH_WPA3_ENT_192: case WIFI_AUTH_WPA_ENTERPRISE:
                cannot = "It wants a user name as well,\nwhich Softkey can't give it"; break;
            default: cannot = "It has a kind of security\nthat Softkey doesn't know";
            }
            if (name != raw) cannot = "Its name has letters in it\nthat Softkey can't use";
            places.push_back({name, found[i].rssi, found[i].authmode != WIFI_AUTH_OPEN, cannot});
        }
        tell([places](Network &network, int64_t) { network.scanned(places); });
    }
#endif
}

// Wired

void Board::start_wired() {
    esp_eth_mac_t *mac = nullptr;
    esp_eth_phy_t *phy = nullptr;
    eth_mac_config_t mac_config = ETH_MAC_DEFAULT_CONFIG();
    eth_phy_config_t phy_config = ETH_PHY_DEFAULT_CONFIG();
#if CONFIG_SOFTKEY_QEMU_NETWORK
    phy_config.autonego_timeout_ms = 100;
    mac = esp_eth_mac_new_openeth(&mac_config);
    phy = esp_eth_phy_new_dp83848(&phy_config);
#else
    // The same firmware is for boards with and without the chip, so look for it. The pins are spare on the ones without.
    spi_bus_config_t bus{};
    bus.miso_io_num = ETH_MISO;
    bus.mosi_io_num = ETH_MOSI;
    bus.sclk_io_num = ETH_SCLK;
    bus.quadwp_io_num = bus.quadhd_io_num = -1;
    if (spi_bus_initialize(SPI2_HOST, &bus, SPI_DMA_CH_AUTO) != ESP_OK) return;
    spi_device_interface_config_t device{};
    device.mode = 0;
    device.clock_speed_hz = 20 * 1000 * 1000;
    device.queue_size = 20;
    device.spics_io_num = ETH_CS;
    gpio_install_isr_service(0);
    eth_w5500_config_t chip = ETH_W5500_DEFAULT_CONFIG(SPI2_HOST, &device);
    chip.int_gpio_num = ETH_INTERRUPT;
    phy_config.reset_gpio_num = ETH_RESET;
    mac = esp_eth_mac_new_w5500(&chip, &mac_config);
    phy = esp_eth_phy_new_w5500(&phy_config);
#endif
    esp_eth_config_t config = ETH_DEFAULT_CONFIG(mac, phy);
    esp_eth_handle_t handle = nullptr;
    if (!mac || !phy || esp_eth_driver_install(&config, &handle) != ESP_OK) {
        log("No network socket on this board (an error or two above is expected)");
        if (mac) mac->del(mac);
        if (phy) phy->del(phy);
#if !CONFIG_SOFTKEY_QEMU_NETWORK
        spi_bus_free(SPI2_HOST);
        for (int pin : {ETH_MISO, ETH_MOSI, ETH_SCLK, ETH_CS, ETH_RESET, ETH_INTERRUPT}) gpio_reset_pin(gpio_num_t(pin));
#endif
        return;
    }
    uint8_t address[6];     // the chip has none of its own
    esp_read_mac(address, ESP_MAC_ETH);
    esp_eth_ioctl(handle, ETH_CMD_S_MAC_ADDR, address);
    esp_netif_config_t netif = ESP_NETIF_DEFAULT_ETH();
    wired_ = esp_netif_new(&netif);
    if (!name_.empty()) esp_netif_set_hostname(wired_, name_.c_str());
    ESP_ERROR_CHECK(esp_netif_attach(wired_, esp_eth_new_netif_glue(handle)));
    ESP_ERROR_CHECK(esp_eth_start(handle));
}

// Wi-Fi

bool Board::has_wifi() {
#if CONFIG_SOFTKEY_WIFI || CONFIG_SOFTKEY_PRETEND_WIFI
    return true;
#else
    return false;
#endif
}

#if CONFIG_SOFTKEY_WIFI

void Board::start_wifi() {
    wifi_ = esp_netif_create_default_wifi_sta();
    hotspot_netif_ = esp_netif_create_default_wifi_ap();
    static char here[] = "http://192.168.4.1/";     // tells a phone where the set-up page is
    esp_netif_dhcps_stop(hotspot_netif_);
    esp_netif_dhcps_option(hotspot_netif_, ESP_NETIF_OP_SET, ESP_NETIF_CAPTIVEPORTAL_URI, here, strlen(here));
    esp_netif_dhcps_start(hotspot_netif_);
    wifi_init_config_t config = WIFI_INIT_CONFIG_DEFAULT();
    ESP_ERROR_CHECK(esp_wifi_init(&config));
    ESP_ERROR_CHECK(esp_wifi_set_storage(WIFI_STORAGE_RAM));        // the settings file has it
    esp_log_level_set("wifi", ESP_LOG_WARN);                        // it would write the network's name on the console
}

/// Has the radio do what is wanted of it, or turns it off
void Board::wifi_mode() {
    if (!joined_ && !hotspot_) {
        if (wifi_started_) esp_wifi_stop();
        wifi_started_ = false;
        return;
    }
    esp_wifi_set_mode(hotspot_ ? WIFI_MODE_APSTA : WIFI_MODE_STA);
    if (!wifi_started_) {
        esp_wifi_start();
        wifi_sleep();
    }
    wifi_started_ = true;
}

/// Never, as it isn't on a battery and the website is quicker. But Bluetooth has the same radio, and needs the gaps.
void Board::wifi_sleep() { esp_wifi_set_ps(bluetooth_ ? WIFI_PS_MIN_MODEM : WIFI_PS_NONE); }

void Board::join(const std::string &name, const std::string &password) {
    joined_ = true;
    wifi_mode();
    esp_wifi_disconnect();
    wifi_config_t config{};
    memcpy(config.sta.ssid, name.data(), std::min(name.size(), sizeof config.sta.ssid));
    memcpy(config.sta.password, password.data(), std::min(password.size(), sizeof config.sta.password));
    config.sta.scan_method = WIFI_ALL_CHANNEL_SCAN;
    config.sta.sort_method = WIFI_CONNECT_AP_BY_SIGNAL;
    config.sta.failure_retry_cnt = 2;
    config.sta.threshold.authmode = password.empty() ? WIFI_AUTH_OPEN : WIFI_AUTH_WPA2_PSK;
    config.sta.sae_pwe_h2e = WPA3_SAE_PWE_BOTH;
    config.sta.pmf_cfg.capable = true;
    if (esp_wifi_set_config(WIFI_IF_STA, &config) != ESP_OK || esp_wifi_connect() != ESP_OK) log("Wi-Fi would not start joining");
}

void Board::leave() {
    if (wifi_started_) esp_wifi_disconnect();
    joined_ = false;
    wifi_mode();
}

/// Answers every question about a name with the hotspot's own address, so a phone finds the set-up page
static void name_server(void *running) {
    auto &on = *static_cast<std::atomic<bool> *>(running);
    int s = socket(AF_INET, SOCK_DGRAM, 0);
    sockaddr_in here{};
    here.sin_family = AF_INET;
    here.sin_port = htons(53);
    inet_pton(AF_INET, Network::HOTSPOT_ADDRESS, &here.sin_addr);       // not on any other network
    timeval wait{1, 0};
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
    if (bind(s, reinterpret_cast<sockaddr *>(&here), sizeof here) == 0) {
        uint8_t packet[300];
        while (on) {
            sockaddr_in from{};
            socklen_t size = sizeof from;
            int n = recvfrom(s, packet, 256, 0, reinterpret_cast<sockaddr *>(&from), &size);
            if (n < 17 || (packet[2] & 0xf8) || packet[4] || packet[5] != 1) continue;
            int end = 12;
            while (end < n && packet[end]) end += packet[end] + 1;
            end += 5;
            if (end > n) continue;
            bool is_address = packet[end - 4] == 0 && packet[end - 3] == 1;
            packet[2] = 0x84;           // an answer
            packet[3] = 0;
            packet[6] = 0;
            packet[7] = is_address;     // how many
            memset(packet + 8, 0, 4);
            if (is_address) {
                const uint8_t answer[] = {0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 10, 0, 4};
                memcpy(packet + end, answer, sizeof answer);
                memcpy(packet + end + sizeof answer, &here.sin_addr, 4);
                end += sizeof answer + 4;
            }
            sendto(s, packet, end, 0, reinterpret_cast<sockaddr *>(&from), size);
        }
    }
    close(s);
    vTaskDelete(nullptr);
}

static std::atomic<bool> naming;

void Board::open_hotspot(const std::string &name, const std::string &password) {
    hotspot_ = true;
    wifi_mode();
    wifi_config_t config{};
    config.ap.ssid_len = name.size();
    memcpy(config.ap.ssid, name.data(), std::min(name.size(), sizeof config.ap.ssid));
    memcpy(config.ap.password, password.data(), std::min(password.size(), sizeof config.ap.password - 1));
    config.ap.authmode = WIFI_AUTH_WPA2_PSK;
    config.ap.max_connection = 3;
    config.ap.channel = 1;
    if (esp_wifi_set_config(WIFI_IF_AP, &config) != ESP_OK) log("The hotspot would not start");
    if (!naming.exchange(true)) xTaskCreate(name_server, "names", 3584, &naming, 3, nullptr);
}

void Board::close_hotspot() {
    hotspot_ = false;
    naming = false;
    wifi_mode();
}

void Board::scan() {
    if (!wifi_started_ && !hotspot_) { joined_ = true; wifi_mode(); }
    if (esp_wifi_scan_start(nullptr, false) != ESP_OK) log("Could not look for networks");
}

#elif CONFIG_SOFTKEY_PRETEND_WIFI

void Board::join(const std::string &name, const std::string &password) {
    auto why = pretend::why_not(name, password);
    app_->post([this, name, why] { if (why.empty()) app_->network().joined("192.0.2.77", platform::now_ms()); else app_->network().lost(why, platform::now_ms(), name); });
}
void Board::leave() {}
void Board::open_hotspot(const std::string &, const std::string &) {}
void Board::close_hotspot() {}
void Board::scan() { app_->post([this] { app_->network().scanned(pretend::places()); }); }

#else

void Board::join(const std::string &, const std::string &) {}
void Board::leave() {}
void Board::open_hotspot(const std::string &, const std::string &) {}
void Board::close_hotspot() {}
void Board::scan() {}

#endif

// Bluetooth

#if CONFIG_SOFTKEY_BLUETOOTH || CONFIG_SOFTKEY_PRETEND_BLUETOOTH
bool Board::has_bluetooth() { return true; }
void Board::open_bluetooth(const std::string &name, const std::string &code) {
    bluetooth_ = true;
#if CONFIG_SOFTKEY_WIFI
    wifi_sleep();
#endif
    ::open_bluetooth(*app_, name, code);
}
void Board::close_bluetooth() {
    bluetooth_ = false;
    ::close_bluetooth([this] {
#if CONFIG_SOFTKEY_WIFI
        wifi_sleep();       // unless it was opened again meanwhile
#endif
    });
}
#else
bool Board::has_bluetooth() { return false; }
void Board::open_bluetooth(const std::string &, const std::string &) {}
void Board::close_bluetooth() {}
#endif

// The rest

void Board::set_name(const std::string &name) {
    name_ = host_name(name);
    for (auto netif : {wired_, wifi_}) if (netif) esp_netif_set_hostname(netif, name_.c_str());
}

void Board::set_time_server(const std::string &host) {
    if (host == time_server_) return;
    if (time_started_) esp_netif_sntp_deinit();
    time_started_ = false;
    time_server_ = host;        // it is used where it is, so it has to stay
    start_time();
}

static std::atomic<int64_t> time_set{-1};       // when it last was, by the clock that starts at 0

/// Ask for the time now. After that it is asked for every hour.
void Board::start_time() {
    esp_err_t error;
    if (time_started_) {
        error = esp_netif_sntp_start();
    } else {
        esp_sntp_config_t config = ESP_NETIF_SNTP_DEFAULT_CONFIG(time_server_.c_str());
        config.wait_for_sync = false;
        config.sync_cb = [](timeval *) { time_set = platform::now_ms(); };
        error = esp_netif_sntp_init(&config);
        time_started_ = error == ESP_OK;
    }
    if (error != ESP_OK) log(std::string("Can't ask for the time: ") + esp_err_to_name(error));
}

std::optional<double> Board::temperature() {
    float degrees;
    if (!warmth_ || temperature_sensor_get_celsius(warmth_, &degrees) != ESP_OK) return std::nullopt;
    return degrees;
}

std::optional<int> Board::signal() {
#if CONFIG_SOFTKEY_WIFI
    int strength;
    if (joined_ && esp_wifi_sta_get_rssi(&strength) == ESP_OK) return strength;
#endif
    return std::nullopt;
}

std::pair<History::State, std::string> Board::why_started() {
    switch (esp_reset_reason()) {
    case ESP_RST_POWERON: return {History::Plain, "The power came on"};
    case ESP_RST_SW: return {History::Plain, "Softkey restarted"};
    case ESP_RST_BROWNOUT: return {History::Look, "The power dipped, so Softkey restarted"};
    case ESP_RST_PANIC: case ESP_RST_INT_WDT: case ESP_RST_TASK_WDT: case ESP_RST_WDT: return {History::Failed, "Softkey crashed, and started again"};
    default: return {History::Plain, "Softkey started"};
    }
}

Json Board::connection() {
    auto servers = Json::list();
    for (auto type : {ESP_NETIF_DNS_MAIN, ESP_NETIF_DNS_BACKUP, ESP_NETIF_DNS_FALLBACK}) {
        esp_netif_dns_info_t one{};
        if (esp_netif_get_dns_info(nullptr, type, &one) != ESP_OK || ESP_IP_IS_ANY(one.ip)) continue;
        char text[46];
        servers.add(esp_ip4addr_ntoa(&one.ip.u_addr.ip4, text, sizeof text));
    }
    auto out = Json::object({{"dns", servers}});
    if (time_set >= 0) out.set("timeAgo", double((platform::now_ms() - time_set) / 1000));
    return out;
}

void Board::restart() {
    log("Restarting");
    vTaskDelay(pdMS_TO_TICKS(500));     // so the website can say so
    esp_restart();
}

void Board::install(std::string firmware, std::function<void(std::string)> done) {
    // Writing to the flash needs a stack in the fast memory, which the caller may not have
    struct Job { App *app; std::string firmware; std::function<void(std::string)> done; };
    xTaskCreate([](void *given) {
        {
            std::unique_ptr<Job> job(static_cast<Job *>(given));
            size_t at = 0;
            auto problem = store_update(*job->app, job->firmware.size(), [&](char *to, size_t most) { memcpy(to, job->firmware.data() + at, most); at += most; return int(most); });
            job->done(problem ? problem : "");
        }
        vTaskDelete(nullptr);
    }, "install", 8192, new Job{app_, std::move(firmware), std::move(done)}, 3, nullptr);
}

std::string Board::id() {
    uint8_t address[6];
    esp_read_mac(address, ESP_MAC_WIFI_STA);
    return hex({reinterpret_cast<char *>(address + 4), 2});
}

Json Board::about() {
    size_t total = 0, used = 0;
    esp_littlefs_info("storage", &total, &used);
    auto out = Json::object({{"board", wired_ ? "ESP32-S3 with a network socket" : "ESP32-S3"},
                             {"freeMemory", double(heap_caps_get_free_size(MALLOC_CAP_SPIRAM))}, {"totalMemory", double(heap_caps_get_total_size(MALLOC_CAP_SPIRAM))},
                             {"freeFast", double(heap_caps_get_free_size(MALLOC_CAP_INTERNAL))}, {"leastFast", double(heap_caps_get_minimum_free_size(MALLOC_CAP_INTERNAL))},
                             {"storage", double(total)}, {"storageUsed", double(used)}, {"seconds", double(platform::now_ms() / 1000)}});
    auto network = connection();
    for (auto &[name, value] : network.pairs()) out.set(name, value);
    auto stacks = Json::object();       // how close each thread has come to running out
    for (auto name : {"main", "httpd", "pad", "tiT", "sys_evt", "esp_timer", "wifi"}) if (auto task = xTaskGetHandle(name)) stacks.set(name, int(uxTaskGetStackHighWaterMark(task)));
    out.set("stacks", stacks);
    if (auto news = update_news(); !news.empty()) out.set("updateNews", news);
    return out;
}
