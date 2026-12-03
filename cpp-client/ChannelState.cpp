#include "ChannelState.hpp"
#include <algorithm>
#include <cmath>
#include <limits>
#include <utility>

namespace douglass {
void FeedPagination::reset() { restore(ChannelState{}); }
void FeedPagination::reopen() {
    cursor_ = "0";
    empty_ = 0;
}
void FeedPagination::restore(const ChannelState &snapshot) {
    cursor_ = snapshot.cursor.empty() ? "0" : snapshot.cursor;
    refresh_ = std::max(1, snapshot.refreshIndex);
    empty_ = std::clamp(snapshot.emptyPages, 0, 5);
}
void FeedPagination::save(ChannelState &snapshot) const {
    snapshot.cursor = cursor_;
    snapshot.refreshIndex = refresh_;
    snapshot.emptyPages = empty_;
}
int FeedPagination::nextRefresh() noexcept {
    const auto current = refresh_;
    if (refresh_ < std::numeric_limits<int>::max()) ++refresh_;
    return current;
}
bool FeedPagination::accept(std::string cursor, std::size_t added, bool more) {
    cursor_ = cursor.empty() ? "0" : std::move(cursor);
    empty_ = added ? 0 : std::min(5, empty_ + 1);
    return more && empty_ < 5;
}
bool ChannelSessions::setScope(std::string scope) {
    if(scope_==scope)return false;
    states_.clear();scope_=std::move(scope);return true;
}
void ChannelSessions::clear(){states_.clear();scope_.clear();}
void ChannelSessions::save(std::string channel,ChannelState state,std::size_t count) {
    if((channel!="feed"&&channel!="followFeed")||count==0)return;
    state.selected=std::min(state.selected,count-1);
    if(!std::isfinite(state.position)||state.position<0)state.position=0;
    state.refreshIndex=std::max(1,state.refreshIndex);state.emptyPages=std::max(0,state.emptyPages);
    if(state.cursor.empty())state.cursor="0";
    states_[std::move(channel)]=std::move(state);
}
std::optional<ChannelState> ChannelSessions::take(const std::string &channel) {
    const auto found=states_.find(channel);if(found==states_.end())return std::nullopt;
    ChannelState state=std::move(found->second);states_.erase(found);return state;
}
}
