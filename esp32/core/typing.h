// Typing with a phone's keys: press 2 once for a, twice for b. Every printable ASCII character can be reached.
#pragma once
#include <cstdint>
#include <string>

namespace softkey {

class Typing {
public:
    static constexpr int64_t SETTLES_AFTER = 1200;      // ms without another press, and the letter stays
    enum Mode { Small, Capital, Number };

    explicit Typing(size_t most = 63) : most_(most) {}
    void press(const std::string &key, int64_t now);    // 0 to 9, *, #, up and down
    void hold(const std::string &key);                  // the key pressed last is still down, so it means the digit itself
    void erase();
    void settle() { choosing_ = -1; }
    void tick(int64_t now) { if (choosing_ >= 0 && now >= settles_at_) settle(); }
    int64_t next() const { return choosing_ >= 0 ? settles_at_ : INT64_MAX; }

    const std::string &text() const { return text_; }
    size_t cursor() const { return cursor_; }
    Mode mode() const { return mode_; }
    bool is_choosing() const { return choosing_ >= 0; }
    int choosing() const { return choosing_; }          // which of letters() it is on
    char key() const { return key_; }
    std::string letters() const { return letters(key_, mode_); }
    bool is_full() const { return text_.size() >= most_; }

    /// What a key gives, in order
    static std::string letters(char key, Mode mode);

private:
    std::string text_;
    size_t most_, cursor_ = 0;          // the letter being chosen is the one before the cursor
    Mode mode_ = Small;
    char key_ = 0;
    int choosing_ = -1;
    int64_t settles_at_ = 0;
};

}  // namespace softkey
