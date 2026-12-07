#pragma once
#include <cstddef>
#include <set>
#include <vector>
namespace douglass {
class HistoryWindow {
public:
    void reset();
    void record(std::size_t index,bool full);
    std::vector<std::size_t> archive(std::size_t count,std::size_t center);
    void archived(std::size_t index,bool success);
    void pin(const std::vector<std::size_t> &indices);
    bool keeps(std::size_t index,std::size_t center) const noexcept;
    std::size_t resident() const noexcept{return resident_.size();}
    static constexpr std::size_t radius=64,batch=32,maximumPending=64;
private:
    std::set<std::size_t> resident_,pending_,pinned_;
};
}
