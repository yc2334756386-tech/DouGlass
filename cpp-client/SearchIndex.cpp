#include "SearchIndex.hpp"
#include <algorithm>
#include <unordered_set>

namespace douglass {
void SearchIndexChanges::from(std::size_t row){if(!from_||row<*from_)from_=row;}
void SearchIndexChanges::row(std::size_t row){if(!from_||row<*from_)rows_.insert(row);}
void SearchIndexChanges::reset(){from_=0;rows_.clear();}
std::vector<std::size_t> SearchIndexChanges::take(std::size_t indexed,std::size_t total){
    auto first=std::min(indexed,total);if(from_)first=std::min(first,*from_);
    std::vector<std::size_t> changed;changed.reserve(rows_.size()+total-first);
    for(auto row:rows_)if(row<first)changed.push_back(row);
    for(auto row=first;row<total;++row)changed.push_back(row);
    rows_.clear();from_.reset();return changed;
}
namespace {
// UTF-8 byte trigrams are only candidate selectors. Full token matching below
// prevents collisions, partial codepoints or removed text from yielding hits.
std::uint32_t gram(std::string_view text, std::size_t i) {
    return (std::uint32_t(static_cast<unsigned char>(text[i]))<<16)|
           (std::uint32_t(static_cast<unsigned char>(text[i+1]))<<8)|
            std::uint32_t(static_cast<unsigned char>(text[i+2]));
}
}
void SearchIndex::clear() {
    documents_.clear(); identities_.clear(); postings_.clear();
    previousTokens_.clear(); previousResults_.clear(); ++revision_;
}
void SearchIndex::set(std::size_t row, std::string key, std::string text) {
    if(row>documents_.size())return;
    if(row==documents_.size())documents_.push_back({});
    auto &document=documents_[row];
    if(document.key==key&&document.text==text)return;
    // Replacements are rare (detail hydration); remove old postings so repeated
    // replacements cannot leave an unbounded tombstone index behind.
    std::unordered_set<std::uint32_t> oldGrams;
    for(std::size_t i=0;i+2<document.text.size();++i)oldGrams.insert(gram(document.text,i));
    for(auto value:oldGrams){
        auto it=postings_.find(value); if(it==postings_.end())continue;
        auto &rows=it->second; std::erase(rows,row); if(rows.empty())postings_.erase(it);
    }
    if(!document.key.empty()){
        auto it=identities_.find(document.key);
        if(it!=identities_.end()&&it->second==row)identities_.erase(it);
    }
    document={std::move(key),std::move(text)};
    if(!document.key.empty())identities_[document.key]=row;
    std::unordered_set<std::uint32_t> added;
    for(std::size_t i=0;i+2<document.text.size();++i){
        auto value=gram(document.text,i);
        if(added.insert(value).second){
            auto &rows=postings_[value];
            rows.insert(std::lower_bound(rows.begin(),rows.end(),row),row);
        }
    }
    ++revision_;
}
std::optional<std::size_t> SearchIndex::find(std::string_view key) const {
    auto it=identities_.find(std::string(key));
    return it==identities_.end()?std::nullopt:std::optional(it->second);
}
std::vector<std::size_t> SearchIndex::search(std::span<const std::string> tokens) {
    examined_=0;
    if(cachedRevision_==revision_&&std::equal(tokens.begin(),tokens.end(),previousTokens_.begin(),previousTokens_.end()))
        return previousResults_;
    const std::vector<std::size_t> *smallest=nullptr;
    const std::vector<std::size_t> *second=nullptr;
    bool absent=false;
    for(const auto &token:tokens){
        for(std::size_t i=0;i+2<token.size();++i){
            const auto it=postings_.find(gram(token,i));
            if(it==postings_.end()){absent=true;break;}
            const auto *rows=&it->second;
            if(rows==smallest||rows==second)continue;
            if(!smallest||rows->size()<smallest->size()){
                second=smallest;
                smallest=rows;
            }else if(!second||rows->size()<second->size())second=rows;
        }
        if(absent)break;
    }
    const auto refinement=cachedRevision_==revision_&&!previousTokens_.empty()&&
        std::all_of(previousTokens_.begin(),previousTokens_.end(),[&](const auto &previous){
            return std::any_of(tokens.begin(),tokens.end(),[&](const auto &token){return token.find(previous)!=std::string::npos;});
        });
    const auto *candidates=refinement&&(!smallest||previousResults_.size()<=smallest->size())?&previousResults_:smallest;
    std::vector<std::size_t> results;
    const auto inspect=[&](std::size_t row){
        ++examined_;
        if(std::all_of(tokens.begin(),tokens.end(),[&](const auto &token){return documents_[row].text.find(token)!=std::string::npos;}))results.push_back(row);
    };
    if(!absent){
        if(candidates){
            auto match=second?second->begin():std::vector<std::size_t>::const_iterator{};
            for(auto row:*candidates){
                if(second){
                    match=std::lower_bound(match,second->end(),row);
                    if(match==second->end())break;
                    if(*match!=row)continue;
                }
                inspect(row);
            }
        }else for(std::size_t row=0;row<documents_.size();++row)inspect(row);
    }
    previousTokens_.assign(tokens.begin(),tokens.end()); previousResults_=results; cachedRevision_=revision_;
    return results;
}
std::optional<std::vector<std::string>> SuggestionCache::get(const std::string &query,double now) {
    auto it=entries_.find(query);if(it==entries_.end())return std::nullopt;
    if(it->second.expires<=now){entries_.erase(it);return std::nullopt;}
    it->second.used=++clock_;return it->second.words;
}
void SuggestionCache::put(std::string query,std::vector<std::string> words,double now) {
    if(query.empty()||query.size()>1024)return;
    std::unordered_set<std::string> seen;
    std::vector<std::string> unique;
    for(auto &word:words)if(!word.empty()&&word.size()<=1024&&seen.insert(word).second){
        unique.push_back(std::move(word));if(unique.size()==15)break;
    }
    entries_[std::move(query)]={std::move(unique),now+90,++clock_};
    while(entries_.size()>32){
        auto oldest=std::min_element(entries_.begin(),entries_.end(),[](const auto &a,const auto &b){return a.second.used<b.second.used;});
        entries_.erase(oldest);
    }
}
}
