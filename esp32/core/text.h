// Small helpers for text
#pragma once
#include <cstdint>
#include <string>
#include <string_view>
#include <vector>

namespace softkey {

void append_utf8(std::string &out, uint32_t code);
/// The next letter, moving `at` past it. Anything that isn't UTF-8 comes back as U+FFFD.
uint32_t next_letter(std::string_view text, size_t &at);
/// Broken UTF-8 replaced, so it is safe to put in JSON
std::string clean_utf8(std::string_view text, size_t longest = SIZE_MAX);

std::string trim(std::string_view text);
std::string lower(std::string_view text);
std::vector<std::string> split(std::string_view text, char by);
bool starts_with(std::string_view text, std::string_view start);
bool ends_with(std::string_view text, std::string_view end);

/// A name as it would be on the network: "My Dial Pad" is my-dial-pad
std::string host_name(std::string_view name);
std::string hex(std::string_view bytes);
bool from_base64(std::string_view text, std::string &out);
/// Takes the same time wherever they differ
bool same_secret(std::string_view a, std::string_view b);

}  // namespace softkey
