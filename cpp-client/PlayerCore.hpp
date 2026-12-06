#pragma once
#include "PlaybackPolicy.hpp"
#include "ClientPolicy.hpp"
#include "MediaSources.hpp"
#include "ListPolicy.hpp"
#include <string>
#include <vector>

namespace douglass {
struct PlayerState {
    bool active=false,paused=false,backgroundMode=false,appInactive=false,pagingMotion=false;
    bool foregroundRebind=false,reportedView=false,receivedFirstFrame=false,dragging=false,seeking=false;
    bool alternateUsed=false,watchdogExhausted=false;
    unsigned recoveries=0;
    double rate=1,progress=-1,progressAt=0,lastPlaybackTime=0,firstFrameStarted=0;
};
enum class PlayerTask { play,position,recover,watchdog,tick,animate,prepare,live };
enum class WatchdogAction { none,restart,recover };
enum class EndAction { ignore,previewLoop,replay,advance };
enum class RateAction { blocked,unchanged,start,change };
struct PlayerObservation {
    bool hasPlayer=false,ready=false,failed=false,rendered=false,rewind=false,photo=false,live=false;
    bool backgroundAudio=false,applicationActive=true;
    double seconds=0,duration=0,currentRate=0;
    PlaybackActivity activity=PlaybackActivity::paused;
};
struct RecoveryPlan { enum Kind { skip,exhausted,retry } kind=skip;std::string source;double position=0;unsigned attempt=0; };
class GalleryAudioCore {
public:
    GalleryAudioProgress progress;
    void clear();
    void seed(const std::string &primary,const std::vector<std::string> &alternates);
    std::size_t merge(const std::vector<std::string> &sources,bool success);
    const std::string &source() const;
    std::size_t index() const noexcept{return index_;}
    std::size_t count() const noexcept{return sources_.size();}
    void advance() noexcept{++index_;}
    bool beginResolve() noexcept;
    void endResolve() noexcept{resolving_=false;}
    bool startupRetry(const PlayerState &,double position,bool empty,double now) const noexcept;
private:
    std::vector<std::string> sources_;std::size_t index_=0;bool resolving_=false,resolved_=false;
};
class FramePreviewCore {
public:
    void cancel() noexcept{++revision_;busy_=false;}
    void released() noexcept{busy_=false;}
    void busy(bool value) noexcept{busy_=value;}
    bool busy() const noexcept{return busy_;}
    std::uint64_t revision() const noexcept{return revision_;}
    void target(double seconds) noexcept;
    double target() const noexcept{return target_;}
    bool publish(double requested) const noexcept;
    bool refresh(double requested) const noexcept;
    void remember(std::int64_t key);
    void clear() noexcept{times_.clear();}
    std::vector<std::int64_t> nearest(double seconds) const;
private:
    std::uint64_t revision_=0;bool busy_=false;double target_=0;
    std::vector<std::int64_t> times_;
};
// Owns decisions and state; native adapters report observations and execute the
// resulting AVFoundation, layer and timer commands on their required thread.
class PlayerCore {
public:
    PlaybackStartGate start;
    RateChangeContinuity continuity;
    HoldBoost boost;
    GalleryAudioCore gallery;
    FramePreviewCore preview;
    const PlayerState &state() const noexcept{return state_;}
    void resetWork(double now) noexcept;
    void detach() noexcept;
    bool activate(bool value) noexcept;
    void pause(bool value,double now) noexcept;
    bool background() noexcept;
    void suspend() noexcept{state_.appInactive=true;}
    bool foreground(double now) noexcept;
    bool paging(bool value) noexcept;
    void resetClocks(double now) noexcept;
    void attached(double position,double current,bool rewind,double now) noexcept;
    void remember(double position) noexcept;
    void progress(double seconds,double now) noexcept;
    void observeProgress(double seconds,double now) noexcept;
    void touchProgress(double now) noexcept{state_.progressAt=now;}
    void frameClock(double now) noexcept{state_.firstFrameStarted=now;}
    void progressValue(double seconds) noexcept{state_.progress=seconds;}
    void seek(bool value) noexcept{state_.seeking=value;}
    void drag(bool value) noexcept{state_.dragging=value;}
    bool beginScrub(bool hasPlayer,bool rewind) noexcept;
    bool finishScrub(double seconds,bool hasPlayer,double now) noexcept;
    void completedSeek(double seconds,double now) noexcept;
    void firstFrame() noexcept{if(state_.active)state_.receivedFirstFrame=true;}
    bool viewed(double seconds,bool ready,bool photo) noexcept;
    bool watchedForRecommendation(double seconds,double duration,double rate,bool playing,double now) noexcept;
    int takeRecommendationSignal(const PlayerObservation &observation,double now) noexcept;
    void rebound(double now) noexcept{state_.foregroundRebind=false;resetClocks(now);}
    void resetRecovery() noexcept;
    bool allows(PlayerTask task,const PlayerObservation &) const noexcept;
    RecoveryPlan recover(const PlayerObservation &,bool local,std::string_view primary,std::string_view alternate,double now);
    WatchdogAction watchdog(const PlayerObservation &,double now) noexcept;
    EndAction ended(const PlayerObservation &,bool compact,bool autoScroll) const noexcept;
    RateAction changeRate(const PlayerObservation &,bool resumePaused,double now) noexcept;
    double desiredRate() const noexcept{return boost.playbackRate(state_.rate);}
    double danmakuRate(PlaybackActivity activity,double actual) const noexcept;
private:
    PlayerState state_;
    double interestTime_=0,interestPosition_=0,interestSampleAt_=0;
    bool interestRecorded_=false,completionRecorded_=false;
};
enum class MotionAction { none,fail,start,preroll };
struct MotionState {
    bool playing=false,finishing=false,prerolling=false,prerolled=false,started=false,rewinding=false,rewindNeeded=false;
    bool displayedFirstFrame=false,playbackPaused=false,embeddedAudioActive=false,hasEmbeddedAudio=false;
    std::uint64_t sequence=0,watchSequence=0;
    double requestedAt=0,preparedAt=0,commandAt=0,firstFrameAt=0;
};
class MotionPlaybackCore {
public:
    static constexpr double introDuration=.30,outroDuration=.60,scale=1.12;
    const MotionState &state() const noexcept{return state_;}
    void prepared(double now) noexcept{state_.preparedAt=now;}
    bool firstFrame(bool ready,double now) noexcept;
    bool audio(bool active) noexcept;
    void hasAudio(bool value) noexcept{state_.hasEmbeddedAudio=value;}
    MotionAction observe(bool ready,bool failed,double now) noexcept;
    bool play(double now) noexcept;
    bool pause(bool value) noexcept;
    bool beginRewind() noexcept;
    void rewound(bool success) noexcept;
    bool beginFinish() noexcept;
    void finished() noexcept;
    void surfaceRemoved() noexcept{state_.displayedFirstFrame=false;}
    void stop() noexcept;
    std::uint64_t watch() noexcept{return ++state_.watchSequence;}
    bool timeout(std::uint64_t ticket,bool firstFrame,bool ready) const noexcept;
    bool completePreroll(bool success) noexcept;
private:
    MotionState state_;
};
class MusicQueueCore {
public:
    std::vector<std::size_t> reset(std::span<const std::string> keys,std::size_t selected,std::string cursor,bool more);
    void stop();
    void wants(bool value) noexcept{wants_=value;}
    bool wants() const noexcept{return wants_;}
    std::size_t index() const noexcept{return index_;}
    std::size_t count() const noexcept{return ids_.size();}
    std::uint64_t revision() const noexcept{return revision_;}
    const std::string &cursor() const noexcept{return page_.cursor();}
    bool more() const noexcept{return page_.hasMore();}
    std::optional<std::size_t> advance(bool forward) noexcept;
    std::optional<std::uint64_t> beginPage() noexcept;
    std::vector<std::size_t> acceptPage(std::uint64_t ticket,std::span<const std::string> keys,std::string cursor,bool more,bool success);
private:
    CursorPage page_;
    std::unordered_set<std::string> ids_;
    std::uint64_t revision_=0;
    std::size_t index_=0;
    bool loading_=false,wants_=false;
};
}
