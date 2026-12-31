// Checks of the parts that need no plugin or network. Prints what is wrong, and returns how many things were.
#include <cmath>
#include <cstdio>
#include <fstream>
#include <iostream>
#include <iterator>
#include <sstream>

#include "history.h"
#include "json.h"
#include "network.h"
#include "packets.h"
#include "platform.h"
#include "plugin.h"
#include "text.h"
#include "typing.h"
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
    auto down = [&](int64_t now) { auto event = keys.read(press, 64, now); return event && event->down ? event->key : ""; };
    CHECK(down(1000) == "soft1");
    CHECK(down(1040).empty());
    CHECK(down(1100) == "soft1");
    press[4] = 0x16;
    CHECK(down(1101) == "mute");
    press[4] = 0x17;
    CHECK(!keys.read(press, 64, 1200));
    press[4] = 1; press[6] = 0;
    auto up = keys.read(press, 64, 1300);
    CHECK(up && up->key == "2" && !up->down);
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
    bool has_bluetooth() override { return true; }
    void open_bluetooth(const std::string &name, const std::string &given) override { CHECK(name == "PROV_Softkey-1"); code = given; did += "blue;"; }
    void close_bluetooth() override { did += "unblue;"; }
    std::string code;
    std::string take() { return std::exchange(did, ""); }
};

static void network() {
    auto run = [](Network &n, int64_t from, int64_t to) { for (int64_t t = from; t <= to; t += 1000) n.tick(t); };
    {   // Nothing saved and no cable: someone has to choose. A wrong password, then the right one.
        FakeRadio radio;
        std::string kept;
        Network n(radio, "Softkey-1", [&](auto &wifi) { kept = wifi.name; });
        n.start({}, 0);
        run(n, 0, 9000);
        CHECK(!n.needs_setting_up(9000) && n.needs_setting_up(10000));
        run(n, 10000, 200000);
        CHECK(radio.take() == "" && !n.is_hotspot());           // never by itself
        n.try_wifi({"Home", "wrong"}, 201000);
        n.lost("bad", 202000, "Home");
        CHECK(n.trial_problem() == "bad" && kept.empty());
        n.try_wifi({"Home", "right"}, 220000);
        n.lost("old news", 220500, "Somewhere else");
        CHECK(n.is_trying());
        n.joined("192.0.2.5", 222000);
        CHECK(kept == "Home" && n.kind() == Network::Wireless && n.successes() == 1);
        radio.take();
        n.lost("gone", 260000);
        run(n, 261000, 264000);
        CHECK(radio.take() == "join Home;");
        run(n, 265000, 330000);
        CHECK(n.needs_setting_up(330000) && n.wifi_name() == "Home" && radio.take().find("join Home;") != std::string::npos);
        n.attend(331000);                                       // someone is choosing, so the radio is left alone
        run(n, 332000, 440000);
        CHECK(radio.take() == "");
        run(n, 441000, 500000);
        CHECK(radio.take().find("join Home;") != std::string::npos);
        n.joined("192.0.2.5", 501000);
        CHECK(!n.needs_setting_up(600000));
    }
    {   // The hotspot, when asked for. It stays for a moment after working, so the phone can be told.
        FakeRadio radio;
        Network n(radio, "Softkey-1", [](auto &) {});
        n.start({}, 0);
        n.set_up(1000);
        CHECK(radio.take() == "open;scan;" && n.is_hotspot());
        n.try_wifi({"Home", "right"}, 5000);
        n.joined("192.0.2.5", 6000);
        n.end_set_up();
        CHECK(n.is_hotspot());
        run(n, 7000, 40000);
        CHECK(!n.is_hotspot());
        n.set_up(100000);
        n.end_set_up();
        CHECK(!n.is_hotspot());
        n.set_up(200000);
        run(n, 201000, 801000);
        CHECK(!n.is_hotspot());
    }
    {   // Strongest first, one of each name, and any that can be used beats one that can't
        FakeRadio radio;
        Network n(radio, "Softkey-1", [](auto &) {});
        n.scanned({{"b", -80, true, ""}, {"a", -50, true, "no"}, {"", -10, false, ""}, {"b", -40, true, ""}, {"a", -60, true, ""}});
        CHECK(n.places().size() == 2 && n.places()[0].name == "b" && n.places()[0].strength() == 3 && n.places()[1].cannot.empty() && n.places()[1].signal == -50);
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
    }
    {   // Bluetooth: a new code each time, and it goes off by itself
        FakeRadio radio;
        Network n(radio, "Softkey-1", [](auto &) {});
        n.start({}, 0);
        n.open_bluetooth(1000);
        auto first = radio.code;
        CHECK(first.size() == 6 && first.find_first_not_of("0123456789") == first.npos && n.bluetooth() == Network::Opening);
        n.bluetooth("000000x", Network::Open);              // old news
        CHECK(n.bluetooth() == Network::Opening);
        n.bluetooth(first, Network::Open);
        CHECK(n.bluetooth() == Network::Open && n.bluetooth_code() == first && radio.take() == "blue;");
        n.bluetooth(first, Network::Refused);               // too many wrong codes
        CHECK(n.bluetooth() == Network::Refused && n.bluetooth_code().empty() && radio.take() == "unblue;");
        n.open_bluetooth(2000);
        CHECK(radio.code != first && radio.take() == "blue;");
        n.bluetooth(radio.code, Network::Open);
        run(n, 3000, 301000);
        CHECK(n.bluetooth() == Network::Open && radio.take() == "");
        n.tick(302000);                                     // five minutes
        CHECK(n.bluetooth() == Network::Off && n.bluetooth_code().empty() && radio.take() == "unblue;");
        n.open_bluetooth(400000);
        n.bluetooth(radio.code, Network::Open);
        n.try_wifi({"Home", "wrong"}, 401000);
        n.lost("That password didn't work", 402000, "Home");
        CHECK(n.bluetooth() == Network::Open && !n.trial_problem().empty());      // so it can be put right in the app
        n.try_wifi({"Home", "right"}, 403000);
        n.joined("192.0.2.7", 404000);
        n.end_bluetooth();                                  // the page has moved on, but the app still has to hear of it
        CHECK(n.bluetooth() == Network::Open);
        n.tick(412000);
        CHECK(n.bluetooth() == Network::Off && n.kind() == Network::Wireless);
    }
}

/// Types one character the way a person would, and returns how many presses it took, or 0
static int type(Typing &typing, char wanted, int64_t &now) {
    int presses = 0;
    for (int mode = 0; mode < 3; mode++) {
        for (char key : std::string("0123456789#")) {
            auto letters = Typing::letters(key, typing.mode());
            size_t at = letters.find(wanted);
            if (at == letters.npos) continue;
            now += 2000;            // so it isn't taken for the same letter again
            for (size_t i = 0; i <= at; i++) { typing.press(std::string(1, key), now += 200); presses++; }
            return presses;
        }
        typing.press("*", now += 200);
        presses++;
    }
    return 0;
}

static void typing() {
    std::string every;
    for (char c = ' '; c <= '~'; c++) every += c;
    CHECK(every.size() == 95);
    int64_t now = 0;
    for (int start = 0; start < 3; start++) {
        Typing one(200);
        for (int i = 0; i < start; i++) one.press("*", 0);
        for (char c : every) CHECK(type(one, c, now) > 0);
        CHECK(one.text() == every);
    }
    Typing t(8);
    auto press = [&](const char *keys, int64_t gap = 100) { for (; *keys; keys++) t.press(std::string(1, *keys), now += gap); };
    press("22");
    CHECK(t.text() == "b" && t.is_choosing() && t.letters() == "abc2" && t.choosing() == 1);
    press("22222");
    CHECK(t.text() == "c");                     // round again: 2, a, b, c
    t.tick(t.next() - 1);
    CHECK(t.is_choosing());
    now = t.next();
    t.tick(now);
    CHECK(!t.is_choosing());
    press("2");
    t.hold("2");
    CHECK(t.text() == "c2" && !t.is_choosing());
    press("3");
    t.hold("2");                                // not the key that is being chosen from
    CHECK(t.text() == "c2d" && t.is_choosing());
    t.press("up", now);
    CHECK(t.cursor() == 2 && !t.is_choosing());
    press("*4*");
    CHECK(t.text() == "c2Gd" && t.cursor() == 3 && t.mode() == Typing::Number);
    press("44");
    CHECK(t.text() == "c2G44d" && !t.is_choosing());
    t.erase();
    CHECK(t.text() == "c2G4d");
    t.press("down", now); t.press("down", now);
    CHECK(t.cursor() == 5);
    press("12345");
    CHECK(t.text() == "c2G4d123" && t.is_full());
    while (t.cursor()) t.press("up", now);
    t.erase();
    CHECK(t.text().size() == 8);
    press("*2");
    t.press("down", now);
    CHECK(t.text().size() == 8 && t.cursor() == 1);
    press("#");
    CHECK(t.text().size() == 8);
}

static void updates() {
    CHECK(is_newer("0.10.0", "0.9.9") && is_newer("1.0.0", "0.99.99") && !is_newer("0.1.0", "0.1.0") && !is_newer("0.0.9", "0.1.0"));
    for (auto bad : {"", "1.0", "1.0.0.0", "1.0.0-beta", "v2.0.0", "99999999999999.0.0"}) CHECK(!is_newer(bad, "0.1.0"));
    std::string why;
    CHECK(!read_release("{}", "", "", "esp32-s3", why) && !read_release("{}", std::string(88, 'A'), std::string(32, 0), "esp32-s3", why));
}

static void history() {
    // It takes the same room however long it runs, and little of the 8 MB
    CHECK(History::memory() < 32 * 1024);
    auto read = [](const History &h, const char *range, int64_t now) { return Json::parse(h.readings(range, now)).value_or(Json()); };
    {
        History h;
        auto day = read(h, "day", 5000);
        CHECK(day["degrees"].items().size() == 720 && day["link"].text() == std::string(720, '-') && day["now"].text() == "-");
        CHECK(h.readings("week", 0).empty() && h.events(0).items().empty());
        for (auto &one : day["degrees"].items()) CHECK(one.is(Json::Null));
    }
    {   // Averages, the worst of the network, and gaps that stay gaps
        History h;
        int64_t t = 1000000 * 120000LL;
        for (int i = 0; i < 120; i++) h.reading(t + i * 1000, i < 60 ? 40 : 50, i == 30 ? History::Lost : History::Good);
        t += 120000;
        h.reading(t, std::nullopt, History::Weak);
        auto day = read(h, "day", t);
        auto &degrees = day["degrees"].items();
        CHECK(degrees[718].number() == 45 && degrees[719].is(Json::Null) && degrees[717].is(Json::Null));
        CHECK(day["link"].text().substr(716) == "--lw" && day["now"].text() == "w");
        h.reading(t + 600000, 60, History::Cable);
        day = read(h, "day", t + 600000);
        CHECK(day["link"].text().substr(713) == "lw----c" && day["degrees"].items()[719].number() == 60 && day["degrees"].items()[716].is(Json::Null));
        // Nothing heard for a while is nothing known
        CHECK(read(h, "live", t + 610000)["now"].text() == "-");
        CHECK(read(h, "day", t + 86400000 * 3)["link"].text() == std::string(720, '-'));
        h.reading(t + 86400000LL * 3, 20, History::Good);
        CHECK(read(h, "day", t + 86400000LL * 3)["link"].text() == std::string(719, '-') + "g");
    }
    {   // Odd readings are left out
        History h;
        h.reading(0, NAN, History::Good);
        h.reading(100, 5000, History::Good);
        CHECK(read(h, "live", 100)["degrees"].items()[149].is(Json::Null));
        h.reading(200, -3.24, History::Good);
        CHECK(read(h, "live", 200)["degrees"].items()[149].number() == -3.2);
    }
    {   // Newest first, no more than so many, and the same thing twice is counted
        History h;
        for (int i = 0; i < 250; i++) h.event(i * 1000, History::Alert, History::Look, "Alert " + std::to_string(i), "Test");
        h.event(260000, History::Alert, History::Look, "Alert 249", "Test");
        h.event(261000, History::Alert, History::Look, "", "Test");
        auto events = h.events(270000).items();
        CHECK(int(events.size()) == History::MOST_EVENTS && events[0]["text"].text() == "Alert 249" && events[0]["times"].number() == 2 && events[0]["ago"].number() == 10 && events[0]["firstAgo"].number() == 21);
        CHECK(events.back()["text"].text() == "Alert 150" && events[1]["times"].is(Json::Null));
        std::string longest;
        for (int i = 0; i < 200; i++) longest += "é";
        h.event(280000, History::Plugins, History::Failed, "x" + longest, longest);
        auto last = h.events(280000).items()[0];
        CHECK(last["text"].text().size() < History::LONGEST_TEXT && clean_utf8(last["text"].text()) == last["text"].text() && clean_utf8(last["from"].text()) == last["from"].text());
        CHECK(last["kind"].text() == "plugin" && last["state"].text() == "bad");
    }
}

int main(int, char **values) {
    history();
    updates();
    typing();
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
