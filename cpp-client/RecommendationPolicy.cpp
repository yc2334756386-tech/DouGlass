#include "RecommendationPolicy.hpp"
#include <algorithm>
#include <numeric>
#include <unordered_map>
#include <utility>

namespace douglass {
bool RecommendationPolicy::observe(FeedInterest interest) {
    if(interest.workID.empty()||(interest.authorID.empty()&&interest.musicID.empty()&&interest.topics.empty()))return false;
    if(!history_.empty()&&history_.front().workID==interest.workID&&history_.front().strength==interest.strength)return false;
    std::erase_if(history_,[&](const auto &entry){return entry.workID==interest.workID;});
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
        const int weight=(recency++<16?2:1)*std::clamp(entry.strength,1,3);
        if(!entry.authorID.empty())authors[entry.authorID]+=weight;
        if(!entry.musicID.empty())music[entry.musicID]+=weight;
        for(const auto &topic:entry.topics)topics[topic]+=weight;
    }
    const auto weight=[](const auto &map,const auto &key){
        auto it=map.find(key);
        return it==map.end()?0:std::min(6,it->second);
    };
    std::vector<int> scores;
    scores.reserve(candidates.size());
    for(const auto &candidate:candidates){
        int topicScore=0;
        for(const auto &topic:candidate.topics)topicScore+=weight(topics,topic);
        scores.push_back(4*weight(authors,candidate.authorID)+weight(music,candidate.musicID)+3*std::min(8,topicScore));
    }
    // Promote at most one work in each four positions, within a short lookahead.
    for(std::size_t slot=0;slot<indices.size();slot+=4){
        const auto last=std::min(indices.size(),slot+5);
        std::size_t best=slot;
        const auto rank=[&](std::size_t position){
            const auto &author=candidates[indices[position]].authorID;
            const bool repeated=slot>0&&!author.empty()&&author==candidates[indices[slot-1]].authorID;
            return scores[indices[position]]-(repeated?12:0);
        };
        for(auto candidate=slot+1;candidate<last;++candidate)
            if(rank(candidate)>rank(best))best=candidate;
        if(best!=slot&&rank(best)>=rank(slot)+3)
            std::rotate(indices.begin()+slot,indices.begin()+best,indices.begin()+best+1);
    }
    return indices;
}
}
