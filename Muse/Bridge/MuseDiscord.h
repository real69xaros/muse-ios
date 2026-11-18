// C interface of the Discord status bridge (MuseDiscord.cpp), visible to Swift through
// Muse-Bridging-Header.h.
#pragma once
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

int32_t muse_dc_version(void);
/// Starts the SDK client for the Discord application (once).
void muse_dc_start(uint64_t app_id);
/// Access token of the linked Discord account (from the Muse server; new one on refresh).
void muse_dc_token(const char* token);
/// Shows a song. start/end: unix seconds for the progress bar (0 = none); paused != 0 = paused.
void muse_dc_set(const char* title, const char* artist, const char* album, const char* cover, const char* logo,
                 const char* song_url, const char* artist_url, int64_t start, int64_t end, int32_t paused);
void muse_dc_clear(void);
/// 0 idle, 1 connecting, 2 ready, 3 error
int32_t muse_dc_state(void);
void muse_dc_stop(void);

#ifdef __cplusplus
}
#endif
