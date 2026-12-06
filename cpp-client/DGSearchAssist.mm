#import "DGSearchAssist.h"
#include "ListPolicy.hpp"
#include "SearchIndex.hpp"
static NSString *const DGSearchHistoryKey=@"douglass.searchHistory.v1";
static constexpr NSUInteger DGVisibleSearchSuggestions=7;
@interface DGSearchAssist()<UITableViewDataSource,UITableViewDelegate>
@end
@implementation DGSearchAssist{
 DGBridge *_bridge;UITableView *_table;UIView *_header;UILabel *_title,*_empty;UIButton *_clear;NSArray<NSString *> *_words;NSString *_keyword;NSUInteger _generation;
 UIVisualEffectView *_glass;
 UIVisualEffect *_panelEffect;
 BOOL _presented;
 NSUInteger _presentationRevision;
 douglass::SuggestionCache _suggestions;
}
- (instancetype)initWithBridge:(DGBridge *)bridge{
 if((self=[super initWithFrame:CGRectZero])){
 _bridge=bridge;
 _glass=Glass(24);
 _panelEffect=_glass.effect;
 _glass.effect=nil;
 _glass.contentView.alpha=0;
 [self addSubview:_glass];
 self.hidden=YES;
 _table=[[UITableView alloc]initWithFrame:self.bounds style:UITableViewStylePlain];
 _table.backgroundColor=UIColor.clearColor;
 _table.dataSource=self;
 _table.delegate=self;
 _table.rowHeight=48;
 _table.separatorColor=UIColor.separatorColor;
 _table.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
 _table.scrollsToTop=NO;
 [_glass.contentView addSubview:_table];
 _header=[[UIView alloc]initWithFrame:CGRectMake(0,0,320,42)];_title=Label(13,UIFontWeightSemibold);_title.textColor=UIColor.secondaryLabelColor;[_header addSubview:_title];_clear=[UIButton buttonWithType:UIButtonTypeSystem];[_clear setTitle:@"清空历史" forState:UIControlStateNormal];_clear.titleLabel.font=[UIFont systemFontOfSize:12];[_clear addTarget:self action:@selector(clearHistory) forControlEvents:UIControlEventTouchUpInside];[_header addSubview:_clear];_table.tableHeaderView=_header;_empty=Label(13,UIFontWeightRegular);_empty.textColor=UIColor.secondaryLabelColor;_empty.textAlignment=NSTextAlignmentCenter;_table.backgroundView=_empty;[self keyword:@""];
 }return self;
}
- (void)setPresented:(BOOL)presented {
 if(_presented==presented)return;
 _presented=presented;
 const NSUInteger revision=++_presentationRevision;
 self.userInteractionEnabled=presented;
 self.accessibilityElementsHidden=!presented;
 if(presented)self.hidden=NO;
 void (^changes)(void)=^{
  self->_glass.effect=presented?self->_panelEffect:nil;
  self->_glass.contentView.alpha=presented?1:0;
 };
 if(!self.window||UIAccessibilityIsReduceMotionEnabled()){
  [UIView performWithoutAnimation:changes];
  self.hidden=!presented;
  return;
 }
 [UIView animateWithDuration:presented?.28:.22 delay:0
     options:UIViewAnimationOptionBeginFromCurrentState|UIViewAnimationOptionAllowUserInteraction
     animations:changes completion:^(BOOL finished){
  if(!presented&&revision==self->_presentationRevision)self.hidden=YES;
 }];
}
- (void)layoutSubviews{[super layoutSubviews];_glass.frame=self.bounds;_table.frame=_glass.bounds;_header.frame=CGRectMake(0,0,self.bounds.size.width,42);_title.frame=CGRectMake(20,6,self.bounds.size.width-130,30);_clear.frame=CGRectMake(self.bounds.size.width-102,3,86,36);}
- (CGFloat)preferredHeight{return 42+MAX((NSUInteger)1,_words.count)*_table.rowHeight;}
- (NSArray<NSString *> *)history{NSMutableArray *valid=[NSMutableArray array];for(id word in Array([NSUserDefaults.standardUserDefaults objectForKey:DGSearchHistoryKey]))if([word isKindOfClass:NSString.class]&&[word length])[valid addObject:word];return valid;}
- (void)editHistory:(NSString *)keyword remove:(BOOL)remove {
 if(!keyword.length)return;
 std::vector<std::string> words;
 for(NSString *word in [self history])words.push_back(String(word));
 const auto updated=douglass::recentSearches(words,String(keyword),remove);
 NSMutableArray *saved=[NSMutableArray arrayWithCapacity:updated.size()];
 for(const auto &word:updated)[saved addObject:Text(word)];
 [NSUserDefaults.standardUserDefaults setObject:saved forKey:DGSearchHistoryKey];
}
- (void)remember:(NSString *)keyword{[self editHistory:keyword remove:NO];}
- (void)clearHistory{[NSUserDefaults.standardUserDefaults removeObjectForKey:DGSearchHistoryKey];[self keyword:@""];if(self.onHistoryChanged)self.onHistoryChanged();}
- (void)deleteHistoryWord:(NSString *)word{
 if(_keyword.length||!word.length)return;
 [self editHistory:word remove:YES];[self keyword:@""];if(self.onHistoryChanged)self.onHistoryChanged();
}
- (void)deleteWord:(UIButton *)button{if(button.tag>=0&&button.tag<(NSInteger)_words.count)[self deleteHistoryWord:_words[button.tag]];}
- (void)keyword:(NSString *)keyword{
 _keyword=[keyword stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]?:@"";
 NSUInteger generation=++_generation;_title.text=_keyword.length?@"猜您想搜":@"搜索历史";
 _words=_keyword.length?@[]:[self history];
 if(!_keyword.length&&self.historyLimit&&_words.count>self.historyLimit)
  _words=[_words subarrayWithRange:NSMakeRange(0,self.historyLimit)];
 _clear.hidden=_keyword.length>0||!_words.count;
 _empty.text=_words.count?@"":_keyword.length?@"正在读取联想词…":@"还没有搜索历史";
 [_table reloadData];[_table setContentOffset:CGPointZero animated:NO];
 if(!_keyword.length)return;
 NSString *query=_keyword.copy;
 if(auto cached=_suggestions.get(String(query),CACurrentMediaTime())){[self showSuggestions:*cached];return;}
 __weak DGSearchAssist *weak=self;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,160*NSEC_PER_MSEC),dispatch_get_main_queue(),^{DGSearchAssist *self=weak;if(!self||generation!=self->_generation)return;[self->_bridge request:@"suggest" parameters:@{@"kw":query} completion:^(NSDictionary *result,NSString *error){DGSearchAssist *self=weak;if(!self)return;
  std::vector<std::string> words;for(NSDictionary *record in Array(result[@"items"]))words.push_back(String(record[@"word"]));
  if(!error)self->_suggestions.put(String(query),std::move(words),CACurrentMediaTime());
  if(generation!=self->_generation)return;
  auto cached=self->_suggestions.get(String(query),CACurrentMediaTime());[self showSuggestions:cached.value_or(std::vector<std::string>{})];
 }];});
}
- (void)showSuggestions:(const std::vector<std::string> &)suggestions{
 const auto count=std::min(suggestions.size(),static_cast<std::size_t>(DGVisibleSearchSuggestions));
 NSMutableArray *words=[NSMutableArray arrayWithCapacity:count];
 for(std::size_t index=0;index<count;++index)[words addObject:Text(suggestions[index])];
 _words=words.copy;_empty.text=words.count?@"":@"暂无联想，按搜索键提交当前关键词";[_table reloadData];
}
- (NSInteger)tableView:(UITableView *)table numberOfRowsInSection:(NSInteger)section{return _words.count;}
- (UITableViewCell *)tableView:(UITableView *)table cellForRowAtIndexPath:(NSIndexPath *)path{
 UITableViewCell *cell=[table dequeueReusableCellWithIdentifier:@"searchWord"];if(!cell)cell=[[UITableViewCell alloc]initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"searchWord"];cell.backgroundColor=UIColor.clearColor;cell.textLabel.font=[UIFont systemFontOfSize:16];cell.imageView.image=[UIImage systemImageNamed:_keyword.length?@"magnifyingglass":@"clock"];cell.imageView.tintColor=UIColor.tertiaryLabelColor;NSString *word=path.row>=0&&path.row<(NSInteger)_words.count?_words[path.row]:@"";NSMutableAttributedString *text=[[NSMutableAttributedString alloc]initWithString:word attributes:@{NSForegroundColorAttributeName:UIColor.labelColor}];if(_keyword.length){NSRange range=[word rangeOfString:_keyword options:NSCaseInsensitiveSearch];if(range.location!=NSNotFound)[text addAttribute:NSForegroundColorAttributeName value:UIColor.systemPinkColor range:range];}cell.textLabel.attributedText=text;UIButton *accessory=Symbol(_keyword.length?@"arrow.up.left":@"xmark",self,_keyword.length?@selector(fillWord:):@selector(deleteWord:));accessory.tintColor=UIColor.tertiaryLabelColor;accessory.tag=path.row;accessory.frame=CGRectMake(0,0,40,44);accessory.accessibilityLabel=_keyword.length?@"填入搜索框":[@"删除搜索历史：" stringByAppendingString:word];cell.accessoryView=accessory;return cell;
}
- (UISwipeActionsConfiguration *)tableView:(UITableView *)table trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)path{
 if(_keyword.length||path.row>=(NSInteger)_words.count)return nil;NSString *word=_words[path.row];__weak DGSearchAssist *weak=self;
 UIContextualAction *remove=[UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:@"删除" handler:^(UIContextualAction *action,UIView *source,void(^done)(BOOL)){[weak deleteHistoryWord:word];done(YES);}];return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}
- (void)fillWord:(UIButton *)button{if(button.tag>=0&&button.tag<(NSInteger)_words.count&&self.fill)self.fill(_words[button.tag]);}
- (void)tableView:(UITableView *)table didSelectRowAtIndexPath:(NSIndexPath *)path{[table deselectRowAtIndexPath:path animated:YES];if(path.row>=0&&path.row<(NSInteger)_words.count&&self.selected)self.selected(_words[path.row]);}
@end
