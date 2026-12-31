#include "network.h"

#include <algorithm>

#include "platform.h"

namespace softkey {
namespace {
constexpr int64_t SECOND = 1000;
constexpr int64_t WAIT_FOR_CABLE = 10 * SECOND;     // before asking someone to choose, when there is no Wi-Fi saved
constexpr int64_t WAIT_FOR_WIFI = 60 * SECOND;      // before asking, when there is
constexpr int64_t JOIN_FOR = 25 * SECOND;           // before trying again
constexpr int64_t CLOSE_AFTER = 30 * SECOND;        // so the phone still on it can be told that it worked
constexpr int64_t SET_UP_FOR = 600 * SECOND;
constexpr int64_t BLUETOOTH_FOR = 300 * SECOND;
constexpr int64_t BLUETOOTH_AFTER = 8 * SECOND;     // the app asks how it went every few seconds
}  // namespace

void Network::start(const Wifi &saved, int64_t now) {
    saved_ = saved;
    offline_since_ = now;
    if (!saved_.name.empty() && radio_.has_wifi()) join(saved_, now);
}

void Network::tick(int64_t now) {
    if (!radio_.has_wifi() || resting_) return;
    if (scanning_ && now - scan_since_ > 20 * SECOND) scanning_ = false;
    if (is_trying() && now - joining_since_ > JOIN_FOR) return end_trial("It didn't answer in time. Is it in range?", now);
    if (is_trying()) return;
    if (close_at_ && now >= close_at_) close();
    if (bluetooth_until_ && now >= bluetooth_until_) close_bluetooth(Off);
    // The saved one is tried for ever, but not under the nose of someone choosing another or using the hotspot
    if (kind() == Offline && !saved_.name.empty() && !hotspot_ && bluetooth_ != Open && now >= attended_until_ && now - joining_since_ >= JOIN_FOR) join(saved_, now);
}

bool Network::needs_setting_up(int64_t now) const {
    if (!radio_.has_wifi() || resting_ || kind() != Offline || is_trying()) return false;
    return now - offline_since_ >= (!saved_.name.empty() ? WAIT_FOR_WIFI : radio_.has_wired() ? WAIT_FOR_CABLE : 0);
}

void Network::scanned(std::vector<WifiPlace> places) {
    scanning_ = false;
    places_.clear();
    std::stable_sort(places.begin(), places.end(), [](auto &a, auto &b) { return a.signal > b.signal; });
    for (auto &place : places) {
        if (place.name.empty()) continue;
        // A house often has several of the same name. If any can be used, it can.
        auto same = std::find_if(places_.begin(), places_.end(), [&](auto &one) { return one.name == place.name; });
        if (same == places_.end()) places_.push_back(std::move(place));
        else if (!same->cannot.empty() && place.cannot.empty()) { int signal = same->signal; *same = std::move(place); same->signal = signal; }
    }
}

void Network::join(const Wifi &wifi, int64_t now) {
    joining_ = true;
    joining_name_ = wifi.name;
    joining_since_ = now;
    radio_.join(wifi.name, wifi.password);
}

void Network::wired(const std::string &address, int64_t now) {
    if (address == wired_) return;
    wired_ = address;
    if (!address.empty()) {
        if (is_trying()) return;
        // One way on is enough, and the cable is the better one
        wireless_.clear();
        joining_ = false;
        if (radio_.has_wifi()) radio_.leave();
    } else {
        offline_since_ = now;
        if (!saved_.name.empty() && radio_.has_wifi() && !is_trying()) join(saved_, now);
    }
}

void Network::joined(const std::string &address, int64_t now) {
    if (!joining_ && wireless_.empty()) return;     // too late
    joining_ = false;
    wireless_ = address;
    if (is_trying()) {
        saved_ = trial_;
        trial_ = {};
        problem_.clear();
        trial_worked_at_ = now;
        successes_++;
        save_(saved_);
        if (!wired_.empty()) { wireless_.clear(); radio_.leave(); }     // it works, so it is there if the cable comes out
    }
    if (hotspot_) close_at_ = now + CLOSE_AFTER;
    if (bluetooth_until_) bluetooth_until_ = now + BLUETOOTH_AFTER;
}

void Network::lost(const std::string &why, int64_t now, const std::string &name) {
    if (!name.empty() && name != joining_name_) return;
    if (is_trying()) { if (joining_) end_trial(why, now); return; }
    if (!wireless_.empty()) {
        wireless_.clear();
        offline_since_ = now;
        close_at_ = 0;
        joining_since_ = now - JOIN_FOR + 3 * SECOND;       // try again soon
    }
    joining_ = false;
}

void Network::end_trial(const std::string &problem, int64_t now) {
    trial_ = {};
    problem_ = problem;
    joining_ = false;
    radio_.leave();
    offline_since_ = now;
    if (!saved_.name.empty() && wired_.empty() && !hotspot_) join(saved_, now);
    else joining_since_ = now;
}

void Network::try_wifi(const Wifi &wifi, int64_t now) {
    problem_.clear();
    wireless_.clear();
    trial_ = wifi;
    trials_++;
    close_at_ = hotspot_ ? now + SET_UP_FOR : 0;
    join(wifi, now);
}

void Network::forget(int64_t now) {
    saved_ = trial_ = {};
    save_(saved_);
    wireless_.clear();
    joining_ = false;
    offline_since_ = now;
    if (radio_.has_wifi()) radio_.leave();
}

void Network::look(int64_t now) {
    if (scanning_ || is_trying() || !radio_.has_wifi()) return;
    // It can't look while it is busy joining
    if (joining_) { radio_.leave(); joining_ = false; joining_since_ = now; }
    scanning_ = true;
    scan_since_ = now;
    radio_.scan();
}

void Network::set_up(int64_t now) {
    close_bluetooth(Off);
    if (!radio_.has_wifi()) return;
    resting_ = false;
    if (!hotspot_) {
        // No letters or numbers that look alike
        static const char letters[] = "abcdefghjkmnpqrstuvwxyz23456789";
        hotspot_password_.clear();
        while (hotspot_password_.size() < 10) {
            unsigned char byte = platform::random(1)[0];
            if (byte < 248) hotspot_password_ += letters[byte % 31];
        }
        guests_ = 0;
        hotspot_ = true;
        radio_.open_hotspot(hotspot_name_, hotspot_password_);
    }
    problem_.clear();
    close_at_ = now + SET_UP_FOR;
    look(now);
}

void Network::end_set_up() {
    if (hotspot_ && !(trial_worked_at_ >= 0 && close_at_ && close_at_ - trial_worked_at_ <= CLOSE_AFTER)) close();
}

void Network::open_bluetooth(int64_t now) {
    if (!radio_.has_bluetooth()) return;
    close_bluetooth(Off);
    close();        // the two aren't reliable together
    std::string code;
    while (code.size() < 6) if (unsigned char byte = platform::random(1)[0]; byte < 250) code += char('0' + byte % 10);
    bluetooth_code_ = code;
    bluetooth_ = Opening;
    bluetooth_guest_ = false;
    bluetooth_until_ = now + BLUETOOTH_FOR;
    problem_.clear();
    radio_.open_bluetooth(bluetooth_name(), code);
}

void Network::bluetooth(const std::string &code, Bluetooth now) {
    if (code != bluetooth_code_ || code.empty()) return;
    if (now == Open) bluetooth_ = Open; else close_bluetooth(now);
}

void Network::end_bluetooth() {
    if (trial_worked_at_ < 0 || bluetooth_until_ - trial_worked_at_ > BLUETOOTH_AFTER) close_bluetooth(Off);
}

void Network::close_bluetooth(Bluetooth now) {
    if (bluetooth_until_) radio_.close_bluetooth();
    bluetooth_ = now;
    bluetooth_code_.clear();
    bluetooth_guest_ = false;
    bluetooth_until_ = 0;
}

void Network::rest() {
    resting_ = true;
    close_bluetooth(Off);
    close();
    radio_.leave();
}

void Network::close() {
    if (hotspot_) radio_.close_hotspot();
    hotspot_ = false;
    close_at_ = 0;
}

}  // namespace softkey
