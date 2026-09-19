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
 S.setStatus=function(phase,text,detail='',fraction=null){
   S.status={phase,text,detail,fraction};S.syncToolbar();
 };
 S.prepare=function(ticket,code,mode){
   S.observer.disconnect();
   if(code!==S.targetLanguage)S.entries.forEach(e=>{reset(e);e.translation='';});
   S.ticket=ticket;S.url=location.href;S.preparedTicket=ticket;S.initialPending=true;
   S.targetLanguage=code;S.active=false;S.paused=false;S.languagePending=false;S.languageError='';S.commands=[];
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
   S.hideToolbar(); if(S.tip){S.tip.remove();S.tip=null;}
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
   if(!['original','inline','replace','hover','blockquote'].includes(mode))return;
   S.observer.disconnect();S.entries.forEach(reset);S.mode=mode;S.entries.forEach(render);
   if(S.tip)S.tip.style.display='none';
   S.observe();S.syncToolbar();
 };
 S.hideToolbar=function(){
   if(S.bar)S.bar.remove();S.bar=null;S.ui=null;
   if(S.outsideHandler)document.removeEventListener('pointerdown',S.outsideHandler,true);
   if(S.keyHandler)document.removeEventListener('keydown',S.keyHandler,true);
 };
 S.setSiteAuto=function(enabled){S.autoTranslate=!!enabled;S.syncToolbar();};
 S.syncToolbar=function(){
   if(!S.ui)return;
   const language=S.ui.querySelector('[data-action="target-language"]');
   language.value=S.targetLanguage||'';
   language.title='目标语言：'+(S.languages.find(l=>l.code===S.targetLanguage)?.name||'选择语言')+'。切换后重新翻译当前网页。';
   const status=S.status, row=S.ui.querySelector('.status'), retry=S.ui.querySelector('[data-action="language-status"]');
   row.hidden=!status;row.dataset.phase=status?.phase||'';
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
 };
 S.toolbar=function(){
   if(S.bar)return;
   const bar=document.createElement('div');S.bar=bar;bar.setAttribute('data-lingo-ui','');
   Object.assign(bar.style,{all:'initial',position:'fixed',top:'10px',left:'50%',transform:'translateX(-50%)',zIndex:'2147483647',width:'max-content',maxWidth:'calc(100vw - 16px)',colorScheme:'light',font:'13px -apple-system,BlinkMacSystemFont,sans-serif',color:'#292b39'});
   const ui=S.ui=bar.attachShadow({mode:'open'});
   const style=document.createElement('style');
   style.textContent=[
     ':host{font:13px -apple-system,BlinkMacSystemFont,sans-serif;color:#292b39}',
     '*{box-sizing:border-box}[hidden]{display:none!important}',
     '.strip{display:flex;flex-wrap:wrap;justify-content:center;align-items:center;gap:7px;padding:5px 8px;max-width:calc(100vw - 16px);background:#fff;border:1px solid #e4e5ef;border-radius:12px;box-shadow:0 4px 18px #00000014}',
     '.status{margin:4px 6px 0;padding:6px 9px;background:#fffffff5;border:1px solid #e4e5ef;border-radius:9px;box-shadow:0 2px 8px #00000008;font-size:11px;color:#656574}.status-line{display:flex;align-items:center;gap:6px;min-height:20px}.status-text{flex:1;min-width:120px;overflow-wrap:anywhere}.status-icon{color:#625de7;width:12px;text-align:center;flex-shrink:0}.spinning{height:12px;border:1.5px solid #dddaf9;border-top-color:#625de7;border-radius:50%;animation:spin .8s linear infinite}.status[data-phase=done] .status-icon{color:#249370}.status[data-phase=failed]{color:#ad5028}.status-detail{margin-top:4px;max-height:54px;overflow:auto;line-height:1.5;overflow-wrap:anywhere;white-space:pre-wrap}.status progress{display:block;width:100%;height:3px;margin-top:5px;accent-color:#625de7}.status button{font-size:11px;padding:2px 6px;color:#625de7;background:#f4f3fb}.status button:hover{background:#eae8fb}.status .quick[aria-pressed=true]{background:#efedff;color:#554fdd}.status .auto{display:flex;align-items:center;gap:4px}.status .check{order:initial;margin:0;width:22px}@keyframes spin{to{transform:rotate(360deg)}}@media(prefers-reduced-motion:reduce){.spinning{animation:none}}',
     '.brand{font-size:12px;font-weight:650;color:#625de7;padding:0 3px}',
     '.language{display:flex;align-items:center;gap:2px}.target-language{font:inherit;color:#554fdd;background:#f3f2fd;border:0;border-radius:7px;padding:4px 5px;max-width:110px;height:28px;cursor:pointer}',
     '.modes{display:flex;gap:1px;padding:1px;background:#f3f3f8;border-radius:8px}',
     'button{border:0;margin:0;padding:4px 8px;border-radius:6px;background:transparent;color:inherit;font:inherit;line-height:18px;white-space:nowrap;cursor:pointer}',
     'button:hover{background:#efeff8}button:focus-visible{outline:2px solid #7771ed;outline-offset:1px}',
     '.modes button[aria-pressed=true]{background:white;color:#554fdd;box-shadow:0 1px 4px #00000014}',
     '.summary{color:#554fdd}.close{font-size:18px;padding:4px 7px;color:#777a87}',
     '.check{order:1;margin-left:auto;width:28px;text-align:center;border-radius:6px;background:#f0f0f4;color:#777986;font-size:11px}[aria-checked=true] .check{color:#625de7;background:#efedff}.caption{padding:6px 10px 8px;color:#858793;font-size:11px;line-height:1.5}',
     '@media(max-width:540px){.brand{display:none}.strip{gap:3px;padding:5px}.strip button{padding:5px 6px;font-size:12px}.target-language{font-size:12px;max-width:88px}}',
     '@media(max-width:480px){.modes{order:1;flex:0 0 100%;justify-content:center}.strip button{padding:4px 6px}}'
   ].join('\n');
   ui.appendChild(style);
   const strip=document.createElement('div');strip.className='strip';strip.setAttribute('role','toolbar');strip.setAttribute('aria-label','LingoOS 网页翻译');ui.appendChild(strip);
   const logo=document.createElement('span');logo.className='brand';logo.textContent='LingoOS';strip.appendChild(logo);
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
   [['original','查看原文','在当前网页查看原文，随时可切回译文'],['hover','悬停看译文','保留网页原文，鼠标移到文字上查看译文'],['inline','双语对照','在原网页同时显示原文和译文'],['replace','整页翻译','将译文直接显示在原网页，保留网页布局']].forEach(([mode,label,title])=>{
     const b=button(modes,label,'mode:'+mode,title);b.dataset.mode=mode;
   });
   button(strip,'总结','summary','总结当前网页，在旁侧查看结果').className='summary';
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
     if(action.startsWith('mode:'))S.setMode(action.slice(5));
     else if(action==='pause'){S.paused=!S.paused;if(S.active&&!S.initialPending)S.translationStatus();S.syncToolbar();}
     else if(action==='auto'){S.autoTranslate=!S.autoTranslate;S.enqueue(S.autoTranslate?'auto:on':'auto:off');S.syncToolbar();}
     else if(action==='summary')S.enqueue('summary');
     else if(action==='language-status'){if(S.active)S.changeLanguage(S.targetLanguage);else {S.setStatus('reading','正在重新读取网页…');S.enqueue('retry');}}
   }
   document.documentElement.appendChild(bar);S.syncToolbar();
 };
 S.hover=function(e){
   if(S.mode!=='hover'||!S.active) {if(S.tip)S.tip.style.display='none';return;}
   const items=S.entries.filter(x=>x.translation&&x.node.parentElement===e.target);
   if(!items.length){if(S.tip)S.tip.style.display='none';return;}
   if(!S.tip){S.tip=document.createElement('div');S.tip.setAttribute('data-lingo-ui','');Object.assign(S.tip.style,{position:'fixed',zIndex:'2147483647',maxWidth:'360px',padding:'10px 14px',background:'#24243b',color:'#fff',borderRadius:'10px',font:'13px -apple-system,sans-serif',pointerEvents:'none',boxShadow:'0 4px 16px #0003'});document.documentElement.appendChild(S.tip);}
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
}
