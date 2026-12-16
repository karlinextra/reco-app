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

// Channels of one input device.
#define RECO_MAX_CHANNELS 32
// Input devices open at once. Source 0 is the clock master.
#define RECO_MAX_SOURCES 4
// Mixer strips.
#define RECO_MAX_STRIPS 16

// Recording state, returned by reco_get_state().
enum {
    RECO_STATE_CLOSED = 0,    // no input stream
    RECO_STATE_READY = 1,     // stream running, meters live, not recording
    RECO_STATE_RECORDING = 2,
    RECO_STATE_PAUSED = 3,
};

// File layout, passed to reco_start_recording().
enum {
    RECO_FILES_MIX = 0,     // one stereo WAV: the master, gain and pan applied
    RECO_FILES_TRACKS = 1,  // one mono WAV per strip, after gain, before pan:
                            // <base>_ch1.wav ...
};

// Disk errors of a take, returned by reco_get_write_error().
enum {
    RECO_WRITE_OK = 0,
    RECO_WRITE_DISK_FULL = 1,  // ENOSPC / EDQUOT
    RECO_WRITE_FAILED = 2,     // any other write error
};

// The engine is a small mixer: sources (input devices) feed strips, strips
// are summed into a stereo master.
//
// Opens and starts an input stream in `slot`. deviceId 0 = system default,
// otherwise an android.media.AudioDeviceInfo id.
// Slot 0 is the master: opening it closes every other source, and its rate
// (sampleRate 0 = device native) becomes the rate of the session. Slots 1..
// run at that rate and are resampled to follow the master's clock; their
// sampleRate argument is ignored.
// Returns 0 on success, negative on failure (see reco_last_error()).
RECO_EXPORT int32_t reco_open_source(int32_t slot, int32_t deviceId, int32_t sampleRate,
                                     int32_t channelCount);
// Reopens the master (slot 0) after reco_lost_sources() reported it lost,
// at the session's rate, without stopping a take: recording goes on and the
// time without input is added to reco_get_dropped_frames(). Other sources are
// left as they are. Returns 0 on success, negative on failure.
RECO_EXPORT int32_t reco_reopen_master(int32_t deviceId, int32_t channelCount);
// Closes one of the sources 1.. (the master is closed by reco_close()).
RECO_EXPORT void reco_close_source(int32_t slot);
RECO_EXPORT void reco_close(void);

RECO_EXPORT int32_t reco_get_state(void);
// Channels negotiated with the device in `slot`; 0 when it is not open.
RECO_EXPORT int32_t reco_get_source_channels(int32_t slot);
// Rate of the session; 0 when closed.
// Android audio session id of the source's stream, or -1 when the source is
// closed or the system gave it none (before Android 9).
RECO_EXPORT int32_t reco_get_source_session(int32_t slot);
RECO_EXPORT int32_t reco_get_sample_rate(void);
// Bit n is set if source n lost its device (unplugged) since it was opened.
RECO_EXPORT int32_t reco_lost_sources(void);

// Mixer strips, 0 .. count-1. A strip takes `channel` of `source`; a source
// that is not open (or source -1) gives silence.
RECO_EXPORT void reco_set_strip_count(int32_t count);
RECO_EXPORT void reco_set_strip_input(int32_t strip, int32_t source, int32_t channel);
// Trim in dB (-60..+24), pan (-1 left .. +1 right, constant power), mute and
// solo. They affect the meters and what is written to disk.
RECO_EXPORT void reco_set_gain_db(int32_t strip, float gainDb);
RECO_EXPORT void reco_set_pan(int32_t strip, float pan);
RECO_EXPORT void reco_set_mute(int32_t strip, int32_t muted);
RECO_EXPORT void reco_set_solo(int32_t strip, int32_t solo);

// Copies per-strip linear peak (0..1+, after gain) and clip flags since the
// previous call, then resets them. Returns the number of strips written.
RECO_EXPORT int32_t reco_read_levels(float *peaks, int32_t *clips, int32_t maxStrips);
// The same for the master: peaks[2] and clips[2] are left, right.
RECO_EXPORT void reco_read_master(float *peaks, int32_t *clips);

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
// Frames that reached the take's files. Equal to reco_get_recorded_frames()
// once a take has stopped, unless the disk failed; then it is what the files
// really hold.
RECO_EXPORT int64_t reco_get_written_frames(void);
// Why the disk stopped taking the current (or last) take, RECO_WRITE_*.
// Set by the writer thread; the take keeps running until it is stopped, but
// nothing more reaches the files.
RECO_EXPORT int32_t reco_get_write_error(void);
// Free bytes on the file system holding `path`, or -1 if it cannot be read.
RECO_EXPORT int64_t reco_get_free_bytes(const char *path);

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
