#pragma once
#include "Core.hpp"
#include <cstddef>
#include <cstdint>
#include <list>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace douglass {
bool safeCacheKey(std::string_view key) noexcept;
bool isProgressiveCacheSource(std::string_view url) noexcept;
bool looksLikeMP4(std::span<const unsigned char> prefix) noexcept;
bool snapshotIsFresh(double timestamp, double now, double maxAge) noexcept;

// Main-owner LRU accounting shared by decoded images and history pages.
// Costs describe retained payload estimates, not total process memory.
class ByteCacheBudget {
public:
    struct Admission { bool accepted=false; std::vector<std::string> evicted; };
    explicit ByteCacheBudget(std::size_t bytes=12*1024*1024,std::size_t entries=160)
        : byteLimit_(bytes),entryLimit_(entries) {}
    ByteCacheBudget(const ByteCacheBudget &)=delete;
    ByteCacheBudget &operator=(const ByteCacheBudget &)=delete;
    bool touch(const std::string &key);
    Admission insert(std::string key,std::size_t cost);
    void clear() noexcept;
    std::size_t bytes() const noexcept { return bytes_; }
    std::size_t size() const noexcept { return index_.size(); }
private:
    struct Entry { std::string key; std::size_t cost; };
    std::size_t byteLimit_,entryLimit_,bytes_=0;
    std::list<Entry> recent_;
    std::unordered_map<std::string,std::list<Entry>::iterator> index_;
};

class VideoCacheBudget {
public:
    static constexpr std::size_t queueLimit = 50;
    static constexpr std::uint64_t fileLimit = 45ULL * 1024 * 1024;
    static constexpr std::uint64_t diskLimit = 384ULL * 1024 * 1024;

    void reset();
    bool canFit(std::uint64_t bytes) const noexcept;
    bool contains(const std::string &identifier) const { return sizes_.contains(identifier); }
    bool insert(std::string identifier, std::uint64_t bytes);
    bool remove(const std::string &identifier);
    std::size_t count() const noexcept { return sizes_.size(); }
    std::uint64_t bytes() const noexcept { return used_; }
private:
    std::unordered_map<std::string, std::uint64_t> sizes_;
    std::uint64_t used_ = 0;
};

// The queue owns compact work metadata. Media URLs still follow current player settings.
class VideoCacheQueue {
public:
    bool enqueue(Work work);
    bool erase(const std::string &identifier);
    void clear() noexcept;
    bool contains(const std::string &identifier) const { return identities_.contains(identifier); }
    std::span<const Work> works() const noexcept { return works_; }
private:
    std::vector<Work> works_;
    std::unordered_map<std::string,std::string> identities_;
    std::unordered_set<std::string> assets_;
};
}
