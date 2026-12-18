#include "WorkInteractions.hpp"
#include <algorithm>
#include <limits>

namespace douglass {
void OptimisticToggle::reset(bool selected, std::int64_t count) noexcept {
    initial_ = confirmed_ = desired_ = selected;
    initialCount_ = std::max<std::int64_t>(0, count);
    inFlight_.reset();
}
ToggleSnapshot OptimisticToggle::snapshot() const noexcept {
    auto count = initialCount_;
    if (desired_ && !initial_ && count < std::numeric_limits<std::int64_t>::max()) ++count;
    if (!desired_ && initial_ && count > 0) --count;
    return {desired_, count, inFlight_.has_value()};
}
std::optional<bool> OptimisticToggle::beginRequest() noexcept {
    if (inFlight_ || desired_ == confirmed_) return std::nullopt;
    inFlight_ = desired_;
    return inFlight_;
}
void OptimisticToggle::finishRequest(bool success) noexcept {
    if (!inFlight_) return;
    if (success) confirmed_ = *inFlight_;
    else desired_ = confirmed_;
    inFlight_.reset();
}
}
