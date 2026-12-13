// Lock-free single-producer / single-consumer ring buffer of float samples.
// One thread writes, one thread reads (a callback and the writer thread, or
// two callbacks).
#pragma once

#include <algorithm>
#include <atomic>
#include <cstddef>
#include <cstring>
#include <vector>

class RingBuffer {
public:
    // Capacity is rounded up to a power of two.
    void reset(size_t minCapacity) {
        size_t cap = 1;
        while (cap < minCapacity) cap <<= 1;
        buffer_.assign(cap, 0.0f);
        mask_ = cap - 1;
        readPos_.store(0);
        writePos_.store(0);
    }

    size_t availableToRead() const {
        return writePos_.load(std::memory_order_acquire) - readPos_.load(std::memory_order_relaxed);
    }

    size_t availableToWrite() const {
        return buffer_.size() -
               (writePos_.load(std::memory_order_relaxed) - readPos_.load(std::memory_order_acquire));
    }

    // Writes all `count` samples or none. Returns false when there is no room.
    bool write(const float *data, size_t count) {
        if (count > availableToWrite()) return false;
        const size_t pos = writePos_.load(std::memory_order_relaxed);
        const size_t idx = pos & mask_;
        const size_t first = std::min(count, buffer_.size() - idx);
        std::memcpy(&buffer_[idx], data, first * sizeof(float));
        std::memcpy(&buffer_[0], data + first, (count - first) * sizeof(float));
        writePos_.store(pos + count, std::memory_order_release);
        return true;
    }

    // Drops up to `maxCount` of the oldest samples (consumer side).
    void skip(size_t maxCount) {
        const size_t count = std::min(maxCount, availableToRead());
        readPos_.store(readPos_.load(std::memory_order_relaxed) + count, std::memory_order_release);
    }

    // Reads up to `maxCount` samples, returns how many were read.
    size_t read(float *out, size_t maxCount) {
        const size_t count = std::min(maxCount, availableToRead());
        const size_t pos = readPos_.load(std::memory_order_relaxed);
        const size_t idx = pos & mask_;
        const size_t first = std::min(count, buffer_.size() - idx);
        std::memcpy(out, &buffer_[idx], first * sizeof(float));
        std::memcpy(out + first, &buffer_[0], (count - first) * sizeof(float));
        readPos_.store(pos + count, std::memory_order_release);
        return count;
    }

private:
    std::vector<float> buffer_;
    size_t mask_ = 0;
    std::atomic<size_t> readPos_{0};
    std::atomic<size_t> writePos_{0};
};
