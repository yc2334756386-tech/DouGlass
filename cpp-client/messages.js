(() => {
 if(window.DGChat)return;
 const delay=ms=>new Promise(resolve=>setTimeout(resolve,ms));
 const props=element=>{const key=Object.keys(element||{}).find(key=>key.startsWith('__reactProps'));return key?element[key]:null;};
 const fiberValue=(element,name)=>{let key=Object.keys(element||{}).find(key=>key.startsWith('__reactFiber'));let node=key&&element[key];for(let i=0;node&&i<12;i++,node=node.return)if(node.memoizedProps&&node.memoizedProps[name])return node.memoizedProps[name];return null;};
 const invoke=element=>{if(!element)return false;for(const node of [element,...element.querySelectorAll('*')]){const p=props(node);if(typeof p?.onClick==='function'){p.onClick({target:node,currentTarget:node,preventDefault(){},stopPropagation(){},nativeEvent:{}});return true;}}element.click();return true;};
 const conversations=()=>[...document.querySelectorAll('[data-e2e="conversation-item"]')].filter(element=>!element.closest('[class*="StrangerConversationList"]'));
 const conversationID=element=>{const c=fiberValue(element,'conversation');return c?.id?String(c.id):String(element.getAttribute('data-id')||element.innerText.split('\n')[0]);};
 const messageRows=()=>{const panel=chatPanel();if(!panel)return [];const rows=[...panel.querySelectorAll('[data-e2e="message-item"]')];return rows.length?rows:[...panel.querySelectorAll('[data-message-id]')];};
 const conversationName=element=>element.querySelector('[class*="conversationConversationItemtitle"]')?.textContent?.trim()||'';
 const chatPanel=()=>document.querySelector('[class*="messageMessageListwrapper"]');
 const chatName=()=>document.querySelector('[class*="RightPanelHeadertitle"]')?.textContent?.trim()||'';
 const selectedRow=()=>conversations().find(row=>row.getAttribute('aria-selected')==='true');
 let activeID='',activeName='';
 const isActive=(id)=>activeID===id&&!!chatPanel()&&(!chatName()||chatName()===activeName)&&(!selectedRow()||conversationID(selectedRow())===id);
 const timestamp=(...values)=>{
  for(const value of values){
   if(value==null||value==='')continue;
   let time=Number(value);
   if(!Number.isFinite(time)&&typeof value==='string'&&/^\d{4}-\d{2}-\d{2}/.test(value))time=Date.parse(value);
   if(time>=1e12)time/=1000;
   if(time>=946684800&&time<=Date.now()/1000+86400)return Math.floor(time);
  }
  return 0;
 };
 const decoded=message=>{try{return message?.parsedContent||JSON.parse(message?.content||'{}');}catch(_){return {};}};
 const photo=element=>{const images=[...element.querySelectorAll('img')].filter(image=>!/avatar|emoji/i.test(String(image.className))&&image.naturalWidth>50);const image=images[0];if(!image)return '';if(/^https?:/.test(image.src)||image.src.startsWith('data:image/'))return image.src;try{const canvas=document.createElement('canvas');const scale=Math.min(1,900/Math.max(image.naturalWidth,image.naturalHeight));canvas.width=image.naturalWidth*scale;canvas.height=image.naturalHeight*scale;canvas.getContext('2d').drawImage(image,0,0,canvas.width,canvas.height);return canvas.toDataURL('image/jpeg',.8);}catch(_){return '';}};
 const readMessages=(uid)=>messageRows().slice(-150).map((element,index)=>{const message=fiberValue(element,'message')||{},content=decoded(message);let text=typeof content.text==='string'?content.text:typeof message.text==='string'?message.text:'';if(!text)text=element.innerText?.trim()||'';const sender=String(message.sender||message.senderId||message.senderUid||'');const mine=message.isSelf===true||message.isMe===true||!!(uid&&sender===uid)||/message-item.*right|selfMessage|isSelf|messageItemSelf/i.test(element.className);return {id:String(message.serverId||message.clientId||message.id||element.getAttribute('data-message-id')||index),text,image:photo(element),timestamp:timestamp(message.createdAt,message.createTime,message.create_time,message.timestamp,element.querySelector("time")?.dateTime),mine};}).filter(item=>item.text||item.image);
 window.DGChat={async request(action,params={}){
  try{
   if(action==='list'){
    const rows=conversations();const items=rows.map(element=>{const c=fiberValue(element,'conversation')||{};const name=element.querySelector('[class*="conversationConversationItemtitle"]')?.textContent?.trim()||element.innerText.split('\n')[0]||'';
     const badge=element.querySelector('[class*="UnReadCount"],[class*="UnreadCount"],[class*="unreadCount"],[class*="badge-count"],[class*="unreadDot"],[class*="UnReadDot"]'),text=badge?.textContent?.trim()||'';
     const raw=c.unreadCount??c.unread_count??c.unReadCount??c.unreadMessageCount,unreadCount=raw!=null&&Number.isFinite(Number(raw))?Math.max(0,Number(raw)):parseInt(text,10)||0;
     const rect=badge?.getBoundingClientRect(),visible=!!(badge&&rect.width>0&&rect.height>0&&getComputedStyle(badge).display!=='none'&&getComputedStyle(badge).visibility!=='hidden');
     const unread=unreadCount>0||visible&&text!=='0'||c.hasUnread===true||c.has_unread===true;
     return {id:conversationID(element),name,avatar:element.querySelector('img')?.src||'',preview:element.querySelector('[class*="HinttextBox"],[class*="ConversationItemDescleft"]')?.textContent?.trim()||'',badge:unread?(unreadCount>99?'99+':unreadCount>0?String(unreadCount):''):'',unreadCount,unread,timestamp:timestamp(c.lastMessage?.createdAt,c.lastMessage?.createTime,c.lastMessage?.create_time,c.updatedAt),time:element.querySelector('[class*="timeStr"],[class*="TimeStr"]')?.textContent?.trim()||''};}).filter(row=>row.id&&row.name);return {items,ready:rows.length>0||!!document.querySelector('[class*="ConversationListwrapper"]')};
   }
   if(action==='open'){
    const row=conversations().find(element=>conversationID(element)===params.id);
    if(!row)return {error:'会话暂未加载，请刷新会话列表'};
    const name=conversationName(row);
    if(!isActive(params.id)){
     const previous=chatPanel(),previousMessage=messageRows()[0];
     activeID='';activeName='';
     row.dispatchEvent(new MouseEvent('mousedown',{bubbles:true,cancelable:true,button:0}));
     for(let i=0;i<32;i++){
      await delay(150);
      const panel=chatPanel(),selected=selectedRow();
      const matches=selected?conversationID(selected)===params.id:!!name&&chatName()===name;
      if(!panel||!matches)continue;
      if(panel===previous&&previousMessage&&messageRows()[0]===previousMessage)continue;
      activeID=params.id;activeName=name;
      break;
     }
    }
    if(!isActive(params.id))return {error:'未能确认已打开所选会话，请刷新重试'};
    for(let i=0;i<10&&!messageRows().length;i++)await delay(150);
    return {items:isActive(params.id)?readMessages(params.uid||''):[],ready:isActive(params.id)};
   }
   if(action==='messages'){if(!isActive(params.id))return {error:'会话已变化，请重新打开'};return {items:readMessages(params.uid||''),ready:true};}
   if(action==='older'){if(!isActive(params.id))return {error:'会话已变化，请重新打开'};const container=chatPanel();const scroll=[container,...container.querySelectorAll('div')].find(e=>e.scrollHeight>e.clientHeight+40);if(scroll)scroll.scrollTop=getComputedStyle(scroll).flexDirection==='column-reverse'?-scroll.scrollHeight:0;await delay(500);return {items:isActive(params.id)?readMessages(params.uid||''):[],ready:isActive(params.id)};}
   if(action==='send'){
    if(!isActive(params.id))return {error:'会话已变化，未发送'};
    const row=document.querySelector('[class*="messageMsgInputinputRow"]'),element=row?.querySelector('[contenteditable]');
    if(!element)return {error:'会话输入区尚未加载，草稿已保留'};
    const editor=fiberValue(element,'editor');
    const raw=()=>String(typeof editor?.getText==='function'?editor.getText():element.innerText||element.textContent||'').replace(/\n$/,'');
    const before=raw();if(before&&before!==params.text)return {error:'该会话有未发送草稿，请勿覆盖'};
    if(!before){
     const state=editor?.getContentState?.(),zone=state?.getZoneState?.('0'),Range=editor?.modulesContainer?.get('Range');
     if(zone&&Range&&state.replaceText){const point={...zone.offsetToPoint(0),zoneId:'0'};state.replaceText(new Range({editor,start:point,end:point}),params.text);}
     else{element.focus();document.execCommand('insertText',false,params.text);}
    }
    for(let attempt=0;attempt<12&&raw()!==params.text;attempt++)await delay(40);
    if(raw()!==params.text)return {error:'未能填入消息，未发送'};
    const send=row.querySelector('.e2e-send-msg-btn')||row.querySelector('button[aria-label="发送"]');
    if(!isActive(params.id)||!send||send.disabled||send.getAttribute('aria-disabled')==='true')return {error:'发送按钮不可用，草稿已保留'};
    const ids=new Set(readMessages(params.uid).map(item=>item.id));invoke(send);
    for(let attempt=0;attempt<25&&isActive(params.id);attempt++){await delay(120);const messages=readMessages(params.uid||'');if(messages.some(item=>item.mine&&!ids.has(item.id)&&item.text===params.text))return {sent:true,items:messages};}
    return {error:'已提交，但平台结果尚未确认；请查看会话，避免重复发送',unconfirmed:true};
   }
   return {error:'暂不支持此操作'};
  }catch(error){return {error:'消息同步失败，请稍后刷新'};}
 }};
})();
