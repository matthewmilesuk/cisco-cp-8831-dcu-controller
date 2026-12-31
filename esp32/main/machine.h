// The board: its network, clock and storage
#pragma once
#include <atomic>
#include <string>

#include "app.h"
#include "driver/temperature_sensor.h"
#include "esp_event.h"
#include "esp_netif.h"
#include "esp_wifi_types.h"

class Board : public softkey::Machine {
public:
    void begin();                       // before there is an App
    void connect(softkey::App &app);    // once there is

    bool has_wired() override { return wired_ != nullptr; }
    bool has_wifi() override;
    void join(const std::string &name, const std::string &password) override;
    void leave() override;
    void open_hotspot(const std::string &name, const std::string &password) override;
    void close_hotspot() override;
    void scan() override;
    bool has_bluetooth() override;
    void open_bluetooth(const std::string &name, const std::string &code) override;
    void close_bluetooth() override;
    void set_time_server(const std::string &host) override;
    void set_usb_id(int vendor, int product) override { usb_id = vendor << 16 | product; }
    void set_name(const std::string &name) override;
    void restart() override;
    std::string board() override { return wired_ ? "esp32-s3-eth" : "esp32-s3"; }
    void install(std::string firmware, std::function<void(std::string)> done) override;
    std::string id() override;
    softkey::Json about() override;
    softkey::Json connection() override;
    void log(const std::string &text) override;
    std::optional<double> temperature() override;
    std::optional<int> signal() override;
    std::pair<softkey::History::State, std::string> why_started() override;

    std::atomic<int> usb_id{0x1cbe0009};

private:
    void start_wired();
    void start_wifi();
    void wifi_mode();
    void wifi_sleep();
    void start_time();
    void on_event(esp_event_base_t base, int32_t id, void *data);

    softkey::App *app_ = nullptr;
    esp_netif_t *wired_ = nullptr, *wifi_ = nullptr, *hotspot_netif_ = nullptr;
    bool joined_ = false, hotspot_ = false, wifi_started_ = false, bluetooth_ = false, time_started_ = false;
    std::string time_server_, name_;
    temperature_sensor_handle_t warmth_ = nullptr;
};
