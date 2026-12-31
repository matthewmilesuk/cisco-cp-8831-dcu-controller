// What has been going on since Softkey started: readings for the website's graph, and a list of things that happened.
// Kept only in memory, so a restart empties it. Never which keys were pressed, nor anything typed.
// Everything happens on the app's own thread.
#pragma once
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

#include "json.h"

namespace softkey {

class History {
public:
    enum Link : uint8_t { None, Cable, Good, Weak, Lost };                      // the worst is last
    enum Kind : uint8_t { Alert, Plugins, Connection, Updates, Starts };
    enum State : uint8_t { Plain, Working, Look, Failed };
    static constexpr int MOST_EVENTS = 100;
    static constexpr size_t LONGEST_TEXT = 160, LONGEST_NAME = 40;             // in bytes, with the end

    History();
    ~History();
    History(const History &) = delete;
    History &operator=(const History &) = delete;

    /// About once a second. A reading that can't be had is left as a gap.
    void reading(int64_t now, std::optional<double> degrees, Link link);
    /// The same thing twice running is counted, not listed again
    void event(int64_t now, Kind kind, State state, std::string_view text, std::string_view from = "");

    /// "live", "hour" or "day", oldest first, or nothing for any other. Written straight out, as there can be 720.
    std::string readings(std::string_view range, int64_t now) const;
    Json events(int64_t now) const;                                             // newest first

    static size_t memory();                                                     // what it takes, which never grows

private:
    struct Reading { int16_t tenths; Link link; };
    /// A ring of readings, each covering `step` ms. The one being filled is the average so far.
    template <int64_t step, int count> struct Track {
        static constexpr int64_t STEP = step;
        static constexpr int COUNT = count;
        int64_t slot;
        int32_t sum, taken;
        Reading all[count];
        void clear();
        void add(int64_t now, std::optional<double> degrees, Link link);
        std::string write(int64_t now, Link present) const;
    };
    struct Event { int64_t first, last; uint16_t times; Kind kind; State state; char text[LONGEST_TEXT], from[LONGEST_NAME]; };
    struct Kept {
        Track<2000, 150> live;          // five minutes
        Track<15000, 240> hour;
        Track<120000, 720> day;
        Link present;                   // the last one, as those above are the worst of a while
        int64_t heard;
        int events, next;
        Event all[MOST_EVENTS];
    };
    Kept *kept_;                        // in the large, slower memory. None if there was no room, and then nothing is kept.
};

}  // namespace softkey
