// What the dial pad is sent and what it sends back. See protocol/payload_description.md.
#pragma once
#include <array>
#include <cstdint>
#include <optional>
#include <string>

#include "pages.h"

namespace softkey {

using Packet = std::array<uint8_t, 64>;

Packet row_packet(const Bitmap &bitmap, int y);
Packet backlight_packet(bool on);
Packet contrast_packet(int level);          // 1 to 30
Packet lights_off_packet();                 // the only light command used, as which byte is which isn't settled

/// What plugins call each key: soft1 to soft4, 0 to 9, *, #, up, ok, down, call, mute, volumeUp, volumeDown
extern const char *const KEY_NAMES[23];
int key_code(const std::string &name);      // -1 if there isn't one

struct KeyEvent { std::string key; bool down; };

/// Turns what arrives into keys going down and coming up, leaving out bounces
class KeyReader {
public:
    std::optional<KeyEvent> read(const uint8_t *data, size_t length, int64_t now_ms);
private:
    int last_ = -1;
    int64_t when_ = 0;
};

/// Remembers what the dial pad is showing, to send only what is different
class Screen {
public:
    void want(const Bitmap &bitmap, bool lit, int contrast) { wanted_ = bitmap; lit_ = lit; contrast_ = contrast; }
    /// It has just been plugged in, so it has lost everything
    void forget() { known_.fill(false); shown_lit_ = shown_contrast_ = -1; lights_off_ = false; sending_ = Nothing; }
    /// The next packet to send, if there is one. Call sent() once it has gone.
    std::optional<Packet> next();
    void sent();

private:
    enum { Nothing = -4, Lights, Light, Contrast };     // or a row
    Bitmap wanted_, shown_;
    bool lit_ = true, lights_off_ = false;
    int contrast_ = 15, shown_lit_ = -1, shown_contrast_ = -1, sending_ = Nothing;
    std::array<bool, HEIGHT> known_{};
    Packet packet_{};
};

/// The other way round: a picture from packets, for the pretend dial pad and the tests
struct PretendPad {
    Bitmap bitmap;
    bool lit = false;
    int contrast = 0;
    bool take(const Packet &packet);        // false if it makes no sense
};

}  // namespace softkey
