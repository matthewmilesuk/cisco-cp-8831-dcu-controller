// Draws pages for the dial pad's screen, with the same layout as linux/pages.py.
#pragma once
#include <array>
#include <cstdint>
#include <string>
#include <vector>

#include "json.h"

namespace softkey {

constexpr int WIDTH = 396, HEIGHT = 162, ROW_BYTES = 50;

/// What is on the screen. Rows from the top, 50 bytes each, first pixel in the highest bit. 1 is dark.
struct Bitmap {
    std::array<uint8_t, ROW_BYTES * HEIGHT> bytes{};
    bool at(int x, int y) const { return bytes[y * ROW_BYTES + x / 8] & (0x80 >> x % 8); }
    void set(int x, int y, bool dark) {
        if (x < 0 || y < 0 || x >= WIDTH || y >= HEIGHT) return;
        uint8_t &byte = bytes[y * ROW_BYTES + x / 8], bit = 0x80 >> x % 8;
        byte = dark ? byte | bit : byte & ~bit;
    }
    bool operator==(const Bitmap &) const = default;
};

/// Any value as one line of text, since plugins can send anything
std::string line_of(const Json &value);

/// `page` is the content of a page, as in plugins/README.md
void draw(Bitmap &out, const Json &page, const std::vector<std::string> &soft_keys = {}, const std::string &note = "");

// Pages that only Softkey itself has

struct ListRow { std::string name, tag; int strength; bool locked; };      // strength is -1 for something that isn't a network
void draw_list(Bitmap &out, const std::string &title, const std::string &detail, const std::vector<ListRow> &rows, int chosen, const std::vector<std::string> &soft_keys);

struct TypingView {
    std::string title, mode, text, letters, guide, hint;    // letters are what the present key gives, or else the guide is shown
    std::vector<bool> hidden;                               // for each letter of the text
    size_t cursor = 0;
    bool choosing = false;                                  // the letter before the cursor may still change
    int letter = 0;
    std::vector<std::string> keys;
};
void draw_typing(Bitmap &out, const TypingView &view);

/// A QR code on the right, with words beside it
void draw_code(Bitmap &out, const std::string &code, const std::string &title, const std::vector<std::string> &lines, const std::string &big, const std::string &last, const std::vector<std::string> &soft_keys);

}  // namespace softkey
