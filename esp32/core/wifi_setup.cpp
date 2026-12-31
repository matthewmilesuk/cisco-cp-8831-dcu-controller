#include "wifi_setup.h"

#include <algorithm>

#include "text.h"

namespace softkey {

WifiSetup::WifiSetup(Network &network, bool by_itself, int64_t now) : network_(network), by_itself_(by_itself), last_key_(now), since_(now) {
    network_.look(now);
}

WifiSetup::~WifiSetup() { network_.end_set_up(); }

void WifiSetup::go(Step step, int64_t now) {
    if (step_ == Phone && step != Phone && step != Joined) network_.end_set_up();
    if (step == List) password_typed_ = Typing(63);     // what was typed is not kept for the next person
    step_ = step;
    since_ = now;
    successes_ = network_.successes();
    hint_.clear();
    down_.clear();
}

int WifiSetup::selected() const {
    auto &places = network_.places();
    for (size_t i = 0; i < places.size(); i++) if (places[i].name == marked_) return int(i);
    return places.empty() ? -1 : 0;
}

void WifiSetup::move(int by) {
    int at = selected();
    if (at < 0) return;
    int count = int(network_.places().size());
    marked_ = network_.places()[(at + by + count) % count].name;
}

void WifiSetup::choose(int64_t now) {
    int at = selected();
    if (at < 0) return;
    place_ = network_.places()[at];
    hidden_ = shown_ = false;
    if (!place_.cannot.empty()) go(Cannot, now);
    else if (place_.locked) go(Password, now);
    else join(now);
}

void WifiSetup::join(int64_t now) {
    go(Joining, now);
    network_.try_wifi({place_.name, place_.locked ? password_typed_.text() : ""}, now);
}

void WifiSetup::press(const std::string &key, int64_t now) {
    last_key_ = now;
    touched_ = true;
    network_.attend(now);
    tick(now);
    hint_.clear();
    down_ = key;
    down_since_ = now;
    switch (step_) {
    case List:
        if (key == "up") move(-1);
        if (key == "down") move(1);
        if (key == "ok") choose(now);
        if (key == "soft1") finished_ = true;
        if (key == "soft2") network_.look(now);
        if (key == "soft3") {
            name_typed_ = Typing(32);
            go(Name, now);
        }
        if (key == "soft4") {
            network_.set_up(now);
            go(Phone, now);
        }
        break;
    case Name:
    case Password:
        if (key == "soft1") {
            go(List, now);
        } else if (key == "soft2") {
            typing().erase();
        } else if (key == "soft3") {
            shown_ = !shown_;
        } else if (key == "soft4") {
            typing().settle();
            size_t length = typing().text().size();
            if (step_ == Name && !length) {
                hint_ = "Type its name first";
            } else if (step_ == Name) {
                place_ = {typing().text(), 0, true, ""};
                hidden_ = true;
                shown_ = false;
                go(Password, now);
            } else if (length < 8 && !(hidden_ && !length)) {
                hint_ = "A Wi-Fi password has at least 8";
            } else {
                place_.locked = length > 0;
                join(now);
            }
        } else if (key == "ok") {
            typing().settle();
        } else {
            bool was_full = typing().is_full() && !typing().is_choosing();
            typing().press(key, now);
            if (was_full && key.size() == 1 && key != "*") hint_ = step_ == Name ? "32 is the most a name can have" : "63 is the most a password can have";
        }
        break;
    case Cannot:
        go(List, now);
        break;
    case Joining:
        if (key == "soft1") {
            network_.give_up(now);
            go(place_.locked || hidden_ ? Password : List, now);
        }
        break;
    case Joined:
        finished_ = true;
        break;
    case Failed:
        if (key == "soft1") go(List, now);
        if (key == "soft4" || key == "ok") {
            if (place_.locked || hidden_) { place_.locked = true; go(Password, now); } else join(now);
        }
        break;
    case Phone:
        if (key == "soft1") go(List, now);
        break;
    }
}

void WifiSetup::release(const std::string &key) {
    lets_go_ = true;
    if (key == down_) down_.clear();
}

int64_t WifiSetup::next() const {
    if (!shows_typing()) return INT64_MAX;
    return std::min(typing().next(), lets_go_ && !down_.empty() ? down_since_ + HELD_AFTER : INT64_MAX);
}

void WifiSetup::tick(int64_t now) {
    if (shows_typing()) {
        if (lets_go_ && !down_.empty() && now - down_since_ >= HELD_AFTER) {
            typing().hold(down_);
            down_.clear();
        }
        typing().tick(now);
    }
    if (step_ == Joining && !network_.is_trying()) go(network_.successes() > successes_ ? Joined : Failed, now);
    if (step_ == Phone) {
        if (network_.successes() > successes_) { place_ = {network_.wifi_name(), 0, true, ""}; go(Joined, now); }
        else if (!network_.is_hotspot()) go(List, now);
    }
    if (step_ == Joined && now - since_ > JOINED_FOR) finished_ = true;
    // The network came back while this was only waiting for someone
    if (by_itself_ && !touched_ && network_.kind() != Network::Offline) finished_ = true;
    if (!by_itself_ && step_ != Phone && step_ != Joining && now - last_key_ > LEFT_AFTER) finished_ = true;
    if (by_itself_ && shows_typing() && now - last_key_ > LEFT_AFTER) go(List, now);
}

// Drawing

void WifiSetup::draw(Bitmap &out, int64_t) const {
    auto page = [&](const std::string &title, const std::string &big, std::vector<Json> lines, const std::vector<std::string> &keys) {
        softkey::draw(out, Json::object({{"title", title}, {"big", big}, {"lines", Json::list(std::move(lines))}}), keys);
    };
    bool had_one = !network_.wifi_name().empty() && network_.wifi_name() != place_.name;
    switch (step_) {
    case List: {
        std::vector<ListRow> rows;
        for (auto &place : network_.places())
            rows.push_back({place.name, place.name == network_.wifi_name() ? (network_.kind() == Network::Wireless ? "Joined" : "Saved") : place.cannot.empty() ? "" : "Can't use", place.strength(), place.locked});
        int at = selected();
        auto detail = network_.is_scanning() ? "Looking" : rows.empty() ? "" : std::to_string(at + 1) + " of " + std::to_string(rows.size());
        draw_list(out, "Choose your Wi-Fi", detail, rows, at, network_.is_scanning() ? "Looking for networks" : "No networks found", {"Back", "Look again", "Other", "Phone"});
        break;
    }
    case Name:
    case Password: draw_typing(out); break;
    case Cannot: {
        std::vector<Json> why;
        for (auto &line : split(place_.cannot, '\n')) why.push_back(line);
        page(place_.name, "Can't use this", why, {"Back"});
        break;
    }
    case Joining: page(place_.name, "Joining", {"This can take half a minute"}, {"Cancel"}); break;
    case Joined:
        if (network_.kind() == Network::Wireless) page("Joined " + place_.name, network_.address(), {"Open that in a web browser", "on a phone or computer"}, {"Done"});
        else page(place_.name, "It works", {"It's saved for when the cable is out"}, {"Done"});
        break;
    case Failed:
        page(place_.name, "Not joined", {network_.trial_problem(), had_one ? "Still set to use " + network_.wifi_name() : ""}, {"Networks", "", "", "Try again"});
        break;
    case Phone: {
        auto escaped = [](const std::string &text) { std::string out; for (char c : text) { if (std::string_view("\\;,:\"").find(c) != std::string_view::npos) out += '\\'; out += c; } return out; };
        draw_code(out, "WIFI:T:WPA;S:" + escaped(network_.hotspot_name()) + ";P:" + escaped(network_.hotspot_password()) + ";;", "Use a phone",
                  network_.is_trying() ? std::vector<std::string>{"Joining the network", "you chose on it"} : network_.guests() ? std::vector<std::string>{"It's joined. Now open", Network::HOTSPOT_ADDRESS}
                  : std::vector<std::string>{"Point its camera here,", "or join " + network_.hotspot_name()},
                  network_.is_trying() || network_.guests() ? "" : network_.hotspot_password(), "Then open " + std::string(Network::HOTSPOT_ADDRESS), {"Back"});
    }
    }
}

void WifiSetup::draw_typing(Bitmap &out) const {
    auto &typed = typing();
    TypingView view;
    bool secret = step_ == Password && !shown_;
    view.title = step_ == Name ? "Name of the network" : "Password for " + place_.name;
    static const char *const MODES[] = {"abc", "ABC", "123"};
    view.mode = MODES[typed.mode()];
    view.text = typed.text();
    if (secret) for (size_t i = 0; i < view.text.size(); i++) view.hidden.push_back(i + 1 != typed.cursor());
    else view.hidden.assign(view.text.size(), false);
    view.cursor = typed.cursor();
    view.choosing = typed.is_choosing();
    if (typed.is_choosing()) {
        view.letters = typed.letters();
        view.letter = typed.choosing();
    } else {
        view.guide = typed.mode() == Typing::Number ? "Each key types its number. * for letters" : "2 to 9 letters, 1 and # symbols, 0 space";
    }
    size_t length = typed.text().size();
    view.hint = !hint_.empty() ? hint_ : length ? std::to_string(length) + (length < least() ? " so far, of at least 8" : " typed") + ". Up and down move" : hidden_ && step_ == Password ? "Leave it empty if it has none. * for " + std::string(MODES[(typed.mode() + 1) % 3]) : "* changes to " + std::string(MODES[(typed.mode() + 1) % 3]) + (lets_go_ ? ". Hold a key for its number" : "");
    view.keys = {"Cancel", "Delete", step_ == Name ? "" : shown_ ? "Hide" : "Show", step_ == Name ? "Next" : "Join"};
    softkey::draw_typing(out, view);
}

}  // namespace softkey
