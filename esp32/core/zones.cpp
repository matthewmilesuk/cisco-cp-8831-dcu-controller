#include "zones.h"

#include <algorithm>
#include <vector>

#include "text.h"

namespace softkey {

const char *const DAYS[] = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"};
const char *const MONTHS[] = {"January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"};

namespace {

// Lines of "rule name,name,name". It has to be an array: the linker moves plain text about, and gets the address
// of "the letter before" wrong when it does, so on the board some time zones weren't found.
constexpr char LINES[] =
#include "zones.inc"
;
constexpr std::string_view ZONES(LINES, sizeof LINES - 1);

// Days since 1970, and back. From Howard Hinnant's "chrono-Compatible Low-Level Date Algorithms".
int64_t days_from(int year, int month, int day) {
    year -= month <= 2;
    int64_t era = (year >= 0 ? year : year - 399) / 400;
    int64_t in_era = year - era * 400, in_year = (153 * (month + (month > 2 ? -3 : 9)) + 2) / 5 + day - 1;
    return era * 146097 + in_era * 365 + in_era / 4 - in_era / 100 + in_year - 719468;
}

int weekday_of(int64_t days) { return int(((days + 4) % 7 + 7) % 7); }

LocalTime civil(int64_t seconds) {
    int64_t days = seconds / 86400, rest = seconds % 86400;
    if (rest < 0) { rest += 86400; days--; }
    int64_t z = days + 719468, era = (z >= 0 ? z : z - 146096) / 146097, in_era = z - era * 146097;
    int64_t year = (in_era - in_era / 1460 + in_era / 36524 - in_era / 146096) / 365;
    int64_t in_year = in_era - (365 * year + year / 4 - year / 100), m = (5 * in_year + 2) / 153;
    int month = int(m < 10 ? m + 3 : m - 9);
    return {int(year + era * 400 + (month <= 2)), month, int(in_year - (153 * m + 2) / 5 + 1), int(rest / 3600), int(rest / 60 % 60), int(rest % 60), weekday_of(days)};
}

/// Reads a POSIX rule
class Rule {
public:
    explicit Rule(std::string_view text) : p(text) {}

    int64_t offset(int64_t now) {
        name();
        int64_t usual = -time();
        if (p.empty()) return usual;
        name();
        int64_t summer = p.empty() || p[0] == ',' ? usual + 3600 : -time();
        int year = civil(now + usual).year;
        int64_t start = change(year) - usual, end = change(year) - summer;      // each in the time that applies just before it
        bool is_summer = start < end ? now >= start && now < end : now >= start || now < end;
        return is_summer ? summer : usual;
    }

private:
    std::string_view p;

    void name() {
        size_t n = 0;
        if (!p.empty() && p[0] == '<') n = std::min(p.find('>'), p.size() - 1) + 1;
        else while (n < p.size() && ((p[n] | 32) >= 'a' && (p[n] | 32) <= 'z')) n++;
        p.remove_prefix(n);
    }
    int number() {
        int value = 0;
        while (!p.empty() && p[0] >= '0' && p[0] <= '9') { value = value * 10 + p[0] - '0'; p.remove_prefix(1); }
        return value;
    }
    bool take(char c) { if (p.empty() || p[0] != c) return false; p.remove_prefix(1); return true; }
    int64_t time() {
        bool minus = take('-');
        if (!minus) take('+');
        int64_t seconds = number() * 3600;
        if (take(':')) seconds += number() * 60;
        if (take(':')) seconds += number();
        return minus ? -seconds : seconds;
    }
    /// ",M10.5.0/3" is the last (5) Sunday (0) of October (10) at 3:00
    int64_t change(int year) {
        take(','); take('M');
        int month = number(); take('.');
        int week = number(); take('.');
        int weekday = number();
        int64_t at = take('/') ? time() : 7200;
        int64_t first = days_from(year, month, 1);
        int64_t day = first + (weekday - weekday_of(first) + 7) % 7 + (week - 1) * 7;
        int64_t next_month = month == 12 ? days_from(year + 1, 1, 1) : days_from(year, month + 1, 1);
        while (day >= next_month) day -= 7;
        return day * 86400 + at;
    }
};

}  // namespace

std::string zone_rule(std::string_view zone) {
    if (zone.empty() || zone.find_first_of(" ,\n") != zone.npos) return "";
    for (size_t at = 0; (at = ZONES.find(zone, at)) != ZONES.npos; at++) {
        char before = at ? ZONES[at - 1] : '\n', after = ZONES[at + zone.size()];
        if ((before == ' ' || before == ',') && (after == ',' || after == '\n')) {
            size_t start = ZONES.rfind('\n', at);
            start = start == ZONES.npos ? 0 : start + 1;
            return std::string(ZONES.substr(start, ZONES.find(' ', start) - start));
        }
    }
    return "";
}

std::optional<LocalTime> local_time(int64_t now, std::string_view zone) {
    auto rule = zone_rule(zone);
    if (rule.empty()) return std::nullopt;
    return civil(now + Rule(rule).offset(now));
}

std::string zone_names() {
    std::vector<std::string> names;
    for (auto &line : split(ZONES, '\n')) {
        size_t space = line.find(' ');
        if (space != line.npos) for (auto &name : split(std::string_view(line).substr(space + 1), ',')) names.push_back(name);
    }
    std::sort(names.begin(), names.end());
    std::string out;
    for (auto &name : names) out += name + "\n";
    return out;
}

}  // namespace softkey
