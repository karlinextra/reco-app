#include "engine.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cerrno>
#include <cstring>

#include <android/log.h>

#define LOGI(...) __android_log_print(ANDROID_LOG_INFO, "reco_audio", __VA_ARGS__)
#define LOGE(...) __android_log_print(ANDROID_LOG_ERROR, "reco_audio", __VA_ARGS__)

namespace {

// Frames processed per inner loop of the master callback (scratch buffer size).
const int kChunkFrames = 512;
// Seconds of audio the recording ring buffer can hold while the disk stalls.
const int kRingSeconds = 4;
// A sample at or above this level counts as clipped.
const float kClipLevel = 0.999f;
// How often the WAV headers are refreshed while recording.
const auto kHeaderFlushInterval = std::chrono::seconds(2);

// --- Following a second device -------------------------------------------
// A second device runs on its own clock and delivers audio in bursts. Its
// audio waits in a ring buffer; the master callback reads it a hair faster or
// slower than 1:1 so the amount waiting stays near a target.
//
// The least audio kept waiting. Enough for the bursts of ordinary input
// streams, which with PerformanceMode::None can be several tens of ms.
const double kFollowTargetSeconds = 0.12;
// Devices with longer bursts (some USB and Bluetooth inputs) need more: the
// master drains one of its own bursts per callback and the follower refills
// in bursts of its own. The target is at least this many times their sum.
const double kFollowBurstMargin = 1.5;
// The waiting amount is averaged over this long before it steers the speed,
// so bursts do not wobble the pitch.
const double kFollowAverageSeconds = 2.0;
// Speed correction per unit of relative error, and its limit. 0.003 is 0.3 %,
// about 5 cents: inaudible, yet far more than any real clock difference.
const double kFollowStrength = 0.02;
const double kFollowMaxCorrection = 0.003;
// More than this many targets waiting means the reader fell behind: skip.
const double kFollowOverrunTargets = 4.0;
// Capacity of a follower's ring buffer. It also caps the target: the overrun
// threshold has to fit inside.
const double kFollowRingSeconds = 2.0;
// Frames of history the 4-point interpolator needs around the read position.
const int kInterpBefore = 1;
const int kInterpAfter = 2;

// 4-point, 3rd-order Hermite interpolation between y1 and y2.
inline float hermite(float y0, float y1, float y2, float y3, float t) {
    const float c1 = 0.5f * (y2 - y0);
    const float c2 = y0 - 2.5f * y1 + 2.0f * y2 - 0.5f * y3;
    const float c3 = 0.5f * (y3 - y0) + 1.5f * (y1 - y2);
    return ((c3 * t + c2) * t + c1) * t + y1;
}

const double kQuarterPi = 0.78539816339744830962;

}  // namespace

Engine &Engine::instance() {
    static Engine engine;
    return engine;
}

Engine::Engine() {
    for (int slot = 0; slot < RECO_MAX_SOURCES; ++slot) {
        sources_[slot].engine = this;
        sources_[slot].slot = slot;
    }
    for (int i = 0; i < RECO_MAX_STRIPS; ++i) {
        stripSource_[i].store(0);
        stripChannel_[i].store(0);
        gain_[i].store(1.0f);
        pan_[i].store(0.0f);
        mute_[i].store(false);
        solo_[i].store(false);
        peak_[i].store(0.0f);
        clip_[i].store(false);
    }
    for (int side = 0; side < 2; ++side) {
        masterPeak_[side].store(0.0f);
        masterClip_[side].store(false);
    }
}

int Engine::fail(int code, const std::string &message) {
    lastError_ = message;
    LOGE("%s", message.c_str());
    return code;
}

int Engine::sourceSession(int slot) {
    if (slot < 0 || slot >= RECO_MAX_SOURCES) return -1;
    // The stream pointer belongs to the control thread.
    std::lock_guard<std::mutex> lock(controlMutex_);
    const Source &source = sources_[slot];
    return source.stream ? int(source.stream->getSessionId()) : -1;
}

int Engine::sourceChannels(int slot) const {
    if (slot < 0 || slot >= RECO_MAX_SOURCES) return 0;
    const Source &source = sources_[slot];
    return source.active.load() ? source.channels : 0;
}

int Engine::lostSources() const {
    int mask = 0;
    for (int slot = 0; slot < RECO_MAX_SOURCES; ++slot) {
        if (sources_[slot].lost.load()) mask |= 1 << slot;
    }
    return mask;
}

int Engine::openStream(Source &source, int deviceId, int sampleRate, int channelCount) {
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
        // Lets the app find its own stream among the system's active
        // recordings (to tell when a call has silenced it). It rules out the
        // low-latency path, which PerformanceMode::None does not use anyway.
        ->setSessionId(oboe::SessionId::Allocate)
        ->setDataCallback(&source)
        ->setErrorCallback(&source);

    oboe::Result result = builder.openStream(source.stream);
    if (result != oboe::Result::OK) {
        // Some devices reject the Unprocessed preset; retry with the default one.
        builder.setInputPreset(oboe::InputPreset::Generic);
        result = builder.openStream(source.stream);
    }
    if (result != oboe::Result::OK) {
        source.stream.reset();
        return fail(-1, std::string("Cannot open input stream: ") + oboe::convertToText(result));
    }
    const int channels = source.stream->getChannelCount();
    if (channels < 1 || channels > RECO_MAX_CHANNELS) {
        source.stream->close();
        source.stream.reset();
        return fail(-2, "Unsupported channel count");
    }
    source.channels = channels;
    return 0;
}

int Engine::openSource(int slot, int deviceId, int sampleRate, int channelCount) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (slot < 0 || slot >= RECO_MAX_SOURCES) return fail(-4, "No such source");

    if (slot == 0) {
        // A new master means a new clock and maybe a new rate: start over.
        if (state_.load() >= RECO_STATE_RECORDING) stopRecordingLocked();
        for (int s = RECO_MAX_SOURCES - 1; s >= 0; --s) closeSourceLocked(s);
        state_.store(RECO_STATE_CLOSED);

        Source &master = sources_[0];
        const int result = openStream(master, deviceId, sampleRate, channelCount);
        if (result != 0) return result;
        sampleRate_ = master.stream->getSampleRate();

        for (int i = 0; i < RECO_MAX_STRIPS; ++i) {
            peak_[i].store(0.0f);
            clip_[i].store(false);
        }
        mixScratch_.assign(size_t(kChunkFrames) * 2, 0.0f);
        trackScratch_.assign(size_t(kChunkFrames) * RECO_MAX_STRIPS, 0.0f);
        ring_.reset(size_t(sampleRate_) * 2 * kRingSeconds);

        master.lost.store(false);
        master.active.store(true);
        masterBurst_ = 0;
        const oboe::Result started = master.stream->requestStart();
        if (started != oboe::Result::OK) {
            closeSourceLocked(0);
            return fail(-3,
                        std::string("Cannot start input stream: ") + oboe::convertToText(started));
        }
        state_.store(RECO_STATE_READY);
        LOGI("Input stream open: device=%d rate=%d channels=%d", deviceId, sampleRate_,
             master.channels);
        return 0;
    }

    if (state_.load() == RECO_STATE_CLOSED) return fail(-10, "Input stream is not open");
    closeSourceLocked(slot);
    Source &source = sources_[slot];
    // Asked to run at the master's rate; Oboe converts if the device differs.
    const int result = openStream(source, deviceId, sampleRate_, channelCount);
    if (result != 0) return result;

    // The follower is resampled only to follow drift; a stream at another
    // rate would underrun or overrun for ever.
    if (source.stream->getSampleRate() != sampleRate_) {
        source.stream->close();
        source.stream.reset();
        source.channels = 0;
        return fail(-5, "This input cannot run at the session's sample rate");
    }
    source.ring.reset(size_t(kFollowRingSeconds * sampleRate_) * source.channels);
    // Room for one chunk read at the fastest allowed speed, plus history.
    const int workFrames =
        int(kChunkFrames * (1.0 + kFollowMaxCorrection)) + kInterpBefore + kInterpAfter + 4;
    source.work.assign(size_t(workFrames) * source.channels, 0.0f);
    source.out.assign(size_t(kChunkFrames) * source.channels, 0.0f);
    source.have = 0;
    source.phase = kInterpBefore;
    source.fillAverage = kFollowTargetSeconds * sampleRate_;
    source.primed = false;
    source.burst.store(0);

    source.lost.store(false);
    const oboe::Result started = source.stream->requestStart();
    if (started != oboe::Result::OK) {
        source.stream->close();
        source.stream.reset();
        return fail(-3, std::string("Cannot start input stream: ") + oboe::convertToText(started));
    }
    source.active.store(true);
    LOGI("Extra input %d open: device=%d channels=%d (following the master clock)", slot,
         deviceId, source.channels);
    return 0;
}

// Blocks until the master callback has started a fresh pass, so it no longer
// touches anything it read before the caller's change. Gives up after a short
// while when the master is not running.
void Engine::waitForMasterCallback() {
    // A lost master delivers no more callbacks: nothing to wait out.
    if (!sources_[0].active.load() || sources_[0].lost.load()) return;
    const uint32_t seen = masterCallbacks_.load();
    for (int i = 0; i < 100; ++i) {
        if (masterCallbacks_.load() - seen >= 2) return;
        std::this_thread::sleep_for(std::chrono::milliseconds(3));
    }
}

void Engine::closeSourceLocked(int slot) {
    Source &source = sources_[slot];
    const bool wasActive = source.active.exchange(false);
    if (source.stream) {
        source.stream->stop();
        source.stream->close();
        source.stream.reset();
    }
    // The master callback may still be reading this source's buffers.
    if (wasActive && slot != 0) waitForMasterCallback();
    source.channels = 0;
    source.lost.store(false);
    source.lostAtNs.store(0);
}

int Engine::reopenMaster(int deviceId, int channelCount) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (state_.load() == RECO_STATE_CLOSED) return fail(-10, "Input stream is not open");
    Source &master = sources_[0];
    master.active.store(false);
    if (master.stream) {
        master.stream->stop();
        master.stream->close();
        master.stream.reset();
    }
    // The rate is the session's: the writer's files are already that rate.
    // Oboe converts if the device now runs at another one.
    const int result = openStream(master, deviceId, sampleRate_, channelCount);
    if (result != 0) return result;
    if (master.stream->getSampleRate() != sampleRate_) {
        master.stream->close();
        master.stream.reset();
        return fail(-5, "The input came back at another sample rate");
    }

    // While the master was gone nothing reached the take: count that time
    // as lost, so the UI and take.json say so.
    const int64_t lostAt = master.lostAtNs.exchange(0);
    if (lostAt > 0 && state_.load() == RECO_STATE_RECORDING) {
        const int64_t now = std::chrono::duration_cast<std::chrono::nanoseconds>(
                                std::chrono::steady_clock::now().time_since_epoch())
                                .count();
        const int64_t gap = std::max<int64_t>(0, now - lostAt) * sampleRate_ / 1000000000;
        droppedFrames_.fetch_add(gap);
    }

    master.lost.store(false);
    master.active.store(true);
    const oboe::Result started = master.stream->requestStart();
    if (started != oboe::Result::OK) {
        master.active.store(false);
        master.stream->close();
        master.stream.reset();
        master.lost.store(true);
        return fail(-3, std::string("Cannot restart input stream: ") + oboe::convertToText(started));
    }
    LOGI("Input stream reopened: device=%d channels=%d", deviceId, master.channels);
    return 0;
}

void Engine::closeSource(int slot) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (slot <= 0 || slot >= RECO_MAX_SOURCES) return;
    closeSourceLocked(slot);
}

void Engine::close() {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (state_.load() >= RECO_STATE_RECORDING) stopRecordingLocked();
    for (int s = RECO_MAX_SOURCES - 1; s >= 0; --s) closeSourceLocked(s);
    state_.store(RECO_STATE_CLOSED);
    sampleRate_ = 0;
}

void Engine::setStripCount(int count) {
    stripCount_.store(std::max(0, std::min(count, RECO_MAX_STRIPS)));
}

void Engine::setStripInput(int strip, int source, int channel) {
    if (strip < 0 || strip >= RECO_MAX_STRIPS) return;
    stripChannel_[strip].store(std::max(0, channel));
    stripSource_[strip].store(source);
}

void Engine::setGainDb(int strip, float gainDb) {
    if (strip < 0 || strip >= RECO_MAX_STRIPS) return;
    gainDb = std::max(-60.0f, std::min(24.0f, gainDb));
    gain_[strip].store(std::pow(10.0f, gainDb / 20.0f));
}

void Engine::setPan(int strip, float pan) {
    if (strip < 0 || strip >= RECO_MAX_STRIPS) return;
    pan_[strip].store(std::max(-1.0f, std::min(1.0f, pan)));
}

void Engine::setMute(int strip, bool muted) {
    if (strip >= 0 && strip < RECO_MAX_STRIPS) mute_[strip].store(muted);
}

void Engine::setSolo(int strip, bool solo) {
    if (strip >= 0 && strip < RECO_MAX_STRIPS) solo_[strip].store(solo);
}

int Engine::readLevels(float *peaks, int32_t *clips, int maxStrips) {
    const int count = std::min(stripCount_.load(), maxStrips);
    for (int i = 0; i < count; ++i) {
        peaks[i] = peak_[i].exchange(0.0f);
        clips[i] = clip_[i].exchange(false) ? 1 : 0;
    }
    return count;
}

void Engine::readMaster(float *peaks, int32_t *clips) {
    for (int side = 0; side < 2; ++side) {
        peaks[side] = masterPeak_[side].exchange(0.0f);
        clips[side] = masterClip_[side].exchange(false) ? 1 : 0;
    }
}

// Real-time audio thread of one source.
oboe::DataCallbackResult Engine::Source::onAudioReady(oboe::AudioStream *, void *audioData,
                                                      int32_t numFrames) {
    const float *input = static_cast<const float *>(audioData);
    if (slot == 0) {
        engine->mix(input, numFrames);
    } else if (active.load(std::memory_order_acquire)) {
        // When the reader is not keeping up the burst is dropped; the reader
        // notices the gap as an underrun and starts over.
        ring.write(input, size_t(numFrames) * channels);
        if (numFrames > burst.load(std::memory_order_relaxed)) {
            burst.store(numFrames, std::memory_order_relaxed);
        }
    }
    return oboe::DataCallbackResult::Continue;
}

void Engine::Source::onErrorAfterClose(oboe::AudioStream *, oboe::Result error) {
    // Typically the device was unplugged. The UI polls lostSources().
    LOGE("Input stream %d lost: %s", slot, oboe::convertToText(error));
    lostAtNs.store(std::chrono::duration_cast<std::chrono::nanoseconds>(
                       std::chrono::steady_clock::now().time_since_epoch())
                       .count());
    lost.store(true);
}

// Master callback: fills `source.out` with `frames` frames of a following
// source, read at a speed that keeps its ring buffer near the target fill.
void Engine::pull(Source &source, int frames) {
    const int channels = source.channels;
    const double bursts =
        double(masterBurst_ + source.burst.load(std::memory_order_relaxed));
    const double target =
        std::min(std::max(kFollowTargetSeconds * sampleRate_, kFollowBurstMargin * bursts),
                 kFollowRingSeconds * sampleRate_ / (kFollowOverrunTargets + 1.0));
    const double fill = double(source.ring.availableToRead() / channels);
    float *out = source.out.data();

    if (!source.primed) {
        if (fill < target) {
            std::memset(out, 0, sizeof(float) * frames * channels);
            return;
        }
        // Start from exactly one target's worth of the newest audio.
        source.ring.skip(size_t(fill - target) * channels);
        source.have = 0;
        source.phase = kInterpBefore;
        source.fillAverage = target;
        source.primed = true;
    } else if (fill > target * kFollowOverrunTargets) {
        source.ring.skip(size_t(fill - target) * channels);
        source.fillAverage = target;
    }

    const double alpha = double(frames) / (kFollowAverageSeconds * sampleRate_);
    source.fillAverage += (fill - source.fillAverage) * alpha;
    const double correction =
        std::max(-kFollowMaxCorrection,
                 std::min(kFollowMaxCorrection,
                          (source.fillAverage - target) / target * kFollowStrength));
    const double ratio = 1.0 + correction;

    // Frames of input needed to interpolate the last output frame.
    const int need = int(source.phase + (frames - 1) * ratio) + kInterpAfter + 1;
    const int toRead = need - source.have;
    if (toRead > 0) {
        const size_t wanted = size_t(toRead) * channels;
        if (source.ring.availableToRead() < wanted) {
            // Ran dry (the device stalled): silence, then prime again.
            std::memset(out, 0, sizeof(float) * frames * channels);
            source.primed = false;
            return;
        }
        source.ring.read(source.work.data() + size_t(source.have) * channels, wanted);
        source.have += toRead;
    }

    const float *work = source.work.data();
    double phase = source.phase;
    for (int f = 0; f < frames; ++f) {
        const int i = int(phase);
        const float t = float(phase - i);
        const float *p = work + size_t(i - kInterpBefore) * channels;
        for (int ch = 0; ch < channels; ++ch) {
            *out++ = hermite(p[ch], p[ch + channels], p[ch + 2 * channels], p[ch + 3 * channels], t);
        }
        phase += ratio;
    }

    // Keep the frames the next chunk still needs at the front.
    const int consumed = int(phase) - kInterpBefore;
    if (consumed > 0) {
        const int left = source.have - consumed;
        std::memmove(source.work.data(), source.work.data() + size_t(consumed) * channels,
                     sizeof(float) * left * channels);
        source.have = left;
        phase -= consumed;
    }
    source.phase = phase;
}

// Master callback. Real-time: no locks, no allocation, no IO.
void Engine::mix(const float *input, int32_t numFrames) {
    const int strips = stripCount_.load(std::memory_order_relaxed);
    const int masterChannels = sources_[0].channels;
    if (numFrames > masterBurst_) masterBurst_ = numFrames;

    // Snapshot of the controls for this callback.
    float gains[RECO_MAX_STRIPS];
    float left[RECO_MAX_STRIPS];
    float right[RECO_MAX_STRIPS];
    int source[RECO_MAX_STRIPS];
    int channel[RECO_MAX_STRIPS];
    bool anySolo = false;
    for (int i = 0; i < strips; ++i) anySolo = anySolo || solo_[i].load(std::memory_order_relaxed);
    for (int i = 0; i < strips; ++i) {
        const bool silent = mute_[i].load(std::memory_order_relaxed) ||
                            (anySolo && !solo_[i].load(std::memory_order_relaxed));
        gains[i] = silent ? 0.0f : gain_[i].load(std::memory_order_relaxed);
        // Constant power: a centred strip is 3 dB down on each side, a strip
        // panned hard to one side is at full level there.
        const double angle = (pan_[i].load(std::memory_order_relaxed) + 1.0) * kQuarterPi;
        left[i] = float(std::cos(angle));
        right[i] = float(std::sin(angle));
        source[i] = stripSource_[i].load(std::memory_order_relaxed);
        channel[i] = stripChannel_[i].load(std::memory_order_relaxed);
    }

    bool following[RECO_MAX_SOURCES] = {false};
    for (int s = 1; s < RECO_MAX_SOURCES; ++s) {
        following[s] = sources_[s].active.load(std::memory_order_acquire);
    }

    float peaks[RECO_MAX_STRIPS] = {0};
    float masterPeaks[2] = {0, 0};
    const bool recording = state_.load(std::memory_order_relaxed) == RECO_STATE_RECORDING;
    const bool tracks = recTracks_.load(std::memory_order_relaxed);
    const int recStrips = recChannels_.load(std::memory_order_relaxed);

    for (int32_t offset = 0; offset < numFrames; offset += kChunkFrames) {
        const int frames = std::min<int32_t>(kChunkFrames, numFrames - offset);

        for (int s = 1; s < RECO_MAX_SOURCES; ++s) {
            if (following[s]) pull(sources_[s], frames);
        }

        // Where each strip reads from in this chunk: first sample and stride.
        const float *from[RECO_MAX_STRIPS];
        int stride[RECO_MAX_STRIPS];
        for (int i = 0; i < strips; ++i) {
            from[i] = nullptr;
            stride[i] = 0;
            const int s = source[i];
            if (s == 0 && channel[i] < masterChannels) {
                from[i] = input + size_t(offset) * masterChannels + channel[i];
                stride[i] = masterChannels;
            } else if (s > 0 && s < RECO_MAX_SOURCES && following[s] &&
                       channel[i] < sources_[s].channels) {
                from[i] = sources_[s].out.data() + channel[i];
                stride[i] = sources_[s].channels;
            }
        }

        float *mixOut = mixScratch_.data();
        float *trackOut = trackScratch_.data();
        for (int f = 0; f < frames; ++f) {
            float l = 0.0f;
            float r = 0.0f;
            for (int i = 0; i < strips; ++i) {
                const float v = from[i] ? from[i][size_t(f) * stride[i]] * gains[i] : 0.0f;
                const float a = std::fabs(v);
                if (a > peaks[i]) peaks[i] = a;
                l += v * left[i];
                r += v * right[i];
                if (tracks && i < recStrips) trackOut[i] = v;
            }
            if (tracks) {
                for (int i = strips; i < recStrips; ++i) trackOut[i] = 0.0f;
                trackOut += recStrips;
            }
            *mixOut++ = l;
            *mixOut++ = r;
            const float al = std::fabs(l);
            const float ar = std::fabs(r);
            if (al > masterPeaks[0]) masterPeaks[0] = al;
            if (ar > masterPeaks[1]) masterPeaks[1] = ar;
        }

        if (recording) {
            const bool written =
                tracks ? ring_.write(trackScratch_.data(), size_t(frames) * recStrips)
                       : ring_.write(mixScratch_.data(), size_t(frames) * 2);
            (written ? recordedFrames_ : droppedFrames_)
                .fetch_add(frames, std::memory_order_relaxed);
        }
    }

    for (int i = 0; i < strips; ++i) {
        if (peaks[i] > peak_[i].load(std::memory_order_relaxed)) {
            peak_[i].store(peaks[i], std::memory_order_relaxed);
        }
        if (peaks[i] >= kClipLevel) clip_[i].store(true, std::memory_order_relaxed);
    }
    for (int side = 0; side < 2; ++side) {
        if (masterPeaks[side] > masterPeak_[side].load(std::memory_order_relaxed)) {
            masterPeak_[side].store(masterPeaks[side], std::memory_order_relaxed);
        }
        if (masterPeaks[side] >= kClipLevel) {
            masterClip_[side].store(true, std::memory_order_relaxed);
        }
    }
    masterCallbacks_.fetch_add(1, std::memory_order_release);
}

int Engine::startRecording(const std::string &dir, const std::string &baseName, int bitDepth,
                           int fileMode) {
    std::lock_guard<std::mutex> lock(controlMutex_);
    if (state_.load() == RECO_STATE_CLOSED) return fail(-10, "Input stream is not open");
    if (state_.load() != RECO_STATE_READY) return fail(-11, "Already recording");
    if (bitDepth != 16 && bitDepth != 24 && bitDepth != 32) return fail(-12, "Unsupported bit depth");

    const bool tracks = fileMode == RECO_FILES_TRACKS;
    const int strips = stripCount_.load();
    if (tracks && strips < 1) return fail(-14, "No channels to record");

    writers_.clear();
    const int fileCount = tracks ? strips : 1;
    for (int i = 0; i < fileCount; ++i) {
        std::string path = dir + "/" + baseName;
        if (tracks) path += "_ch" + std::to_string(i + 1);
        path += ".wav";
        auto writer = std::make_unique<WavWriter>();
        if (!writer->open(path, sampleRate_, tracks ? 1 : 2, bitDepth)) {
            writers_.clear();
            return fail(-13, "Cannot create file: " + path);
        }
        writers_.push_back(std::move(writer));
    }

    // The master callback acts on these only once the state says
    // "recording", which is set last.
    const int channels = tracks ? strips : 2;
    recChannels_.store(channels);
    recTracks_.store(tracks);
    // 250 ms, in whole frames: a partial frame would shift every later
    // sample into the wrong channel.
    diskBuffer_.assign(size_t(sampleRate_ / 4) * channels, 0.0f);
    monoBuffer_.assign(diskBuffer_.size() / channels, 0.0f);
    ring_.reset(size_t(sampleRate_) * channels * kRingSeconds);
    recordedFrames_.store(0);
    droppedFrames_.store(0);
    writtenFrames_.store(0);
    writeError_.store(RECO_WRITE_OK);

    writerRunning_.store(true);
    writerThread_ = std::thread(&Engine::writerLoop, this);
    state_.store(RECO_STATE_RECORDING);
    LOGI("Recording started: %s/%s (%d-bit, %s)", dir.c_str(), baseName.c_str(), bitDepth,
         tracks ? "separate tracks" : "stereo mix");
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
    // Stop feeding the ring buffer, let the callback that is under way
    // finish, then let the writer drain what is left.
    state_.store(RECO_STATE_READY);
    waitForMasterCallback();
    writerRunning_.store(false);
    if (writerThread_.joinable()) writerThread_.join();
    bool closedAll = true;
    int64_t onDisk = INT64_MAX;
    for (auto &writer : writers_) {
        if (!writer->close()) {
            if (closedAll) failWrite();
            closedAll = false;
        }
        onDisk = std::min(onDisk, writer->frames());
    }
    // After a disk error the files hold less than the writer was handed.
    if (writeError_.load() != RECO_WRITE_OK && !writers_.empty()) {
        writtenFrames_.store(std::min(writtenFrames_.load(), onDisk));
    }
    writers_.clear();
    LOGI("Recording stopped: %lld frames, %lld dropped", (long long)recordedFrames_.load(),
         (long long)droppedFrames_.load());
}

void Engine::failWrite() {
    const int err = errno;
    const int code = (err == ENOSPC || err == EDQUOT) ? RECO_WRITE_DISK_FULL : RECO_WRITE_FAILED;
    int expected = RECO_WRITE_OK;
    if (writeError_.compare_exchange_strong(expected, code)) {
        LOGE("Write failed: %s", std::strerror(err));
    }
}

void Engine::writerLoop() {
    auto lastFlush = std::chrono::steady_clock::now();
    while (writerRunning_.load()) {
        drainToDisk(false);
        const auto now = std::chrono::steady_clock::now();
        if (now - lastFlush >= kHeaderFlushInterval && writeError_.load() == RECO_WRITE_OK) {
            for (auto &writer : writers_) {
                if (!writer->flushHeader()) failWrite();
            }
            lastFlush = now;
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    drainToDisk(true);
}

void Engine::drainToDisk(bool finalPass) {
    const size_t channels = size_t(recChannels_.load());
    const bool tracks = recTracks_.load();
    for (;;) {
        // Only whole frames: the producer always writes whole frames.
        size_t available = ring_.availableToRead() / channels * channels;
        if (available == 0) return;
        const size_t count = ring_.read(diskBuffer_.data(), std::min(available, diskBuffer_.size()));
        const size_t frames = count / channels;
        // After a failed write the audio is still drained, so the ring does
        // not overflow, but it goes nowhere: the UI stops the take.
        if (writeError_.load() == RECO_WRITE_OK) {
            bool ok = true;
            if (tracks) {
                for (size_t ch = 0; ch < channels && ok; ++ch) {
                    for (size_t f = 0; f < frames; ++f) {
                        monoBuffer_[f] = diskBuffer_[f * channels + ch];
                    }
                    ok = writers_[ch]->write(monoBuffer_.data(), frames);
                }
            } else {
                ok = writers_[0]->write(diskBuffer_.data(), frames);
            }
            if (ok) {
                writtenFrames_.fetch_add(int64_t(frames));
            } else {
                failWrite();
            }
        }
        if (!finalPass && count < diskBuffer_.size()) return;
    }
}
