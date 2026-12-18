#pragma once
#include <cstdint>
#include <optional>

namespace douglass {
struct ToggleSnapshot {
    bool selected = false;
    std::int64_t count = 0;
    bool pending = false;
};

class OptimisticToggle {
public:
    void reset(bool selected, std::int64_t count) noexcept;
    void select(bool selected) noexcept { desired_ = selected; }
    ToggleSnapshot snapshot() const noexcept;
    std::optional<bool> beginRequest() noexcept;
    void finishRequest(bool success) noexcept;
private:
    bool initial_ = false, confirmed_ = false, desired_ = false;
    std::int64_t initialCount_ = 0;
    std::optional<bool> inFlight_;
};
}
