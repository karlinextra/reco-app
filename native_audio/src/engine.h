// Recording engine: one Oboe input stream, live meters, and a disk writer
// thread fed through a lock-free ring buffer.
//
// Threads:
//   control thread  - open/close/start/stop (the Dart UI isolate, via FFI)
//   audio thread    - onAudioReady(); real-time, must not lock, allocate or do IO
//   writer thread   - drains the ring buffer into WAV files while recording
#pragma once

#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <oboe/Oboe.h>

#include "reco_audio.h"
#include "ring_buffer.h"
#include "wav_writer.h"

class Engine : public oboe::AudioStreamDataCallback, public oboe::AudioStreamErrorCallback {
public:
    static Engine &instance();

    int open(int deviceId, int sampleRate, int channelCount);
    void close();

    int state() const { return state_.load(); }
    int channelCount() const { return channels_; }
    int sampleRate() const { return sampleRate_; }
    bool streamLost() const { return streamLost_.load(); }

    void setGainDb(int channel, float gainDb);
    void setMute(int channel, bool muted);
    void setSolo(int channel, bool solo);
    int readLevels(float *peaks, int32_t *clips, int maxChannels);

    int startRecording(const std::string &dir, const std::string &baseName, int bitDepth,
                       int fileMode);
    void pauseRecording();
    void resumeRecording();
    void stopRecording();

    int64_t recordedFrames() const { return recordedFrames_.load(); }
    int64_t droppedFrames() const { return droppedFrames_.load(); }
    const char *lastError() const { return lastError_.c_str(); }

    // oboe::AudioStreamDataCallback
    oboe::DataCallbackResult onAudioReady(oboe::AudioStream *stream, void *audioData,
                                          int32_t numFrames) override;
    // oboe::AudioStreamErrorCallback
    void onErrorAfterClose(oboe::AudioStream *stream, oboe::Result error) override;

private:
    Engine();
    void writerLoop();
    void drainToDisk(bool finalPass);
    void stopRecordingLocked();
    int fail(int code, const std::string &message);

    std::mutex controlMutex_;
    std::shared_ptr<oboe::AudioStream> stream_;
    int channels_ = 0;
    int sampleRate_ = 0;
    std::string lastError_;

    std::atomic<int> state_{RECO_STATE_CLOSED};
    std::atomic<bool> streamLost_{false};

    // Channel controls and meters, shared with the audio thread.
    std::atomic<float> gain_[RECO_MAX_CHANNELS];
    std::atomic<bool> mute_[RECO_MAX_CHANNELS];
    std::atomic<bool> solo_[RECO_MAX_CHANNELS];
    std::atomic<float> peak_[RECO_MAX_CHANNELS];
    std::atomic<bool> clip_[RECO_MAX_CHANNELS];

    // Recording path.
    RingBuffer ring_;
    std::vector<float> processed_;  // audio thread scratch, sized in open()
    std::atomic<int64_t> recordedFrames_{0};
    std::atomic<int64_t> droppedFrames_{0};

    std::thread writerThread_;
    std::atomic<bool> writerRunning_{false};
    std::vector<std::unique_ptr<WavWriter>> writers_;
    bool splitMono_ = false;
    std::vector<float> diskBuffer_;
    std::vector<float> monoBuffer_;
};
