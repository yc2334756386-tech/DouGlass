#pragma once
#include <cstddef>
#include <deque>
#include <span>
#include <string>
#include <vector>

namespace douglass {
struct FeedInterest {
    std::string workID, authorID, musicID;
    std::vector<std::string> topics;
    int strength=1;
};

class RecommendationPolicy {
public:
    static constexpr std::size_t historyLimit=60;
    bool observe(FeedInterest interest);
    void clear() noexcept { history_.clear(); }
    const std::deque<FeedInterest> &history() const noexcept { return history_; }
    std::vector<std::size_t> order(std::span<const FeedInterest> candidates) const;
private:
    std::deque<FeedInterest> history_;
};
}
