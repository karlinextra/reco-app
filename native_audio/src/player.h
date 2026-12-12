// Sample player for the editor: plays one WAV file through an Oboe output
// stream with a turntable model on top (the "jog"), and can capture what it
// plays into a new WAV file.
//
// Threads:
//   control thread  - load/unload/play/scratch/capture (the Dart UI isolate)
//   audio thread    - onAudioReady(); real-time, must not lock, allocate or do IO
//   writer thread   - drains captured audio to disk while a capture runs
#pragma once

#include <atomic>
#include <memory>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#include <oboe/Oboe.h>

#include "ring_buffer.h"
#include "wav_writer.h"

class Player : public oboe::AudioStreamDataCallback, public oboe::AudioStreamErrorCallback {
public:
    static Player &instance();

    // Maps `path` (a WAV written by this app) and opens the output stream.
    int load(const std::string &path);
    void unload();

    void setPlaying(bool playing);
    bool playing() const { return playing_.load(); }
    void seek(double frame);
    // held: a finger is on the platter and the audio follows targetFrame.
    // Released, the platter spins back up to normal speed (or to rest).
    void scratch(bool held, double targetFrame);
    // How the platter answers: seconds to catch up with the finger, and
    // seconds for the motor to bring it back to speed.
    void setFeel(double followSeconds, double motorSeconds);

    double position() const { return position_.load(); }
    int64_t length() const { return frames_; }
    int sampleRate() const { return sampleRate_; }

    int startCapture(const std::string &path, int bitDepth);
    // Returns the number of frames written.
    int64_t stopCapture();

    const char *lastError() const { return lastError_.c_str(); }

    oboe::DataCallbackResult onAudioReady(oboe::AudioStream *stream, void *audioData,
                                          int32_t numFrames) override;
    void onErrorAfterClose(oboe::AudioStream *stream, oboe::Result error) override;

private:
    int openStream();
    void closeStream();
    void unloadLocked();
    int64_t stopCaptureLocked();
    void writerLoop();
    void drainToDisk();
    float sampleAt(int64_t frame, int channel) const;
    int fail(int code, const std::string &message);

    std::mutex controlMutex_;
    std::shared_ptr<oboe::AudioStream> stream_;
    std::string lastError_;

    // The mapped file. Written by the control thread only while the stream
    // is closed, so the audio thread reads it without synchronisation.
    void *map_ = nullptr;
    size_t mapSize_ = 0;
    const uint8_t *data_ = nullptr;
    int64_t frames_ = 0;
    int channels_ = 0;
    int sampleRate_ = 0;
    int bitDepth_ = 0;

    // Control -> audio thread.
    std::atomic<bool> playing_{false};
    std::atomic<bool> held_{false};
    std::atomic<double> target_{0.0};
    std::atomic<double> seekRequest_{-1.0};
    std::atomic<bool> streamLost_{false};
    std::atomic<double> followSeconds_{0.012};
    std::atomic<double> motorSeconds_{0.09};
    // Audio -> control thread.
    std::atomic<double> position_{0.0};

    // Owned by the audio thread.
    double pos_ = 0.0;
    double rate_ = 0.0;
    // Glide between the finger positions reported by touch events.
    bool gliding_ = false;
    double glidePos_ = 0.0;
    double glideTo_ = 0.0;
    int64_t glideLeft_ = 0;
    int64_t sinceTarget_ = 0;

    // Capture path.
    std::atomic<bool> capturing_{false};
    RingBuffer ring_;
    std::thread writerThread_;
    std::atomic<bool> writerRunning_{false};
    std::unique_ptr<WavWriter> writer_;
    std::vector<float> diskBuffer_;
    std::atomic<int64_t> capturedFrames_{0};
};
