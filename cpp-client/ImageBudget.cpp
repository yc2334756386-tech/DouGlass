#include "ImageBudget.hpp"
#include <algorithm>
#include <cmath>

namespace douglass {
ImageDecodePlan imageDecodePlan(std::size_t edge,std::size_t frames,std::size_t encodedBytes,bool animated,std::size_t available) noexcept {
    if(frames<=1||!animated)return {edge,1,1};
    if(encodedBytes>16*1024*1024||frames>2000)return {edge,1,1};
    const bool preview=edge>640;
    const std::size_t limit=(preview?8:3)*1024*1024,budget=available?std::min(limit,available):limit;
    const auto count=std::min(frames,std::size_t(preview?96:48));
    const auto pixelLimit=static_cast<std::size_t>(std::sqrt(budget/(4.*count)));
    edge=std::min({edge,pixelLimit,std::size_t(preview?640:384)});
    return {edge,1+(frames-1)/count,count};
}
double imageFrameDelay(double unclamped,double standard) noexcept {
    auto delay=std::isfinite(unclamped)&&unclamped>=.011?unclamped:standard;
    return std::isfinite(delay)&&delay>=.011?std::min(delay,60.):.1;
}
bool cacheDecodedImage(std::size_t edge,std::size_t bytes) noexcept {
    return edge<=1280&&bytes<=2*1024*1024;
}
AnimationMemoryBudget::Reservation AnimationMemoryBudget::reserve(std::size_t requested){
    std::lock_guard lock(mutex_);auto available=maximumBytes-bytes_;if(available<256*1024||reservations_.size()>=160)return {};
    auto bytes=std::min(requested,available);const auto ticket=++next_;reservations_[ticket]=bytes;bytes_+=bytes;return {ticket,bytes};
}
bool AnimationMemoryBudget::commit(std::uint64_t ticket,std::size_t actual){
    std::lock_guard lock(mutex_);auto found=reservations_.find(ticket);if(found==reservations_.end()||actual>found->second)return false;bytes_-=found->second-actual;found->second=actual;return true;
}
std::size_t AnimationMemoryBudget::release(std::uint64_t ticket){std::lock_guard lock(mutex_);auto found=reservations_.find(ticket);if(found==reservations_.end())return 0;auto bytes=found->second;bytes_-=bytes;reservations_.erase(found);return bytes;}
std::size_t AnimationMemoryBudget::bytes() const{std::lock_guard lock(mutex_);return bytes_;}
}
