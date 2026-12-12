// Minimal streaming WAV writer: PCM 16/24-bit and 32-bit float.
#pragma once

#include <cstdint>
#include <cstdio>
#include <string>
#include <vector>

class WavWriter {
public:
    ~WavWriter() { close(); }

    // bitDepth: 16, 24 or 32 (float). Returns false if the file cannot be created.
    bool open(const std::string &path, int sampleRate, int channels, int bitDepth);

    // `samples` holds frames * channels interleaved floats in -1..1.
    // Returns false on a write error or when the 4 GB WAV limit is reached.
    bool write(const float *samples, size_t frames);

    // Rewrites the header with the current sizes so that a crash or a killed
    // process still leaves a playable file.
    void flushHeader();

    void close();

    bool isOpen() const { return file_ != nullptr; }

private:
    void writeHeader();

    FILE *file_ = nullptr;
    int sampleRate_ = 0;
    int channels_ = 0;
    int bitDepth_ = 0;
    uint64_t dataBytes_ = 0;
    std::vector<uint8_t> scratch_;
};
