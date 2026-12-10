#include "PlayerCore.hpp"
#include <algorithm>
#include <cmath>

namespace douglass {
void GalleryAudioCore::clear(){sources_.clear();index_=0;resolving_=resolved_=false;}
void GalleryAudioCore::seed(const std::string &primary,const std::vector<std::string> &alternates){if(sources_.empty())sources_=galleryAudioSources(primary,alternates);}
std::size_t GalleryAudioCore::merge(const std::vector<std::string> &sources,bool success){
    const auto before=sources_.size();for(const auto &url:sources)if(std::find(sources_.begin(),sources_.end(),url)==sources_.end())sources_.push_back(url);
    if(success&&!sources.empty()&&before==sources_.size()&&index_>=before)sources_.push_back(sources.front());return sources_.size()-before;
}
const std::string &GalleryAudioCore::source() const{static const std::string empty;return index_<sources_.size()?sources_[index_]:empty;}
bool GalleryAudioCore::beginResolve() noexcept{if(resolving_||resolved_)return false;resolving_=resolved_=true;return true;}
bool GalleryAudioCore::startupRetry(const PlayerState &s,double position,bool empty,double now) const noexcept{
    return !s.paused&&!s.pagingMotion&&s.lastPlaybackTime<=.05&&position<=.05&&empty&&index_+1<sources_.size()&&progress.startupDelayed(now);
}
void FramePreviewCore::target(double seconds) noexcept{if(std::isfinite(seconds)&&seconds>=0)target_=seconds;}
bool FramePreviewCore::publish(double requested) const noexcept{return std::abs(target_-requested)<.3;}
bool FramePreviewCore::refresh(double requested) const noexcept{return std::abs(target_-requested)>.04;}
void FramePreviewCore::remember(std::int64_t key){std::erase(times_,key);times_.push_back(key);if(times_.size()>48)times_.erase(times_.begin());}
std::vector<std::int64_t> FramePreviewCore::nearest(double seconds) const{
    std::vector<std::int64_t> result;for(auto key:times_)if(std::abs(key/2.-seconds)<1.01)result.push_back(key);
    std::stable_sort(result.begin(),result.end(),[&](auto a,auto b){return std::abs(a/2.-seconds)<std::abs(b/2.-seconds);});return result;
}
void PlayerCore::resetWork(double now) noexcept{
    bool active=state_.active,inactive=state_.appInactive,paging=state_.pagingMotion;state_=PlayerState{};state_.active=active;state_.appInactive=inactive;state_.pagingMotion=paging;resetClocks(now);boost.end();
    interestTime_=interestSampleAt_=0;
    interestRecorded_=completionRecorded_=false;
}
void PlayerCore::detach() noexcept{start.reset();continuity.reset();boost.end();gallery.clear();state_.seeking=false;interestSampleAt_=0;}
bool PlayerCore::activate(bool value) noexcept{bool changed=state_.active!=value;state_.active=value;return changed;}
void PlayerCore::pause(bool value,double now) noexcept{bool resume=state_.paused&&!value;state_.paused=value;if(resume)resetClocks(now);}
bool PlayerCore::background() noexcept{if(state_.backgroundMode)return false;state_.backgroundMode=true;return true;}
bool PlayerCore::foreground(double now) noexcept{state_.appInactive=false;if(!state_.backgroundMode)return false;state_.backgroundMode=false;state_.foregroundRebind=true;resetClocks(now);return true;}
bool PlayerCore::paging(bool value) noexcept{if(state_.pagingMotion==value)return false;state_.pagingMotion=value;return true;}
void PlayerCore::resetClocks(double now) noexcept{state_.progressAt=state_.firstFrameStarted=now;}
void PlayerCore::attached(double position,double current,bool rewind,double now) noexcept{
    state_.receivedFirstFrame=false;state_.progress=-1;resetClocks(now);
    if(rewind)start.position(0);else if(position>.1&&(!std::isfinite(current)||std::abs(position-current)>.25))start.position(position);
}
void PlayerCore::remember(double position) noexcept{if(std::isfinite(position)&&position>=0)state_.lastPlaybackTime=position;}
void PlayerCore::progress(double seconds,double now) noexcept{state_.progress=seconds;state_.progressAt=now;}
void PlayerCore::observeProgress(double seconds,double now) noexcept{if(std::isfinite(seconds)&&std::abs(seconds-state_.progress)>.08)progress(seconds,now);}
bool PlayerCore::beginScrub(bool player,bool rewind) noexcept{if(!player||state_.seeking||rewind)return false;continuity.reset();state_.dragging=true;interestSampleAt_=0;return true;}
bool PlayerCore::finishScrub(double seconds,bool player,double now) noexcept{state_.dragging=false;state_.progressAt=now;state_.seeking=player&&std::isfinite(seconds);return state_.seeking;}
void PlayerCore::completedSeek(double seconds,double now) noexcept{state_.seeking=false;remember(seconds);progress(seconds,now);}
bool PlayerCore::viewed(double seconds,bool ready,bool photo) noexcept{
    if(state_.reportedView||!state_.active||state_.paused||state_.seeking||state_.backgroundMode||state_.pagingMotion)return false;
    if(!ready||(!photo&&(!std::isfinite(seconds)||seconds<0)))return false;
    return state_.reportedView=true;
}
bool PlayerCore::watchedForRecommendation(double seconds,double duration,double rate,bool playing,double now) noexcept{
    if(completionRecorded_)return false;
    if(!playing||!std::isfinite(seconds)||!std::isfinite(rate)||rate<=0||!state_.receivedFirstFrame||!state_.active||
       state_.paused||state_.dragging||state_.seeking||state_.pagingMotion||state_.appInactive||state_.backgroundMode){
        interestSampleAt_=0;
        return false;
    }
    const double elapsed=now-interestSampleAt_,advance=seconds-interestPosition_;
    if(interestSampleAt_>0&&elapsed>0&&elapsed<=.7&&advance>0&&advance<=elapsed*rate+.3)
        interestTime_+=std::min(elapsed,advance/rate);
    interestSampleAt_=now;
    interestPosition_=seconds;
    const double threshold=std::isfinite(duration)&&duration>0?std::clamp(duration*.55,.65,3.):3.;
    if(interestRecorded_||interestTime_<threshold)return false;
    return interestRecorded_=true;
}
int PlayerCore::takeRecommendationSignal(const PlayerObservation &observation,double now) noexcept {
    const bool meaningful=watchedForRecommendation(observation.seconds,observation.duration,observation.currentRate,
        observation.activity==PlaybackActivity::playing,now);
    if(!completionRecorded_&&interestRecorded_&&state_.active&&!state_.paused&&!state_.dragging&&!state_.seeking&&
       !state_.pagingMotion&&!state_.appInactive&&!state_.backgroundMode&&std::isfinite(observation.duration)&&
       observation.duration>0&&interestTime_>=observation.duration*.65&&
       std::isfinite(observation.seconds)&&observation.seconds>=observation.duration*.90){
        completionRecorded_=true;
        return 2;
    }
    return meaningful?1:0;
}
void PlayerCore::resetRecovery() noexcept{state_.recoveries=0;state_.alternateUsed=false;state_.watchdogExhausted=false;}
bool PlayerCore::allows(PlayerTask task,const PlayerObservation &o) const noexcept{
    const auto &s=state_;
    switch(task){
    case PlayerTask::play:return o.hasPlayer&&s.active&&!s.paused&&!s.dragging&&!s.seeking;
    case PlayerTask::position:return o.hasPlayer&&o.ready&&!s.dragging&&!s.seeking&&start.hasPosition();
    case PlayerTask::recover:return s.active&&!s.paused&&!o.photo&&!s.backgroundMode&&!s.appInactive&&!s.pagingMotion;
    case PlayerTask::watchdog:return allows(PlayerTask::recover,o)&&o.hasPlayer&&!s.watchdogExhausted;
    case PlayerTask::tick:return o.hasPlayer&&!s.backgroundMode&&!s.appInactive&&!s.pagingMotion&&!o.rewind&&!start.hasPosition();
    case PlayerTask::animate:return s.active&&!s.paused&&!s.backgroundMode&&!s.appInactive&&!s.pagingMotion;
    case PlayerTask::prepare:return !s.active&&!o.hasPlayer&&!o.photo&&!o.live&&!s.appInactive&&!s.backgroundMode;
    case PlayerTask::live:return s.active&&!s.appInactive&&!s.backgroundMode;
    }return false;
}
RecoveryPlan PlayerCore::recover(const PlayerObservation &o,bool local,std::string_view primary,std::string_view alternate,double now){
    if(!allows(PlayerTask::recover,o)||primary.empty())return {};
    if(state_.recoveries>=2){state_.watchdogExhausted=true;return {RecoveryPlan::exhausted};}
    ++state_.recoveries;double position=o.rewind?0:continuity.displayPosition(o.seconds,now);if(!std::isfinite(position)||position<0)position=0;if(!o.rewind&&position<.05)position=std::max(0.,state_.lastPlaybackTime);
    bool useAlternate=!local&&!state_.alternateUsed&&!alternate.empty()&&alternate!=primary;
    if(useAlternate)state_.alternateUsed=true;return {RecoveryPlan::retry,std::string(useAlternate?alternate:primary),position,state_.recoveries};
}
WatchdogAction PlayerCore::watchdog(const PlayerObservation &o,double now) noexcept{
    if(!allows(PlayerTask::watchdog,o))return WatchdogAction::none;
    if(o.rewind||start.hasPosition())return now-state_.progressAt>=5||o.failed?WatchdogAction::recover:!state_.seeking?WatchdogAction::restart:WatchdogAction::none;
    if(state_.dragging||state_.seeking){resetClocks(now);return WatchdogAction::none;}
    observeProgress(o.seconds,now);
    bool ended=std::isfinite(o.duration)&&o.duration>0&&std::isfinite(o.seconds)&&o.seconds>=o.duration-.35;
    bool noFrame=!o.rendered&&!(o.backgroundAudio&&!o.applicationActive)&&now-state_.firstFrameStarted>=3.3;
    return noFrame||(!ended&&now-state_.progressAt>=4.5)||o.failed?WatchdogAction::recover:WatchdogAction::none;
}
EndAction PlayerCore::ended(const PlayerObservation &o,bool compact,bool automatic) const noexcept{
    if(!state_.active||state_.seeking||o.rewind||!playbackAtEnd(o.seconds,o.duration))return EndAction::ignore;
    if(state_.dragging)return EndAction::previewLoop;
    return !state_.paused&&!compact&&!state_.pagingMotion&&o.applicationActive&&automatic?EndAction::advance:EndAction::replay;
}
RateAction PlayerCore::changeRate(const PlayerObservation &o,bool resume,double now) noexcept{
    if(!allows(PlayerTask::play,o))return RateAction::blocked;
    if(resume||o.rewind||start.hasPosition()||!o.ready||o.activity==PlaybackActivity::paused)return RateAction::start;
    if(std::abs(o.currentRate-desiredRate())<.01)return RateAction::unchanged;
    start.recordRateRequest(desiredRate(),now);continuity.begin(o.seconds,now);return RateAction::change;
}
double PlayerCore::danmakuRate(PlaybackActivity activity,double actual) const noexcept{return state_.active&&!state_.paused&&!state_.backgroundMode&&!state_.appInactive&&!state_.seeking&&activity==PlaybackActivity::playing?std::max(0.,actual):0;}
bool MotionPlaybackCore::firstFrame(bool ready,double now) noexcept{if(!state_.playing||state_.finishing||state_.playbackPaused||state_.displayedFirstFrame||!ready)return false;state_.displayedFirstFrame=true;state_.firstFrameAt=now;return true;}
bool MotionPlaybackCore::audio(bool active) noexcept{if(state_.embeddedAudioActive==active)return false;state_.embeddedAudioActive=active;return true;}
MotionAction MotionPlaybackCore::observe(bool ready,bool failed,double now) noexcept{
    if(failed)return state_.playing?MotionAction::fail:MotionAction::none;
    if(!ready||state_.finishing||state_.rewinding||state_.rewindNeeded)return MotionAction::none;
    if(state_.playing){if(state_.started||state_.playbackPaused)return MotionAction::none;state_.started=true;state_.commandAt=now;return MotionAction::start;}
    if(state_.prerolling||state_.prerolled)return MotionAction::none;state_.prerolling=true;return MotionAction::preroll;
}
bool MotionPlaybackCore::play(double now) noexcept{if(state_.playing)return false;state_.playing=true;state_.requestedAt=now;state_.commandAt=state_.firstFrameAt=0;++state_.sequence;state_.prerolling=false;return true;}
bool MotionPlaybackCore::pause(bool value) noexcept{if(!state_.playing||state_.finishing||state_.playbackPaused==value)return false;state_.playbackPaused=value;if(value)++state_.watchSequence;return true;}
bool MotionPlaybackCore::beginRewind() noexcept{if(state_.rewinding||!state_.rewindNeeded)return false;state_.rewinding=true;return true;}
void MotionPlaybackCore::rewound(bool success) noexcept{state_.rewinding=false;if(success)state_.rewindNeeded=false;}
bool MotionPlaybackCore::beginFinish() noexcept{if(!state_.playing||state_.finishing)return false;state_.finishing=true;return true;}
void MotionPlaybackCore::finished() noexcept{state_.playing=state_.finishing=state_.started=state_.playbackPaused=state_.prerolled=false;state_.rewindNeeded=true;}
void MotionPlaybackCore::stop() noexcept{auto sequence=state_.sequence+1,watch=state_.watchSequence+1;state_=MotionState{};state_.sequence=sequence;state_.watchSequence=watch;}
bool MotionPlaybackCore::timeout(std::uint64_t ticket,bool firstFrame,bool ready) const noexcept{return state_.watchSequence==ticket&&state_.playing&&!state_.playbackPaused&&(firstFrame?!ready:!state_.finishing);}
bool MotionPlaybackCore::completePreroll(bool success) noexcept{if(!state_.prerolling)return false;state_.prerolling=false;state_.prerolled=success;return true;}
std::vector<std::size_t> MusicQueueCore::reset(std::span<const std::string> keys,std::size_t selected,std::string cursor,bool more){
    stop();page_.reset(std::move(cursor),more);std::vector<std::size_t> rows;std::unordered_map<std::string,std::size_t> positions;
    for(std::size_t row=0;row<keys.size();++row){if(keys[row].empty())continue;auto [found,inserted]=positions.emplace(keys[row],rows.size());if(selected==row)index_=found->second;if(inserted){ids_.insert(keys[row]);rows.push_back(row);}}return rows;
}
void MusicQueueCore::stop(){++revision_;ids_.clear();index_=0;loading_=wants_=false;page_.reset("0",false);}
std::optional<std::size_t> MusicQueueCore::advance(bool forward) noexcept{auto next=cycleQueueIndex(index_,ids_.size(),forward);if(next)index_=*next;return next;}
std::optional<std::uint64_t> MusicQueueCore::beginPage() noexcept{if(loading_||!page_.hasMore())return std::nullopt;loading_=true;return revision_;}
std::vector<std::size_t> MusicQueueCore::acceptPage(std::uint64_t ticket,std::span<const std::string> keys,std::string cursor,bool more,bool success){
    std::vector<std::size_t> added;if(ticket!=revision_||!loading_)return added;loading_=false;if(!success){page_.stop();return added;}
    for(std::size_t index=0;index<keys.size();++index)if(!keys[index].empty()&&ids_.insert(keys[index]).second)added.push_back(index);page_.accept(std::move(cursor),more);return added;
}
}
