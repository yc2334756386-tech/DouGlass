#pragma once
#include <cstddef>
#include <functional>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <vector>
#include <unordered_set>
#include <unordered_map>

namespace douglass {
class CursorPage {
public:
    const std::string &cursor() const noexcept { return cursor_; }
    bool hasMore() const noexcept { return more_; }
    void reset(std::string cursor = "0", bool more = true);
    void stop() noexcept { more_ = false; }
    void accept(std::string next, bool advertisedMore);
private:
    std::string cursor_ = "0";
    bool more_ = true;
    std::unordered_set<std::string> visited_{"0"};
};

struct ListRow {
    std::size_t index;
    bool incoming;
};
std::vector<ListRow> mergeListRows(std::span<const std::string> previous,
                                  std::span<const std::string> incoming,
                                  bool newestFirst, std::size_t limit);
std::vector<std::size_t> newListRows(std::span<const std::string> previous,
                                     std::span<const std::string> incoming);
std::vector<std::string> recentSearches(std::span<const std::string> saved, std::string_view keyword, bool remove);
struct ListUpdatePlan {bool rebuild=false;std::size_t oldRows=0,newRows=0;std::vector<std::size_t> reloadRows;};
class ListPresentation {
public:
    // Existing rows can omit a key if the adapter retained the exact same record.
    // A full rebuild requests keys for every row.
    using RowKey=std::function<std::optional<std::string>(std::size_t row,bool required)>;
    ListUpdatePlan listUpdatePlan(std::size_t count,std::size_t columns,bool rebuild,const RowKey &key);
    std::optional<std::size_t> find(const std::string &identifier) const;
private:
    std::vector<std::string> keys_;
    std::unordered_map<std::string,std::size_t> positions_;
};

struct ReplyRowPlan {
    std::size_t firstChanged, removed, inserted;
};
ReplyRowPlan planReplyRows(std::size_t oldRows, std::size_t newRows) noexcept;
}
