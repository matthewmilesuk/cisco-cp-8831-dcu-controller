#include "json.h"

#include <cmath>
#include <cstdio>
#include <cstdlib>

#include "text.h"

namespace softkey {
namespace {

constexpr int DEEPEST = 20;

class Reader {
public:
    explicit Reader(std::string_view text) : p(text.data()), end(p + text.size()) {}

    bool value(Json &out, int depth = 0) {
        space();
        if (p == end || depth > DEEPEST) return false;
        switch (*p) {
        case '{': return object(out, depth);
        case '[': return list(out, depth);
        case '"': { std::string text; if (!string(text)) return false; out = std::move(text); return true; }
        case 't': out = true; return word("true");
        case 'f': out = false; return word("false");
        case 'n': out = nullptr; return word("null");
        default: return number(out);
        }
    }
    bool finished() { space(); return p == end; }

private:
    const char *p, *end;

    void space() { while (p < end && (*p == ' ' || *p == '\t' || *p == '\n' || *p == '\r')) p++; }
    bool take(char c) { space(); if (p == end || *p != c) return false; p++; return true; }
    bool word(std::string_view w) {
        if (size_t(end - p) < w.size() || std::string_view(p, w.size()) != w) return false;
        p += w.size();
        return true;
    }
    bool number(Json &out) {
        char copy[40];
        size_t n = 0;
        while (p < end && n < sizeof copy - 1 && ((*p >= '0' && *p <= '9') || *p == '-' || *p == '+' || *p == '.' || *p == 'e' || *p == 'E')) copy[n++] = *p++;
        copy[n] = 0;
        char *stop;
        double value = strtod(copy, &stop);
        if (!n || *stop || !std::isfinite(value)) return false;
        out = value;
        return true;
    }
    bool hex(unsigned &out) {
        out = 0;
        for (int i = 0; i < 4; i++) {
            if (p == end) return false;
            char c = *p++;
            int digit = c >= '0' && c <= '9' ? c - '0' : (c | 32) >= 'a' && (c | 32) <= 'f' ? (c | 32) - 'a' + 10 : -1;
            if (digit < 0) return false;
            out = out << 4 | unsigned(digit);
        }
        return true;
    }
    bool string(std::string &out) {
        p++;
        while (p < end && *p != '"') {
            if (static_cast<unsigned char>(*p) < 32) return false;
            if (*p != '\\') { out += *p++; continue; }
            if (++p == end) return false;
            switch (char c = *p++) {
            case '"': case '\\': case '/': out += c; break;
            case 'b': out += '\b'; break;
            case 'f': out += '\f'; break;
            case 'n': out += '\n'; break;
            case 'r': out += '\r'; break;
            case 't': out += '\t'; break;
            case 'u': {
                unsigned code, low;
                if (!hex(code)) return false;
                if (code >= 0xd800 && code < 0xdc00 && end - p >= 6 && p[0] == '\\' && p[1] == 'u') {
                    const char *back = p;
                    p += 2;
                    if (!hex(low)) return false;
                    if (low >= 0xdc00 && low < 0xe000) code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
                    else p = back;
                }
                if (code >= 0xd800 && code < 0xe000) code = 0xfffd;
                append_utf8(out, code);
                break;
            }
            default: return false;
            }
        }
        if (p == end) return false;
        p++;
        return true;
    }
    bool list(Json &out, int depth) {
        p++;
        out = Json::list();
        if (take(']')) return true;
        do {
            Json item;
            if (!value(item, depth + 1)) return false;
            out.add(std::move(item));
        } while (take(','));
        return take(']');
    }
    bool object(Json &out, int depth) {
        p++;
        out = Json::object();
        if (take('}')) return true;
        do {
            std::string name;
            Json item;
            space();
            if (p == end || *p != '"' || !string(name) || !take(':') || !value(item, depth + 1)) return false;
            out.set(name, std::move(item));
        } while (take(','));
        return take('}');
    }
};

void quote(std::string &out, const std::string &text) {
    out += '"';
    for (char c : text) {
        if (c == '"' || c == '\\') { out += '\\'; out += c; }
        else if (c == '\n') out += "\\n";
        else if (static_cast<unsigned char>(c) < 32) { char code[8]; snprintf(code, sizeof code, "\\u%04x", c); out += code; }
        else out += c;
    }
    out += '"';
}

const Json NOTHING;

}  // namespace

std::optional<Json> Json::parse(std::string_view text) {
    Reader reader(text);
    Json out;
    if (!reader.value(out) || !reader.finished()) return std::nullopt;
    return out;
}

const Json *Json::find(std::string_view name) const {
    for (auto &[key, value] : pairs_) if (key == name) return &value;
    return nullptr;
}

const Json &Json::operator[](std::string_view name) const {
    auto found = find(name);
    return found ? *found : NOTHING;
}

Json &Json::set(std::string_view name, Json value) {
    kind_ = Object;
    for (auto &[key, old] : pairs_) if (key == name) { old = std::move(value); return *this; }
    pairs_.emplace_back(std::string(name), std::move(value));
    return *this;
}

void Json::remove(std::string_view name) {
    std::erase_if(pairs_, [&](auto &pair) { return pair.first == name; });
}

std::string Json::write() const {
    std::string out;
    write(out);
    return out;
}

void Json::write(std::string &out) const {
    switch (kind_) {
    case Null: out += "null"; break;
    case Bool: out += number_ ? "true" : "false"; break;
    case Number: { char text[32]; snprintf(text, sizeof text, "%.12g", number_); out += text; break; }
    case Text: quote(out, text_); break;
    case List:
        out += '[';
        for (size_t i = 0; i < items_.size(); i++) { if (i) out += ','; items_[i].write(out); }
        out += ']';
        break;
    case Object:
        out += '{';
        for (size_t i = 0; i < pairs_.size(); i++) {
            if (i) out += ',';
            quote(out, pairs_[i].first);
            out += ':';
            pairs_[i].second.write(out);
        }
        out += '}';
    }
}

}  // namespace softkey
