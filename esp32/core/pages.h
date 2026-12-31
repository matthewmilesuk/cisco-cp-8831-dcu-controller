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

}  // namespace softkey
