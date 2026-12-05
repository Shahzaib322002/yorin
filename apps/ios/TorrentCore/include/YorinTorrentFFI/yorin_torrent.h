// Yorin for iOS: the torrent streaming library (apps/ios/TorrentCore, Rust). See src/lib.rs there.
//
// Every function blocks: call them off the main thread. Strings are NUL-terminated UTF-8.

#ifndef YORIN_TORRENT_H
#define YORIN_TORRENT_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// phase: 0 finding peers, 1 streaming, 2 complete, 3 paused, 4 failed.
typedef struct YorinTorrentStatus {
    int32_t phase;
    uint32_t peers;
    uint32_t seeders;
    uint64_t down_bps;
    uint64_t up_bps;
    /// Bytes of the chosen file on disk, and its length (0 until resolved).
    uint64_t have;
    uint64_t len;
    uint64_t uploaded;
} YorinTorrentStatus;

/// Sets the cache folder and empties it (call at launch). Nothing starts.
void yorin_torrent_init(const char *cache_dir);

/// Upload cap in KB/s (0: no upload) and cache cap in GB, for the next engine start.
void yorin_torrent_configure(uint32_t upload_kbps, uint32_t cache_gb);

/// Starts a torrent: returns its id (> 0) and writes the loopback URL into `out`; on failure returns 0 and writes
/// the reason. `sources` is newline-separated (Stremio `sources`, tracker URLs); `file_idx` < 0, `season` and
/// `episode` 0 mean none; `sources`, `filename` and `name` may be NULL.
uint64_t yorin_torrent_open(const char *info_hash, int64_t file_idx, const char *sources, const char *filename,
                            uint32_t season, uint32_t episode, const char *name, char *out, size_t out_len);

/// Ends a stream: the torrent and its data are removed.
void yorin_torrent_close(uint64_t id);

/// Ends every stream (the player closed); the engine stops a minute later unless another one opens.
void yorin_torrent_close_all(void);

/// Stops everything now and empties the cache.
void yorin_torrent_stop(void);

/// A stream's status; false when it isn't open. `error` (may be NULL) gets the failure reason, or "".
bool yorin_torrent_status(uint64_t id, YorinTorrentStatus *out, char *error, size_t error_len);

void yorin_torrent_pause_all(void);
void yorin_torrent_resume_all(void);

uint32_t yorin_torrent_active(void);
uint64_t yorin_torrent_cache_bytes(void);
/// Deletes the cache (everything but what is playing); returns the bytes freed.
uint64_t yorin_torrent_clear_cache(void);

#ifdef __cplusplus
}
#endif

#endif
