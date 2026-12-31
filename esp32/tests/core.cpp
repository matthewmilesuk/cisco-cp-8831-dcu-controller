// Checks of the parts that need no plugin or network. Prints what is wrong, and returns how many things were.
#include <cstdio>
#include <fstream>
#include <iostream>
#include <iterator>
#include <sstream>

#include "json.h"
#include "network.h"
#include "packets.h"
#include "platform.h"
#include "plugin.h"
#include "text.h"
#include "updates.h"
#include "web_address.h"
#include "zones.h"

using namespace softkey;

static int wrong = 0;
#define CHECK(what) do { if (!(what)) { wrong++; printf("%s:%d: %s\n", __FILE__, __LINE__, #what); } } while (0)

static std::string file(const std::string &path) { std::ifstream in(path, std::ios::binary); return {std::istreambuf_iterator<char>(in), {}}; }

static void packets(const std::string &vectors) {
    auto pbm = file(vectors + "/pattern.pbm");
    Bitmap bitmap;
    auto pixels = pbm.substr(pbm.size() - bitmap.bytes.size());
    // In a .pbm 1 is black, but the picture these came from had 1 for white
    for (size_t i = 0; i < pixels.size(); i++) bitmap.bytes[i] = uint8_t(~pixels[i]) & (i % ROW_BYTES == ROW_BYTES - 1 ? 0xf0 : 0xff);
    std::vector<Packet> ours = {backlight_packet(true), backlight_packet(false), contrast_packet(1), contrast_packet(15), contrast_packet(30)};
    for (int y = 0; y < HEIGHT; y++) ours.push_back(row_packet(bitmap, y));
    std::istringstream theirs(file(vectors + "/packets.txt"));
    std::string line;
    size_t n = 0;
    for (; theirs >> line; n++) CHECK(n < ours.size() && hex({reinterpret_cast<char *>(ours[n].data()), 64}) == line);
    CHECK(n == ours.size());

    // Only changes are sent, and everything is after the cable has been out
    Screen screen;
    PretendPad pad;
    auto send = [&](int most = 1000) { int sent = 0; while (sent < most) { auto packet = screen.next(); if (!packet) break; CHECK(pad.take(*packet)); screen.sent(); sent++; } return sent; };
    screen.want(bitmap, true, 20);
    CHECK(send() == 165 && pad.bitmap == bitmap && pad.lit && pad.contrast == 20);
    CHECK(send() == 0);
    bitmap.set(3, 5, !bitmap.at(3, 5));
    bitmap.set(395, 161, !bitmap.at(395, 161));
    screen.want(bitmap, false, 20);
    CHECK(send() == 3 && pad.bitmap == bitmap && !pad.lit);
    pad = {};
    screen.next();              // lost on the way
    screen.forget();
    CHECK(send(50) == 50);
    CHECK(send() == 115 && pad.bitmap == bitmap);
    bitmap.set(0, 0, !bitmap.at(0, 0));
    screen.want(bitmap, false, 20);
    CHECK(screen.next());       // not sent() after a failure, so it is tried again
    CHECK(send() == 1 && pad.bitmap == bitmap);

    KeyReader keys;
    uint8_t press[64] = {0x30, 0, 8, 0, 0x03, 0x99, 1};
    CHECK(keys.read(press, 64, 1000) == "soft1");
    CHECK(!keys.read(press, 64, 1040));
    CHECK(keys.read(press, 64, 1100) == "soft1");
    press[4] = 0x16;
    CHECK(keys.read(press, 64, 1101) == "mute");
    press[4] = 0x17;
    CHECK(!keys.read(press, 64, 1200));
    press[4] = 1; press[6] = 0;
    CHECK(!keys.read(press, 64, 1300));
    CHECK(!keys.read(press, 5, 1300));
}

static void json() {
    auto j = Json::parse(R"({"a":[1,2.5,-3e2],"b":"\u00e9\ud83d\ude00\n\"","c":null,"d":true})");
    CHECK(j && (*j)["a"].items().size() == 3 && (*j)["a"].items()[2].number() == -300 && (*j)["b"].text() == "é😀\n\"" && (*j)["d"].flag());
    CHECK(j && j->write() == "{\"a\":[1,2.5,-300],\"b\":\"é😀\\n\\\"\",\"c\":null,\"d\":true}");
    CHECK((*j)["missing"]["more"].text().empty());
    for (auto bad : {"", "{", "[1,]", "{\"a\"}", "01x", "\"\\x\"", "tru", "[1] 2", "\"\n\"", "1e999", "{\"a\":1,}"}) CHECK(!Json::parse(bad));
    CHECK(!Json::parse(std::string(1000, '[')));
    CHECK(clean_utf8("a\xff\xc3") == "a\xef\xbf\xbd\xef\xbf\xbd");
    std::string out;
    CHECK(from_base64("aGk=", out) && out == "hi" && !from_base64("a=k=", out) && !from_base64("abc", out));
}

static void addresses() {
    auto text = [](const char *in) { auto a = WebAddress::parse(in); return a ? a->text() : "no"; };
    CHECK(text("HTTP://Nas.Local:8080/a?b#c") == std::string("http://nas.local:8080/a?b"));
    CHECK(text("https://nas.local.") == std::string("https://nas.local/"));
    CHECK(text("http://[::1]:80/x") == std::string("http://[::1]/x"));
    CHECK(text("http://a?b") == std::string("http://a/?b"));
    for (auto bad : {"ftp://a/", "http://", "http://a b/", "http://me@a/", "http://a:0/", "http://a:99999/", "http://a\\b/", "http://%61/", "//a", "http://a:1:2/", "http://-a/", "http://a/\r\nX: y"}) CHECK(text(bad) == std::string("no"));
    CHECK(host_in(" nas.local:80 ") == "nas.local" && host_in("fe80::1") == "fe80::1" && host_in("https://A.b/c") == "a.b" && host_in("a b").empty() && host_in("").empty());
    auto from = *WebAddress::parse("https://a.b/c/d?e");
    CHECK(from.follow("f")->text() == "https://a.b/c/f" && from.follow("/f")->text() == "https://a.b/f" && from.follow("//x/y")->text() == "https://x/y");
    CHECK(from.follow("?g")->text() == "https://a.b/c/d?g" && from.follow("http://z")->text() == "http://z/" && !from.follow("javascript:x"));
}

static void plugins() {
    std::string why;
    auto m = Manifest::read(R"({"id":"a","name":"A","script":"plugin.js","pages":[{"id":"p","name":"P"}],"hosts":["Api.Example.com","setting:address","setting:list","setting:nope"],
        "everywhere":{"keys":["mute","5"],"needs":"address"},"settings":[{"key":"address"},{"key":"list","kind":"lines"}]})", why);
    CHECK(m && m->everywhere == std::vector<std::string>{"mute"} && m->everywhere_needs == "address");
    if (m) CHECK((m->places({{"address", "http://HA.local:8123/"}, {"list", "Plex = plex.local:32400\n\nWeb = https://w.example/?a=b\n192.0.2.1"}}) ==
                  std::vector<std::string>{"api.example.com", "ha.local", "plex.local", "w.example", "192.0.2.1"}));
    for (auto bad : {"{}", R"({"id":"../x","name":"A","script":"plugin.js","pages":[{"id":"p"}]})", R"({"id":"a","name":"A","script":"../plugin.js","pages":[{"id":"p"}]})",
                     R"({"id":"a","name":"A","script":"plugin.js"})", R"({"id":"a","name":"A","run":["sh"],"pages":[{"id":"p"}]})", R"({"id":".a","name":"A","script":"a.js","pages":[{"id":"p"}]})"})
        CHECK(!Manifest::read(bad, why));
    CHECK(!unzip("PK", why) && !unzip(std::string(100, 'x'), why));
    auto good = R"({"id":"a","name":"A","script":"plugin.js","pages":[{"id":"p","name":"P"}]})";
    CHECK(unpack({{"x-main/plugin.json", good}, {"x-main/plugin.js", "1"}, {"x-main/deep/plugin.json", "{}"}}, why));
    CHECK(!unpack({{"a/plugin.json", good}, {"a/plugin.js", "1"}, {"b/plugin.json", good}}, why));
    CHECK(!unpack({{"plugin.json", good}}, why));
    CHECK(!unpack({{"plugin.json", good}, {"plugin.js", std::string(70000, ' ')}}, why));
}

struct FakeRadio : Radio {
    std::string did;
    bool cable = true;
    bool has_wired() override { return cable; }
    void join(const std::string &name, const std::string &) override { did += "join " + name + ";"; }
    void leave() override { did += "leave;"; }
    void open_hotspot(const std::string &, const std::string &password) override { CHECK(password.size() == 10); did += "open;"; }
    void close_hotspot() override { did += "close;"; }
    void scan() override { did += "scan;"; }
    std::string take() { return std::exchange(did, ""); }
};

static void network() {
    auto run = [](Network &n, int64_t from, int64_t to) { for (int64_t t = from; t <= to; t += 1000) n.tick(t); };
    {   // Nothing saved and no cable: hotspot, a wrong password, then the right one
        FakeRadio radio;
        std::string kept;
        Network n(radio, "Softkey-1", [&](auto &wifi) { kept = wifi.name; });
        n.start({}, 0);
        run(n, 0, 9000);
        CHECK(radio.take() == "");
        run(n, 10000, 11000);
        CHECK(radio.take() == "open;scan;" && n.is_hotspot());
        n.try_wifi({"Home", "wrong"}, 12000);
        n.lost("bad", 13000);
        CHECK(n.trial_problem() == "bad" && n.is_hotspot() && kept.empty());
        n.try_wifi({"Home", "right"}, 20000);
        n.joined("192.0.2.5", 22000);
        CHECK(kept == "Home" && n.kind() == Network::Wireless && n.is_hotspot());
        run(n, 23000, 53000);
        CHECK(!n.is_hotspot());
        radio.take();
        n.lost("gone", 60000);
        run(n, 61000, 64000);
        CHECK(radio.take() == "join Home;");
        run(n, 65000, 125000);
        CHECK(n.is_hotspot() && n.wifi_name() == "Home");       // set-up is open, and nothing is forgotten
        radio.take();
        run(n, 126000, 300000);
        CHECK(radio.take().find("join Home;") != std::string::npos);
        n.joined("192.0.2.5", 301000);
        run(n, 302000, 340000);
        CHECK(!n.is_hotspot() && n.kind() == Network::Wireless);
    }
    {   // Wired first, with Wi-Fi to fall back on. A trial that fails keeps what was there.
        FakeRadio radio;
        std::string kept = "Home";
        Network n(radio, "Softkey-1", [&](auto &wifi) { kept = wifi.name; });
        n.start({"Home", "x"}, 0);
        n.wired("192.0.2.9", 3000);
        CHECK(radio.take() == "join Home;leave;" && n.kind() == Network::Wired);
        n.joined("late", 3500);
        CHECK(n.address() == "192.0.2.9");
        run(n, 4000, 200000);
        CHECK(radio.take() == "");
        n.try_wifi({"Other", "x"}, 201000);
        run(n, 202000, 230000);
        CHECK(!n.trial_problem().empty() && kept == "Home" && n.wifi_name() == "Home" && !n.is_hotspot());
        radio.take();
        n.wired("", 240000);
        CHECK(radio.take() == "join Home;");
        n.set_up(241000);
        CHECK(n.is_hotspot());
        run(n, 242000, 850000);
        CHECK(!n.is_hotspot() || n.kind() == Network::Offline);
    }
}

static void updates() {
    CHECK(is_newer("0.10.0", "0.9.9") && is_newer("1.0.0", "0.99.99") && !is_newer("0.1.0", "0.1.0") && !is_newer("0.0.9", "0.1.0"));
    for (auto bad : {"", "1.0", "1.0.0.0", "1.0.0-beta", "v2.0.0", "99999999999999.0.0"}) CHECK(!is_newer(bad, "0.1.0"));
    std::string why;
    CHECK(!read_release("{}", "", "", "esp32-s3", why) && !read_release("{}", std::string(88, 'A'), std::string(32, 0), "esp32-s3", why));
}

int main(int, char **values) {
    updates();
    packets(values[1]);
    json();
    addresses();
    plugins();
    network();
    // Lines of "zone seconds" on standard input give the time there, for comparing with Python
    std::string zone;
    int64_t seconds;
    while (std::cin >> zone >> seconds) {
        auto t = local_time(seconds, zone);
        if (!t) printf("none\n");
        else printf("%s %d-%d-%d %d:%d:%d %s\n", zone.c_str(), t->year, t->month, t->day, t->hour, t->minute, t->second, DAYS[t->weekday]);
    }
    return wrong;
}
