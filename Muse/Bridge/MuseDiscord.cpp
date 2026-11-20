// Discord status on iPhone (Discord Social SDK + an account linked through the Muse server).
// The same bridge as the Windows app (muse-desktop/native/muse_discord.cpp): one worker thread
// owns the discordpp::Client; Swift calls the C functions declared in MuseDiscord.h.
#define DISCORDPP_IMPLEMENTATION
#include <discord_partner_sdk/discordpp.h>
#include "MuseDiscord.h"

#include <atomic>
#include <chrono>
#include <cstdint>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <thread>

#define EXPORT extern "C"

namespace {

struct Song {
    std::string title, artist, album, cover, logo, songUrl, artistUrl;
    int64_t start = 0, end = 0;
    bool paused = false;
};

std::mutex mu;
std::optional<Song> wanted;
bool dirty = false;
std::string pendingToken;  // new access token to hand to the SDK
std::atomic<bool> running{false};
std::atomic<int> state{0};  // 0 idle, 1 connecting, 2 ready, 3 error
uint64_t appId = 0;
std::thread worker;

std::string fit(std::string s) {
    if (s.size() > 128) {
        s.resize(128);
        while (!s.empty() && (static_cast<unsigned char>(s.back()) & 0xC0) == 0x80) s.pop_back();
        if (!s.empty() && (static_cast<unsigned char>(s.back()) & 0x80)) s.pop_back();
    }
    while (s.size() < 2) s += ' ';
    return s;
}
bool okUrl(const std::string& u) { return u.rfind("http", 0) == 0 && u.size() <= 256; }

void applyPresence(discordpp::Client& client, const std::optional<Song>& s) {
    if (!s) {
        client.ClearRichPresence();
        return;
    }
    discordpp::Activity a;
    // without a name Discord shows "Listening to game" (it defaults to "the current game")
    a.SetName("Muse");
    a.SetType(discordpp::ActivityTypes::Listening);
    a.SetStatusDisplayType(discordpp::StatusDisplayTypes::Details);
    a.SetDetails(fit(s->title));
    a.SetState(fit(s->paused ? "⏸ " + s->artist : s->artist));
    if (okUrl(s->songUrl)) a.SetDetailsUrl(s->songUrl);
    if (okUrl(s->artistUrl)) a.SetStateUrl(s->artistUrl);
    discordpp::ActivityAssets as;
    const std::string& big = okUrl(s->cover) ? s->cover : s->logo;
    if (okUrl(big)) {
        as.SetLargeImage(big);
        as.SetLargeText(fit(s->album.empty() ? s->title : s->album));
        if (okUrl(s->songUrl)) as.SetLargeUrl(s->songUrl);
    }
    if (okUrl(s->logo)) {
        as.SetSmallImage(s->logo);
        as.SetSmallText(s->paused ? "Muse (paused)" : "Muse");
    }
    a.SetAssets(as);
    if (!s->paused && s->start > 0) {
        discordpp::ActivityTimestamps ts;
        ts.SetStart(static_cast<uint64_t>(s->start));
        if (s->end > s->start) ts.SetEnd(static_cast<uint64_t>(s->end));
        a.SetTimestamps(ts);
    }
    client.UpdateRichPresence(a, [](const discordpp::ClientResult&) {});
}

void run() {
    auto client = std::make_shared<discordpp::Client>();
    client->SetApplicationId(appId);
    client->SetStatusChangedCallback([](discordpp::Client::Status s, discordpp::Client::Error e, int32_t) {
        if (s == discordpp::Client::Status::Ready) {
            state = 2;
            std::lock_guard<std::mutex> g(mu);
            dirty = true;  // (re)send the current song once connected
        } else if (e != discordpp::Client::Error::None) {
            state = 3;
        } else if (s == discordpp::Client::Status::Connecting || s == discordpp::Client::Status::Connected) {
            if (state != 2) state = 1;
        }
    });
    bool connected = false;
    auto last = std::chrono::steady_clock::now() - std::chrono::seconds(10);
    while (running.load()) {
        discordpp::RunCallbacks();
        std::string tok;
        std::optional<Song> s;
        bool go = false;
        {
            std::lock_guard<std::mutex> g(mu);
            tok.swap(pendingToken);
            if (state == 2 && dirty && std::chrono::steady_clock::now() - last > std::chrono::seconds(2)) {
                s = wanted;
                dirty = false;
                go = true;
            }
        }
        if (!tok.empty()) {
            bool first = !connected;
            connected = true;
            if (first) state = 1;
            client->UpdateToken(discordpp::AuthorizationTokenType::Bearer, tok, [client, first](discordpp::ClientResult r) {
                if (!r.Successful()) state = 3;
                else if (first) client->Connect();
            });
        }
        if (go) {
            applyPresence(*client, s);
            last = std::chrono::steady_clock::now();
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(50));
    }
    client->ClearRichPresence();
    for (int i = 0; i < 20; i++) {
        discordpp::RunCallbacks();
        std::this_thread::sleep_for(std::chrono::milliseconds(25));
    }
    client->Disconnect();
    for (int i = 0; i < 20; i++) {
        discordpp::RunCallbacks();
        std::this_thread::sleep_for(std::chrono::milliseconds(25));
    }
}

}  // namespace

/// Bridge version, so Muse can refuse a mismatched DLL.
EXPORT int32_t muse_dc_version() { return 1; }

EXPORT void muse_dc_start(uint64_t id) {
    if (running.exchange(true)) return;
    appId = id;
    worker = std::thread(run);
}

/// New or refreshed access token (the server refreshes it; Muse passes it on).
EXPORT void muse_dc_token(const char* token) {
    std::lock_guard<std::mutex> g(mu);
    pendingToken = token ? token : "";
}

EXPORT void muse_dc_set(const char* title, const char* artist, const char* album, const char* cover, const char* logo,
                        const char* songUrl, const char* artistUrl, int64_t start, int64_t end, int32_t paused) {
    auto z = [](const char* p) { return std::string(p ? p : ""); };
    Song s{z(title), z(artist), z(album), z(cover), z(logo), z(songUrl), z(artistUrl), start, end, paused != 0};
    std::lock_guard<std::mutex> g(mu);
    wanted = s;
    dirty = true;
}

EXPORT void muse_dc_clear() {
    std::lock_guard<std::mutex> g(mu);
    wanted.reset();
    dirty = true;
}

/// 0 idle, 1 connecting, 2 ready, 3 error
EXPORT int32_t muse_dc_state() { return state.load(); }

/// Clears the status and disconnects (sign-out, unlink, app exit).
EXPORT void muse_dc_stop() {
    if (!running.exchange(false)) return;
    if (worker.joinable()) worker.join();
    state = 0;
}
