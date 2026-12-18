#include "ReadRequests.hpp"
#include <algorithm>
#include <array>

namespace douglass {
bool ReadRequestFlights::sharedOperation(std::string_view operation) noexcept{
    constexpr std::array allowed={"search","searchUsers","works","likes","collections","following","detail","suggest","userProfile","userLocation","musicList","comments","replies","emoji","danmaku"};
    return std::find(allowed.begin(),allowed.end(),operation)!=allowed.end();
}
ReadFlight ReadRequestFlights::begin(std::string_view operation,std::span<const ReadRequestField> fields){
    if(!sharedOperation(operation)){completed(operation);return {};}
    if(fields.size()>64)return {ReadFlightKind::full,0};
    std::vector<const ReadRequestField *> ordered;ordered.reserve(fields.size());
    for(const auto &field:fields)ordered.push_back(&field);
    std::sort(ordered.begin(),ordered.end(),[](auto a,auto b){return a->name<b->name;});
    std::string key;
    auto append=[&](std::string_view text){key+=std::to_string(text.size());key+=':';key.append(text);};
    append(operation);append(std::to_string(epoch_));
    for(const auto *field:ordered){
        if(key.size()+field->name.size()+field->value.size()>65536)return {ReadFlightKind::full,0};
        append(field->name);append(field->value);
    }
    if(auto found=keys_.find(key);found!=keys_.end()){
        auto &flight=flights_.at(found->second);
        if(flight.readers>=32)return {ReadFlightKind::full,0};
        ++flight.readers;++joined_;return {ReadFlightKind::joined,found->second};
    }
    if(flights_.size()>=64)return {ReadFlightKind::full,0};
    const auto ticket=++next_;
    keys_.emplace(key,ticket);flights_.emplace(ticket,Flight{std::move(key),1});
    return {ReadFlightKind::start,ticket};
}
bool ReadRequestFlights::finish(std::uint64_t ticket){
    auto found=flights_.find(ticket);if(found==flights_.end())return false;
    keys_.erase(found->second.key);flights_.erase(found);return true;
}
void ReadRequestFlights::clear(){flights_.clear();keys_.clear();}
void ReadRequestFlights::completed(std::string_view operation){
    if(operation=="digg"||operation=="favorite"||operation=="follow"||operation=="block"||operation=="musicCollect")++epoch_;
}
}
