#include "typing.h"

namespace softkey {

std::string Typing::letters(char key, Mode mode) {
    static const char *const SMALL[] = {" 0", ".,-_@!?'\"/:()1", "abc2", "def3", "ghi4", "jkl5", "mno6", "pqrs7", "tuv8", "wxyz9"};
    if (key == '#') return "#$%&*+=;<>[]{}\\|^~`";
    if (key < '0' || key > '9') return "";
    if (mode == Number) return std::string(1, key);
    std::string out = SMALL[key - '0'];
    if (mode == Capital) for (char &c : out) if (c >= 'a' && c <= 'z') c -= 32;
    return out;
}

void Typing::press(const std::string &key, int64_t now) {
    tick(now);
    if (key == "up" || key == "down") {
        // The cursor is already after a letter being chosen, so Down only settles it
        bool was_choosing = is_choosing();
        settle();
        if (key == "up" && cursor_) cursor_--;
        if (key == "down" && !was_choosing && cursor_ < text_.size()) cursor_++;
        return;
    }
    if (key == "*") {
        settle();
        mode_ = Mode((mode_ + 1) % 3);
        return;
    }
    auto choices = key.size() == 1 ? letters(key[0], mode_) : "";
    if (choices.empty()) return;
    if (is_choosing() && key_ == key[0]) {
        choosing_ = (choosing_ + 1) % int(choices.size());
        text_[cursor_ - 1] = choices[choosing_];
    } else {
        settle();
        if (is_full()) return;
        key_ = key[0];
        choosing_ = 0;
        text_.insert(cursor_++, 1, choices[0]);
    }
    settles_at_ = now + SETTLES_AFTER;
    if (choices.size() == 1) settle();
}

void Typing::hold(const std::string &key) {
    if (!is_choosing() || key.size() != 1 || key[0] != key_) return;
    text_[cursor_ - 1] = key_;
    settle();
}

void Typing::erase() {
    settle();
    if (cursor_) text_.erase(--cursor_, 1);
}

}  // namespace softkey
