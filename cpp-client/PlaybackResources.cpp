#include "PlaybackResources.hpp"
#include <algorithm>
#include <limits>
#include <utility>

namespace douglass {
bool PreparedPlaybackState::acquire() noexcept {
    if(retired_||leases_==std::numeric_limits<std::size_t>::max())return false;
    ++leases_;
    return true;
}
PreparedPlaybackState::Release PreparedPlaybackState::release() noexcept {
    if(leases_)--leases_;
    if(leases_)return Release::inUse;
    return retired_?Release::dispose:Release::idle;
}
bool PreparedPlaybackState::retire() noexcept {
    retired_=true;
    suspendWarm();
    return leases_==0;
}
std::optional<std::uint64_t> PreparedPlaybackState::beginWarm(bool allowed,bool foreground,bool ready,bool stopped) noexcept {
    if(!warmRequested_||!allowed||!foreground||!ready||!stopped||leases_||retired_||
       rewindRequired_||warming_||warmed_||attempts_>=2)return std::nullopt;
    warming_=true;
    ++attempts_;
    return ++warmTicket_;
}
bool PreparedPlaybackState::finishWarm(std::uint64_t ticket,bool success) noexcept {
    if(ticket!=warmTicket_||!warming_||retired_||leases_)return false;
    warming_=false;
    warmed_=success;
    return true;
}
bool PreparedPlaybackState::suspendWarm() noexcept {
    const bool pending=warming_;
    warmRequested_=false;
    warming_=false;
    ++warmTicket_;
    attempts_=0;
    return pending;
}
void PlaybackResourcePool::erase(ID id,std::vector<ID> &retired) {
    const auto found=entries_.find(id);
    if(found==entries_.end())return;
    found->second.state->retire();
    keys_.erase(found->second.key);
    retired.push_back(id);
    entries_.erase(found);
}
void PlaybackResourcePool::enforceLimit(ID protectedID,std::vector<ID> &retired) {
    while(entries_.size()>retainedLimit){
        auto oldest=entries_.end();
        for(auto current=entries_.begin();current!=entries_.end();++current){
            if(current->first==protectedID||current->second.state->leases())continue;
            if(oldest==entries_.end()||current->second.touched<oldest->second.touched)oldest=current;
        }
        if(oldest==entries_.end())break;
        erase(oldest->first,retired);
    }
}
PlaybackResourcePool::Admission PlaybackResourcePool::insert(std::string key,std::string work,
                                                           std::shared_ptr<PreparedPlaybackState> state) {
    Admission result;
    if(key.empty()||work.empty()||!state||state->retired())return result;
    if(const auto previous=keys_.find(key);previous!=keys_.end())erase(previous->second,result.retired);
    result.id=++next_;
    keys_.emplace(key,result.id);
    entries_.emplace(result.id,Entry{std::move(key),std::move(work),std::move(state),++clock_});
    enforceLimit(result.id,result.retired);
    return result;
}
PlaybackResourcePool::ID PlaybackResourcePool::find(const std::string &key) {
    const auto found=keys_.find(key);
    if(found==keys_.end())return 0;
    Entry &entry=entries_.at(found->second);
    if(entry.state->retired())return 0;
    entry.touched=++clock_;
    return found->second;
}
std::vector<PlaybackResourcePool::ID> PlaybackResourcePool::retainWindow(std::span<const std::string> works) {
    std::vector<ID> retired,remove;
    for(const auto &[id,entry]:entries_)
        if(!entry.state->leases()&&std::find(works.begin(),works.end(),entry.work)==works.end())remove.push_back(id);
    for(const ID id:remove)erase(id,retired);
    enforceLimit(0,retired);
    return retired;
}
std::vector<PlaybackResourcePool::ID> PlaybackResourcePool::trimIdle() {
    std::vector<ID> retired,remove;
    for(const auto &[id,entry]:entries_)if(!entry.state->leases())remove.push_back(id);
    for(const ID id:remove)erase(id,retired);
    return retired;
}
std::vector<PlaybackResourcePool::ID> PlaybackResourcePool::clear() {
    std::vector<ID> retired;
    retired.reserve(entries_.size());
    while(!entries_.empty())erase(entries_.begin()->first,retired);
    return retired;
}
std::vector<PlaybackResourcePool::ID> PlaybackResourcePool::remove(ID id) {
    std::vector<ID> retired;
    erase(id,retired);
    return retired;
}
std::vector<PlaybackResourcePool::ID> PlaybackResourcePool::forWork(const std::string &work) const {
    std::vector<ID> matches;
    for(const auto &[id,entry]:entries_)if(entry.work==work)matches.push_back(id);
    return matches;
}
PlaybackResourcePool::Counts PlaybackResourcePool::counts() const noexcept {
    Counts result{entries_.size(),0,0,0};
    for(const auto &[id,entry]:entries_){
        result.leased+=entry.state->leases()>0;
        result.warming+=entry.state->warming();
        result.ready+=entry.state->warmed();
    }
    return result;
}
}
