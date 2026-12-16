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

// Smallest file that can hold RIFF, fmt and data chunk headers.
const size_t kMinWavSize = 44;

struct WavLayout {
    uint16_t channels = 0;
    uint32_t rate = 0;
    uint16_t bits = 0;
    size_t dataOffset = 0;
};

// Walks the chunks of a RIFF / RF64 WAVE file to the fmt and data chunks.
// Reads both the 68-byte header of older takes and the 104-byte one
// WavWriter writes now (with a JUNK / ds64 chunk). The data size is taken
// from the file length, not the header, which may be stale after a crash.
bool parseWav(const uint8_t *bytes, size_t size, WavLayout &out) {
    if ((std::memcmp(bytes, "RIFF", 4) != 0 && std::memcmp(bytes, "RF64", 4) != 0) ||
        std::memcmp(bytes + 8, "WAVE", 4) != 0) {
        return false;
    }
    bool haveFormat = false;
    size_t pos = 12;
    while (pos + 8 <= size) {
        uint32_t chunkSize;
        std::memcpy(&chunkSize, bytes + pos + 4, 4);
        if (std::memcmp(bytes + pos, "fmt ", 4) == 0 && chunkSize >= 16 && pos + 24 <= size) {
            std::memcpy(&out.channels, bytes + pos + 10, 2);
            std::memcpy(&out.rate, bytes + pos + 12, 4);
            std::memcpy(&out.bits, bytes + pos + 22, 2);
            haveFormat = true;
        } else if (std::memcmp(bytes + pos, "data", 4) == 0) {
            out.dataOffset = pos + 8;
            return haveFormat && out.dataOffset < size;
        }
        // A chunk that claims to run past the file ends the walk (and, on
        // 32-bit, would otherwise wrap the position).
        if (chunkSize > size - pos - 8) return false;
        pos += 8 + size_t(chunkSize) + (chunkSize & 1);
    }
    return false;
}

// Smoothing of the speed itself while held.
const double kHandSmoothSeconds = 0.004;
// Longest time a step of the finger is spread over; beyond it the finger
// counts as having stopped.
const double kMaxGlideSeconds = 0.035;
// Closer than this to the motor's speed counts as locked on.
const double kLockRate = 1e-4;
// A hand cannot move a record much faster than this multiple of normal speed.
const double kMaxRate = 12.0;
// Below this speed the platter counts as stopped and outputs silence.
const double kSilentRate = 5e-5;

const int kCaptureRingSeconds = 4;

// Windowed-sinc interpolation kernels, one set per playback speed range.
const int kSincTaps = 16;
const int kSincPhases = 128;
// Kernel cutoffs as a fraction of Nyquist. The first serves speeds up to 1x;
// each next one serves faster movement. At the low end 16 taps cannot be a
// sharp filter any more, but a fast scratch is noise-like anyway and what
// matters there is that the top does not fold back.
const double kSincCutoffs[] = {0.94, 0.70, 0.50, 0.35, 0.25, 0.18, 0.125, 0.09};
const int kSincSets = sizeof(kSincCutoffs) / sizeof(kSincCutoffs[0]);

class SincTables {
public:
    SincTables() {
        const double pi = 3.14159265358979323846;
        const int half = kSincTaps / 2;
        for (int s = 0; s < kSincSets; ++s) {
            const double fc = kSincCutoffs[s];
            // One extra phase so the callback can blend phase p with p + 1.
            for (int p = 0; p <= kSincPhases; ++p) {
                const double frac = double(p) / kSincPhases;
                double sum = 0.0;
                double row[kSincTaps];
                for (int k = 0; k < kSincTaps; ++k) {
                    // Distance from the wanted point to tap k.
                    const double x = double(k - (half - 1)) - frac;
                    const double sinc = x == 0.0 ? 1.0 : std::sin(pi * fc * x) / (pi * fc * x);
                    // Blackman-Harris window over the kernel's span.
                    const double w = (x + half) / kSincTaps;
                    const double window =
                        w <= 0.0 || w >= 1.0
                            ? 0.0
                            : 0.35875 - 0.48829 * std::cos(2 * pi * w) +
                                  0.14128 * std::cos(4 * pi * w) - 0.01168 * std::cos(6 * pi * w);
                    row[k] = fc * sinc * window;
                    sum += row[k];
                }
                // Unity gain at DC for every phase: no level wobble as the
                // read position moves between samples.
                for (int k = 0; k < kSincTaps; ++k) table_[s][p][k] = float(row[k] / sum);
            }
        }
    }

    // The kernel set whose cutoff keeps a signal played at `speed` alias-free.
    const float (*forSpeed(double speed) const)[kSincTaps] {
        int s = 0;
        if (speed > 1.0) {
            const double needed = kSincCutoffs[0] / speed;
            while (s < kSincSets - 1 && kSincCutoffs[s] > needed) ++s;
        }
        return table_[s];
    }

private:
    float table_[kSincSets][kSincPhases + 1][kSincTaps];
};

// Built on first use, which is load() on the control thread: the audio
// thread only ever reads it.
const SincTables &sincTables() {
    static const SincTables tables;
    return tables;
}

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
    if (fstat(fd, &st) != 0 || size_t(st.st_size) <= kMinWavSize) {
        ::close(fd);
        return fail(-31, "Not a Reco WAV file: " + path);
    }
    void *map = mmap(nullptr, size_t(st.st_size), PROT_READ, MAP_PRIVATE, fd, 0);
    ::close(fd);
    if (map == MAP_FAILED) return fail(-32, "Cannot map " + path);

    const uint8_t *bytes = static_cast<const uint8_t *>(map);
    WavLayout wav;
    const bool known = parseWav(bytes, size_t(st.st_size), wav);
    if (!known || wav.channels < 1 || wav.channels > 2 || wav.rate == 0 ||
        (wav.bits != 16 && wav.bits != 24 && wav.bits != 32)) {
        munmap(map, size_t(st.st_size));
        return fail(-31, "Not a playable Reco WAV file: " + path);
    }

    map_ = map;
    mapSize_ = size_t(st.st_size);
    data_ = bytes + wav.dataOffset;
    channels_ = wav.channels;
    sampleRate_ = int(wav.rate);
    bitDepth_ = wav.bits;
    frames_ = int64_t((mapSize_ - wav.dataOffset) / (size_t(wav.bits / 8) * wav.channels));
    sincTables();
    // Start reading the file in now, so the audio thread rarely waits for it.
    madvise(map_, mapSize_, MADV_WILLNEED);

    pos_ = 0.0;
    rate_ = 0.0;
    gliding_ = false;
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

    // The finger's position arrives in steps, one per touch event. Followed
    // as they are, the steps turn into a flutter at the touch rate. So glide
    // from one reported position to the next over the time the previous step
    // took: a steady hand then gives a steady speed.
    if (!held) {
        gliding_ = false;
    } else if (!gliding_) {
        gliding_ = true;
        glidePos_ = glideTo_ = target;
        glideLeft_ = 0;
        sinceTarget_ = 0;
    } else if (target != glideTo_) {
        const int64_t maxGlide = int64_t(kMaxGlideSeconds * sampleRate_);
        glideTo_ = target;
        glideLeft_ = std::max<int64_t>(1, std::min(sinceTarget_, maxGlide));
        sinceTarget_ = 0;
    }

    const double follow = 1.0 / (followSeconds_.load(std::memory_order_relaxed) * sampleRate_);
    const double handCoeff = smoothingCoeff(kHandSmoothSeconds, sampleRate_);
    const double motorCoeff =
        smoothingCoeff(motorSeconds_.load(std::memory_order_relaxed), sampleRate_);

    for (int32_t f = 0; f < numFrames; ++f) {
        if (held) {
            if (glideLeft_ > 0) {
                glidePos_ += (glideTo_ - glidePos_) / double(glideLeft_);
                --glideLeft_;
            }
            ++sinceTarget_;
            const double wanted =
                std::max(-kMaxRate, std::min(kMaxRate, (glidePos_ - pos_) * follow));
            rate_ += (wanted - rate_) * handCoeff;
        } else {
            const double motor = playing ? 1.0 : 0.0;
            rate_ += (motor - rate_) * motorCoeff;
            // Lock on once the platter is up to speed (or at rest), and sit
            // exactly on the sample grid: normal playback is then a straight
            // copy of the file, with no interpolation at all.
            if (std::fabs(rate_ - motor) < kLockRate) {
                rate_ = motor;
                pos_ = std::round(pos_);
            }
        }

        const double speed = std::fabs(rate_);
        const int64_t i = int64_t(std::floor(pos_));
        const double frac = pos_ - double(i);
        if (speed < kSilentRate) {
            for (int ch = 0; ch < channels; ++ch) *out++ = 0.0f;
        } else if (rate_ == 1.0 && frac == 0.0) {
            for (int ch = 0; ch < channels; ++ch) *out++ = sampleAt(i, ch);
        } else {
            // Band-limited interpolation. Faster than normal speed squeezes
            // the spectrum upwards; the kernel's cutoff drops with the speed
            // so what would fold back as aliasing is filtered out instead.
            const float (*kernel)[kSincTaps] = sincTables().forSpeed(speed);
            const double phase = frac * kSincPhases;
            const int p = int(phase);
            const float blend = float(phase - p);
            float coeff[kSincTaps];
            for (int k = 0; k < kSincTaps; ++k) {
                coeff[k] = kernel[p][k] + (kernel[p + 1][k] - kernel[p][k]) * blend;
            }
            const int64_t first = i - (kSincTaps / 2 - 1);
            for (int ch = 0; ch < channels; ++ch) {
                float acc = 0.0f;
                for (int k = 0; k < kSincTaps; ++k) acc += coeff[k] * sampleAt(first + k, ch);
                *out++ = acc;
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
    // What the file holds is the truth: a burst pushed after the last drain,
    // or audio a full disk refused, is not in it.
    const bool closed = writer_->close();
    const int64_t frames = writer_->frames();
    writer_.reset();
    if (!closed) LOGE("Capture file was not written completely");
    LOGI("Capture stopped: %lld frames", (long long)frames);
    return frames;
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

void Player::setFeel(double followSeconds, double motorSeconds) {
    followSeconds_.store(std::max(0.002, std::min(followSeconds, 1.0)));
    motorSeconds_.store(std::max(0.005, std::min(motorSeconds, 3.0)));
}
