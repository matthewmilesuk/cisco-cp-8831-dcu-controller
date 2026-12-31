// "Check for updates", against this project's releases on GitHub. The list of versions is signed, and nothing in it is trusted until that is checked.
#pragma once
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>

#include "json.h"

namespace softkey {

class App;

struct Release { std::string version, file, sha256, notes; size_t size = 0; };

/// What the signed list has for this board, or what is wrong. `key` is 32 bytes.
std::optional<Release> read_release(std::string_view list, std::string_view signature, std::string_view key, const std::string &board, std::string &problem);
/// Whether 0.10.0 is newer than 0.9.0. Anything that isn't three numbers is never newer.
bool is_newer(const std::string &version, const std::string &than);

/// From update_key.h. Only the tests change them.
extern std::string update_key, update_place;

class Updater {
public:
    explicit Updater(App &app) : app_(app) {}
    void check(bool quietly);           // from the app's thread. Quietly is the daily one, which only speaks up if there is something new.
    void install();                     // only what check() found, and only if someone asked
    void tick(int64_t now);
    Json state() const;

private:
    struct State { std::string step, problem; std::optional<Release> release; };    // step is "", checking, latest, ready, installing or problem
    void set(State state) { std::lock_guard lock(shared_->lock); shared_->state = std::move(state); }
    App &app_;
    struct Shared { std::mutex lock; State state; };
    std::shared_ptr<Shared> shared_ = std::make_shared<Shared>();
    int64_t next_check_ = 0;
};

}  // namespace softkey
