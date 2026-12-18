#include "ListPolicy.hpp"
#include <algorithm>
#include <unordered_map>
#include <unordered_set>
#include <utility>

namespace douglass {
ReplyRowPlan planReplyRows(std::size_t oldRows, std::size_t newRows) noexcept {
    if (oldRows==newRows) return {oldRows, 0, 0};
    // Row zero is the parent. Keep the common replies in place and replace the footer.
    const auto shared=std::min(oldRows, newRows);
    const auto firstChanged=shared>1 ? shared-1 : shared;
    return {firstChanged, oldRows-firstChanged, newRows-firstChanged};
}
ListUpdatePlan ListPresentation::listUpdatePlan(std::size_t count,std::size_t columns,bool rebuild,const RowKey &key) {
    columns=std::max<std::size_t>(1,columns);
    const auto existing=keys_.size();
    ListUpdatePlan plan;
    plan.oldRows=(existing+columns-1)/columns;
    plan.newRows=(count+columns-1)/columns;
    plan.rebuild=rebuild||count<existing;
    const auto retained=plan.rebuild?0:existing;
    if(plan.rebuild)keys_.clear();
    auto markReload=[&](std::size_t index){
        const auto row=index/columns;
        if(plan.reloadRows.empty()||plan.reloadRows.back()!=row)plan.reloadRows.push_back(row);
    };
    for(std::size_t index=0;index<retained;++index){
        auto updated=key(index,false);
        if(!updated)continue;
        if(*updated!=keys_[index]){
            keys_[index]=std::move(*updated);
            plan.rebuild=true;
        }else if(!plan.rebuild)markReload(index);
    }
    if(count>retained&&retained%columns&&!plan.rebuild)markReload(retained);
    for(std::size_t index=retained;index<count;++index)
        keys_.push_back(key(index,true).value());
    if(plan.rebuild){
        positions_.clear();
        plan.reloadRows.clear();
    }
    for(std::size_t index=plan.rebuild?0:retained;index<count;++index)
        positions_.try_emplace(keys_[index],index);
    return plan;
}
std::optional<std::size_t> ListPresentation::find(const std::string &identifier) const {
    if(auto found=positions_.find(identifier);found!=positions_.end())return found->second;
    return std::nullopt;
}
void CursorPage::reset(std::string cursor, bool more) {
    cursor_ = cursor.empty() ? "0" : std::move(cursor);
    more_ = more;
    visited_.clear();visited_.insert(cursor_);
}
void CursorPage::accept(std::string next, bool advertisedMore) {
    if (next.empty()) {
        more_ = false;
        return;
    }
    more_ = advertisedMore && visited_.insert(next).second;
    cursor_ = std::move(next);
}

std::vector<ListRow> mergeListRows(std::span<const std::string> previous,
                                  std::span<const std::string> incoming,
                                  bool newestFirst, std::size_t limit) {
    std::vector<ListRow> rows;
    if (limit == 0) return rows;
    rows.reserve(previous.size() + incoming.size());
    std::unordered_map<std::string_view, std::size_t> positions;
    positions.reserve(rows.capacity());
    auto add = [&](std::span<const std::string> keys, bool updated) {
        for (std::size_t index = 0; index < keys.size(); ++index) {
            if (keys[index].empty()) continue;
            auto [position, inserted] = positions.try_emplace(keys[index], rows.size());
            const ListRow row{index, updated};
            if (inserted) rows.push_back(row);
            else if (updated) rows[position->second] = row;
        }
    };
    if (newestFirst) {
        add(incoming, true);
        add(previous, false);
    } else {
        add(previous, false);
        add(incoming, true);
    }
    if (rows.size() > limit) {
        if (newestFirst) rows.resize(limit);
        else rows.erase(rows.begin(), rows.end() - limit);
    }
    return rows;
}

std::vector<std::size_t> newListRows(std::span<const std::string> previous,
                                     std::span<const std::string> incoming) {
    std::unordered_set<std::string_view> known(previous.begin(), previous.end());
    std::vector<std::size_t> rows;
    for (std::size_t index = 0; index < incoming.size(); ++index) {
        if (!incoming[index].empty() && known.insert(incoming[index]).second) rows.push_back(index);
    }
    return rows;
}

std::vector<std::string> recentSearches(std::span<const std::string> saved, std::string_view keyword, bool remove) {
    constexpr std::size_t capacity = 30;
    std::vector<std::string> result;
    result.reserve(std::min(capacity, saved.size() + 1));
    std::unordered_set<std::string_view> known;
    if (!keyword.empty()) {
        known.insert(keyword);
        if (!remove) result.emplace_back(keyword);
    }
    for (const auto &word : saved) {
        if (result.size() >= capacity) break;
        if (!word.empty() && known.insert(word).second) result.push_back(word);
    }
    return result;
}
}
