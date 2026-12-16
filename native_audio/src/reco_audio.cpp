// C API wrappers around Engine. See include/reco_audio.h for the contract.
#include "reco_audio.h"

#include <jni.h>
#include <sys/statvfs.h>

#include "engine.h"
#include "player.h"

extern "C" {

int32_t reco_open_source(int32_t slot, int32_t deviceId, int32_t sampleRate,
                         int32_t channelCount) {
    return Engine::instance().openSource(slot, deviceId, sampleRate, channelCount);
}

int32_t reco_reopen_master(int32_t deviceId, int32_t channelCount) {
    return Engine::instance().reopenMaster(deviceId, channelCount);
}

void reco_close_source(int32_t slot) { Engine::instance().closeSource(slot); }
void reco_close(void) { Engine::instance().close(); }

int32_t reco_get_state(void) { return Engine::instance().state(); }
int32_t reco_get_source_channels(int32_t slot) { return Engine::instance().sourceChannels(slot); }
int32_t reco_get_source_session(int32_t slot) { return Engine::instance().sourceSession(slot); }
int32_t reco_get_sample_rate(void) { return Engine::instance().sampleRate(); }
int32_t reco_lost_sources(void) { return Engine::instance().lostSources(); }

void reco_set_strip_count(int32_t count) { Engine::instance().setStripCount(count); }
void reco_set_strip_input(int32_t strip, int32_t source, int32_t channel) {
    Engine::instance().setStripInput(strip, source, channel);
}
void reco_set_gain_db(int32_t strip, float gainDb) { Engine::instance().setGainDb(strip, gainDb); }
void reco_set_pan(int32_t strip, float pan) { Engine::instance().setPan(strip, pan); }
void reco_set_mute(int32_t strip, int32_t muted) { Engine::instance().setMute(strip, muted != 0); }
void reco_set_solo(int32_t strip, int32_t solo) { Engine::instance().setSolo(strip, solo != 0); }

void reco_read_master(float *peaks, int32_t *clips) { Engine::instance().readMaster(peaks, clips); }

int32_t reco_read_levels(float *peaks, int32_t *clips, int32_t maxChannels) {
    return Engine::instance().readLevels(peaks, clips, maxChannels);
}

int32_t reco_start_recording(const char *dir, const char *baseName, int32_t bitDepth,
                             int32_t fileMode) {
    if (!dir || !baseName) return -20;
    return Engine::instance().startRecording(dir, baseName, bitDepth, fileMode);
}

void reco_pause_recording(void) { Engine::instance().pauseRecording(); }
void reco_resume_recording(void) { Engine::instance().resumeRecording(); }
void reco_stop_recording(void) { Engine::instance().stopRecording(); }

int64_t reco_get_recorded_frames(void) { return Engine::instance().recordedFrames(); }
int64_t reco_get_dropped_frames(void) { return Engine::instance().droppedFrames(); }
int64_t reco_get_written_frames(void) { return Engine::instance().writtenFrames(); }
int32_t reco_get_write_error(void) { return Engine::instance().writeError(); }

int64_t reco_get_free_bytes(const char *path) {
    struct statvfs st {};
    if (!path || statvfs(path, &st) != 0) return -1;
    // f_bavail: blocks an unprivileged app may still use.
    return int64_t(st.f_bavail) * int64_t(st.f_frsize);
}

// Called by RecordingService when "Stop" is pressed in the notification: the
// Flutter UI may be gone by then (task swiped away), so this cannot go
// through Dart. The name is bound to the Kotlin package of the service.
JNIEXPORT void JNICALL
Java_com_example_flutter_1app_RecordingService_nativeStopRecording(JNIEnv *, jobject) {
    Engine::instance().stopRecording();
}

const char *reco_last_error(void) { return Engine::instance().lastError(); }

int32_t reco_player_load(const char *path) {
    if (!path) return -20;
    return Player::instance().load(path);
}
void reco_player_unload(void) { Player::instance().unload(); }
void reco_player_set_playing(int32_t playing) { Player::instance().setPlaying(playing != 0); }
int32_t reco_player_is_playing(void) { return Player::instance().playing() ? 1 : 0; }
void reco_player_seek(double frame) { Player::instance().seek(frame); }
void reco_player_scratch(int32_t held, double targetFrame) {
    Player::instance().scratch(held != 0, targetFrame);
}
void reco_player_set_feel(double followSeconds, double motorSeconds) {
    Player::instance().setFeel(followSeconds, motorSeconds);
}
double reco_player_get_position(void) { return Player::instance().position(); }
int64_t reco_player_get_length(void) { return Player::instance().length(); }
int32_t reco_player_get_sample_rate(void) { return Player::instance().sampleRate(); }
int32_t reco_player_start_capture(const char *path, int32_t bitDepth) {
    if (!path) return -20;
    return Player::instance().startCapture(path, bitDepth);
}
int64_t reco_player_stop_capture(void) { return Player::instance().stopCapture(); }
const char *reco_player_last_error(void) { return Player::instance().lastError(); }

}  // extern "C"
