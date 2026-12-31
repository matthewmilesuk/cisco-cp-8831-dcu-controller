// Passes requests to core/web.cpp, and its answers back. HTTP only for now, on the local network.
#include "server.h"

#include <sys/socket.h>

#include <cstring>

#include "esp_http_server.h"
#include "text.h"
#include "update.h"

using namespace softkey;

static App *app;
static Web *web;

static std::string address(int socket, bool ours) {
    sockaddr_storage where{};
    socklen_t size = sizeof where;
    if ((ours ? getsockname : getpeername)(socket, reinterpret_cast<sockaddr *>(&where), &size)) return "";
    char text[48] = "";
    if (where.ss_family == AF_INET) inet_ntop(AF_INET, &reinterpret_cast<sockaddr_in *>(&where)->sin_addr, text, sizeof text);
    else inet_ntop(AF_INET6, &reinterpret_cast<sockaddr_in6 *>(&where)->sin6_addr, text, sizeof text);
    std::string out = text;
    return starts_with(lower(out), "::ffff:") ? out.substr(7) : out;
}

static esp_err_t send(httpd_req_t *request, const WebReply &reply) {
    char status[8];
    snprintf(status, sizeof status, "%d", reply.status);
    httpd_resp_set_status(request, status);
    httpd_resp_set_type(request, reply.type.c_str());
    for (auto &[name, value] : reply.headers) httpd_resp_set_hdr(request, name.c_str(), value.c_str());
    if (starts_with(reply.type, "text/html"))
        httpd_resp_set_hdr(request, "Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'self'; connect-src 'self'; img-src 'self' data:; form-action 'none'; base-uri 'none'; frame-ancestors 'none'");
    if (starts_with(reply.type, "application/")) httpd_resp_set_hdr(request, "Cache-Control", "no-store");
    httpd_resp_set_hdr(request, "X-Content-Type-Options", "nosniff");
    httpd_resp_set_hdr(request, "X-Frame-Options", "DENY");
    httpd_resp_set_hdr(request, "Referrer-Policy", "no-referrer");
    return httpd_resp_send(request, reply.body.data(), reply.body.size());
}

static esp_err_t serve(httpd_req_t *given) {
    WebRequest request;
    int socket = httpd_req_to_sockfd(given);
    request.method = given->method == HTTP_GET ? "GET" : "POST";
    std::string_view uri = given->uri;
    size_t mark = uri.find('?');
    request.path = uri.substr(0, mark);
    if (mark != uri.npos) request.query = uri.substr(mark + 1);
    request.from = address(socket, false);
    request.over_hotspot = address(socket, true) == Network::HOTSPOT_ADDRESS && starts_with(request.from, "192.168.4.");
    request.header = [given](const char *name) {
        std::string value(httpd_req_get_hdr_value_len(given, name), 0);
        if (!value.empty()) httpd_req_get_hdr_value_str(given, name, value.data(), value.size() + 1);
        return value;
    };
    WebReply reply;
    if (request.path == "/api/update" && given->method == HTTP_POST) {
        if (web->may_update(request, reply)) return receive_update(given, *app);
        send(given, reply);
        return ESP_FAIL;        // hang up, rather than take in all of the file
    }
    if (given->content_len > Web::LONGEST_BODY) {
        send(given, WebReply::problem("That is too big.", 413));
        return ESP_FAIL;
    }
    request.body.resize(given->content_len);
    for (size_t have = 0; have < request.body.size();) {
        int n = httpd_req_recv(given, request.body.data() + have, request.body.size() - have);
        if (n <= 0) return ESP_FAIL;
        have += n;
    }
    return send(given, web->handle(request));
}

void start_server(App &an_app, Web &a_web) {
    app = &an_app;
    web = &a_web;
    httpd_config_t config = HTTPD_DEFAULT_CONFIG();
    config.stack_size = 12 * 1024;
    config.max_open_sockets = 10;
    config.lru_purge_enable = true;     // a new visitor matters more than one who has gone quiet
    config.max_resp_headers = 12;
    config.uri_match_fn = httpd_uri_match_wildcard;
    httpd_handle_t server;
    ESP_ERROR_CHECK(httpd_start(&server, &config));
    for (auto method : {HTTP_GET, HTTP_POST}) {
        httpd_uri_t all{};
        all.uri = "/*";
        all.method = method;
        all.handler = serve;
        ESP_ERROR_CHECK(httpd_register_uri_handler(server, &all));
    }
}
