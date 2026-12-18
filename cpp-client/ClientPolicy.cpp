#include "ClientPolicy.hpp"
#include <charconv>
#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <string>

namespace douglass {
std::int64_t normalizedPublicationTime(double timestamp) noexcept {
    // Accept epoch seconds, milliseconds and microseconds from work payloads.
    if(!std::isfinite(timestamp)||timestamp<=0)return 0;
    if(timestamp>=1e14)timestamp/=1e6;
    else if(timestamp>=1e11)timestamp/=1e3;
    return timestamp>=946684800&&timestamp<4102444800
        ?static_cast<std::int64_t>(timestamp):0;
}
CountValue parseCount(std::string_view text,bool provided) {
    if(!provided||text.empty())return {};
    std::int64_t integer=0;
    const auto result=std::from_chars(text.data(),text.data()+text.size(),integer);
    if(result.ec==std::errc{}&&result.ptr==text.data()+text.size())return integer>=0?CountValue{integer,true}:CountValue{};
    const std::string value(text);char *end=nullptr;
    const double number=std::strtod(value.c_str(),&end);
    if(end!=value.c_str()+value.size()||!std::isfinite(number)||number<0||number>=std::ldexp(1.,63)||std::floor(number)!=number)return {};
    return {static_cast<std::int64_t>(number),true};
}
bool isFollowing(std::int64_t status) noexcept {return status==1||status==2;}
bool matchesAuthor(std::string_view sec,std::string_view uid,std::string_view targetSec,std::string_view targetUID) noexcept {return (!targetSec.empty()&&sec==targetSec)||(!targetUID.empty()&&uid==targetUID);}
double holdRate(double upward,double maximum,double currentTarget) noexcept {
    if(!std::isfinite(upward))return currentTarget;
    const double downshiftMargin=6.;
    const double middleThreshold=28.-(currentTarget>=2.?downshiftMargin:0.);
    const double topThreshold=64.-(currentTarget>2.?downshiftMargin:0.);
    if(upward<middleThreshold)return 1.5;
    if(upward<topThreshold)return 2.;
    return std::isfinite(maximum)&&maximum>=2&&maximum<=4?maximum:3.;
}
double fillCoverageThreshold(double percent) noexcept {
    return std::isfinite(percent)?std::clamp(percent,0.,100.)/100.:.72;
}
bool fillsPortrait(bool enabled,bool compact,bool photo,double width,double height,double viewportWidth,double viewportHeight,double threshold) noexcept {
    if(!enabled||compact||photo||!std::isfinite(width)||!std::isfinite(height)||
       !std::isfinite(viewportWidth)||!std::isfinite(viewportHeight)||
       width<=0||height<=width||viewportWidth<=0||viewportHeight<=0)return false;
    const double sourceRatio=width/height,viewRatio=viewportWidth/viewportHeight;
    const double coverage=std::min(sourceRatio/viewRatio,viewRatio/sourceRatio);
    if(!std::isfinite(threshold))threshold=.72;
    return coverage+1e-9>=std::clamp(threshold,0.,1.);
}
void GalleryAudioProgress::begin(double now,double position) noexcept {
    lastAdvance_=now;
    position_=std::isfinite(position)?position:0;
}
bool GalleryAudioProgress::startupDelayed(double now) const noexcept {
    return position_<=.05&&std::isfinite(now)&&now-lastAdvance_>=.9;
}
bool GalleryAudioProgress::stalled(double now,double position,bool failed,bool shouldPlay) noexcept {
    if(!shouldPlay||!std::isfinite(now)) {begin(now,position);return false;}
    if(failed)return true;
    if(std::isfinite(position)&&std::abs(position-position_)>.03){
        begin(now,position);return false;
    }
    return now-lastAdvance_>=4.;
}
double photoScrubPosition(double current,double displacement,double stride,std::size_t count) noexcept {
    if(count==0)return 0;
    if(!std::isfinite(current))current=0;
    if(std::isfinite(displacement)&&std::isfinite(stride)&&stride>0)current-=displacement/stride;
    return std::clamp(current,0.,static_cast<double>(count-1));
}
AccountState assessAccount(bool requestOK,bool reportedSignedIn,std::string_view uid,bool expired,bool sessionHint,unsigned attempt) noexcept {
    if(requestOK&&reportedSignedIn&&!uid.empty()&&uid!="0")return AccountState::authenticated;
    if(expired)return AccountState::expired;
    if(requestOK&&attempt>=2&&!sessionHint)return AccountState::signedOut;
    return AccountState::unconfirmed;
}
}
