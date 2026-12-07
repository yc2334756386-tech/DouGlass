#include "PlaybackPolicy.hpp"
#include "ClientPolicy.hpp"
#include <algorithm>
#include <cmath>

namespace douglass {
bool playbackAtEnd(double position,double duration) noexcept {
    if(!std::isfinite(position)||!std::isfinite(duration)||position<=0||duration<=0)return false;
    const double tolerance=std::min(.15,duration*.01);
    return position>=duration-tolerance;
}
std::optional<std::size_t> cycleQueueIndex(std::size_t index, std::size_t count, bool forward) noexcept {
    if (index >= count) return std::nullopt;
    if (forward) return index == count - 1 ? 0 : index + 1;
    return index == 0 ? count - 1 : index - 1;
}
std::uint64_t HoldBoost::begin(double originY, double maximum) noexcept {
    active_ = true;
    waiting_ = true;
    originY_ = originY;
    maximum_ = std::isfinite(maximum) && maximum >= 2 && maximum <= 4 ? maximum : 3;
    target_ = applied_ = startingRate;
    return ++ticket_;
}
std::optional<HoldTierChange> HoldBoost::move(double y) noexcept {
    if (!active_ || !std::isfinite(y)) return std::nullopt;
    const double upward = originY_ - y;
    const double requested = holdRate(upward, maximum_, target_);
    if (std::abs(requested - target_) < .01) return std::nullopt;
    if (waiting_) {
        target_ = requested;
        return std::nullopt;
    }
    const HoldTierChange change{target_, requested, applied_, upward, ++ticket_};
    target_ = requested;
    return change;
}
std::optional<double> HoldBoost::apply(std::uint64_t ticket) noexcept {
    if (!pendingRate(ticket)) return std::nullopt;
    waiting_ = false;
    applied_ = target_;
    return applied_;
}
std::optional<double> HoldBoost::pendingRate(std::uint64_t ticket) const noexcept {
    if (!active_ || ticket != ticket_ || (!waiting_ && std::abs(target_ - applied_) < .01)) return std::nullopt;
    return target_;
}
double HoldBoost::requiredBuffer(double targetRate,double position,double duration) noexcept {
    constexpr double realTimeReserve = .45;
    const double reserve = realTimeReserve * targetRate;
    if (std::isfinite(position) && std::isfinite(duration) && duration > position)
        return std::min(reserve, duration - position);
    return reserve;
}
void HoldBoost::cancelPending() noexcept {
    ++ticket_;
    target_ = applied_;
}
bool HoldBoost::end() noexcept {
    const bool skipped = active_ && (waiting_ || std::abs(target_ - applied_) > .01);
    active_ = false;
    waiting_ = false;
    cancelPending();
    return skipped;
}
void RateChangeContinuity::reset() noexcept {
    deadline_=0;
    recovered_=false;
}
void RateChangeContinuity::begin(double position,double now) noexcept {
    if(!std::isfinite(position)||position<0)return;
    const bool continuing=deadline_>now;
    if(!continuing)recovered_=false;
    position_=continuing?std::max(position_,position):position;
    deadline_=now+.8;
}
double RateChangeContinuity::displayPosition(double position,double now) noexcept {
    if(deadline_<=now)return position;
    if(std::isfinite(position))position_=std::max(position_,position);
    return position_;
}
bool RateChangeContinuity::needsRecovery(double position,double now) noexcept {
    if(recovered_||deadline_<=now||!std::isfinite(position)||position<0||position+.25>=position_)return false;
    recovered_=true;
    return true;
}
void PlaybackStartGate::reset() noexcept {
    ++ticket_;
    target_=std::numeric_limits<double>::quiet_NaN();
    seeking_=requested_=started_=false;
    requestedRate_=requestedAt_=0;
}
void PlaybackStartGate::suspend() noexcept {requested_=false;}
void PlaybackStartGate::position(double seconds) noexcept {
    ++ticket_;
    target_=std::isfinite(seconds)&&seconds>=0?seconds:0;
    seeking_=false;
    requested_=false;
}
bool PlaybackStartGate::hasPosition() const noexcept {return std::isfinite(target_);}
std::uint64_t PlaybackStartGate::beginPosition() noexcept {
    if(!hasPosition()||seeking_)return 0;
    seeking_=true;
    return ++ticket_;
}
bool PlaybackStartGate::completePosition(std::uint64_t ticket,bool success) noexcept {
    if(!seeking_||ticket!=ticket_)return false;
    seeking_=false;
    if(success)target_=std::numeric_limits<double>::quiet_NaN();
    return true;
}
bool PlaybackStartGate::claimStart(bool ready,PlaybackActivity activity,double currentRate,double desiredRate,double now) noexcept {
    if(!ready||hasPosition()||seeking_||!std::isfinite(desiredRate)||desiredRate<=0)return false;
    if(activity==PlaybackActivity::playing&&std::abs(currentRate-desiredRate)<.01){
        started_=true;
        return false;
    }
    const bool same=requested_&&std::abs(requestedRate_-desiredRate)<.01;
    if(same&&(activity==PlaybackActivity::waiting||now-requestedAt_<.35))return false;
    recordRateRequest(desiredRate,now);
    return true;
}
void PlaybackStartGate::recordRateRequest(double desiredRate,double now) noexcept {
    requested_=started_=true;
    requestedRate_=desiredRate;
    requestedAt_=now;
}
bool PlaybackStartGate::mayReplaceSource(bool failed,bool exhausted,bool rendered,double currentTime) const noexcept {
    if(failed||exhausted)return true;
    return !started_&&!rendered&&(!std::isfinite(currentTime)||currentTime<=.01);
}
}
