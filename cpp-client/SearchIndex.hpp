#pragma once
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <set>
#include <vector>

namespace douglass {
class SearchIndexChanges {
public:
    void from(std::size_t row);
    void row(std::size_t row);
    std::vector<std::size_t> take(std::size_t indexed,std::size_t total);
    void reset();
private:
    std::optional<std::size_t> from_=0;
    std::set<std::size_t> rows_;
};
// The platform adapter folds Unicode case/diacritics/width once per document.
// Rows stay in the caller's order; text updates never change row identity.
class SearchIndex {
public:
    void clear();
    void set(std::size_t row, std::string key, std::string foldedText);
    std::optional<std::size_t> find(std::string_view key) const;
    std::vector<std::size_t> search(std::span<const std::string> foldedTokens);
    std::size_t size() const noexcept { return documents_.size(); }
    std::size_t examined() const noexcept { return examined_; }
private:
    struct Document { std::string key, text; };
    std::vector<Document> documents_;
    std::unordered_map<std::string, std::size_t> identities_;
    std::unordered_map<std::uint32_t, std::vector<std::size_t>> postings_;
    std::vector<std::string> previousTokens_;
    std::vector<std::size_t> previousResults_;
    std::size_t revision_=0, cachedRevision_=~std::size_t(0), examined_=0;
};

// Small, per-search-screen cache. No account data or work payloads are retained.
class SuggestionCache {
public:
    std::optional<std::vector<std::string>> get(const std::string &query, double now);
    void put(std::string query, std::vector<std::string> words, double now);
private:
    struct Entry { std::vector<std::string> words; double expires=0; std::uint64_t used=0; };
    std::unordered_map<std::string, Entry> entries_;
    std::uint64_t clock_=0;
};
}
