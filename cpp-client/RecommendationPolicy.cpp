#include "RecommendationPolicy.hpp"
#include <algorithm>
#include <numeric>
#include <unordered_map>
#include <utility>

namespace douglass {
bool RecommendationPolicy::observe(FeedInterest interest) {
    if(interest.workID.empty()||(interest.authorID.empty()&&interest.musicID.empty()&&interest.topics.empty()))return false;
    interest.strength=std::clamp(interest.strength,1,3);
    const auto previous=std::find_if(history_.begin(),history_.end(),[&](const auto &entry){return entry.workID==interest.workID;});
    if(previous!=history_.end()){
        if(previous->strength>=interest.strength)return false;
        history_.erase(previous);
    }
    history_.push_front(std::move(interest));
    if(history_.size()>historyLimit)history_.pop_back();
    return true;
}

std::vector<std::size_t> RecommendationPolicy::order(std::span<const FeedInterest> candidates) const {
    std::vector<std::size_t> indices(candidates.size());
    std::iota(indices.begin(),indices.end(),0);
    if(history_.empty()||indices.size()<2)return indices;
    std::unordered_map<std::string,int> authors,music,topics;
    int recency=0;
    for(const auto &entry:history_){
        const int weight=(recency<12?3:recency<32?2:1)*entry.strength;
        ++recency;
        if(!entry.authorID.empty())authors[entry.authorID]+=weight;
        if(!entry.musicID.empty())music[entry.musicID]+=weight;
        for(const auto &topic:entry.topics)topics[topic]+=weight;
    }
    const auto weight=[](const auto &map,const auto &key){
        auto it=map.find(key);
        return it==map.end()?0:std::min(15,it->second);
    };
    std::vector<int> scores;
    scores.reserve(candidates.size());
    for(const auto &candidate:candidates){
        int topicScore=0;
        for(const auto &topic:candidate.topics)topicScore+=weight(topics,topic);
        scores.push_back(4*weight(authors,candidate.authorID)+std::min(5,weight(music,candidate.musicID))+3*std::min(19,topicScore));
    }
    // Keep every third slot close to the platform order and avoid adjacent repeats.
    for(std::size_t slot=0;slot<indices.size();++slot){
        const auto last=std::min(indices.size(),slot+(slot%3==2?3:6));
        const auto score=[&](std::size_t index){
            const auto &candidate=candidates[indices[index]];
            int result=(slot%3==2?0:scores[indices[index]])-static_cast<int>(index-slot)*4;
            if(slot){
                const auto &previous=candidates[indices[slot-1]];
                if(!candidate.authorID.empty()&&candidate.authorID==previous.authorID)result-=36;
                if(!candidate.musicID.empty()&&candidate.musicID==previous.musicID)result-=9;
            }
            return result;
        };
        std::size_t best=slot;
        for(auto candidate=slot+1;candidate<last;++candidate)
            if(score(candidate)>score(best))best=candidate;
        if(best!=slot)
            std::rotate(indices.begin()+slot,indices.begin()+best,indices.begin()+best+1);
    }
    return indices;
}
}
