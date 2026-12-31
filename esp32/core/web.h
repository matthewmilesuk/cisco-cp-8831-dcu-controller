// The website, apart from the server itself. What each address does, and who may use it.
// handle() may be called from any one thread at a time.
#pragma once
#include <functional>
#include <map>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "app.h"

namespace softkey {

struct WebRequest {
    std::string method, path, query, body;
    std::string from;                                   // the other end's IP address
    bool over_hotspot = false;                          // it came in over the hotspot, whose password is on the screen
    std::function<std::string(const char *)> header;    // empty if it isn't there
};

struct WebReply {
    int status = 200;
    std::string type = "application/json", body;
    std::vector<std::pair<std::string, std::string>> headers;
    static WebReply json(const Json &json, int status = 200) { return {status, "application/json", json.write(), {}}; }
    static WebReply problem(const std::string &why, int status = 400) { return json(Json::object({{"problem", why}}), status); }
};

/// A file of the website itself, already squeezed with gzip
struct WebFile { const char *path, *type; std::string_view data; };

class Web {
public:
    static constexpr size_t LONGEST_BODY = 1024 * 1024;

    Web(App &app, std::vector<WebFile> files);

    WebReply handle(const WebRequest &request);
    /// For the firmware update, which is too big to hand over whole. False if it may not, and then `reply` says why.
    bool may_update(const WebRequest &request, WebReply &reply);

private:
    WebReply answer(const WebRequest &request);
    struct Session { std::string hash; int64_t used; };
    struct Tries { std::string from; int failures; int64_t until; };
    struct Pending { std::string token, source, problem; std::unique_ptr<Package> package; bool looking = false; int64_t until = 0; };

    bool is_our_name(const std::string &host) const;
    std::string why_not(const WebRequest &request) const;
    bool is_in(const WebRequest &request);
    std::string api_key(const WebRequest &request);     // its id, or empty
    WebReply state(const WebRequest &request);
    WebReply sign_in(const WebRequest &request, const Json &body);
    WebReply first_time(const WebRequest &request, const Json &body);
    WebReply let_in();
    void set_password(const std::string &password);
    bool is_password(const std::string &password);
    int wait_for(const std::string &from) const;        // seconds, after too many wrong ones
    void failed(const std::string &from);

    WebReply everything();
    WebReply screen(const WebRequest &request, bool as_file);
    WebReply plugin(const std::string &what, const Json &body);
    WebReply look_at(const WebRequest &request, const Json &body);
    WebReply pending();
    void look_at_link(std::string link, std::string token);
    WebReply settings(const Json &body);
    WebReply wifi(const std::string &what, const Json &body);
    WebReply api_keys(const std::string &what, const Json &body);
    WebReply outside(const WebRequest &request, const std::string &id, const Json &body);

    App &app_;
    std::vector<WebFile> files_;
    mutable std::mutex lock_;                           // for what follows
    int code_failures_ = 0;
    std::vector<Session> sessions_;
    std::vector<Tries> tries_;
    int all_failures_ = 0;                              // from anywhere, as addresses are easy to change
    int64_t all_until_ = 0;
    std::shared_ptr<Pending> pending_ = std::make_shared<Pending>();
    std::shared_ptr<std::mutex> pending_lock_ = std::make_shared<std::mutex>();
};

}  // namespace softkey
