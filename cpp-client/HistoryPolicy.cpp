#include "HistoryPolicy.hpp"
#include <algorithm>
namespace douglass {
void HistoryWindow::reset(){resident_.clear();pending_.clear();pinned_.clear();}
void HistoryWindow::pin(const std::vector<std::size_t> &indices){pinned_.clear();pinned_.insert(indices.begin(),indices.end());}
bool HistoryWindow::keeps(std::size_t index,std::size_t center) const noexcept{return pinned_.contains(index)||(index>center?index-center<=radius:center-index<=radius);}
void HistoryWindow::record(std::size_t index,bool full){if(full&&!pending_.contains(index))resident_.insert(index);else if(!full)resident_.erase(index);}
std::vector<std::size_t> HistoryWindow::archive(std::size_t count,std::size_t center){
    std::vector<std::size_t> result;const auto first=center>radius?center-radius:0,last=std::min(count,center+radius+1);
    for(auto item=resident_.begin();item!=resident_.end()&&result.size()<batch&&pending_.size()<maximumPending;){auto index=*item;if(index<count&&(index<first||index>=last)&&!pinned_.contains(index)){result.push_back(index);pending_.insert(index);item=resident_.erase(item);}else ++item;}return result;
}
void HistoryWindow::archived(std::size_t index,bool success){if(!pending_.erase(index))return;if(!success)resident_.insert(index);}
}
