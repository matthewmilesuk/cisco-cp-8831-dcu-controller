// The same program on an ordinary computer, with a pretend dial pad, network and Wi-Fi. For the tests, and for trying the website.
//
//     build-host/softkey-host PORT FOLDER [--offline]
//
// It takes lines on standard input: "key 5" presses a key on the pretend dial pad and "hold 5" keeps it down, "unplug" and "plug" move its cable,
// "wired" and "unwired" move the network's, and "tried" says the last Wi-Fi password it was given, and "screen" prints what the pretend dial pad is showing, in hex.
// "warm 52.5" is how hot the pretend chip is, or "warm" for one that can't tell, "signal -85" is how well it hears the Wi-Fi, "drop" loses the Wi-Fi,
// and "yesterday" makes up a day of readings, for looking at the graph.
// Web pages come over plain http only. It isn't meant for real use.
#include <arpa/inet.h>
#include <malloc.h>
#include <netdb.h>
#include <openssl/evp.h>
#include <openssl/rand.h>
#include <openssl/sha.h>
#include <poll.h>
#include <signal.h>
#include <sys/socket.h>
#include <unistd.h>
#include <zlib.h>

#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <iostream>
#include <thread>

#include "built_in.h"
#include "platform.h"
#include "pretend_wifi.h"
#include "text.h"
#include "web_address.h"

using namespace softkey;

namespace softkey::platform {

// As if it had been on for 26 hours
int64_t now_ms() { static const auto start = std::chrono::steady_clock::now(); return 93784000 + std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now() - start).count(); }
int64_t clock() { return ::time(nullptr); }
void seed_random() {}
std::string random(size_t bytes) { std::string out(bytes, 0); RAND_bytes(reinterpret_cast<unsigned char *>(out.data()), int(bytes)); return out; }
std::string sha256(std::string_view data) { std::string out(32, 0); SHA256(reinterpret_cast<const unsigned char *>(data.data()), data.size(), reinterpret_cast<unsigned char *>(out.data())); return out; }
std::string pbkdf2(std::string_view password, std::string_view salt, int rounds) {
    std::string out(32, 0);
    PKCS5_PBKDF2_HMAC(password.data(), int(password.size()), reinterpret_cast<const unsigned char *>(salt.data()), int(salt.size()), rounds, EVP_sha256(), 32, reinterpret_cast<unsigned char *>(out.data()));
    return out;
}
bool inflate(std::string_view in, std::string &out) {
    z_stream stream{};
    if (inflateInit2(&stream, -15) != Z_OK) return false;
    stream.next_in = reinterpret_cast<Bytef *>(const_cast<char *>(in.data()));
    stream.avail_in = in.size();
    stream.next_out = reinterpret_cast<Bytef *>(out.data());
    stream.avail_out = out.size();
    bool fine = ::inflate(&stream, Z_FINISH) == Z_STREAM_END && stream.total_out == out.size();
    inflateEnd(&stream);
    return fine;
}
void start_thread(const char *, size_t, std::function<void()> work) { std::thread(std::move(work)).detach(); }
void *allocate(size_t size) { return malloc(size); }
void *reallocate(void *old, size_t size) { return realloc(old, size); }
void release(void *memory) { free(memory); }
size_t size_of(const void *memory) { return malloc_usable_size(const_cast<void *>(memory)); }

static int open_to(const std::string &host, int port, int timeout_ms) {
    addrinfo hints{}, *found;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &found)) return -2;
    int s = socket(found->ai_family, SOCK_STREAM, 0);
    timeval wait{timeout_ms / 1000, timeout_ms % 1000 * 1000};
    setsockopt(s, SOL_SOCKET, SO_SNDTIMEO, &wait, sizeof wait);
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
    int result = ::connect(s, found->ai_addr, found->ai_addrlen);
    freeaddrinfo(found);
    if (result == 0) return s;
    close(s);
    return -1;
}
bool connect(const std::string &host, int port, int timeout_ms) {
    int s = open_to(host, port, timeout_ms);
    if (s >= 0) close(s);
    return s >= 0;
}
bool ping(const std::string &host, int) { return host == "127.0.0.1"; }

HttpReply fetch(const HttpRequest &request, size_t longest) {
    HttpReply reply;
    auto fail = [&](const char *why) { reply = {}; reply.error = why; return reply; };
    auto address = *WebAddress::parse(request.url);
    if (address.secure) return fail("This test program can't do https");
    int s = open_to(address.host, address.port, request.timeout_ms);
    if (s < 0) return fail(s == -2 ? "Name not found" : "Refused the connection");
    auto text = request.method + " " + address.path + " HTTP/1.0\r\nHost: " + address.host + "\r\nContent-Length: " + std::to_string(request.body.size()) + "\r\n";
    for (auto &[name, value] : request.headers) text += name + ": " + value + "\r\n";
    text += "\r\n" + request.body;
    send(s, text.data(), text.size(), MSG_NOSIGNAL);
    std::string all;
    char part[4096];
    for (ssize_t n; (n = recv(s, part, sizeof part, 0)) > 0 && all.size() < longest + 20000;) all.append(part, n);
    close(s);
    size_t end = all.find("\r\n\r\n");
    if (end == all.npos) return fail("No answer in time");
    auto lines = split(all.substr(0, end), '\n');
    reply.status = atoi(lines[0].substr(9).c_str());
    for (size_t i = 1; i < lines.size(); i++) if (size_t colon = lines[i].find(':'); colon != std::string::npos) reply.headers.emplace_back(lower(lines[i].substr(0, colon)), trim(lines[i].substr(colon + 1)));
    reply.body = all.substr(end + 4);
    if (reply.body.size() > longest) return fail("The reply is too big");
    return reply;
}

}  // namespace softkey::platform

struct Pretend : Machine {
    App *app = nullptr;
    bool offline;
    std::optional<double> degrees;
    std::optional<int> strength = -55;
    std::string tried;          // the last password, which is only ever a pretend one
    explicit Pretend(bool offline) : offline(offline) {}
    bool has_wired() override { return !offline; }
    void later(int ms, std::function<void()> work) { std::thread([=, this] { usleep(ms * 1000); app->post(work); }).detach(); }
    void join(const std::string &name, const std::string &password) override {
        log("wifi: join " + name);
        tried = password;
        later(700, [=, this] {
            auto now = platform::now_ms();
            auto why = pretend::why_not(name, password);
            if (why.empty()) app->network().joined("192.0.2.77", now); else app->network().lost(why, now, name);
        });
    }
    void leave() override { log("wifi: leave"); }
    void open_hotspot(const std::string &name, const std::string &password) override { log("wifi: hotspot " + name + " " + password); }
    void close_hotspot() override { log("wifi: hotspot closed"); }
    void scan() override { later(500, [this] { app->network().scanned(pretend::places()); }); }
    bool has_bluetooth() override { return true; }
    void open_bluetooth(const std::string &name, const std::string &code) override {
        log("bluetooth: open " + name);     // and never the code
        later(300, [=, this] { app->network().bluetooth(code, Network::Open); });
    }
    void close_bluetooth() override { log("bluetooth: closed"); }
    void install(std::string firmware, std::function<void(std::string)> done) override { log("installed " + hex(platform::sha256(firmware))); done(""); }
    void restart() override { log("restart"); }
    Json about() override { return Json::object({{"board", "This computer"}, {"freeMemory", 7.1e6}, {"totalMemory", 8.3e6}, {"storage", 8.2e6}, {"storageUsed", 9e4}, {"seconds", double(platform::now_ms() / 1000)}, {"dns", Json::list({"192.0.2.1"})}, {"timeAgo", 150}}); }
    Json connection() override { return Json::object({{"dns", Json::list({"192.0.2.1"})}, {"timeAgo", 150}}); }
    std::optional<double> temperature() override { return degrees; }
    std::optional<int> signal() override { return strength; }
    void log(const std::string &text) override { static std::mutex lock; std::lock_guard hold(lock); std::cout << text << std::endl; }
};

static void serve(int s, Web &web, bool offline) {
    std::string all;
    char part[8192];
    size_t end;
    while ((end = all.find("\r\n\r\n")) == all.npos) { ssize_t n = recv(s, part, sizeof part, 0); if (n <= 0) return; all.append(part, n); }
    auto lines = split(all.substr(0, end), '\n');
    auto first = split(trim(lines[0]), ' ');
    if (first.size() < 2) return;
    WebRequest request;
    request.method = first[0];
    size_t mark = first[1].find('?');
    request.path = first[1].substr(0, mark);
    request.query = mark == std::string::npos ? "" : first[1].substr(mark + 1);
    request.from = "127.0.0.1";
    request.over_hotspot = offline;       // which is how a page asked for over the hotspot looks
    request.header = [&](const char *name) -> std::string {
        for (auto &line : lines) if (size_t colon = line.find(':'); colon != line.npos && lower(line.substr(0, colon)) == name) return trim(line.substr(colon + 1));
        return "";
    };
    request.body = all.substr(end + 4);
    size_t length = atoi(request.header("content-length").c_str());
    while (request.body.size() < length) { ssize_t n = recv(s, part, sizeof part, 0); if (n <= 0) return; request.body.append(part, n); }
    WebReply reply;
    if (request.path == "/api/update") { if (web.may_update(request, reply)) reply = WebReply::problem("This is only a pretend one, so there is nothing to update."); }
    else reply = web.handle(request);
    auto text = "HTTP/1.1 " + std::to_string(reply.status) + " x\r\nConnection: close\r\nContent-Type: " + reply.type + "\r\nContent-Length: " + std::to_string(reply.body.size()) + "\r\n";
    for (auto &[name, value] : reply.headers) text += name + ": " + value + "\r\n";
    text += "\r\n" + reply.body;
    send(s, text.data(), text.size(), MSG_NOSIGNAL);
}

int main(int count, char **values) {
    if (count < 3) return 2;
    signal(SIGPIPE, SIG_IGN);
    if (auto key = getenv("SOFTKEY_TEST_KEY")) { update_key = key; update_place = getenv("SOFTKEY_TEST_PLACE"); }
    Pretend machine(count > 3);
    auto version = getenv("SOFTKEY_TEST_VERSION");
    App app(values[2], built_ins(), machine, version ? version : "0.1.0");
    machine.app = &app;
    Web web(app, web_files());
    if (!machine.offline) app.post([&] { app.network().wired("192.0.2.10", platform::now_ms()); });

    // The pretend dial pad, which only knows what packets tell it
    std::mutex lock;
    PretendPad pad;
    Screen screen;
    bool plugged = true;
    app.pad_changed(true, "Pretend dial pad");
    std::thread([&] {
        App::Frame frame;
        for (;;) {
            bool fresh = app.frame(frame, frame.number, 100);
            std::lock_guard hold(lock);
            if (fresh) screen.want(frame.bitmap, frame.lit, frame.contrast);
            if (!plugged) continue;
            while (auto packet = screen.next()) { if (!pad.take(*packet)) abort(); screen.sent(); }
        }
    }).detach();

    std::thread([&] {
        KeyReader keys;
        std::string line;
        while (std::getline(std::cin, line)) {
            if (starts_with(line, "key ") || starts_with(line, "hold ")) {
                bool hold = line[0] == 'h';
                uint8_t packet[64] = {0x30, 0, 8, 0, uint8_t(key_code(line.substr(hold ? 5 : 4))), 0, 1};
                if (auto key = keys.read(packet, 64, platform::now_ms())) app.key_pressed(key->key);
                usleep(hold ? 900000 : 1000);
                packet[6] = 0;
                if (auto key = keys.read(packet, 64, platform::now_ms()); key && !key->down) app.key_released(key->key); else abort();
            } else if (line == "screen") {
                usleep(150000);
                std::lock_guard hold(lock);
                machine.log("screen " + std::to_string(pad.lit) + " " + hex({reinterpret_cast<char *>(pad.bitmap.bytes.data()), pad.bitmap.bytes.size()}));
            } else if (line == "unplug" || line == "plug") {
                std::lock_guard hold(lock);
                plugged = line == "plug";
                pad = {};
                screen.forget();
                app.pad_changed(plugged, plugged ? "Pretend dial pad" : "Unplugged");
            } else if (starts_with(line, "warm")) {
                app.call([&] { if (line.size() > 5) machine.degrees = atof(line.c_str() + 5); else machine.degrees.reset(); });
            } else if (starts_with(line, "signal ")) {
                app.call([&] { machine.strength = atoi(line.c_str() + 7); });
            } else if (line == "drop") {
                app.call([&] { app.network().lost("It went away", platform::now_ms()); });
            } else if (line == "yesterday") {
                app.call([&] {
                    int64_t now = platform::now_ms(), hour = 3600000;
                    app.history().~History();
                    new (&app.history()) History;
                    for (int64_t t = std::max<int64_t>(now - 86400000, 0); t < now; t += 1000) {
                        double x = 1 - double(now - t) / 86400000;
                        if (x > 0.3 && x < 0.33) continue;          // and a gap
                        app.history().reading(t, 50 + 3 * sin(x * 9) + 2 * sin(x * 31) + sin(x * 140) / 2 + 5 * exp(-pow((x - 0.7) / 0.03, 2)),
                                              x > 0.6 && x < 0.606 ? History::Lost : x > 0.84 && x < 0.87 ? History::Weak : History::Good);
                    }
                    app.history().event(now - 26 * hour, History::Starts, History::Plain, "The power came on");
                    app.history().event(now - 26 * hour + 1000, History::Updates, History::Working, "Updated from 0.2.1 to 0.4.0");
                    app.history().event(now - 96 * hour / 10, History::Connection, History::Failed, "Lost Wi-Fi");
                    app.history().event(now - 95 * hour / 10, History::Connection, History::Working, "Joined Wi-Fi again");
                    app.history().event(now - 2 * hour, History::Alert, History::Look, "Someone is at the door", "Doorbell");
                });
            } else if (line == "wrong codes") {
                app.call([&] { app.network().bluetooth(app.network().bluetooth_code(), Network::Refused); });
            } else if (starts_with(line, "from the app ")) {       // NAME/PASSWORD
                auto what = line.substr(13);
                app.call([&] { app.network().bluetooth_guest(true); app.network().try_wifi({what.substr(0, what.find('/')), what.substr(what.find('/') + 1)}, platform::now_ms()); });
            } else if (line == "tried") {
                app.call([&] { machine.log("tried " + machine.tried); });
            } else if (line == "wired" || line == "unwired") {
                app.post([&, on = line == "wired"] { app.network().wired(on ? "192.0.2.10" : "", platform::now_ms()); });
            }
        }
        app.stop();
    }).detach();

    int listener = socket(AF_INET, SOCK_STREAM, 0), yes = 1;
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof yes);
    sockaddr_in where{};
    where.sin_family = AF_INET;
    where.sin_port = htons(atoi(values[1]));
    where.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(listener, reinterpret_cast<sockaddr *>(&where), sizeof where) || listen(listener, 20)) { perror("listen"); return 1; }
    std::thread([&] { for (;;) { int s = accept(listener, nullptr, nullptr); timeval wait{5, 0}; setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait); serve(s, web, machine.offline); close(s); } }).detach();
    machine.log("ready");
    app.run();
    _exit(0);
}
