#pragma once
#include "Core.hpp"
#include "MediaSources.hpp"
#include "ClientPolicy.hpp"
#include <initializer_list>

namespace douglass {
enum class WebKind { none, object, array, string, number };
// Read-only view into the platform's deserialized payload. The reader owns
// decoded JSON strings for the lifetime of one page; no second tree is copied.
class WebReader {
public:
    virtual ~WebReader()=default;
    virtual WebKind kind(const void *) const=0;
    virtual const void *field(const void *,std::string_view) const=0;
    virtual const void *at(const void *,std::size_t) const=0;
    virtual std::size_t size(const void *) const=0;
    virtual std::vector<std::string> keys(const void *,std::size_t limit) const=0;
    virtual std::string text(const void *) const=0;
    virtual double number(const void *) const=0;
    virtual const void *decode(const void *) const=0;
};
struct WebValue {
    const WebReader *reader=nullptr;const void *value=nullptr;
    WebKind kind() const { return reader?reader->kind(value):WebKind::none; }
    explicit operator bool() const { return kind()!=WebKind::none; }
    WebValue operator[](std::string_view key) const { return {reader,reader?reader->field(value,key):nullptr}; }
    WebValue at(std::size_t index) const { return {reader,reader?reader->at(value,index):nullptr}; }
    std::size_t size() const { return reader?reader->size(value):0; }
    std::string text() const { return reader?reader->text(value):std::string{}; }
    double number() const { return reader?reader->number(value):0; }
    WebValue decoded() const { return {reader,reader?reader->decode(value):nullptr}; }
};
struct WebWork {
    Work work;PlaybackSources sources;
    bool pinned=false,hasLivePhoto=false,likedKnown=false,musicCollected=false;
    bool landscapeVideo=false;
    std::string musicShareURL;
};
struct WebWorkPage {
    std::vector<WebWork> works;
    std::size_t visited=0,rejected=0;
    bool truncated=false;
};
WebWorkPage readWebWorkCards(WebValue payload,WebValue regions={},bool ownList=false,bool searchResults=false);
struct WebPerson {
    std::string uid,sec,nickname,avatar,signature,location,handle;
    CountValue followers,works;
    std::int64_t following=0,likes=0,followStatus=0;
    bool followStatusKnown=false,blocked=false,isMe=false;
};
std::vector<WebPerson> readWebPeople(WebValue payload,std::string_view viewerUID={});
struct WebDanmaku {
    std::string id,text;double offset=0;
    std::vector<std::pair<std::string,std::string>> emoticons;
};
class DanmakuCatalog {
public:
    void update(WebValue catalog);
    bool ready() const noexcept { return !emojis_.empty(); }
    std::vector<WebDanmaku> read(WebValue rows) const;
    std::vector<std::pair<std::string,std::string>> match(std::string_view text) const;
private:
    std::unordered_map<std::string,std::string> emojis_;
};
struct CommentMediaStats {
    std::size_t rows=0,images=0,clipRows=0,liveRows=0,declared=0,matched=0,unmatched=0,parseErrors=0;
    std::string fields;
};
struct WebCommentPage {
    std::vector<Comment> items;
    std::string cursor="0",stage,error,schema,rowsType;
    bool more=false;
    std::int64_t total=0,status=0;
    CommentMediaStats media;
};
WebCommentPage readWebComments(WebValue payload,const DanmakuCatalog &catalog,std::int64_t expectedCount=0);
WebCommentPage mergeWebCommentPages(std::vector<WebCommentPage> pages);
WebCommentPage readWebCommentBatches(WebValue batches,const DanmakuCatalog &catalog);
bool retryCommentRead(std::string_view operation,std::string_view stage,unsigned attempt,bool verification,bool expired) noexcept;
struct SearchCursor { std::string next;bool more=false; };
SearchCursor webSearchCursor(std::string_view current,WebValue proposed,std::size_t rawRows,std::size_t found,bool more);
}
