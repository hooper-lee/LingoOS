import Foundation

/// DOM runtime owns text-node references, never HTML snapshots. Restore preserves live UI state.
enum NativeDOM {
    private static let languageOptionsJSON = String(data: try! JSONSerialization.data(withJSONObject:
        TargetLanguage.catalog.map { ["code": $0.code, "name": $0.name] }), encoding: .utf8)!
    static let install = #"""
(function(){
 if(window.__lingo && window.__lingo.version===8) return;
 const previous=window.__lingo, legacyHover=previous && previous.version===2;
 const wasVisible=!!(previous && previous.bar);
 const skip='script,style,noscript,pre,code,textarea,input,svg,canvas,iframe,[contenteditable]:not([contenteditable="false"]),[translate="no"],[data-lingo-ui]';
 const S=window.__lingo=previous || {entries:[],byNode:new WeakMap(),mode:'replace',paused:false,active:false,dirty:true,ticket:'',url:location.href,cmd:''};
 S.version=8;
 S.languages=__LINGO_LANGUAGE_OPTIONS__;
 S.commands=S.commands||[];
 S.minimized=!!S.minimized;
 S.pinnedOpen=!!S.pinnedOpen;
 S.hoveringBar=false;
 S.customPos=S.customPos||null;
 S.suppressExpandClick=false;
 if(S.collapseTimer){clearTimeout(S.collapseTimer);S.collapseTimer=null;}
 S.enqueue=function(cmd){
   if(cmd.startsWith('auto:'))S.commands=S.commands.filter(c=>!c.startsWith('auto:'));
   if(cmd.startsWith('language:'))S.commands=S.commands.filter(c=>!c.startsWith('language:'));
   if(!S.commands.includes(cmd))S.commands.push(cmd);
 };
 if(S.observer) S.observer.disconnect();
 if(S.hoverHandler)document.removeEventListener('mousemove',S.hoverHandler);
 if(S.hideToolbar) S.hideToolbar();
 else {if(S.bar)S.bar.remove();S.bar=null;if(S.moveHandler)document.removeEventListener('mousemove',S.moveHandler);}
 function eligible(node){
   const p=node.parentElement, t=node.nodeValue.trim();
   if(!p || p.closest(skip) || t.length<2 || t.length>6000) return false;
   if(/^(https?:\/\/|www\.|[^\s@]+@[^\s@]+\.)/i.test(t) || !/[\p{L}]/u.test(t)) return false;
   if(/^(?:[A-Z][A-Z0-9_-]*[0-9][A-Z0-9_-]*|SKU|ASN|SCAC|UPS|API|URL)$/.test(t) || /^\S+\.(js|ts|json|png|jpg|pdf|docx|xlsx|zip)$/i.test(t)) return false;
   const c=getComputedStyle(p);
   return c.display!=='none' && c.visibility!=='hidden' && c.opacity!=='0' && (p.getClientRects().length>0 || p.tagName==='OPTION');
 }
 function ensureBlurStyle(){
   if(document.getElementById('lingo-blur-style')) return;
   const st=document.createElement('style');
   st.id='lingo-blur-style';
   st.setAttribute('data-lingo-ui','');
   st.textContent='.lingo-blur-t{filter:blur(4.5px);opacity:0.78;transition:filter .16s ease,opacity .16s ease;border-radius:3px;cursor:pointer;margin-left:0.35em;display:inline;border-bottom:1px dashed rgba(0,122,255,0.45);}.lingo-blur-t:hover,.lingo-blur-t.lingo-revealed{filter:none;opacity:1;}';
   (document.head||document.documentElement).appendChild(st);
 }
 function reset(e){
   if(e.node.isConnected && e.node.nodeValue===e.written) e.node.nodeValue=e.source;
   if(e.extra){e.extra.remove();e.extra=null;}
 }
 function render(e){
   if(!e.node.isConnected || !e.translation) return;
   reset(e);
   if(e.node.nodeValue!==e.source) return;
   if(S.mode==='replace') e.node.nodeValue=e.source.match(/^\s*/)[0]+e.translation+e.source.match(/\s*$/)[0];
   else if(S.mode==='inline'||S.mode==='blockquote') e.node.nodeValue=e.source+' · '+e.translation;
   else if(S.mode==='blur'){
     ensureBlurStyle();
     const parent=e.node.parentElement;
     if(parent && parent.tagName!=='OPTION' && parent.tagName!=='TITLE'){
       const sp=document.createElement('span');
       sp.className='lingo-blur-t';
       sp.setAttribute('data-lingo-ui','');
       sp.title='悬停或点击清晰显示译文';
       sp.textContent=e.translation;
       sp.addEventListener('click',ev=>{ev.stopPropagation();sp.classList.toggle('lingo-revealed');});
       parent.insertBefore(sp,e.node.nextSibling);
       e.extra=sp;
     }
   }
   e.written=e.node.nodeValue;
 }
 S.scan=function(max){
   const walker=document.createTreeWalker(document.body,NodeFilter.SHOW_TEXT);
   let n, visits=0;
   while((n=walker.nextNode()) && visits++<60000){
     if(!eligible(n)) continue;
     let e=S.byNode.get(n);
     if(e){
       if(n.nodeValue!==e.written && n.nodeValue!==e.source){e.source=n.nodeValue;e.translation='';e.written=n.nodeValue;e.revision++;}
     }else if(S.entries.length<max){
       e={node:n,source:n.nodeValue,written:n.nodeValue,translation:'',revision:0};S.byNode.set(n,e);S.entries.push(e);
     }
   }
   S.dirty=false;
 };
 S.clearCollapseTimer=function(){if(S.collapseTimer){clearTimeout(S.collapseTimer);S.collapseTimer=null;}};
 S.setMinimized=function(flag,userTriggered){
   S.clearCollapseTimer();
   S.minimized=!!flag;
   if(userTriggered)S.pinnedOpen=!S.minimized;
   S.syncToolbar();
 };
 S.setStatus=function(phase,text,detail='',fraction=null){
   S.clearCollapseTimer();
   if(phase==='failed')S.minimized=false;
   S.status={phase,text,detail,fraction};S.syncToolbar();
   if(phase==='done'&&!S.minimized&&!S.pinnedOpen){
     S.collapseTimer=setTimeout(()=>{
       S.collapseTimer=null;
       if(!S.hoveringBar&&!S.pinnedOpen&&S.status?.phase==='done'){S.minimized=true;S.syncToolbar();}
     },3500);
   }
 };
 S.prepare=function(ticket,code,mode){
   S.observer.disconnect();
   if(code!==S.targetLanguage)S.entries.forEach(e=>{reset(e);e.translation='';});
   S.ticket=ticket;S.url=location.href;S.preparedTicket=ticket;S.initialPending=true;
   S.targetLanguage=code;S.active=false;S.paused=false;S.languagePending=false;S.languageError='';S.commands=[];
   S.clearCollapseTimer();S.minimized=false;S.pinnedOpen=false;
   S.setMode(mode);S.setStatus('reading','正在读取网页…');S.toolbar();
   return location.href;
 };
 S.updateStatus=function(p){
   if(p.ticket!==S.ticket||p.url!==location.href)return false;
   // Late chunk callbacks cannot turn a finished/cancelled request back into a running one.
   if(p.progressOnly&&S.status?.phase!=='translating')return false;
   if(p.phase==='failed'||p.phase==='cancelled'){
     S.initialPending=false;S.languagePending=false;S.paused=true;
   }
   S.setStatus(p.phase,p.text,p.detail||'',p.fraction??null);return true;
 };
 S.translationStatus=function(){
   const entries=S.entries.filter(e=>e.node.isConnected),done=entries.filter(e=>e.translation).length,total=entries.length;
   if(total&&done===total)S.setStatus('done','翻译完成 · '+done+' 段');
   else if(S.paused)S.setStatus('paused','已暂停后续翻译 · '+done+'/'+total+' 段');
   else if(S.mode==='original'&&!S.languagePending)S.setStatus('paused','当前查看原文 · 已翻译 '+done+'/'+total+' 段');
   else S.setStatus('translating','正在翻译 · '+done+'/'+total+' 段','译文会直接显示在网页中',total?done/total:null);
 };
 S.collect=function(max,ticket){
   if(S.preparedTicket&&ticket!==S.ticket)return JSON.stringify({cancelled:true});
   S.scan(max); S.ticket=ticket; S.url=location.href;
   return JSON.stringify({v:1,title:document.title,url:location.href,lang:document.documentElement.lang,blocks:S.entries.map(e=>e.source.trim()),total:S.entries.length});
 };
 S.apply=function(p){
   if(p.ticket!==S.ticket || p.url!==location.href) return JSON.stringify({error:'页面、标签页或目标语言已切换。',cancelled:true});
   if(p.targetLanguage && S.targetLanguage && p.targetLanguage!==S.targetLanguage && (p.indices || S.languagePending))return JSON.stringify({error:'目标语言已切换。',cancelled:true});
   S.observer.disconnect();
   let applied=0;
   try{
     if(p.targetLanguage && p.targetLanguage!==S.targetLanguage){
       S.entries.forEach(e=>{reset(e);e.translation='';});S.languageError='';
     }
     // Incremental responses respect a display-mode change made while the request was in flight.
     if(!p.indices && !S.initialPending && S.mode!==p.style){S.entries.forEach(reset);S.mode=p.style;S.entries.forEach(render);}
     p.translations.forEach((text,i)=>{
       const index=p.indices?p.indices[i]:i,e=S.entries[index];
       if(!e || !e.node.isConnected || !text || (p.revisions && e.revision!==p.revisions[i])) return;
       if(e.node.nodeValue!==e.source && e.node.nodeValue!==e.written) return;
       e.translation=text;render(e);applied++;
     });
     S.active=true;S.initialPending=false;
     if(p.targetLanguage)S.targetLanguage=p.targetLanguage;
     if(S.languagePending&&!S.entries.some(e=>e.node.isConnected&&!e.translation)){S.languagePending=false;S.languageError='';}
     S.translationStatus();
   }finally{S.observe();if(S.syncToolbar)S.syncToolbar();}
   return JSON.stringify({applied});
 };
 S.restore=function(){
   S.observer.disconnect();S.entries.forEach(reset);S.active=false;S.paused=false;S.ticket='';
   S.languagePending=false;S.languageError='';S.commands=[];S.status=null;S.preparedTicket=null;S.initialPending=false;
   S.customPos=null;
   S.hideToolbar(); if(S.tip){S.tip.remove();S.tip=null;}
   document.getElementById('lingo-blur-style')?.remove();
   S.entries=[];S.byNode=new WeakMap();
   return JSON.stringify({restored:true});
 };
 S.observer=new MutationObserver(records=>{
   if(records.some(r=>!((r.target.parentElement||r.target).closest?.('[data-lingo-ui]')))) S.dirty=true;
 });
 S.observe=function(){S.observer.observe(document.body,{childList:true,subtree:true,characterData:true});};
 S.poll=function(){
   const cmd=S.cmd || S.commands.shift() || '';S.cmd='';
   if(S.active&&!S.paused&&(S.mode!=='original'||S.languagePending)&&S.dirty) S.scan(2000);
   const indices=[],texts=[],revisions=[];
   if(S.active&&!S.paused&&(S.mode!=='original'||S.languagePending)) S.entries.forEach((e,i)=>{if(!e.translation&&e.node.isConnected&&texts.length<80){indices.push(i);texts.push(e.source.trim());revisions.push(e.revision);}});
   if(S.languagePending&&S.active&&!S.paused&&!texts.length){S.languagePending=false;S.translationStatus();}
   return JSON.stringify({cmd,url:location.href,ticket:S.ticket,active:S.active,mode:S.mode,targetLanguage:S.targetLanguage||null,languagePending:!!S.languagePending,autoTranslate:S.autoTranslate ?? null,indices,texts,revisions});
 };
 S.initializeLanguage=function(code){
   if(!S.targetLanguage&&S.languages.some(l=>l.code===code))S.targetLanguage=code;
   S.syncToolbar();
 };
 S.changeLanguage=function(code){
   if(!S.languages.some(l=>l.code===code) || (S.targetLanguage===code&&!S.languageError&&!['failed','cancelled'].includes(S.status?.phase)))return;
   S.observer.disconnect();S.entries.forEach(e=>{reset(e);e.translation='';});
   S.targetLanguage=code;S.initialPending=false;S.languagePending=true;S.languageError='';S.paused=false;S.active=true;
   S.ticket='language-'+Date.now()+'-'+Math.random().toString(36).slice(2);
   if(S.tip)S.tip.style.display='none';
   S.enqueue('language:'+code);S.observe();S.setStatus('translating','正在翻译为'+S.languages.find(l=>l.code===code).name+'…','正在连接翻译服务');
 };
 S.failLanguage=function(message){S.languagePending=false;S.languageError=message;S.paused=true;S.setStatus('failed','翻译失败',message);};
 S.setMode=function(mode){
   if(!['original','inline','replace','hover','blockquote','blur'].includes(mode))return;
   S.observer.disconnect();S.entries.forEach(reset);S.mode=mode;S.entries.forEach(render);
   if(S.tip)S.tip.style.display='none';
   S.observe();S.syncToolbar();
 };
 S.hideToolbar=function(){
   S.clearCollapseTimer();
   S.minimized=false;S.pinnedOpen=false;S.hoveringBar=false;
   if(S.bar)S.bar.remove();S.bar=null;S.ui=null;
   if(S.outsideHandler)document.removeEventListener('pointerdown',S.outsideHandler,true);
   if(S.keyHandler)document.removeEventListener('keydown',S.keyHandler,true);
 };
 S.setSiteAuto=function(enabled){S.autoTranslate=!!enabled;S.syncToolbar();};
 S.syncToolbar=function(){
   if(!S.ui)return;
   const strip=S.ui.querySelector('.strip'), miniWrap=S.ui.querySelector('.mini-wrap'), row=S.ui.querySelector('.status');
   const minimized=!!S.minimized;
   strip.hidden=minimized;
   miniWrap.hidden=!minimized;
   if(S.bar){
     if(S.customPos){
       const x=Math.max(8,Math.min(S.customPos.x,innerWidth-(S.bar.offsetWidth||160)-8));
       const y=Math.max(8,Math.min(S.customPos.y,innerHeight-(S.bar.offsetHeight||40)-8));
       S.bar.style.left=x+'px';S.bar.style.top=y+'px';S.bar.style.right='auto';S.bar.style.transform='none';
     }else if(minimized){S.bar.style.left='auto';S.bar.style.right='12px';S.bar.style.top='10px';S.bar.style.transform='none';}
     else{S.bar.style.left='50%';S.bar.style.right='auto';S.bar.style.top='10px';S.bar.style.transform='translateX(-50%)';}
   }
   const language=S.ui.querySelector('[data-action="target-language"]');
   language.value=S.targetLanguage||'';
   language.title='目标语言：'+(S.languages.find(l=>l.code===S.targetLanguage)?.name||'选择语言')+'。切换后重新翻译当前网页。';
   const status=S.status, retry=S.ui.querySelector('[data-action="language-status"]');
   row.hidden=minimized || !status;row.dataset.phase=status?.phase||'';
   const running=status&&['reading','translating','applying'].includes(status.phase);
   row.setAttribute('aria-busy',String(!!running));
   S.ui.querySelector('.status-text').textContent=status?.text||'';
   row.title=status?.detail||'';
   const detail=S.ui.querySelector('.status-detail');detail.textContent=status?.detail||'';detail.hidden=status?.phase!=='failed'||!status.detail;
   const icon=S.ui.querySelector('.status-icon');icon.textContent=running?'':status?.phase==='done'?'✓':status?.phase==='failed'?'!':'−';
   icon.classList.toggle('spinning',!!running);
   retry.hidden=!status||!['failed','cancelled'].includes(status.phase);retry.textContent=status?.phase==='cancelled'?'重新翻译':'重试';
   retry.title='重新翻译当前网页';retry.disabled=false;
   const meter=S.ui.querySelector('progress');meter.hidden=!running;
   if(status?.fraction!=null)meter.value=Math.min(1,Math.max(0,status.fraction));else meter.removeAttribute('value');
   S.ui.querySelectorAll('[data-mode]').forEach(b=>{
     const selected=b.dataset.mode===S.mode || (b.dataset.mode==='inline'&&S.mode==='blockquote');
     b.setAttribute('aria-pressed',String(selected));
   });
   const pause=S.ui.querySelector('[data-action="pause"]');
   pause.textContent=S.paused?'继续新增':'暂停新增';
   pause.setAttribute('aria-pressed',String(S.paused));
   const auto=S.ui.querySelector('[data-action="auto"]');
   auto.setAttribute('aria-checked',String(!!S.autoTranslate));
   auto.querySelector('.check').textContent=S.autoTranslate?'开':'关';
   const miniDot=S.ui.querySelector('.mini-dot');if(miniDot)miniDot.dataset.phase=status?.phase||'';
   const miniMode=S.ui.querySelector('.mini-mode');
   if(miniMode)miniMode.textContent=({original:'原文',hover:'悬停',inline:'双语',blockquote:'双语',blur:'模糊',replace:'译文'})[S.mode]||'译文';
 };
 S.toolbar=function(){
   if(S.bar)return;
   const bar=document.createElement('div');S.bar=bar;bar.setAttribute('data-lingo-ui','');
   bar.addEventListener('mouseenter',()=>{S.hoveringBar=true;});
   bar.addEventListener('mouseleave',()=>{S.hoveringBar=false;});
   Object.assign(bar.style,{all:'initial',position:'fixed',top:'10px',left:'50%',transform:'translateX(-50%)',zIndex:'2147483647',width:'max-content',maxWidth:'calc(100vw - 16px)',colorScheme:'light dark',font:'13px -apple-system,BlinkMacSystemFont,sans-serif',color:'#1d1d1f'});
   const ui=S.ui=bar.attachShadow({mode:'open'});
   const style=document.createElement('style');
   style.textContent=[
     ':host{--bg:rgba(255,255,255,0.82);--bg-elev:rgba(255,255,255,0.88);--border:rgba(0,0,0,0.09);--fg:#1d1d1f;--muted:#6e6e73;--accent:#007aff;--accent-soft:rgba(0,122,255,0.11);--seg-bg:rgba(118,118,128,0.12);--seg-active:#ffffff;--hover:rgba(0,0,0,0.055);--shadow:0 8px 28px rgba(0,0,0,0.12),0 1px 2px rgba(0,0,0,0.06);--warn:#c9511f;--ok:#248a3d;font:13px -apple-system,BlinkMacSystemFont,sans-serif;color:var(--fg)}',
     '@media(prefers-color-scheme:dark){:host{--bg:rgba(38,38,42,0.82);--bg-elev:rgba(44,44,48,0.90);--border:rgba(255,255,255,0.14);--fg:#f5f5f7;--muted:#a1a1a6;--accent:#0a84ff;--accent-soft:rgba(10,132,255,0.18);--seg-bg:rgba(118,118,128,0.24);--seg-active:rgba(99,99,102,0.88);--hover:rgba(255,255,255,0.09);--shadow:0 10px 30px rgba(0,0,0,0.42),0 1px 2px rgba(0,0,0,0.25);--warn:#ff9f0a;--ok:#30d158}}',
     '*{box-sizing:border-box}[hidden]{display:none!important}',
     '.strip{display:flex;flex-wrap:wrap;justify-content:center;align-items:center;gap:5px;padding:4px 7px;max-width:calc(100vw - 16px);background:var(--bg);backdrop-filter:blur(20px) saturate(180%);-webkit-backdrop-filter:blur(20px) saturate(180%);border:1px solid var(--border);border-radius:12px;box-shadow:var(--shadow)}',
     '.mini-wrap{display:flex;align-items:center;gap:2px;padding:3px 4px 3px 8px;background:var(--bg);backdrop-filter:blur(20px) saturate(180%);-webkit-backdrop-filter:blur(20px) saturate(180%);border:1px solid var(--border);border-radius:999px;box-shadow:var(--shadow);opacity:0.86;transition:opacity .15s ease}.mini-wrap:hover{opacity:1}',
     '.mini-pill{display:flex;align-items:center;gap:6px;padding:2px 6px 2px 2px;font-size:12px;font-weight:600;color:var(--fg);border-radius:999px}',
     '.mini-dot{width:7px;height:7px;border-radius:50%;background:var(--accent);flex-shrink:0}.mini-dot[data-phase=done]{background:var(--ok)}.mini-dot[data-phase=failed]{background:var(--warn)}',
     '.mini-mode{font-weight:500;color:var(--muted);font-size:11px}',
     '.mini-close{font-size:13px;padding:2px 6px;border-radius:999px;color:var(--muted)}',
     '.status{margin:5px 6px 0;padding:6px 10px;background:var(--bg-elev);backdrop-filter:blur(20px) saturate(180%);-webkit-backdrop-filter:blur(20px) saturate(180%);border:1px solid var(--border);border-radius:10px;box-shadow:0 4px 14px rgba(0,0,0,0.08);font-size:11px;color:var(--muted)}.status-line{display:flex;align-items:center;gap:6px;min-height:20px}.status-text{flex:1;min-width:120px;overflow-wrap:anywhere}.status-icon{color:var(--accent);width:12px;text-align:center;flex-shrink:0}.spinning{height:12px;border:1.5px solid var(--accent-soft);border-top-color:var(--accent);border-radius:50%;animation:spin .8s linear infinite}.status[data-phase=done] .status-icon{color:var(--ok)}.status[data-phase=failed]{color:var(--warn)}.status-detail{margin-top:4px;max-height:54px;overflow:auto;line-height:1.5;overflow-wrap:anywhere;white-space:pre-wrap}.status progress{display:block;width:100%;height:3px;margin-top:5px;accent-color:var(--accent)}.status button{font-size:11px;padding:2px 7px;color:var(--accent);background:var(--accent-soft)}.status button:hover{filter:brightness(0.95)}.status .quick{color:var(--fg);background:var(--hover)}.status .quick[aria-pressed=true]{background:var(--accent-soft);color:var(--accent)}.status .auto{display:flex;align-items:center;gap:4px}.status .check{order:initial;margin:0;width:22px}@keyframes spin{to{transform:rotate(360deg)}}@media(prefers-reduced-motion:reduce){.spinning{animation:none}}',
     '.brand{font-size:12px;font-weight:600;color:var(--accent);padding:0 4px;cursor:grab;user-select:none}',
     '.grip{display:flex;align-items:center;gap:2px;padding:4px 3px;color:var(--muted);opacity:0.65;cursor:grab;user-select:none;font-size:11px;letter-spacing:-1px}',
     '.strip{cursor:default}',
     '.language{display:flex;align-items:center;gap:2px}.target-language{font:inherit;color:var(--accent);background:var(--accent-soft);border:0;border-radius:7px;padding:4px 6px;max-width:104px;height:28px;cursor:pointer}',
     '.modes{display:flex;gap:1px;padding:2px;background:var(--seg-bg);border-radius:8px}',
     'button{border:0;margin:0;padding:4px 8px;border-radius:6px;background:transparent;color:inherit;font:inherit;line-height:18px;white-space:nowrap;cursor:pointer;transition:background-color .12s ease}',
     'button:hover{background:var(--hover)}button:focus-visible{outline:2px solid var(--accent);outline-offset:1px}',
     '.modes button[aria-pressed=true]{background:var(--seg-active);color:var(--fg);font-weight:500;box-shadow:0 1px 3px rgba(0,0,0,0.14)}',
     '.summary{color:var(--accent);font-weight:500}.minimize{font-size:15px;padding:4px 7px;color:var(--muted)}.close{font-size:16px;padding:4px 7px;color:var(--muted)}',
     '.check{order:1;margin-left:auto;width:28px;text-align:center;border-radius:5px;background:var(--seg-bg);color:var(--muted);font-size:11px}[aria-checked=true] .check{color:var(--accent);background:var(--accent-soft)}.caption{padding:6px 10px 8px;color:var(--muted);font-size:11px;line-height:1.5}',
     '@media(max-width:540px){.brand{display:none}.strip{gap:3px;padding:5px}.strip button{padding:5px 6px;font-size:12px}.target-language{font-size:12px;max-width:88px}}',
     '@media(max-width:480px){.modes{order:1;flex:0 0 100%;justify-content:center}.strip button{padding:4px 6px}}'
   ].join('\n');
   ui.appendChild(style);
   const miniWrap=document.createElement('div');miniWrap.className='mini-wrap';miniWrap.hidden=true;ui.appendChild(miniWrap);
   const miniPill=document.createElement('button');miniPill.type='button';miniPill.className='mini-pill';miniPill.dataset.action='expand';miniPill.title='点击展开控制条，按住可拖动位置';
   const miniDot=document.createElement('span');miniDot.className='mini-dot';miniDot.setAttribute('aria-hidden','true');miniPill.appendChild(miniDot);
   const miniBrand=document.createElement('span');miniBrand.textContent='LingoOS';miniPill.appendChild(miniBrand);
   const miniMode=document.createElement('span');miniMode.className='mini-mode';miniMode.textContent='译文';miniPill.appendChild(miniMode);
   miniPill.addEventListener('click',()=>act('expand'));miniWrap.appendChild(miniPill);
   const miniClose=document.createElement('button');miniClose.type='button';miniClose.className='mini-close';miniClose.textContent='×';miniClose.dataset.action='close';miniClose.title='隐藏控制条，保留当前译文';miniClose.setAttribute('aria-label','隐藏翻译控制条');
   miniClose.addEventListener('click',()=>act('close'));miniWrap.appendChild(miniClose);
   const strip=document.createElement('div');strip.className='strip';strip.setAttribute('role','toolbar');strip.setAttribute('aria-label','LingoOS 网页翻译');ui.appendChild(strip);
   const grip=document.createElement('span');grip.className='grip';grip.textContent='⋮⋮';grip.title='按住拖动控制条位置';grip.setAttribute('aria-hidden','true');strip.appendChild(grip);
   const logo=document.createElement('span');logo.className='brand';logo.textContent='LingoOS';logo.title='按住拖动控制条位置';strip.appendChild(logo);
   function attachDrag(handle){
     handle.addEventListener('pointerdown',e=>{
       if(e.button!==0) return;
       if(e.target.closest('button,select,option') && !e.target.closest('.mini-pill')) return;
       const rect=bar.getBoundingClientRect(), sx=e.clientX, sy=e.clientY;
       let moved=false;
       handle.style.cursor='grabbing';
       function onMove(ev){
         const dx=ev.clientX-sx, dy=ev.clientY-sy;
         if(!moved && Math.hypot(dx,dy)<4) return;
         moved=true;
         S.suppressExpandClick=true;
         const x=Math.max(8,Math.min(rect.left+dx,innerWidth-bar.offsetWidth-8));
         const y=Math.max(8,Math.min(rect.top+dy,innerHeight-bar.offsetHeight-8));
         S.customPos={x,y};
         Object.assign(bar.style,{left:x+'px',top:y+'px',right:'auto',transform:'none'});
       }
       function onUp(){
         handle.style.cursor='';
         window.removeEventListener('pointermove',onMove,true);
         window.removeEventListener('pointerup',onUp,true);
         window.removeEventListener('pointercancel',onUp,true);
         if(moved) setTimeout(()=>{S.suppressExpandClick=false;},0);
       }
       window.addEventListener('pointermove',onMove,true);
       window.addEventListener('pointerup',onUp,true);
       window.addEventListener('pointercancel',onUp,true);
     });
   }
   attachDrag(strip);attachDrag(miniWrap);
   const languageGroup=document.createElement('div');languageGroup.className='language';strip.appendChild(languageGroup);
   const language=document.createElement('select');language.className='target-language';language.dataset.action='target-language';language.setAttribute('aria-label','目标语言');
   const placeholder=document.createElement('option');placeholder.value='';placeholder.textContent='目标语言';placeholder.disabled=true;language.appendChild(placeholder);
   S.languages.forEach(l=>{const option=document.createElement('option');option.value=l.code;option.textContent=l.name;language.appendChild(option);});
   language.addEventListener('change',()=>S.changeLanguage(language.value));languageGroup.appendChild(language);
   const modes=document.createElement('div');modes.className='modes';modes.setAttribute('role','group');modes.setAttribute('aria-label','原网页翻译显示方式');strip.appendChild(modes);
   function button(parent,label,action,title){
     const b=document.createElement('button');b.type='button';b.textContent=label;b.dataset.action=action;b.title=title||label;
     b.addEventListener('click',()=>act(action));parent.appendChild(b);return b;
   }
   [['original','原文','在当前网页查看原文，随时可切回译文'],['hover','悬停','保留网页原文，鼠标移到文字上查看译文'],['inline','双语','在原网页同时显示原文和译文'],['blur','模糊','在原文旁显示模糊译文，鼠标划过或点击清晰显示'],['replace','译文','将译文直接显示在原网页，保留网页布局']].forEach(([mode,label,title])=>{
     const b=button(modes,label,'mode:'+mode,title);b.dataset.mode=mode;
   });
   button(strip,'总结','summary','总结当前网页，在旁侧查看结果').className='summary';
   const minimize=button(strip,'−','minimize','缩小为角落小胶囊（点击可随时展开）');minimize.className='minimize';minimize.setAttribute('aria-label','缩小翻译控制条');
   const close=button(strip,'×','close','隐藏控制条，保留当前页面显示');close.className='close';close.setAttribute('aria-label','隐藏翻译控制条');
   const status=document.createElement('div');status.className='status';status.hidden=true;status.setAttribute('role','status');status.setAttribute('aria-live','polite');status.setAttribute('aria-atomic','true');ui.appendChild(status);
   const statusLine=document.createElement('div');statusLine.className='status-line';status.appendChild(statusLine);
   const statusIcon=document.createElement('span');statusIcon.className='status-icon';statusIcon.setAttribute('aria-hidden','true');statusLine.appendChild(statusIcon);
   const statusText=document.createElement('span');statusText.className='status-text';statusLine.appendChild(statusText);
   button(statusLine,'重试','language-status');
   const pause=button(statusLine,'暂停新增','pause','已有译文保留，只暂停后续新增内容');pause.className='quick';
   const auto=button(statusLine,'','auto','设置这个网站下次是否自动翻译');auto.className='quick auto';auto.setAttribute('role','switch');
   const autoLabel=document.createElement('span');autoLabel.textContent='网站自动';auto.appendChild(autoLabel);
   const check=document.createElement('span');check.className='check';check.setAttribute('aria-hidden','true');auto.appendChild(check);
   const statusDetail=document.createElement('div');statusDetail.className='status-detail';status.appendChild(statusDetail);
   const progress=document.createElement('progress');progress.max=1;progress.setAttribute('aria-label','翻译进度');status.appendChild(progress);
   function act(action){
     if(action==='close'){S.hideToolbar();return;}
     if(action==='minimize'){S.setMinimized(true,true);return;}
     if(action==='expand'){if(S.suppressExpandClick)return;S.setMinimized(false,true);return;}
     if(action.startsWith('mode:'))S.setMode(action.slice(5));
     else if(action==='pause'){S.paused=!S.paused;if(S.active&&!S.initialPending)S.translationStatus();S.syncToolbar();}
     else if(action==='auto'){S.autoTranslate=!S.autoTranslate;S.enqueue(S.autoTranslate?'auto:on':'auto:off');S.syncToolbar();}
     else if(action==='summary'){S.enqueue('summary');S.setMinimized(true,false);}
     else if(action==='language-status'){if(S.active)S.changeLanguage(S.targetLanguage);else {S.setStatus('reading','正在重新读取网页…');S.enqueue('retry');}}
   }
   document.documentElement.appendChild(bar);S.syncToolbar();
 };
 S.hover=function(e){
   if(S.mode!=='hover'||!S.active) {if(S.tip)S.tip.style.display='none';return;}
   const items=S.entries.filter(x=>x.translation&&x.node.parentElement===e.target);
   if(!items.length){if(S.tip)S.tip.style.display='none';return;}
   if(!S.tip){S.tip=document.createElement('div');S.tip.setAttribute('data-lingo-ui','');Object.assign(S.tip.style,{position:'fixed',zIndex:'2147483647',maxWidth:'360px',padding:'10px 14px',borderRadius:'10px',font:'13px -apple-system,BlinkMacSystemFont,sans-serif',pointerEvents:'none',backdropFilter:'blur(18px) saturate(180%)',webkitBackdropFilter:'blur(18px) saturate(180%)',boxShadow:'0 6px 20px rgba(0,0,0,0.16)'});document.documentElement.appendChild(S.tip);}
   const dark=window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
   S.tip.style.background=dark?'rgba(38,38,42,0.88)':'rgba(255,255,255,0.90)';
   S.tip.style.color=dark?'#f5f5f7':'#1d1d1f';
   S.tip.style.border=dark?'1px solid rgba(255,255,255,0.14)':'1px solid rgba(0,0,0,0.10)';
   S.tip.textContent=items.map(x=>x.translation).join(' ');S.tip.style.display='block';
   S.tip.style.left=Math.max(8,Math.min(e.clientX+12,innerWidth-380))+'px';S.tip.style.top=Math.max(8,Math.min(e.clientY+20,innerHeight-S.tip.offsetHeight-8))+'px';
 };
 // Version 2's anonymous listener already calls S.hover; reuse it during a live upgrade.
 if(!legacyHover){S.hoverHandler=e=>S.hover(e);document.addEventListener('mousemove',S.hoverHandler);}
 if(S.active)S.observe();
 if(wasVisible)S.toolbar();
})();
"""#.replacingOccurrences(of: "__LINGO_LANGUAGE_OPTIONS__", with: languageOptionsJSON)
    static func prepare(ticket: String, target: String, style: InjectStyle) -> String {
        let payload = try! JSONSerialization.data(withJSONObject: ["ticket": ticket, "target": target, "style": style.rawValue]).base64EncodedString()
        return install + "\n(function(){const decode=\(ScriptEscape.jsB64Decode),p=JSON.parse(decode('\(payload)'));return window.__lingo.prepare(p.ticket,p.target,p.style);})()"
    }
    static func status(_ phase: String, text: String, detail: String = "", fraction: Double? = nil,
                       url: String, ticket: String, progressOnly: Bool = false) -> String {
        var payload: [String: Any] = ["phase": phase, "text": text, "detail": detail, "url": url, "ticket": ticket, "progressOnly": progressOnly]
        if let fraction { payload["fraction"] = fraction }
        let encoded = try! JSONSerialization.data(withJSONObject: payload).base64EncodedString()
        return "(function(){const decode=\(ScriptEscape.jsB64Decode);if(window.__lingo)window.__lingo.updateStatus(JSON.parse(decode('\(encoded)')));return 'ok';})()"
    }
    static func collect(max: Int, ticket: String) -> String {
        install + "\nwindow.__lingo.collect(\(max), '\(ticket)')"
    }
    static func apply(payloadB64: String) -> String {
        "(function(){if(!window.__lingo)return JSON.stringify({error:'页面已切换'});var decode=\(ScriptEscape.jsB64Decode);return window.__lingo.apply(JSON.parse(decode('\(payloadB64)')));})()"
    }
    static let poll = "if(window.__lingo){\n" + install + "\n}\nwindow.__lingo ? window.__lingo.poll() : JSON.stringify({url:location.href,active:false})"
    static func updateSiteAuto(_ enabled: Bool, url: String) -> String {
        "(function(){const decode=\(ScriptEscape.jsB64Decode);if(window.__lingo && location.href===decode('\(ScriptEscape.base64Payload(url))'))window.__lingo.setSiteAuto(\(enabled ? "true" : "false"));return 'ok';})()"
    }
    static func initializeLanguage(_ code: String, url: String) -> String {
        "(function(){const decode=\(ScriptEscape.jsB64Decode);if(window.__lingo && location.href===decode('\(ScriptEscape.base64Payload(url))'))window.__lingo.initializeLanguage(decode('\(ScriptEscape.base64Payload(code))'));return 'ok';})()"
    }
    static func languageFailure(_ message: String, url: String, ticket: String) -> String {
        "(function(){const decode=\(ScriptEscape.jsB64Decode);if(window.__lingo && location.href===decode('\(ScriptEscape.base64Payload(url))') && window.__lingo.ticket===decode('\(ScriptEscape.base64Payload(ticket))'))window.__lingo.failLanguage(decode('\(ScriptEscape.base64Payload(message))'));return 'ok';})()"
    }
    static let restore = "window.__lingo ? window.__lingo.restore() : 'none'"
    static let toolbar = "window.__lingo && window.__lingo.toolbar(); 'ok'"
    static func reopenIfTranslated(target: String, style: InjectStyle) -> String {
        let payload = try! JSONSerialization.data(withJSONObject: ["target": target, "style": style.rawValue]).base64EncodedString()
        return """
        (function(){
          if(!window.__lingo) return JSON.stringify({reopened:false});
          const S=window.__lingo;
          const decode=\(ScriptEscape.jsB64Decode),p=JSON.parse(decode('\(payload)'));
          if(!S.active || S.url!==location.href || S.targetLanguage!==p.target) return JSON.stringify({reopened:false});
          const done=S.entries.filter(e=>e.node.isConnected && e.translation).length;
          if(!done) return JSON.stringify({reopened:false});
          S.paused=false;
          if(S.mode==='original' && p.style && p.style!=='original') S.setMode(p.style);
          S.minimized=false; S.pinnedOpen=true;
          if(S.toolbar) S.toolbar();
          if(S.syncToolbar) S.syncToolbar();
          if(S.translationStatus) S.translationStatus();
          return JSON.stringify({reopened:true,count:done,url:location.href});
        })()
        """
    }
}
