/* MIT DouDuo website adapter: read operations plus explicit like/collection changes. */
(function bundle() {
  if (window.DouGlass && window.DouGlass.version === 3) return;
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
  const id = value => value == null || typeof value === 'number' && !Number.isSafeInteger(value) ? '' : String(value);
  const parse = text => {
    try { return JSON.parse(String(text).replace(/("(?:aweme_id|awemeId|cid|parent_id|item_id|extract_item_id|id|uid|mid|music_id|user_id|reply_id|reply_to_reply_id|danmaku_id)"\s*:\s*)(-?\d{16,})(?=\s*[,}])/g,'$1"$2"')); }
    catch (_) { return null; }
  };
  const first = value => {
    const raw = typeof value === 'string' ? value : value && ((value.url_list || [])[0] || value.url || value.uri);
    if (typeof raw !== 'string') return '';
    return raw.startsWith('//') ? 'https:' + raw : /^https?:\/\//.test(raw) ? raw : '';
  };
  const base = { device_platform:'webapp',aid:'6383',channel:'channel_pc_web',pc_client_type:'1',pc_libra_divert:'Mac',version_code:'170400',version_name:'17.4.0',update_version_code:'170400',support_h265:'0',support_dash:'0',cookie_enabled:'true',screen_width:'1440',screen_height:'900',browser_language:'zh-CN',browser_platform:'MacIntel',browser_name:'Safari',browser_version:'26.0',browser_online:'true',engine_name:'WebKit',engine_version:'605.1.15',os_name:'Mac OS',os_version:'10.15.7',cpu_core_num:'8',device_memory:'8',platform:'PC',downlink:'10',effective_type:'4g',round_trip_time:'50' };
  const hooked = () => {
    try { return typeof window.byted_acrawler !== 'undefined' && !/native code/.test(XMLHttpRequest.prototype.send.toString()) && !/native code/.test(window.fetch.toString()); }
    catch (_) { return false; }
  };
  const readHooked=()=>{try{return typeof window.byted_acrawler!=='undefined'&&!/native code/.test(XMLHttpRequest.prototype.send.toString());}catch(_){return false;}};
  // One background wait, rather than an eight-second wait for every read operation.
  const initialization = (async () => {
    const deadline = Date.now()+8000;
    while (!readHooked() && Date.now()<deadline) await delay(150);
    // Keep the official page DOM and its security/session lifecycle intact.
    if(readHooked()) await delay(400);
    return readHooked();
  })();
  async function writeReady() {
    if(hooked()) return;
    await initialization;
    const until=Date.now()+2500;
    while(!hooked() && Date.now()<until) await delay(150);
    if(!hooked()) throw new Error('账号签名页尚未就绪，请稍后再试或打开登录网页完成验证');
  }
  async function request(method,path,params,body,options={}) {
    await initialization;
    const values=Object.assign({},base,params);
    if(options.postList) delete values.os_name;
    const response=await new Promise(resolve => {
      const xhr=new XMLHttpRequest();let finished=false,timer;
      const finish=result=>{if(!finished){finished=true;clearTimeout(timer);resolve(result);}};
      const timeout=options.timeout||12000;
      timer=setTimeout(()=>{finish({status:-1,body:'',headers:''});try{xhr.abort();}catch(_){}},timeout+(options.timeout?500:2000));
      xhr.open(method,path+'?'+new URLSearchParams(values).toString());xhr.withCredentials=true;xhr.timeout=timeout;
      xhr.setRequestHeader('Accept','application/json, text/plain, */*');
      for(const [name,value] of Object.entries(options.headers||{}))xhr.setRequestHeader(name,value);
      if(method==='POST') xhr.setRequestHeader('Content-Type','application/x-www-form-urlencoded; charset=UTF-8');
      xhr.onload=()=>finish({status:xhr.status,body:xhr.responseText,headers:xhr.getAllResponseHeaders()});
      xhr.onerror=xhr.ontimeout=()=>finish({status:-1,body:'',headers:''});
      xhr.send(body==null?null:body);
    });
    const data=parse(response.body);
    if(data && Number(data.status_code)===8) {const error=new Error('登录已失效，请重新登录');error.authenticationExpired=true;throw error;}
    const accepted=data && response.status>=200 && response.status<300 && (options.strict?data.status_code===0:data.status_code==null||Number(data.status_code)===0);
    const actualContent=data&&((Array.isArray(data.aweme_list)&&data.aweme_list.length)||commentList(data)?.list.length||data.user||data.user_info||(Array.isArray(data.data)&&data.data.length));
    if(accepted&&(!(data.verify_info||data.verify_data||data.captcha)||actualContent)) return data;
    const activeChallenge=/安全验证|人机验证|captcha/i.test(document.title)||[...document.querySelectorAll('iframe[src*=verify],iframe[src*=captcha],[class*=captcha_verify]')].some(element=>{const rect=element.getBoundingClientRect();return rect.width>20&&rect.height>20&&getComputedStyle(element).visibility!=='hidden';});
    if(activeChallenge||data && (data.verify_info||data.verify_data||data.captcha)|| /x-tt-verify-passport-decision|bdturing|x-vc-bdturing/i.test(response.headers||'')) {const error=new Error('平台要求安全验证，正在打开官方验证页面');error.verificationRequired=true;throw error;}
    if(options.strict && (!data||data.status_code==null)) throw new Error('操作结果未确认，请刷新核对，避免连续重试');
    throw new Error(response.status===-1?'连接超时，请稍后刷新':data&&(data.status_msg||data.message||data.status_message)||'平台暂未返回内容，请完成网页验证或稍后重试');
  }
  const get=(path,params,options)=>request('GET',path,params||{},null,options);
  const post=(path,params,body,options)=>request('POST',path,params||{},body==null?'':body,options);
  let emojiCatalog={},emojiLoading;
  const ipCache=new Map();let selfUID='';
  const ipFrom=value=>{
    value=value||{};const raw=value.ip_location||value.ip_label||'',object=raw&&typeof raw==='object'?raw:{};
    const clean=text=>typeof text==='string'&&!/^\d+$/.test(text)?text.replace(/^IP属地[:：\s]*/,'').trim():'';
    const province=clean(object.province_name||object.province||value.ip_province),city=clean(object.city_name||object.city||value.ip_city);
    const text=clean(raw);const parts=province||city?[province,city]:[text];if(text&&city&&!province)parts.unshift(text);
    return [...new Set(parts.filter(Boolean))].join('·').replace(/\s*[|/，,、·]\s*/g,'·').replace(/([\u4e00-\u9fff])\s+(?=[\u4e00-\u9fff])/g,'$1·').replace(/^(.+?(?:省|自治区|特别行政区))(.+(?:市|州|地区))$/,'$1·$2');
  };
  const loadEmojis=()=>emojiLoading||(emojiLoading=get('/aweme/v1/web/emoji/list/',{}).then(data=>{for(const value of data.emoji_list||[]){const url=first(value.emoji_url);if(value.display_name&&url)emojiCatalog[value.display_name]=url;}}).catch(()=>{}));
  const user=value=>{
    value=value||{};
    const uid=id(value.uid||value.id_str||value.id);
    const followers=value.follower_count??value.mplatform_followers_count,workCount=value.aweme_count;
    return {uid,sec:value.sec_uid||value.sec_user_id||'',nickname:value.nickname||'',avatar:first(value.avatar_larger)||first(value.avatar_medium)||first(value.avatar_thumb),signature:value.signature||'',followers:followers??null,followersKnown:followers!=null,following:Number(value.following_count||0),works:workCount??null,worksKnown:workCount!=null,likes:Number(value.total_favorited||0),followStatus:Number(value.follow_status||0),followStatusKnown:value.follow_status!=null,blocked:!!(value.is_block||Number(value.block_status)===1),isMe:!!value.is_me||!!(selfUID&&uid===selfUID),location:ipFrom(value)};
  };
  const musicIdentifier=(value)=>id(value?.id_str)||id(value?.music_id_str)||id(value?.id)||id(value?.music_id)||id(value?.mid);
  const music=value=>{
    value=value||{};
    const extra=typeof value.extra==='string'?parse(value.extra):value.extra;
    const urls=[...new Set([value.play_url,value.play_url_2,value.play_url_3].flatMap(address=>
      Array.isArray(address?.url_list)?address.url_list:first(address)?[first(address)]:[]))].slice(0,6);
    return {id:musicIdentifier(value),title:value.title||'原声',author:value.author||value.owner_nickname||'',cover:first(value.cover_large)||first(value.cover_medium)||first(value.cover_thumb),url:urls[0]||'',urls,shareURL:first(value.share_info?.share_url),sourceWorkID:id(extra?.extract_item_id),duration:Number(value.duration||0)};
  };
  const mediaAddress=(value,depth=0)=>{
    if(depth>4||!value)return '';
    if(typeof value==='string')return first(value);
    if(Array.isArray(value)){
      for(const entry of value.slice(0,12)){const url=mediaAddress(entry,depth+1);if(url)return url;}
      return '';
    }
    return mediaAddress(value.url_list??value.urlList??value.urls,depth+1)||
      mediaAddress(value.src,depth+1)||mediaAddress(value.url,depth+1)||mediaAddress(value.uri,depth+1);
  };
  const mediaObject=value=>typeof value==='string'&&value.length<=65536&&/^\s*[\[{]/.test(value)?parse(value):value;
  const motionAddress=(source,depth=0)=>{
    if(depth>4)return '';
    source=mediaObject(source);
    if(!source)return '';
    if(Array.isArray(source))return source.slice(0,12).map(item=>motionAddress(item,depth+1)).find(Boolean)||'';
    const direct=mediaAddress(source.play_addr??source.playAddr)||mediaAddress(source.play_url??source.playUrl)||
      mediaAddress(source.play_addr_h264??source.playAddrH264)||mediaAddress(source.download_addr??source.downloadAddr)||
      mediaAddress(source.video_url??source.videoUrl)||mediaAddress(source.live_photo_url??source.livePhotoUrl);
    if(direct)return direct;
    for(const child of [source.video,source.video_info??source.videoInfo,source.live_photo_info??source.livePhotoInfo,
      source.live_photo??source.livePhoto,source.live_image??source.liveImage,source.motion,source.playback]){
      const url=motionAddress(child,depth+1);if(url)return url;
    }
    const variants=source.bit_rate??source.bitRate;
    for(const rate of Array.isArray(variants)?variants:[]){
      const url=mediaAddress(rate?.play_addr??rate?.playAddr);if(url)return url;
    }
    return mediaAddress(source);
  };
  const imageMotion=image=>{
    const sources=[image.video,image.live_photo,image.livePhoto,image.live_photo_info,image.livePhotoInfo,
      image.live_image,image.liveImage,image.live_image_info,image.liveImageInfo,image.video_info,image.videoInfo,
      image.motion,image.motion_video,image.motionVideo,image.live_photo_video,image.livePhotoVideo];
    for(const source of sources){
      const url=motionAddress(source);if(url)return url;
    }
    return mediaAddress(image.video_url??image.videoUrl)||mediaAddress(image.live_photo_url??image.livePhotoUrl)||
      mediaAddress(image.live_photo_video_url??image.livePhotoVideoUrl);
  };
  const workImagePoster=image=>mediaAddress(image.display_image??image.displayImage)||mediaAddress(image)||
    mediaAddress(image.origin_url??image.originUrl)||mediaAddress(image.video?.cover)||
    mediaAddress(image.video?.origin_cover??image.video?.originCover);
  const imageDimensions=(image,poster='')=>{
    const candidates=[image?.origin_url??image?.originUrl,image?.medium_url??image?.mediumUrl,
      image?.display_image??image?.displayImage,image?.thumb_url??image?.thumbUrl,image?.crop_url??image?.cropUrl,
      image?.cover,image?.poster,image?.video?.cover,image];
    const valid=value=>Number.isFinite(Number(value?.width))&&Number(value.width)>0&&
      Number.isFinite(Number(value?.height))&&Number(value.height)>0;
    const candidate=candidates.find(value=>valid(value)&&mediaAddress(value)===poster)||candidates.find(valid);
    return candidate?[Number(candidate.width),Number(candidate.height)]:[0,0];
  };
  const listOrEmpty=value=>Array.isArray(value)?value:[];
  const firstMediaList=(...values)=>values.map(mediaObject).find(value=>Array.isArray(value)&&value.length)||[];
  const declaredLive=image=>{
    const flags=[image?.is_live_photo,image?.isLivePhoto,image?.is_live_image,image?.isLiveImage];
    if(flags.some(flag=>flag===true||flag===1||flag==='1'))return true;
    const type=image?.media_type??image?.mediaType??image?.image_type??image?.imageType??image?.type;
    return typeof type==='string'&&/^live[_ -]?(?:photo|image)$/i.test(type);
  };
  const unpackImage=row=>{
    const raw=mediaObject(row);
    const nested=mediaObject(raw?.image??raw?.image_info??raw?.imageInfo);
    return nested&&typeof nested==='object'?Object.assign({},nested,raw):raw;
  };
  const mediaLists=source=>[
    [source?.live_photo_list??source?.livePhotoList??source?.live_photos??source?.livePhotos,true],
    [source?.live_image_list??source?.liveImageList,true],
    [source?.video_list??source?.videoList,false],
      [source?.live_photo??source?.livePhoto??source?.live_photo_info??source?.livePhotoInfo,true]
  ];
  const pairedMedia=(rawImages,sources,posterFor,allowStandalone)=>{
    const rows=rawImages.map(unpackImage);
    const pairs=rows.map(row=>{
      const poster=row?posterFor(row):'';
      return {poster,motion:row?imageMotion(row):'',size:imageDimensions(row,poster)};
    });
    const imageKey=row=>id(row?.image_id??row?.imageId??row?.image_uri??row?.imageUri??row?.origin_url?.uri??row?.originUrl?.uri??row?.uri);
    const posterKey=poster=>{try{return new URL(poster).pathname;}catch(_){return '';}};
    const imageIndexes=new Map();
    const posterIndexes=new Map();
    rows.forEach((row,index)=>{
      const key=imageKey(row);if(key)imageIndexes.set(key,imageIndexes.has(key)?-1:index);
      const poster=posterKey(pairs[index].poster);if(poster)posterIndexes.set(poster,posterIndexes.has(poster)?-1:index);
    });
    const used=new Set(pairs.map(pair=>pair.motion).filter(Boolean));
    let clipRows=0,liveRows=0,unmatched=0,hasLivePhoto=rows.some(declaredLive);
    for(const [rawList,live] of sources){
      const list=mediaObject(rawList);
      const entries=Array.isArray(list)?list:list&&typeof list==='object'?[list]:[];
      if(live)liveRows+=entries.length;else clipRows+=entries.length;
      for(const entry of entries){
        const clip=unpackImage(entry);
        if(!clip)continue;
        hasLivePhoto||=live||declaredLive(clip);
        const motion=imageMotion(clip)||motionAddress(clip);
        const poster=mediaAddress(clip.cover??clip.video?.cover)||
          mediaAddress(clip.origin_cover??clip.originCover??clip.video?.origin_cover)||
          mediaAddress(clip.display_image??clip.displayImage??clip.image??clip.origin_url??clip.originUrl)||
          (live?mediaAddress(clip.poster??clip.still_image??clip.stillImage):'');
        if(!motion&&live&&poster){if(allowStandalone&&!pairs.some(pair=>pair.poster===poster))pairs.push({poster,motion:'',size:imageDimensions(clip,poster)});continue;}
        if(!motion||used.has(motion))continue;
        const key=imageKey(clip);
        const byKey=key?imageIndexes.get(key):undefined;
        const rawIndex=clip.image_index??clip.imageIndex;
        const explicitIndex=rawIndex!=null&&Number.isInteger(Number(rawIndex))&&Number(rawIndex)>=0&&Number(rawIndex)<rows.length?Number(rawIndex):undefined;
        const byPoster=posterIndexes.get(posterKey(poster));
        const index=(byKey>=0?byKey:undefined)??explicitIndex??(byPoster>=0?byPoster:undefined)??
          (entries.length===1&&rows.length===1&&(live||declaredLive(rows[0]))?0:-1);
        const pair=index>=0?pairs[index]:undefined;
        if(pair){
          if(!pair.motion)pair.motion=motion;if(!pair.poster)pair.poster=poster;
          if(!pair.size?.[0])pair.size=imageDimensions(clip,poster);
        }
        else if(allowStandalone&&(live||poster||!rows.length))pairs.push({poster,motion,size:imageDimensions(clip,poster)});
        else {unmatched++;continue;}
        used.add(motion);
      }
    }
    const images=[],imageMotions=[],imageSizes=[];
    for(const {poster,motion,size} of pairs){
      if(!poster&&!motion)continue;
      if(!poster&&!allowStandalone)continue;
      images.push(poster||motion);imageMotions.push(motion);imageSizes.push(size||[0,0]);
    }
    return {images,imageMotions,imageSizes,hasLivePhoto:hasLivePhoto||imageMotions.some(Boolean),
      imageSlotCount:rawImages.length,clipRows,liveRows,unmatched};
  };
  const galleryMedia=item=>{
    const info=mediaObject(item.image_post_info??item.imagePostInfo);
    const sources=[...mediaLists(item),...mediaLists(info)];
    const lists=[firstMediaList(item.images,item.image_list??item.imageList),
      firstMediaList(info?.images,info?.image_list??info?.imageList)].filter(rows=>rows.length);
    const versions=lists.map(rows=>pairedMedia(rows,sources,workImagePoster,false));
    const count=value=>value.imageMotions.filter(Boolean).length;
    const first=versions[0]||pairedMedia([],sources,workImagePoster,false);
    const second=versions[1];
    const result=second&&second.images.length>=first.images.length&&count(second)>count(first)?second:first;
    return {...result,hasLivePhoto:result.hasLivePhoto||!!second?.hasLivePhoto||first.hasLivePhoto||declaredLive(item)||declaredLive(info)};
  };
  const notePageGallery=(html,identifier)=>{
    const chunks=[];
    const pushes=/self\.__pace_f\.push\(\[\s*1\s*,\s*("(?:[^"\\]|\\[\s\S])*")\s*\]\)/g;
    for(const match of html.matchAll(pushes)){
      const chunk=parse(match[1]);
      if(typeof chunk==='string')chunks.push(chunk);
    }
    let best=null,most=-1,visited=0;
    const scan=(value,depth=0)=>{
      if(!value||typeof value!=='object'||depth>20||++visited>25000)return;
      if(String(value.awemeId??value.aweme_id??'')===identifier){
        const gallery=galleryMedia(value);
        const count=gallery.imageMotions.filter(Boolean).length;
        if(gallery.images.length&&count>most){best=gallery;most=count;}
      }
      for(const child of Object.values(value))scan(child,depth+1);
    };
    for(const line of chunks.join('').split('\n')){
      const start=line.indexOf(':');
      if(start>=0&&line.includes(identifier))scan(parse(line.slice(start+1)));
    }
    return best;
  };
  const work=item=>{
    const isAd=!!(item.is_ads||item.is_ad||(item.raw_ad_data&&Object.keys(item.raw_ad_data).length));
    if(item.cell_room){let room=item.cell_room.rawdata;try{if(typeof room==='string')room=JSON.parse(room);}catch(_){room=null;}room=room||{};const owner=room.owner||{},stream=room.stream_url||{},hls=stream.hls_pull_url_map||{};const play=hls.FULL_HD1||hls.HD1||hls.SD1||stream.hls_pull_url||Object.values(hls)[0]||'';return {id:'live_'+String(room.id_str||room.id||item.aweme_id||''),caption:room.title||item.desc||'直播中',author:owner.nickname||'主播',authorID:owner.sec_uid||'',authorUID:id(owner.id_str||owner.id),avatar:first(owner.avatar_thumb),cover:first(room.cover),play,alternate:'',images:[],duration:0,comments:0,likes:0,collects:0,isLive:true,isAd};}
    const video=item.video||{},stats=item.statistics||{},author=item.author||{},sound=item.music||item.image_post_info?.music||{};
    const {images,imageMotions,hasLivePhoto}=galleryMedia(item);
    const addresses=value=>Array.isArray(value?.url_list)&&value.url_list.length?value.url_list:first(value)?[first(value)]:[];
    const musicSources=[...new Set([sound.play_url,sound.play_url_2,sound.play_url_3,
      item.image_post_info?.music?.play_url].flatMap(addresses))].slice(0,6);
    const candidates=(Array.isArray(video.bit_rate)?video.bit_rate:[]).filter(rate=>rate&&(!rate.format||rate.format==='mp4')&&addresses(rate.play_addr).length).slice(0,32).map(rate=>({
      urls:addresses(rate.play_addr).slice(0,12),
      shortSide:Math.min(Number(rate.play_addr?.width||video.width||0),Number(rate.play_addr?.height||video.height||0)),
      bitrate:Number(rate.bit_rate||0),fps:Number(rate.FPS||rate.fps||rate.play_addr?.fps||0),avc:!rate.is_h265&&!/h265|hevc/i.test(rate.gear_name||'')
    }));
    const mediaSources={urls:addresses(video.play_addr).slice(0,12),candidates};
    const rawIP=ipFrom(author)||ipFrom(item);
    // Human-readable work publication fields are not proof of a person's precise IP city.
    const ip=rawIP.replace(/^IP属地[:：\s]*/,'');
    const regionCode=String(item.city||'');
    const regionCountry=String(item.region||'').toUpperCase();
    const mappedCity=['','CN','HK','MO','TW'].includes(regionCountry)&&(window.DGPublicationRegions||{})[regionCode]||'';
    const city=typeof item.city_name==='string'?item.city_name:typeof item.city==='string'&&!/^\d+$/.test(item.city)?item.city:mappedCity;
    return {id:id(item.aweme_id??item.awemeId),contentKey:typeof video.play_addr?.uri==='string'&&!/^(?:https?:)?\//i.test(video.play_addr.uri)?video.play_addr.uri:'',caption:item.desc||'',author:author.nickname||'抖音用户',authorID:author.sec_uid||'',authorUID:id(author.uid),authorFollowStatus:author.follow_status??0,authorFollowStatusKnown:author.follow_status!=null,avatar:first(author.avatar_thumb),cover:(item.__ownList?first(video.cover)||first(video.origin_cover):first(video.origin_cover)||first(video.cover))||images[0]||'',mediaSources,pinned:item.is_top===true||Number(item.is_top)===1||item.is_pinned===true,images,imageMotions,hasLivePhoto,music:musicSources[0]||'',musicSources,musicID:musicIdentifier(sound)||id(item.music_id_str)||id(item.music_id),musicTitle:sound.title||'原声',musicShareURL:first(sound.share_info?.share_url),musicAuthor:sound.author||sound.owner_nickname||'',musicCover:first(sound.cover_large)||first(sound.cover_medium)||first(sound.cover_thumb),musicCollected:!!(sound.is_collected||sound.collect_stat===1),duration:Number(video.duration||0)/1000,publishedAt:Number(item.create_time||0),comments:Number(stats.comment_count||0),likes:Number(stats.digg_count||0),collects:Number(stats.collect_count||0),liked:Number(item.user_digged)===1,likedKnown:item.user_digged!=null,collected:!!(item.is_collect||item.is_collected||item.collect_stat===1),isAd,isLive:item.aweme_type===101,location:ip||city,locationKind:ip?'IP属地':city?'发布地':''};
  };
  const commentEnvelopes=data=>[data,data?.data,data?.result,data?.data?.result,data?.data?.data]
    .map(mediaObject).filter(value=>value&&typeof value==='object');
  const commentList=data=>{
    for(const envelope of commentEnvelopes(data)){
      if(Array.isArray(envelope)&&envelope.length&&envelope.some(row=>row?.cid!=null||row?.cid_str!=null))return {list:envelope,payload:data};
      for(const key of ['comments','comment_list','commentList','reply_list','replyList','replies']){
        const value=mediaObject(envelope[key]);
        if(Array.isArray(value))return {list:value,payload:envelope};
        if(value&&typeof value==='object'){
          if(value.cid!=null||value.cid_str!=null)return {list:[value],payload:envelope};
          for(const nested of ['comments','comment_list','commentList','items','list','data','rows']){
            const list=mediaObject(value[nested]);
            if(Array.isArray(list))return {list,payload:value};
          }
        }
      }
    }
    return null;
  };
  const works=list=>(Array.isArray(list)?list:[]).filter(Boolean).map(item=>work(item.aweme_info||item.aweme||item)).filter(item=>item.id&&(item.play||item.images.length||item.mediaSources?.urls.length||item.mediaSources?.candidates.length));
  const musicWorks=(list,identifier,scoped=false)=>works(list).flatMap(item=>{
    if(item.musicID)return item.musicID===identifier?[item]:[];
    return scoped&&identifier?[Object.assign(item,{musicID:identifier})]:[];
  });
  const musicPage=(data,identifier)=>{
    const payload=data.data&&typeof data.data==='object'&&!Array.isArray(data.data)?data.data:data;
    const list=[payload.aweme_list,data.aweme_list,payload.awemeList,data.awemeList,Array.isArray(data.data)?data.data:null].find(Array.isArray);
    if(!list)throw new Error('原声作品接口未返回作品列表');
    return {items:musicWorks(list,String(identifier),true),cursor:id(payload.cursor??payload.max_cursor??data.cursor??data.max_cursor??0),more:!!Number(payload.has_more??data.has_more??0)};
  };
  const page=(data,list,cursor,more)=>({items:works(list),cursor:id(cursor==null?data.cursor||data.max_cursor||0:cursor),more:more==null?!!data.has_more:!!more});
  const users=list=>(Array.isArray(list)?list:[]).filter(Boolean).map(entry=>user(entry.user_info||entry.user||entry)).filter(value=>value.sec);
  window.DouGlass={version:3,normalizeWorks:works,normalizeMusicWorks:musicWorks,normalizeUsers:users,viewerUID:()=>selfUID,
    async request(operation,params={}){
    const operationStarted=Date.now();
    const cursor=String(params.cursor||'0');
    try {
      if(operation==='normalizeMusicResponse'){
        const data=parse(params.json);if(!data||Number(data.status_code??-1)!==0)throw new Error(data?.status_msg||data?.message||'原声移动接口未返回有效内容');
        if(params.detail){const result=music(data.music_info||data.music||data.data?.music_info||{});if(result.id!==String(params.id))throw new Error('官网返回的原声标识与当前作品不一致');return result;}
        const result=musicPage(data,String(params.id));
        result.items=result.items.map(item=>Object.assign(item,{mobileBrief:true,needsDetail:!item.authorID||!item.avatar,author:item.authorID?item.author:'作者资料加载中'}));
        return Object.assign(result,{lookup:'mobile'});
      }
      if(operation==='feed'){
        const data=await get('/aweme/v1/web/tab/feed/',{count:'10',refresh_index:String(params.refresh||1),video_type_select:'1',aweme_pc_rec_raw_data:JSON.stringify({is_client:false,ff_danmaku_status:0,danmaku_switch_status:0}),globalwid:'',pull_type:params.manual||Number(params.refresh||1)>=3?'2':'0',min_window:'0',free_right:'0',ug_source:'',creative_id:''});
        if(!Array.isArray(data.aweme_list))throw new Error('推荐接口没有返回作品，请稍后刷新；当前登录信息会保留');
        return page(data,data.aweme_list,data.cursor||params.refresh||'0',data.has_more==null?true:data.has_more);
      }
      if(operation==='followFeed'){
        const data=await get('/aweme/v1/web/follow/feed/',{cursor,level:'1',count:'20',pull_type:cursor==='0'?'0':'2'});
        return page(data,data.data||data.aweme_list,data.cursor,data.has_more);
      }
      if(operation==='commentUploadAuth'){
        await writeReady();
        const data=await get('/aweme/v1/web/comment/upload/auth/',{content_type:'0'},{strict:true});
        if(!data.access_key||!data.secret_key||!data.session_token||!data.service_id)throw new Error('抖音未返回上传凭证');
        return {access:String(data.access_key),secret:String(data.secret_key),token:String(data.session_token),service:String(data.service_id),time:Number(data.current_time)||0};
      }
      if(operation==='commentPublish'||operation==='commentLike'||operation==='commentDelete'){
        await writeReady();
        const digits=value=>/^\d{1,25}$/.test(String(value||''));
        if(!digits(params.id))throw new Error('作品标识无效');
        if(operation==='commentPublish'){
          const text=String(params.text||'').trim();
          const images=Array.isArray(params.images)?params.images:[];
          if(text.length>500||(!text&&!images.length))throw new Error('请输入评论或添加图片');
          if(images.length>9||images.some(image=>!image?.uri||image.width<=0||image.height<=0||!image.format))throw new Error('评论图片无效');
          const body=new URLSearchParams({aweme_id:params.id,text,text_extra:JSON.stringify(Array.isArray(params.mentions)?params.mentions:[]),comment_send_celltime:'0',comment_video_celltime:'0'});
          if(digits(params.parent)){body.set('reply_id',params.parent);body.set('reply_to_reply_id',digits(params.target)?params.target:'0');}
          if(images.length){
            for(const [field,key] of [['image_uri_list','uri'],['image_widths','width'],['image_heights','height'],['image_formats','format']])
              body.set(field,images.map(image=>String(image[key])).join(','));
            body.set('paste_edit_method','non_paste');
            body.set('one_level_comment_rank','-1');
          }
          const data=await post('/aweme/v1/web/comment/publish',{app_name:'aweme',enter_from:'video_detail',previous_page:'video_detail'},body.toString(),{strict:true});
          if(!data.comment||!digits(data.comment.cid_str||data.comment.cid))throw new Error('平台未确认发布，请刷新核对');
          return {ok:true,acceptedImages:Array.isArray(data.comment.image_list)?data.comment.image_list.length:0,commentPayload:{comments:[data.comment]}};
        }
        if(!digits(params.cid))throw new Error('评论标识无效');
        const query={cid:params.cid,channel_id:'0',app_name:'aweme'};
        if(operation==='commentLike'){
          Object.assign(query,{aweme_id:params.id,digg_type:params.add?'1':'0',item_type:'0'});
          await post('/aweme/v1/web/comment/digg',query,new URLSearchParams(query).toString(),{strict:true});
        }else await post('/aweme/v1/web/comment/delete',query,'',{strict:true});
        return {ok:true};
      }
      if(operation==='danmakuPublish'||operation==='danmakuDelete'){
        await writeReady();
        if(operation==='danmakuDelete'){
          if(!/^\d{1,25}$/.test(String(params.id||'')))throw new Error('弹幕标识无效');
          await post('/aweme/v1/web/danmaku/delete_v2/',{app_name:'aweme',format:'json',user_type:'1',danmaku_id:params.id},'',{strict:true});
          return {ok:true};
        }
        const text=String(params.text||'').trim();
        if(!text||text.length>100||!/^\d{1,25}$/.test(String(params.id||'')))throw new Error('请输入 1 到 100 个字符');
        const data=await post('/aweme/v1/web/danmaku/post_v2/',{item_id:params.id,offset_time:String(Math.max(0,Math.floor(Number(params.offset)||0))),text,user_id:'',enter_from:'video_detail',previous_page:'video_detail'},'',{strict:true});
        const identifier=id(data.danmaku?.danmaku_id||data.data?.danmaku_id||data.danmaku_id);
        if(!/^\d{1,25}$/.test(identifier))throw new Error('平台未返回弹幕标识，请刷新核对');
        return {ok:true,id:identifier};
      }
      if(operation==='comments'){
        const attempt=Number(params.nativeAttempt||1),expectedCount=cursor==='0'?Number(params.expectedCount)||0:0;
        const common={aweme_id:params.id,cursor,count:'20',item_type:'0'};
        const data=await get('/aweme/v1/web/comment/list/',attempt>1?common:{...common,whale_cut_token:'',cut_version:'1',rcFT:''},{timeout:6500});
        if(!params.emojiCatalogKnown)await Promise.race([loadEmojis(),delay(500)]);
        return {commentPayload:data,networkMs:Date.now()-operationStarted,attempt,expectedCount,...(!params.emojiCatalogKnown?{commentEmojis:emojiCatalog}:{})};
      }
      if(operation==='replies'){
        const started=Date.now();
        const query={item_id:params.id,comment_id:params.parent,cursor,count:'10',cut_version:'1',item_type:'0'};let data;
        try{data=await get('/aweme/v2/web/comment/list/reply/',query);}catch(error){if(error.verificationRequired||error.authenticationExpired)throw error;}
        if(!commentList(data))data=await get('/aweme/v1/web/comment/list/reply/',query);
        if(!params.emojiCatalogKnown)await Promise.race([loadEmojis(),delay(500)]);
        return {commentPayload:data,networkMs:Date.now()-started,attempt:3,...(!params.emojiCatalogKnown?{commentEmojis:emojiCatalog}:{})};
      }
      if(operation==='profile'||operation==='userProfile'){
        const query=operation==='profile'?{publish_video_strategy_type:'2',source:'channel_pc_web',personal_center_strategy:'1'}:{sec_user_id:params.sec,publish_video_strategy_type:'2',personal_center_strategy:'1'};
        const data=await get(operation==='profile'?'/aweme/v1/web/user/profile/self/':'/aweme/v1/web/user/profile/other/',query);
        const person=user(data.user||data.user_info);if(operation==='profile'&&person.uid&&person.uid!=='0'){selfUID=person.uid;person.isMe=true;}return Object.assign(person,{loggedIn:!!(person.uid&&person.uid!=='0')});
      }
      if(operation==='userLocation'){if(ipCache.has(params.sec))return ipCache.get(params.sec);const data=await get('/aweme/v1/web/user/profile/other/',{sec_user_id:params.sec,publish_video_strategy_type:'2',personal_center_strategy:'1'});const profile=user(data.user||data.user_info);if(ipCache.size>150)ipCache.delete(ipCache.keys().next().value);const location=(profile.location||'').replace(/^IP属地[:：\s]*/,'');const result={location,followStatus:profile.followStatus,followStatusKnown:profile.followStatusKnown};ipCache.set(params.sec,result);return result;}
      if(operation==='detail'){const data=await get('/aweme/v1/web/aweme/detail/',{aweme_id:params.id});return {items:works([data.aweme_detail||data.aweme].filter(Boolean))};}
      if(operation==='galleryMotion'){
        const identifier=String(params.id||'');
        if(!/^\d{8,24}$/.test(identifier))return {};
        const started=Date.now();
        const detailRequest=async()=>{
         try{
          const data=await get('/aweme/v1/web/aweme/detail/',{aweme_id:identifier},{timeout:4500});
          const detail=data.aweme_detail??data.aweme;
          if(detail&&String(detail.aweme_id??detail.awemeId)===identifier)return galleryMedia(detail);
         }catch(_){}
        };
        const controller=new AbortController();
        const pageRequest=async()=>{
         const timer=setTimeout(()=>controller.abort(),4700);
         try{
          const response=await fetch('/note/'+identifier,{credentials:'same-origin',signal:controller.signal});
          const location=new URL(response.url);
          if(!response.ok||location.origin!==window.location.origin||location.pathname.replace(/\/$/,'')!=='/note/'+identifier)return;
          const html=await response.text();
          if(html.length<=6*1024*1024)return notePageGallery(html,identifier);
         }catch(_){}finally{clearTimeout(timer);}
        };
        const detail=detailRequest();
        const page=params.priority?pageRequest():Promise.resolve(null);
        const tagged=(promise,source)=>promise.then(gallery=>({gallery,source}));
        const candidates=[tagged(detail,'detail'),tagged(page,'note')];
        const found=entry=>entry.gallery?.imageMotions.some(Boolean);
        const first=await Promise.race(candidates);
        let best=first;
        if(!found(first)){
          const other=await candidates[first.source==='detail'?1:0];
          if(found(other)||(!best.gallery&&other.gallery)||(!best.gallery?.hasLivePhoto&&other.gallery?.hasLivePhoto))best=other;
        }
        if(!found(best)&&!params.priority&&best.gallery?.hasLivePhoto){
          const fallback=await pageRequest();
          if(fallback?.imageMotions.some(Boolean))best={gallery:fallback,source:'note'};
        }
        controller.abort();
        return {...best.gallery,lookupSource:best.gallery?best.source:'none',networkMs:Date.now()-started};
      }
      if(operation==='noticeCounts'){const data=await get('/aweme/v1/web/notice/count/',{is_new_notice:'1',need_social_count:'1'});const list=data.notice_count||data.notice_count_list;if(!Array.isArray(list))throw new Error('平台未返回未读消息状态');return {items:list.map(value=>({group:Number(value.group??value.notice_group??0),count:Number(value.count||0)}))};}
      if(operation==='notices'){
        const data=await get('/aweme/v1/web/notice/',{is_new_notice:'1',is_mark_read:params.markRead?'1':'0',count:'20',notice_group:String(params.group||700),min_time:String(params.since||0),max_time:cursor});
        const stable=value=>{const text=id(value);return /^\d+$/.test(text)&&text!=='0'?text:'';};
        const items=(data.notice_list_v2||data.notice_list||[]).map(notice=>{
          const type=Number(notice.type||0),general=notice.general_notice||{},thread=notice.comment||{},digg=notice.digg||{},follow=notice.follow||{},at=notice.at||{},interactive=notice.interactive_notice||{};
          const comment=thread.comment||digg.comment||{};
          const person=comment.user||(digg.from_user||[])[0]||follow.from_user||at.user_info||(interactive.from_user||[])[0]||{};
          const author=user(person),work=thread.aweme||digg.aweme||at.aweme||interactive.aweme||{};
          const schema=String(at.schema_url||thread.schema_url||digg.schema_url||general.schema_url||'');
          const workID=stable(work.aweme_id)||stable(comment.aweme_id)||stable(notice.aweme_id)||stable(schema.match(/(?:aweme_id|item_id)=(\d+)/)?.[1])||stable(schema.match(/\/(?:video|note)\/(\d+)/)?.[1]);
          const commentID=stable(comment.cid)||(type===45&&Number(at.sub_type)===2?stable(schema.match(/(?:cid|comment_id)=(\d+)/)?.[1]):'');
          const parentID=[comment.reply_id,thread.level1_comment?.cid,thread.parent_id].map(stable).find(value=>value&&value!==workID&&value!==commentID)||'';
          const action=type===31?(parentID?'回复了你的评论':'评论了你'):type===41?(commentID?'赞了你的评论':'赞了你的作品'):type===45?'提到了你':type===33?'关注了你':type===98?'请求关注你':general.title||interactive.title||'互动消息';
          return {id:id(notice.nid_str||notice.nid)||String(type)+'-'+String(notice.create_time||0),type,name:author.nickname||general.sender_name||'抖音通知',avatar:author.avatar,authorID:author.sec,action,detail:comment.text||at.content||digg.content||interactive.content||general.content||'',workID,commentID,parentID,time:Number(notice.create_time||0)};
        });
        return {items,cursor:String(data.max_time||0),more:!!data.has_more};
      }
      if(operation==='works'||operation==='likes'){
        const query=operation==='works'?{sec_user_id:params.sec,max_cursor:cursor,locate_query:'false',show_live_replay_strategy:'1',need_time_list:'1',time_list_query:'0',whale_cut_token:'',cut_version:'1',count:'30'}:{sec_user_id:params.sec,max_cursor:cursor,min_cursor:'0',count:'30',cut_version:'1'};
        const data=await get(operation==='works'?'/aweme/v1/web/aweme/post/':'/aweme/v1/web/aweme/favorite/',query,{postList:operation==='works'});
        const pinned=operation==='works'&&cursor==='0'&&Array.isArray(data.top_aweme_list)?data.top_aweme_list:[];const topIDs=new Set((Array.isArray(data.top_aweme_ids)?data.top_aweme_ids:[]).map(id).filter(Boolean));
        const list=[...pinned.map(item=>Object.assign({},item,{is_top:1})),...(data.aweme_list||[])].filter(item=>!(operation==='works'&&item.status&&Number(item.status.private_status)===1));for(const item of list)if(topIDs.has(id(item.aweme_id)))item.is_top=1;
        return {workCards:list,ownWorkList:operation==='works',cursor:id(data.max_cursor??data.cursor??0),more:!!data.has_more};
      }
      if(operation==='collections'){
        const data=await post('/aweme/v1/web/aweme/listcollection/',{cursor,count:'30'},new URLSearchParams({count:'30',cursor}).toString());return {workCards:data.aweme_list||[],cursor:id(data.cursor??0),more:!!data.has_more};
      }
      if(operation==='musicList'){
        const data=await get('/aweme/v1/web/music/listcollection/',{cursor,count:'20'});return {items:(data.mc_list||[]).map(value=>Object.assign(music(value),{collected:true})).filter(item=>item.id),cursor:String(data.cursor||0),more:!!data.has_more};
      }
      if(operation==='musicCollect'){await writeReady();if(!params.id)throw new Error('平台未提供原声标识');const action=params.add?'1':'0';await post('/aweme/v1/web/music/collect/',{},new URLSearchParams({music_id:params.id,type:action,action}).toString(),{strict:true});return {ok:true,added:action==='1'};}
      if(operation==='musicDetail'){
        const data=await get('/aweme/v1/web/music/detail/',{music_id:params.id,scene:'1'});return music(data.music_info||data.music||{});
      }
      if(operation==='legacyMusic'){const data=await get('/web/api/v2/music/list/aweme/',{music_id:params.id,cursor,count:'20'});return musicPage(data,params.id);}
      if(operation==='musicWorks'||operation==='musicWorksDesktop'){
        const identifier=id(params.id);if(!identifier)throw new Error('平台未提供有效原声标识');
        try{
          const data=await get('/aweme/v1/web/music/aweme/',{music_id:identifier,cursor:/^\d+$/.test(cursor)?cursor:'0',count:'12'},{timeout:8000});
          const result=musicPage(data,identifier);return Object.assign(result,{cursor:'desktop:'+result.cursor,lookup:'official'});
        }catch(error){
          if(error.verificationRequired)throw error;
          throw new Error('平台未返回原声作品列表，请打开该原声的官网页面；已识别的作品会保留');
        }
      }
      if(operation==='following'){
        const data=await get('/aweme/v1/web/user/following/list/',{sec_user_id:params.sec||'',user_id:params.uid||'',cursor,offset:cursor,count:'30',source_type:'1'});
        const list=data.followings||data.user_list||[];return {peopleRows:list,viewerUID:selfUID,peopleCursor:{current:cursor,proposed:data.cursor??null,rawRows:Array.isArray(list)?list.length:0},more:!!data.has_more};
      }
      if(operation==='search'){
        const searchId=cursor==='0'?'':id(params.searchId);
        const query={search_channel:'aweme_general',keyword:params.kw||'',search_source:'normal_search',query_correct_type:'1',is_filter_search:'0',from_group_id:'',offset:cursor,count:'24',need_filter_settings:cursor==='0'?'1':'0',list_type:'single'};
        if(searchId)query.search_id=searchId;
        const data=await get('/aweme/v1/web/general/search/single/',query);
        const cards=Array.isArray(data.data)&&data.data.length?data.data:(data.aweme_list??data.data??[]);
        return {workCards:cards,searchId:searchId||id(data.search_id??data.log_pb?.impr_id??data.extra?.logid),searchCursor:{current:cursor,proposed:data.cursor??data.offset??0,rawRows:Array.isArray(cards)?cards.length:0},more:!!data.has_more};
      }
      if(operation==='suggest'){
        const data=await get('/aweme/v1/web/search/sug/',{keyword:params.kw||'',source:'aweme_general',from_group_id:''});
        return {items:(data.sug_list||[]).map(value=>({word:value.content||''})).filter(value=>value.word)};
      }
      if(operation==='searchUsers'){
        const data=await get('/aweme/v1/web/discover/search/',{keyword:params.kw||'',search_channel:'aweme_user_web',search_source:'normal_search',offset:cursor,count:'20',query_correct_type:'1',is_filter_search:'0'});
        const list=data.user_list||(data.data||{}).user_list||data.data||[];
        return {peopleRows:list,viewerUID:selfUID,peopleCursor:{current:cursor,proposed:data.cursor??data.offset??0,rawRows:Array.isArray(list)?list.length:0},more:!!data.has_more};
      }
      if(operation==='follow'||operation==='block'){
        await writeReady();if(!params.uid||params.uid===selfUID)throw new Error('无法对该用户执行此操作');const value=params.add?'1':'0';
        const body=operation==='follow'?{user_id:params.uid,type:value}:{user_id:params.uid,sec_user_id:params.sec||'',block_type:value,source:'0'};
        const data=await post(operation==='follow'?'/aweme/v1/web/commit/follow/user/':'/aweme/v1/web/user/block/',{},new URLSearchParams(body).toString(),{strict:true});
        if(operation==='block'&&Number(data.block_status??-1)!==Number(value)){
          const check=await get('/aweme/v1/web/user/profile/other/',{sec_user_id:params.sec,publish_video_strategy_type:'2',personal_center_strategy:'1'});const person=check.user||check.user_info||{};
          if(person.is_block==null||!!person.is_block!==(value==='1'))throw new Error('平台未确认拉黑状态，请重新打开主页核对');
        }
        if(operation==='follow'&&data.follow_status!=null&&(Number(data.follow_status)>0)!==(value==='1'))throw new Error('平台未确认关注状态，请重新打开主页核对');
        ipCache.delete(params.sec);return operation==='follow'?{ok:true,added:value==='1',followStatus:data.follow_status??(value==='1'?1:0)}:{ok:true,added:value==='1',blocked:value==='1'};
      }
      if(operation==='danmaku'){
        const duration=Math.max(15000,Number(params.duration||30000)),from=Math.max(0,Number(params.from||0)),to=Math.min(duration,Math.max(from+1,Number(params.to||from+30000)));
        const data=await get('/aweme/v1/web/danmaku/get_v2/',{app_name:'aweme',format:'json',group_id:params.id,item_id:params.id,start_time:String(from),end_time:String(to),duration:String(duration)});
        if(!params.emojiCatalogKnown)await Promise.race([loadEmojis(),delay(500)]);
        return {danmakuRows:data.danmaku_list||[],...(!params.emojiCatalogKnown?{danmakuEmojis:emojiCatalog}:{})};
      }
      if(operation==='digg'||operation==='favorite'){
        await writeReady();const value=params.add===true||params.add===1||params.add==='1'?'1':'0';
        const query=operation==='digg'?{aweme_id:params.id,type:value,item_type:'0'}:{aweme_id:params.id,action:value};
        const inspect=async()=>{const detail=await get('/aweme/v1/web/aweme/detail/',{aweme_id:params.id});const item=detail.aweme_detail||detail.aweme||{};if(operation==='digg')return typeof item.user_digged==='number'||typeof item.user_digged==='boolean'?!!item.user_digged:null;if(item.is_collect!=null)return !!item.is_collect;if(item.is_collected!=null)return !!item.is_collected;if(item.collect_stat!=null)return Number(item.collect_stat)===1;return null;};
        try{await post(operation==='digg'?'/aweme/v1/web/commit/item/digg/':'/aweme/v1/web/commit/item/collect/',query,'',{strict:true});return {ok:true,added:value==='1'};}catch(error){if(error.verificationRequired)throw error;let state=null;try{await delay(500);state=await inspect();}catch(check){if(check.verificationRequired)throw check;}if(state===(value==='1'))return {ok:true,added:value==='1',verified:true};if(operation==='favorite'&&state!==null){try{await post('/aweme/v1/web/aweme/collect/',query,'',{strict:true});return {ok:true,added:value==='1'};}catch(fallback){if(fallback.verificationRequired)throw fallback;await delay(700);if(await inspect()===(value==='1'))return {ok:true,added:value==='1',verified:true};}}throw error;}
      }
      if(operation==='emoji'){
        const data=await get('/aweme/v1/web/emoji/list/',{});return {items:(data.emoji_list||[]).filter(value=>value&&value.display_name&&!value.hide).map(value=>({name:value.display_name,url:first(value.emoji_url)})).filter(value=>value.url)};
      }
      return {error:'暂不支持此操作'};
    }catch(error){return {error:String(error.message||'请求失败'),verificationRequired:!!error.verificationRequired,authenticationExpired:!!error.authenticationExpired,
      ...((operation==='comments'||operation==='replies')?{commentStage:error.verificationRequired?'verification':error.authenticationExpired?'auth':'request',networkMs:Date.now()-operationStarted}:{})};}
  }};
})();
