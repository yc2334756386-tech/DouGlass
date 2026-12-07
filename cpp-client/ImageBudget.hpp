#pragma once

#include <cstddef>
#include <cstdint>
#include <mutex>
#include <unordered_map>

namespace douglass {
struct ImageDecodePlan {
    std::size_t edge, frameStride, maximumFrames;
};
ImageDecodePlan imageDecodePlan(std::size_t edge,std::size_t frames,std::size_t encodedBytes,
                                bool animated,std::size_t budget=0) noexcept;
double imageFrameDelay(double unclamped,double standard) noexcept;
bool cacheDecodedImage(std::size_t edge,std::size_t bytes) noexcept;
class AnimationMemoryBudget {
public:
    struct Reservation {std::uint64_t ticket=0;std::size_t bytes=0;};
    Reservation reserve(std::size_t requested);
    bool commit(std::uint64_t ticket,std::size_t actual);
    std::size_t release(std::uint64_t ticket);
    std::size_t bytes() const;
    static constexpr std::size_t maximumBytes=32*1024*1024;
private:
    mutable std::mutex mutex_;
    std::unordered_map<std::uint64_t,std::size_t> reservations_;
    std::uint64_t next_=0;std::size_t bytes_=0;
};
}
