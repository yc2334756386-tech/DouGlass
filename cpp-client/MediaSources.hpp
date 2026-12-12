#pragma once
#include <string>
#include <string_view>
#include <vector>

namespace douglass {
struct MediaSource {
    std::vector<std::string> urls;
    double shortSide=0,bitrate=0,fps=0;
    bool avc=true;
    bool original=false;
};
struct PlaybackSource {
    std::string primary,alternate;
    double fps=0,shortSide=0;
};
struct PlaybackSources {
    PlaybackSource standard,quality,smooth,qualityFPS,original;
};
PlaybackSources selectPlaybackSources(const std::vector<std::string> &fallback,const std::vector<MediaSource> &sources,
                                      const std::vector<std::string> &originalURLs={});
bool isOriginalPlaybackGear(std::string_view gear) noexcept;
enum class PlaybackVariant { standard, quality, smooth, qualityFPS };
PlaybackVariant playbackVariant(bool quality, bool highFPS) noexcept;
std::vector<std::string> galleryAudioSources(const std::string &primary,const std::vector<std::string> &alternates);
}
