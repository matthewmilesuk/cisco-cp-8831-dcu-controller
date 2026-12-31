#include "text.h"

namespace softkey {

void append_utf8(std::string &out, uint32_t code) {
    if (code < 0x80) out += char(code);
    else if (code < 0x800) { out += char(0xc0 | code >> 6); out += char(0x80 | (code & 63)); }
    else if (code < 0x10000) { out += char(0xe0 | code >> 12); out += char(0x80 | (code >> 6 & 63)); out += char(0x80 | (code & 63)); }
    else { out += char(0xf0 | code >> 18); out += char(0x80 | (code >> 12 & 63)); out += char(0x80 | (code >> 6 & 63)); out += char(0x80 | (code & 63)); }
}

uint32_t next_letter(std::string_view text, size_t &at) {
    auto byte = [&](size_t i) { return static_cast<unsigned char>(text[i]); };
    unsigned first = byte(at++);
    if (first < 0x80) return first;
    int more = first >= 0xf0 && first < 0xf5 ? 3 : first >= 0xe0 && first < 0xf0 ? 2 : first >= 0xc2 && first < 0xe0 ? 1 : 0;
    if (!more || at + more > text.size()) return 0xfffd;
    uint32_t code = first & (0x3f >> more);
    for (int i = 0; i < more; i++) {
        if ((byte(at + i) & 0xc0) != 0x80) return 0xfffd;
        code = code << 6 | (byte(at + i) & 63);
    }
    static const uint32_t least[] = {0, 0x80, 0x800, 0x10000};
    if (code < least[more] || code > 0x10ffff || (code >= 0xd800 && code < 0xe000)) return 0xfffd;
    at += more;
    return code;
}

std::string clean_utf8(std::string_view text, size_t longest) {
    std::string out;
    for (size_t at = 0; at < text.size();) {
        std::string letter;
        append_utf8(letter, next_letter(text, at));
        if (out.size() + letter.size() > longest) break;
        out += letter;
    }
    return out;
}

static bool is_space(char c) { return c == ' ' || (c >= 9 && c <= 13); }

std::string trim(std::string_view text) {
    while (!text.empty() && is_space(text.front())) text.remove_prefix(1);
    while (!text.empty() && is_space(text.back())) text.remove_suffix(1);
    return std::string(text);
}

std::string lower(std::string_view text) {
    std::string out(text);
    for (char &c : out) if (c >= 'A' && c <= 'Z') c += 32;
    return out;
}

std::vector<std::string> split(std::string_view text, char by) {
    std::vector<std::string> out;
    for (size_t start = 0;;) {
        size_t end = text.find(by, start);
        out.emplace_back(text.substr(start, end == text.npos ? end : end - start));
        if (end == text.npos) return out;
        start = end + 1;
    }
}

bool starts_with(std::string_view text, std::string_view start) { return text.substr(0, start.size()) == start; }
bool ends_with(std::string_view text, std::string_view end) { return text.size() >= end.size() && text.substr(text.size() - end.size()) == end; }

std::string host_name(std::string_view name) {
    std::string out;
    for (char c : lower(name)) if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9')) out += c; else if (!out.empty() && out.back() != '-') out += '-';
    while (!out.empty() && out.back() == '-') out.pop_back();
    return out.empty() ? "softkey" : out.substr(0, 32);
}

std::string hex(std::string_view bytes) {
    std::string out;
    for (unsigned char c : bytes) { out += "0123456789abcdef"[c >> 4]; out += "0123456789abcdef"[c & 15]; }
    return out;
}

bool from_base64(std::string_view text, std::string &out) {
    out.clear();
    if (text.size() % 4) return false;
    size_t padding = ends_with(text, "==") ? 2 : ends_with(text, "=") ? 1 : 0;
    uint32_t bits = 0;
    out.reserve(text.size() / 4 * 3);
    for (size_t i = 0; i < text.size(); i++) {
        char c = text[i];
        int value = c >= 'A' && c <= 'Z' ? c - 'A' : c >= 'a' && c <= 'z' ? c - 'a' + 26 : c >= '0' && c <= '9' ? c - '0' + 52
                  : c == '+' ? 62 : c == '/' ? 63 : i >= text.size() - padding ? 0 : -1;
        if (value < 0) return false;
        bits = bits << 6 | unsigned(value);
        if (i % 4 == 3) { out += char(bits >> 16); out += char(bits >> 8); out += char(bits); }
    }
    out.resize(out.size() - padding);
    return true;
}

bool same_secret(std::string_view a, std::string_view b) {
    if (a.size() != b.size()) return false;
    volatile unsigned char different = 0;
    for (size_t i = 0; i < a.size(); i++) different = different | (a[i] ^ b[i]);
    return different == 0;
}

}  // namespace softkey
