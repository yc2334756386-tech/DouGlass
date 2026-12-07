#pragma once
#include "CachePolicy.hpp"

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace douglass {
// Single-owner state. The platform adapter performs I/O only for takeReady().
class ImageRequestQueue {
public:
    using ID = std::uint64_t;
    struct Request { ID ticket=0, job=0; bool created=false, promoted=false; };
    struct Ready { ID job; bool lowPriority; };
    struct Counts { std::size_t jobs, active, subscribers; };
    Request request(std::string key, bool lowPriority);
    std::optional<ID> cancel(ID ticket);
    std::vector<Ready> takeReady();
    std::vector<ID> finish(ID job);
    Counts counts() const noexcept;
    static constexpr std::size_t concurrency=4, maximumJobs=96, maximumSubscribers=512;
private:
    struct Job {
        std::string key;
        std::vector<ID> subscribers;
        bool lowPriority=false, active=false;
    };
    void erase(ID job);
    ID nextJob_=0,nextTicket_=0;
    std::size_t active_=0;
    std::unordered_map<ID,Job> jobs_;
    std::unordered_map<std::string,ID> byKey_;
    std::unordered_map<ID,ID> tickets_;
};

using ImageCacheBudget=ByteCacheBudget;
}
