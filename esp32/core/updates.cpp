#include "updates.h"

#include <algorithm>
#include <cstdio>

#include "app.h"
#include "monocypher-ed25519.h"
#include "platform.h"
#include "text.h"
#include "update_key.h"
#include "web_address.h"

namespace softkey {

std::string update_key = SOFTKEY_UPDATE_KEY, update_place = SOFTKEY_UPDATE_PLACE;

namespace {

constexpr size_t LONGEST_LIST = 32 * 1024, LARGEST_FIRMWARE = 4 * 1024 * 1024;
constexpr int64_t DAY = 86400000;

bool read_version(const std::string &text, int (&out)[3]) {
    char rest;
    return text.size() <= 14 && text.find_first_not_of("0123456789.") == text.npos && sscanf(text.c_str(), "%d.%d.%d%c", &out[0], &out[1], &out[2], &rest) == 3;
}

}  // namespace

bool is_newer(const std::string &version, const std::string &than) {
    int a[3], b[3];
    return read_version(version, a) && read_version(than, b) && std::lexicographical_compare(b, b + 3, a, a + 3);
}

std::optional<Release> read_release(std::string_view list, std::string_view signature, std::string_view key, const std::string &board, std::string &problem) {
    std::string raw;
    auto bytes = [](std::string_view text) { return reinterpret_cast<const uint8_t *>(text.data()); };
    if (key.size() != 32 || !from_base64(trim(signature), raw) || raw.size() != 64 || crypto_ed25519_check(bytes(raw), bytes(key), bytes(list), list.size()) != 0) {
        problem = "This update isn't signed properly, so it wasn't installed.";
        return std::nullopt;
    }
    auto json = Json::parse(list).value_or(Json());
    auto &entry = json["platforms"][board];
    Release release{entry["version"].text(), entry["file"].text(), lower(entry["sha256"].text()), clean_utf8(entry["notes"].text(), 500), size_t(std::clamp(entry["size"].number(), 0.0, 1e9))};
    int version[3];
    bool plain = !release.file.empty() && release.file.size() < 100 && release.file[0] != '.' &&
                 release.file.find_first_not_of("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-") == release.file.npos;
    if (json["format"].number() != 1) problem = "This version of Softkey can't read the list of updates.";
    else if (entry.is(Json::Null)) problem = "No updates for this board yet.";
    else if (!read_version(release.version, version) || !plain || release.sha256.size() != 64 || !release.size || release.size > LARGEST_FIRMWARE) problem = "The list of updates isn't right.";
    else return release;
    return std::nullopt;
}

static platform::HttpReply get(const std::string &name, size_t longest, int seconds) {
    platform::HttpRequest request;
    request.url = update_place + name;
    request.headers = {{"User-Agent", "Softkey"}};
    request.timeout_ms = seconds * 1000;
    return fetch(request, longest, [](auto &address) { return address.secure || starts_with(update_place, "http://") ? "" : "It was sent somewhere that isn't https"; });
}

void Updater::check(bool quietly) {
    {
        std::lock_guard lock(shared_->lock);
        auto &step = shared_->state.step;
        if (step == "checking" || step == "installing") return;
    }
    std::string key;
    if (!from_base64(update_key, key) || key.size() != 32) return set({"problem", "Updates aren't set up yet. You can still choose a file.", {}});
    set({"checking", "", {}});
    app_.workers().add([this, key, quietly, version = app_.version(), board = app_.machine().board()] {
        std::string problem;
        std::optional<Release> release;
        auto list = get("softkey-updates.json", LONGEST_LIST, 20);
        if (list.status == 404) problem = "No updates yet.";
        else if (list.status != 200) problem = "Couldn't reach GitHub.";
        else if (auto signature = get("softkey-updates.json.sig", 200, 20); signature.status != 200) problem = "This update isn't signed properly, so it wasn't installed.";
        else release = read_release(list.body, signature.body, key, board, problem);
        if (!release) return set({"problem", problem, {}});
        if (!is_newer(release->version, version)) return set({"latest", "", {}});
        set({"ready", "", release});
        if (quietly) app_.post([this, version = release->version] { app_.api_alert("updates", "Softkey " + version + " is ready", 0); });
    });
}

void Updater::install() {
    State now;
    {
        std::lock_guard lock(shared_->lock);
        if (shared_->state.step != "ready") return;
        shared_->state.step = "installing";
        now = shared_->state;
    }
    app_.workers().add([this, release = *now.release] {
        auto fail = [&](const std::string &why) {
            set({"problem", why, {}});
            app_.post([this, why] { app_.history().event(platform::now_ms(), History::Updates, History::Failed, "The update didn't work. " + why); });
        };
        auto file = get(release.file, release.size, 180);
        if (file.status != 200) return fail(file.error == "The reply is too big" ? "The file isn't the size it should be, so it wasn't installed." : "Couldn't fetch it from GitHub. Nothing was changed.");
        if (file.body.size() != release.size || hex(platform::sha256(file.body)) != release.sha256) return fail("The file isn't the one that was promised, so it wasn't installed.");
        app_.machine().install(std::move(file.body), [this](std::string problem) {
            if (!problem.empty()) {
                set({"problem", problem, {}});
                return app_.post([this, problem] { app_.history().event(platform::now_ms(), History::Updates, History::Failed, "The update didn't work. " + problem); });
            }
            app_.post([this] { app_.machine().restart(); });
        });
    });
}

void Updater::tick(int64_t now) {
    if (!app_.config()["dailyCheck"].flag()) { next_check_ = 0; return; }
    if (!next_check_) next_check_ = now + 60000;
    if (now >= next_check_ && app_.network().kind() != Network::Offline) { next_check_ = now + DAY; check(true); }
}

Json Updater::state() const {
    std::lock_guard lock(shared_->lock);
    auto &state = shared_->state;
    auto out = Json::object({{"step", state.step}, {"problem", state.problem}});
    if (state.release) out.set("version", state.release->version).set("notes", state.release->notes);
    return out;
}

}  // namespace softkey
