#include "app.h"

#include <dirent.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstdio>

#include "platform.h"
#include "text.h"
#include "zones.h"

namespace softkey {
namespace {

std::string ago(int64_t seconds) {
    auto [n, unit] = seconds < 3600 ? std::pair(seconds / 60, "minute") : seconds < 172800 ? std::pair(seconds / 3600, "hour") : std::pair(seconds / 86400, "day");
    return std::to_string(n) + " " + unit + (n == 1 ? " ago" : "s ago");
}

constexpr int64_t SECOND = 1000;
constexpr int64_t RESTART_AFTER = 60 * SECOND;      // before a stopped plugin is tried again. Doubles each time, up to an hour.
constexpr int64_t ANSWER_WITHIN = 2500;             // for an alert to count as the answer to a key from any page
constexpr int64_t ANSWER_FOR = 3 * SECOND;
constexpr int64_t CODE_FOR = 600 * SECOND;
constexpr int64_t KEEP_AFTER = 10 * SECOND;         // so a plugin that keeps changing its store doesn't wear out the flash

const std::pair<const char *, const char *> USUAL_KEYS[] = {
    {"soft1", "clock/clock"}, {"soft2", "clock/timer"}, {"soft3", "clock/stopwatch"}, {"1", "clock/world"}};

bool is_digit(const std::string &key) { return key.size() == 1 && key[0] >= '0' && key[0] <= '9'; }

}  // namespace

const std::vector<std::string> App::SLOTS = {"soft1", "soft2", "soft3", "1", "2", "3", "4", "5", "6", "7", "8", "9"};

std::optional<std::string> read_file(const std::string &path) {
    FILE *file = fopen(path.c_str(), "rb");
    if (!file) return std::nullopt;
    std::string out;
    char part[1024];
    for (size_t n; (n = fread(part, 1, sizeof part, file)) > 0;) out.append(part, n);
    fclose(file);
    return out;
}

bool write_file(const std::string &path, std::string_view data) {
    auto fresh = path + ".new";
    FILE *file = fopen(fresh.c_str(), "wb");
    if (!file) return false;
    bool fine = fwrite(data.data(), 1, data.size(), file) == data.size();
    fine = fflush(file) == 0 && fine;
    fine = fsync(fileno(file)) == 0 && fine;
    fine = fclose(file) == 0 && fine;
    if (fine && rename(fresh.c_str(), path.c_str()) == 0) return true;
    unlink(fresh.c_str());
    return false;
}

App::App(std::string folder, std::vector<BuiltIn> built_ins, Machine &machine, std::string version, int crashes)
    : folder_(std::move(folder)), version_(std::move(version)), built_ins_(std::move(built_ins)), machine_(machine),
      network_(machine, "Softkey-" + machine.id(), [this](const Network::Wifi &wifi) {
          config_.set("wifi", Json::object({{"name", wifi.name}, {"password", wifi.password}}));
          save();
      }), crashes_(crashes) {
    for (auto part : {"", "/plugins", "/store"}) mkdir((folder_ + part).c_str(), 0700);
    if (auto text = read_file(folder_ + "/settings.json")) {
        if (auto json = Json::parse(*text); json && json->is(Json::Object)) config_ = std::move(*json);
        else machine_.log("The settings could not be read, so starting afresh");
    }
    last_use_ = platform::now_ms();
    load_plugins();
}

// Running

void App::run() {
    auto [state, why] = machine_.why_started();
    history_.event(platform::now_ms(), History::Starts, state, why);
    note_version();
    apply_settings();
    network_.start({config_["wifi"]["name"].text(), config_["wifi"]["password"].text()}, platform::now_ms());
    for (auto &plugin : plugins_) {
        if (!is_on(*plugin)) continue;
        if (crashes_ >= 3 && !plugin->is_basic) {
            plugin->problem = "Not started, as Softkey kept crashing. Restart it to try again.";
            history_.event(platform::now_ms(), History::Plugins, History::Failed, plugin->problem, plugin->manifest.name);
        }
        else start(*plugin);
    }
    show();
    int64_t next_tick = platform::now_ms();
    while (!stopping_) {
        {
            std::unique_lock lock(lock_);
            int64_t until = std::min(next_tick, wifi_ ? wifi_->next() : INT64_MAX);
            wake_.wait_for(lock, std::chrono::milliseconds(std::max<int64_t>(until - platform::now_ms(), 0)), [&] { return !events_.empty(); });
            // Take everything that is waiting before drawing once
            while (!events_.empty()) {
                auto work = std::move(events_.front());
                events_.pop_front();
                lock.unlock();
                work();
                lock.lock();
            }
        }
        int64_t now = platform::now_ms();
        if (now >= next_tick) {
            tick();
            // Just after the second changes, so a clock doesn't lag behind
            next_tick = std::max(next_tick + SECOND, now + SECOND / 2);
        }
        if (wifi_) wifi_->tick(platform::now_ms());
        if (wifi_ && wifi_->is_finished()) { wifi_.reset(); go({}); }
        show();
    }
    for (auto &plugin : plugins_) halt(*plugin);
}

void App::post(std::function<void()> work) {
    { std::lock_guard lock(lock_); events_.push_back(std::move(work)); }
    wake_.notify_one();
}

void App::call(const std::function<void()> &work) {
    struct Done { std::mutex lock; std::condition_variable wake; bool done = false; };
    auto done = std::make_shared<Done>();
    post([&work, done] {
        work();
        std::lock_guard lock(done->lock);
        done->done = true;
        done->wake.notify_one();
    });
    std::unique_lock lock(done->lock);
    done->wake.wait(lock, [&] { return done->done; });
}

void App::tick() {
    int64_t now = platform::now_ms();
    if (on_tick) on_tick();
    network_.tick(now);
    watch_network(now);
    updater_.tick(now);
    // Once each time there is no way on, and only if nobody is doing something else
    if (network_.kind() != Network::Offline) offered_wifi_ = false;
    else if (!wifi_ && !offered_wifi_ && route_.kind == Route::Home && code_.empty() && network_.needs_setting_up(now)) {
        offered_wifi_ = true;
        wifi_ = std::make_unique<WifiSetup>(network_, true, now);
    }
    check_question();
    if (code_until_ && now >= code_until_) show_code("");
    std::erase_if(api_alerts_, [&](auto &one) { return one.second.second && now >= one.second.second; });
    for (auto &plugin : plugins_) {
        if (plugin->retry_at && now >= plugin->retry_at) {
            start(*plugin);
            history_.event(now, History::Plugins, History::Plain, "Started again", plugin->manifest.name);
        }
        if (plugin->store_at && now >= plugin->store_at) save_store(*plugin);
        if (plugin->script && plugin->failures && now - plugin->started_at > 600 * SECOND) plugin->failures = 0;
    }
    if (route_.kind == Route::Page) {
        auto showing = plugin(route_.plugin);
        auto page = showing ? showing->manifest.page(route_.page) : nullptr;
        if (page && page->refresh && now - refreshed_ >= page->refresh * SECOND - 200) refresh();
    }
    int64_t dim_after = int64_t(config_["dimAfter"].number(15)) * 60 * SECOND;
    if (dim_after && !is_dim_ && now - last_use_ > dim_after) is_dim_ = true;
}

void App::watch_network(int64_t now) {
    list_network_changes(now);
    auto kind = network_.kind();
    auto signal = kind == Network::Wireless ? machine_.signal() : std::nullopt;
    auto link = kind == Network::Wired ? History::Cable : kind == Network::Offline ? (lost_ != Network::Offline ? History::Lost : History::None) :
                signal && WifiPlace{"", *signal, false, ""}.strength() == 0 ? History::Weak : History::Good;
    history_.reading(now, machine_.temperature(), link);
}

/// Being offline for a moment is normal while someone changes the Wi-Fi, so that isn't called losing it
void App::list_network_changes(int64_t now) {
    auto kind = network_.kind();
    auto say = [&](History::State state, const char *text) { history_.event(now, History::Connection, state, text); };
    if (network_.is_trying()) return;
    if (std::exchange(had_tried_, network_.trials()) != network_.trials()) {
        if (network_.successes() != had_worked_) {
            say(History::Working, kind == Network::Wired ? "New Wi-Fi saved, for when the cable is out" : "Joined new Wi-Fi");
            was_on_ = kind;
            lost_ = Network::Offline;
        } else {
            if (!network_.trial_problem().empty()) say(History::Look, "The new Wi-Fi didn't work");
            settling_until_ = now + 30 * SECOND;       // it goes back to the one before
        }
        had_worked_ = network_.successes();
    }
    if (kind == was_on_ || (kind == Network::Offline && now < settling_until_)) return;
    if (kind == Network::Wired) say(History::Working, "Network cable connected");
    else if (kind == Network::Wireless) say(History::Working, lost_ == Network::Wireless ? "Joined Wi-Fi again" : was_on_ == Network::Wired ? "Network cable unplugged. Now on Wi-Fi" : "Joined Wi-Fi");
    else if (was_on_ == Network::Wired) say(History::Failed, "Network cable unplugged");
    else if (network_.wifi_name().empty()) say(History::Plain, "Wi-Fi forgotten");
    else say(History::Failed, "Lost Wi-Fi");
    lost_ = kind == Network::Offline && (was_on_ == Network::Wired || !network_.wifi_name().empty()) ? was_on_ : Network::Offline;
    was_on_ = kind;
}

/// Says so if this isn't the version that was here last time
void App::note_version() {
    auto before = config_["lastVersion"].text();
    if (before == version_) return;
    if (!before.empty()) {
        bool newer = is_newer(version_, before);
        history_.event(platform::now_ms(), History::Updates, newer ? History::Working : History::Look, (newer ? "Updated from " : "Went back from ") + before + " to " + version_);
    }
    config_.set("lastVersion", version_);
    save();
}

void App::pad_changed(bool connected, const std::string &remark) {
    post([=, this] {
        if (connected && !pad_) wake();
        pad_ = connected;
        pad_remark_ = remark;
    });
}

// Settings

void App::save() {
    if (!write_file(folder_ + "/settings.json", config_.write())) machine_.log("The settings could not be saved");
}

void App::apply_settings() {
    machine_.set_name(name());
    machine_.set_time_server(config_["timeServer"].text("pool.ntp.org"));
    unsigned vendor = 0x1cbe, product = 0x0009;
    sscanf(config_["usb"].text("1cbe:0009").c_str(), "%x:%x", &vendor, &product);
    machine_.set_usb_id(int(vendor), int(product));
}

// Plugins

void App::load_plugins() {
    for (auto &one : built_ins_) {
        auto plugin = std::make_unique<Plugin>();
        std::string problem;
        auto manifest = Manifest::read(one.manifest, problem);
        if (!manifest) { machine_.log("A built-in plugin is broken: " + problem); continue; }
        plugin->manifest = std::move(*manifest);
        plugin->code = one.script;
        plugin->is_built_in = true;
        plugin->is_basic = one.is_basic;
        plugins_.push_back(std::move(plugin));
    }
    auto place = folder_ + "/plugins";
    std::vector<std::string> names;
    if (DIR *dir = crashes_ < 6 ? opendir(place.c_str()) : nullptr) {
        while (dirent *item = readdir(dir)) if (item->d_name[0] != '.') names.push_back(item->d_name);
        closedir(dir);
    }
    std::sort(names.begin(), names.end());
    for (auto &name : names) {
        auto inside = place + "/" + name;
        auto text = read_file(inside + "/plugin.json");
        std::string problem = "plugin.json is missing";
        auto manifest = text ? Manifest::read(*text, problem) : std::nullopt;
        auto code = manifest ? read_file(inside + "/" + manifest->script) : std::nullopt;
        if (!code || manifest->id != name || plugin(name)) { machine_.log(name + " was left out: " + problem); continue; }
        auto plugin = std::make_unique<Plugin>();
        plugin->manifest = std::move(*manifest);
        plugin->code = std::move(*code);
        plugin->source = read_file(inside + "/source").value_or("");
        plugins_.push_back(std::move(plugin));
    }
    for (auto &plugin : plugins_) {
        auto text = read_file(folder_ + "/store/" + plugin->manifest.id + ".json");
        if (auto json = text ? Json::parse(*text) : std::nullopt; json && json->is(Json::Object)) plugin->store = std::move(*json);
    }
}

Plugin *App::plugin(const std::string &id) {
    for (auto &plugin : plugins_) if (plugin->manifest.id == id) return plugin.get();
    return nullptr;
}

Json &App::chosen(const Plugin &plugin) {
    if (!config_["plugins"].is(Json::Object)) config_.set("plugins", Json::object());
    auto &all = const_cast<Json &>(config_["plugins"]);
    if (!all[plugin.manifest.id].is(Json::Object)) all.set(plugin.manifest.id, Json::object());
    return const_cast<Json &>(all[plugin.manifest.id]);
}

bool App::is_on(const Plugin &plugin) const {
    auto &on = config_["plugins"][plugin.manifest.id]["on"];
    return on.is(Json::Bool) ? on.flag() : plugin.is_basic;
}

Settings App::settings_of(const Plugin &plugin) const {
    auto &mine = config_["plugins"][plugin.manifest.id]["settings"];
    Settings out;
    for (auto &setting : plugin.manifest.settings) out[setting.key] = mine.has(setting.key) ? mine[setting.key].text() : setting.initial;
    return out;
}

void App::start(Plugin &plugin) {
    halt(plugin);
    plugin.problem.clear();
    plugin.retry_at = 0;
    plugin.started_at = platform::now_ms();
    int number = ++plugin.run_number;
    auto id = plugin.manifest.id;
    Script::Start with{plugin.code, config_["zone"].text("Etc/UTC"), settings_of(plugin), {}, {}};
    for (auto &[key, value] : plugin.store.pairs()) with.store[key] = value.text();
    with.places = plugin.manifest.places(with.settings);
    plugin.script = Script::start(std::move(with), workers_, [this, id, number](Json message) {
        post([this, id, number, message = std::move(message)] { hear(id, number, message); });
    });
    if (route_.kind == Route::Page && route_.plugin == id) refresh();
}

void App::halt(Plugin &plugin) {
    if (plugin.script) plugin.script->stop();
    plugin.script = nullptr;
    plugin.pages.clear();
    plugin.alert.clear();
    plugin.retry_at = 0;
    if (plugin.store_at) save_store(plugin);
}

void App::restart(Plugin &plugin) {
    plugin.failures = 0;
    if (is_on(plugin)) start(plugin); else { halt(plugin); plugin.problem.clear(); }
}

void App::turn(Plugin &plugin, bool on) {
    chosen(plugin).set("on", on);
    if (on) {
        // Somewhere to open each page from, unless there is one
        for (auto &page : plugin.manifest.pages) {
            auto name = plugin.manifest.id + "/" + page.id;
            auto free = std::find_if(SLOTS.begin(), SLOTS.end(), [&](auto &slot) { return is_digit(slot) && !page_on(slot); });
            if (slot_of(name).empty() && free != SLOTS.end()) set_key(*free, name);
        }
    } else if (route_.kind == Route::Page && route_.plugin == plugin.manifest.id) {
        go({});
    }
    save();
    restart(plugin);
}

void App::save_store(Plugin &plugin) {
    plugin.store_at = 0;
    if (!write_file(folder_ + "/store/" + plugin.manifest.id + ".json", plugin.store.write())) machine_.log("What a plugin wanted to keep could not be saved");
}

bool App::install(const Package &package, const std::string &source, std::string &problem) {
    auto &id = package.manifest.id;
    auto old = plugin(id);
    if (old && old->is_built_in) { problem = "A plugin that comes with Softkey already uses that name."; return false; }
    if (!old && plugins_.size() >= 32) { problem = "There are 32 plugins already. Remove one first."; return false; }
    auto folder = folder_ + "/plugins/" + id;
    mkdir(folder.c_str(), 0700);
    if (!write_file(folder + "/" + package.manifest.script, package.script) || !write_file(folder + "/source", source) ||
        !write_file(folder + "/plugin.json", package.manifest_text)) {
        problem = "It could not be saved. There may not be enough room.";
        if (!old) remove(id);
        return false;
    }
    if (!old) old = plugins_.emplace_back(std::make_unique<Plugin>()).get();
    halt(*old);
    old->problem.clear();
    old->manifest = package.manifest;
    old->code = package.script;
    old->source = source;
    turn(*old, false);
    return true;
}

bool App::remove(std::string id) {
    auto found = plugin(id);
    if (found && found->is_built_in) return false;
    if (found) {
        turn(*found, false);
        std::erase_if(plugins_, [&](auto &plugin) { return plugin.get() == found; });
    }
    auto folder = folder_ + "/plugins/" + id;
    if (DIR *dir = opendir(folder.c_str())) {
        std::vector<std::string> names;
        while (dirent *item = readdir(dir)) if (item->d_name != std::string(".") && item->d_name != std::string("..")) names.push_back(item->d_name);
        closedir(dir);
        for (auto &name : names) unlink((folder + "/" + name).c_str());
        rmdir(folder.c_str());
    }
    unlink((folder_ + "/store/" + id + ".json").c_str());
    if (config_["plugins"].has(id)) const_cast<Json &>(config_["plugins"]).remove(id);
    for (auto &slot : SLOTS) if (starts_with(config_["keys"][slot].text(), id + "/")) set_key(slot, "");
    save();
    return found;
}

/// Something a plugin did
void App::hear(const std::string &id, int run_number, const Json &message) {
    auto from = plugin(id);
    if (!from || from->run_number != run_number || !from->script) return;
    int64_t now = platform::now_ms();
    auto &type = message["type"].text();
    auto say = [&](const std::string &text) {
        machine_.log(from->manifest.name + ": " + text);
        from->messages.push_back((local_time(platform::clock(), config_["zone"].text("Etc/UTC")) && platform::clock() ? clock_text() + "  " : "") + text);
        if (from->messages.size() > 20) from->messages.pop_front();
    };
    if (type == "page") {
        auto &page = message["page"].text();
        if (!from->manifest.page(page)) return say("There is no page called " + page);
        if (auto content = Json::parse(message["content"].text()); content && content->is(Json::Object)) from->pages[page] = std::move(*content);
    } else if (type == "alert") {
        auto text = line_of(message["text"]);
        if (answering_ == id && now < answer_until_ && !text.empty()) {
            flash_ = text;
            flash_until_ = now + ANSWER_FOR;
            return;
        }
        if (text.empty() && answering_ == id) flash_until_ = 0;
        if (!text.empty() && text != from->alert) {
            wake();
            history_.event(now, History::Alert, History::Look, clean_utf8(text), from->manifest.name);
        }
        from->alert = text;
    } else if (type == "home") {
        if (route_.kind == Route::Page && route_.plugin == id) go({});
    } else if (type == "log") {
        say(message["text"].text());
    } else if (type == "store") {
        from->store.set(message["key"].text(), message["value"]);
        if (!from->store_at) from->store_at = now + KEEP_AFTER;
    } else if (type == "ended") {
        auto why = message["text"].text("");
        if (why.empty()) why = "Finished by itself";
        say(why);
        halt(*from);
        from->problem = split(why, '\n')[0];
        history_.event(now, History::Plugins, History::Failed, (starts_with(from->problem, "Stopped") ? "" : "Stopped: ") + clean_utf8(from->problem), from->manifest.name);
        from->retry_at = now + std::min(RESTART_AFTER << std::min(from->failures++, 6), 3600 * SECOND);
    }
}

// Keys and pages

std::optional<App::Route> App::page_on(const std::string &slot) {
    std::string page = config_["keys"][slot].text();
    if (!config_["keys"].has(slot)) for (auto &[key, usual] : USUAL_KEYS) if (slot == key) page = usual;
    size_t slash = page.find('/');
    if (slash == page.npos) return std::nullopt;
    auto found = plugin(page.substr(0, slash));
    if (!found || !is_on(*found) || !found->manifest.page(page.substr(slash + 1))) return std::nullopt;
    return Route{Route::Page, page.substr(0, slash), page.substr(slash + 1)};
}

std::string App::name_on(const std::string &slot) {
    auto page = page_on(slot);
    return page ? plugin(page->plugin)->manifest.page(page->page)->name : "";
}

std::string App::slot_of(const std::string &page) {
    for (auto &slot : SLOTS) if (auto open = page_on(slot); open && open->plugin + "/" + open->page == page) return slot;
    return "";
}

bool App::set_key(const std::string &slot, const std::string &page) {
    if (std::find(SLOTS.begin(), SLOTS.end(), slot) == SLOTS.end()) return false;
    if (!config_["keys"].is(Json::Object)) {
        config_.set("keys", Json::object());
    }
    const_cast<Json &>(config_["keys"]).set(slot, page);
    return true;
}

bool App::has_everywhere(const Plugin &plugin, const std::string &key) const {
    auto &wants = plugin.manifest.everywhere;
    if (!plugin.script || std::find(wants.begin(), wants.end(), key) == wants.end()) return false;
    auto &allowed = config_["plugins"][plugin.manifest.id]["everywhere"];
    if (allowed.is(Json::Bool) && !allowed.flag()) return false;
    return plugin.manifest.everywhere_needs.empty() || !trim(settings_of(plugin)[plugin.manifest.everywhere_needs]).empty();
}

void App::press(const std::string &key, bool far) {
    if (key_code(key) < 0) return;
    bool was_dim = is_dim_;
    wake();
    if (wifi_ && code_.empty()) {       // none of these go to a plugin, or can come from anywhere else
        if (!far && !was_dim) wifi_->press(key, platform::now_ms());
        return;
    }
    for (auto &plugin : plugins_) {
        if (!has_everywhere(*plugin, key)) continue;
        answering_ = plugin->manifest.id;
        answer_until_ = platform::now_ms() + ANSWER_WITHIN;
        return plugin->script->key(key, nullptr, false);
    }
    if (was_dim) return;        // the first press only lights it, so nothing is pressed blind
    if (!code_.empty()) { if (!far) show_code(""); return; }
    if (question_ && question_->near_only && far) return;
    if (key == "ok") {
        if (route_.kind == Route::Home) api_alerts_.clear();        // seen
        return go({});
    }
    check_question();
    if (question_) return answer(key);
    if (route_.kind == Route::Page) {
        auto on = plugin(route_.plugin);
        if (key == "soft1") return go({});
        if (!on || !on->script) return;
        auto page = route_.page;
        auto text = needed(*on, page, key);
        if (text.empty()) return on->script->key(key, &page, false);
        auto id = route_.plugin;
        int run = on->run_number;
        auto same = [=, this] { auto now = plugin(id); return now && now->script && now->run_number == run && needed(*now, page, key) == text; };
        return ask(text, false, same, [=, this] { plugin(id)->script->key(key, &page, true); });
    }
    if (route_.kind == Route::Device) {
        auto always = [] { return true; };
        if (key == "soft1") return go({Route::More, "", ""});
        if (far) return;
        if (key == "soft2" && machine_.has_wifi()) wifi_ = std::make_unique<WifiSetup>(network_, false, platform::now_ms());
        if (key == "soft3") ask("Forget the website's password?", true, always, [this] { if (forget_password) forget_password(); });
        return;
    }
    if (route_.kind == Route::More && key == "soft1") return go({});
    if (key == "soft4") return go({route_.kind == Route::Home ? Route::More : Route::Device, "", ""});
    if (is_digit(key) == (route_.kind == Route::More)) if (auto page = page_on(key)) go(*page);
}

/// What to ask before sending this key, or nothing if it can just be sent. See plugins/README.md, "Asking first".
std::string App::needed(const Plugin &plugin, const std::string &page, const std::string &key) const {
    auto content = plugin.pages.find(page);
    if (content == plugin.pages.end() || content->second["confirm"].is(Json::Null)) return "";
    auto &confirm = content->second["confirm"];
    if (confirm.is(Json::Object) && !confirm.has(key)) return "";
    auto text = confirm.is(Json::Object) && confirm[key].is(Json::Text) ? line_of(confirm[key]) : "";
    return text.empty() ? "Are you sure?" : text;
}

void App::ask(std::string text, bool near_only, std::function<bool()> still_right, std::function<void()> yes) {
    // Two different digits, so one key bouncing or leaned on can't be the answer
    std::string code;
    while (code.size() < 2) {
        unsigned char byte = platform::random(1)[0];
        char digit = char('0' + byte % 10);
        if (byte < 250 && (code.empty() || code[0] != digit)) code += digit;
    }
    question_ = Question{std::move(text), code, "", "", platform::now_ms() + Question::WITHIN, near_only, std::move(still_right), std::move(yes)};
}

void App::check_question() {
    if (!question_) return;
    int64_t now = platform::now_ms();
    auto give_up = [&](const char *why) { question_->why_not = why; question_->ends = now + Question::NOT_DONE_FOR; };
    if (!question_->why_not.empty()) { if (now >= question_->ends) question_.reset(); }
    else if (now >= question_->ends) give_up("Time ran out");
    else if (!question_->still_right()) give_up("The page changed");
}

/// A key while a question is up. None of these go to the plugin.
void App::answer(const std::string &key) {
    if (key == "soft1") { question_.reset(); return; }
    if (!question_->why_not.empty() || !is_digit(key)) return;
    question_->typed += key;
    if (question_->typed == question_->code) {
        auto yes = std::move(question_->yes);
        question_.reset();
        yes();
    } else if (question_->typed.size() == question_->code.size()) {
        question_->why_not = "That was not the code";
        question_->ends = platform::now_ms() + Question::NOT_DONE_FOR;
    }
}

void App::go(Route route) {
    route_ = std::move(route);
    question_.reset();
    if (route_.kind == Route::Page) refresh();
}

void App::refresh() {
    refreshed_ = platform::now_ms();
    auto on = plugin(route_.plugin);
    if (on && on->script) on->script->refresh(route_.page, config_["hours"].text("24"));
}

void App::wake() {
    last_use_ = platform::now_ms();
    is_dim_ = false;
}

void App::show_code(const std::string &code) {
    code_ = code;
    code_until_ = code.empty() ? 0 : platform::now_ms() + CODE_FOR;
    if (!code.empty()) wake();
}

void App::api_alert(const std::string &from, const std::string &text, int seconds) {
    if (text.empty()) { api_alerts_.erase(from); return; }
    if (api_alerts_[from].first != text) {
        wake();
        history_.event(platform::now_ms(), History::Alert, History::Look, text, from == "updates" ? "Softkey" : from);
    }
    api_alerts_[from] = {text, seconds > 0 ? platform::now_ms() + seconds * SECOND : 0};
}

// Drawing

std::string App::clock_text() const {
    int64_t now = platform::clock();
    auto t = now ? local_time(now, config_["zone"].text("Etc/UTC")) : std::nullopt;
    if (!t) return "";
    char text[24];
    if (config_["hours"].text("24") == "12") snprintf(text, sizeof text, "%d:%02d %s", (t->hour + 11) % 12 + 1, t->minute, t->hour < 12 ? "AM" : "PM");
    else snprintf(text, sizeof text, "%02d:%02d", t->hour, t->minute);
    return text;
}

std::vector<std::string> App::notes() const {
    std::vector<std::string> out;
    for (auto &[from, alert] : api_alerts_) out.push_back(alert.first);
    for (auto &plugin : plugins_) if (!plugin->alert.empty()) out.push_back(plugin->alert);
    for (auto &plugin : plugins_) if (!plugin->problem.empty()) out.push_back(plugin->manifest.name + " stopped");
    return out;
}

void App::draw_home(Bitmap &out, const std::string &answer) {
    auto all = notes();
    std::string note = all.empty() ? "" : all.size() == 1 ? all[0] : all[0] + " +" + std::to_string(all.size() - 1);
    if (!answer.empty()) note = answer;
    std::string big, first, second, detail = clock_text();
    if (network_.kind() == Network::Offline) {
        big = "No network";
        bool stuck = network_.needs_setting_up(platform::now_ms());
        first = network_.wifi_name().empty() ? "Waiting for a network cable" : (stuck ? "Still trying " : "Joining ") + network_.wifi_name();
        if (stuck) second = "To choose Wi-Fi: More, About, Wi-Fi";
    } else {
        big = network_.address();
        first = network_.kind() == Network::Wired ? "Wired" : "Wi-Fi: " + network_.wifi_name();
        if (config_["password"].is(Json::Null)) first = "Open that in a web browser to set up";
        else if (note.empty() && detail.empty()) first += ". Waiting for the time";
    }
    auto content = Json::object({{"title", name()}, {"detail", detail}, {"big", big}, {"lines", Json::list({first, second})}});
    if (!note.empty() && second.empty()) content.set("lines", Json::list({" "}));
    draw(out, content, {name_on("soft1"), name_on("soft2"), name_on("soft3"), "More"}, note);
}

void App::draw_now(Bitmap &out) {
    int64_t now = platform::now_ms();
    auto note = now < flash_until_ ? flash_ : "";
    if (!code_.empty()) {
        auto spaced = code_.substr(0, 3) + " " + code_.substr(3);
        return draw(out, Json::object({{"title", "Setting a password"}, {"big", spaced}, {"lines", Json::list({"Type this on the web page.", "If you didn't ask for it, press any key."})}}), {"Cancel"});
    }
    if (wifi_) return wifi_->draw(out, now);
    if (question_) {
        auto &q = *question_;
        if (!q.why_not.empty()) return draw(out, Json::object({{"title", q.text}, {"big", "Not done"}, {"lines", Json::list({q.why_not})}}), {"Back"});
        auto left = std::to_string(std::max<int64_t>((q.ends - now + SECOND - 1) / SECOND, 0)) + " s";
        auto line = q.typed.empty() ? "To go ahead, type this on the number keys" : "You typed " + q.typed;
        return draw(out, Json::object({{"title", q.text}, {"detail", left}, {"big", q.code}, {"lines", Json::list({line})}}), {"Cancel"});
    }
    if (route_.kind == Route::More) {
        auto tiles = Json::list();
        for (char n = '1'; n <= '9'; n++) tiles.add(Json::object({{"text", name_on(std::string(1, n))}}));
        return draw(out, Json::object({{"tiles", tiles}}), {"Back", "", "", "About"}, note);
    }
    if (route_.kind == Route::Device) {
        auto kind = network_.kind();
        auto lines = Json::list({kind == Network::Wired ? "Wired, " + network_.address() : kind == Network::Wireless ? network_.wifi_name() + ", " + network_.address() : "No network",
                                 config_["password"].is(Json::Null) ? "The website has no password yet" : "The website has a password", "Softkey " + version_});
        if (kind != Network::Offline) {
            auto connection = machine_.connection();
            auto &servers = connection["dns"].items();
            lines.add(servers.empty() ? "No DNS server, so names can't be looked up" : "DNS server " + servers[0].text());
            lines.add(connection["timeAgo"].is(Json::Number) ? "Time last set " + ago(int64_t(connection["timeAgo"].number())) : "The time hasn't been set yet");
        }
        return draw(out, Json::object({{"title", name()}, {"detail", clock_text()}, {"lines", lines}}), {"Back", machine_.has_wifi() ? "Wi-Fi" : "", "Password"}, note);
    }
    if (route_.kind == Route::Page) {
        if (auto on = plugin(route_.plugin)) {
            auto page = on->manifest.page(route_.page);
            auto found = on->pages.find(route_.page);
            Json waiting;
            if (found == on->pages.end()) waiting = Json::object({{"title", page ? page->name : on->manifest.name}, {"lines", Json::list({on->problem.empty() ? "Loading" : on->problem})}});
            auto &content = found == on->pages.end() ? waiting : found->second;
            std::vector<std::string> keys = {"Back"};
            for (auto &key : content["keys"].items()) if (keys.size() < 4) keys.push_back(line_of(key));
            return draw(out, content, keys, note);
        }
    }
    draw_home(out, note);
}

/// Codes and passwords that show someone is in front of the dial pad are no use if they can be read from elsewhere
bool App::is_secret() const {
    return !code_.empty() || (question_ && question_->near_only) || wifi_;
}

void App::show() {
    auto &next = next_;
    draw_now(next.bitmap);
    next.lit = !is_dim_;
    next.secret = is_secret();
    next.typing = wifi_ && wifi_->shows_typing();
    next.contrast = std::clamp(int(config_["contrast"].number(15)), 1, 30);
    std::lock_guard lock(frame_lock_);
    if (frame_.number && next.bitmap == frame_.bitmap && next.lit == frame_.lit && next.secret == frame_.secret && next.typing == frame_.typing && next.contrast == frame_.contrast) return;
    next.number = frame_.number + 1;
    frame_ = next;
    drawn_.notify_all();
}

bool App::frame(Frame &out, uint32_t since, int wait_ms) {
    std::unique_lock lock(frame_lock_);
    bool newer = drawn_.wait_for(lock, std::chrono::milliseconds(wait_ms), [&] { return frame_.number != since; });
    if (newer) out = frame_;
    return newer;
}

}  // namespace softkey
