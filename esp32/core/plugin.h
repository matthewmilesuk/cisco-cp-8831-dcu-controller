// A plugin's plugin.json. See plugins/README.md.
#pragma once
#include <map>
#include <optional>
#include <string>
#include <vector>

#include "json.h"

namespace softkey {

using Settings = std::map<std::string, std::string>;

struct Manifest {
    struct Page { std::string id, name; double refresh = 0; };
    struct Setting { std::string key, label, kind, initial, hint; std::vector<std::string> options; };

    std::string id, name, summary, version, author, symbol, script;
    std::vector<Page> pages;
    std::vector<Setting> settings;
    std::vector<std::string> uses, hosts, everywhere;
    std::string everywhere_needs;       // a setting, or empty

    static std::optional<Manifest> read(std::string_view text, std::string &problem);
    const Page *page(const std::string &id) const;
    const Setting *setting(const std::string &key) const;
    /// The hosts it may reach, now that its settings are known
    std::vector<std::string> places(const Settings &settings) const;
};

constexpr size_t LONGEST_SCRIPT = 64 * 1024;

/// A plugin's files. The names are only what it asks for: check them before using one as a path.
using Files = std::map<std::string, std::string>;
struct Package { Manifest manifest; std::string manifest_text, script; };

/// Finds the plugin in some files, which may be inside a folder
std::optional<Package> unpack(const Files &files, std::string &problem);
/// The files in a .zip that a plugin needs
std::optional<Files> unzip(std::string_view zip, std::string &problem);

}  // namespace softkey
