#include "engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>

#include <android/log.h>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "reco_audio", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "reco_audio", __VA_ARGS__)

namespace {

// Frames processed per inner loop of the audio callback (scratch buffer size).
const int kChunkFrames = 512;
// Seconds of audio the ring buffer can hold while the disk stalls.
const int kRingSeconds = 4;
// A sample at or above this level counts as clipped.
const float kClipLevel = 0.999f;
// How often the WAV headers are refreshed while recording.
const auto kHeaderFlushInterval = std::chrono::seconds(2);

}  // namespace

Engine &Engine::instance() {
    static Engine engine;
    return engine;
}

Engine::Engine() {
    for (int ch = 0; ch < RECO_MAX_CHANNELS; ++ch) {
        gain_[ch].store(1.0f);
        mute_[ch].store(false);
        solo_[ch].store(false);
        peak_[ch].store(0.0f);
        clip_[ch].store(false);
    }
}

int Engine::fail(int code, const std::string &message) {
    lastError_ = message;
    LOGE("%s", message.c_str());
    return code;
}

int Engine::open(int deviceId, int sampleRate, int channelCount) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (state_.load() >= RECO_STATE_RECORDING) stopRecordingLocked();
    if (stream_) {
        stream_->stop();
        stream_->close();
        stream_.reset();
    }
    state_.store(RECO_STATE_CLOSED);
    streamLost_.store(false);

    channelCount = std::max(1, std::min(channelCount, RECO_MAX_CHANNELS));

    oboe::AudioStreamBuilder builder;
    builder.setDirection(oboe::Direction::Input)
        ->setFormat(oboe::AudioFormat::Float)
        ->setFormatConversionAllowed(true)
        ->setChannelCount(channelCount)
        ->setSampleRate(sampleRate > 0 ? sampleRate : oboe::kUnspecified)
        ->setSampleRateConversionQuality(oboe::SampleRateConversionQuality::Medium)
        ->setDeviceId(deviceId > 0 ? deviceId : oboe::kUnspecified)
        // Recording wants stability, not minimum latency: bigger buffers, fewer glitches.
        ->setPerformanceMode(oboe::PerformanceMode::None)
        ->setSharingMode(oboe::SharingMode::Shared)
        // No AGC / noise suppression: we want the raw signal.
        ->setInputPreset(oboe::InputPreset::Unprocessed)
        ->setDataCallback(this)
        ->setErrorCallback(this);

    oboe::Result result = builder.openStream(stream_);
    if (result != oboe::Result::OK) {
        // Some devices reject the Unprocessed preset; retry with the default one.
        builder.setInputPreset(oboe::InputPreset::Generic);
        result = builder.openStream(stream_);
    }
    if (result != oboe::Result::OK) {
        stream_.reset();
        return fail(-1, std::string("Cannot open input stream: ") + oboe::convertToText(result));
    }

    channels_ = stream_->getChannelCount();
    sampleRate_ = stream_->getSampleRate();
    if (channels_ < 1 || channels_ > RECO_MAX_CHANNELS) {
        stream_->close();
        stream_.reset();
        return fail(-2, "Unsupported channel count");
    }

    for (int ch = 0; ch < RECO_MAX_CHANNELS; ++ch) {
        peak_[ch].store(0.0f);
        clip_[ch].store(false);
    }
    processed_.assign(size_t(kChunkFrames) * channels_, 0.0f);
    ring_.reset(size_t(sampleRate_) * channels_ * kRingSeconds);

    result = stream_->requestStart();
    if (result != oboe::Result::OK) {
        stream_->close();
        stream_.reset();
        return fail(-3, std::string("Cannot start input stream: ") + oboe::convertToText(result));
    }

    state_.store(RECO_STATE_READY);
    LOGI("Input stream open: device=%d rate=%d channels=%d", deviceId, sampleRate_, channels_);
    return 0;
}

void Engine::close() {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (state_.load() >= RECO_STATE_RECORDING) stopRecordingLocked();
    if (stream_) {
        stream_->stop();
        stream_->close();
        stream_.reset();
    }
    state_.store(RECO_STATE_CLOSED);
    channels_ = 0;
    sampleRate_ = 0;
}

void Engine::setGainDb(int channel, float gainDb) {
    if (channel < 0 || channel >= RECO_MAX_CHANNELS) return;
    gainDb = std::max(-60.0f, std::min(24.0f, gainDb));
    gain_[channel].store(std::pow(10.0f, gainDb / 20.0f));
}

void Engine::setMute(int channel, bool muted) {
    if (channel >= 0 && channel < RECO_MAX_CHANNELS) mute_[channel].store(muted);
}

void Engine::setSolo(int channel, bool solo) {
    if (channel >= 0 && channel < RECO_MAX_CHANNELS) solo_[channel].store(solo);
}

int Engine::readLevels(float *peaks, int32_t *clips, int maxChannels) {
    const int count = std::min(channels_, maxChannels);
    for (int ch = 0; ch < count; ++ch) {
        peaks[ch] = peak_[ch].exchange(0.0f);
        clips[ch] = clip_[ch].exchange(false) ? 1 : 0;
    }
    return count;
}

// Real-time audio thread. No locks, no allocation, no IO.
oboe::DataCallbackResult Engine::onAudioReady(oboe::AudioStream *, void *audioData,
                                              int32_t numFrames) {
    const float *input = static_cast<const float *>(audioData);
    const int channels = channels_;

    float gains[RECO_MAX_CHANNELS];
    bool anySolo = false;
    for (int ch = 0; ch < channels; ++ch) anySolo = anySolo || solo_[ch].load(std::memory_order_relaxed);
    for (int ch = 0; ch < channels; ++ch) {
        const bool silent = mute_[ch].load(std::memory_order_relaxed) ||
                            (anySolo && !solo_[ch].load(std::memory_order_relaxed));
        gains[ch] = silent ? 0.0f : gain_[ch].load(std::memory_order_relaxed);
    }

    float peaks[RECO_MAX_CHANNELS] = {0};
    const bool recording = state_.load(std::memory_order_relaxed) == RECO_STATE_RECORDING;

    for (int32_t offset = 0; offset < numFrames; offset += kChunkFrames) {
        const int frames = std::min<int32_t>(kChunkFrames, numFrames - offset);
        const float *in = input + size_t(offset) * channels;
        float *out = processed_.data();
        for (int f = 0; f < frames; ++f) {
            for (int ch = 0; ch < channels; ++ch) {
                const float s = *in++ * gains[ch];
                *out++ = s;
                const float a = std::fabs(s);
                if (a > peaks[ch]) peaks[ch] = a;
            }
        }
        if (recording) {
            if (ring_.write(processed_.data(), size_t(frames) * channels)) {
                recordedFrames_.fetch_add(frames, std::memory_order_relaxed);
            } else {
                droppedFrames_.fetch_add(frames, std::memory_order_relaxed);
            }
        }
    }

    for (int ch = 0; ch < channels; ++ch) {
        if (peaks[ch] > peak_[ch].load(std::memory_order_relaxed)) {
            peak_[ch].store(peaks[ch], std::memory_order_relaxed);
        }
        if (peaks[ch] >= kClipLevel) clip_[ch].store(true, std::memory_order_relaxed);
    }
    return oboe::DataCallbackResult::Continue;
}

void Engine::onErrorAfterClose(oboe::AudioStream *, oboe::Result error) {
    // Typically the device was unplugged. The UI polls streamLost(), stops the
    // take (which finalises the files) and reopens a stream.
    LOGE("Input stream lost: %s", oboe::convertToText(error));
    streamLost_.store(true);
}

int Engine::startRecording(const std::string &dir, const std::string &baseName, int bitDepth,
                           int fileMode) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (state_.load() == RECO_STATE_CLOSED) return fail(-10, "Input stream is not open");
    if (state_.load() != RECO_STATE_READY) return fail(-11, "Already recording");
    if (bitDepth != 16 && bitDepth != 24 && bitDepth != 32) return fail(-12, "Unsupported bit depth");

    splitMono_ = fileMode == RECO_FILES_SPLIT_MONO;
    writers_.clear();
    const int fileCount = splitMono_ ? channels_ : 1;
    for (int i = 0; i < fileCount; ++i) {
        std::string path = dir + "/" + baseName;
        if (splitMono_) path += "_ch" + std::to_string(i + 1);
        path += ".wav";
        auto writer = std::make_unique<WavWriter>();
        if (!writer->open(path, sampleRate_, splitMono_ ? 1 : channels_, bitDepth)) {
            writers_.clear();
            return fail(-13, "Cannot create file: " + path);
        }
        writers_.push_back(std::move(writer));
    }

    diskBuffer_.assign(size_t(sampleRate_) * channels_ / 4, 0.0f);  // 250 ms
    monoBuffer_.assign(diskBuffer_.size() / channels_, 0.0f);
    ring_.reset(size_t(sampleRate_) * channels_ * kRingSeconds);
    recordedFrames_.store(0);
    droppedFrames_.store(0);

    writerRunning_.store(true);
    writerThread_ = std::thread(&Engine::writerLoop, this);
    state_.store(RECO_STATE_RECORDING);
    LOGI("Recording started: %s/%s (%d-bit, %s)", dir.c_str(), baseName.c_str(), bitDepth,
         splitMono_ ? "split mono" : "interleaved");
    return 0;
}

void Engine::pauseRecording() {
    int expected = RECO_STATE_RECORDING;
    state_.compare_exchange_strong(expected, RECO_STATE_PAUSED);
}

void Engine::resumeRecording() {
    int expected = RECO_STATE_PAUSED;
    state_.compare_exchange_strong(expected, RECO_STATE_RECORDING);
}

void Engine::stopRecording() {
    std::lock_guard<std::mutex> lock(controlMutex_);
    stopRecordingLocked();
}

void Engine::stopRecordingLocked() {
    if (state_.load() < RECO_STATE_RECORDING) return;
    // Stop feeding the ring buffer, then let the writer drain what is left.
    state_.store(RECO_STATE_READY);
    writerRunning_.store(false);
    if (writerThread_.joinable()) writerThread_.join();
    for (auto &writer : writers_) writer->close();
    writers_.clear();
    LOGI("Recording stopped: %lld frames, %lld dropped", (long long)recordedFrames_.load(),
         (long long)droppedFrames_.load());
}

void Engine::writerLoop() {
    auto lastFlush = std::chrono::steady_clock::now();
    while (writerRunning_.load()) {
        drainToDisk(false);
        const auto now = std::chrono::steady_clock::now();
        if (now - lastFlush >= kHeaderFlushInterval) {
            for (auto &writer : writers_) writer->flushHeader();
            lastFlush = now;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    drainToDisk(true);
}

void Engine::drainToDisk(bool finalPass) {
    const size_t channels = size_t(channels_);
    for (;;) {
        // Only whole frames: the producer always writes whole frames.
        size_t available = ring_.availableToRead() / channels * channels;
        if (available == 0) return;
        const size_t count = ring_.read(diskBuffer_.data(), std::min(available, diskBuffer_.size()));
        const size_t frames = count / channels;
        if (splitMono_) {
            for (size_t ch = 0; ch < channels; ++ch) {
                for (size_t f = 0; f < frames; ++f) monoBuffer_[f] = diskBuffer_[f * channels + ch];
                writers_[ch]->write(monoBuffer_.data(), frames);
            }
        } else {
            writers_[0]->write(diskBuffer_.data(), frames);
        }
        if (!finalPass && count < diskBuffer_.size()) return;
    }
}
