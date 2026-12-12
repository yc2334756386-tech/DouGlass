#include "WebPayload.hpp"
#include <algorithm>
#include <charconv>
#include <cmath>
#include <functional>
#include <unordered_set>

namespace douglass {
namespace {
WebValue any(WebValue value,std::initializer_list<std::string_view> names){
    for(auto name:names)if(auto child=value[name])return child;return {};
}
std::string stableID(WebValue value){
    if(value.kind()==WebKind::number&&(!std::isfinite(value.number())||std::abs(value.number())>9007199254740991.))return {};
    return value.text();
}
bool flag(WebValue value){return value.number()==1||value.text()=="true";}
std::string accountUID(WebValue user){
    for(auto key:{"uid_str","id_str","uid","user_id"}){
        auto uid=stableID(user[key]);
        if(!uid.empty()&&uid!="0")return uid;
    }
    return {};
}
std::string firstText(std::initializer_list<WebValue> values){
    for(auto value:values){auto text=value.text();if(!text.empty())return text;}return {};
}
std::string address(WebValue value,int depth=0){
    if(depth>4)return {};
    if(value.kind()==WebKind::string){
        auto text=value.text();if(text.starts_with("//"))text="https:"+text;
        return text.starts_with("http://")||text.starts_with("https://")?text:std::string{};
    }
    if(value.kind()==WebKind::array){
        for(std::size_t i=0;i<std::min<std::size_t>(value.size(),12);++i){auto url=address(value.at(i),depth+1);if(!url.empty())return url;}
    }else if(value.kind()==WebKind::object){
        for(auto key:{"url_list","urlList","urls","src","url","uri"}){auto url=address(value[key],depth+1);if(!url.empty())return url;}
    }
    return {};
}
std::vector<std::string> addresses(WebValue value){
    std::vector<std::string> result;auto list=value["url_list"];
    if(list.kind()==WebKind::array){for(std::size_t i=0;i<std::min<std::size_t>(list.size(),12);++i){auto url=address(list.at(i));if(!url.empty())result.push_back(std::move(url));}}
    else {auto url=address(value);if(!url.empty())result.push_back(std::move(url));}
    return result;
}
std::string motion(WebValue value,int depth=0){
    if(depth>4||!value)return {};value=value.decoded();if(!value)return {};
    if(value.kind()==WebKind::array){for(std::size_t i=0;i<std::min<std::size_t>(value.size(),12);++i){auto url=motion(value.at(i),depth+1);if(!url.empty())return url;}return {};}
    for(auto key:{"play_addr","playAddr","play_url","playUrl","play_addr_h264","playAddrH264","download_addr","downloadAddr","video_url","videoUrl","live_photo_url","livePhotoUrl"}){
        auto url=address(value[key]);if(!url.empty())return url;
    }
    for(auto key:{"video","video_info","videoInfo","live_photo_info","livePhotoInfo","live_photo","livePhoto","live_image","liveImage","motion","playback"}){
        auto url=motion(value[key],depth+1);if(!url.empty())return url;
    }
    auto rates=any(value,{"bit_rate","bitRate"});
    for(std::size_t i=0;i<std::min<std::size_t>(rates.size(),32);++i){auto url=address(any(rates.at(i),{"play_addr","playAddr"}));if(!url.empty())return url;}
    return address(value);
}
std::string imageMotion(WebValue image){
    for(auto key:{"video","live_photo","livePhoto","live_photo_info","livePhotoInfo","live_image","liveImage","live_image_info","liveImageInfo","video_info","videoInfo","motion","motion_video","motionVideo","live_photo_video","livePhotoVideo"}){
        auto url=motion(image[key]);if(!url.empty())return url;
    }
    return address(any(image,{"video_url","videoUrl","live_photo_url","livePhotoUrl","live_photo_video_url","livePhotoVideoUrl"}));
}
WebValue imageField(WebValue row,std::initializer_list<std::string_view> keys){
    if(auto value=any(row,keys))return value;
    return any(any(row,{"image","image_info","imageInfo"}).decoded(),keys);
}
std::string poster(WebValue row){
    auto image=any(row,{"image","image_info","imageInfo"}).decoded();
    for(auto candidate:{imageField(row,{"display_image","displayImage"}),row,imageField(row,{"origin_url","originUrl"}),row["video"]["cover"],any(row["video"],{"origin_cover","originCover"}),image}){
        auto url=address(candidate);if(!url.empty())return url;
    }
    return {};
}
bool declaredLive(WebValue image){
    for(auto key:{"is_live_photo","isLivePhoto","is_live_image","isLiveImage"})if(flag(image[key]))return true;
    auto type=any(image,{"media_type","mediaType","image_type","imageType","type"}).text();
    std::transform(type.begin(),type.end(),type.begin(),[](unsigned char c){return c>='A'&&c<='Z'?c+32:c;});
    std::erase_if(type,[](char c){return c=='_'||c=='-'||c==' ';});return type=="livephoto"||type=="liveimage";
}
std::string imageKey(WebValue row){return stableID(imageField(row,{"image_id","imageId","image_uri","imageUri"})).empty()?
    firstText({imageField(row,{"origin_url","originUrl"})["uri"],row["uri"]}):stableID(imageField(row,{"image_id","imageId","image_uri","imageUri"}));}
std::string pathKey(std::string url){
    auto host=url.find("://");if(host==std::string::npos)return {};auto path=url.find('/',host+3);
    if(path==std::string::npos)return "/";url=url.substr(path);return url.substr(0,url.find_first_of("?#"));
}
struct Gallery {std::vector<std::string> images,motions;bool live=false;};
Gallery galleryVersion(WebValue rows,WebValue item,WebValue info){
    Gallery result;const auto count=std::min<std::size_t>(rows.size(),256);
    std::unordered_map<std::string,int> keys,posters;
    auto remember=[](auto &map,std::string key,int index){if(key.empty())return;auto [it,inserted]=map.emplace(std::move(key),index);if(!inserted)it->second=-1;};
    for(std::size_t i=0;i<count;++i){
        auto row=rows.at(i).decoded();auto nested=any(row,{"image","image_info","imageInfo"}).decoded();
        auto clip=imageMotion(row);if(clip.empty())clip=imageMotion(nested);
        result.images.push_back(poster(row));result.motions.push_back(std::move(clip));
        result.live|=declaredLive(row)||declaredLive(nested);
        remember(keys,imageKey(row),i);remember(posters,pathKey(result.images.back()),i);
    }
    std::unordered_set<std::string> used;
    for(const auto &url:result.motions)if(!url.empty())used.insert(url);
    for(auto source:{item,info})for(auto names:{std::initializer_list<std::string_view>{"live_photo_list","livePhotoList","live_photos","livePhotos"},
        {"live_image_list","liveImageList"},{"video_list","videoList"},{"live_photo","livePhoto","live_photo_info","livePhotoInfo"}}){
        bool live=*names.begin()!="video_list";auto list=any(source,names).decoded();
        auto entries=list.kind()==WebKind::array?std::min<std::size_t>(list.size(),256):list.kind()==WebKind::object?1:0;
        for(std::size_t j=0;j<entries;++j){
            auto row=(list.kind()==WebKind::array?list.at(j):list).decoded();result.live|=live||declaredLive(row);
            auto clip=imageMotion(row);if(clip.empty())clip=motion(row);if(clip.empty()||used.contains(clip))continue;
            std::string still;for(auto candidate:{row["cover"],row["video"]["cover"],any(row,{"origin_cover","originCover"}),any(row["video"],{"origin_cover","originCover"}),imageField(row,{"display_image","displayImage","image","origin_url","originUrl"})}){still=address(candidate);if(!still.empty())break;}
            int index=-1;
            auto found=keys.find(imageKey(row));if(found!=keys.end()&&found->second>=0)index=found->second;
            auto explicitIndex=any(row,{"image_index","imageIndex"});double number=explicitIndex.number();
            if(index<0&&explicitIndex&&number>=0&&std::floor(number)==number&&number<count)index=number;
            auto matched=posters.find(pathKey(still));if(index<0&&matched!=posters.end()&&matched->second>=0)index=matched->second;
            if(index<0&&entries==1&&count==1&&(live||declaredLive(rows.at(0))))index=0;
            if(index>=0){if(result.motions[index].empty())result.motions[index]=clip;if(result.images[index].empty())result.images[index]=still;used.insert(clip);}
        }
    }
    // Preserve slots and alignment. A motion without a still is handled by the
    // existing detail hydrator, rather than displaying a video URL as an image.
    Gallery output;output.live=result.live;
    for(std::size_t i=0;i<result.images.size();++i)if(!result.images[i].empty()){
        output.images.push_back(std::move(result.images[i]));output.motions.push_back(std::move(result.motions[i]));
    }
    return output;
}
WebValue imageRows(WebValue source){
    for(auto key:{"images","image_list","imageList"}){auto rows=source[key].decoded();if(rows.kind()==WebKind::array&&rows.size())return rows;}return {};
}
std::string cleanIP(std::string text){
    if(text.starts_with("IP属地")){text.erase(0,std::string("IP属地").size());if(text.starts_with("："))text.erase(0,3);if(text.starts_with(':'))text.erase(0,1);}
    while(!text.empty()&&static_cast<unsigned char>(text.front())<=32)text.erase(0,1);
    while(!text.empty()&&static_cast<unsigned char>(text.back())<=32)text.pop_back();
    if(!text.empty()&&std::all_of(text.begin(),text.end(),[](char c){return c>='0'&&c<='9';}))return {};
    return text;
}
std::string ipLocation(WebValue value){
    auto raw=any(value,{"ip_location","ip_label"});
    auto province=cleanIP(firstText({raw["province_name"],raw["province"],value["ip_province"]}));
    auto city=cleanIP(firstText({raw["city_name"],raw["city"],value["ip_city"]}));
    auto text=raw.kind()==WebKind::string?cleanIP(raw.text()):std::string{};
    if(province.empty())province=text;
    return province.empty()?city:city.empty()||city==province?province:province+"·"+city;
}
std::int64_t count(WebValue value){double number=value.number();return std::isfinite(number)&&number>0?static_cast<std::int64_t>(std::min(number,9e15)):0;}
WebWork project(WebValue item,WebValue regions,bool preferPublishedCover){
    WebWork result;auto &work=result.work;
    auto video=item["video"],author=item["author"],stats=item["statistics"],info=any(item,{"image_post_info","imagePostInfo"}).decoded();
    auto sound=item["music"];if(!sound)sound=info["music"];
    work.id=stableID(any(item,{"aweme_id","awemeId"}));work.caption=item["desc"].text();
    work.author=author["nickname"].text();if(work.author.empty())work.author="抖音用户";
    work.authorID=author["sec_uid"].text();work.authorUID=stableID(author["uid"]);work.avatar=address(author["avatar_thumb"]);
    work.followStatus=author["follow_status"].number();work.followStatusKnown=bool(author["follow_status"]);
    work.contentKey=video["play_addr"]["uri"].text();if(work.contentKey.starts_with("http")||work.contentKey.starts_with('/'))work.contentKey.clear();
    auto rows=imageRows(item),extraRows=imageRows(info);if(!rows){rows=extraRows;extraRows={};}
    auto gallery=galleryVersion(rows,item,info);
    if(extraRows){auto extra=galleryVersion(extraRows,item,info);auto motions=[](const auto &list){return std::count_if(list.begin(),list.end(),[](const auto &url){return !url.empty();});};bool live=gallery.live||extra.live;
        if(extra.images.size()>=gallery.images.size()&&motions(extra.motions)>motions(gallery.motions))gallery=std::move(extra);gallery.live|=live;}
    work.images=std::move(gallery.images);work.imageMotions=std::move(gallery.motions);
    const double width=video["width"].number(),height=video["height"].number();
    result.landscapeVideo=work.images.empty()&&height>0&&width>height;
    result.hasLivePhoto=gallery.live||declaredLive(item)||declaredLive(info)||std::any_of(work.imageMotions.begin(),work.imageMotions.end(),[](const auto &url){return !url.empty();});
    if(preferPublishedCover){
        for(auto candidate:{video["custom_cover"],video["customCover"],item["custom_cover"],item["customCover"],
            video["cover"],item["cover"],video["cover_original_scale"],video["coverOriginalScale"]}){
            work.cover=address(candidate);
            if(!work.cover.empty())break;
        }
    }
    if(work.cover.empty())work.cover=address(video["origin_cover"]);
    if(work.cover.empty())work.cover=address(video["cover"]);
    if(work.cover.empty()&&!work.images.empty())work.cover=work.images.front();
    std::vector<MediaSource> variants;auto rates=video["bit_rate"];
    for(std::size_t i=0;i<std::min<std::size_t>(rates.size(),32);++i){
        auto rate=rates.at(i);auto format=rate["format"].text();if(!format.empty()&&format!="mp4")continue;auto play=rate["play_addr"];auto urls=addresses(play);if(urls.empty())continue;
        double width=play["width"].number(),height=play["height"].number();if(width<=0)width=video["width"].number();if(height<=0)height=video["height"].number();
        auto gear=rate["gear_name"].text();double fps=any(rate,{"FPS","fps"}).number();if(fps<=0)fps=play["fps"].number();
        const bool original=flag(rate["is_original"])||flag(rate["isOriginal"])||isOriginalPlaybackGear(gear);
        variants.push_back({std::move(urls),std::min(width,height),rate["bit_rate"].number(),fps,!flag(rate["is_h265"])&&gear.find("h265")==std::string::npos&&gear.find("hevc")==std::string::npos,original});
    }
    std::vector<std::string> originalURLs;
    for(auto key:{"play_addr_original","original_play_addr","playAddrOriginal","originalPlayAddr"}){
        for(auto &url:addresses(video[key]))
            if(std::find(originalURLs.begin(),originalURLs.end(),url)==originalURLs.end())originalURLs.push_back(std::move(url));
    }
    result.sources=selectPlaybackSources(addresses(video["play_addr"]),variants,originalURLs);work.play=result.sources.standard.primary;work.alternate=result.sources.standard.alternate;
    std::unordered_set<std::string> musicURLs;
    for(auto source:{sound["play_url"],sound["play_url_2"],sound["play_url_3"],info["music"]["play_url"]})for(auto &url:addresses(source))if(work.musicSources.size()<6&&musicURLs.insert(url).second)work.musicSources.push_back(std::move(url));
    if(!work.musicSources.empty())work.music=work.musicSources.front();
    for(auto key:{"id_str","music_id_str","id","music_id","mid"}){work.musicID=stableID(sound[key]);if(!work.musicID.empty())break;}
    if(work.musicID.empty())work.musicID=stableID(any(item,{"music_id_str","music_id"}));
    work.musicTitle=sound["title"].text();if(work.musicTitle.empty())work.musicTitle="原声";
    work.musicAuthor=firstText({sound["author"],sound["owner_nickname"]});
    for(auto key:{"cover_large","cover_medium","cover_thumb"}){work.musicCover=address(sound[key]);if(!work.musicCover.empty())break;}
    result.musicShareURL=address(sound["share_info"]["share_url"]);result.musicCollected=flag(sound["is_collected"])||sound["collect_stat"].number()==1;
    work.duration=std::max(0.,video["duration"].number()/1000.);
    for(auto key:{"create_time","createTime","publish_time","publishTime"}){
        work.publishedAt=normalizedPublicationTime(item[key].number());
        if(work.publishedAt)break;
    }
    work.comments=count(stats["comment_count"]);work.likes=count(stats["digg_count"]);work.collects=count(stats["collect_count"]);
    work.liked=item["user_digged"].number()==1;result.likedKnown=bool(item["user_digged"]);
    work.collected=flag(item["is_collect"])||flag(item["is_collected"])||item["collect_stat"].number()==1;
    result.pinned=flag(item["is_top"])||flag(item["is_pinned"]);
    work.isAd=flag(item["is_ads"])||flag(item["is_ad"])||item["raw_ad_data"].size()>0;work.isLive=item["aweme_type"].number()==101;
    work.location=ipLocation(author);if(work.location.empty())work.location=ipLocation(item);
    if(!work.location.empty())work.locationKind="IP属地";
    else {work.location=item["city_name"].text();if(work.location.empty())work.location=cleanIP(item["city"].text());auto country=item["region"].text();if(work.location.empty()&&(country.empty()||country=="CN"||country=="HK"||country=="MO"||country=="TW"))work.location=regions[item["city"].text()].text();if(!work.location.empty())work.locationKind="发布地";}
    return result;
}
}
WebWorkPage readWebWorkCards(WebValue payload,WebValue regions,bool ownList,bool searchResults){
    WebWorkPage page;std::unordered_set<const void *> seen;std::unordered_set<std::string> ids;
    std::function<void(WebValue,int)> visit=[&](WebValue value,int depth){
        if(depth>9||!value)return;if(page.visited>=5000){page.truncated=true;return;}
        if(value.kind()!=WebKind::object&&value.kind()!=WebKind::array)return;
        if(!seen.insert(value.value).second)return;++page.visited;
        if(value.kind()==WebKind::array){for(std::size_t i=0;i<value.size()&&page.visited<5000;++i)visit(value.at(i),depth+1);return;}
        auto target=any(value,{"aweme_info","aweme","awemeInfo"});if(!target)target=value;
        if(any(target,{"aweme_id","awemeId"})&&(target["video"]||imageRows(target)||any(target,{"image_post_info","imagePostInfo"}))){
            auto id=stableID(any(target,{"aweme_id","awemeId"}));if(id.empty()||ids.contains(id))return;
            auto work=project(target,regions,ownList||flag(target["__ownList"]));
            if(work.work.playable()){ids.insert(id);page.works.push_back(std::move(work));}else ++page.rejected;
            return;
        }
        if(searchResults){
            for(auto key:{"aweme_info","aweme","awemeInfo","aweme_list","awemeList","aweme_mix_info","mix_items","item_list","video_info","videoInfo"})
                visit(value[key],depth+1);
            return;
        }
        for(const auto &key:value.reader->keys(value.value,160))if(key!="author"&&key!="user"&&key!="music"&&key!="statistics"&&key!="video")visit(value[key],depth+1);
    };visit(payload,0);return page;
}
SearchCursor webSearchCursor(std::string_view current,WebValue proposed,std::size_t rawRows,std::size_t found,bool more){
    std::uint64_t previous=0;std::from_chars(current.data(),current.data()+current.size(),previous);
    double candidate=proposed.number();std::uint64_t next=std::isfinite(candidate)&&candidate>previous&&candidate<9e15?static_cast<std::uint64_t>(candidate):previous+std::max(rawRows,found);
    return {std::to_string(next),more&&next>previous};
}
std::vector<WebPerson> readWebPeople(WebValue payload,std::string_view viewerUID){
    std::vector<WebPerson> people;std::unordered_set<std::string> ids;
    auto list=payload;
    if(list.kind()!=WebKind::array){list=any(payload,{"user_list","followings"});if(!list)list=payload["data"]["user_list"];}
    if(list.kind()!=WebKind::array)return people;
    for(std::size_t index=0;index<std::min<std::size_t>(list.size(),1500);++index){
        auto row=list.at(index);auto user=any(row,{"user_info","user"});if(!user)user=row;
        WebPerson person;person.sec=firstText({user["sec_uid"],user["sec_user_id"]});
        if(person.sec.empty()||!ids.insert(person.sec).second)continue;
        for(auto key:{"uid","id_str","id"}){person.uid=stableID(user[key]);if(!person.uid.empty())break;}
        person.nickname=user["nickname"].text();person.signature=user["signature"].text();
        person.handle=user["unique_id"].text();
        if(person.handle.empty()||person.handle=="0")person.handle=stableID(user["short_id"]);
        if(person.handle=="0")person.handle.clear();
        for(auto key:{"avatar_larger","avatar_medium","avatar_thumb"}){person.avatar=address(user[key]);if(!person.avatar.empty())break;}
        auto followers=any(user,{"follower_count","mplatform_followers_count"});auto works=user["aweme_count"];
        person.followers=parseCount(followers.text(),bool(followers));person.works=parseCount(works.text(),bool(works));
        person.following=count(user["following_count"]);person.likes=count(user["total_favorited"]);
        person.followStatus=count(user["follow_status"]);person.followStatusKnown=bool(user["follow_status"]);
        person.blocked=flag(user["is_block"])||user["block_status"].number()==1;
        person.isMe=flag(user["is_me"])||(!viewerUID.empty()&&person.uid==viewerUID);
        person.location=ipLocation(user);people.push_back(std::move(person));
    }
    return people;
}
void DanmakuCatalog::update(WebValue catalog){
    if(catalog.kind()!=WebKind::object)return;
    std::unordered_map<std::string,std::string> updated;
    for(const auto &name:catalog.reader->keys(catalog.value,1024)){
        auto url=address(catalog[name]);
        if(!name.empty()&&name.size()<=128&&!url.empty()&&url.size()<=8192)updated.emplace(name,std::move(url));
    }
    if(!updated.empty())emojis_=std::move(updated);
}
std::vector<WebDanmaku> DanmakuCatalog::read(WebValue rows) const{
    std::vector<WebDanmaku> result;if(rows.kind()!=WebKind::array)return result;
    result.reserve(std::min<std::size_t>(rows.size(),5000));
    for(std::size_t index=0;index<std::min<std::size_t>(rows.size(),5000);++index){
        auto row=rows.at(index);WebDanmaku item;item.text=row["text"].text();
        item.offset=row["offset_time"].number()/1000.;
        if(item.text.empty()||item.text.size()>16384||!std::isfinite(item.offset)||item.offset<0)continue;
        item.id=stableID(any(row,{"danmaku_id","id"}));item.emoticons=match(item.text);
        result.push_back(std::move(item));
    }
    std::stable_sort(result.begin(),result.end(),[](const auto &a,const auto &b){return a.offset<b.offset;});
    std::unordered_set<std::string> ids;std::erase_if(result,[&](const auto &row){return !row.id.empty()&&!ids.insert(row.id).second;});return result;
}
std::vector<std::pair<std::string,std::string>> DanmakuCatalog::match(std::string_view text) const{
    std::vector<std::pair<std::string,std::string>> matches;std::unordered_set<std::string> used;
        for(std::size_t cursor=0;cursor<text.size();){
            auto start=text.find('[',cursor);if(start==std::string::npos)break;
            auto end=text.find(']',start+1);if(end==std::string::npos)break;
            std::size_t units=0;bool valid=true;
            for(std::size_t i=start+1;i<end;++i){unsigned char byte=text[i];if(byte=='\n'||byte=='\r'){valid=false;break;}if((byte&0xc0)!=0x80)units+=(byte&0xf8)==0xf0?2:1;}
            if(valid&&units>0&&units<=14){
                std::string name(text.substr(start,end-start+1));auto found=emojis_.find(name);
                if(found!=emojis_.end()&&used.insert(name).second)matches.emplace_back(found->first,found->second);
                cursor=end+1;
            }else cursor=start+1;
        }
    return matches;
}

namespace {
std::pair<double,double> mediaSize(WebValue row,const std::string &url={}){
    std::pair<double,double> fallback{};
    for(auto value:{imageField(row,{"origin_url","originUrl"}),imageField(row,{"medium_url","mediumUrl"}),imageField(row,{"display_image","displayImage"}),imageField(row,{"thumb_url","thumbUrl"}),imageField(row,{"crop_url","cropUrl"}),row["cover"],row["poster"],row["video"]["cover"],row}){
        auto width=value["width"].number(),height=value["height"].number();
        if(!std::isfinite(width)||!std::isfinite(height)||width<=0||height<=0)continue;
        if(!url.empty()&&address(value)==url)return {width,height};
        if(!fallback.first)fallback={width,height};
    }
    if(!fallback.first){auto nested=any(row,{"image","image_info","imageInfo"}).decoded();if(nested&&nested.value!=row.value){auto w=nested["width"].number(),h=nested["height"].number();if(std::isfinite(w)&&std::isfinite(h)&&w>0&&h>0)fallback={w,h};}}
    return fallback;
}
std::string commentPoster(WebValue image){
    for(auto value:{imageField(image,{"origin_url","originUrl"}),imageField(image,{"medium_url","mediumUrl"}),imageField(image,{"thumb_url","thumbUrl"}),imageField(image,{"crop_url","cropUrl"}),any(image,{"cover","poster"})}){auto url=address(value);if(!url.empty())return url;}
    auto still=poster(image);if(!still.empty())return still;
    for(auto value:{any(image,{"live_photo","livePhoto","live_photo_info","livePhotoInfo"})["cover"],any(image,{"video_info","videoInfo"})["cover"]}){still=address(value);if(!still.empty())return still;}return {};
}
std::vector<WebValue> mediaRows(std::initializer_list<WebValue> lists){
    for(auto value:lists){value=value.decoded();if(value.kind()!=WebKind::array||!value.size())continue;
        std::vector<WebValue> result;result.reserve(std::min<std::size_t>(value.size(),256));for(std::size_t i=0;i<std::min<std::size_t>(value.size(),256);++i)result.push_back(value.at(i).decoded());return result;
    }return {};
}
void readCommentMedia(WebValue item,Comment &comment,CommentMediaStats &stats){
    auto info=any(item,{"media_info","mediaInfo","comment_media","commentMedia","media"}).decoded(),extra=item["extra"].decoded();
    auto rows=mediaRows({any(item,{"image_list","imageList"}),item["images"],any(item,{"comment_image_list","commentImageList"}),any(info,{"image_list","imageList"}),info["images"],any(extra,{"image_list","imageList"}),extra["images"]});
    if(rows.empty())for(auto row:mediaRows({item["attachments"],info["attachments"],extra["attachments"]}))if(any(row,{"image","image_info","imageInfo"})||declaredLive(row))rows.push_back(row);
    struct Pair {std::string poster,motion;std::pair<double,double> size;};std::vector<Pair> pairs;
    std::unordered_map<std::string,int> keys,posters;
    auto remember=[](auto &map,std::string key,int index){if(key.empty())return;auto [it,inserted]=map.emplace(std::move(key),index);if(!inserted)it->second=-1;};
    bool live=declaredLive(item)||declaredLive(info);
    for(std::size_t i=0;i<rows.size();++i){auto row=rows[i],nested=any(row,{"image","image_info","imageInfo"}).decoded();
        auto still=commentPoster(row),clip=imageMotion(row);if(clip.empty())clip=imageMotion(nested);
        pairs.push_back({still,clip,mediaSize(row,still)});remember(keys,imageKey(row),i);remember(posters,pathKey(still),i);live|=declaredLive(row)||declaredLive(nested);
    }
    stats.images+=rows.size();std::unordered_set<std::string> used;for(const auto &pair:pairs)if(!pair.motion.empty())used.insert(pair.motion);
    for(auto source:{item,info,extra})for(auto names:{std::initializer_list<std::string_view>{"live_photo_list","livePhotoList","live_photos","livePhotos"},{"live_image_list","liveImageList"},{"video_list","videoList"},{"live_photo","livePhoto","live_photo_info","livePhotoInfo"}}){
        const bool isLive=*names.begin()!="video_list";auto list=any(source,names).decoded();
        const auto count=list.kind()==WebKind::array?std::min<std::size_t>(list.size(),256):list.kind()==WebKind::object?1:0;
        (isLive?stats.liveRows:stats.clipRows)+=count;
        for(std::size_t j=0;j<count;++j){auto row=(list.kind()==WebKind::array?list.at(j):list).decoded();auto nested=any(row,{"image","image_info","imageInfo"}).decoded();
            live|=isLive||declaredLive(row);auto clip=imageMotion(row);if(clip.empty())clip=imageMotion(nested);if(clip.empty())clip=motion(row);
            std::string still;for(auto value:{row["cover"],row["video"]["cover"],any(row,{"origin_cover","originCover"}),any(row["video"],{"origin_cover","originCover"}),imageField(row,{"display_image","displayImage","image","origin_url","originUrl"}),any(row,{"poster","still_image","stillImage"})}){still=address(value);if(!still.empty())break;}
            if(clip.empty()){if(isLive&&!still.empty()&&std::none_of(pairs.begin(),pairs.end(),[&](const auto &p){return p.poster==still;}))pairs.push_back({still,{},mediaSize(row,still)});continue;}
            if(used.contains(clip))continue;int index=-1;
            auto keyed=keys.find(imageKey(row));if(keyed!=keys.end()&&keyed->second>=0)index=keyed->second;
            auto position=any(row,{"image_index","imageIndex"});double value=position.number();if(index<0&&position&&value>=0&&std::floor(value)==value&&value<rows.size())index=value;
            auto matching=posters.find(pathKey(still));if(index<0&&matching!=posters.end()&&matching->second>=0)index=matching->second;
            if(index<0&&count==1&&rows.size()==1&&(isLive||declaredLive(rows.front())))index=0;
            if(index>=0){auto &pair=pairs[index];if(pair.motion.empty())pair.motion=clip;if(pair.poster.empty())pair.poster=still;if(!pair.size.first)pair.size=mediaSize(row,still);}
            else pairs.push_back({still,clip,mediaSize(row,still)});
            used.insert(clip);
        }
    }
    bool matched=false;for(auto &pair:pairs){if(pair.poster.empty()&&pair.motion.empty())continue;comment.images.push_back(pair.poster.empty()?pair.motion:pair.poster);comment.imageMotions.push_back(pair.motion);comment.imageSizes.push_back(pair.size);if(!pair.motion.empty()){++stats.matched;matched=true;}}
    if(live||matched)++stats.declared;
}
bool safeField(std::string_view key){
    if(key.empty()||key.size()>32)return false;
    for(std::size_t i=0;i<key.size();++i){unsigned char c=key[i];if(!((c>='a'&&c<='z')||(c>='A'&&c<='Z')||c=='_'||(i&&c>='0'&&c<='9')))return false;}
    std::string lower(key);std::transform(lower.begin(),lower.end(),lower.begin(),[](unsigned char c){return c>='A'&&c<='Z'?c+32:c;});
    return lower.find("token")==std::string::npos&&lower.find("cookie")==std::string::npos&&lower.find("session")==std::string::npos&&lower.find("sign")==std::string::npos;
}
}
WebCommentPage readWebComments(WebValue data,const DanmakuCatalog &catalog,std::int64_t expected){
    WebCommentPage page;std::vector<WebValue> envelopes;
    for(auto value:{data,data["data"],data["result"],data["data"]["result"],data["data"]["data"]}){value=value.decoded();if(value.kind()==WebKind::object||value.kind()==WebKind::array)envelopes.push_back(value);}
    WebValue list,payload;bool single=false;
    for(auto envelope:envelopes){
        std::string schema;for(const auto &key:envelope.reader->keys(envelope.value,160)){if(!safeField(key))continue;if(!schema.empty())schema+=',';schema+=key;if(std::count(schema.begin(),schema.end(),',')>=15)break;}
        if(!schema.empty()){if(!page.schema.empty())page.schema+='|';page.schema+=schema;}
        if(list||single)continue;
        if(envelope.kind()==WebKind::array&&envelope.size()){bool comments=false;for(std::size_t i=0;i<std::min<std::size_t>(envelope.size(),32);++i)comments|=bool(envelope.at(i)["cid"])||bool(envelope.at(i)["cid_str"]);if(comments){list=envelope;payload=data;continue;}}
        for(auto key:{"comments","comment_list","commentList","reply_list","replyList","replies"}){
            auto value=envelope[key].decoded();if(value.kind()==WebKind::array){list=value;payload=envelope;break;}
            if(value.kind()!=WebKind::object)continue;
            if(value["cid"]||value["cid_str"]){list=value;payload=envelope;single=true;break;}
            for(auto nested:{"comments","comment_list","commentList","items","list","data","rows"})if(value[nested].decoded().kind()==WebKind::array){list=value[nested].decoded();payload=value;break;}
            if(list)break;
        }
    }
    if(!payload)payload=data["data"]?data["data"]:data;
    auto total=data["total"];if(!total)total=any(payload,{"total","comment_count"});
    page.total=total?count(total):std::max<std::int64_t>(0,expected);page.status=count(data["status_code"]?data["status_code"]:payload["status_code"]);
    auto more=data["has_more"];if(!more)more=any(payload,{"has_more","hasMore"});page.more=more.number()!=0;
    auto cursor=data["cursor"];if(!cursor)cursor=any(payload,{"cursor","next_cursor","nextCursor"});if(cursor)page.cursor=cursor.text();
    const bool explicitlyEmpty=total&&total.number()==0;
    if((!list&&!single&&!explicitlyEmpty)||(!list.size()&&!single&&expected>0&&!total)){
        page.stage="missing_rows";page.error="平台未返回评论列表";auto raw=data["comments"];if(!raw)raw=data["data"]["comments"];page.rowsType=raw.kind()==WebKind::array?"array":raw?"object":"null_or_absent";if(!total)page.total=-1;return page;
    }
    const auto rows=single?1:std::min<std::size_t>(list.size(),5000);page.media.rows=rows;std::unordered_set<std::string> seen,fields;
    for(std::size_t index=0;index<rows;++index){auto row=single?list:list.at(index);if(row.kind()!=WebKind::object)continue;Comment comment;
        comment.id=stableID(any(row,{"cid","cid_str","comment_id"}));if(comment.id.empty()||!seen.insert(comment.id).second)continue;
        comment.text=row["text"].text();auto user=row["user"],sticker=row["sticker"];
        comment.author=user["nickname"].text();if(comment.author.empty())comment.author="抖音用户";
        comment.authorID=any(user,{"sec_uid","sec_user_id"}).text();
        comment.authorUID=accountUID(user);
        comment.avatar=address(user["avatar_thumb"]);
        comment.replyToID=stableID(row["reply_to_reply_id"]);if(comment.replyToID=="0")comment.replyToID.clear();
        const auto extras=any(row,{"text_extra","textExtra"}).decoded();
        for(std::size_t i=0;i<std::min<std::size_t>(extras.size(),64)&&extras.kind()==WebKind::array;++i){
            const auto extra=extras.at(i);
            auto sec=firstText({extra["sec_uid"],extra["sec_user_id"]});
            auto uid=accountUID(extra);
            const auto start=extra["start"].number(),end=extra["end"].number();
            if((sec.empty()&&uid.empty())||!std::isfinite(start)||!std::isfinite(end)||start<0||end<=start||end>comment.text.size())continue;
            comment.mentions.push_back({static_cast<std::size_t>(start),static_cast<std::size_t>(end),std::move(sec),std::move(uid)});
        }
        comment.liked=row["user_digged"].number()!=0;comment.likes=count(row["digg_count"]);comment.replies=count(row["reply_comment_total"]);comment.timestamp=count(row["create_time"]);comment.location=row["ip_label"].text();
        auto preview=any(row,{"reply_comment","reply_comments","replyComment"}).decoded();
        for(std::size_t i=0;i<std::min<std::size_t>(preview.size(),12)&&preview.kind()==WebKind::array;++i){
            auto replier=preview.at(i)["user"];
            auto sec=any(replier,{"sec_uid","sec_user_id"}).text(),uid=accountUID(replier);
            if(!sec.empty()||!uid.empty())comment.replyPreviewAuthors.emplace_back(std::move(sec),std::move(uid));
        }
        comment.sticker=address(sticker["animate_url"]);if(comment.sticker.empty())comment.sticker=address(sticker["static_url"]);comment.stickerSize=mediaSize(sticker);
        readCommentMedia(row,comment,page.media);std::unordered_set<std::string> names;
        for(auto emoji:mediaRows({any(row,{"emoji_list","emojiList"})})){auto name=firstText({emoji["display_name"],emoji["emoji_name"]});auto url=address(emoji["emoji_url"]);if(url.empty())url=address(emoji["url"]);if(!name.empty()&&!url.empty()&&names.insert(name).second)comment.emoticons.emplace_back(std::move(name),std::move(url));}
        for(auto pair:catalog.match(comment.text))if(names.insert(pair.first).second)comment.emoticons.push_back(std::move(pair));
        for(const auto &key:row.reader->keys(row.value,160))if(fields.size()<16&&safeField(key)&&(key.find("image")!=std::string::npos||key.find("video")!=std::string::npos||key.find("media")!=std::string::npos||key.find("live")!=std::string::npos||key.find("sticker")!=std::string::npos||key=="extra")){if(fields.insert(key).second){if(!page.media.fields.empty())page.media.fields+=',';page.media.fields+=key;}}
        page.items.push_back(std::move(comment));
    }
    if(rows&&!page.items.size()){page.stage="unreadable_rows";page.error="平台返回的评论暂无法识别";}
    return page;
}
bool retryCommentRead(std::string_view operation,std::string_view stage,unsigned attempt,bool verification,bool expired) noexcept{
    return operation=="comments"&&attempt==1&&!verification&&!expired&&(stage=="missing_rows"||stage=="unreadable_rows"||stage=="request");
}
WebCommentPage mergeWebCommentPages(std::vector<WebCommentPage> pages){
    WebCommentPage result;std::unordered_map<std::string,std::size_t> positions;
    for(auto &page:pages){
        if(!page.error.empty()){if(result.items.empty())return std::move(page);break;}
        result.cursor=std::move(page.cursor);result.more=page.more;result.total=page.total;result.status=page.status;result.schema=std::move(page.schema);
        auto &a=result.media;const auto &b=page.media;a.rows+=b.rows;a.images+=b.images;a.clipRows+=b.clipRows;a.liveRows+=b.liveRows;a.declared+=b.declared;a.matched+=b.matched;a.unmatched+=b.unmatched;a.parseErrors+=b.parseErrors;if(a.fields.empty())a.fields=b.fields;
        for(auto &comment:page.items){auto [found,inserted]=positions.emplace(comment.id,result.items.size());if(inserted)result.items.push_back(std::move(comment));else if(std::any_of(comment.imageMotions.begin(),comment.imageMotions.end(),[](const auto &url){return !url.empty();}))result.items[found->second]=std::move(comment);}
    }return result;
}
WebCommentPage readWebCommentBatches(WebValue batches,const DanmakuCatalog &catalog){
    std::vector<WebCommentPage> pages;std::unordered_set<std::string> seen;std::string cursor="0";
    while(pages.size()<8&&seen.insert(cursor).second){auto raw=batches[cursor];if(!raw)break;auto page=readWebComments(raw,catalog);bool stop=!page.error.empty()||!page.more;cursor=page.cursor;pages.push_back(std::move(page));if(stop)break;}
    return mergeWebCommentPages(std::move(pages));
}

}
