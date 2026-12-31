// Decides how to be on the network: wired first, then the saved Wi-Fi. The hotspot only opens when someone asks for it.
#pragma once
#include <functional>
#include <string>
#include <vector>

namespace softkey {

struct WifiPlace {
    std::string name;
    int signal = 0;                         // dBm, so nearer 0 is stronger
    bool locked = false;
    std::string cannot;                     // why it can't be used, on one or two lines, or empty
    int strength() const { return signal > -60 ? 3 : signal > -70 ? 2 : signal > -80 ? 1 : 0; }
};

/// The parts that do as they are told. What happened comes back through Network's own functions.
class Radio {
public:
    virtual ~Radio() = default;
    virtual bool has_wired() { return false; }
    virtual bool has_wifi() { return true; }
    virtual void join(const std::string &name, const std::string &password) = 0;
    virtual void leave() = 0;
    virtual void open_hotspot(const std::string &name, const std::string &password) = 0;
    virtual void close_hotspot() = 0;
    virtual void scan() = 0;
    virtual bool has_bluetooth() { return false; }
    /// For a phone app that already knows how. The code locks what is sent. See docs/bluetooth.md.
    virtual void open_bluetooth(const std::string & /*name*/, const std::string & /*code*/) {}
    virtual void close_bluetooth() {}
};

class Network {
public:
    struct Wifi { std::string name, password; };
    static constexpr const char *HOTSPOT_ADDRESS = "192.168.4.1";
    enum Kind { Offline, Wired, Wireless };
    enum Bluetooth { Off, Opening, Open, Refused, Broken };     // Refused is after too many wrong codes
    static constexpr int WRONG_CODES = 3;

    Network(Radio &radio, std::string hotspot_name, std::function<void(const Wifi &)> save) : radio_(radio), hotspot_name_(std::move(hotspot_name)), save_(std::move(save)) {}

    void start(const Wifi &saved, int64_t now);
    void tick(int64_t now);

    // What happened
    void wired(const std::string &address, int64_t now);        // empty when unplugged
    void joined(const std::string &address, int64_t now);
    void lost(const std::string &why, int64_t now, const std::string &name = "");      // left, or could not join. With the name, old news is ignored.
    void scanned(std::vector<WifiPlace> places);                // any order, and a name can be there twice
    void guests(int count) { guests_ = count; }                 // on the hotspot
    void bluetooth(const std::string &code, Bluetooth now);     // the code says which time it was, so old news is ignored
    void bluetooth_guest(bool there) { bluetooth_guest_ = there; }

    // What the person asked for
    void look(int64_t now);
    void try_wifi(const Wifi &wifi, int64_t now);               // only kept if it works
    void forget(int64_t now);
    void give_up(int64_t now) { if (is_trying()) end_trial("", now); }
    void set_up(int64_t now);                                   // open the hotspot now
    void end_set_up();                                          // close it, unless it has just done its job and is about to
    void open_bluetooth(int64_t now);                           // with a new code
    void end_bluetooth();                                       // the same, unless it has just done its job
    void attend(int64_t now) { attended_until_ = now + 120000; }    // someone is choosing, so don't take the radio away to try again
    void rest();                                                // radio off and stay off, for leaving a test board alone

    Kind kind() const { return !wired_.empty() ? Wired : !wireless_.empty() ? Wireless : Offline; }
    std::string address() const { return !wired_.empty() ? wired_ : wireless_; }
    const std::string &wifi_name() const { return saved_.name; }
    bool is_trying() const { return !trial_.name.empty(); }
    const std::string &trial_problem() const { return problem_; }
    int trials() const { return trials_; }              // how many times a new network has been tried
    int successes() const { return successes_; }        // how many times a new network has worked
    /// Someone should choose a network: there is no other way on, and waiting hasn't helped
    bool needs_setting_up(int64_t now) const;
    int guests() const { return guests_; }
    bool is_hotspot() const { return hotspot_; }
    const std::string &hotspot_name() const { return hotspot_name_; }
    const std::string &hotspot_password() const { return hotspot_password_; }
    bool can_bluetooth() const { return radio_.has_bluetooth(); }
    Bluetooth bluetooth() const { return bluetooth_; }
    bool has_bluetooth_guest() const { return bluetooth_guest_; }
    std::string bluetooth_name() const { return "PROV_" + hotspot_name_; }     // what Espressif's app looks for
    const std::string &bluetooth_code() const { return bluetooth_code_; }
    const std::vector<WifiPlace> &places() const { return places_; }
    bool is_scanning() const { return scanning_; }

private:
    void join(const Wifi &wifi, int64_t now);
    void close();
    void close_bluetooth(Bluetooth now);
    void end_trial(const std::string &problem, int64_t now);

    Radio &radio_;
    std::string hotspot_name_, hotspot_password_, wired_, wireless_, problem_, joining_name_;
    std::function<void(const Wifi &)> save_;
    Wifi saved_, trial_;
    std::vector<WifiPlace> places_;
    bool hotspot_ = false, scanning_ = false, joining_ = false, resting_ = false;
    Bluetooth bluetooth_ = Off;
    std::string bluetooth_code_;
    bool bluetooth_guest_ = false;
    int64_t bluetooth_until_ = 0;
    int guests_ = 0, trials_ = 0, successes_ = 0;
    int64_t offline_since_ = 0, joining_since_ = 0, close_at_ = 0, scan_since_ = 0, attended_until_ = 0, trial_worked_at_ = -1;
};

}  // namespace softkey
