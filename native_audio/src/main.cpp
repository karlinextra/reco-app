#include "native_audio_ffi.h"
#include <juce_core/juce_core.h>
#include <juce_audio_devices/juce_audio_devices.h>
#include <juce_audio_utils/juce_audio_utils.h>
#include <vector>
#include <string>
#include <atomic>
#include <mutex>

#ifdef __ANDROID__
#include <android/log.h>
#define LOGD(...) __android_log_print(ANDROID_LOG_DEBUG, "native_audio", __VA_ARGS__)
#else
#define LOGD(...)
#endif

// --- Static state for stubs ---
static std::vector<AudioDeviceInfo> g_devices;
static std::vector<AudioChannelInfo> g_channels;
static std::vector<float> g_levels;
static std::vector<int> g_clipping;
static int g_selectedDevice = 0;
static std::vector<int> g_selectedChannels;
static std::atomic<RecordingState> g_recordingState{RECORDING_IDLE};
static std::recursive_mutex g_mutex;
// --- Per-channel file writers for recording ---
static std::vector<std::unique_ptr<juce::AudioFormatWriter>> g_channelWriters;
static std::vector<std::unique_ptr<juce::FileOutputStream>> g_channelStreams;
static juce::WavAudioFormat g_wavFormat;
// --- Audio callback with mute/solo/gain logic ---
class RecorderAudioCallback : public juce::AudioIODeviceCallback
{
public:
    void audioDeviceIOCallback(const float *const *inputChannelData, int numInputChannels,
                               float *const *outputChannelData, int numOutputChannels,
                               int numSamples)
    {
        std::lock_guard<std::recursive_mutex> lock(g_mutex);
        // For each input channel, apply gain/mute/solo and copy to output (monitoring)
        bool anySolo = false;
        for (const auto &ch : g_channels)
            if (ch.solo)
            {
                anySolo = true;
                break;
            }

        for (int ch = 0; ch < numInputChannels; ++ch)
        {
            float gain = 1.0f;
            bool muted = false;
            if (ch < (int)g_channels.size())
            {
                const auto &info = g_channels[ch];
                gain = std::pow(10.0f, info.gain / 20.0f);
                muted = info.muted || (anySolo && !info.solo);
            }
            const float *in = inputChannelData[ch];
            float *out = (ch < numOutputChannels) ? outputChannelData[ch] : nullptr;
            if (in && out)
            {
                for (int i = 0; i < numSamples; ++i)
                    out[i] = muted ? 0.0f : in[i] * gain;
            }
        }

        // Write to files if recording and not paused
        if (g_recordingState == RECORDING_ACTIVE && g_channelWriters.size() == (size_t)numInputChannels)
        {
            for (int ch = 0; ch < numInputChannels; ++ch)
            {
                if (g_channelWriters[ch])
                {
                    // Prepare a temp buffer for this channel
                    std::vector<float> temp(numSamples, 0.0f);
                    const float *in = inputChannelData[ch];
                    float gain = 1.0f;
                    bool muted = false;
                    if (ch < (int)g_channels.size())
                    {
                        const auto &info = g_channels[ch];
                        gain = std::pow(10.0f, info.gain / 20.0f);
                        muted = info.muted || (anySolo && !info.solo);
                    }
                    if (in && !muted)
                    {
                        for (int i = 0; i < numSamples; ++i)
                            temp[i] = in[i] * gain;
                    }
                    // Write to file (single channel)
                    const float *channelPtrs[1] = {temp.data()};
                    g_channelWriters[ch]->writeFromFloatArrays(channelPtrs, 1, numSamples);
                }
            }
        }

        // --- VU and clip detection ---
        if ((int)g_levels.size() < numInputChannels)
            g_levels.resize(numInputChannels, 0.0f);
        if ((int)g_clipping.size() < numInputChannels)
            g_clipping.resize(numInputChannels, 0);

        for (int ch = 0; ch < numInputChannels; ++ch)
        {
            const float *in = inputChannelData[ch];
            float gain = 1.0f;
            bool muted = false;
            if (ch < (int)g_channels.size())
            {
                const auto &info = g_channels[ch];
                gain = std::pow(10.0f, info.gain / 20.0f);
                muted = info.muted || (anySolo && !info.solo);
            }
            float peak = 0.0f;
            bool clipped = false;
            if (in && !muted)
            {
                for (int i = 0; i < numSamples; ++i)
                {
                    float v = in[i] * gain;
                    if (std::abs(v) > peak)
                        peak = std::abs(v);
                    if (v >= 0.99f || v <= -0.99f)
                        clipped = true;
                }
            }
            g_levels[ch] = peak;
            g_clipping[ch] = clipped ? 1 : 0;
        }

        // Write to files if recording and not paused
        if (g_recordingState == RECORDING_ACTIVE && g_channelWriters.size() == (size_t)numInputChannels)
        {
            for (int ch = 0; ch < numInputChannels; ++ch)
            {
                if (g_channelWriters[ch])
                {
                    // Prepare a temp buffer for this channel
                    std::vector<float> temp(numSamples, 0.0f);
                    const float *in = inputChannelData[ch];
                    float gain = 1.0f;
                    bool muted = false;
                    if (ch < (int)g_channels.size())
                    {
                        const auto &info = g_channels[ch];
                        gain = std::pow(10.0f, info.gain / 20.0f);
                        muted = info.muted || (anySolo && !info.solo);
                    }
                    if (in && !muted)
                    {
                        for (int i = 0; i < numSamples; ++i)
                            temp[i] = in[i] * gain;
                    }
                    // Write to file (single channel)
                    const float *channelPtrs[1] = {temp.data()};
                    g_channelWriters[ch]->writeFromFloatArrays(channelPtrs, 1, numSamples);
                }
            }
        }
        // Zero unused output channels
        for (int ch = numInputChannels; ch < numOutputChannels; ++ch)
            if (outputChannelData[ch])
                std::fill(outputChannelData[ch], outputChannelData[ch] + numSamples, 0.0f);
    }

    void audioDeviceAboutToStart(juce::AudioIODevice *) override {}
    void audioDeviceStopped() override {}
};

static RecorderAudioCallback g_audioCallback;

/*
 * Device and channel enumeration using JUCE
 */

static std::unique_ptr<juce::AudioDeviceManager> g_deviceManager;
static std::vector<std::string> g_deviceNames; // To keep C string storage alive
static std::vector<std::unique_ptr<juce::AudioIODevice>> g_ioDevices;

void initDeviceManager()
{
    LOGD("initDeviceManager: start");
    std::lock_guard<std::recursive_mutex> lock(g_mutex);
    LOGD("initDeviceManager: after lock");
    if (!g_deviceManager)
    {
        LOGD("initDeviceManager: before make_unique");
        g_deviceManager = std::make_unique<juce::AudioDeviceManager>();
        LOGD("initDeviceManager: after make_unique");
        LOGD("initDeviceManager: before initialise");
        // PATCH: Add try/catch to log exceptions if any
        try
        {
            g_deviceManager->initialise(0, 0, nullptr, true, {}, nullptr);
            LOGD("initDeviceManager: after initialise");
        }
        catch (const std::exception &e)
        {
            LOGD("initDeviceManager: exception in initialise: %s", e.what());
        }
        catch (...)
        {
            LOGD("initDeviceManager: unknown exception in initialise");
        }
        LOGD("initDeviceManager: before addAudioCallback");
        g_deviceManager->addAudioCallback(&g_audioCallback);
        LOGD("initDeviceManager: after addAudioCallback");
    }
    LOGD("initDeviceManager: end");
}

void updateDevices()
{
    LOGD("updateDevices: start");
    std::lock_guard<std::recursive_mutex> lock(g_mutex);
    g_devices.clear();
    g_deviceNames.clear();
    g_ioDevices.clear();

    if (!g_deviceManager)
        initDeviceManager();

    auto &types = g_deviceManager->getAvailableDeviceTypes();
    int id = 0;
    for (auto *type : types)
    {
        type->scanForDevices();
        auto names = type->getDeviceNames(true);
        for (auto &name : names)
        {
            std::unique_ptr<juce::AudioIODevice> dev(type->createDevice(name, {}));
            if (dev && dev->getInputChannelNames().size() > 0)
            {
                g_deviceNames.push_back(name.toStdString());
                g_devices.push_back({id, g_deviceNames.back().c_str(), dev->getInputChannelNames().size()});
                g_ioDevices.push_back(std::move(dev));
                ++id;
            }
        }
    }
    if (g_devices.empty())
    {
        // Fallback: at least one dummy device
        g_deviceNames.push_back("No Devices");
        g_devices.push_back({0, g_deviceNames.back().c_str(), 0});
    }
    LOGD("updateDevices: end");
}

void updateChannelsForDevice(int deviceIndex)
{
    std::lock_guard<std::recursive_mutex> lock(g_mutex);
    g_channels.clear();
    g_levels.clear();
    g_clipping.clear();

    if (deviceIndex < 0 || deviceIndex >= (int)g_ioDevices.size())
        return;

    auto &dev = g_ioDevices[deviceIndex];
    auto channelNames = dev->getInputChannelNames();
    for (int i = 0; i < channelNames.size(); ++i)
    {
        std::string name = channelNames[i].toStdString();
        g_channels.push_back({i, strdup(name.c_str()), 0.0f, 0, 0});
        g_levels.push_back(0.0f);
        g_clipping.push_back(0);
    }
}

extern "C"
{

    int getNumInputDevices()
    {
        initDeviceManager();
        updateDevices();
        return static_cast<int>(g_devices.size());
    }

    AudioDeviceInfo getInputDeviceInfo(int deviceIndex)
    {
        initDeviceManager();
        updateDevices();
        if (deviceIndex < 0 || deviceIndex >= (int)g_devices.size())
            return {0, "Invalid", 0};
        return g_devices[deviceIndex];
    }

    int getNumInputChannels()
    {
        LOGD("getNumInputChannels: start");
        if (g_devices.empty())
            updateDevices();
        int num = g_devices[g_selectedDevice].numChannels;
        updateChannelsForDevice(g_selectedDevice);
        LOGD("getNumInputChannels: end, num=%d", num);
        return num;
    }

    AudioChannelInfo getInputChannelInfo(int channelIndex)
    {
        if (g_channels.empty())
            updateChannelsForDevice(g_selectedDevice);
        if (channelIndex < 0 || channelIndex >= (int)g_channels.size())
            return {0, "Invalid", 0.0f, 0, 0};
        return g_channels[channelIndex];
    }

    void selectInputDevice(int deviceIndex)
    {
        g_selectedDevice = deviceIndex;
        updateChannelsForDevice(deviceIndex);
    }

    void selectInputChannels(const int *channelIndices, int numChannels)
    {
        g_selectedChannels.assign(channelIndices, channelIndices + numChannels);
    }

    void setChannelGain(int channelIndex, float gainDb)
    {
        if (channelIndex >= 0 && channelIndex < (int)g_channels.size())
            g_channels[channelIndex].gain = gainDb;
    }

    void setChannelMute(int channelIndex, int muted)
    {
        if (channelIndex >= 0 && channelIndex < (int)g_channels.size())
            g_channels[channelIndex].muted = muted;
    }

    void setChannelSolo(int channelIndex, int solo)
    {
        if (channelIndex >= 0 && channelIndex < (int)g_channels.size())
            g_channels[channelIndex].solo = solo;
    }

    void startRecording()
    {
        std::lock_guard<std::recursive_mutex> lock(g_mutex);
        if (g_recordingState == RECORDING_ACTIVE)
            return; // Already recording
        g_recordingState = RECORDING_ACTIVE;
        g_channelWriters.clear();
        g_channelStreams.clear();

        // Create a file and writer for each input channel
        for (size_t ch = 0; ch < g_channels.size(); ++ch)
        {
            juce::String filename = juce::String("channel_") + juce::String(ch + 1) + ".wav";
            auto file = juce::File::getCurrentWorkingDirectory().getChildFile(filename);
            auto stream = std::make_unique<juce::FileOutputStream>(file);
            if (stream && stream->openedOk())
            {
                auto writer = std::unique_ptr<juce::AudioFormatWriter>(
                    g_wavFormat.createWriterFor(stream.get(), 48000, 1, 16, {}, 0));
                if (writer)
                {
                    g_channelStreams.push_back(std::move(stream));
                    g_channelWriters.push_back(std::move(writer));
                }
                else
                {
                    g_channelStreams.push_back(nullptr);
                    g_channelWriters.push_back(nullptr);
                }
            }
            else
            {
                g_channelStreams.push_back(nullptr);
                g_channelWriters.push_back(nullptr);
            }
        }
    }

    void stopRecording()
    {
        std::lock_guard<std::recursive_mutex> lock(g_mutex);
        g_recordingState = RECORDING_IDLE;
        g_channelWriters.clear();
        g_channelStreams.clear();
    }

    int isRecording()
    {
        return g_recordingState == RECORDING_ACTIVE ? 1 : 0;
    }

    void pauseRecording()
    {
        std::lock_guard<std::recursive_mutex> lock(g_mutex);
        if (g_recordingState == RECORDING_ACTIVE)
            g_recordingState = RECORDING_PAUSED;
    }

    void resumeRecording()
    {
        std::lock_guard<std::recursive_mutex> lock(g_mutex);
        if (g_recordingState == RECORDING_PAUSED)
            g_recordingState = RECORDING_ACTIVE;
    }

    RecordingState getRecordingState()
    {
        return g_recordingState;
    }

    const float *getInputLevels()
    {
        // TODO: Fill with real per-channel VU data
        return g_levels.data();
    }

    const int *getInputClipping()
    {
        // TODO: Fill with real per-channel clip status
        return g_clipping.data();
    }

    void native_audio_free(void *ptr)
    {
        free(ptr);
    }

} // extern "C"

#ifdef __ANDROID__
#include <jni.h>
extern "C"
{

    // JNIEXPORT/jint/JNIEnv* signatures for com.example.flutter_app.MainActivity
    JNIEXPORT jint JNICALL
    Java_com_example_flutter_1app_MainActivity_getNumInputDevicesJNI(JNIEnv *, jobject)
    {
        LOGD("JNI: getNumInputDevicesJNI called");
        try
        {
            int result = getNumInputDevices();
            LOGD("JNI: getNumInputDevicesJNI result=%d", result);
            return result;
        }
        catch (const std::exception &e)
        {
            LOGD("JNI: getNumInputDevicesJNI exception: %s", e.what());
            return -1;
        }
        catch (...)
        {
            LOGD("JNI: getNumInputDevicesJNI unknown exception");
            return -1;
        }
    }

    JNIEXPORT jint JNICALL
    Java_com_example_flutter_1app_MainActivity_getNumInputChannelsJNI(JNIEnv *, jobject)
    {
        LOGD("JNI: getNumInputChannelsJNI called");
        try
        {
            int result = getNumInputChannels();
            LOGD("JNI: getNumInputChannelsJNI result=%d", result);
            return result;
        }
        catch (const std::exception &e)
        {
            LOGD("JNI: getNumInputChannelsJNI exception: %s", e.what());
            return -1;
        }
        catch (...)
        {
            LOGD("JNI: getNumInputChannelsJNI unknown exception");
            return -1;
        }
    }
    JNIEXPORT jdoubleArray JNICALL
    Java_com_example_flutter_1app_MainActivity_getInputLevelsJNI(JNIEnv *env, jobject)
    {
        LOGD("JNI: getInputLevelsJNI called");
        try
        {
            int numChannels = getNumInputChannels();
            const float *levels = getInputLevels();
            jdoubleArray arr = env->NewDoubleArray(numChannels);
            if (arr && levels)
            {
                std::vector<jdouble> temp(numChannels);
                for (int i = 0; i < numChannels; ++i)
                    temp[i] = static_cast<jdouble>(levels[i]);
                env->SetDoubleArrayRegion(arr, 0, numChannels, temp.data());
            }
            LOGD("JNI: getInputLevelsJNI success, numChannels=%d", numChannels);
            return arr;
        }
        catch (const std::exception &e)
        {
            LOGD("JNI: getInputLevelsJNI exception: %s", e.what());
            return env->NewDoubleArray(0);
        }
        catch (...)
        {
            LOGD("JNI: getInputLevelsJNI unknown exception");
            return env->NewDoubleArray(0);
        }
    }

    JNIEXPORT jintArray JNICALL
    Java_com_example_flutter_1app_MainActivity_getInputClippingJNI(JNIEnv *env, jobject)
    {
        LOGD("JNI: getInputClippingJNI called");
        try
        {
            int numChannels = getNumInputChannels();
            const int *clipping = getInputClipping();
            jintArray arr = env->NewIntArray(numChannels);
            if (arr && clipping)
            {
                env->SetIntArrayRegion(arr, 0, numChannels, clipping);
            }
            LOGD("JNI: getInputClippingJNI success, numChannels=%d", numChannels);
            return arr;
        }
        catch (const std::exception &e)
        {
            LOGD("JNI: getInputClippingJNI exception: %s", e.what());
            return env->NewIntArray(0);
        }
        catch (...)
        {
            LOGD("JNI: getInputClippingJNI unknown exception");
            return env->NewIntArray(0);
        }
    }
    JNIEXPORT void JNICALL
    Java_com_example_flutter_1app_MainActivity_initJuceDeviceManagerJNI(JNIEnv *, jclass)
    {
        LOGD("JNI: initJuceDeviceManagerJNI called");
        try
        {
            initDeviceManager();
            LOGD("JNI: initJuceDeviceManagerJNI success");
        }
        catch (const std::exception &e)
        {
            LOGD("JNI: initJuceDeviceManagerJNI exception: %s", e.what());
        }
        catch (...)
        {
            LOGD("JNI: initJuceDeviceManagerJNI unknown exception");
        }
    }
}
#endif