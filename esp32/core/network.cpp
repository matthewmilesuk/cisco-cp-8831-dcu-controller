#include "network.h"

#include "platform.h"

namespace softkey {
namespace {
constexpr int64_t SECOND = 1000;
constexpr int64_t WAIT_FOR_CABLE = 10 * SECOND;     // before the hotspot, when there is no Wi-Fi saved
constexpr int64_t WAIT_FOR_WIFI = 60 * SECOND;      // before the hotspot, when there is
constexpr int64_t JOIN_FOR = 25 * SECOND;           // before trying again
constexpr int64_t RETRY_FROM_HOTSPOT = 120 * SECOND;
constexpr int64_t CLOSE_AFTER = 30 * SECOND;        // so the phone still on it can be told that it worked
constexpr int64_t SET_UP_FOR = 600 * SECOND;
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
    if (close_at_ && now >= close_at_) {
        asked_ = false;
        close();
        if (kind() == Offline) { offline_since_ = now; if (!saved_.name.empty()) join(saved_, now); }
    }
    if (kind() != Offline || asked_) return;
    bool have_saved = !saved_.name.empty();
    if (!hotspot_ && now - offline_since_ >= (have_saved ? WAIT_FOR_WIFI : radio_.has_wired() ? WAIT_FOR_CABLE : 0)) return open(now);
    // Joining can knock guests off the hotspot, so leave it while someone is using it
    if (have_saved && !(hotspot_ && guests_) && now - joining_since_ >= (hotspot_ ? RETRY_FROM_HOTSPOT : JOIN_FOR)) join(saved_, now);
}

void Network::join(const Wifi &wifi, int64_t now) {
    joining_ = true;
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
        if (hotspot_ && !asked_) close();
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
        save_(saved_);
        if (!wired_.empty()) { wireless_.clear(); radio_.leave(); }     // it works, so it is there if the cable comes out
    }
    if (hotspot_) close_at_ = now + CLOSE_AFTER;
}

void Network::lost(const std::string &why, int64_t now) {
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
    if (close_at_ && asked_) close_at_ = now + SET_UP_FOR; else close_at_ = 0;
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
    scanning_ = true;
    scan_since_ = now;
    radio_.scan();
}

void Network::set_up(int64_t now) {
    if (!radio_.has_wifi()) return;
    asked_ = true;
    open(now);
    close_at_ = now + SET_UP_FOR;
}

void Network::rest() {
    resting_ = true;
    close();
    radio_.leave();
}

void Network::open(int64_t now) {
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
    close_at_ = 0;
    look(now);
}

void Network::close() {
    if (hotspot_) radio_.close_hotspot();
    hotspot_ = false;
    close_at_ = 0;
}

}  // namespace softkey
