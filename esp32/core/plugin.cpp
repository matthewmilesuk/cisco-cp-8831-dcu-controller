#include "plugin.h"

#include <algorithm>

#include "pages.h"
#include "platform.h"
#include "text.h"
#include "web_address.h"

namespace softkey {
namespace {

bool is_name(const std::string &text, size_t longest) {
    auto is_letter = [](char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9'); };
    return !text.empty() && text.size() <= longest && is_letter(text[0]) &&
           std::all_of(text.begin(), text.end(), [&](char c) { return is_letter(c) || c == '.' || c == '-' || c == '_'; });
}

std::string words(const Json &value, size_t longest) { return clean_utf8(line_of(value), longest); }

std::vector<std::string> texts(const Json &list, size_t most, size_t longest) {
    std::vector<std::string> out;
    for (auto &item : list.items()) if (item.is(Json::Text) && out.size() < most) out.push_back(clean_utf8(item.text(), longest));
    return out;
}

}  // namespace

std::optional<Manifest> Manifest::read(std::string_view text, std::string &problem) {
    auto fail = [&](const char *why) { problem = why; return std::nullopt; };
    auto json = text.size() <= 32 * 1024 ? Json::parse(text) : std::nullopt;
    if (!json || !json->is(Json::Object)) return fail("Its plugin.json isn't right.");
    auto &j = *json;
    Manifest m;
    if (j.has("run") && !j.has("script")) return fail("It runs a program, so it needs a computer. Only JavaScript plugins work here.");
    m.id = j["id"].text();
    if (!is_name(m.id, 40)) return fail("Its id can only have letters, numbers, dots and dashes, up to 40.");
    m.name = words(j["name"], 60);
    if (m.name.empty()) return fail("It has no name.");
    m.script = j["script"].text();
    if (!is_name(m.script, 60)) return fail("Its script should be a file next to plugin.json, such as plugin.js.");
    m.summary = words(j["summary"], 200);
    m.version = words(j["version"], 20);
    m.author = words(j["author"], 60);
    m.symbol = words(j["symbol"], 60);
    for (auto &page : j["pages"].items()) {
        Page p{page["id"].text(), words(page["name"], 40), std::max(page["refresh"].number(), 0.0)};
        if (!is_name(p.id, 40) || m.page(p.id) || m.pages.size() == 20) return fail("Its pages aren't right.");
        if (p.name.empty()) p.name = m.name;
        if (p.refresh) p.refresh = std::max(p.refresh, 1.0);
        m.pages.push_back(std::move(p));
    }
    if (m.pages.empty()) return fail("It has no pages.");
    for (auto &setting : j["settings"].items()) {
        Setting s{clean_utf8(setting["key"].text(), 40), words(setting["label"], 80), setting["kind"].text("text"), clean_utf8(setting["initial"].text(), 4000),
                  words(setting["hint"], 300), texts(setting["options"], 40, 80)};
        if (s.key.empty() || m.setting(s.key) || m.settings.size() == 40) return fail("Its settings aren't right.");
        if (s.kind != "lines" && s.kind != "secret" && s.kind != "toggle" && s.kind != "choice") s.kind = "text";
        if (s.label.empty()) s.label = s.key;
        m.settings.push_back(std::move(s));
    }
    m.uses = texts(j["uses"], 20, 200);
    m.hosts = texts(j["hosts"], 40, 253);
    auto &everywhere = j["everywhere"];
    for (auto &key : texts(everywhere.is(Json::Object) ? everywhere["keys"] : everywhere, 10, 20))
        if (key == "volumeUp" || key == "volumeDown" || key == "mute") m.everywhere.push_back(key);
    m.everywhere_needs = everywhere["needs"].text();
    return m;
}

const Manifest::Page *Manifest::page(const std::string &id) const {
    for (auto &page : pages) if (page.id == id) return &page;
    return nullptr;
}

const Manifest::Setting *Manifest::setting(const std::string &key) const {
    for (auto &setting : settings) if (setting.key == key) return &setting;
    return nullptr;
}

std::vector<std::string> Manifest::places(const Settings &values) const {
    std::vector<std::string> out;
    auto add = [&](std::string_view text) { if (auto host = host_in(text); !host.empty()) out.push_back(host); };
    for (auto &one : hosts) {
        if (!starts_with(one, "setting:")) { add(one); continue; }
        auto key = one.substr(8);
        auto value = values.find(key);
        auto kind = setting(key);
        if (value == values.end() || !kind) continue;
        if (kind->kind != "lines") { add(value->second); continue; }
        // A list, one to a line, each with or without a name in front: "Plex = plex.local:32400"
        for (auto &line : split(value->second, '\n')) add(std::string_view(line).substr(line.find('=') + 1));
    }
    return out;
}

std::optional<Package> unpack(const Files &files, std::string &problem) {
    // It may be inside a folder, as in GitHub's own .zip files. The one nearest the top is the plugin.
    const std::string *found = nullptr;
    auto depth = [](const std::string &path) { return std::count(path.begin(), path.end(), '/'); };
    for (auto &[path, data] : files) {
        if (path != "plugin.json" && !ends_with(path, "/plugin.json")) continue;
        if (!found || depth(path) < depth(*found)) found = &path;
        else if (depth(path) == depth(*found)) { problem = "It has more than one plugin in it. Use just one."; return std::nullopt; }
    }
    if (!found) { problem = "There is no plugin.json in it, so it isn't a plugin."; return std::nullopt; }
    auto manifest = Manifest::read(files.at(*found), problem);
    if (!manifest) return std::nullopt;
    auto script = files.find(found->substr(0, found->size() - 11) + manifest->script);
    if (script == files.end()) { problem = manifest->script + " is missing."; return std::nullopt; }
    if (script->second.empty() || script->second.size() > LONGEST_SCRIPT) { problem = manifest->script + " is empty, or over 64 KB."; return std::nullopt; }
    return Package{*manifest, files.at(*found), script->second};
}

std::optional<Files> unzip(std::string_view zip, std::string &problem) {
    auto fail = [&](const char *why) { problem = why; return std::nullopt; };
    auto number = [&](size_t at, int bytes) { uint32_t n = 0; while (bytes--) n = n << 8 | static_cast<unsigned char>(zip[at + bytes]); return n; };
    const char *const BROKEN = "That .zip file is damaged, or isn't one.";
    if (zip.size() < 22) return fail(BROKEN);
    // The list of files is at the end, after which there may be a comment
    size_t end = zip.size() - 22, stop = end > 65535 ? end - 65535 : 0;
    while (number(end, 4) != 0x06054b50) if (end-- == stop) return fail(BROKEN);
    size_t count = number(end + 10, 2), at = number(end + 16, 4), total = 0;
    if (count > 2000) return fail("It has too many files in it.");
    Files out;
    while (count--) {
        if (at > zip.size() || zip.size() - at < 46 || number(at, 4) != 0x02014b50) return fail(BROKEN);
        unsigned flags = number(at + 8, 2), method = number(at + 10, 2), packed = number(at + 20, 4), size = number(at + 24, 4);
        size_t name_size = number(at + 28, 2), start = number(at + 42, 4);
        if (zip.size() - at - 46 < name_size) return fail(BROKEN);
        std::string name(zip.substr(at + 46, name_size));
        at += 46 + name_size + number(at + 30, 2) + number(at + 32, 2);
        // Only scripts and plugin.json are of any use here, so nothing else is even unpacked
        if (!ends_with(name, ".js") && !ends_with(name, "plugin.json")) continue;
        if (starts_with(name, "__MACOSX/")) continue;
        if (flags & 1) return fail("That .zip file has a password.");
        total += size;
        if (size > 4 * LONGEST_SCRIPT || total > 1024 * 1024 || out.size() == 50) return fail("It is too big for a plugin.");
        if (start > zip.size() || zip.size() - start < 30 || number(start, 4) != 0x04034b50) return fail(BROKEN);
        start += 30 + number(start + 26, 2) + number(start + 28, 2);
        if (start > zip.size() || zip.size() - start < packed) return fail(BROKEN);
        std::string data(size, 0);
        auto from = zip.substr(start, packed);
        if (method == 0 && packed == size) data = from;
        else if (method != 8 || !platform::inflate(from, data)) return fail(BROKEN);
        if (!out.emplace(name, std::move(data)).second) return fail("Two of its files have the same name.");
    }
    return out;
}

}  // namespace softkey
