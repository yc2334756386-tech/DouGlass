#pragma once
#include <cstddef>
#include <cstdint>
#include <optional>
#include <span>
#include <string>
#include <vector>

namespace douglass {
struct DanmakuSample {
    double offset;
    std::string id;
    bool hasText;
};
struct DanmakuPlacement {
    std::size_t row, lane;
};
class DanmakuTimeline {
public:
    void reset() noexcept;
    void clearEmitted() noexcept;
    std::optional<std::int64_t> requestWindow(double seconds) noexcept;
    bool acceptWindow(std::int64_t window, std::span<const DanmakuSample> rows);
    bool ready(double seconds) const noexcept;
    std::vector<DanmakuPlacement> place(double seconds, std::span<unsigned char> occupied);
private:
    struct Row {
        double offset;
        std::size_t emissionKey;
        bool hasText;
    };
    std::optional<std::int64_t> pending_, loaded_;
    std::vector<Row> rows_;
    std::vector<unsigned char> emitted_;
    std::size_t nextLane_ = 0;
};
bool danmakuBlocksLane(double age, double rightEdge, double width) noexcept;
double danmakuDuration(double textWidth, double width) noexcept;
}
