#pragma once
#include <cstdint>
#include <cstddef>
#include <string_view>

namespace douglass {
struct CountValue { std::int64_t value=0; bool known=false; };
CountValue parseCount(std::string_view text,bool provided);
std::int64_t normalizedPublicationTime(double timestamp) noexcept;
bool isFollowing(std::int64_t status) noexcept;
bool matchesAuthor(std::string_view sec,std::string_view uid,std::string_view targetSec,std::string_view targetUID) noexcept;
double holdRate(double upward,double maximum,double currentTarget) noexcept;
double photoScrubPosition(double current,double displacement,double stride,std::size_t count) noexcept;
double fillCoverageThreshold(double percent) noexcept;
bool fillsPortrait(bool enabled,bool compact,bool photo,double width,double height,double viewportWidth,double viewportHeight,double threshold) noexcept;
class GalleryAudioProgress {
public:
    void begin(double now,double position=0) noexcept;
    bool startupDelayed(double now) const noexcept;
    bool stalled(double now,double position,bool failed,bool shouldPlay) noexcept;
private:
    double lastAdvance_=0,position_=0;
};
enum class AccountState { authenticated,signedOut,expired,unconfirmed };
AccountState assessAccount(bool requestOK,bool reportedSignedIn,std::string_view uid,
                          bool expired,bool sessionHint,unsigned attempt) noexcept;
}
