#include "CachePolicy.hpp"
#include <algorithm>
#include <cmath>
#include <utility>

namespace douglass {
bool safeCacheKey(std::string_view key) noexcept {
    return !key.empty() && key.size() <= 100 && std::ranges::all_of(key, [](unsigned char character) {
        return (character >= '0' && character <= '9') ||
               (character >= 'a' && character <= 'z') ||
               (character >= 'A' && character <= 'Z') || character == '_' || character == '-';
    });
}
bool isProgressiveCacheSource(std::string_view url) noexcept {
    constexpr std::string_view playlist = ".m3u8";
    return !url.empty() && std::search(url.begin(), url.end(), playlist.begin(), playlist.end(),
        [](unsigned char actual, unsigned char expected) {
            return (actual >= 'A' && actual <= 'Z' ? actual + ('a' - 'A') : actual) == expected;
        }) == url.end();
}
bool looksLikeMP4(std::span<const unsigned char> prefix) noexcept {
    if (prefix.size() < 12) return false;
    constexpr std::string_view type = "ftyp";
    for (std::size_t index = 4; index + type.size() <= prefix.size(); index += 4) {
        if (std::equal(type.begin(), type.end(), prefix.begin() + index)) return true;
    }
    return false;
}
bool snapshotIsFresh(double timestamp, double now, double maxAge) noexcept {
    const auto age = now - timestamp;
    return std::isfinite(age) && age >= 0 && age <= maxAge;
}
void VideoCacheBudget::reset() {
    sizes_.clear();
    used_ = 0;
}
bool VideoCacheBudget::canFit(std::uint64_t bytes) const noexcept {
    return bytes > 0 && bytes <= fileLimit && bytes <= diskLimit - used_;
}
bool VideoCacheBudget::insert(std::string identifier, std::uint64_t bytes) {
    if (identifier.empty() || !canFit(bytes)) return false;
    if (!sizes_.try_emplace(std::move(identifier), bytes).second) return false;
    used_ += bytes;
    return true;
}
bool VideoCacheBudget::remove(const std::string &identifier) {
    const auto found = sizes_.find(identifier);
    if (found == sizes_.end()) return false;
    used_ -= found->second;
    sizes_.erase(found);
    return true;
}
bool VideoCacheQueue::enqueue(Work work) {
    if(works_.size()>=VideoCacheBudget::queueLimit||!safeCacheKey(work.id)||!work.playable()||contains(work.id))return false;
    auto asset=workIdentity(work);
    if(!assets_.insert(asset).second)return false;
    identities_.emplace(work.id,std::move(asset));
    works_.push_back(workSummary(std::move(work)));
    return true;
}
bool VideoCacheQueue::erase(const std::string &identifier) {
    auto found=identities_.find(identifier);
    if(found==identities_.end())return false;
    assets_.erase(found->second);
    std::erase_if(works_,[&](const Work &work){return work.id==identifier;});
    identities_.erase(found);
    return true;
}
void VideoCacheQueue::clear() noexcept {
    works_.clear();
    identities_.clear();
    assets_.clear();
}
bool ByteCacheBudget::touch(const std::string &key) {
    const auto found=index_.find(key);
    if(found==index_.end())return false;
    recent_.splice(recent_.begin(),recent_,found->second);
    return true;
}
ByteCacheBudget::Admission ByteCacheBudget::insert(std::string key,std::size_t cost) {
    Admission result;
    if(key.empty()||cost==0||cost>byteLimit_||entryLimit_==0)return result;
    if(const auto found=index_.find(key);found!=index_.end()){
        bytes_-=found->second->cost;
        recent_.erase(found->second);
        index_.erase(found);
    }
    while(!recent_.empty()&&(bytes_>byteLimit_-cost||index_.size()>=entryLimit_)){
        Entry &old=recent_.back();
        bytes_-=old.cost;
        index_.erase(old.key);
        result.evicted.push_back(std::move(old.key));
        recent_.pop_back();
    }
    recent_.push_front({std::move(key),cost});
    index_.emplace(recent_.front().key,recent_.begin());
    bytes_+=cost;
    result.accepted=true;
    return result;
}
void ByteCacheBudget::clear() noexcept {
    index_.clear();
    recent_.clear();
    bytes_=0;
}
}
