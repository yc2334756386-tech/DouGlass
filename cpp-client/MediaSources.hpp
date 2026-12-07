#pragma once
#include <string>
#include <vector>

namespace douglass {
struct MediaSource {
    std::vector<std::string> urls;
    double shortSide=0,bitrate=0,fps=0;
    bool avc=true;
};
struct PlaybackSource {
    std::string primary,alternate;
    double fps=0,shortSide=0;
};
struct PlaybackSources {
    PlaybackSource standard,quality,smooth,qualityFPS;
};
PlaybackSources selectPlaybackSources(const std::vector<std::string> &fallback,const std::vector<MediaSource> &sources);
enum class PlaybackVariant { standard, quality, smooth, qualityFPS };
PlaybackVariant playbackVariant(bool quality, bool highFPS) noexcept;
void preferRedirectPlayback(std::string &primary, std::string &alternate);
std::vector<std::string> galleryAudioSources(const std::string &primary,const std::vector<std::string> &alternates);
}
