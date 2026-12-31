// Softkey itself: which page is showing, what the keys do, and the plugins.
// The same behaviour as linux/softkey.py. Everything happens on one thread, except where it says otherwise.
#pragma once
#include <condition_variable>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <vector>

#include "history.h"
#include "json.h"
#include "network.h"
#include "packets.h"
#include "pages.h"
#include "plugin.h"
#include "script.h"
#include "updates.h"
#include "wifi_setup.h"

namespace softkey {

/// A plugin that comes with the firmware
struct BuiltIn { const char *manifest, *script; bool is_basic; };

/// The rest of the machine
class Machine : public Radio {
public:
    virtual void set_time_server(const std::string &) {}
    virtual void set_usb_id(int /*vendor*/, int /*product*/) {}
    virtual void set_name(const std::string &) {}
    virtual void restart() {}
    virtual std::string board() { return "esp32-s3"; }     // as the list of updates calls it
    /// Store new firmware, already checked, then say what went wrong if anything did. From any thread.
    virtual void install(std::string /*firmware*/, std::function<void(std::string problem)> done) { done("This one can't be updated."); }
    virtual std::string id() { return "0000"; }            // four letters or numbers, always the same for one board
    virtual Json about() { return Json::object(); }         // memory and so on, for the website
    /// {dns: the servers that names are looked up with, timeAgo: seconds since the time was last set, or none if it never was}
    virtual Json connection() { return Json::object(); }
    virtual void log(const std::string &) {}
    // Readings for the website. Nothing, if this one can't take them.
    virtual std::optional<double> temperature() { return std::nullopt; }                       // of the chip, in °C
    virtual std::optional<int> signal() { return std::nullopt; }                               // of the Wi-Fi it is on, in dBm
    virtual std::pair<History::State, std::string> why_started() { return {History::Plain, "Softkey started"}; }
};

struct Plugin {
    Manifest manifest;
    std::string code, source;               // source is where it came from
    bool is_built_in = false, is_basic = false;
    std::shared_ptr<Script> script;         // while it is running
    int run_number = 0, failures = 0;
    std::map<std::string, Json> pages;
    std::string alert, problem;
    int64_t retry_at = 0, store_at = 0;     // 0 is never
    int64_t started_at = 0;
    Json store = Json::object();
    std::deque<std::string> messages;
};

/// "Are you sure?" for one key press
struct Question {
    static constexpr int64_t WITHIN = 15000, NOT_DONE_FOR = 3000;
    std::string text, code, typed, why_not;
    int64_t ends;
    bool near_only;                         // it takes someone at the dial pad
    std::function<bool()> still_right;      // false once the page means something else
    std::function<void()> yes;
};

class App {
public:
    App(std::string folder, std::vector<BuiltIn> built_ins, Machine &machine, std::string version, int crashes = 0);     // how many times in a row it has just crashed

    void run();                                         // for ever
    std::function<void()> on_tick;                      // about once a second
    void stop() { post([this] { stopping_ = true; }); }

    // From any thread
    void post(std::function<void()> work);
    void call(const std::function<void()> &work);       // waits until it is done
    struct Frame {
        uint32_t number = 0;
        Bitmap bitmap;
        bool lit = true, secret = false;                // secret is only for someone in front of the dial pad
        bool typing = false;                            // and this has a Wi-Fi password on it
        int contrast = 15;
    };
    /// What the screen should show. Waits up to `wait_ms` for something newer than `since`, and says whether there was.
    bool frame(Frame &out, uint32_t since, int wait_ms);
    void key_pressed(const std::string &key) { post([=, this] { press(key, false); }); }
    void key_released(const std::string &key) { post([=, this] { if (wifi_) wifi_->release(key); }); }
    void pad_changed(bool connected, const std::string &remark);

    // On the app's own thread, so inside post() or call()
    /// `far` is a key pressed from a web page or another system. It can't do what needs someone at the dial pad.
    void press(const std::string &key, bool far);
    Json &config() { return config_; }
    void save();
    void apply_settings();                              // after changing the config
    std::vector<std::unique_ptr<Plugin>> &plugins() { return plugins_; }
    Plugin *plugin(const std::string &id);
    bool is_on(const Plugin &plugin) const;
    void turn(Plugin &plugin, bool on);
    void restart(Plugin &plugin);
    Settings settings_of(const Plugin &plugin) const;
    Json &chosen(const Plugin &plugin);                 // its part of the config, made if need be
    /// Put a plugin in, or a newer one over the old. It is off afterwards.
    bool install(const Package &package, const std::string &source, std::string &problem);
    bool remove(std::string id);
    bool set_key(const std::string &slot, const std::string &page);
    void show_code(const std::string &code);            // for setting the website's password. Empty hides it.
    const std::string &code() const { return code_; }   // gone once a key is pressed, or after ten minutes
    void api_alert(const std::string &from, const std::string &text, int seconds);
    std::string name() const { return config_["name"].text("Softkey"); }
    Network &network() { return network_; }
    Machine &machine() { return machine_; }
    Workers &workers() { return workers_; }
    Updater &updater() { return updater_; }
    History &history() { return history_; }
    const std::string &version() const { return version_; }
    bool pad_connected() const { return pad_; }
    const std::string &pad_remark() const { return pad_remark_; }
    std::function<void()> forget_password;              // set by the website, which looks after it

    std::string slot_of(const std::string &page);       // which key opens it, or empty
    std::string clock_text() const;

    static constexpr int MOST_ON = 8;
    static const std::vector<std::string> SLOTS;

private:
    struct Route {
        enum Kind { Home, More, Device, Page } kind = Home;
        std::string plugin, page;
        bool operator==(const Route &) const = default;
    };

    void load_plugins();
    void hear(const std::string &id, int run_number, const Json &message);
    void start(Plugin &plugin);
    void halt(Plugin &plugin);
    void save_store(Plugin &plugin);
    void tick();
    void watch_network(int64_t now);                    // for the website's graph, and its list of what happened
    void list_network_changes(int64_t now);
    void note_version();
    void wake();
    void go(Route route);
    void refresh();
    void ask(std::string text, bool near_only, std::function<bool()> still_right, std::function<void()> yes);
    void answer(const std::string &key);
    void check_question();
    std::string needed(const Plugin &plugin, const std::string &page, const std::string &key) const;
    bool has_everywhere(const Plugin &plugin, const std::string &key) const;
    std::optional<Route> page_on(const std::string &slot);
    std::string name_on(const std::string &slot);
    std::vector<std::string> notes() const;
    void draw_now(Bitmap &out);
    bool is_secret() const;
    void draw_home(Bitmap &out, const std::string &answer);
    void show();

    std::string folder_, version_;
    std::vector<BuiltIn> built_ins_;
    Machine &machine_;
    Network network_;
    Workers workers_;
    History history_;
    Updater updater_{*this};
    Json config_ = Json::object();
    std::vector<std::unique_ptr<Plugin>> plugins_;
    Route route_;
    std::optional<Question> question_;
    std::unique_ptr<WifiSetup> wifi_;                   // while that is on the screen, over everything else
    std::string code_, flash_, answering_, pad_remark_;     // answering_ is who last had a key from any page
    std::map<std::string, std::pair<std::string, int64_t>> api_alerts_;
    int64_t last_use_ = 0, refreshed_ = 0, code_until_ = 0, flash_until_ = 0, answer_until_ = 0;
    bool is_dim_ = false, pad_ = false, offered_wifi_ = false, stopping_ = false;
    Network::Kind was_on_ = Network::Offline;           // when watch_network() last looked
    Network::Kind lost_ = Network::Offline;             // which way on has gone, or Offline for neither
    int had_tried_ = 0, had_worked_ = 0;
    int64_t settling_until_ = 0;
    int crashes_;                                       // after three, plugins that aren't basics aren't started. After six, added ones aren't even read.

    std::mutex lock_;
    std::condition_variable wake_, drawn_;
    std::deque<std::function<void()>> events_;
    std::mutex frame_lock_;
    Frame frame_, next_;                                // next_ is here only because it is large for a stack
};

/// The whole of a file, or nothing
std::optional<std::string> read_file(const std::string &path);
/// Written beside the old one first, so a power cut leaves one or the other
bool write_file(const std::string &path, std::string_view data);

}  // namespace softkey
