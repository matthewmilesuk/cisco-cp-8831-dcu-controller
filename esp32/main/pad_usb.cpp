// Talks to the dial pad over USB, with the ESP32 as the computer. Its pins are GPIO19 (D-) and GPIO20 (D+).
// It only ever sends the screen, backlight, contrast and light commands in core/packets.cpp, so it can't change the dial pad's own firmware.
#include <cstring>
#include <memory>

#include "esp_log.h"
#include "freertos/FreeRTOS.h"
#include "freertos/task.h"
#include "pad.h"
#include "platform.h"
#include "usb/usb_host.h"

using namespace softkey;

namespace {

constexpr int WAITING_FOR_FIRMWARE = 0x1cbe00ff;    // what a dial pad calls itself then. Never touched.
constexpr int64_t GIVE_UP_AFTER = 2000;             // ms for one packet
constexpr int64_t IGNORE_KEYS_FOR = 250;            // it may have kept some from before

class Pad {
public:
    Pad(App &app, Board &board) : app_(app), board_(board) {}

    [[noreturn]] void run() {
        usb_host_client_config_t config{};
        config.max_num_event_msg = 5;
        config.async.callback_arg = this;
        config.async.client_event_callback = [](const usb_host_client_event_msg_t *message, void *pad) {
            auto &self = *static_cast<Pad *>(pad);
            if (message->event == USB_HOST_CLIENT_EVENT_NEW_DEV) self.look_at_ = 0;     // now
            if (message->event == USB_HOST_CLIENT_EVENT_DEV_GONE && message->dev_gone.dev_hdl == self.device_) self.gone_ = true;
        };
        ESP_ERROR_CHECK(usb_host_client_register(&config, &client_));
        ESP_ERROR_CHECK(usb_host_transfer_alloc(sizeof(Packet), 0, &out_));
        ESP_ERROR_CHECK(usb_host_transfer_alloc(sizeof(Packet), 0, &in_));
        for (auto transfer : {out_, in_}) {
            transfer->context = this;
            transfer->callback = [](usb_transfer_t *transfer) { static_cast<Pad *>(transfer->context)->finished(transfer); };
        }
        app_.pad_changed(false, "Not plugged in");
        for (;;) {
            usb_host_client_handle_events(client_, pdMS_TO_TICKS(device_ && !out_busy_ ? 20 : 100));
            int64_t now = platform::now_ms();
            if (!device_ && now >= look_at_) { look_at_ = now + 2000; look(); }
            if (!device_) continue;
            if (gone_ || broken_ || board_.usb_id != id_) { let_go(); continue; }
            if (!in_busy_) submit(in_, in_busy_);
            if (out_busy_ && now - sent_at_ > GIVE_UP_AFTER) { ESP_LOGW("pad", "It stopped answering"); broken_ = true; continue; }
            if (app_.frame(*frame_, frame_->number, 0)) screen_->want(frame_->bitmap, frame_->lit, frame_->contrast);
            if (!out_busy_) if (auto packet = screen_->next()) {
                memcpy(out_->data_buffer, packet->data(), packet->size());
                sent_at_ = now;
                submit(out_, out_busy_);
            }
        }
    }

private:
    App &app_;
    Board &board_;
    usb_host_client_handle_t client_ = nullptr;
    usb_device_handle_t device_ = nullptr;
    usb_transfer_t *out_ = nullptr, *in_ = nullptr;
    std::unique_ptr<Screen> screen_ = std::make_unique<Screen>();
    std::unique_ptr<App::Frame> frame_ = std::make_unique<App::Frame>();
    KeyReader keys_;
    std::string remark_;
    bool gone_ = false, broken_ = false, out_busy_ = false, in_busy_ = false;
    int id_ = 0;
    int64_t look_at_ = 0, sent_at_ = 0, since_ = 0;

    /// See what is plugged in, and take the dial pad if it is there
    void look() {
        uint8_t places[8];
        int count = 0;
        usb_host_device_addr_list_fill(sizeof places, places, &count);
        std::string remark = count ? "" : "Not plugged in";
        for (int i = 0; i < count && !device_; i++) {
            usb_device_handle_t device;
            const usb_device_desc_t *about;
            if (usb_host_device_open(client_, places[i], &device) != ESP_OK) continue;
            int id = 0;
            if (usb_host_get_device_descriptor(device, &about) == ESP_OK) id = about->idVendor << 16 | about->idProduct;
            char name[12];
            snprintf(name, sizeof name, "%04x:%04x", (id >> 16) & 0xffff, id & 0xffff);
            if (id == WAITING_FOR_FIRMWARE) remark = "The dial pad is waiting for new firmware, which Softkey never touches. Unplug it and plug it back in.";
            else if (id != board_.usb_id) remark = std::string("Something else is plugged in, with the USB ID ") + name;
            else if (take(device)) { device_ = device; id_ = id; remark = std::string("USB ID ") + name; continue; }
            else remark = "It is plugged in, but didn't answer as a dial pad does";
            usb_host_device_close(client_, device);
        }
        if (remark != remark_ || device_) app_.pad_changed(device_ != nullptr, remark);
        remark_ = remark;
    }

    /// Interface 0, with keys coming in on 0x81 and everything else going out on 0x01
    bool take(usb_device_handle_t device) {
        const usb_config_desc_t *config;
        if (usb_host_get_active_config_descriptor(device, &config) != ESP_OK) return false;
        int at = 0;
        auto *interface = usb_parse_interface_descriptor(config, 0, 0, &at);
        if (!interface) return false;
        bool has_in = false, has_out = false;
        for (int i = 0; i < interface->bNumEndpoints; i++) {
            int from = at;
            auto *end = usb_parse_endpoint_descriptor_by_index(interface, i, config->wTotalLength, &from);
            if (!end) continue;
            if (end->bEndpointAddress == 0x81 && USB_EP_DESC_GET_MPS(end) == sizeof(Packet)) has_in = true;
            if (end->bEndpointAddress == 0x01 && USB_EP_DESC_GET_MPS(end) == sizeof(Packet)) has_out = true;
        }
        if (!has_in || !has_out || usb_host_interface_claim(client_, device, 0, 0) != ESP_OK) return false;
        for (auto transfer : {out_, in_}) { transfer->device_handle = device; transfer->num_bytes = sizeof(Packet); }
        out_->bEndpointAddress = 0x01;
        in_->bEndpointAddress = 0x81;
        gone_ = broken_ = false;
        since_ = platform::now_ms();
        screen_->forget();
        ESP_LOGI("pad", "Dial pad connected");
        return true;
    }

    void submit(usb_transfer_t *transfer, bool &busy) {
        busy = usb_host_transfer_submit(transfer) == ESP_OK;
        if (!busy) broken_ = true;
    }

    void finished(usb_transfer_t *transfer) {
        bool fine = transfer->status == USB_TRANSFER_STATUS_COMPLETED;
        if (transfer == out_) {
            out_busy_ = false;
            if (fine) screen_->sent();
        } else {
            in_busy_ = false;
            auto key = fine ? keys_.read(transfer->data_buffer, transfer->actual_num_bytes, platform::now_ms()) : std::nullopt;
            if (key && platform::now_ms() - since_ > IGNORE_KEYS_FOR) { if (key->down) app_.key_pressed(key->key); else app_.key_released(key->key); }
        }
        if (!fine) broken_ = true;      // start again from the beginning, which sends the whole screen
    }

    void let_go() {
        if (out_busy_ || in_busy_) {
            for (int end : {0x01, 0x81}) { usb_host_endpoint_halt(device_, end); usb_host_endpoint_flush(device_, end); }
            for (int i = 0; i < 20 && (out_busy_ || in_busy_); i++) usb_host_client_handle_events(client_, pdMS_TO_TICKS(50));
        }
        if (!gone_) for (int end : {0x01, 0x81}) usb_host_endpoint_clear(device_, end);
        usb_host_interface_release(client_, device_, 0);
        usb_host_device_close(client_, device_);
        device_ = nullptr;
        look_at_ = platform::now_ms() + 500;
        remark_ = "Not plugged in";
        app_.pad_changed(false, remark_);
        ESP_LOGI("pad", "Dial pad gone");
    }
};

}  // namespace

void start_pad(App &app, Board &board, Web &) {
    usb_host_config_t config{};
    config.intr_flags = ESP_INTR_FLAG_LEVEL1;
    ESP_ERROR_CHECK(usb_host_install(&config));
    xTaskCreate([](void *) {
        for (;;) { uint32_t flags; usb_host_lib_handle_events(portMAX_DELAY, &flags); }
    }, "usb", 4096, nullptr, 7, nullptr);
    static Pad pad(app, board);
    xTaskCreate([](void *) { pad.run(); }, "pad", 6144, nullptr, 6, nullptr);
}
