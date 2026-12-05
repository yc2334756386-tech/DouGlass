#import "DGSearchAssist.h"
#include "ListPolicy.hpp"
#include "SearchIndex.hpp"
#import "DGFeedCache.h"
static NSString *const DGSearchHistoryKey=@"douglass.searchHistory.v1";
@interface DGSearchAssist()<UITableViewDataSource,UITableViewDelegate>
@end
@implementation DGSearchAssist{
 DGBridge *_bridge;UITableView *_table;UIView *_header;UILabel *_title,*_empty;UIButton *_clear;NSArray<NSString *> *_words;NSString *_keyword;NSUInteger _generation;
 UIScrollView *_discovery;UIStackView *_discoveryStack;NSArray<NSDictionary *> *_suggestedWorks;NSArray<NSString *> *_related;BOOL _expanded;NSUInteger _discoveryGeneration;
 douglass::SuggestionCache _suggestions;
}
- (instancetype)initWithBridge:(DGBridge *)bridge{
 if((self=[super initWithFrame:CGRectZero])){_bridge=bridge;DGStyleSurface(self,NO,1);self.opaque=YES;self.clipsToBounds=YES;_table=[[UITableView alloc]initWithFrame:self.bounds style:UITableViewStylePlain];_table.backgroundColor=UIColor.clearColor;_table.dataSource=self;_table.delegate=self;_table.rowHeight=54;_table.keyboardDismissMode=UIScrollViewKeyboardDismissModeOnDrag;_table.separatorColor=UIColor.separatorColor;_table.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;[self addSubview:_table];
 _header=[[UIView alloc]initWithFrame:CGRectMake(0,0,320,42)];_title=Label(13,UIFontWeightSemibold);_title.textColor=UIColor.secondaryLabelColor;[_header addSubview:_title];_clear=[UIButton buttonWithType:UIButtonTypeSystem];[_clear setTitle:@"清空历史" forState:UIControlStateNormal];_clear.titleLabel.font=[UIFont systemFontOfSize:12];[_clear addTarget:self action:@selector(clearHistory) forControlEvents:UIControlEventTouchUpInside];[_header addSubview:_clear];_table.tableHeaderView=_header;_empty=Label(13,UIFontWeightRegular);_empty.textColor=UIColor.secondaryLabelColor;_empty.textAlignment=NSTextAlignmentCenter;_table.backgroundView=_empty;_discovery=[UIScrollView new];
 _discovery.contentInsetAdjustmentBehavior=UIScrollViewContentInsetAdjustmentNever;
 _discovery.alwaysBounceVertical=YES;
 [self addSubview:_discovery];
 _discoveryStack=[UIStackView new];
 _discoveryStack.axis=UILayoutConstraintAxisVertical;
 _discoveryStack.spacing=10;
 _discoveryStack.translatesAutoresizingMaskIntoConstraints=NO;
 [_discovery addSubview:_discoveryStack];
 [NSLayoutConstraint activateConstraints:@[
  [_discoveryStack.topAnchor constraintEqualToAnchor:_discovery.contentLayoutGuide.topAnchor constant:8],
  [_discoveryStack.leadingAnchor constraintEqualToAnchor:_discovery.frameLayoutGuide.leadingAnchor constant:12],
  [_discoveryStack.trailingAnchor constraintEqualToAnchor:_discovery.frameLayoutGuide.trailingAnchor constant:-12],
  [_discoveryStack.bottomAnchor constraintEqualToAnchor:_discovery.contentLayoutGuide.bottomAnchor constant:-16]
 ]];
 [self keyword:@""];
 }return self;
}
- (void)layoutSubviews{[super layoutSubviews];_table.frame=self.bounds;_discovery.frame=self.bounds;_discovery.contentInset=UIEdgeInsetsMake(0,0,self.safeAreaInsets.bottom,0);_table.contentInset=UIEdgeInsetsMake(0,0,self.safeAreaInsets.bottom,0);_header.frame=CGRectMake(0,0,self.bounds.size.width,42);_title.frame=CGRectMake(20,6,self.bounds.size.width-130,30);_clear.frame=CGRectMake(self.bounds.size.width-102,3,86,36);}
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
- (void)clearHistory{_expanded=NO;[NSUserDefaults.standardUserDefaults removeObjectForKey:DGSearchHistoryKey];[self keyword:@""];}
- (void)deleteHistoryWord:(NSString *)word{
 if(_keyword.length||!word.length)return;
 [self editHistory:word remove:YES];[self keyword:@""];
}
- (void)deleteWord:(UIButton *)button{if(button.tag>=0&&button.tag<(NSInteger)_words.count)[self deleteHistoryWord:_words[button.tag]];}
- (void)keyword:(NSString *)keyword{
 _keyword=[keyword stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]?:@"";NSUInteger generation=++_generation;_clear.hidden=_keyword.length>0;_title.text=_keyword.length?@"搜索联想":@"搜索历史";_words=_keyword.length?@[]:[self history];_empty.text=_words.count?@"":_keyword.length?@"正在读取联想词…":@"还没有搜索历史";[_table reloadData];_table.hidden=!_keyword.length;_discovery.hidden=!!_keyword.length;if(!_keyword.length){[self rebuildDiscovery];[self loadDiscoveryTerms];return;}
 NSString *query=_keyword.copy;
 if(auto cached=_suggestions.get(String(query),CACurrentMediaTime())){[self showSuggestions:*cached];return;}
 __weak DGSearchAssist *weak=self;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,160*NSEC_PER_MSEC),dispatch_get_main_queue(),^{DGSearchAssist *self=weak;if(!self||generation!=self->_generation)return;[self->_bridge request:@"suggest" parameters:@{@"kw":query} completion:^(NSDictionary *result,NSString *error){DGSearchAssist *self=weak;if(!self)return;
  std::vector<std::string> words;for(NSDictionary *record in Array(result[@"items"]))words.push_back(String(record[@"word"]));
  if(!error)self->_suggestions.put(String(query),std::move(words),CACurrentMediaTime());
  if(generation!=self->_generation)return;
  auto cached=self->_suggestions.get(String(query),CACurrentMediaTime());[self showSuggestions:cached.value_or(std::vector<std::string>{})];
 }];});
}
- (void)setSuggestedWorks:(NSArray<NSDictionary *> *)works {
 NSMutableArray *items=[NSMutableArray array];
 NSMutableSet *identifiers=[NSMutableSet set];
 for(NSDictionary *work in DGRankRecommendations(works)){
  const Work summary=ReadWorkSummary(work);
  NSString *identifier=Text(summary.id);
  if(!summary.playable()||[identifiers containsObject:identifier])continue;
  [identifiers addObject:identifier];
  [items addObject:work];
  if(items.count==8)break;
 }
 _suggestedWorks=items.copy;
 if(!_keyword.length){[self rebuildDiscovery];if(![self history].count)[self loadDiscoveryTerms];}
}
- (void)rebuildDiscovery {
 for(UIView *view in _discoveryStack.arrangedSubviews) [view removeFromSuperview];
 UILabel *heading=Label(15,UIFontWeightSemibold);
 heading.text=@"搜索历史";
 [_discoveryStack addArrangedSubview:heading];
 NSArray *history=[self history];
 if(history.count){
  [self addWordRows:history limit:_expanded?history.count:6 history:YES];
  UIStackView *actions=[[UIStackView alloc]initWithArrangedSubviews:@[]];
  actions.distribution=UIStackViewDistributionFillEqually;
  if(history.count>6){
   UIButton *more=[UIButton buttonWithType:UIButtonTypeSystem];
   [more setTitle:_expanded?@"收起历史":@"展开更多历史" forState:UIControlStateNormal];
   [more addTarget:self action:@selector(toggleHistory) forControlEvents:UIControlEventTouchUpInside];
   [actions addArrangedSubview:more];
  }
  UIButton *clear=[UIButton buttonWithType:UIButtonTypeSystem];
  [clear setTitle:@"清空历史" forState:UIControlStateNormal];
  [clear addTarget:self action:@selector(clearHistory) forControlEvents:UIControlEventTouchUpInside];
  [actions addArrangedSubview:clear];
  [_discoveryStack addArrangedSubview:actions];
 }else{
  UILabel *empty=Label(13,UIFontWeightRegular);
  empty.text=@"还没有搜索历史";
  empty.textColor=UIColor.secondaryLabelColor;
  [_discoveryStack addArrangedSubview:empty];
 }
 if(_related.count){
  UILabel *related=Label(15,UIFontWeightSemibold);
  related.text=@"猜您想搜";
  [_discoveryStack addArrangedSubview:related];
  [self addWordRows:_related limit:6 history:NO];
 }
 if(!_suggestedWorks.count)return;
 UILabel *watch=Label(15,UIFontWeightSemibold);
 watch.text=@"猜您想看";
 [_discoveryStack addArrangedSubview:watch];
 for(NSUInteger index=0;index<_suggestedWorks.count;index+=2){
  UIStackView *row=[UIStackView new];
  row.distribution=UIStackViewDistributionFillEqually;
  row.spacing=8;
  for(NSUInteger column=0;column<2;++column){
   NSUInteger position=index+column;
   if(position>=_suggestedWorks.count){[row addArrangedSubview:[UIView new]];continue;}
   NSDictionary *work=_suggestedWorks[position];
   UIButton *tile=[UIButton buttonWithType:UIButtonTypeCustom];
   tile.tag=position;
   tile.clipsToBounds=YES;
   tile.layer.cornerRadius=9;
   DGStyleSurface(tile,YES,1);
   [tile addTarget:self action:@selector(openSuggestedWork:) forControlEvents:UIControlEventTouchUpInside];
   DGImage *cover=[DGImage new];
   cover.contentMode=UIViewContentModeScaleAspectFill;
   cover.clipsToBounds=YES;
   cover.userInteractionEnabled=NO;
   [cover remote:Text(String(work[@"cover"]))];
   UILabel *caption=Label(13,UIFontWeightMedium);
   caption.text=Text(String(work[@"caption"]));
   if(!caption.text.length)caption.text=Text(String(work[@"author"]));
   caption.numberOfLines=2;
   tile.accessibilityLabel=caption.text;
   for(UIView *view in @[cover,caption]){view.translatesAutoresizingMaskIntoConstraints=NO;[tile addSubview:view];}
   [NSLayoutConstraint activateConstraints:@[
    [cover.topAnchor constraintEqualToAnchor:tile.topAnchor],
    [cover.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor],
    [cover.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor],
    [cover.heightAnchor constraintEqualToAnchor:tile.widthAnchor multiplier:1.12],
    [caption.topAnchor constraintEqualToAnchor:cover.bottomAnchor constant:6],
    [caption.leadingAnchor constraintEqualToAnchor:tile.leadingAnchor constant:8],
    [caption.trailingAnchor constraintEqualToAnchor:tile.trailingAnchor constant:-8],
    [caption.heightAnchor constraintEqualToConstant:34],
    [caption.bottomAnchor constraintEqualToAnchor:tile.bottomAnchor constant:-6]
   ]];
   [row addArrangedSubview:tile];
  }
  [_discoveryStack addArrangedSubview:row];
 }
}
- (void)addWordRows:(NSArray<NSString *> *)words limit:(NSUInteger)limit history:(BOOL)history {
 const NSUInteger count=MIN(limit,words.count);
 for(NSUInteger index=0;index<count;index+=2){
  UIStackView *row=[UIStackView new];
  row.distribution=UIStackViewDistributionFillEqually;
  row.spacing=10;
  for(NSUInteger column=0;column<2;++column){
   NSUInteger position=index+column;
   if(position>=count){[row addArrangedSubview:[UIView new]];continue;}
   NSString *word=words[position];
   UIButton *button=[UIButton buttonWithType:UIButtonTypeSystem];
   button.contentHorizontalAlignment=UIControlContentHorizontalAlignmentLeft;
   button.tintColor=UIColor.labelColor;
   button.titleLabel.font=[UIFont systemFontOfSize:16 weight:UIFontWeightMedium];
   button.titleLabel.lineBreakMode=NSLineBreakByTruncatingTail;
   [button setTitle:word forState:UIControlStateNormal];
   [button addTarget:self action:@selector(selectDiscoveryWord:) forControlEvents:UIControlEventTouchUpInside];
   [button.heightAnchor constraintEqualToConstant:36].active=YES;
   if(history){
    __weak DGSearchAssist *weak=self;
    UIAction *remove=[UIAction actionWithTitle:@"删除这条历史" image:nil identifier:nil handler:^(__kindof UIAction *action){[weak deleteHistoryWord:word];}];
    button.menu=[UIMenu menuWithChildren:@[remove]];
   }
   [row addArrangedSubview:button];
  }
  [_discoveryStack addArrangedSubview:row];
 }
}
- (void)loadDiscoveryTerms {
 const NSUInteger generation=++_discoveryGeneration;
 NSArray *history=[self history];
 NSString *seed=history.firstObject;
 if(!seed.length){
  NSMutableOrderedSet<NSString *> *authors=[NSMutableOrderedSet orderedSet];
  for(NSDictionary *work in _suggestedWorks){
   NSString *author=Text(String(work[@"author"]));
   if(author.length)[authors addObject:author];
   if(authors.count==6)break;
  }
  if(![_related isEqualToArray:authors.array]){_related=authors.array;[self rebuildDiscovery];}
  return;
 }
 __weak DGSearchAssist *weak=self;
 [_bridge request:@"suggest" parameters:@{@"kw":seed} completion:^(NSDictionary *result,NSString *error){
  DGSearchAssist *assist=weak;
  if(!assist||generation!=assist->_discoveryGeneration||assist->_keyword.length||error)return;
  NSMutableOrderedSet *words=[NSMutableOrderedSet orderedSet];
  for(NSDictionary *item in Array(result[@"items"])){
   NSString *word=Text(String(item[@"word"]));
   if(word.length&&![history containsObject:word])[words addObject:word];
   if(words.count==6)break;
  }
  if(![assist->_related isEqualToArray:words.array]){
   assist->_related=words.array;
   [assist rebuildDiscovery];
  }
 }];
}
- (void)toggleHistory {_expanded=!_expanded;[self rebuildDiscovery];}
- (void)selectDiscoveryWord:(UIButton *)button {if(self.selected)self.selected(button.currentTitle);}
- (void)openSuggestedWork:(UIButton *)button {if(self.openWorks&&button.tag<(NSInteger)_suggestedWorks.count)self.openWorks(_suggestedWorks,button.tag);}
- (void)showSuggestions:(const std::vector<std::string> &)suggestions{
 NSMutableArray *words=[NSMutableArray arrayWithCapacity:suggestions.size()];for(const auto &word:suggestions)[words addObject:Text(word)];_words=words.copy;_empty.text=words.count?@"":@"暂无联想，按搜索键提交当前关键词";[_table reloadData];
}
- (void)scrollViewWillBeginDragging:(UIScrollView *)scrollView{[self.window endEditing:YES];}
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
