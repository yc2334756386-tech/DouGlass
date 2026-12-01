#pragma once
#include <cstddef>
#include <cstdint>
#include <limits>
#include <optional>

namespace douglass {
enum class PlaybackActivity { paused,waiting,playing };
bool playbackAtEnd(double position,double duration) noexcept;
std::optional<std::size_t> cycleQueueIndex(std::size_t index, std::size_t count, bool forward) noexcept;

struct HoldTierChange {
    double previousTarget, requestedRate, appliedRate, upward;
    std::uint64_t ticket;
};
class HoldBoost {
public:
    static constexpr double startingRate = 1.5;
    static constexpr double startBufferDelay = .28;
    static constexpr double tierBufferDelay = .11;
    static constexpr double bufferDecisionWindow = .85;
    static constexpr double bufferIndicatorDelay = 1.10;
    static double requiredBuffer(double targetRate,double position,double duration) noexcept;
    std::uint64_t begin(double originY, double maximum) noexcept;
    std::optional<HoldTierChange> move(double y) noexcept;
    std::optional<double> apply(std::uint64_t ticket) noexcept;
    std::optional<double> pendingRate(std::uint64_t ticket) const noexcept;
    bool end() noexcept;
    bool active() const noexcept { return active_; }
    bool waiting() const noexcept { return waiting_; }
    double maximum() const noexcept { return maximum_; }
    double playbackRate(double normal) const noexcept {
        return active_ && !waiting_ ? applied_ : normal;
    }
private:
    void cancelPending() noexcept;
    bool active_ = false;
    bool waiting_ = false;
    double originY_ = 0, maximum_ = 3, target_ = startingRate, applied_ = startingRate;
    std::uint64_t ticket_ = 0;
};
class RateChangeContinuity {
public:
    void reset() noexcept;
    void begin(double position,double now) noexcept;
    double displayPosition(double position,double now) noexcept;
    bool needsRecovery(double position,double now) noexcept;
    double checkpoint() const noexcept {return position_;}
private:
    double position_=0,deadline_=0;
    bool recovered_=false;
};
class PlaybackStartGate {
public:
    void reset() noexcept;
    void suspend() noexcept;
    void position(double seconds) noexcept;
    bool hasPosition() const noexcept;
    double targetPosition() const noexcept { return target_; }
    std::uint64_t beginPosition() noexcept;
    bool completePosition(std::uint64_t ticket,bool success) noexcept;
    bool claimStart(bool ready,PlaybackActivity activity,double currentRate,double desiredRate,double now) noexcept;
    void recordRateRequest(double desiredRate,double now) noexcept;
    bool hasStarted() const noexcept {return started_;}
    bool mayReplaceSource(bool failed,bool exhausted,bool rendered,double currentTime) const noexcept;
private:
    std::uint64_t ticket_=0;
    double target_=std::numeric_limits<double>::quiet_NaN();
    double requestedRate_=0,requestedAt_=0;
    bool seeking_=false,requested_=false,started_=false;
};
}
