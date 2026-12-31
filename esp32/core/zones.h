// The time anywhere, from the IANA name of the place
#pragma once
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>

namespace softkey {

struct LocalTime { int year, month, day, hour, minute, second, weekday; };      // weekday 0 is Sunday

extern const char *const DAYS[7];
extern const char *const MONTHS[12];

/// The rule for a place, as POSIX writes it, such as "GMT0BST,M3.5.0/1,M10.5.0". Empty if unknown.
std::string zone_rule(std::string_view zone);
/// Seconds since 1970 as the time there. Uses the present rules, so it isn't for history.
std::optional<LocalTime> local_time(int64_t now, std::string_view zone);
/// Every place, one to a line
std::string zone_names();

}  // namespace softkey
