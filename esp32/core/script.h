// Runs one JavaScript plugin, in an engine and a thread of its own
#pragma once
#include <atomic>
#include <condition_variable>
#include <deque>
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>

#include "plugin.h"

struct JSContext;
struct JSRuntime;

namespace softkey {

/// Does the waiting for scripts: a few threads that take turns at slow jobs
class Workers {
public:
    explicit Workers(int threads = 6);
    void add(std::function<void()> job);
private:
    struct Shared { std::mutex lock; std::condition_variable wake; std::deque<std::function<void()>> jobs; };
    std::shared_ptr<Shared> shared_ = std::make_shared<Shared>();
};

class Script : public std::enable_shared_from_this<Script> {
public:
    static constexpr int64_t LONGEST_RUN = 2000;                    // ms
    static constexpr size_t MOST_MEMORY = (sizeof(void *) == 4 ? 1 : 2) * 1024 * 1024;      // everything is twice the size on a computer
    static constexpr size_t LONGEST_REPLY = 256 * 1024;
    static constexpr int AT_ONCE = 4, STORE_KEYS = 32, STORE_VALUE = 4000;

    struct Start {
        std::string code, zone;                     // zone is where the dial pad is
        Settings settings, store;
        std::vector<std::string> places;            // hosts it may reach
    };
    /// What it does, from its own thread:
    ///   {"type":"page","page":…,"content":"…JSON…"}, {"type":"alert","text":…}, {"type":"home"}, {"type":"log","text":…},
    ///   {"type":"store","key":…,"value":…}, and {"type":"ended","text":why} once at the end
    using Tell = std::function<void(Json)>;

    static std::shared_ptr<Script> start(Start start, Workers &workers, Tell tell);
    void refresh(const std::string &page, const std::string &hours);
    /// No page means a key from any page
    void key(const std::string &key, const std::string *page, bool confirmed);
    /// It has a second to finish
    void stop();
    size_t memory() const { return used_; }

private:
    Script(Start start, Workers &workers, Tell tell) : given_(std::move(start)), workers_(workers), tell_(std::move(tell)) {}
    void run();
    void post(std::function<void()> work);
    void send(Json event, const std::string *body = nullptr);       // to the script
    void enter(const std::function<void()> &work);
    void settle();                                                  // promises, and pages waiting to go
    Json ask(const Json &question, std::string &error);             // from the script
    void begin(int id, std::function<void(Json &answer, std::string &body, std::string &error)> job);
    std::string why_not(const std::string &host) const;
    void end(const std::string &why) { if (why_ended_.empty()) why_ended_ = why; ended_ = true; }
    std::string error_text();
    int64_t next_timer() const;

    struct Timer { int64_t due, every; };
    Start given_;
    Workers &workers_;
    Tell tell_;
    JSRuntime *runtime_ = nullptr;
    JSContext *context_ = nullptr;
    std::map<int, Timer> timers_;
    std::map<std::string, std::string> shown_;
    int busy_ = 0, logged_ = 0;
    int64_t must_end_ = 0;
    std::atomic<size_t> used_{0};
    bool full_ = false, late_ = false, ended_ = false;
    std::string why_ended_;

    std::mutex lock_;
    std::condition_variable wake_;
    std::deque<std::function<void()>> inbox_;
    std::atomic<int64_t> stop_by_{0};

    friend struct Engine;
};

}  // namespace softkey
