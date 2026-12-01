#pragma once

#include <cstddef>
#include <cstdint>
#include <memory>
#include <optional>
#include <span>
#include <string>
#include <unordered_map>
#include <vector>

namespace douglass {
// State has one owner thread. Async native completions must present their ticket.
class PreparedPlaybackState {
public:
    enum class Release { inUse, idle, dispose };
    bool acquire() noexcept;
    Release release() noexcept;
    bool retire() noexcept;
    void requestWarm() noexcept { warmRequested_=!retired_; }
    std::optional<std::uint64_t> beginWarm(bool allowed,bool foreground,bool ready,bool stopped) noexcept;
    bool finishWarm(std::uint64_t ticket,bool success) noexcept;
    bool suspendWarm() noexcept;
    void rewindRequired(bool value) noexcept { rewindRequired_=value; }
    bool rewindRequired() const noexcept { return rewindRequired_; }
    bool retired() const noexcept { return retired_; }
    bool warming() const noexcept { return warming_; }
    bool warmed() const noexcept { return warmed_; }
    std::size_t leases() const noexcept { return leases_; }
private:
    std::size_t leases_=0;
    std::uint64_t warmTicket_=0;
    unsigned attempts_=0;
    bool retired_=false,warming_=false,warmed_=false,warmRequested_=false,rewindRequired_=false;
};

class PlaybackResourcePool {
public:
    using ID=std::uint64_t;
    struct Admission { ID id=0; std::vector<ID> retired; };
    struct Counts { std::size_t total,leased,warming,ready; };
    Admission insert(std::string key,std::string work,std::shared_ptr<PreparedPlaybackState> state);
    ID find(const std::string &key);
    std::vector<ID> retainWindow(std::span<const std::string> works);
    std::vector<ID> trimIdle();
    std::vector<ID> clear();
    std::vector<ID> remove(ID id);
    std::vector<ID> forWork(const std::string &work) const;
    Counts counts() const noexcept;
    static constexpr std::size_t retainedLimit=3;
private:
    struct Entry {
        std::string key,work;
        std::shared_ptr<PreparedPlaybackState> state;
        std::uint64_t touched;
    };
    void erase(ID id,std::vector<ID> &retired);
    void enforceLimit(ID protectedID,std::vector<ID> &retired);
    std::unordered_map<ID,Entry> entries_;
    std::unordered_map<std::string,ID> keys_;
    ID next_=0;
    std::uint64_t clock_=0;
};
}
