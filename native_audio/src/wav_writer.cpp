#include "wav_writer.h"

#include <algorithm>
#include <cmath>
#include <cstring>

namespace {

// Data chunk must stay below 4 GB; leave room for the header.
const uint64_t kMaxDataBytes = 0xFFFFFFFFull - 128;

void put16(uint8_t *&p, uint16_t v) {
    *p++ = uint8_t(v);
    *p++ = uint8_t(v >> 8);
}

void put32(uint8_t *&p, uint32_t v) {
    put16(p, uint16_t(v));
    put16(p, uint16_t(v >> 16));
}

void putTag(uint8_t *&p, const char *tag) {
    std::memcpy(p, tag, 4);
    p += 4;
}

}  // namespace

bool WavWriter::open(const std::string &path, int sampleRate, int channels, int bitDepth) {
    close();
    file_ = std::fopen(path.c_str(), "wb");
    if (!file_) return false;
    std::setvbuf(file_, nullptr, _IOFBF, 1 << 16);
    sampleRate_ = sampleRate;
    channels_ = channels;
    bitDepth_ = bitDepth;
    dataBytes_ = 0;
    writeHeader();
    return true;
}

// Always writes a WAVE_FORMAT_EXTENSIBLE header (68 bytes): it is the only
// form that is formally valid for 24-bit and for more than two channels.
void WavWriter::writeHeader() {
    const bool isFloat = bitDepth_ == 32;
    const uint16_t blockAlign = uint16_t(channels_ * bitDepth_ / 8);
    const uint32_t dataSize = uint32_t(std::min(dataBytes_, kMaxDataBytes));

    uint8_t header[68];
    uint8_t *p = header;
    putTag(p, "RIFF");
    put32(p, dataSize + sizeof(header) - 8);
    putTag(p, "WAVE");
    putTag(p, "fmt ");
    put32(p, 40);
    put16(p, 0xFFFE);  // WAVE_FORMAT_EXTENSIBLE
    put16(p, uint16_t(channels_));
    put32(p, uint32_t(sampleRate_));
    put32(p, uint32_t(sampleRate_) * blockAlign);
    put16(p, blockAlign);
    put16(p, uint16_t(bitDepth_));
    put16(p, 22);                   // cbSize
    put16(p, uint16_t(bitDepth_));  // valid bits per sample
    // Channel mask: front left/right for mono and stereo, unspecified otherwise.
    put32(p, channels_ == 1 ? 0x4 : channels_ == 2 ? 0x3 : 0);
    // Sub-format GUID: KSDATAFORMAT_SUBTYPE_PCM or _IEEE_FLOAT.
    put16(p, isFloat ? 3 : 1);
    static const uint8_t guidTail[14] = {0x00, 0x00, 0x00, 0x00, 0x10, 0x00, 0x80,
                                         0x00, 0x00, 0xAA, 0x00, 0x38, 0x9B, 0x71};
    std::memcpy(p, guidTail, sizeof(guidTail));
    p += sizeof(guidTail);
    putTag(p, "data");
    put32(p, dataSize);

    std::fseek(file_, 0, SEEK_SET);
    std::fwrite(header, 1, sizeof(header), file_);
    std::fseek(file_, 0, SEEK_END);
}

bool WavWriter::write(const float *samples, size_t frames) {
    if (!file_) return false;
    const size_t count = frames * size_t(channels_);
    const size_t bytes = count * size_t(bitDepth_ / 8);
    if (dataBytes_ + bytes > kMaxDataBytes) return false;

    const void *src = samples;
    if (bitDepth_ != 32) {
        scratch_.resize(bytes);
        uint8_t *out = scratch_.data();
        if (bitDepth_ == 16) {
            for (size_t i = 0; i < count; ++i) {
                const float s = std::max(-1.0f, std::min(1.0f, samples[i]));
                const int32_t v = int32_t(std::lrintf(s * 32767.0f));
                *out++ = uint8_t(v);
                *out++ = uint8_t(v >> 8);
            }
        } else {  // 24-bit
            for (size_t i = 0; i < count; ++i) {
                const float s = std::max(-1.0f, std::min(1.0f, samples[i]));
                const int32_t v = int32_t(std::lrintf(s * 8388607.0f));
                *out++ = uint8_t(v);
                *out++ = uint8_t(v >> 8);
                *out++ = uint8_t(v >> 16);
            }
        }
        src = scratch_.data();
    }
    // Android is little-endian on every supported ABI, so floats go out as is.
    if (std::fwrite(src, 1, bytes, file_) != bytes) return false;
    dataBytes_ += bytes;
    return true;
}

void WavWriter::flushHeader() {
    if (!file_) return;
    writeHeader();
    std::fflush(file_);
}

void WavWriter::close() {
    if (!file_) return;
    writeHeader();
    std::fclose(file_);
    file_ = nullptr;
}
