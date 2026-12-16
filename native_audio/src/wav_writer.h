// Minimal streaming WAV writer: PCM 16/24-bit and 32-bit float.
//
// The header reserves room for an RF64 "ds64" chunk (as a JUNK chunk), so a
// take that grows past 4 GB is turned into an RF64 file in place (EBU Tech
// 3306) instead of being cut off. Below 4 GB the file is a plain WAV.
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

    // Bytes before the first sample.
    static constexpr size_t kHeaderSize = 104;

    // `samples` holds frames * channels interleaved floats in -1..1.
    // Returns false on a write error (errno tells why, e.g. ENOSPC).
    bool write(const float *samples, size_t frames);

    // Rewrites the header with the current sizes so that a crash or a killed
    // process still leaves a playable file. Returns false when the buffered
    // audio or the header could not be written.
    bool flushHeader();

    // Returns false when the last of the audio or the header was not written.
    bool close();

    bool isOpen() const { return file_ != nullptr; }

    // Frames the file holds. After a failed close() this is what reached the
    // disk, which can be less than what write() accepted.
    int64_t frames() const;

private:
    // Builds the header for the current sizes into `out` (kHeaderSize bytes).
    void buildHeader(uint8_t *out) const;

    FILE *file_ = nullptr;
    int sampleRate_ = 0;
    int channels_ = 0;
    int bitDepth_ = 0;
    uint64_t dataBytes_ = 0;
    std::vector<uint8_t> scratch_;
};
