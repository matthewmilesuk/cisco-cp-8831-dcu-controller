#include "web.h"

#include <algorithm>

#include "platform.h"
#include "text.h"
#include "web_address.h"
#include "zones.h"

namespace softkey {
namespace {

constexpr int64_t SECOND = 1000, DAY = 86400 * SECOND;
constexpr size_t MOST_SESSIONS = 8, SHORTEST_PASSWORD = 8;

std::string parameter(const std::string &query, const std::string &name) {
    for (auto &part : split(query, '&')) if (starts_with(part, name + "=")) return part.substr(name.size() + 1);
    return "";
}

bool is_ip(const std::string &host) {
    return host.find(':') != host.npos || (!host.empty() && host.find_first_not_of("0123456789.") == host.npos);
}

Json list_of(const std::vector<std::string> &items) {
    auto out = Json::list();
    for (auto &item : items) out.add(item);
    return out;
}

/// What someone needs to know before adding or turning on a plugin
Json about(const Manifest &m) {
    return Json::object({{"id", m.id}, {"name", m.name}, {"summary", m.summary}, {"version", m.version}, {"author", m.author}, {"symbol", m.symbol},
                         {"uses", list_of(m.uses)}, {"hosts", list_of(m.hosts)}, {"everywhere", list_of(m.everywhere)}});
}

}  // namespace

Web::Web(App &app, std::vector<WebFile> files) : app_(app), files_(std::move(files)) {
    app_.forget_password = [this] {
        app_.config().remove("password");
        app_.save();
        std::lock_guard lock(lock_);
        sessions_.clear();
        tries_.clear();
        all_failures_ = 0;
    };
}

// Who may use it

/// A web page elsewhere can make its own name lead here, and so get past the browser's rules. So only answer to our own.
bool Web::is_our_name(const std::string &host) const {
    if (is_ip(host)) return true;       // that trick needs a name
    std::string name, extra;
    app_.call([&] { name = host_name(app_.name()); extra = lower(app_.config()["webName"].text()); });
    if (!extra.empty() && host == extra) return true;
    if (host == name) return true;
    for (auto end : {".local", ".lan", ".home", ".home.arpa", ".internal", ".localdomain"}) if (host == name + end) return true;
    return false;
}

/// Why a request is refused before looking at who sent it, or empty
std::string Web::why_not(const WebRequest &request) const {
    auto host = host_in(request.header("host"));
    if (!is_our_name(host)) return "Softkey doesn't answer to that name. Use its address, or add the name in Settings.";
    if (request.method == "GET") return "";
    // Another website can't add this header, and a browser says where a request came from
    auto origin = request.header("origin"), site = request.header("sec-fetch-site");
    if (request.header("x-softkey") != "1" || (!site.empty() && site != "same-origin") || (!origin.empty() && lower(origin) != "http://" + lower(request.header("host"))))
        return "That didn't come from Softkey's own page.";
    return "";
}

bool Web::is_in(const WebRequest &request) {
    std::string token;
    for (auto &part : split(request.header("cookie"), ';')) if (auto cookie = trim(part); starts_with(cookie, "softkey=")) token = cookie.substr(8);
    if (token.size() != 64) return false;
    auto hash = platform::sha256(token);
    int64_t now = platform::now_ms();
    std::lock_guard lock(lock_);
    std::erase_if(sessions_, [&](auto &session) { return now - session.used > 7 * DAY; });
    for (auto &session : sessions_) if (same_secret(session.hash, hash)) { session.used = now; return true; }
    return false;
}

WebReply Web::let_in() {
    auto token = hex(platform::random(32));
    {
        std::lock_guard lock(lock_);
        if (sessions_.size() >= MOST_SESSIONS) sessions_.erase(std::min_element(sessions_.begin(), sessions_.end(), [](auto &a, auto &b) { return a.used < b.used; }));
        sessions_.push_back({platform::sha256(token), platform::now_ms()});
    }
    auto reply = WebReply::json(Json::object());
    reply.headers.emplace_back("Set-Cookie", "softkey=" + token + "; Path=/; Max-Age=604800; HttpOnly; SameSite=Strict");
    return reply;
}

int Web::wait_for(const std::string &from) const {
    std::lock_guard lock(lock_);
    int64_t until = all_until_, now = platform::now_ms();
    for (auto &one : tries_) if (one.from == from) until = std::max(until, one.until);
    return until > now ? int((until - now + SECOND - 1) / SECOND) : 0;
}

/// Five goes, then a wait that doubles each time. Over thirty from anywhere, and everyone waits a little.
void Web::failed(const std::string &from) {
    std::lock_guard lock(lock_);
    int64_t now = platform::now_ms();
    auto mine = std::find_if(tries_.begin(), tries_.end(), [&](auto &one) { return one.from == from; });
    if (mine == tries_.end()) {
        if (tries_.size() >= 32) tries_.erase(tries_.begin());
        mine = tries_.insert(tries_.end(), {from, 0, 0});
    }
    if (++mine->failures >= 5) mine->until = now + (30 * SECOND << std::min(mine->failures - 5, 5));
    if (++all_failures_ > 30) all_until_ = now + 10 * SECOND;
}

void Web::set_password(const std::string &password) {
    // As many rounds as take about half a second here, so guessing is slow for someone who gets hold of the flash
    auto salt = platform::random(16);
    int64_t start = platform::now_ms();
    platform::pbkdf2(password, salt, 2000);
    int64_t took = std::max<int64_t>(platform::now_ms() - start, 1);
    int rounds = int(std::clamp<int64_t>(2000 * 500 / took, 10000, 600000));
    auto kept = Json::object({{"salt", hex(salt)}, {"rounds", rounds}, {"hash", hex(platform::pbkdf2(password, hex(salt), rounds))}});
    app_.call([&] { app_.config().set("password", kept); app_.save(); });
}

bool Web::is_password(const std::string &password) {
    Json kept;
    app_.call([&] { kept = app_.config()["password"]; });
    if (!kept.is(Json::Object) || password.size() > 200) return false;
    return same_secret(hex(platform::pbkdf2(password, kept["salt"].text(), int(kept["rounds"].number(10000)))), kept["hash"].text());
}

std::string Web::api_key(const WebRequest &request) {
    auto given = request.header("authorization");
    if (!starts_with(given, "Bearer sk_") || given.size() > 100) return "";
    auto hash = hex(platform::sha256(std::string_view(given).substr(7)));
    std::string id;
    app_.call([&] { for (auto &key : app_.config()["apiKeys"].items()) if (same_secret(key["hash"].text(), hash)) id = key["id"].text(); });
    return id;
}

// Every request comes through here

WebReply Web::handle(const WebRequest &request) {
    auto reply = answer(request);
    auto add = [&](const char *name, const char *value) { reply.headers.emplace_back(name, value); };
    if (starts_with(reply.type, "text/html"))
        add("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; font-src 'self'; img-src 'self' data:; form-action 'none'; base-uri 'none'; frame-ancestors 'none'");
    if (starts_with(request.path, "/api/")) add("Cache-Control", "no-store");
    add("X-Content-Type-Options", "nosniff");
    add("X-Frame-Options", "DENY");
    add("Referrer-Policy", "no-referrer");
    return reply;
}

WebReply Web::answer(const WebRequest &request) {
    auto &path = request.path;
    if (!starts_with(path, "/api/")) {
        if (request.over_hotspot && !is_ip(host_in(request.header("host")))) {
            // A phone joining a hotspot looks for some website it knows. Sending it here makes it offer this page.
            WebReply reply{302, "text/plain", "", {{"Location", std::string("http://") + Network::HOTSPOT_ADDRESS + "/"}}};
            return reply;
        }
        if (auto why = why_not(request); !why.empty()) return {403, "text/plain; charset=utf-8", why, {}};
        if (request.method != "GET") return {405, "text/plain", "", {}};
        for (auto &file : files_) {
            if (path != file.path) continue;
            auto tag = "\"" + app_.version() + "\"";
            WebReply reply{200, file.type, "", {{"ETag", tag}, {"Cache-Control", ends_with(path, ".woff2") ? "public, max-age=31536000, immutable" : "no-cache"}}};
            if (request.header("if-none-match") == tag) { reply.status = 304; return reply; }
            reply.headers.emplace_back("Content-Encoding", "gzip");
            reply.body = file.data;
            return reply;
        }
        return {404, "text/plain", "There is nothing here.", {}};
    }
    bool is_get = request.method == "GET", is_post = request.method == "POST";
    if (!is_get && !is_post) return WebReply::problem("Use GET or POST.", 405);
    if (request.body.size() > LONGEST_BODY) return WebReply::problem("That is too big.", 413);

    Json body;
    bool is_zip = path == "/api/plugin/look" && request.header("content-type") == "application/zip";
    if (is_post && !is_zip && !request.body.empty()) {
        auto json = Json::parse(request.body);
        if (!json) return WebReply::problem("That isn't JSON.");
        body = std::move(*json);
    }

    // Other systems, with a key of their own, which only works for these
    if (starts_with(path, "/api/v1/")) {
        auto id = api_key(request);
        if (id.empty()) return WebReply::problem("That needs an API key.", 401);
        return outside(request, id, body);
    }

    if (auto why = why_not(request); !why.empty()) return WebReply::problem(why, 403);
    if (path == "/api/state" && is_get) return state(request);
    if (path == "/api/login" && is_post) return sign_in(request, body);
    if (starts_with(path, "/api/setup") && is_post) return first_time(request, body);
    bool is_wifi = starts_with(path, "/api/wifi");
    if (!is_in(request) && !(is_wifi && request.over_hotspot)) return WebReply::problem("Sign in first.", 401);

    if (is_wifi) return wifi(is_get ? "" : path.substr(9), body);
    if (is_get) {
        if (path == "/api/all") return everything();
        if (path == "/api/screen") return screen(request, false);
        if (path == "/api/history") {
            std::string readings;
            app_.call([&] { readings = app_.history().readings(parameter(request.query, "range"), platform::now_ms()); });
            if (readings.empty()) return WebReply::problem("Ask for live, hour or day.");
            return {200, "application/json", readings, {}};
        }
        if (path == "/api/activity") {
            Json events;
            app_.call([&] { events = app_.history().events(platform::now_ms()); });
            return WebReply::json(Json::object({{"events", events}, {"up", double(platform::now_ms() / 1000)}, {"most", History::MOST_EVENTS}}));
        }
        if (path == "/api/zones") return {200, "text/plain", zone_names(), {}};
        if (path == "/api/plugin/found") return pending();
        if (path == "/api/update/state") return WebReply::json(app_.updater().state());
        if (path == "/api/plugin/picture") {
            auto bitmap = std::make_unique<Bitmap>();
            bool found = false;
            app_.call([&] {
                auto plugin = app_.plugin(parameter(request.query, "id"));
                auto page = plugin ? plugin->pages.find(parameter(request.query, "page")) : decltype(plugin->pages.end())();
                if (!plugin) return;
                if (page == plugin->pages.end()) {      // nothing yet, but there will be next time
                    if (plugin->script && plugin->manifest.page(parameter(request.query, "page"))) plugin->script->refresh(parameter(request.query, "page"), app_.config()["hours"].text("24"));
                    return;
                }
                std::vector<std::string> keys = {"Back"};
                for (auto &key : page->second["keys"].items()) if (keys.size() < 4) keys.push_back(line_of(key));
                draw(*bitmap, page->second, keys);
                found = true;
            });
            if (!found) return {204, "application/octet-stream", "", {}};
            return {200, "application/octet-stream", std::string(bitmap->bytes.begin(), bitmap->bytes.end()), {}};
        }
        return WebReply::problem("There is nothing here.", 404);
    }
    if (path == "/api/key") {
        if (key_code(body["key"].text()) < 0) return WebReply::problem("There is no key called that.");
        app_.call([&] { app_.press(body["key"].text(), true); });
        return WebReply::json(Json::object());
    }
    if (path == "/api/keys") {
        std::string why;
        app_.call([&] {
            for (auto &[slot, page] : body.pairs()) if (!app_.set_key(slot, page.text())) why = "There is no key called " + slot + ".";
            app_.save();
        });
        return why.empty() ? WebReply::json(Json::object()) : WebReply::problem(why);
    }
    if (path == "/api/settings") return settings(body);
    if (path == "/api/plugin/look") return look_at(request, body);
    if (starts_with(path, "/api/plugin/")) return plugin(path.substr(12), body);
    if (starts_with(path, "/api/apikey/")) return api_keys(path.substr(12), body);
    if (path == "/api/password") {
        if (int wait = wait_for(request.from)) return WebReply::problem("Too many tries. Wait " + std::to_string(wait) + " seconds.", 429);
        if (!is_password(body["old"].text())) { failed(request.from); return WebReply::problem("That isn't the present password.", 403); }
        if (body["new"].text().size() < SHORTEST_PASSWORD || body["new"].text().size() > 200) return WebReply::problem("Use at least 8 letters or numbers.");
        set_password(body["new"].text());
        { std::lock_guard lock(lock_); sessions_.clear(); }     // everywhere else has to sign in again
        return let_in();
    }
    if (path == "/api/logout") {
        std::lock_guard lock(lock_);
        std::string cookie = request.header("cookie");
        std::erase_if(sessions_, [&](auto &session) { size_t at = cookie.find("softkey="); return at != cookie.npos && same_secret(session.hash, platform::sha256(cookie.substr(at + 8, 64))); });
        auto reply = WebReply::json(Json::object());
        reply.headers.emplace_back("Set-Cookie", "softkey=; Path=/; Max-Age=0; HttpOnly; SameSite=Strict");
        return reply;
    }
    if (path == "/api/update/check" || path == "/api/update/install") {
        app_.call([&] { if (path == "/api/update/check") app_.updater().check(false); else app_.updater().install(); });
        return WebReply::json(app_.updater().state());
    }
    if (path == "/api/restart") {
        app_.post([this] { app_.machine().restart(); });
        return WebReply::json(Json::object());
    }
    return WebReply::problem("There is nothing here.", 404);
}

bool Web::may_update(const WebRequest &request, WebReply &reply) {
    if (auto why = why_not(request); !why.empty()) reply = WebReply::problem(why, 403);
    else if (!is_in(request)) reply = WebReply::problem("Sign in first.", 401);
    else return true;
    return false;
}

// Coming in

WebReply Web::state(const WebRequest &request) {
    Json out;
    app_.call([&] {
        out = Json::object({{"name", app_.name()}, {"needsPassword", app_.config()["password"].is(Json::Null)}, {"overHotspot", request.over_hotspot},
                            {"pad", app_.pad_connected()}, {"version", app_.version()}});
    });
    out.set("in", is_in(request));
    return WebReply::json(out);
}

WebReply Web::sign_in(const WebRequest &request, const Json &body) {
    if (int wait = wait_for(request.from)) return WebReply::problem("Too many tries. Wait " + std::to_string(wait) + " seconds.", 429);
    if (!is_password(body["password"].text())) {
        failed(request.from);
        return WebReply::problem("That isn't the password.", 403);
    }
    {
        std::lock_guard lock(lock_);
        std::erase_if(tries_, [&](auto &one) { return one.from == request.from; });
        all_failures_ = 0;
    }
    return let_in();
}

/// The first visit. Reading the code off the dial pad shows that you are the one who has it.
WebReply Web::first_time(const WebRequest &request, const Json &body) {
    bool needed;
    std::string code;
    app_.call([&] { needed = app_.config()["password"].is(Json::Null); code = app_.code(); });
    if (!needed) return WebReply::problem("There is a password already.", 403);
    if (request.path == "/api/setup/code") {
        if (int wait = wait_for(request.from)) return WebReply::problem("Too many tries. Wait " + std::to_string(wait) + " seconds.", 429);
        if (code.empty()) {
            while (code.size() < 6) if (unsigned char byte = platform::random(1)[0]; byte < 250) code += char('0' + byte % 10);
            { std::lock_guard lock(lock_); code_failures_ = 0; }
            app_.call([&] { app_.show_code(code); });
        }
        return WebReply::json(Json::object());
    }
    if (request.path != "/api/setup") return WebReply::problem("There is nothing here.", 404);
    if (int wait = wait_for(request.from)) return WebReply::problem("Too many tries. Wait " + std::to_string(wait) + " seconds.", 429);
    if (code.empty()) return WebReply::problem("The code isn't on the screen any more. Show a new one.", 410);
    if (!same_secret(body["code"].text(), code)) {
        failed(request.from);
        std::lock_guard lock(lock_);
        if (++code_failures_ >= 5) app_.post([this] { app_.show_code(""); });
        return WebReply::problem("That isn't the code on the screen.", 403);
    }
    auto &password = body["password"].text();
    if (password.size() < SHORTEST_PASSWORD || password.size() > 200) return WebReply::problem("Use at least 8 letters or numbers.");
    set_password(password);
    app_.call([&] {
        app_.show_code("");
        if (!app_.config().has("zone") && !zone_rule(body["zone"].text()).empty()) {
            app_.config().set("zone", body["zone"]);
            app_.save();
            for (auto &plugin : app_.plugins()) if (plugin->script) app_.restart(*plugin);
        }
    });
    return let_in();
}

// Looking

WebReply Web::everything() {
    Json out;
    app_.call([&] {
        auto &config = app_.config();
        auto plugins = Json::list(), keys = Json::object(), api = Json::list();
        for (auto &slot : App::SLOTS) keys.set(slot, "");
        for (auto &plugin : app_.plugins()) {
            auto &m = plugin->manifest;
            auto one = about(m);
            auto values = app_.settings_of(*plugin);
            auto pages = Json::list(), settings = Json::list(), messages = Json::list();
            for (auto &page : m.pages) {
                auto slot = app_.slot_of(m.id + "/" + page.id);
                pages.add(Json::object({{"id", page.id}, {"name", page.name}, {"slot", slot}}));
            }
            for (auto &s : m.settings) {
                auto setting = Json::object({{"key", s.key}, {"label", s.label}, {"kind", s.kind}, {"hint", s.hint}, {"options", list_of(s.options)}});
                if (s.kind == "secret") setting.set("isSet", !values[s.key].empty()); else setting.set("value", values[s.key]);
                settings.add(setting);
            }
            for (auto &message : plugin->messages) messages.add(message);
            auto &allowed = config["plugins"][m.id]["everywhere"];
            one.set("on", app_.is_on(*plugin)).set("running", plugin->script != nullptr).set("problem", plugin->problem).set("alert", clean_utf8(plugin->alert)).set("builtIn", plugin->is_built_in)
                .set("basic", plugin->is_basic).set("source", plugin->source).set("pages", pages).set("settings", settings).set("messages", messages)
                .set("everywhereOn", !allowed.is(Json::Bool) || allowed.flag()).set("reaches", list_of(m.places(values)))
                .set("memory", plugin->script ? double(plugin->script->memory()) : 0);
            plugins.add(one);
        }
        for (auto &slot : App::SLOTS) for (auto &plugin : app_.plugins()) for (auto &page : plugin->manifest.pages)
            if (auto name = plugin->manifest.id + "/" + page.id; app_.slot_of(name) == slot) keys.set(slot, name);
        for (auto &key : config["apiKeys"].items()) api.add(Json::object({{"id", key["id"]}, {"name", key["name"]}}));
        out = Json::object({{"name", app_.name()}, {"version", app_.version()}, {"plugins", plugins}, {"keys", keys}, {"apiKeys", api}, {"about", app_.machine().about()},
                            {"pad", app_.pad_connected()}, {"padRemark", app_.pad_remark()}, {"clock", app_.clock_text()}});
        if (auto degrees = app_.machine().temperature()) out.set("degrees", *degrees);
        if (auto signal = app_.machine().signal(); signal && app_.network().kind() == Network::Wireless) out.set("signal", WifiPlace{"", *signal, false, ""}.strength());
        out.set("settings", Json::object({{"zone", config["zone"].text("Etc/UTC")}, {"timeServer", config["timeServer"].text("pool.ntp.org")}, {"hours", config["hours"].text("24")},
                                          {"contrast", config["contrast"].number(15)}, {"dimAfter", config["dimAfter"].number(15)}, {"usb", config["usb"].text("1cbe:0009")},
                                          {"webName", config["webName"].text()}, {"dailyCheck", config["dailyCheck"].flag()}, {"hostName", host_name(app_.name())}}));
    });
    out.set("network", *Json::parse(wifi("", {}).body));
    return WebReply::json(out);
}

WebReply Web::screen(const WebRequest &request, bool as_file) {
    auto frame = std::make_unique<App::Frame>();
    uint32_t since = as_file ? 0 : uint32_t(strtoul(parameter(request.query, "since").c_str(), nullptr, 10));
    if (!app_.frame(*frame, since, 0)) return {204, "application/octet-stream", "", {}};
    if (frame->secret) draw(frame->bitmap, Json::object({{"title", "Look at the dial pad"}, {"big", "Private"}, {"lines", Json::list({"It is showing something meant only", "for whoever is in front of it."})}}));
    std::string body(frame->bitmap.bytes.begin(), frame->bitmap.bytes.end());
    if (as_file) return {200, "image/x-portable-bitmap", "P4\n396 162\n" + body, {{"X-Lit", frame->lit ? "1" : "0"}}};
    return {200, "application/octet-stream", body, {{"X-Frame", std::to_string(frame->number)}, {"X-Lit", frame->lit ? "1" : "0"}}};
}

// Plugins

WebReply Web::plugin(const std::string &what, const Json &body) {
    std::string why;
    if (what == "add") {
        std::unique_ptr<Package> package;
        std::string source;
        {
            std::lock_guard lock(*pending_lock_);
            if (!pending_->package || !same_secret(pending_->token, body["token"].text())) return WebReply::problem("That was a while ago. Choose the plugin again.", 410);
            package = std::move(pending_->package);
            source = pending_->source;
        }
        bool done;
        app_.call([&] { done = app_.install(*package, source, why); });
        return done ? WebReply::json(Json::object({{"id", package->manifest.id}})) : WebReply::problem(why);
    }
    app_.call([&] {
        auto plugin = app_.plugin(body["id"].text());
        if (!plugin) { why = "There is no plugin called that."; return; }
        if (what == "switch") {
            bool on = body["on"].flag();
            auto &all = app_.plugins();
            if (on && !app_.is_on(*plugin) && std::count_if(all.begin(), all.end(), [&](auto &one) { return app_.is_on(*one); }) >= App::MOST_ON)
                why = "Eight can be on at once. Turn another off first.";
            else app_.turn(*plugin, on);
        } else if (what == "restart") {
            app_.restart(*plugin);
        } else if (what == "remove") {
            if (plugin->is_built_in) why = "It comes with Softkey, so it can only be turned off.";
            else app_.remove(plugin->manifest.id);
        } else if (what == "settings") {
            auto &mine = app_.chosen(*plugin);
            Json values = mine["settings"].is(Json::Object) ? mine["settings"] : Json::object();
            for (auto &[key, value] : body["values"].pairs()) {
                auto setting = plugin->manifest.setting(key);
                if (!setting || !value.is(Json::Text)) { why = "It has no setting called that."; return; }
                auto &text = value.text();
                if (text.size() > 8000) { why = setting->label + " is too long."; return; }
                if (setting->kind == "choice" && std::find(setting->options.begin(), setting->options.end(), text) == setting->options.end()) { why = "Choose one of the options for " + setting->label + "."; return; }
                values.set(key, clean_utf8(text));
            }
            mine.set("settings", values);
            if (body["everywhere"].is(Json::Bool)) mine.set("everywhere", body["everywhere"]);
            app_.save();
            app_.restart(*plugin);
        } else {
            why = "There is nothing here.";
        }
    });
    return why.empty() ? WebReply::json(Json::object()) : WebReply::problem(why);
}

/// See what a plugin is, before adding it
WebReply Web::look_at(const WebRequest &request, const Json &body) {
    auto token = hex(platform::random(16));
    {
        std::lock_guard lock(*pending_lock_);
        *pending_ = {token, "", "", nullptr, true, platform::now_ms() + 600 * SECOND};
    }
    if (auto &link = body["link"].text(); !link.empty()) {
        app_.workers().add([this, link = trim(link), token] { look_at_link(link, token); });
        return WebReply::json(Json::object());
    }
    std::string problem;
    std::optional<Files> files;
    if (body.is(Json::Null)) {
        files = unzip(request.body, problem);
    } else {
        files.emplace();
        for (auto &[path, data] : body["files"].pairs()) if (!from_base64(data.text(), (*files)[path])) { files.reset(); problem = "That folder could not be read."; break; }
    }
    auto package = files ? unpack(*files, problem) : std::nullopt;
    {
        std::lock_guard lock(*pending_lock_);
        pending_->looking = false;
        pending_->problem = problem;
        pending_->source = body.is(Json::Null) ? "A .zip file" : "A folder";
        if (package) pending_->package = std::make_unique<Package>(std::move(*package));
    }
    return pending();
}

/// Runs on a worker
void Web::look_at_link(std::string link, std::string token) {
    std::string problem, source;
    std::optional<Files> files;
    auto only_https = [](const WebAddress &address) { return address.secure ? "" : "Only https links can be used, so nobody can change the plugin on its way."; };
    auto get = [&](const std::string &url, size_t longest, std::string &out, std::string *ended_at = nullptr) {
        platform::HttpRequest request;
        request.url = url;
        request.timeout_ms = 30000;
        request.headers = {{"User-Agent", "Softkey"}};
        auto reply = fetch(request, longest, only_https, ended_at);
        if (!reply.error.empty()) problem = reply.error;
        else if (reply.status == 404) problem = "Nothing was found at that link. A private one can't be used.";
        else if (reply.status != 200) problem = "The website replied with error " + std::to_string(reply.status) + ".";
        out = std::move(reply.body);
        return problem.empty();
    };
    auto address = WebAddress::parse(link);
    if (!address) {
        problem = "That isn't a link.";
    } else if (auto why = only_https(*address); why[0]) {
        problem = why;
    } else if (auto path = address->path.substr(0, address->path.find('?')); ends_with(lower(path), ".zip")) {
        std::string data, end;
        if (get(address->text(), LONGEST_BODY, data, &end)) files = unzip(data, problem);
        source = "https://" + address->host + path;             // without anything after a ?, which may be a key
        if (auto last = WebAddress::parse(end); last && last->host != address->host) source += ", which sent it from " + last->host;
    } else if (address->host == "github.com" || address->host == "www.github.com") {
        // https://github.com/owner/repository/tree/version/folder. The two files that matter can be had directly.
        auto parts = split(trim(path), '/');
        while (!parts.empty() && parts.back().empty()) parts.pop_back();
        bool fine = parts.size() == 3 || (parts.size() >= 5 && parts[3] == "tree");
        for (auto &part : parts) if (part == ".." || part == ".") fine = false;
        if (!fine) {
            problem = "That GitHub link doesn't go to a folder. Open the plugin's folder on GitHub and copy its address.";
        } else {
            auto place = "https://raw.githubusercontent.com/" + parts[1] + "/" + parts[2] + "/" + (parts.size() > 4 ? parts[4] : "HEAD") + "/";
            for (size_t i = 5; i < parts.size(); i++) place += parts[i] + "/";
            std::string manifest, script;
            source = "https://github.com" + path;
            if (get(place + "plugin.json", 32 * 1024, manifest)) {
                if (auto read = Manifest::read(manifest, problem); read && get(place + read->script, LONGEST_SCRIPT, script))
                    files = Files{{"plugin.json", manifest}, {read->script, script}};
            } else if (starts_with(problem, "Nothing")) {
                problem = "There is no plugin.json in that folder. Link to the plugin's own folder.";
            }
        }
    } else {
        problem = "Use a link to a .zip file, or to a folder on GitHub.";
    }
    auto package = files ? unpack(*files, problem) : std::nullopt;
    std::lock_guard lock(*pending_lock_);
    if (pending_->token != token) return;       // something else has been chosen since
    pending_->looking = false;
    pending_->problem = problem;
    pending_->source = source;
    if (package) pending_->package = std::make_unique<Package>(std::move(*package));
}

WebReply Web::pending() {
    Json out;
    std::string id;
    {
        std::lock_guard lock(*pending_lock_);
        if (platform::now_ms() > pending_->until) *pending_ = {};
        if (pending_->looking) return WebReply::json(Json::object({{"looking", true}}));
        if (!pending_->package) return WebReply::problem(pending_->problem.empty() ? "Choose a plugin first." : pending_->problem);
        auto &m = pending_->package->manifest;
        id = m.id;
        out = about(m).set("token", pending_->token).set("source", pending_->source);
    }
    app_.call([&] { if (auto old = app_.plugin(id)) out.set("replaces", old->manifest.version.empty() ? "the one you have" : "version " + old->manifest.version); });
    return WebReply::json(out);
}

// Settings

WebReply Web::settings(const Json &body) {
    std::string why;
    app_.call([&] {
        Json fresh = app_.config();
        auto has = [&](const char *name) { return body.has(name); };
        auto number = [&](const char *name, int low, int high, const char *label) {
            if (!has(name)) return;
            double value = body[name].number(-1);
            if (value != int(value) || value < low || value > high) why = std::string(label) + " should be from " + std::to_string(low) + " to " + std::to_string(high) + ".";
            else fresh.set(name, value);
        };
        if (has("name")) { auto name = clean_utf8(line_of(body["name"]), 30); if (name.empty()) why = "It needs a name."; else fresh.set("name", name); }
        if (has("zone")) { if (zone_rule(body["zone"].text()).empty()) why = "Choose a time zone from the list."; else fresh.set("zone", body["zone"]); }
        if (has("timeServer")) { auto host = host_in(body["timeServer"].text()); if (host.empty()) why = "The time server should be a name or an address."; else fresh.set("timeServer", host); }
        if (has("webName")) { auto text = trim(body["webName"].text()), host = host_in(text); if (!text.empty() && host.empty()) why = "The other name should be like softkey.example.com."; else fresh.set("webName", host); }
        if (has("dailyCheck")) fresh.set("dailyCheck", body["dailyCheck"].flag());
        if (has("hours")) { auto &hours = body["hours"].text(); if (hours != "12" && hours != "24") why = "The clock is 12 or 24 hours."; else fresh.set("hours", hours); }
        number("contrast", 1, 30, "Contrast");
        number("dimAfter", 0, 10000, "The minutes before it goes dark");
        if (has("usb")) {
            auto usb = lower(trim(body["usb"].text()));
            if (usb.size() != 9 || usb[4] != ':' || usb.find_first_not_of("0123456789abcdef:") != usb.npos || std::count(usb.begin(), usb.end(), ':') != 1) why = "A USB ID looks like 1cbe:0009.";
            // What a dial pad calls itself while waiting for new firmware, which is never this program's business
            else if (usb == "1cbe:00ff") why = "That one is waiting for new firmware, which Softkey never touches. Unplug it and plug it back in.";
            else fresh.set("usb", usb);
        }
        if (!why.empty()) return;
        bool new_zone = fresh["zone"] != app_.config()["zone"];
        app_.config() = fresh;
        app_.save();
        app_.apply_settings();
        if (new_zone) for (auto &plugin : app_.plugins()) if (plugin->script) app_.restart(*plugin);
    });
    return why.empty() ? WebReply::json(Json::object()) : WebReply::problem(why);
}

WebReply Web::wifi(const std::string &what, const Json &body) {
    Json out = Json::object();
    std::string why;
    app_.call([&] {
        auto &network = app_.network();
        int64_t now = platform::now_ms();
        if (what == "/join") {
            auto &name = body["name"].text(), &password = body["password"].text();
            if (name.empty() || name.size() > 32) why = "Choose a network.";
            else if (!password.empty() && (password.size() < 8 || password.size() > 63)) why = "A Wi-Fi password has 8 to 63 letters.";
            else network.try_wifi({name, password}, now);
        } else if (what == "/look") {
            network.look(now);
        } else if (what == "/forget") {
            network.forget(now);
        } else if (!what.empty()) {
            why = "There is nothing here.";
        }
        auto places = Json::list();
        for (auto &place : network.places()) places.add(Json::object({{"name", place.name}, {"strength", place.strength()}, {"locked", place.locked}, {"cannot", place.cannot}}));
        auto kind = network.kind();
        out = Json::object({{"hasWifi", app_.machine().has_wifi()}, {"hasWired", app_.machine().has_wired()}, {"kind", kind == Network::Wired ? "wired" : kind == Network::Wireless ? "wifi" : "none"},
                            {"address", network.address()}, {"wifi", network.wifi_name()}, {"trying", network.is_trying()}, {"problem", network.trial_problem()},
                            {"scanning", network.is_scanning()}, {"places", places}, {"hotspot", network.is_hotspot()}});
    });
    return why.empty() ? WebReply::json(out) : WebReply::problem(why);
}

// Other systems

WebReply Web::api_keys(const std::string &what, const Json &body) {
    std::string why;
    Json out = Json::object();
    app_.call([&] {
        Json keys = app_.config()["apiKeys"].is(Json::List) ? app_.config()["apiKeys"] : Json::list();
        if (what == "make") {
            auto name = clean_utf8(line_of(body["name"]), 40);
            if (name.empty()) { why = "Say what it is for."; return; }
            if (keys.items().size() >= 10) { why = "There are ten already. Remove one first."; return; }
            auto key = "sk_" + hex(platform::random(24));
            keys.add(Json::object({{"id", hex(platform::random(4))}, {"name", name}, {"hash", hex(platform::sha256(key))}}));
            out.set("key", key);        // the only time it is ever shown
        } else if (what == "remove") {
            auto left = Json::list();
            for (auto &key : keys.items()) if (key["id"] != body["id"]) left.add(key); else app_.api_alert(key["name"].text(), "", 0);
            keys = left;
        } else { why = "There is nothing here."; return; }
        app_.config().set("apiKeys", keys);
        app_.save();
    });
    return why.empty() ? WebReply::json(out) : WebReply::problem(why);
}

WebReply Web::outside(const WebRequest &request, const std::string &id, const Json &body) {
    auto what = request.path.substr(8);
    bool is_post = request.method == "POST";
    if (what == "screen" && !is_post) return screen(request, true);
    if (what == "key" && is_post) {
        if (key_code(body["key"].text()) < 0) return WebReply::problem("There is no key called that. Try soft1, 5 or ok.");
        app_.call([&] { app_.press(body["key"].text(), true); });
        return WebReply::json(Json::object());
    }
    if (what == "alert" && is_post) {
        app_.call([&] {
            std::string name;
            for (auto &key : app_.config()["apiKeys"].items()) if (key["id"].text() == id) name = key["name"].text();
            app_.api_alert(name, clean_utf8(line_of(body["text"]), 100), int(std::clamp(body["seconds"].number(), 0.0, 86400.0)));
        });
        return WebReply::json(Json::object());
    }
    return WebReply::problem("There is nothing here.", 404);
}

}  // namespace softkey
