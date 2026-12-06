#include <algorithm>
#include <cmath>
#include "Core.hpp"
#include <cstdio>
#include <utility>

namespace douglass {
Work workSummary(Work work) {
    Work summary;
    summary.id=std::move(work.id);
    summary.contentKey=std::move(work.contentKey);
    summary.authorID=std::move(work.authorID);
    summary.authorUID=std::move(work.authorUID);
    summary.musicID=std::move(work.musicID);
    summary.comments=work.comments;summary.likes=work.likes;summary.collects=work.collects;
    summary.publishedAt=work.publishedAt;summary.followStatus=work.followStatus;
    summary.followStatusKnown=work.followStatusKnown;
    summary.liked=work.liked;summary.collected=work.collected;
    summary.isAd=work.isAd;summary.isLive=work.isLive;summary.duration=work.duration;
    summary.photoSource=work.photo();
    summary.videoSource=!work.play.empty()||work.videoSource;
    summary.materialized=false;
    return summary;
}
std::size_t workStorageBytes(const Work &work) noexcept {
    std::size_t bytes=sizeof(work);
    for(const auto *text:{&work.id,&work.contentKey,&work.caption,&work.author,&work.avatar,&work.cover,
        &work.play,&work.alternate,&work.music,&work.authorID,&work.authorUID,&work.musicID,&work.musicTitle,
        &work.musicAuthor,&work.musicCover,&work.location,&work.locationKind})bytes+=text->capacity();
    for(const auto *list:{&work.images,&work.imageMotions,&work.musicSources}){
        bytes+=list->capacity()*sizeof(std::string);
        for(const auto &text:*list)bytes+=text.capacity();
    }
    return bytes;
}
std::string workIdentity(const Work &work) {
    return work.contentKey.empty() ? work.id : "asset:" + work.contentKey;
}
WorkAdmission::WorkAdmission(std::span<const Work> existing) {
    ids_.reserve(existing.size());
    identities_.reserve(existing.size());
    for (const Work &work : existing) {
        ids_.insert(work.id);
        identities_.insert(workIdentity(work));
    }
}
bool WorkAdmission::accept(const Work &work) {
    if (!work.playable() || ids_.contains(work.id)) return false;
    if (!identities_.insert(workIdentity(work)).second) return false;
    ids_.insert(work.id);
    return true;
}
void SeenWorks::restore(const std::vector<std::string> &saved) {
    keys_.clear();
    order_.clear();
    for (const std::string &key : saved) insert(key);
}
bool SeenWorks::contains(const Work &work) const {
    return keys_.contains(work.id) || (!work.contentKey.empty() && keys_.contains(workIdentity(work)));
}
bool SeenWorks::mark(const Work &work) {
    if (work.id.empty()) return false;
    const bool newID = insert(work.id);
    const bool newAsset = !work.contentKey.empty() && insert(workIdentity(work));
    return newID || newAsset;
}
bool SeenWorks::insert(std::string key) {
    constexpr std::size_t capacity = 40000;
    if (key.empty() || keys_.contains(key)) return false;
    order_.push_back(std::move(key));
    // End insertion into a deque preserves references to other elements.
    keys_.insert(order_.back());
    if (order_.size() > capacity) {
        keys_.erase(order_.front());
        order_.pop_front();
    }
    return true;
}
void CommentList::sortFrom(std::size_t first, bool latest) {
    std::stable_sort(items_.begin()+first, items_.end(), [latest](const Comment &a,const Comment &b) {
        if (latest || a.likes==b.likes) return a.timestamp>b.timestamp;
        return a.likes>b.likes;
    });
    for (std::size_t index=first; index<items_.size(); ++index)
        positions_.find(items_[index].id)->second=index;
}
void CommentList::sort(bool latest) { sortFrom(0, latest); }
std::optional<std::size_t> CommentList::indexOf(const std::string &identifier) const {
    if (auto found=positions_.find(identifier); found!=positions_.end()) return found->second;
    return std::nullopt;
}
template <class Page>
std::size_t CommentList::append(Page &&page, std::optional<bool> latest) {
    const auto first=items_.size();
    for (auto &comment : page) {
        if (comment.id.empty() || !positions_.try_emplace(comment.id, items_.size()).second) continue;
        // The native bridge owns const rows. Copy only new comments accepted by the index.
        items_.push_back(std::move(comment));
    }
    if (latest && items_.size()>first+1) sortFrom(first, *latest);
    return first;
}
std::size_t CommentList::appendCommentPage(std::span<const Comment> page, std::optional<bool> latest) {
    return append(page, latest);
}
std::size_t CommentList::appendCommentPage(std::vector<Comment> &&page, std::optional<bool> latest) {
    return append(std::move(page), latest);
}
std::vector<CommentReplyRow> commentReplyRows(const CommentList &items, const std::string &parent) {
    const auto count=items.size();
    struct Links { std::size_t firstChild,nextSibling; };
    std::vector<Links> links(count,{count,count});
    std::vector<std::size_t> roots;
    // Build linked sibling lists in reverse to preserve the server's reply order.
    for(std::size_t index=count;index>0;){
        --index;
        const auto &target=items[index].replyToID;
        const auto ancestor=target.empty()||target==parent?std::nullopt:items.indexOf(target);
        if(ancestor&&*ancestor!=index){
            links[index].nextSibling=links[*ancestor].firstChild;
            links[*ancestor].firstChild=index;
        } else roots.push_back(index);
    }
    std::vector<CommentReplyRow> rows;
    rows.reserve(count);
    std::vector<bool> visited(count);
    std::vector<std::pair<std::size_t,std::size_t>> pending;
    const auto append=[&](std::size_t root){
        if(visited[root])return;
        const auto start=rows.size();
        const auto visit=[&](std::size_t item,std::size_t depth){
            visited[item]=true;
            rows.push_back({item,depth,rows.size()>start,true});
            if(links[item].firstChild!=count)pending.emplace_back(links[item].firstChild,depth+1);
        };
        visit(root,0);
        while(!pending.empty()){
            const auto [item,depth]=pending.back();
            pending.pop_back();
            const auto sibling=links[item].nextSibling;
            if(sibling!=count)pending.emplace_back(sibling,depth);
            if(!visited[item])visit(item,depth);
        }
        rows.back().connectedBelow=false;
    };
    for(auto root=roots.rbegin();root!=roots.rend();++root)append(*root);
    // A missing target or a cyclic thread can arrive in a partially loaded page.
    for(std::size_t index=0;index<count;++index)append(index);
    return rows;
}
std::size_t Feed::append(std::vector<Work> incoming, bool hasMore, bool replace) {
    if (replace) clear();
    std::size_t added = 0;
    for (auto &work : incoming) {
        if (work.playable() && positions_.try_emplace(work.id,works.size()).second) {
            works.emplace_back(workSummary(std::move(work)));
            ++added;
        }
    }
    more = hasMore;
    return added;
}
bool Feed::materialize(std::size_t index,Work work) {
    if(index>=works.size()||work.id!=works[index].id||!work.playable())return false;
    work.materialized=true;
    works[index]=std::move(work);
    resident_.insert(index);
    return true;
}
std::size_t Feed::retainModels(std::span<const std::size_t> retained) {
    std::size_t released=0;
    for(auto item=resident_.begin();item!=resident_.end();){
        if(std::find(retained.begin(),retained.end(),*item)!=retained.end()){++item;continue;}
        if(*item<works.size())works[*item]=workSummary(std::move(works[*item]));
        item=resident_.erase(item);
        ++released;
    }
    return released;
}
std::optional<std::size_t> Feed::indexOf(const std::string &identifier) const {
    const auto found=positions_.find(identifier);
    return found==positions_.end()?std::nullopt:std::optional{found->second};
}
std::size_t Feed::residentStorageBytes() const noexcept {
    std::size_t bytes=0;
    for(const auto index:resident_)if(index<works.size())bytes+=workStorageBytes(works[index]);
    return bytes;
}
void Feed::clear() { works.clear(); positions_.clear(); resident_.clear(); more = true; }
std::string compact(std::int64_t value) {
    if (value < 0) value = 0;
    if (value < 10000) return std::to_string(value);
    char output[48];
    std::snprintf(output, sizeof(output), "%.1f%s", value / (value >= 100000000 ? 100000000.0 : 10000.0),
                  value >= 100000000 ? "亿" : "万");
    return output;
}
}

namespace douglass {
double relativeProgress(double initial,double displacement,double trackWidth,double minimum,double maximum) noexcept {
    if(!std::isfinite(displacement)||!std::isfinite(trackWidth)||trackWidth<=0||maximum<=minimum)return initial;
    return std::clamp(initial+(maximum-minimum)*displacement/trackWidth,minimum,maximum);
}
}
