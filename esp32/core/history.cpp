#include "history.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstring>

#include "platform.h"

namespace softkey {
namespace {

constexpr int16_t NO_READING = INT16_MIN;
constexpr char LETTERS[] = "-cgwl";         // for each Link

/// As much as fits, without cutting a letter in half
void put(char *to, size_t room, std::string_view text) {
    size_t n = std::min(text.size(), room - 1);
    if (n < text.size()) while (n && (text[n] & 0xc0) == 0x80) n--;
    memcpy(to, text.data(), n);
    to[n] = 0;
}

}  // namespace

template <int64_t step, int count> void History::Track<step, count>::clear() {
    slot = -1;
    sum = taken = 0;
    for (auto &one : all) one = {NO_READING, None};
}

template <int64_t step, int count> void History::Track<step, count>::add(int64_t now, std::optional<double> degrees, Link link) {
    int64_t at = now / step;
    if (at != slot) {
        // Whatever was missed in between stays a gap
        for (int64_t i = slot < 0 ? at : std::max(slot + 1, at - count + 1); i <= at; i++) all[i % count] = {NO_READING, None};
        slot = at;
        sum = taken = 0;
    }
    auto &one = all[at % count];
    if (degrees && std::isfinite(*degrees) && std::fabs(*degrees) < 1000) {
        sum += int32_t(std::lround(*degrees * 10));
        taken++;
        one.tenths = int16_t(std::lround(double(sum) / taken));
    }
    one.link = std::max(one.link, link);
}

template <int64_t step, int count> std::string History::Track<step, count>::write(int64_t now, Link present) const {
    int64_t newest = now / step;
    std::string degrees, links;
    degrees.reserve(count * 6);
    links.reserve(count);
    for (int64_t i = newest - count + 1; i <= newest; i++) {
        bool there = slot >= 0 && i >= 0 && i <= slot && i > slot - count;
        auto one = there ? all[i % count] : Reading{NO_READING, None};
        if (!degrees.empty()) degrees += ',';
        if (one.tenths == NO_READING) degrees += "null";
        else { char text[12]; snprintf(text, sizeof text, "%.1f", one.tenths / 10.0); degrees += text; }
        links += LETTERS[one.link];
    }
    // `into` is how far through the newest one it is
    return "{\"step\":" + std::to_string(step / 1000) + ",\"into\":" + std::to_string(now % step / 1000) + ",\"up\":" + std::to_string(now / 1000) +
           ",\"degrees\":[" + degrees + "],\"link\":\"" + links + "\",\"now\":\"" + LETTERS[present] + "\"}";
}

History::History() : kept_(static_cast<Kept *>(platform::allocate(sizeof(Kept)))) {
    if (!kept_) return;
    memset(static_cast<void *>(kept_), 0, sizeof *kept_);
    kept_->live.clear();
    kept_->hour.clear();
    kept_->day.clear();
}

History::~History() { if (kept_) platform::release(kept_); }

size_t History::memory() { return sizeof(Kept); }

void History::reading(int64_t now, std::optional<double> degrees, Link link) {
    if (!kept_ || now < 0) return;
    kept_->present = link;
    kept_->heard = now;
    kept_->live.add(now, degrees, link);
    kept_->hour.add(now, degrees, link);
    kept_->day.add(now, degrees, link);
}

void History::event(int64_t now, Kind kind, State state, std::string_view text, std::string_view from) {
    if (!kept_ || text.empty()) return;
    Event fresh{now, now, 1, kind, state, {}, {}};
    put(fresh.text, sizeof fresh.text, text);
    put(fresh.from, sizeof fresh.from, from);
    if (kept_->events) {
        auto &last = kept_->all[(kept_->next + MOST_EVENTS - 1) % MOST_EVENTS];
        if (last.kind == kind && last.state == state && !strcmp(last.text, fresh.text) && !strcmp(last.from, fresh.from)) {
            last.last = now;
            if (last.times < UINT16_MAX) last.times++;
            return;
        }
    }
    kept_->all[kept_->next] = fresh;
    kept_->next = (kept_->next + 1) % MOST_EVENTS;
    kept_->events = std::min(kept_->events + 1, MOST_EVENTS);
}

std::string History::readings(std::string_view range, int64_t now) const {
    if (!kept_) return "";
    auto present = now - kept_->heard < 5000 ? kept_->present : None;
    if (range == "live") return kept_->live.write(now, present);
    if (range == "hour") return kept_->hour.write(now, present);
    if (range == "day") return kept_->day.write(now, present);
    return "";
}

Json History::events(int64_t now) const {
    static const char *const KINDS[] = {"alert", "plugin", "network", "update", "start"}, *const STATES[] = {"", "good", "warn", "bad"};
    auto out = Json::list();
    for (int i = 1; kept_ && i <= kept_->events; i++) {
        auto &one = kept_->all[(kept_->next + MOST_EVENTS - i) % MOST_EVENTS];
        auto event = Json::object({{"kind", KINDS[one.kind]}, {"state", STATES[one.state]}, {"text", one.text}, {"from", one.from}, {"ago", double((now - one.last) / 1000)}});
        if (one.times > 1) event.set("times", int(one.times)).set("firstAgo", double((now - one.first) / 1000));
        out.add(event);
    }
    return out;
}

}  // namespace softkey
