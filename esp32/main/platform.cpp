// What core/platform.h asks for, on the ESP32
#include "platform.h"

#include <netdb.h>
#include <sys/socket.h>
#include <sys/time.h>

#include <algorithm>
#include <atomic>
#include <cstring>
#include <memory>

#include "bootloader_random.h"
#include "esp_crt_bundle.h"
#include "esp_heap_caps.h"
#include "esp_http_client.h"
#include "esp_random.h"
#include "esp_timer.h"
#include "esp_tls.h"
#include "fcntl.h"
#include "freertos/FreeRTOS.h"
#include "freertos/idf_additions.h"
#include "freertos/semphr.h"
#include "freertos/task.h"
#include "mbedtls/md.h"
#include "mbedtls/pkcs5.h"
#include "miniz.h"
#include "ping/ping_sock.h"
#include "text.h"

namespace softkey::platform {

int64_t now_ms() { return esp_timer_get_time() / 1000; }

int64_t clock() {
    int64_t now = ::time(nullptr);
    return now > 1750000000 ? now : 0;      // it starts from 1970, until the time server answers
}

// With Wi-Fi off, the chip's random numbers may not be random enough for secrets. So some are taken at the
// start, when a better source can be used, and mixed into every one after that.
static std::string seed;
static std::atomic<uint32_t> drawn;

void seed_random() {
    seed.assign(32, 0);
    bootloader_random_enable();
    esp_fill_random(seed.data(), seed.size());
    bootloader_random_disable();
}

std::string random(size_t bytes) {
    std::string out;
    while (out.size() < bytes) {
        std::string fresh(32, 0);
        esp_fill_random(fresh.data(), fresh.size());
        out += sha256(seed + fresh + std::to_string(drawn++));
    }
    out.resize(bytes);
    return out;
}

std::string sha256(std::string_view data) {
    std::string out(32, 0);
    mbedtls_md(mbedtls_md_info_from_type(MBEDTLS_MD_SHA256), reinterpret_cast<const unsigned char *>(data.data()), data.size(), reinterpret_cast<unsigned char *>(out.data()));
    return out;
}

std::string pbkdf2(std::string_view password, std::string_view salt, int rounds) {
    std::string out(32, 0);
    auto bytes = [](std::string_view text) { return reinterpret_cast<const unsigned char *>(text.data()); };
    ESP_ERROR_CHECK(mbedtls_pkcs5_pbkdf2_hmac_ext(MBEDTLS_MD_SHA256, bytes(password), password.size(), bytes(salt), salt.size(), rounds, 32, reinterpret_cast<unsigned char *>(out.data())));
    return out;
}

bool inflate(std::string_view in, std::string &out) {
    auto *state = static_cast<tinfl_decompressor *>(heap_caps_malloc(sizeof(tinfl_decompressor), MALLOC_CAP_SPIRAM));     // 11 KB, too much for a stack
    if (!state) return false;
    tinfl_init(state);
    size_t used = in.size(), made = out.size();
    auto *start = reinterpret_cast<mz_uint8 *>(out.data());
    auto result = tinfl_decompress(state, reinterpret_cast<const mz_uint8 *>(in.data()), &used, start, start, &made, TINFL_FLAG_USING_NON_WRAPPING_OUTPUT_BUF);
    free(state);
    return result == TINFL_STATUS_DONE && made == out.size();
}

void start_thread(const char *name, size_t stack, std::function<void()> work) {
    auto *held = new std::function<void()>(std::move(work));
    // Below everything else, so a busy plugin never holds up the keys or the website
    auto made = xTaskCreateWithCaps([](void *given) {
        {
            std::unique_ptr<std::function<void()>> work(static_cast<std::function<void()> *>(given));
            (*work)();
        }
        vTaskDeleteWithCaps(nullptr);
    }, name, stack, held, 2, nullptr, MALLOC_CAP_SPIRAM | MALLOC_CAP_8BIT);
    ESP_ERROR_CHECK(made == pdPASS ? ESP_OK : ESP_ERR_NO_MEM);
}

void *allocate(size_t size) { return heap_caps_malloc(size, MALLOC_CAP_SPIRAM); }
void *reallocate(void *old, size_t size) { return heap_caps_realloc(old, size, MALLOC_CAP_SPIRAM); }
void release(void *memory) { heap_caps_free(memory); }
size_t size_of(const void *memory) { return memory ? heap_caps_get_allocated_size(const_cast<void *>(memory)) : 0; }

// Going out

static const char *words(esp_err_t error, esp_http_client_handle_t client) {
    int code = 0, flags = 0;
    esp_err_t tls = esp_http_client_get_and_clear_last_tls_error(client, &code, &flags);
    if (flags || code == -0x2700 || code == 0x2700 || code == -0x3000 || code == 0x3000) return "Its certificate is not trusted here";
    if (tls == ESP_ERR_ESP_TLS_CANNOT_RESOLVE_HOSTNAME) return "Name not found";
    if (tls == ESP_ERR_ESP_TLS_CONNECTION_TIMEOUT || error == ESP_ERR_HTTP_EAGAIN) return "No answer in time";
    if (tls == ESP_ERR_ESP_TLS_FAILED_CONNECT_TO_HOST || error == ESP_ERR_HTTP_CONNECT) return "Could not connect";
    return "No proper answer";
}

HttpReply fetch(const HttpRequest &request, size_t longest) {
    HttpReply reply;
    esp_http_client_config_t config{};
    config.url = request.url.c_str();
    config.timeout_ms = request.timeout_ms;
    config.disable_auto_redirect = true;
    config.max_authorization_retries = -1;
    config.crt_bundle_attach = esp_crt_bundle_attach;
    config.buffer_size = 4096;
    config.buffer_size_tx = 4096;
    config.user_agent = "Softkey";
    config.user_data = &reply;
    config.event_handler = [](esp_http_client_event_t *event) {
        auto &reply = *static_cast<HttpReply *>(event->user_data);
        if (event->event_id == HTTP_EVENT_ON_HEADER && reply.headers.size() < 60) reply.headers.emplace_back(lower(event->header_key), event->header_value);
        return ESP_OK;
    };
    static const std::pair<const char *, esp_http_client_method_t> METHODS[] = {
        {"GET", HTTP_METHOD_GET}, {"POST", HTTP_METHOD_POST}, {"PUT", HTTP_METHOD_PUT}, {"PATCH", HTTP_METHOD_PATCH}, {"DELETE", HTTP_METHOD_DELETE}, {"HEAD", HTTP_METHOD_HEAD}};
    for (auto &[name, method] : METHODS) if (request.method == name) config.method = method;

    auto client = esp_http_client_init(&config);
    if (!client) { reply.error = "That is not a web address"; return reply; }
    int64_t ends = now_ms() + request.timeout_ms;
    auto fail = [&](const char *why) { reply = {}; reply.error = why; };
    for (auto &[name, value] : request.headers) esp_http_client_set_header(client, name.c_str(), value.c_str());
    esp_err_t error = esp_http_client_open(client, request.body.size());
    if (error != ESP_OK) {
        fail(words(error, client));
    } else if (esp_http_client_write(client, request.body.data(), request.body.size()) < int(request.body.size())) {
        fail("It stopped listening");
    } else if (int64_t length = esp_http_client_fetch_headers(client); length < 0 && !esp_http_client_is_chunked_response(client) && esp_http_client_get_status_code(client) <= 0) {
        fail(words(esp_err_t(length), client));
    } else {
        reply.status = esp_http_client_get_status_code(client);
        if (length > int64_t(longest)) fail("The reply is too big");
        else if (length > 0) reply.body.reserve(length);
        std::string part(4096, 0);
        while (reply.error.empty() && request.method != "HEAD") {
            int n = esp_http_client_read(client, part.data(), part.size());
            if (n < 0) { fail(words(esp_err_t(n), client)); break; }
            if (n == 0) { if (length > 0 && int64_t(reply.body.size()) < length) fail("It stopped half way"); break; }
            if (reply.body.size() + n > longest) { fail("The reply is too big"); break; }
            if (now_ms() > ends) { fail("No answer in time"); break; }
            reply.body.append(part, 0, n);
        }
    }
    esp_http_client_cleanup(client);
    return reply;
}

static bool find(const std::string &host, int port, sockaddr_storage &out, socklen_t &size) {
    addrinfo hints{}, *found = nullptr;
    hints.ai_socktype = SOCK_STREAM;
    if (getaddrinfo(host.c_str(), std::to_string(port).c_str(), &hints, &found) || !found) return false;
    size = found->ai_addrlen;
    memcpy(&out, found->ai_addr, size);
    freeaddrinfo(found);
    return true;
}

bool connect(const std::string &host, int port, int timeout_ms) {
    sockaddr_storage address{};
    socklen_t size;
    if (!find(host, port, address, size)) return false;
    int s = socket(address.ss_family, SOCK_STREAM, 0);
    if (s < 0) return false;
    fcntl(s, F_SETFL, fcntl(s, F_GETFL) | O_NONBLOCK);
    bool there = ::connect(s, reinterpret_cast<sockaddr *>(&address), size) == 0;
    if (!there && errno == EINPROGRESS) {
        fd_set ready;
        FD_ZERO(&ready);
        FD_SET(s, &ready);
        timeval wait{timeout_ms / 1000, timeout_ms % 1000 * 1000};
        int error = 1;
        socklen_t length = sizeof error;
        there = select(s + 1, nullptr, &ready, nullptr, &wait) > 0 && getsockopt(s, SOL_SOCKET, SO_ERROR, &error, &length) == 0 && error == 0;
    }
    close(s);
    return there;
}

bool ping(const std::string &host, int timeout_ms) {
    sockaddr_storage address{};
    socklen_t size;
    if (!find(host, 0, address, size) || address.ss_family != AF_INET) return false;
    struct Wait { SemaphoreHandle_t done = xSemaphoreCreateBinary(); bool there = false; } wait;
    esp_ping_config_t config = ESP_PING_DEFAULT_CONFIG();
    config.target_addr.type = IPADDR_TYPE_V4;
    config.target_addr.u_addr.ip4.addr = reinterpret_cast<sockaddr_in *>(&address)->sin_addr.s_addr;
    config.count = 1;
    config.timeout_ms = timeout_ms;
    config.task_stack_size = 3072;
    esp_ping_callbacks_t calls{};
    calls.cb_args = &wait;
    calls.on_ping_success = [](esp_ping_handle_t, void *wait) { static_cast<Wait *>(wait)->there = true; };
    calls.on_ping_end = [](esp_ping_handle_t, void *wait) { xSemaphoreGive(static_cast<Wait *>(wait)->done); };
    esp_ping_handle_t ping;
    if (esp_ping_new_session(&config, &calls, &ping) == ESP_OK) {
        esp_ping_start(ping);
        xSemaphoreTake(wait.done, portMAX_DELAY);
        esp_ping_delete_session(ping);
    }
    vSemaphoreDelete(wait.done);
    return wait.there;
}

}  // namespace softkey::platform
