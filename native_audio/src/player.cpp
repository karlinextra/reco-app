#include "player.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>

#include <android/log.h>
#include <fcntl.h>
#include <sys/mman.h>
#include <sys/stat.h>
#include <unistd.h>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "reco_audio", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "reco_audio", __VA_ARGS__)

namespace {

// Size of the header written by WavWriter; the samples start right after it.
const size_t kWavHeaderSize = 68;

// While a finger holds the platter the audio chases the finger's position.
// It aims to close the gap in kFollowSeconds; shorter is tighter but passes
// the jitter of touch events (which arrive at ~60-120 Hz) into the sound.
const double kFollowSeconds = 0.025;
// Smoothing of the speed itself while held, and the mass of the platter when
// the motor takes over again (spin-up after a scratch, run-down on pause).
const double kHandSmoothSeconds = 0.006;
const double kMotorSmoothSeconds = 0.09;
// A hand cannot move a record much faster than this multiple of normal speed.
const double kMaxRate = 12.0;
// Below this speed the platter counts as stopped and outputs silence.
const double kSilentRate = 1e-4;

const int kCaptureRingSeconds = 4;

double smoothingCoeff(double seconds, int sampleRate) {
    return 1.0 - std::exp(-1.0 / (seconds * sampleRate));
}

}  // namespace

Player &Player::instance() {
    static Player player;
    return player;
}

int Player::fail(int code, const std::string &message) {
    lastError_ = message;
    LOGE("%s", message.c_str());
    return code;
}

int Player::load(const std::string &path) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    unloadLocked();

    const int fd = ::open(path.c_str(), O_RDONLY);
    if (fd < 0) return fail(-30, "Cannot open " + path);
    struct stat st {};
    if (fstat(fd, &st) != 0 || size_t(st.st_size) <= kWavHeaderSize) {
        ::close(fd);
        return fail(-31, "Not a Reco WAV file: " + path);
    }
    void *map = mmap(nullptr, size_t(st.st_size), PROT_READ, MAP_PRIVATE, fd, 0);
    ::close(fd);
    if (map == MAP_FAILED) return fail(-32, "Cannot map " + path);

    const uint8_t *bytes = static_cast<const uint8_t *>(map);
    uint16_t channels, bits;
    uint32_t rate;
    std::memcpy(&channels, bytes + 22, 2);
    std::memcpy(&rate, bytes + 24, 4);
    std::memcpy(&bits, bytes + 34, 2);
    const bool known = std::memcmp(bytes, "RIFF", 4) == 0 && std::memcmp(bytes + 8, "WAVE", 4) == 0 &&
                       std::memcmp(bytes + 60, "data", 4) == 0;
    if (!known || channels < 1 || channels > 2 || rate == 0 ||
        (bits != 16 && bits != 24 && bits != 32)) {
        munmap(map, size_t(st.st_size));
        return fail(-31, "Not a playable Reco WAV file: " + path);
    }

    map_ = map;
    mapSize_ = size_t(st.st_size);
    data_ = bytes + kWavHeaderSize;
    channels_ = channels;
    sampleRate_ = int(rate);
    bitDepth_ = bits;
    frames_ = int64_t((mapSize_ - kWavHeaderSize) / (size_t(bits / 8) * channels));
    // Start reading the file in now, so the audio thread rarely waits for it.
    madvise(map_, mapSize_, MADV_WILLNEED);

    pos_ = 0.0;
    rate_ = 0.0;
    position_.store(0.0);
    playing_.store(false);
    held_.store(false);
    seekRequest_.store(-1.0);

    const int result = openStream();
    if (result != 0) {
        unloadLocked();
        return result;
    }
    LOGI("Player loaded: %lld frames, %d Hz, %d ch, %d-bit", (long long)frames_, sampleRate_,
         channels_, bitDepth_);
    return 0;
}

int Player::openStream() {
    closeStream();
    oboe::AudioStreamBuilder builder;
    builder.setDirection(oboe::Direction::Output)
        ->setFormat(oboe::AudioFormat::Float)
        ->setFormatConversionAllowed(true)
        ->setChannelCount(channels_)
        ->setChannelConversionAllowed(true)
        // Run at the file's rate; Oboe resamples for the device if needed.
        ->setSampleRate(sampleRate_)
        ->setSampleRateConversionQuality(oboe::SampleRateConversionQuality::Medium)
        // The jog has to answer the finger: ask for the fast path.
        ->setPerformanceMode(oboe::PerformanceMode::LowLatency)
        ->setSharingMode(oboe::SharingMode::Shared)
        ->setUsage(oboe::Usage::Media)
        ->setContentType(oboe::ContentType::Music)
        ->setDataCallback(this)
        ->setErrorCallback(this);
    oboe::Result result = builder.openStream(stream_);
    if (result != oboe::Result::OK) {
        stream_.reset();
        return fail(-33, std::string("Cannot open output stream: ") + oboe::convertToText(result));
    }
    if (stream_->getChannelCount() != channels_) {
        closeStream();
        return fail(-34, "Output channel layout is not supported");
    }
    streamLost_.store(false);
    result = stream_->requestStart();
    if (result != oboe::Result::OK) {
        closeStream();
        return fail(-35, std::string("Cannot start output stream: ") + oboe::convertToText(result));
    }
    return 0;
}

void Player::closeStream() {
    if (!stream_) return;
    stream_->stop();
    stream_->close();
    stream_.reset();
}

void Player::unload() {
    std::lock_guard<std::mutex> lock(controlMutex_);
    unloadLocked();
}

void Player::unloadLocked() {
    stopCaptureLocked();
    closeStream();
    playing_.store(false);
    held_.store(false);
    if (map_) munmap(map_, mapSize_);
    map_ = nullptr;
    mapSize_ = 0;
    data_ = nullptr;
    frames_ = 0;
    position_.store(0.0);
}

void Player::setPlaying(bool playing) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (!map_) return;
    // The output device changed (headphones plugged in or out): reopen.
    if (playing && streamLost_.load() && openStream() != 0) return;
    // Pressing play at the very end starts over.
    if (playing && position_.load() >= double(frames_ - 1)) seekRequest_.store(0.0);
    playing_.store(playing);
}

void Player::seek(double frame) {
    seekRequest_.store(std::max(0.0, std::min(frame, double(frames_))));
}

void Player::scratch(bool held, double targetFrame) {
    if (held) {
        std::lock_guard<std::mutex> lock(controlMutex_);
        if (map_ && streamLost_.load()) openStream();
    }
    target_.store(targetFrame);
    held_.store(held);
}

// Decodes one sample; frames outside the file are silence.
inline float Player::sampleAt(int64_t frame, int channel) const {
    if (frame < 0 || frame >= frames_) return 0.0f;
    const uint8_t *p = data_ + (size_t(frame) * channels_ + channel) * size_t(bitDepth_ / 8);
    switch (bitDepth_) {
        case 16: {
            int16_t v;
            std::memcpy(&v, p, 2);
            return float(v) / 32768.0f;
        }
        case 24: {
            const int32_t v = int32_t(uint32_t(p[0]) << 8 | uint32_t(p[1]) << 16 | uint32_t(p[2]) << 24) >> 8;
            return float(v) / 8388608.0f;
        }
        default: {
            float v;
            std::memcpy(&v, p, 4);
            return v;
        }
    }
}

// Real-time audio thread. No locks, no allocation, no IO.
oboe::DataCallbackResult Player::onAudioReady(oboe::AudioStream *, void *audioData,
                                              int32_t numFrames) {
    float *out = static_cast<float *>(audioData);
    const int channels = channels_;
    const double last = double(frames_ - 1);

    const double seek = seekRequest_.exchange(-1.0, std::memory_order_relaxed);
    if (seek >= 0.0) pos_ = seek;

    const bool held = held_.load(std::memory_order_relaxed);
    const double target = target_.load(std::memory_order_relaxed);
    bool playing = playing_.load(std::memory_order_relaxed);

    const double follow = 1.0 / (kFollowSeconds * sampleRate_);
    const double handCoeff = smoothingCoeff(kHandSmoothSeconds, sampleRate_);
    const double motorCoeff = smoothingCoeff(kMotorSmoothSeconds, sampleRate_);

    for (int32_t f = 0; f < numFrames; ++f) {
        if (held) {
            const double wanted =
                std::max(-kMaxRate, std::min(kMaxRate, (target - pos_) * follow));
            rate_ += (wanted - rate_) * handCoeff;
        } else {
            rate_ += ((playing ? 1.0 : 0.0) - rate_) * motorCoeff;
        }

        if (std::fabs(rate_) < kSilentRate) {
            for (int ch = 0; ch < channels; ++ch) *out++ = 0.0f;
        } else {
            // 4-point Hermite interpolation: cheap, and much cleaner than
            // linear when the record moves slowly.
            const int64_t i = int64_t(std::floor(pos_));
            const float t = float(pos_ - double(i));
            for (int ch = 0; ch < channels; ++ch) {
                const float y0 = sampleAt(i - 1, ch), y1 = sampleAt(i, ch);
                const float y2 = sampleAt(i + 1, ch), y3 = sampleAt(i + 2, ch);
                const float c1 = 0.5f * (y2 - y0);
                const float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
                const float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
                *out++ = ((c3 * t + c2) * t + c1) * t + y1;
            }
        }

        pos_ += rate_;
        if (pos_ <= 0.0) {
            pos_ = 0.0;
            if (rate_ < 0.0) rate_ = 0.0;
        } else if (pos_ >= last) {
            pos_ = last;
            if (rate_ > 0.0) rate_ = 0.0;
            // The record ran out: the motor stops, like a deck's auto-stop.
            if (!held && playing) {
                playing = false;
                playing_.store(false, std::memory_order_relaxed);
            }
        }
    }
    position_.store(pos_, std::memory_order_relaxed);

    if (capturing_.load(std::memory_order_relaxed)) {
        if (ring_.write(static_cast<const float *>(audioData), size_t(numFrames) * channels)) {
            capturedFrames_.fetch_add(numFrames, std::memory_order_relaxed);
        }
    }
    return oboe::DataCallbackResult::Continue;
}

void Player::onErrorAfterClose(oboe::AudioStream *, oboe::Result error) {
    LOGE("Output stream lost: %s", oboe::convertToText(error));
    streamLost_.store(true);
    playing_.store(false);
}

int Player::startCapture(const std::string &path, int bitDepth) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (!map_ || !stream_) return fail(-40, "Nothing is loaded");
    if (capturing_.load()) return fail(-41, "Already capturing");
    if (bitDepth != 16 && bitDepth != 24 && bitDepth != 32) return fail(-42, "Unsupported bit depth");

    writer_ = std::make_unique<WavWriter>();
    if (!writer_->open(path, sampleRate_, channels_, bitDepth)) {
        writer_.reset();
        return fail(-43, "Cannot create file: " + path);
    }
    diskBuffer_.assign(size_t(sampleRate_) * channels_ / 4, 0.0f);
    ring_.reset(size_t(sampleRate_) * channels_ * kCaptureRingSeconds);
    capturedFrames_.store(0);
    writerRunning_.store(true);
    writerThread_ = std::thread(&Player::writerLoop, this);
    capturing_.store(true);
    LOGI("Capture started: %s", path.c_str());
    return 0;
}

int64_t Player::stopCapture() {
    std::lock_guard<std::mutex> lock(controlMutex_);
    return stopCaptureLocked();
}

int64_t Player::stopCaptureLocked() {
    if (!writerRunning_.load()) return 0;
    capturing_.store(false);
    writerRunning_.store(false);
    if (writerThread_.joinable()) writerThread_.join();
    writer_->close();
    writer_.reset();
    LOGI("Capture stopped: %lld frames", (long long)capturedFrames_.load());
    return capturedFrames_.load();
}

void Player::writerLoop() {
    while (writerRunning_.load()) {
        drainToDisk();
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    drainToDisk();
}

void Player::drainToDisk() {
    const size_t channels = size_t(channels_);
    for (;;) {
        const size_t available = ring_.availableToRead() / channels * channels;
        if (available == 0) return;
        const size_t count = ring_.read(diskBuffer_.data(), std::min(available, diskBuffer_.size()));
        writer_->write(diskBuffer_.data(), count / channels);
    }
}
