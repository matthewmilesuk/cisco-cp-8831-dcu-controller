#include "script.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

#include "platform.h"
#include "quickjs.h"
#include "text.h"
#include "web_address.h"
#include "zones.h"

namespace softkey {
namespace {

// Everything the script sees, on top of plain JavaScript. host() takes and gives only text.
constexpr const char *PRELUDE = R"js(
(() => {
    'use strict'
    const host = globalThis.host
    delete globalThis.host
    // A plugin is one file, and all of it can be read before it is turned on
    delete globalThis.eval
    for (const fn of [() => {}, async () => {}, function* () {}, async function* () {}]) Object.defineProperty(Object.getPrototypeOf(fn), 'constructor', { value: undefined })
    delete globalThis.Function

    const { parse, stringify } = JSON
    const handlers = { refresh: [], key: [], stop: [] }, timers = new Map(), waiting = new Map()
    let last = 0
    const ask = (...question) => parse(host(stringify(question)))
    const failed = e => ask('log', e instanceof Error ? `${e}\n${e.stack ?? ''}`.trim() : String(e))
    const run = (fn, ...values) => { try { Promise.resolve(fn(...values)).catch(failed) } catch (e) { failed(e) } }
    const later = (...question) => new Promise((yes, no) => { ask(...question, ++last); waiting.set(last, { yes, no }) })
    const timer = (seconds, fn, again) => {
        if (typeof fn !== 'function') throw new TypeError('every and after need a number of seconds, then a function')
        ask('timer', Number(seconds) || 0, again, ++last)
        timers.set(last, { fn, again })
        return last
    }
    const globals = {
        show: (page, content) => { ask('show', String(page), stringify(content ?? {})) },
        alert: (text, options) => { ask('alert', String(text ?? ''), options?.sound === true) },
        home: () => { ask('home') },
        log: text => { ask('log', String(text)) },
        on: (name, fn) => {
            if (!Object.hasOwn(handlers, name) || typeof fn !== 'function') throw new TypeError('on needs refresh, key or stop, then a function')
            handlers[name].push(fn)
        },
        http: async (url, { method, headers, body, timeout } = {}) => {
            const plain = Object.entries(headers ?? {}).map(([name, value]) => [name, String(value)])
            const reply = await later('http', String(url), String(method ?? 'GET'), plain, body == null ? '' : String(body), Number(timeout) || 10)
            return { ...reply, json: () => parse(reply.text) }
        },
        connect: async (name, port, seconds) => later('connect', String(name), Number(port), Number(seconds) || 5),
        ping: async (name, seconds) => later('ping', String(name), Number(seconds) || 5),
        every: (seconds, fn) => timer(seconds, fn, true),
        after: (seconds, fn) => timer(seconds, fn, false),
        cancel: id => { if (timers.delete(id)) ask('cancel', id) },
        time: zone => ask('time', zone == null ? '' : String(zone), zone == null),
        store: Object.freeze({ get: key => ask('get', String(key)), set: (key, value) => { ask('set', String(key), String(value)) } })
    }
    for (const name in globals) Object.defineProperty(globalThis, name, { value: globals[name], writable: true, configurable: true })

    const events = {
        settings: values => { globalThis.settings = Object.freeze(values) },
        refresh: (page, hours) => { for (const fn of handlers.refresh) run(fn, page, { hours }) },
        key: (key, page, confirmed) => { for (const fn of handlers.key) run(fn, key, page, { confirmed }) },
        stop: () => { for (const fn of handlers.stop) run(fn) },
        timer: id => {
            const found = timers.get(id)
            if (!found) return
            if (!found.again) timers.delete(id)
            run(found.fn)
        },
        reply: (id, value, error, body) => {
            const { yes, no } = waiting.get(id)
            waiting.delete(id)
            if (error) no(new Error(error))
            else yes(body === undefined ? value : { ...value, text: body })
        }
    }
    return (text, body) => { const [name, ...values] = parse(text); events[name](...values, body) }
})()
)js";

}  // namespace

Workers::Workers(int threads) {
    for (int i = 0; i < threads; i++) platform::start_thread("worker", 12 * 1024, [shared = shared_] {
        for (;;) {
            std::unique_lock lock(shared->lock);
            shared->wake.wait(lock, [&] { return !shared->jobs.empty(); });
            auto job = std::move(shared->jobs.front());
            shared->jobs.pop_front();
            lock.unlock();
            job();
        }
    });
}

void Workers::add(std::function<void()> job) {
    { std::lock_guard lock(shared_->lock); shared_->jobs.push_back(std::move(job)); }
    shared_->wake.notify_one();
}

// The engine's side of things
struct Engine {
    static Script &of(void *opaque) { return *static_cast<Script *>(opaque); }

    static void *allocate(void *opaque, size_t size) {
        auto &script = of(opaque);
        if (script.used_ + size > Script::MOST_MEMORY) { script.full_ = true; return nullptr; }
        void *memory = platform::allocate(size);
        if (memory) script.used_ += platform::size_of(memory); else script.full_ = true;
        return memory;
    }
    static void *allocate_clear(void *opaque, size_t count, size_t size) {
        if (size && count > SIZE_MAX / size) return nullptr;
        void *memory = allocate(opaque, count * size);
        if (memory) memset(memory, 0, count * size);
        return memory;
    }
    static void release(void *opaque, void *memory) {
        if (!memory) return;
        of(opaque).used_ -= platform::size_of(memory);
        platform::release(memory);
    }
    static void *reallocate(void *opaque, void *old, size_t size) {
        if (!old) return size ? allocate(opaque, size) : nullptr;
        if (!size) { release(opaque, old); return nullptr; }
        auto &script = of(opaque);
        size_t before = platform::size_of(old);
        if (size > before && script.used_ + size - before > Script::MOST_MEMORY) { script.full_ = true; return nullptr; }
        void *memory = platform::reallocate(old, size);
        if (memory) script.used_ += platform::size_of(memory) - before; else script.full_ = true;
        return memory;
    }

    static int interrupt(JSRuntime *, void *opaque) {
        auto &script = of(opaque);
        int64_t now = platform::now_ms(), stop = script.stop_by_;
        if (now > script.must_end_) script.late_ = true;
        return script.late_ || script.full_ || script.ended_ || (stop && now > stop);
    }

    static JSValue host(JSContext *context, JSValueConst, int count, JSValueConst *values) {
        auto &script = of(JS_GetContextOpaque(context));
        size_t length;
        const char *text = count ? JS_ToCStringLen(context, &length, values[0]) : nullptr;
        if (!text) return JS_EXCEPTION;
        auto question = Json::parse({text, length});
        JS_FreeCString(context, text);
        std::string error;
        Json answer = question ? script.ask(*question, error) : Json();
        if (!error.empty()) return JS_ThrowPlainError(context, "%s", error.c_str());
        auto out = answer.write();
        return JS_NewStringLen(context, out.data(), out.size());
    }
};

std::shared_ptr<Script> Script::start(Start start, Workers &workers, Tell tell) {
    std::shared_ptr<Script> script(new Script(std::move(start), workers, std::move(tell)));
    platform::start_thread("plugin", 64 * 1024, [script] { script->run(); });
    return script;
}

void Script::post(std::function<void()> work) {
    { std::lock_guard lock(lock_); if (inbox_.size() < 100) inbox_.push_back(std::move(work)); }
    wake_.notify_one();
}

void Script::refresh(const std::string &page, const std::string &hours) {
    post([=, this] { send(Json::list({"refresh", page, hours})); });
}

void Script::key(const std::string &key, const std::string *page, bool confirmed) {
    post([=, this, page = page ? Json(*page) : Json()] { send(Json::list({"key", key, page, confirmed})); });
}

void Script::stop() {
    stop_by_ = platform::now_ms() + 1000;
    { std::lock_guard lock(lock_); inbox_.clear(); }        // whatever was waiting no longer matters
    post([this] { send(Json::list({"stop"})); ended_ = true; });
}

void Script::run() {
    static const JSMallocFunctions memory = {Engine::allocate_clear, Engine::allocate, Engine::release, Engine::reallocate, platform::size_of};
    runtime_ = JS_NewRuntime2(&memory, this);
    context_ = runtime_ ? JS_NewContext(runtime_) : nullptr;
    JSValue events = JS_UNDEFINED;
    if (!context_) {
        end("There is not enough memory to start it");
    } else {
#ifdef __SANITIZE_ADDRESS__
        JS_SetMaxStackSize(runtime_, 2 * 1024 * 1024);      // everything takes far more while being checked
#else
        JS_SetMaxStackSize(runtime_, 40 * 1024);
#endif
        JS_SetInterruptHandler(runtime_, Engine::interrupt, this);
        JS_SetContextOpaque(context_, this);
        JSValue globals = JS_GetGlobalObject(context_);
        JS_SetPropertyStr(context_, globals, "host", JS_NewCFunction(context_, Engine::host, "host", 1));
        enter([&] {
            events = JS_Eval(context_, PRELUDE, strlen(PRELUDE), "softkey", JS_EVAL_TYPE_GLOBAL);
            if (JS_IsException(events)) end(error_text());
        });
        // Where send() finds it. Not a name that a script can reach by accident.
        JS_SetPropertyStr(context_, globals, "\x01softkey", events);
        JS_FreeValue(context_, globals);
        auto settings = Json::object();
        for (auto &[key, value] : given_.settings) settings.set(key, value);
        if (!ended_) send(Json::list({"settings", settings}));
        if (!ended_) enter([&] {
            JSValue result = JS_Eval(context_, given_.code.c_str(), given_.code.size(), "plugin.js", JS_EVAL_TYPE_GLOBAL);
            if (JS_IsException(result)) end(error_text());
            JS_FreeValue(context_, result);
        });
        given_.code = {};
    }
    while (!ended_) {
        std::unique_lock lock(lock_);
        if (inbox_.empty()) {
            int64_t wait = std::min<int64_t>(next_timer() - platform::now_ms(), 60000);
            if (wait > 0) wake_.wait_for(lock, std::chrono::milliseconds(wait), [&] { return !inbox_.empty(); });
        }
        if (!inbox_.empty()) {
            auto work = std::move(inbox_.front());
            inbox_.pop_front();
            lock.unlock();
            work();
            continue;
        }
        lock.unlock();
        int64_t now = platform::now_ms();
        for (auto &[id, timer] : timers_) {
            if (now < timer.due) continue;
            int which = id;     // the script may cancel it, which would take `id` with it
            if (timer.every) timer.due = std::max(timer.due + timer.every, now); else timers_.erase(id);
            send(Json::list({"timer", which}));
            break;
        }
    }
    if (context_) JS_FreeContext(context_);
    if (runtime_) JS_FreeRuntime(runtime_);
    context_ = nullptr;
    tell_(Json::object({{"type", "ended"}, {"text", why_ended_}}));
}

int64_t Script::next_timer() const {
    int64_t next = INT64_MAX;
    for (auto &[id, timer] : timers_) next = std::min(next, timer.due);
    return next == INT64_MAX ? platform::now_ms() + 60000 : next;
}

void Script::send(Json event, const std::string *body) {
    enter([&] {
        auto text = event.write();
        JSValue globals = JS_GetGlobalObject(context_), events = JS_GetPropertyStr(context_, globals, "\x01softkey");
        JSValue values[] = {JS_NewStringLen(context_, text.data(), text.size()), body ? JS_NewStringLen(context_, body->data(), body->size()) : JS_UNDEFINED};
        JSValue result = JS_IsException(values[0]) || JS_IsException(values[1]) ? JS_EXCEPTION : JS_Call(context_, events, JS_UNDEFINED, body ? 2 : 1, values);
        if (JS_IsException(result)) end(error_text());
        for (JSValue value : {result, values[0], values[1], events, globals}) JS_FreeValue(context_, value);
    });
}

/// Everything that runs the script goes through here
void Script::enter(const std::function<void()> &work) {
    must_end_ = platform::now_ms() + LONGEST_RUN;
    logged_ = 0;
    work();
    JSContext *context;
    int left = 1;
    while (!ended_ && !late_ && !full_ && (left = JS_ExecutePendingJob(runtime_, &context)) > 0) {}
    if (left < 0) JS_FreeValue(context_, JS_GetException(context_));
    if (full_) { why_ended_ = "Stopped: it used more than 1 MB of memory"; ended_ = true; }
    if (late_) { why_ended_ = "Stopped: it ran for 2 seconds without a break"; ended_ = true; }
    for (auto &[page, content] : shown_) tell_(Json::object({{"type", "page"}, {"page", page}, {"content", std::move(content)}}));
    shown_.clear();
}

std::string Script::error_text() {
    JSValue error = JS_GetException(context_);
    std::string out;
    auto add = [&](JSValueConst value) {
        if (const char *text = JS_ToCString(context_, value)) { out += text; JS_FreeCString(context_, text); }
        else JS_FreeValue(context_, JS_GetException(context_));
    };
    add(error);
    if (JS_IsError(context_, error)) {
        JSValue stack = JS_GetPropertyStr(context_, error, "stack");
        out += "\n";
        add(stack);
        JS_FreeValue(context_, stack);
    }
    JS_FreeValue(context_, error);
    return "Stopped: " + trim(out);
}

std::string Script::why_not(const std::string &host) const {
    bool allowed = !host.empty() && std::find(given_.places.begin(), given_.places.end(), host) != given_.places.end();
    return allowed ? "" : (host.empty() ? "That address" : host) + " is not one of this plugin's hosts";
}

/// A question from the script. Only runs on its own thread, inside enter().
Json Script::ask(const Json &question, std::string &error) {
    auto &q = question.items();
    static const Json nothing;
    auto value = [&](size_t i) -> const Json & { return i < q.size() ? q[i] : nothing; };
    auto &what = value(0).text();
    int id = int(q.back().number());

    if (what == "show") {
        if (value(2).text().size() > 40000) error = "That page is too big";
        else if (shown_.size() < 20) shown_[value(1).text()] = value(2).text();
    } else if (what == "alert") {
        tell_(Json::object({{"type", "alert"}, {"text", clean_utf8(value(1).text(), 200)}, {"sound", value(2)}}));
    } else if (what == "home") {
        tell_(Json::object({{"type", "home"}}));
    } else if (what == "log") {
        if (++logged_ <= 20) tell_(Json::object({{"type", "log"}, {"text", clean_utf8(value(1).text(), 500)}}));
    } else if (what == "timer") {
        if (timers_.size() >= 64) { error = "Too many timers"; return {}; }
        int64_t wait = int64_t(std::clamp(value(1).number(), 0.05, 366.0 * 86400) * 1000);
        timers_[id] = {platform::now_ms() + wait, value(2).flag() ? wait : 0};
    } else if (what == "cancel") {
        timers_.erase(id);
    } else if (what == "time") {
        int64_t now = platform::clock();
        auto t = now ? local_time(now, value(2).flag() ? given_.zone : value(1).text()) : std::nullopt;
        if (!t) return {};
        char date[32];
        snprintf(date, sizeof date, "%04d-%02d-%02d", t->year, t->month, t->day);
        return Json::object({{"hour", t->hour}, {"minute", t->minute}, {"second", t->second}, {"day", t->day}, {"date", date},
                             {"month", t->month}, {"year", t->year}, {"weekday", DAYS[t->weekday]}});
    } else if (what == "get") {
        auto found = given_.store.find(value(1).text());
        return found == given_.store.end() ? Json() : Json(found->second);
    } else if (what == "set") {
        auto &key = value(1).text(), &text = value(2).text();
        auto found = given_.store.find(key);
        size_t letters = std::count_if(text.begin(), text.end(), [](char c) { return (c & 0xc0) != 0x80; });
        if (key.empty() || key.size() > 100 || letters > STORE_VALUE) error = "store is only for small values";
        else if (found == given_.store.end() && given_.store.size() >= STORE_KEYS) error = "store is full";
        else if (found == given_.store.end() || found->second != text) {
            given_.store[key] = text;
            tell_(Json::object({{"type", "store"}, {"key", key}, {"value", text}}));
        }
    } else if (what == "http") {
        platform::HttpRequest request{value(2).text(), value(1).text(), {}, value(4).text(), int(std::clamp(value(5).number(10), 1.0, 60.0) * 1000)};
        for (auto &c : request.method) if (c >= 'a' && c <= 'z') c -= 32;
        static const char *const METHODS[] = {"GET", "POST", "PUT", "PATCH", "DELETE", "HEAD"};
        if (std::find(std::begin(METHODS), std::end(METHODS), request.method) == std::end(METHODS)) { error = "That method can't be used"; return {}; }
        for (auto &header : value(3).items()) {
            if (header.items().size() != 2) continue;
            auto &name = header.items()[0].text(), &text = header.items()[1].text();
            // A line break in either would let it write a request of its own
            bool fine = !name.empty() && std::all_of(name.begin(), name.end(), [](char c) { return c > ' ' && c < 127 && c != ':'; }) &&
                        std::none_of(text.begin(), text.end(), [](char c) { return c == '\r' || c == '\n' || c == 0; });
            if (!fine) { error = "That header can't be used"; return {}; }
            auto small = lower(name);
            if (small != "host" && small != "content-length" && small != "transfer-encoding" && small != "connection") request.headers.emplace_back(name, text);
        }
        begin(id, [this, request](Json &answer, std::string &body, std::string &error) {
            auto reply = fetch(request, LONGEST_REPLY, [this](auto &address) { return why_not(address.host); });
            error = reply.error;
            auto headers = Json::object();
            for (auto &[name, value] : reply.headers) headers.set(name, clean_utf8(value));
            answer = Json::object({{"status", reply.status}, {"headers", headers}});
            body = std::move(reply.body);
        });
    } else if (what == "connect" || what == "ping") {
        bool is_ping = what == "ping";
        auto host = host_in(value(1).text());
        double port = is_ping ? 1 : value(2).number();
        int wait = int(std::clamp(value(is_ping ? 2 : 3).number(5), 0.1, 60.0) * 1000);
        error = why_not(host);
        if (error.empty() && !(port >= 1 && port <= 65535)) error = "The port must be 1 to 65535";
        if (!error.empty()) return {};
        begin(id, [=](Json &answer, std::string &, std::string &) { answer = is_ping ? platform::ping(host, wait) : platform::connect(host, int(port), wait); });
    }
    return {};
}

/// Do something slow elsewhere, and give the script the answer
void Script::begin(int id, std::function<void(Json &, std::string &, std::string &)> job) {
    if (busy_ >= AT_ONCE) { end("Stopped: it asked for more than 4 things at once"); return; }
    busy_++;
    workers_.add([self = shared_from_this(), id, job] {
        if (self->stop_by_) return;
        Json answer;
        std::string error;
        auto body = std::make_shared<std::string>();
        job(answer, *body, error);
        self->post([script = self.get(), id, answer, error, body] {
            script->busy_--;
            bool has_text = answer.is(Json::Object);
            script->send(Json::list({"reply", id, answer, error}), has_text ? body.get() : nullptr);
        });
    });
}

}  // namespace softkey
