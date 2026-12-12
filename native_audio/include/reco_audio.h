// Public C API of the Reco audio core. Called from Dart through dart:ffi
// (flutter_app/lib/audio/native_audio_engine.dart). Keep both files in sync.
//
// Threading: every function may be called from any thread, but calls must not
// overlap (the Dart side calls them from the UI isolate only).
#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define RECO_EXPORT __attribute__((visibility("default")))

#define RECO_MAX_CHANNELS 32

// Recording state, returned by reco_get_state().
enum {
    RECO_STATE_CLOSED = 0,    // no input stream
    RECO_STATE_READY = 1,     // stream running, meters live, not recording
    RECO_STATE_RECORDING = 2,
    RECO_STATE_PAUSED = 3,
};

// File layout, passed to reco_start_recording().
enum {
    RECO_FILES_INTERLEAVED = 0,  // one WAV with all channels
    RECO_FILES_SPLIT_MONO = 1,   // one mono WAV per channel: <base>_ch1.wav ...
};

// Opens and starts the input stream. deviceId 0 = system default, otherwise an
// android.media.AudioDeviceInfo id. sampleRate 0 = device native rate.
// Returns 0 on success, negative on failure (see reco_last_error()).
RECO_EXPORT int32_t reco_open(int32_t deviceId, int32_t sampleRate, int32_t channelCount);
RECO_EXPORT void reco_close(void);

RECO_EXPORT int32_t reco_get_state(void);
// Actual values negotiated with the device; 0 when closed.
RECO_EXPORT int32_t reco_get_channel_count(void);
RECO_EXPORT int32_t reco_get_sample_rate(void);
// 1 if the stream was lost (device unplugged) since the last reco_open().
RECO_EXPORT int32_t reco_stream_lost(void);

// Per-channel trim in dB (-60..+24), mute and solo. They affect both the
// meters and what is written to disk.
RECO_EXPORT void reco_set_gain_db(int32_t channel, float gainDb);
RECO_EXPORT void reco_set_mute(int32_t channel, int32_t muted);
RECO_EXPORT void reco_set_solo(int32_t channel, int32_t solo);

// Copies per-channel linear peak (0..1+) and clip flags since the previous
// call, then resets them. Returns the number of channels written.
RECO_EXPORT int32_t reco_read_levels(float *peaks, int32_t *clips, int32_t maxChannels);

// Starts writing WAV files into directory `dir` named `baseName`.wav (or
// `baseName`_chN.wav). bitDepth: 16, 24 or 32 (32 = float).
// Returns 0 on success, negative on failure.
RECO_EXPORT int32_t reco_start_recording(const char *dir, const char *baseName,
                                         int32_t bitDepth, int32_t fileMode);
RECO_EXPORT void reco_pause_recording(void);
RECO_EXPORT void reco_resume_recording(void);
// Stops, drains the buffer and finalises the WAV headers. Blocks briefly.
RECO_EXPORT void reco_stop_recording(void);

// Frames captured into the current/last take (pauses excluded).
RECO_EXPORT int64_t reco_get_recorded_frames(void);
// Frames dropped because the disk writer could not keep up.
RECO_EXPORT int64_t reco_get_dropped_frames(void);

// Human readable description of the last failure. Valid until the next call.
RECO_EXPORT const char *reco_last_error(void);

// ---------------------------------------------------------------------------
// Sample player (the editor's transport and jog). Independent of the input
// stream above. Plays one WAV file written by this app (mono or stereo).

// Loads `path` and opens the output stream, paused at frame 0.
// Returns 0 on success, negative on failure (see reco_player_last_error()).
RECO_EXPORT int32_t reco_player_load(const char *path);
RECO_EXPORT void reco_player_unload(void);

// Motor on / off. The platter has mass: speed ramps over ~0.1 s. Playback
// stops by itself at the end of the file.
RECO_EXPORT void reco_player_set_playing(int32_t playing);
RECO_EXPORT int32_t reco_player_is_playing(void);
RECO_EXPORT void reco_player_seek(double frame);

// held = 1: a finger is on the platter; the audio follows `targetFrame`
// (fractional, may move backwards) and stands still when it does.
// held = 0: the finger left; the motor takes over again.
RECO_EXPORT void reco_player_scratch(int32_t held, double targetFrame);

// How the platter answers. followSeconds: time to catch up with the finger
// (small = tight vinyl, large = heavy tape reel). motorSeconds: time for the
// motor to bring it back to speed after a release or on play / pause.
RECO_EXPORT void reco_player_set_feel(double followSeconds, double motorSeconds);

// Current position in frames, and the file's length and sample rate.
RECO_EXPORT double reco_player_get_position(void);
RECO_EXPORT int64_t reco_player_get_length(void);
RECO_EXPORT int32_t reco_player_get_sample_rate(void);

// Records everything the player outputs (silence included) into a WAV at
// `path`, with the loaded file's rate and channel count. bitDepth: 16/24/32.
RECO_EXPORT int32_t reco_player_start_capture(const char *path, int32_t bitDepth);
// Finalises the file and returns the number of frames written.
RECO_EXPORT int64_t reco_player_stop_capture(void);

RECO_EXPORT const char *reco_player_last_error(void);

#ifdef __cplusplus
}
#endif
