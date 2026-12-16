#include "wav_writer.h"

#include <algorithm>
#include <cmath>
#include <cstring>

#include <cerrno>

#include <sys/stat.h>
#include <unistd.h>

namespace {

// Largest size a 32-bit RIFF field can hold; past it the file becomes RF64.
const uint64_t kRiffLimit = 0xFFFFFFFFull;
// Payload of the ds64 chunk (riff size, data size, sample count, table length).
const uint32_t kDs64Size = 28;

void put16(uint8_t *&p, uint16_t v) {
    *p++ = uint8_t(v);
    *p++ = uint8_t(v >> 8);
}

void put32(uint8_t *&p, uint32_t v) {
    put16(p, uint16_t(v));
    put16(p, uint16_t(v >> 16));
}

void put64(uint8_t *&p, uint64_t v) {
    put32(p, uint32_t(v));
    put32(p, uint32_t(v >> 32));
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
    uint8_t header[kHeaderSize];
    buildHeader(header);
    if (std::fwrite(header, 1, sizeof(header), file_) != sizeof(header)) {
        std::fclose(file_);
        file_ = nullptr;
        return false;
    }
    return true;
}

// RIFF (or RF64) + JUNK (or ds64) + a WAVE_FORMAT_EXTENSIBLE fmt chunk + the
// data chunk header: 104 bytes. EXTENSIBLE is the only form that is formally
// valid for 24-bit and for more than two channels.
void WavWriter::buildHeader(uint8_t *out) const {
    const bool isFloat = bitDepth_ == 32;
    const uint16_t blockAlign = uint16_t(channels_ * bitDepth_ / 8);
    const uint64_t riffSize = dataBytes_ + kHeaderSize - 8;
    const bool rf64 = riffSize > kRiffLimit;

    uint8_t *p = out;
    putTag(p, rf64 ? "RF64" : "RIFF");
    put32(p, rf64 ? uint32_t(kRiffLimit) : uint32_t(riffSize));
    putTag(p, "WAVE");
    // Readers skip JUNK; once the sizes outgrow 32 bits it becomes ds64.
    putTag(p, rf64 ? "ds64" : "JUNK");
    put32(p, kDs64Size);
    put64(p, rf64 ? riffSize : 0);
    put64(p, rf64 ? dataBytes_ : 0);
    put64(p, rf64 && blockAlign ? dataBytes_ / blockAlign : 0);
    put32(p, 0);  // no table entries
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
    put32(p, rf64 ? uint32_t(kRiffLimit) : uint32_t(dataBytes_));
}

bool WavWriter::write(const float *samples, size_t frames) {
    if (!file_) return false;
    const size_t count = frames * size_t(channels_);
    const size_t bytes = count * size_t(bitDepth_ / 8);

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

bool WavWriter::flushHeader() {
    if (!file_) return false;
    // Push the buffered audio out first: a full disk shows up here, not in
    // fwrite, which only fills the stdio buffer.
    if (std::fflush(file_) != 0) return false;
    // pwrite at offset 0 leaves the stream position alone and, unlike fseek
    // with a long offset, works past 2 GB on 32-bit ABIs too.
    uint8_t header[kHeaderSize];
    buildHeader(header);
    return ::pwrite(fileno(file_), header, sizeof(header), 0) == ssize_t(sizeof(header));
}

bool WavWriter::close() {
    if (!file_) return true;
    bool ok = std::fflush(file_) == 0;
    if (!ok) {
        // The disk refused part of the audio. Make the header describe what
        // the file really holds, so it still opens everywhere.
        const int savedErrno = errno;
        struct stat st {};
        const uint64_t blockAlign = uint64_t(channels_) * uint64_t(bitDepth_ / 8);
        if (fstat(fileno(file_), &st) == 0 && blockAlign > 0) {
            const uint64_t onDisk = st.st_size > off_t(kHeaderSize) ? uint64_t(st.st_size) - kHeaderSize : 0;
            dataBytes_ = std::min(dataBytes_, onDisk / blockAlign * blockAlign);
        }
        errno = savedErrno;
    }
    uint8_t header[kHeaderSize];
    buildHeader(header);
    // The caller reads errno to tell why: keep the first failure's.
    const int flushErrno = errno;
    const bool headerOk =
        ::pwrite(fileno(file_), header, sizeof(header), 0) == ssize_t(sizeof(header));
    const int headerErrno = errno;
    const bool closed = std::fclose(file_) == 0;
    file_ = nullptr;
    if (!ok) {
        errno = flushErrno;
    } else if (!headerOk) {
        errno = headerErrno;
    }
    return ok && headerOk && closed;
}

int64_t WavWriter::frames() const {
    const uint64_t blockAlign = uint64_t(channels_) * uint64_t(bitDepth_ / 8);
    return blockAlign ? int64_t(dataBytes_ / blockAlign) : 0;
}
