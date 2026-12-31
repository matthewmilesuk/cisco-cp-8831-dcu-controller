#include "pages.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#include "text.h"

// core/font.bin, made by tools/font.py, which describes it
extern const uint8_t font_start[] asm("_binary_font_bin_start");

namespace softkey {
namespace {

constexpr int FOREVER = 100000;

uint32_t read(const uint8_t *p, int bytes) {
    uint32_t value = 0;
    while (bytes--) value = value << 8 | p[bytes];
    return value;
}

struct Letter {
    const uint8_t *p;
    int advance() const { return p[2]; }
    int width() const { return p[3]; }
    int height() const { return p[4]; }
    int left() const { return int8_t(p[5]); }
    int up() const { return int8_t(p[6]); }
    const uint8_t *pixels() const { return font_start + read(p + 8, 4); }
};

/// The letters at one size
class Font {
public:
    static constexpr int LETTER = 12;
    int size;

    /// The largest one that is no bigger than `wanted`
    static Font best(int wanted) {
        Font found(font_start + 2);
        for (int i = 1, count = read(font_start, 2); i < count; i++) {
            Font next(font_start + 2 + 8 * i);
            if (next.size <= wanted) found = next;
        }
        return found;
    }
    bool has(uint32_t code) const { return find(code); }
    /// Letters that it doesn't have are shown as a box
    Letter letter(uint32_t code) const {
        const uint8_t *p = find(code);
        if (!p) p = find(0x25a1);
        if (!p) p = find('?');
        return {p};
    }
    int width(const std::string &text) const {
        int total = 0;
        for (size_t at = 0; at < text.size();) total += letter(next_letter(text, at)).advance();
        return total;
    }

private:
    int count_;
    const uint8_t *letters_;
    explicit Font(const uint8_t *p) : size(read(p, 2)), count_(read(p + 2, 2)), letters_(font_start + read(p + 4, 4)) {}
    const uint8_t *find(uint32_t code) const {
        int low = 0, high = count_ - 1;
        while (low <= high) {
            int middle = (low + high) / 2;
            const uint8_t *p = letters_ + middle * LETTER;
            uint32_t here = read(p, 2);
            if (here == code) return p;
            if (here < code) low = middle + 1; else high = middle - 1;
        }
        return nullptr;
    }
};

int nearest(double value) { return int(std::nearbyint(value)); }     // halves go to the even one, as in Python

const char *const CORNER[] = {"...##", ".##..", ".#...", "#....", "#...."};
const char *const CORNER_FILLED[] = {"...##", ".####", ".####", "#####", "#####"};
const char *const TICK[] = {
    "............#..", "...........###.", "..........#####", "..........####.", ".........####..", "........#####..",
    "..#....#####...", ".###..#####....", "#####.####.....", ".########......", "..#######......", "...#####.......", "....#.#........"};
const char *const CROSS[] = {
    "..#.......#..", ".###.....###.", "#####...#####", ".#####.#####.", "..#########..", "...#######...",
    "....#####....", "...#######...", "..#########..", ".#####.#####.", "#####...#####", ".###.....###.", "..#.......#.."};

class Pen {
public:
    explicit Pen(Bitmap &bitmap) : to(bitmap) {}
    enum Align { Left, Middle, Right };

    /// The largest size that fits
    static int fit(const std::string &text, int width, int height) {
        // The large sizes only have the letters most used
        for (size_t at = 0; at < text.size();) if (!Font::best(100).has(next_letter(text, at))) height = 22;
        int size = std::max(int(std::min<double>(height, double(width) / std::max(Font::best(100).width(text), 1) * 100)), 16);
        // Letters are rounded to whole pixels at each size, so check
        while (size > 16 && Font::best(size).width(text) > width) size--;
        return Font::best(size).size;
    }

    /// Returns the width it used
    int text(std::string text, double x, double baseline, int size, Align align = Left, int width = FOREVER, bool inverted = false) {
        Font font = Font::best(size);
        if (font.width(text) > width) {
            while (!text.empty() && font.width(text + "…") > width) {
                do text.pop_back(); while (!text.empty() && (text.back() & 0xc0) == 0x80);
                if (!text.empty() && (text.back() & 0xc0) == 0xc0) text.pop_back();
            }
            while (!text.empty() && text.back() == ' ') text.pop_back();
            text += "…";
        }
        int used = font.width(text), at_x = nearest(x), y = nearest(baseline);
        if (align == Middle) at_x = int(std::floor(at_x - used / 2.0));
        if (align == Right) at_x -= used;
        for (size_t at = 0; at < text.size();) {
            Letter letter = font.letter(next_letter(text, at));
            this->letter(letter, at_x + letter.left(), y - letter.up(), !inverted);
            at_x += letter.advance();
        }
        return used;
    }

    void line(int x1, int y1, int x2, int y2) { fill(x1, y1, x2 - x1 + 1, y2 - y1 + 1, true); }

    void fill(int x, int y, int width, int height, bool dark) {
        for (int i = 0; i < height; i++) for (int j = 0; j < width; j++) to.set(x + j, y + i, dark);
    }

    void box(int x, int y, int width, int height, bool filled) {
        fill(x, y, width, height, filled);
        if (!filled) {
            fill(x, y, width, 1, true); fill(x, y + height - 1, width, 1, true);
            fill(x, y, 1, height, true); fill(x + width - 1, y, 1, height, true);
        }
        for (int i = 0; i < 5; i++) for (int j = 0; j < 5; j++) {
            bool dark = (filled ? CORNER_FILLED : CORNER)[i][j] == '#';
            for (int px : {x + j, x + width - 1 - j}) for (int py : {y + i, y + height - 1 - i}) to.set(px, py, dark);
        }
    }

    void bar(const Json &bar, int top) {
        text(line_of(bar["label"]), 8, top + 18, 17, Left, 84);
        fill(98, top, 220, 24, true);
        fill(99, top + 1, 218, 22, false);
        double value = std::clamp(bar["value"].number(), 0.0, 1.0);
        fill(101, top + 3, nearest(214 * value), 18, true);
        auto label = bar["text"].is(Json::Null) ? std::to_string(nearest(value * 100)) + "%" : line_of(bar["text"]);
        text(label, 388, top + 18, 17, Right, 66);
    }

    void tiles(const std::vector<Json> &tiles, int top) {
        int rows = (int(tiles.size()) + 2) / 3, height = (134 - top - (rows - 1) * 4) / rows;
        for (int i = 0; i < int(tiles.size()); i++) {
            int x = 6 + i % 3 * 129, y = top + i / 3 * (height + 4);
            auto &state = tiles[i]["state"].text();
            bool solid = state == "on" || state == "bad";
            box(x, y, 126, height, solid);
            int middle = y + height / 2, left = x + 9;
            if (state == "ok" || state == "bad") {
                mark(state == "bad", left, middle - 5, solid);
                left += 19;
            } else {
                left += text(std::to_string(i + 1), left, middle + 8, 22, Left, FOREVER, solid) + 6;
            }
            text(line_of(tiles[i]["text"]), left, middle + 6, 16, Left, x + 123 - left, solid);
        }
    }

    /// A solid box over the soft keys on the right, for something that needs you
    void note(const std::string &text) {
        int width = std::min(Font::best(16).width(text) + 24, 240);
        box(388 - width, 104, width, 30, true);
        this->text(text, 388 - width / 2.0, 125, 16, Middle, width - 12, true);
    }

    void soft_keys(const std::vector<std::string> &labels) {
        if (std::all_of(labels.begin(), labels.end(), [](auto &label) { return label.empty(); })) return;
        line(0, 138, WIDTH - 1, 138);
        for (int i = 0; i < int(labels.size()) && i < 4; i++) {
            if (i) line(i * 99, 138, i * 99, HEIGHT - 1);
            text(labels[i], i * 99 + 50, 156, 16, Middle, 93);
        }
    }

private:
    Bitmap &to;

    void letter(const Letter &letter, int x, int y, bool dark) {
        int width = letter.width(), total = width * letter.height();
        if (!total) return;
        std::vector<bool> above(width);
        const uint8_t *p = letter.pixels();
        bool high = true, different = false;
        for (int at = 0; at < total; different = !different) {
            int length = 0, part;
            do {
                part = high ? *p >> 4 : *p++ & 15;
                high = !high;
                length += part;
            } while (part == 15);
            for (; length-- && at < total; at++) {
                int column = at % width;
                above[column] = above[column] ^ different;
                if (above[column]) to.set(x + column, y + at / width, dark);
            }
        }
    }

    void mark(bool bad, int x, int y, bool inverted) {
        for (int i = 0; i < 13; i++) for (const char *p = (bad ? CROSS : TICK)[i], *start = p; *p; p++) if (*p == '#') to.set(x - 1 + int(p - start), y - 1 + i, !inverted);
    }
};

std::vector<Json> some(const Json &list, size_t most, bool objects) {
    std::vector<Json> out;
    for (size_t i = 0; i < list.items().size() && i < most; i++) if (!objects || list.items()[i].is(Json::Object)) out.push_back(list.items()[i]);
    return out;
}

}  // namespace

std::string line_of(const Json &value) {
    std::string raw = value.is(Json::Text) ? value.text() : value.is(Json::Null) ? "" : value.write(), out;
    if (raw.size() > 400) raw.resize(400);      // far more than fits
    for (char c : raw) {
        if (static_cast<unsigned char>(c) > ' ') out += c;
        else if (!out.empty() && out.back() != ' ') out += ' ';
    }
    if (!out.empty() && out.back() == ' ') out.pop_back();
    return clean_utf8(out);
}

void draw(Bitmap &out, const Json &page, const std::vector<std::string> &soft_keys, const std::string &note) {
    std::string raw;
    if (page["image"].text().size() == out.bytes.size() / 3 * 4 && from_base64(page["image"].text(), raw)) {
        memcpy(out.bytes.data(), raw.data(), raw.size());
        return;
    }
    out.bytes.fill(0);
    Pen pen(out);
    int top = 6;
    auto title = line_of(page["title"]), detail = line_of(page["detail"]), big = line_of(page["big"]);
    auto lines = some(page["lines"], 6, false), bars = some(page["bars"], 3, true), tiles = some(page["tiles"], 9, true);
    if (!title.empty() || !detail.empty()) {
        int used = pen.text(detail, 388, 20, 16, Pen::Right, 180);
        pen.text(title, 8, 20, 18, Pen::Left, 372 - used);
        pen.line(8, 27, 388, 27);
        top = 33;
    }
    if (!tiles.empty()) {
        pen.tiles(tiles, top);
    } else {
        if (!big.empty()) {
            int size = Pen::fit(big, 380, lines.empty() && bars.empty() ? 100 : 62);
            pen.text(big, 8, top + size * 0.80, size);
            top += int(size * 0.80) + 14;
        }
        for (auto &bar : bars) if (top + 26 <= 138) { pen.bar(bar, top); top += 34; }
        for (auto &line : lines) if (top + 20 <= 138) { pen.text(line_of(line), 8, top + 15, 17, Pen::Left, 380); top += 22; }
    }
    if (!note.empty()) pen.note(note);
    pen.soft_keys(soft_keys);
}

}  // namespace softkey
