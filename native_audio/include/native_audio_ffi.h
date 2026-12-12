#pragma once

#include <stdint.h>

#ifdef __cplusplus
extern "C"
{
#endif

    // Device and channel info
    typedef struct
    {
        int id;
        const char *name;
        int numChannels;
    } AudioDeviceInfo;

    typedef struct
    {
        int channelIndex;
        const char *name;
        float gain; // dB
        int muted;  // 0/1
        int solo;   // 0/1
    } AudioChannelInfo;

    // Device enumeration
    int getNumInputDevices();
    AudioDeviceInfo getInputDeviceInfo(int deviceIndex);

    // Channel enumeration for selected device
    int getNumInputChannels();
    AudioChannelInfo getInputChannelInfo(int channelIndex);

    // Device/channel selection
    void selectInputDevice(int deviceIndex);
    void selectInputChannels(const int *channelIndices, int numChannels);

    // Channel controls
    void setChannelGain(int channelIndex, float gainDb);
    void setChannelMute(int channelIndex, int muted);
    void setChannelSolo(int channelIndex, int solo);

    // Recording control
    void startRecording();
    void stopRecording();
    void pauseRecording();
    void resumeRecording();
    int isRecording();

    // Recording state enum and query
    typedef enum
    {
        RECORDING_IDLE = 0,
        RECORDING_ACTIVE = 1,
        RECORDING_PAUSED = 2,
        RECORDING_ERROR = -1
    } RecordingState;

    RecordingState getRecordingState();

    // Per-channel VU levels (returns pointer to array of floats, length = numChannels)
    const float *getInputLevels();

    // Per-channel clip status (returns pointer to array of ints, length = numChannels)
    const int *getInputClipping();

    // Utility: free memory allocated for arrays/strings returned to Dart
    void native_audio_free(void *ptr);

#ifdef __cplusplus
}
#endif