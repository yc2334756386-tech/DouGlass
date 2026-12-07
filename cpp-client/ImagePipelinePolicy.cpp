#include "ImagePipelinePolicy.hpp"
#include <algorithm>
#include <utility>

namespace douglass {
ImageRequestQueue::Request ImageRequestQueue::request(std::string key,bool lowPriority) {
    if(key.empty()||tickets_.size()>=maximumSubscribers)return {};
    if(const auto found=byKey_.find(key);found!=byKey_.end()){
        const ID jobID=found->second,ticket=++nextTicket_;
        Job &job=jobs_.at(jobID);
        const bool promoted=job.lowPriority&&!lowPriority;
        job.lowPriority=job.lowPriority&&lowPriority;
        job.subscribers.push_back(ticket);
        tickets_.emplace(ticket,jobID);
        return {ticket,jobID,false,promoted};
    }
    if(jobs_.size()>=maximumJobs)return {};
    const ID jobID=++nextJob_,ticket=++nextTicket_;
    byKey_.emplace(key,jobID);
    jobs_.emplace(jobID,Job{std::move(key),{ticket},lowPriority,false});
    tickets_.emplace(ticket,jobID);
    return {ticket,jobID,true,false};
}
void ImageRequestQueue::erase(ID jobID) {
    const auto found=jobs_.find(jobID);
    if(found==jobs_.end())return;
    if(found->second.active)--active_;
    byKey_.erase(found->second.key);
    jobs_.erase(found);
}
std::optional<ImageRequestQueue::ID> ImageRequestQueue::cancel(ID ticket) {
    const auto found=tickets_.find(ticket);
    if(found==tickets_.end())return std::nullopt;
    const ID jobID=found->second;
    tickets_.erase(found);
    Job &job=jobs_.at(jobID);
    std::erase(job.subscribers,ticket);
    if(!job.subscribers.empty())return std::nullopt;
    erase(jobID);
    return jobID;
}
std::vector<ImageRequestQueue::Ready> ImageRequestQueue::takeReady() {
    std::vector<Ready> ready;
    while(active_<concurrency){
        auto selected=jobs_.end();
        for(auto job=jobs_.begin();job!=jobs_.end();++job){
            if(job->second.active)continue;
            if(selected==jobs_.end()||
               (selected->second.lowPriority&&!job->second.lowPriority)||
               (selected->second.lowPriority==job->second.lowPriority&&job->first<selected->first))
                selected=job;
        }
        if(selected==jobs_.end())break;
        // Leave one slot available for a visible full image or opened preview.
        if(selected->second.lowPriority&&active_>=concurrency-1)break;
        selected->second.active=true;
        ++active_;
        ready.push_back({selected->first,selected->second.lowPriority});
    }
    return ready;
}
std::vector<ImageRequestQueue::ID> ImageRequestQueue::finish(ID jobID) {
    const auto found=jobs_.find(jobID);
    if(found==jobs_.end())return {};
    std::vector<ID> subscribers=std::move(found->second.subscribers);
    for(const ID ticket:subscribers)tickets_.erase(ticket);
    erase(jobID);
    return subscribers;
}
ImageRequestQueue::Counts ImageRequestQueue::counts() const noexcept {
    return {jobs_.size(),active_,tickets_.size()};
}
}
