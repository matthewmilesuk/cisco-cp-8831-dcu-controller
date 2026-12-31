// Setting up Wi-Fi with the dial pad's own screen and keys: choose a network, type its password, and see how it went
#pragma once
#include <optional>
#include <string>

#include "network.h"
#include "pages.h"
#include "typing.h"

namespace softkey {

class WifiSetup {
public:
    /// `by_itself` when nobody asked for it, but there is no network
    WifiSetup(Network &network, bool by_itself, int64_t now);
    ~WifiSetup();

    void press(const std::string &key, int64_t now);
    void release(const std::string &key);
    void tick(int64_t now);
    int64_t next() const;               // when tick() is next worth calling
    void draw(Bitmap &out, int64_t now) const;
    bool is_finished() const { return finished_; }
    bool shows_typing() const { return step_ == Name || step_ == Password; }

private:
    enum Step { List, Name, Password, Cannot, Joining, Joined, Failed, Phone, Bluetooth };
    static constexpr int64_t HELD_AFTER = 600, LEFT_AFTER = 600000, JOINED_FOR = 60000;

    void go(Step step, int64_t now);
    void choose(int64_t now);
    void join(int64_t now);
    void move(int by);
    int selected() const;               // in places(). One past the last is "Another network".
    Typing &typing() { return step_ == Name ? name_typed_ : password_typed_; }
    const Typing &typing() const { return step_ == Name ? name_typed_ : password_typed_; }
    size_t least() const { return step_ == Name ? 1 : hidden_ ? 0 : 8; }
    void draw_typing(Bitmap &out) const;

    Network &network_;
    Step step_ = List;
    bool by_itself_, finished_ = false, touched_ = false, hidden_ = false, shown_ = false, other_ = false;
    WifiPlace place_;                   // what was chosen
    std::string marked_, hint_;         // marked_ is the network that the centre key would choose, unless other_
    Typing name_typed_{32}, password_typed_{63};
    bool lets_go_ = false;              // this dial pad says when a key comes up, so holding one can be noticed
    std::string down_;
    int successes_ = 0;                 // of the network's, when this step began
    int64_t down_since_ = 0, last_key_, since_;
};

}  // namespace softkey
