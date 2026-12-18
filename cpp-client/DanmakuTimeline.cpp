#include "DanmakuTimeline.hpp"
#include <algorithm>
#include <cmath>
#include <string_view>
#include <unordered_map>

namespace douglass {
namespace {
std::optional<std::int64_t> windowAt(double seconds) noexcept {
    if (!std::isfinite(seconds) || seconds < 0 || seconds > 1000000) return std::nullopt;
    return static_cast<std::int64_t>(seconds / 30);
}
}
void DanmakuTimeline::reset() noexcept {
    pending_.reset();
    loaded_.reset();
    rows_.clear();
    emitted_.clear();
}
void DanmakuTimeline::clearEmitted() noexcept {
    std::fill(emitted_.begin(), emitted_.end(), 0);
}
std::optional<std::int64_t> DanmakuTimeline::requestWindow(double seconds) noexcept {
    const auto window = windowAt(seconds);
    if (!window || pending_ || loaded_ == window) return std::nullopt;
    pending_ = window;
    return pending_;
}
bool DanmakuTimeline::acceptWindow(std::int64_t window, std::span<const DanmakuSample> samples) {
    if (pending_ != window) return false;
    pending_.reset();
    loaded_ = window;
    rows_.clear();
    rows_.reserve(samples.size());
    emitted_.assign(samples.size(), 0);
    std::unordered_map<std::string_view, std::size_t> firstByID;
    for (std::size_t index = 0; index < samples.size(); ++index) {
        const auto &sample = samples[index];
        const auto key = sample.id.empty() ? index : firstByID.try_emplace(sample.id, index).first->second;
        rows_.push_back({sample.offset, key, sample.hasText});
    }
    return true;
}
bool DanmakuTimeline::ready(double seconds) const noexcept {
    return loaded_ && loaded_ == windowAt(seconds) && !rows_.empty();
}
std::vector<DanmakuPlacement> DanmakuTimeline::place(double seconds, std::span<unsigned char> occupied) {
    std::vector<DanmakuPlacement> result;
    if (!ready(seconds) || occupied.empty()) return result;
    for (std::size_t index = 0; index < rows_.size(); ++index) {
        const auto &row = rows_[index];
        if (row.offset > seconds + .2 || row.offset < seconds - 1.2 || emitted_[row.emissionKey]) continue;
        for (std::size_t step = 0; step < occupied.size(); ++step) {
            const auto lane = (nextLane_ + step) % occupied.size();
            if (occupied[lane]) continue;
            emitted_[row.emissionKey] = 1;
            nextLane_ = (lane + 1) % occupied.size();
            if (row.hasText) {
                occupied[lane] = 1;
                result.push_back({index, lane});
            }
            break;
        }
    }
    return result;
}
bool danmakuBlocksLane(double age, double rightEdge, double width) noexcept {
    return age < .15 || rightEdge > width - 36;
}
double danmakuDuration(double textWidth, double width) noexcept {
    return (width + textWidth) / std::max(58., width / 5.5);
}
}
