// Recording engine: a small mixer in front of a disk writer.
//
//   sources  - up to RECO_MAX_SOURCES Oboe input streams (devices). Source 0 is
//              the clock master; the others are resampled to follow it.
//   strips   - mixer channels. Each takes one channel of one source and has
//              gain, pan, mute and solo.
//   master   - the stereo sum of all strips.
//
// Threads:
//   control thread   - open/close/start/stop (the Dart UI isolate, via FFI)
//   master callback  - source 0's audio thread: pulls the other sources, mixes,
//                      meters and feeds the recording ring buffer
//   source callbacks - the other sources' audio threads: only copy their input
//                      into a ring buffer for the master callback
//   writer thread    - drains the recording ring buffer into WAV files
// All callbacks are real-time: no locks, no allocation, no IO.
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

class Engine {
public:
    static Engine &instance();

    int openSource(int slot, int deviceId, int sampleRate, int channelCount);
    void closeSource(int slot);
    // Reopens the master's stream on `deviceId` at the session's rate after it
    // was lost, without stopping a take: the take goes on, and the time the
    // input was gone is counted as dropped frames.
    int reopenMaster(int deviceId, int channelCount);
    void close();

    int state() const { return state_.load(); }
    int sourceChannels(int slot) const;
    // Audio session id of the source's stream, or -1 when it has none.
    int sourceSession(int slot);
    int sampleRate() const { return sampleRate_; }
    // Bit n is set when source n lost its device since it was opened.
    int lostSources() const;

    void setStripCount(int count);
    int stripCount() const { return stripCount_.load(); }
    void setStripInput(int strip, int source, int channel);
    void setGainDb(int strip, float gainDb);
    void setPan(int strip, float pan);
    void setMute(int strip, bool muted);
    void setSolo(int strip, bool solo);
    int readLevels(float *peaks, int32_t *clips, int maxStrips);
    void readMaster(float *peaks, int32_t *clips);

    int startRecording(const std::string &dir, const std::string &baseName, int bitDepth,
                       int fileMode);
    void pauseRecording();
    void resumeRecording();
    void stopRecording();

    int64_t recordedFrames() const { return recordedFrames_.load(); }
    int64_t droppedFrames() const { return droppedFrames_.load(); }
    // Frames that reached every file of the take; behind recordedFrames()
    // only while the writer catches up, or for good after a write error.
    int64_t writtenFrames() const { return writtenFrames_.load(); }
    // RECO_WRITE_OK, or why the disk stopped taking the take.
    int writeError() const { return writeError_.load(); }
    const char *lastError() const { return lastError_.c_str(); }

private:
    // One input device. Also the Oboe callback object of its stream.
    struct Source : public oboe::AudioStreamDataCallback, public oboe::AudioStreamErrorCallback {
        Engine *engine = nullptr;
        int slot = 0;
        std::shared_ptr<oboe::AudioStream> stream;
        // Written by the control thread while `active` is false.
        int channels = 0;
        std::atomic<bool> active{false};
        std::atomic<bool> lost{false};
        // steady_clock time (ns) the stream was reported lost; 0 = not lost.
        std::atomic<int64_t> lostAtNs{0};

        // Sources 1.. only. Producer: this source's callback. Consumer: the
        // master callback.
        RingBuffer ring;
        // Consumer-side state of the drift-correcting resampler; touched by
        // the master callback only (and by the control thread while inactive).
        std::vector<float> work;  // input frames waiting to be interpolated
        std::vector<float> out;   // one chunk, at the master's clock
        int have = 0;             // frames in `work`
        double phase = 1.0;       // read position in `work`, in frames
        double fillAverage = 0.0;
        bool primed = false;
        // Largest burst this source's callback delivered, in frames.
        std::atomic<int> burst{0};

        oboe::DataCallbackResult onAudioReady(oboe::AudioStream *stream, void *audioData,
                                              int32_t numFrames) override;
        void onErrorAfterClose(oboe::AudioStream *stream, oboe::Result error) override;
    };

    Engine();
    int openStream(Source &source, int deviceId, int sampleRate, int channelCount);
    void closeSourceLocked(int slot);
    void waitForMasterCallback();
    void mix(const float *input, int32_t numFrames);
    void pull(Source &source, int frames);
    void writerLoop();
    // Records why a write failed (from errno); the first failure wins.
    void failWrite();
    void drainToDisk(bool finalPass);
    void stopRecordingLocked();
    int fail(int code, const std::string &message);

    std::mutex controlMutex_;
    Source sources_[RECO_MAX_SOURCES];
    int sampleRate_ = 0;
    std::string lastError_;

    std::atomic<int> state_{RECO_STATE_CLOSED};
    // Counts master callbacks, so the control thread can wait one out.
    std::atomic<uint32_t> masterCallbacks_{0};

    // Strip controls and meters, shared with the master callback.
    std::atomic<int> stripCount_{0};
    std::atomic<int> stripSource_[RECO_MAX_STRIPS];
    std::atomic<int> stripChannel_[RECO_MAX_STRIPS];
    std::atomic<float> gain_[RECO_MAX_STRIPS];
    std::atomic<float> pan_[RECO_MAX_STRIPS];
    std::atomic<bool> mute_[RECO_MAX_STRIPS];
    std::atomic<bool> solo_[RECO_MAX_STRIPS];
    std::atomic<float> peak_[RECO_MAX_STRIPS];
    std::atomic<bool> clip_[RECO_MAX_STRIPS];
    std::atomic<float> masterPeak_[2];
    std::atomic<bool> masterClip_[2];

    // Recording path.
    RingBuffer ring_;
    // What the ring carries: 2 (the stereo mix) or one channel per strip.
    std::atomic<int> recChannels_{2};
    std::atomic<bool> recTracks_{false};
    std::vector<float> mixScratch_;    // master callback, one chunk of stereo
    std::vector<float> trackScratch_;  // master callback, one chunk of strips
    // Largest burst the master callback was given, in frames. Touched by
    // the master callback only.
    int masterBurst_ = 0;
    std::atomic<int64_t> recordedFrames_{0};
    std::atomic<int64_t> droppedFrames_{0};
    std::atomic<int64_t> writtenFrames_{0};
    std::atomic<int> writeError_{RECO_WRITE_OK};

    std::thread writerThread_;
    std::atomic<bool> writerRunning_{false};
    std::vector<std::unique_ptr<WavWriter>> writers_;
    std::vector<float> diskBuffer_;
    std::vector<float> monoBuffer_;
};
