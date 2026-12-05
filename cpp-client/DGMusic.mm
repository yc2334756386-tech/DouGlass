#import "DGCommon.h"
#import <MediaPlayer/MediaPlayer.h>
#import "DGDiagnostics.h"
#include "ListPolicy.hpp"
#include "PlaybackPolicy.hpp"
#include "PlayerCore.hpp"

static void DGMusicSetRemoteCommands(BOOL enabled, BOOL queue) {
 MPRemoteCommandCenter *commands=MPRemoteCommandCenter.sharedCommandCenter;
 commands.playCommand.enabled=enabled;
 commands.pauseCommand.enabled=enabled;
 commands.togglePlayPauseCommand.enabled=enabled;
 commands.changePlaybackPositionCommand.enabled=enabled;
 commands.nextTrackCommand.enabled=enabled&&queue;
 commands.previousTrackCommand.enabled=enabled&&queue;
}

@interface DGMusicSession:NSObject { @public douglass::MusicQueueCore core; }
@property(nonatomic,strong) AVPlayer *player;
@property(nonatomic,strong) NSDictionary *music;
@property(nonatomic,strong) UIImage *artwork;
@property(nonatomic,strong) DGImage *artworkLoader;
@property(nonatomic,strong) id clock,endToken;
@property(nonatomic,copy) NSArray<NSArray *> *remoteTargets;
@property(nonatomic,strong) NSArray<NSDictionary *> *queue;
@property(nonatomic,strong) DGBridge *queueBridge;
@property(nonatomic,weak) UIViewController *owner;
- (void)playItem:(NSDictionary *)music;
- (void)advance:(NSInteger)delta;
- (void)loadQueue;
- (void)publish;
- (void)pause;
- (void)connectRemoteControls;
- (void)disconnectRemoteControls;
@end
static DGMusicSession *DGMusicShared(void){static DGMusicSession *session;static dispatch_once_t once;dispatch_once(&once,^{session=[DGMusicSession new];});return session;}
@implementation DGMusicSession
- (instancetype)init{if((self=[super init])){
 [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(interruption:) name:AVAudioSessionInterruptionNotification object:nil];
 }return self;}
- (void)connectRemoteControls {
 if(self.remoteTargets.count)return;
 MPRemoteCommandCenter *commands=MPRemoteCommandCenter.sharedCommandCenter;__weak DGMusicSession *weak=self;
 id play=[commands.playCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event){dispatch_async(dispatch_get_main_queue(),^{DGMusicSession *s=weak;if(!s.player)return;s->core.wants(true);[s.player play];[s publish];});return MPRemoteCommandHandlerStatusSuccess;}];
 id pause=[commands.pauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event){dispatch_async(dispatch_get_main_queue(),^{[weak pause];});return MPRemoteCommandHandlerStatusSuccess;}];
 id toggle=[commands.togglePlayPauseCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event){dispatch_async(dispatch_get_main_queue(),^{DGMusicSession *s=weak;if(!s.player)return;if(s.player.rate>0||s->core.wants())[s pause];else{s->core.wants(true);[s.player play];[s publish];}});return MPRemoteCommandHandlerStatusSuccess;}];
 id seek=[commands.changePlaybackPositionCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event){NSTimeInterval position=((MPChangePlaybackPositionCommandEvent *)event).positionTime;dispatch_async(dispatch_get_main_queue(),^{DGMusicSession *s=weak;AVPlayer *player=s.player;[player seekToTime:CMTimeMakeWithSeconds(position,600) completionHandler:^(BOOL ok){dispatch_async(dispatch_get_main_queue(),^{if(s.player==player)[s publish];});}];});return MPRemoteCommandHandlerStatusSuccess;}];
 id next=[commands.nextTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event){dispatch_async(dispatch_get_main_queue(),^{[weak advance:1];});return MPRemoteCommandHandlerStatusSuccess;}];
 id previous=[commands.previousTrackCommand addTargetWithHandler:^MPRemoteCommandHandlerStatus(MPRemoteCommandEvent *event){dispatch_async(dispatch_get_main_queue(),^{[weak advance:-1];});return MPRemoteCommandHandlerStatusSuccess;}];
 self.remoteTargets=@[@[commands.playCommand,play],@[commands.pauseCommand,pause],@[commands.togglePlayPauseCommand,toggle],
                      @[commands.changePlaybackPositionCommand,seek],@[commands.nextTrackCommand,next],@[commands.previousTrackCommand,previous]];
 [UIApplication.sharedApplication beginReceivingRemoteControlEvents];
}
- (void)disconnectRemoteControls {
 if(!self.remoteTargets.count)return;
 for(NSArray *entry in self.remoteTargets)[(MPRemoteCommand *)entry[0] removeTarget:entry[1]];
 self.remoteTargets=nil;
 DGMusicSetRemoteCommands(NO,NO);
 MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo=nil;
 [UIApplication.sharedApplication endReceivingRemoteControlEvents];
}
- (void)playItem:(NSDictionary *)music{
 NSString *url=Text(String(music[@"url"]));if(!url.length)return;
 core.wants(true);
 [self connectRemoteControls];
 DGMusicSetRemoteCommands(YES,self.queue.count>0);
 [[AVAudioSession sharedInstance]setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeDefault options:0 error:nil];[[AVAudioSession sharedInstance]setActive:YES error:nil];
 BOOL same=[Text(String(self.music[@"id"]))isEqualToString:Text(String(music[@"id"]))]&&[Text(String(self.music[@"url"]))isEqualToString:url];
 if(!same||!_player){if(_clock&&_player)[_player removeTimeObserver:_clock];if(_endToken)[NSNotificationCenter.defaultCenter removeObserver:_endToken];[_player pause];_music=music.copy;_artwork=nil;__weak DGMusicSession *weak=self;AVPlayerItem *item=[AVPlayerItem playerItemWithAsset:Asset(url)];_player=[AVPlayer playerWithPlayerItem:item];_player.automaticallyWaitsToMinimizeStalling=NO;
  _clock=[_player addPeriodicTimeObserverForInterval:CMTimeMakeWithSeconds(1,600) queue:dispatch_get_main_queue() usingBlock:^(CMTime time){DGMusicSession *s=weak;[s publish];}];
  _endToken=[NSNotificationCenter.defaultCenter addObserverForName:AVPlayerItemDidPlayToEndTimeNotification object:item queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note){DGMusicSession *s=weak;if(note.object!=s.player.currentItem)return;if(s.queue.count)[s advance:1];else{[s.player seekToTime:kCMTimeZero];[s pause];}}];
  [_artworkLoader remote:@""];_artworkLoader=[DGImage new];_artworkLoader.maximumPixelSize=480;
  _artworkLoader.lowPriority=YES;
  NSString *identifier=Text(String(music[@"id"]));
  _artworkLoader.imageReady=^(UIImage *image){
   DGMusicSession *session=weak;
   if(session&&[Text(String(session.music[@"id"]))isEqualToString:identifier]){
    session.artwork=image;[session publish];
   }
  };
  [_artworkLoader remote:Text(String(music[@"cover"]))];
 }
 double duration=CMTimeGetSeconds(_player.currentItem.duration),position=CMTimeGetSeconds(_player.currentTime);__weak AVPlayer *target=_player;if(std::isfinite(duration)&&duration>0&&position>=duration-.2){[_player seekToTime:kCMTimeZero completionHandler:^(BOOL done){dispatch_async(dispatch_get_main_queue(),^{if(done&&target&&self.player==target&&self->core.wants()){[self.player play];[self publish];}});}];}else{[_player play];[self publish];}
}
- (void)advance:(NSInteger)delta{
 const auto next=core.advance(delta>0);
 if(!next){[self pause];return;}
 [self playItem:self.queue[*next]];
}
- (void)loadQueue{
 if(!self.queueBridge)return;const auto request=core.beginPage();if(!request)return;const auto generation=*request;
 [self.queueBridge request:@"musicList" parameters:@{@"cursor":Text(core.cursor())} completion:^(NSDictionary *result,NSString *error){
  if(generation!=self->core.revision())return;
  NSArray *incoming=Array(result[@"items"]);std::vector<std::string> keys;for(id music in incoming)keys.push_back([music isKindOfClass:NSDictionary.class]?String(music[@"id"]):std::string{});
  const auto added=self->core.acceptPage(generation,keys,String(result[@"cursor"]),[result[@"more"]boolValue],!error);if(error)return;
  NSMutableArray *all=[self.queue mutableCopy]?:[NSMutableArray array];for(auto index:added)[all addObject:incoming[index]];self.queue=all;[self publish];
  if(self->core.more())dispatch_after(dispatch_time(DISPATCH_TIME_NOW,700*NSEC_PER_MSEC),dispatch_get_main_queue(),^{if(generation==self->core.revision())[self loadQueue];});
 }];
}

- (void)publish{
 if(!_player)return;double elapsed=CMTimeGetSeconds(_player.currentTime),duration=CMTimeGetSeconds(_player.currentItem.duration);if(!std::isfinite(duration)||duration<=0)duration=[_music[@"duration"]doubleValue];
 NSMutableDictionary *info=[@{MPMediaItemPropertyTitle:Text(String(_music[@"title"])).length?Text(String(_music[@"title"])):@"作品原声",MPMediaItemPropertyArtist:Text(String(_music[@"author"])),MPNowPlayingInfoPropertyPlaybackRate:@(_player.rate),MPNowPlayingInfoPropertyDefaultPlaybackRate:@1,MPNowPlayingInfoPropertyElapsedPlaybackTime:@(std::isfinite(elapsed)?MAX(0,elapsed):0),MPNowPlayingInfoPropertyMediaType:@(MPNowPlayingInfoMediaTypeAudio)}mutableCopy];
 if(duration>0&&std::isfinite(duration))info[MPMediaItemPropertyPlaybackDuration]=@(duration);if(_artwork){UIImage *image=_artwork;info[MPMediaItemPropertyArtwork]=[[MPMediaItemArtwork alloc]initWithBoundsSize:image.size requestHandler:^UIImage *(CGSize size){return image;}];}
 if(self.queue.count){info[MPNowPlayingInfoPropertyPlaybackQueueIndex]=@(core.index());info[MPNowPlayingInfoPropertyPlaybackQueueCount]=@(self.queue.count);}MPNowPlayingInfoCenter.defaultCenter.nowPlayingInfo=info;[NSNotificationCenter.defaultCenter postNotificationName:@"DGMusicStateChanged" object:nil];
}
- (void)pause{core.wants(false);[_player pause];[self publish];}
- (void)interruption:(NSNotification *)note{if([note.userInfo[AVAudioSessionInterruptionTypeKey]integerValue]==AVAudioSessionInterruptionTypeBegan)[self pause];}
@end
void DGMusicPlay(NSDictionary *music){DGMusicSession *session=DGMusicShared();session->core.stop();session.queue=nil;session.queueBridge=nil;[session playItem:music];}
void DGMusicPlayQueue(NSArray<NSDictionary *> *music,NSInteger index,DGBridge *bridge,NSString *cursor,BOOL more){
 if(!music.count||index<0||index>=(NSInteger)music.count)return;DGMusicSession *session=DGMusicShared();std::vector<std::string> keys;for(id item in music)keys.push_back([item isKindOfClass:NSDictionary.class]?String(item[@"id"]):std::string{});
 const auto selected=session->core.reset(keys,index,String(cursor),more);NSMutableArray *rows=[NSMutableArray arrayWithCapacity:selected.size()];for(auto row:selected)[rows addObject:music[row]];
 session.queue=rows;session.queueBridge=bridge;if(session->core.index()<rows.count)[session playItem:rows[session->core.index()]];[session loadQueue];
}
void DGMusicPause(void){[DGMusicShared()pause];}
BOOL DGMusicWantsPlayback(void){DGMusicSession *session=DGMusicShared();return session.player&&session->core.wants();}
BOOL DGMusicToggleCurrent(NSString *identifier){
 DGMusicSession *session=DGMusicShared();
 if(!session.player||!DGMusicMatches(identifier))return NO;
 if(DGMusicWantsPlayback())[session pause];
 else [session playItem:session.music];
 return YES;
}
void DGMusicStop(void){
 DGMusicSession *session=DGMusicShared();
 const BOOL existed=session.player!=nil;
 session->core.stop();session.owner=nil;session.queue=nil;session.queueBridge=nil;
 [session.player pause];
 if(session.clock&&session.player)[session.player removeTimeObserver:session.clock];
 session.clock=nil;
 if(session.endToken)[NSNotificationCenter.defaultCenter removeObserver:session.endToken];
 session.endToken=nil;
 [session.player replaceCurrentItemWithPlayerItem:nil];
 session.player=nil;session.music=nil;session.artwork=nil;
 [session.artworkLoader remote:@""];session.artworkLoader=nil;
 if(existed){
  [session disconnectRemoteControls];
  DGConfigureVideoAudioSession();
  [NSNotificationCenter.defaultCenter postNotificationName:@"DGMusicStateChanged" object:nil];
 }
}
void DGMusicSetOwner(UIViewController *owner){DGMusicShared().owner=owner;}
void DGMusicStopOwned(UIViewController *owner){if(DGMusicShared().owner==owner)DGMusicStop();}
AVPlayer *DGMusicPlayer(void){return DGMusicShared().player;}
void DGConfigureVideoAudioSession(void){
 if(DGMusicPlayer())return;
 AVAudioSession *audio=AVAudioSession.sharedInstance;
 const AVAudioSessionCategoryOptions options=DGBackgroundAudioEnabled()?AVAudioSessionCategoryOptionMixWithOthers:0;
 if([audio.category isEqualToString:AVAudioSessionCategoryPlayback]&&[audio.mode isEqualToString:AVAudioSessionModeMoviePlayback]&&audio.categoryOptions==options)return;
 NSError *error=nil;
 if(![audio setCategory:AVAudioSessionCategoryPlayback mode:AVAudioSessionModeMoviePlayback options:options error:&error])
  DGDiagnostic(@"playback.audio_session_failed",[NSString stringWithFormat:@"code=%ld",(long)error.code]);
}
BOOL DGMusicMatches(NSString *identifier){return identifier.length&&[Text(String(DGMusicShared().music[@"id"]))isEqualToString:identifier];}
NSString *DGCurrentMusicID(void){return Text(String(DGMusicShared().music[@"id"]));}
