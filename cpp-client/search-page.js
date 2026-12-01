// Capture only results the official search page actually loads. The user owns
// pagination and verification; this script never drives either control.
(()=>{
 if(window.DGSearchPage)return;
 const expected=window.DGSearchExpected||{},raw=new Map();
 const parse=text=>{try{return JSON.parse(String(text).replace(/("(?:aweme_id|id|uid|mid|music_id|user_id|cid|comment_id|reply_id|reply_to_reply_id)"\s*:\s*)(\d{16,})(?=\s*[,}])/g,'$1"$2"'));}catch(_){return null;}};
 if(expected.commentWorkID){
  const pages=new Map(),identifier=String(expected.commentWorkID);
  const onWork=()=>location.origin==='https://www.douyin.com'&&
    ['/note/'+identifier,'/video/'+identifier].includes(location.pathname.replace(/\/$/,''));
  const commentAddress=url=>{
   if(!onWork())return null;
   try{
    const address=new URL(url,location.href);
    if(address.origin!==location.origin||!/^\/aweme\/v\d+\/web\/comment\/list\/?$/.test(address.pathname))return null;
    const query=address.searchParams;
    return (query.get('aweme_id')??query.get('item_id'))===identifier?address:null;
   }catch(_){return null;}
  };
  const receive=(url,body)=>{
   const address=commentAddress(url);
   if(!address||typeof body!=='string'||body.length>2*1024*1024)return;
   const value=parse(body);
   if(!value||Number(value.status_code??0)!==0||value.verify_info||value.verify_data||value.captcha)return;
   const cursor=address.searchParams.get('cursor')||'0';
   if(pages.size<8||pages.has(cursor))pages.set(cursor,value);
  };
  const open=XMLHttpRequest.prototype.open,send=XMLHttpRequest.prototype.send;
  const requests=new WeakMap();
  XMLHttpRequest.prototype.open=function(method,url){
   requests.set(this,String(method).toUpperCase()==='GET'?url:null);
   return open.apply(this,arguments);
  };
  XMLHttpRequest.prototype.send=function(){
   const url=requests.get(this);
   if(url&&commentAddress(url))this.addEventListener('load',()=>{
    try{if(this.status>=200&&this.status<300)receive(this.responseURL||url,this.responseText);}catch(_){}
   },{once:true});
   return send.apply(this,arguments);
  };
  const nativeFetch=window.fetch;
  window.fetch=function(...args){
   const pending=nativeFetch.apply(this,args);
   pending.then(response=>{
    if(response.ok&&commentAddress(response.url))response.clone().text().then(text=>receive(response.url,text)).catch(()=>{});
   }).catch(()=>{});
   return pending;
  };
  window.DGSearchPage={read(){
   if(!onWork())return {error:'请回到当前作品的官网页面'};
   const adapter=window.DouGlass;
   if(!adapter)return {error:'官网正在加载，请稍候'};
   if(!pages.size)return {error:'请先在官网展开评论，等列表出现后再读取'};
   return {commentBatches:Object.fromEntries(pages),source:'official_page',attempt:3};
  }};
  return;
 }
 const current=()=>{try{const path=location.pathname.replace(/\/$/,'');if(expected.musicID&&['/music/'+expected.musicID,'/share/music/'+expected.musicID].includes(path))return true;return !!expected.keyword&&path.startsWith('/search/')&&decodeURIComponent(path.replace(/^\/search\//,''))===expected.keyword&&(new URL(location.href).searchParams.get('type')||'general')===(expected.users?'user':'general');}catch(_){return false;}};
 const walk=(value,depth=0,budget={left:5000},seen=new WeakSet(),target='',trustedMusic=false)=>{
  if(!value||typeof value!=='object'||depth>9||budget.left--<=0||seen.has(value))return;seen.add(value);
  if(expected.users){if(value.sec_uid&&value.nickname&&(value.uid||value.id_str)&&(!target||String(value.sec_uid)===target)){raw.set(String(value.sec_uid),value);return;}}
  else if(value.aweme_id&&(value.video||value.images||value.image_post_info)&&(!target||String(value.aweme_id)===target)){const sound=value.music||{},stable=value=>value==null||typeof value==='number'&&!Number.isSafeInteger(value)?'':String(value),musicID=stable(sound.id_str)||stable(sound.music_id_str)||stable(sound.id)||stable(sound.music_id)||stable(sound.mid)||stable(value.music_id_str)||stable(value.music_id);if(!expected.musicID||musicID===expected.musicID||!musicID&&trustedMusic){raw.set(String(value.aweme_id),expected.musicID&&!musicID?Object.assign({},value,{music_id:expected.musicID}):value);return;}}
  if(raw.size>1500)raw.delete(raw.keys().next().value);
  if(!expected.users&&!expected.musicID&&!target&&!Array.isArray(value)){
   for(const key of ['aweme_info','aweme','awemeInfo','aweme_list','awemeList','aweme_mix_info','mix_items','item_list','video_info','videoInfo'])
    walk(value[key],depth+1,budget,seen,target,trustedMusic);
   return;
  }
  for(const [key,child]of Object.entries(value).slice(0,200)){if(['return','_owner','stateNode'].includes(key))continue;if(child&&typeof child==='object')walk(child,depth+1,budget,seen,target,trustedMusic);}
 };
 const receive=(url,text)=>{
  if(!current())return;
  let address;try{address=new URL(url,location.href);}catch(_){return;}
  if(!/(^|\.)(?:ies)?douyin\.com$/.test(address.hostname))return;
  const query=address.searchParams,keyword=query.get('keyword'),channel=query.get('search_channel');
  if(expected.musicID){if(!/music|aweme/.test(address.pathname)||query.get('music_id')&&query.get('music_id')!==expected.musicID)return;if(/search/.test(address.pathname)&&(keyword&&keyword!==expected.keyword||channel&&channel!=='aweme_video_web'))return;}
  else{if(!/\/aweme\/v\d+\/web\/.*search\//.test(address.pathname)||keyword&&keyword!==expected.keyword||channel&&!(expected.users?channel==='aweme_user_web':['aweme_general','aweme_general_web'].includes(channel)))return;}
  const data=parse(text);if(!data||Number(data.status_code||0)!==0)return;
   const scoped=!!expected.musicID&&query.get('music_id')===expected.musicID&&/^\/(?:aweme\/v1\/web\/music\/aweme|web\/api\/v2\/music\/list\/aweme)\/?$/.test(address.pathname);
  const body=scoped?(data.data?.aweme_list||data.aweme_list||data.data?.awemeList||data.awemeList||(Array.isArray(data.data)?data.data:[])):(data.user_list||data.data?.user_list||data.aweme_list||data.data||{});
  walk(body,0,{left:5000},new WeakSet(),'',scoped);
 };
 const open=XMLHttpRequest.prototype.open,send=XMLHttpRequest.prototype.send;
 XMLHttpRequest.prototype.open=function(method,url){this.__dgSearchURL=String(url);return open.apply(this,arguments);};
 XMLHttpRequest.prototype.send=function(){this.addEventListener('load',()=>{try{receive(this.__dgSearchURL||'',this.responseText);}catch(_){}},{once:true});return send.apply(this,arguments);};
 const fetch=window.fetch;window.fetch=function(...args){const pending=fetch.apply(this,args);pending.then(response=>{if(/search|music|aweme/.test(response.url))response.clone().text().then(text=>receive(response.url,text)).catch(()=>{});}).catch(()=>{});return pending;};
 window.DGSearchPage={read(){
  if(!current())return {error:expected.musicID?'请回到这首原声网页或原音乐关键词的搜索页，再导入结果':'请回到原搜索词及所选的综合／用户标签，再导入结果'};
  if(expected.musicID)for(const selector of ['#RENDER_DATA','#__NEXT_DATA__']){const element=document.querySelector(selector);if(element){let text=element.textContent;try{text=decodeURIComponent(text);}catch(_){}walk(parse(text));}}
  const selector=expected.users?'a[href*="/user/"]':'a[href*="/video/"],a[href*="/note/"]';
  for(const element of [...document.querySelectorAll(selector)].slice(0,100)){let target='';try{const path=new URL(element.href,location.href).pathname;target=decodeURIComponent(path.split('/')[2]||'');}catch(_){}if(!target)continue;const key=Object.keys(element).find(key=>key.startsWith('__reactFiber'));let node=key&&element[key];for(let index=0;node&&index<4;index++,node=node.return)walk(node.memoizedProps,0,{left:1500},new WeakSet(),target);}
  if(!window.DouGlass)return {error:'网页还在初始化，请等结果出现后再导入'};
  return expected.users?{peopleRows:[...raw.values()],viewerUID:window.DouGlass.viewerUID?.()||''}:expected.musicID?{items:window.DouGlass.normalizeMusicWorks([...raw.values()],expected.musicID)}:{workCards:[...raw.values()]};
 }};
})();
