#include "MediaSources.hpp"
#include <algorithm>
#include <cmath>

namespace douglass {
std::vector<std::string> galleryAudioSources(const std::string &primary,const std::vector<std::string> &alternates) {
    std::vector<std::string> sources;
    const auto append=[&](std::string url) {
        if(url.starts_with("//"))url="https:"+url;
        if(!url.starts_with("https://")&&!url.starts_with("http://"))return;
        if(url.starts_with("http://"))url.replace(0,4,"https");
        if(sources.size()<6&&std::find(sources.begin(),sources.end(),url)==sources.end())sources.push_back(std::move(url));
    };
    append(primary);
    for(const auto &url:alternates)append(url);
    return sources;
}
namespace {
bool webURL(const std::string &url) {return url.starts_with("https://")||url.starts_with("http://");}
bool redirected(const std::string &url) {return webURL(url)&&url.find("/aweme/v1/play/")!=std::string::npos;}
PlaybackSource choose(const std::vector<std::string> &preferred,const std::vector<std::string> &alternates) {
    PlaybackSource selected;
    const auto direct=std::find_if(preferred.begin(),preferred.end(),[](const std::string &url){return webURL(url)&&!redirected(url);});
    auto preferredRedirect=std::find_if(preferred.begin(),preferred.end(),redirected);
    auto otherRedirect=std::find_if(alternates.begin(),alternates.end(),redirected);
    if(preferredRedirect!=preferred.end())selected.primary=*preferredRedirect;
    else if(direct!=preferred.end())selected.primary=*direct;
    else if(otherRedirect!=alternates.end())selected.primary=*otherRedirect;
    else if(auto other=std::find_if(alternates.begin(),alternates.end(),webURL);other!=alternates.end())selected.primary=*other;
    if(direct!=preferred.end()&&*direct!=selected.primary)selected.alternate=*direct;
    else {
        auto distinct=[&](const std::string &url){return webURL(url)&&url!=selected.primary;};
        if(auto next=std::find_if(preferred.begin(),preferred.end(),distinct);next!=preferred.end())selected.alternate=*next;
        else if(otherRedirect!=alternates.end()&&distinct(*otherRedirect))selected.alternate=*otherRedirect;
        else if(auto other=std::find_if(alternates.begin(),alternates.end(),distinct);other!=alternates.end())selected.alternate=*other;
    }
    return selected;
}
double standardScore(const MediaSource &source) {
    const double side=source.shortSide>0?source.shortSide:360;
    const double bitrate=source.bitrate>0?source.bitrate:1500000.;
    // Prefer a 720p-class source without making the highest bitrate the default.
    return std::abs(side-720.)*6000.+std::abs(bitrate-1500000.);
}
bool higherQuality(const MediaSource &a,const MediaSource &b) {
    return a.shortSide!=b.shortSide?a.shortSide>b.shortSide:a.bitrate>b.bitrate;
}
PlaybackSource variant(const MediaSource *source) {
    if(!source)return {};
    auto result=choose(source->urls,{});result.shortSide=source->shortSide;result.fps=source->fps;
    return result;
}
}
PlaybackVariant playbackVariant(bool quality, bool highFPS) noexcept {
    if(quality)return highFPS?PlaybackVariant::qualityFPS:PlaybackVariant::quality;
    return highFPS?PlaybackVariant::smooth:PlaybackVariant::standard;
}
bool isOriginalPlaybackGear(std::string_view gear) noexcept {
    return gear=="origin"||gear=="original"||gear=="origin_quality"||gear=="original_quality";
}
PlaybackSources selectPlaybackSources(const std::vector<std::string> &fallback,const std::vector<MediaSource> &sources,
                                      const std::vector<std::string> &originalURLs) {
    const auto hasURL=[](const MediaSource &source){return std::any_of(source.urls.begin(),source.urls.end(),webURL);};
    const bool preferAVC=std::any_of(sources.begin(),sources.end(),[&](const MediaSource &source){return source.avc&&hasURL(source);});
    const MediaSource *standard=nullptr,*quality=nullptr,*smooth=nullptr,*original=nullptr;
    std::vector<std::string> alternates=fallback;
    for(const auto &source:sources){
        if(!hasURL(source))continue;
        if(source.original&&(!original||higherQuality(source,*original)))original=&source;
        alternates.insert(alternates.end(),source.urls.begin(),source.urls.end());
        if(preferAVC&&!source.avc)continue;
        if(!standard||standardScore(source)<standardScore(*standard))standard=&source;
        if(!quality||higherQuality(source,*quality))quality=&source;
        if(source.fps>0&&(!smooth||source.fps>smooth->fps||(source.fps==smooth->fps&&higherQuality(source,*smooth))))smooth=&source;
    }
    auto originalSource=original?choose(originalURLs,original->urls):choose(originalURLs,{});
    auto normal=choose(standard?standard->urls:fallback,alternates);
    if(normal.primary.empty())normal=originalSource;
    return {std::move(normal),variant(quality),variant(smooth),variant(smooth?smooth:quality),std::move(originalSource)};
}
}
