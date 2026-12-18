#import "DGHoldDiagnostics.h"
#import "DGDiagnostics.h"
#import <QuartzCore/QuartzCore.h>
#include <algorithm>
#include <cmath>

namespace {
char PlayerObservation;
constexpr double SampleInterval = .025;
constexpr double ObservationWindow = .8;
constexpr double ClockResolution = .008;
constexpr double RateTolerance = .025;

double Milliseconds(double seconds) { return seconds * 1000; }
double EffectiveRate(AVPlayerItem *item) {
    CMTimebaseRef timebase = item.timebase;
    return timebase ? CMTimebaseGetEffectiveRate(timebase) : NAN;
}
double BufferedAhead(AVPlayerItem *item, double position) {
    if (!std::isfinite(position)) return 0;
    double ahead = 0;
    for (NSValue *value in item.loadedTimeRanges) {
        CMTimeRange range = value.CMTimeRangeValue;
        const double start = CMTimeGetSeconds(range.start);
        const double end = CMTimeGetSeconds(CMTimeRangeGetEnd(range));
        if (start <= position + .02 && end > position) ahead = std::max(ahead, end - position);
    }
    return ahead;
}
}

@implementation DGHoldDiagnostics {
    AVPlayer *_player;
    __weak AVPlayerLayer *_layer;
    dispatch_source_t _timer;
    NSUInteger _session, _command, _samples;
    double _started, _closingAt, _commandAt, _requestedRate;
    double _positionBefore, _lastPosition, _lastSample, _lastAdvance;
    double _firstAdvance, _firstTargetRate, _firstEffectiveRate, _lastEffectiveRate;
    double _maxClockGap, _maxUnchangedClock, _maxSampleGap;
    AVPlayerTimeControlStatus _lastState;
    BOOL _sampling;
}

- (instancetype)initWithPlayer:(AVPlayer *)player layer:(AVPlayerLayer *)layer {
    if ((self = [super init])) {
        static NSUInteger nextSession;
        _session = ++nextSession;
        _started = CACurrentMediaTime();
        _player = player;
        _layer = layer;
        [_player addObserver:self forKeyPath:@"rate" options:NSKeyValueObservingOptionNew context:&PlayerObservation];
        [_player addObserver:self forKeyPath:@"timeControlStatus" options:NSKeyValueObservingOptionNew context:&PlayerObservation];
    }
    return self;
}

- (BOOL)active { return _player != nil && DGDiagnosticEnabled(); }

- (void)event:(NSString *)name detail:(NSString *)detail {
    if (![self active]) return;
    DGDiagnostic([@"playback.boost." stringByAppendingString:name],
                 [NSString stringWithFormat:@"hold=%lu command=%lu at_ms=%.1f %@",
                  (unsigned long)_session, (unsigned long)_command, Milliseconds(CACurrentMediaTime() - _started), detail]);
}

- (void)observeValueForKeyPath:(NSString *)key ofObject:(id)object change:(NSDictionary *)change context:(void *)context {
    if (context != &PlayerObservation) {
        [super observeValueForKeyPath:key ofObject:object change:change context:context];
        return;
    }
    const double at = CACurrentMediaTime();
    NSNumber *value = change[NSKeyValueChangeNewKey];
    if (![value isKindOfClass:NSNumber.class]) return;
    __weak DGHoldDiagnostics *weak = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        DGHoldDiagnostics *self = weak;
        if (![self active]) return;
        // Attribute these callbacks by observation time, since they can be delivered after the next command.
        double elapsed = Milliseconds(at - self->_started);
        NSUInteger session = self->_session;
        if ([key isEqualToString:@"rate"])
            DGDiagnostic(@"playback.boost.native_rate", [NSString stringWithFormat:@"hold=%lu observed_at_ms=%.1f rate=%.2f",
                         (unsigned long)session, elapsed, value.doubleValue]);
        else
            DGDiagnostic(@"playback.boost.native_state", [NSString stringWithFormat:@"hold=%lu observed_at_ms=%.1f state=%ld",
                         (unsigned long)session, elapsed, (long)value.integerValue]);
    });
}

- (void)ensureTimer {
    if (_timer) return;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    const uint64_t interval = static_cast<uint64_t>(SampleInterval * NSEC_PER_SEC);
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, interval), interval, 3 * NSEC_PER_MSEC);
    __weak DGHoldDiagnostics *weak = self;
    dispatch_source_set_event_handler(_timer, ^{ [weak sample]; });
    dispatch_resume(_timer);
}

- (void)commandRate:(double)rate path:(NSString *)path {
    if (![self active]) return;
    if (_sampling) [self summarize:@"next_command"];
    ++_command;
    _requestedRate = rate;
    _positionBefore = _lastPosition = CMTimeGetSeconds(_player.currentTime);
    _samples = 0;
    _firstAdvance = _firstTargetRate = _firstEffectiveRate = -1;
    _maxClockGap = _maxUnchangedClock = _maxSampleGap = 0;
    _lastState = _player.timeControlStatus;
    _lastEffectiveRate = EffectiveRate(_player.currentItem);
    [self event:@"command" detail:[NSString stringWithFormat:@"path=%@ target=%.2f from=%.2f effective_before=%.3f state=%ld position=%.3f",
                                  path, rate, _player.rate, _lastEffectiveRate, (long)_lastState, _positionBefore]];
    _commandAt = _lastSample = _lastAdvance = CACurrentMediaTime();
    _sampling = YES;
}

- (void)commandReturned {
    if (![self active] || !_sampling) return;
    const double now = CACurrentMediaTime();
    const float rate = _player.rate;
    if (std::abs(rate - _requestedRate) < .01) _firstTargetRate = now - _commandAt;
    _lastEffectiveRate = EffectiveRate(_player.currentItem);
    if (std::abs(_lastEffectiveRate - _requestedRate) < RateTolerance) _firstEffectiveRate = now - _commandAt;
    [self event:@"command_return" detail:[NSString stringWithFormat:@"call_ms=%.1f reported_rate=%.2f effective_rate=%.3f state=%ld",
                                         Milliseconds(now - _commandAt), rate, _lastEffectiveRate, (long)_player.timeControlStatus]];
    [self ensureTimer];
}

- (void)sample {
    if (![self active]) { [self finish:@"logging_disabled"]; return; }
    const double now = CACurrentMediaTime();
    if (_sampling) {
        ++_samples;
        const double position = CMTimeGetSeconds(_player.currentTime);
        const float rate = _player.rate;
        const auto state = _player.timeControlStatus;
        AVPlayerItem *item = _player.currentItem;
        const double effectiveRate = EffectiveRate(item);
        _maxSampleGap = std::max(_maxSampleGap, now - _lastSample);
        _lastSample = now;
        if (_firstTargetRate < 0 && std::abs(rate - _requestedRate) < .01) _firstTargetRate = now - _commandAt;
        if (_firstEffectiveRate < 0 && std::abs(effectiveRate - _requestedRate) < RateTolerance)
            _firstEffectiveRate = now - _commandAt;
        if (std::isfinite(effectiveRate) &&
            (!std::isfinite(_lastEffectiveRate) || std::abs(effectiveRate - _lastEffectiveRate) >= RateTolerance)) {
            [self event:@"timebase_rate" detail:[NSString stringWithFormat:@"effective_rate=%.3f reported_rate=%.2f position=%.3f",
                                                 effectiveRate, rate, position]];
            _lastEffectiveRate = effectiveRate;
        }
        if (std::isfinite(position)) {
            if (std::isfinite(_lastPosition)) _maxClockGap = std::max(_maxClockGap, now - _lastAdvance);
            if (!std::isfinite(_lastPosition) || std::abs(position - _lastPosition) >= ClockResolution) {
                _lastAdvance = now;
                _lastPosition = position;
            } else {
                _maxUnchangedClock = std::max(_maxUnchangedClock, now - _lastAdvance);
            }
            if (_firstAdvance < 0 && position - _positionBefore >= ClockResolution) {
                _firstAdvance = now - _commandAt;
                [self event:@"clock_moved" detail:[NSString stringWithFormat:@"sample_ms=%.1f advanced_s=%.3f",
                                                  Milliseconds(_firstAdvance), position - _positionBefore]];
            }
        }
        if (_samples == 1 || state != _lastState) {
            [self event:@"sample" detail:[NSString stringWithFormat:@"rate=%.2f effective_rate=%.3f state=%ld waiting=%@ position=%.3f ahead_s=%.3f empty=%d keep_up=%d ready_for_display=%d muted=%d",
                                          rate, effectiveRate, (long)state, _player.reasonForWaitingToPlay ?: @"none", position,
                                          BufferedAhead(item, position), item.playbackBufferEmpty, item.playbackLikelyToKeepUp,
                                          _layer.readyForDisplay, _player.muted]];
            _lastState = state;
        }
        if (now - _commandAt >= ObservationWindow) [self summarize:@"window_complete"];
    }
    if (_closingAt && now >= _closingAt && !_sampling) { [self finish:@"gesture_complete"]; return; }
    if (!_sampling && !_closingAt) [self stopTimer];
}

- (void)summarize:(NSString *)reason {
    if (!_sampling) return;
    _sampling = NO;
    [self event:@"summary" detail:[NSString stringWithFormat:@"reason=%@ samples=%lu window_ms=%.1f target_seen_ms=%.1f timebase_target_ms=%.1f first_clock_ms=%.1f longest_clock_sample_gap_ms=%.1f unchanged_clock_sample_ms=%.1f longest_main_sample_gap_ms=%.1f advanced_s=%.3f final_rate=%.2f final_state=%ld",
                                   reason, (unsigned long)_samples, Milliseconds(CACurrentMediaTime() - _commandAt),
                                   _firstTargetRate < 0 ? -1 : Milliseconds(_firstTargetRate),
                                   _firstEffectiveRate < 0 ? -1 : Milliseconds(_firstEffectiveRate),
                                   _firstAdvance < 0 ? -1 : Milliseconds(_firstAdvance), Milliseconds(_maxClockGap),
                                   Milliseconds(_maxUnchangedClock), Milliseconds(_maxSampleGap), _lastPosition - _positionBefore,
                                   _player.rate, (long)_player.timeControlStatus]];
}

- (void)endGesture:(NSString *)reason {
    if (![self active]) { [self finish:@"logging_disabled"]; return; }
    [self event:@"gesture_end" detail:reason];
    _closingAt = CACurrentMediaTime() + ObservationWindow;
    [self ensureTimer];
}

- (void)stopTimer {
    if (!_timer) return;
    dispatch_source_cancel(_timer);
    _timer = nil;
}

- (void)finish:(NSString *)reason {
    if (!_player) return;
    [self summarize:reason];
    [self event:@"end" detail:reason];
    [self stopObserving];
}

- (void)stopObserving {
    [self stopTimer];
    [_player removeObserver:self forKeyPath:@"rate" context:&PlayerObservation];
    [_player removeObserver:self forKeyPath:@"timeControlStatus" context:&PlayerObservation];
    _player = nil;
}

- (void)dealloc { [self stopObserving]; }
@end
