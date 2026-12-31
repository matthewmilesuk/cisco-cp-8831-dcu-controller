// A small JSON value. Asking for something that isn't there gives an empty value, never a crash.
#pragma once
#include <optional>
#include <string>
#include <string_view>
#include <utility>
#include <vector>

namespace softkey {

class Json {
public:
    enum Kind { Null, Bool, Number, Text, List, Object };
    using Pair = std::pair<std::string, Json>;

    Json() = default;
    Json(std::nullptr_t) {}
    Json(bool value) : kind_(Bool), number_(value) {}
    Json(int value) : kind_(Number), number_(value) {}
    Json(double value) : kind_(Number), number_(value) {}
    Json(const char *text) : kind_(Text), text_(text) {}
    Json(std::string text) : kind_(Text), text_(std::move(text)) {}
    static Json list(std::vector<Json> items = {}) { Json j; j.kind_ = List; j.items_ = std::move(items); return j; }
    static Json object(std::vector<Pair> pairs = {}) { Json j; j.kind_ = Object; j.pairs_ = std::move(pairs); return j; }

    /// Nothing if it isn't JSON, or is nested too deeply
    static std::optional<Json> parse(std::string_view text);
    std::string write() const;

    Kind kind() const { return kind_; }
    bool is(Kind kind) const { return kind_ == kind; }
    bool flag() const { return kind_ == Bool && number_ != 0; }
    double number(double otherwise = 0) const { return kind_ == Number ? number_ : otherwise; }
    const std::string &text() const { return text_; }       // empty unless it is text
    std::string text(const char *otherwise) const { return kind_ == Text ? text_ : otherwise; }
    const std::vector<Json> &items() const { return items_; }
    const std::vector<Pair> &pairs() const { return pairs_; }
    std::vector<Pair> &pairs() { return pairs_; }

    const Json *find(std::string_view name) const;
    bool has(std::string_view name) const { return find(name); }
    const Json &operator[](std::string_view name) const;
    Json &set(std::string_view name, Json value);           // returns itself
    void remove(std::string_view name);
    void add(Json value) { kind_ = List; items_.push_back(std::move(value)); }
    bool operator==(const Json &) const = default;

private:
    void write(std::string &out) const;
    Kind kind_ = Null;
    double number_ = 0;
    std::string text_;
    std::vector<Json> items_;
    std::vector<Pair> pairs_;
};

}  // namespace softkey
