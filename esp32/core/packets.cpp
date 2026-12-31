#include "packets.h"

#include <algorithm>
#include <cstring>
#include <iterator>

namespace softkey {
namespace {

enum : uint8_t { ROW = 0x42, BACKLIGHT = 0x4a, CONTRAST = 0x4c, LIGHTS = 0x50 };

Packet command(uint8_t command, uint8_t value = 0) {
    Packet packet{};
    packet[0] = command;
    packet[2] = 64;
    packet[4] = value;
    return packet;
}

}  // namespace

// In the order of the dial pad's own numbers
const char *const KEY_NAMES[23] = {"1", "2", "3", "soft1", "up", "4", "5", "6", "soft2", "ok", "7", "8", "9", "soft3", "down",
                                   "*", "0", "#", "soft4", "call", "volumeUp", "volumeDown", "mute"};

int key_code(const std::string &name) {
    for (int i = 0; i < 23; i++) if (name == KEY_NAMES[i]) return i;
    return -1;
}

Packet row_packet(const Bitmap &bitmap, int y) {
    Packet packet = command(ROW);
    packet[6] = y;
    packet[8] = WIDTH & 255;
    packet[9] = WIDTH >> 8;
    // The device draws from right to left
    for (int x = 0; x < WIDTH; x++) if (bitmap.at(WIDTH - 1 - x, y)) packet[10 + x / 8] |= 0x80 >> x % 8;
    return packet;
}

Packet backlight_packet(bool on) { return command(BACKLIGHT, on); }
Packet contrast_packet(int level) { return command(CONTRAST, std::clamp(level, 1, 30)); }
Packet lights_off_packet() { return command(LIGHTS); }

std::optional<KeyEvent> KeyReader::read(const uint8_t *data, size_t length, int64_t now_ms) {
    // As in protocol/payload_description.md: byte 6 is 1 for down and 0 for up
    if (length < 7 || data[6] > 1 || data[4] >= std::size(KEY_NAMES)) return std::nullopt;
    if (!data[6]) return data[0] == 0x30 ? std::optional(KeyEvent{KEY_NAMES[data[4]], false}) : std::nullopt;
    if (data[4] == last_ && now_ms - when_ <= 50) return std::nullopt;
    last_ = data[4];
    when_ = now_ms;
    return KeyEvent{KEY_NAMES[last_], true};
}

std::optional<Packet> Screen::next() {
    auto send = [&](int what, const Packet &packet) { sending_ = what; return packet_ = packet; };
    if (!lights_off_) return send(Lights, lights_off_packet());
    if (shown_contrast_ != contrast_) return send(Contrast, contrast_packet(contrast_));
    // Dark at once, but only light up once the picture is right
    if (!lit_ && shown_lit_ != 0) return send(Light, backlight_packet(false));
    for (int y = 0; y < HEIGHT; y++) {
        if (!known_[y] || memcmp(&shown_.bytes[y * ROW_BYTES], &wanted_.bytes[y * ROW_BYTES], ROW_BYTES)) {
            memcpy(&shown_.bytes[y * ROW_BYTES], &wanted_.bytes[y * ROW_BYTES], ROW_BYTES);
            known_[y] = false;
            return send(y, row_packet(wanted_, y));
        }
    }
    if (shown_lit_ != lit_) return send(Light, backlight_packet(lit_));
    return std::nullopt;
}

void Screen::sent() {
    if (sending_ == Lights) lights_off_ = true;
    if (sending_ == Light) shown_lit_ = packet_[4];
    if (sending_ == Contrast) shown_contrast_ = packet_[4];
    if (sending_ >= 0) known_[sending_] = true;
    sending_ = Nothing;
}

bool PretendPad::take(const Packet &packet) {
    if (packet[1] || packet[2] != 64 || packet[3]) return false;
    switch (packet[0]) {
    case ROW:
        if (packet[6] >= HEIGHT || packet[7] || packet[8] != 0x8c || packet[9] != 1) return false;
        for (int x = 0; x < WIDTH; x++) bitmap.set(WIDTH - 1 - x, packet[6], packet[10 + x / 8] & (0x80 >> x % 8));
        return true;
    case BACKLIGHT: lit = packet[4]; return packet[4] < 2;
    case CONTRAST: contrast = packet[4]; return contrast >= 1 && contrast <= 30;
    case LIGHTS: return true;
    default: return false;
    }
}

}  // namespace softkey
