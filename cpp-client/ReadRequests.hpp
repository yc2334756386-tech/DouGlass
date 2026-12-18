#pragma once
#include <cstdint>
#include <span>
#include <string>
#include <string_view>
#include <unordered_map>
#include <utility>
#include <vector>

namespace douglass {
struct ReadRequestField { std::string name,value; };
enum class ReadFlightKind { separate,start,joined,full };
struct ReadFlight { ReadFlightKind kind=ReadFlightKind::separate;std::uint64_t ticket=0; };
// Only equivalent, simultaneously pending read operations are shared. Finished
// payloads are not cached; a later refresh always issues a fresh request.
class ReadRequestFlights {
public:
    static bool sharedOperation(std::string_view operation) noexcept;
    ReadFlight begin(std::string_view operation,std::span<const ReadRequestField> fields);
    bool finish(std::uint64_t ticket);
    void completed(std::string_view operation);
    void clear();
    std::size_t active() const noexcept { return flights_.size(); }
    std::uint64_t joined() const noexcept { return joined_; }
private:
    struct Flight { std::string key;std::size_t readers=1; };
    std::unordered_map<std::uint64_t,Flight> flights_;
    std::unordered_map<std::string,std::uint64_t> keys_;
    std::uint64_t next_=0,joined_=0,epoch_=0;
};
}
