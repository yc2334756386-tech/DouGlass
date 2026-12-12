#pragma once
#include <cstdint>
#include <deque>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <unordered_set>
#include <unordered_map>
#include <vector>
#include <utility>

namespace douglass {
struct Work {
    std::string id, contentKey, caption, author, avatar, cover, play, alternate, music;
    std::string authorID, authorUID, musicID, musicTitle, musicAuthor, musicCover, location, locationKind;
    std::vector<std::string> images,imageMotions,musicSources;
    std::int64_t comments = 0, likes = 0, collects = 0, publishedAt = 0;
    std::int64_t followStatus = 0;
    bool followStatusKnown = false;
    bool liked = false, collected = false;
    bool isAd = false, isLive = false;
    bool materialized = true;
    bool photoSource = false,videoSource = false;
    bool originalQualityRequested = false;
    double duration = 0;
    bool photo() const noexcept { return !images.empty() || (!materialized&&photoSource); }
    bool playable() const noexcept { return !id.empty() && (photo() || !play.empty() || (!materialized&&videoSource)); }
};
Work workSummary(Work work);
std::size_t workStorageBytes(const Work &work) noexcept;
struct CommentMention {
    std::size_t start=0,end=0;
    std::string sec,uid;
};
struct Comment {
    std::string id, text, author, avatar, location;
    std::string authorID, authorUID, sticker, replyToID;
    std::vector<CommentMention> mentions;
    std::vector<std::pair<std::string,std::string>> emoticons;
    std::vector<std::pair<std::string,std::string>> replyPreviewAuthors;
    std::vector<std::string> images,imageMotions;
    std::vector<std::pair<double,double>> imageSizes;
    std::pair<double,double> stickerSize{};
    std::int64_t likes = 0, replies = 0, timestamp = 0;
    bool liked = false;
};
std::string workIdentity(const Work &work);
class WorkAdmission {
public:
    explicit WorkAdmission(std::span<const Work> existing = {});
    bool accept(const Work &work);
private:
    std::unordered_set<std::string> ids_, identities_;
};
class SeenWorks {
public:
    SeenWorks() = default;
    SeenWorks(const SeenWorks &) = delete;
    SeenWorks &operator=(const SeenWorks &) = delete;
    void restore(const std::vector<std::string> &saved);
    bool contains(const Work &work) const;
    bool mark(const Work &work);
    const std::deque<std::string> &records() const noexcept { return order_; }
private:
    bool insert(std::string key);
    std::deque<std::string> order_;
    std::unordered_set<std::string_view> keys_;
};
class CommentList {
public:
    std::size_t appendCommentPage(std::span<const Comment> page, std::optional<bool> latest = std::nullopt);
    std::size_t appendCommentPage(std::vector<Comment> &&page, std::optional<bool> latest = std::nullopt);
    void sort(bool latest);
    std::optional<std::size_t> indexOf(const std::string &identifier) const;
    const Comment &operator[](std::size_t index) const noexcept { return items_[index]; }
    std::size_t size() const noexcept { return items_.size(); }
    bool empty() const noexcept { return items_.empty(); }
    auto begin() const noexcept { return items_.begin(); }
    auto end() const noexcept { return items_.end(); }
private:
    void sortFrom(std::size_t first, bool latest);
    template <class Page> std::size_t append(Page &&page, std::optional<bool> latest);
    std::vector<Comment> items_;
    std::unordered_map<std::string,std::size_t> positions_;
};
struct CommentReplyRow {
    std::size_t item,depth;
    bool connectedAbove,connectedBelow;
    bool operator==(const CommentReplyRow &) const = default;
};
std::vector<CommentReplyRow> commentReplyRows(const CommentList &items, const std::string &parent);
class Feed {
public:
    std::vector<Work> works;
    bool more = true;
    std::size_t append(std::vector<Work> incoming, bool hasMore, bool replace);
    bool materialize(std::size_t index,Work work);
    std::size_t retainModels(std::span<const std::size_t> retained);
    std::optional<std::size_t> indexOf(const std::string &identifier) const;
    std::size_t residentCount() const noexcept { return resident_.size(); }
    std::size_t residentStorageBytes() const noexcept;
    void clear();
private:
    std::unordered_map<std::string,std::size_t> positions_;
    std::unordered_set<std::size_t> resident_;
};
std::string compact(std::int64_t value);
double relativeProgress(double initial,double displacement,double trackWidth,double minimum,double maximum) noexcept;
}
