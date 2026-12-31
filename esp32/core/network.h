// Decides how to be on the network: wired first, then the saved Wi-Fi, then a hotspot for setting it up
#pragma once
#include <functional>
#include <string>
#include <vector>

namespace softkey {

struct WifiPlace { std::string name; int strength; bool locked; };      // strength from 0 to 3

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
};

class Network {
public:
    struct Wifi { std::string name, password; };
    static constexpr const char *HOTSPOT_ADDRESS = "192.168.4.1";
    enum Kind { Offline, Wired, Wireless };

    Network(Radio &radio, std::string hotspot_name, std::function<void(const Wifi &)> save) : radio_(radio), hotspot_name_(std::move(hotspot_name)), save_(std::move(save)) {}

    void start(const Wifi &saved, int64_t now);
    void tick(int64_t now);

    // What happened
    void wired(const std::string &address, int64_t now);        // empty when unplugged
    void joined(const std::string &address, int64_t now);
    void lost(const std::string &why, int64_t now);             // left, or could not join
    void scanned(std::vector<WifiPlace> places) { places_ = std::move(places); scanning_ = false; }
    void guests(int count) { guests_ = count; }                 // on the hotspot

    // What the person asked for
    void look(int64_t now);
    void try_wifi(const Wifi &wifi, int64_t now);               // only kept if it works
    void forget(int64_t now);
    void set_up(int64_t now);                                   // open the hotspot now
    void rest();                                                // radio off and stay off, for leaving a test board alone

    Kind kind() const { return !wired_.empty() ? Wired : !wireless_.empty() ? Wireless : Offline; }
    std::string address() const { return !wired_.empty() ? wired_ : wireless_; }
    const std::string &wifi_name() const { return saved_.name; }
    bool is_trying() const { return !trial_.name.empty(); }
    const std::string &trial_problem() const { return problem_; }
    bool is_hotspot() const { return hotspot_; }
    const std::string &hotspot_name() const { return hotspot_name_; }
    const std::string &hotspot_password() const { return hotspot_password_; }
    const std::vector<WifiPlace> &places() const { return places_; }
    bool is_scanning() const { return scanning_; }

private:
    void join(const Wifi &wifi, int64_t now);
    void open(int64_t now);
    void close();
    void end_trial(const std::string &problem, int64_t now);

    Radio &radio_;
    std::string hotspot_name_, hotspot_password_, wired_, wireless_, problem_;
    std::function<void(const Wifi &)> save_;
    Wifi saved_, trial_;
    std::vector<WifiPlace> places_;
    bool hotspot_ = false, scanning_ = false, joining_ = false, asked_ = false, resting_ = false;
    int guests_ = 0;
    int64_t offline_since_ = 0, joining_since_ = 0, close_at_ = 0, scan_since_ = 0;
};

}  // namespace softkey
