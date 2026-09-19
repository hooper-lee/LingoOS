import Foundation

/// All JavaScript that gets injected into browsers.
///
/// Written with Swift *raw* multiline strings (`#"""..."""#`) so JS regex escapes such as `\s`
/// survive untouched.
///
/// ## Extraction algorithm
///
/// A single depth-first walk assigns every piece of visible prose to exactly one block:
///
/// * `ownText(el)` collects the text of `el` **excluding** any subtree rooted at a block-level
///   descendant. Inline markup (`span`, `a`, `b`, `em`, custom inline elements…) is folded in.
/// * The walk then recurses into every child, so each block-level element contributes its own
///   text and its block-level descendants contribute theirs.
///
/// This gives document order with no duplication and no giant merged blobs, and it handles all of:
///
/// * classic article markup (`<p>`, `<h2>`, `<li>`, `<td>`, `<blockquote>`)
/// * nested lists — `<li>A<ul><li>B</li></ul></li>` yields "A" then "B", not "A B" plus "B"
/// * table-based layouts (Hacker News) — the outer `<td>` owns no text, so only leaf cells are taken
/// * SPA "div soup" — bare text in `<div>`s is captured, folded with inline children
enum JS {

    /// Elements whose text is folded into the nearest block-level ancestor instead of forming
    /// their own block. Anything *not* in this list is treated as block-level, which makes
    /// custom elements (`<my-card>`) and legacy tags (`<center>`) behave correctly.
    static let inlineSelector = "a,abbr,b,bdi,bdo,br,cite,code,data,del,dfn,em,i,img,input,ins,kbd,"
        + "mark,meter,progress,q,rp,rt,ruby,s,samp,small,span,strong,sub,sup,time,u,var,wbr,font"

    /// Elements that never contain human-readable prose, or that we must not descend into.
    static let skipSelector = "script,style,noscript,svg,template,iframe,canvas,select,datalist,"
        + "option,audio,video,map,object,"
        + "[role=menu],[role=menubar],[role=listbox],[role=toolbar],[role=tablist],[aria-hidden=true],[data-lingo-ui]"

    /// Safety valves for pathological pages.
    static let elementVisitBudget = 60_000

    // MARK: - Read-only extraction (panel mode)

    /// Scoped to `<article>` / `<main>` / `[role=main]` when present, so nav and footer noise
    /// stays out of the reading panel. Identical text is de-duplicated.
    ///
    /// Returns `{"v":1,"title":…,"url":…,"lang":…,"blocks":[…],"total":n,"candidates":m}`.
    static func extract(maxBlocks: Int) -> String {
        sharedScript(scopedToRoot: true, markHosts: false, maxBlocks: maxBlocks)
    }

    // MARK: - Bilingual injection

    /// Pass 1 of injection: pick the elements to translate, remember them on `window.__ptNodes`,
    /// and hand their text back to the app. Walks the whole `<body>` and does *not* de-duplicate,
    /// because the returned array must stay index-aligned with the remembered nodes.
    static func collectForInjection(maxBlocks: Int) -> String {
        NativeDOM.collect(max: maxBlocks, ticket: "diagnostic")
    }

    /// Both entry points share one traversal; they differ in scope, de-duplication and whether
    /// the picked elements are remembered for a later write-back.
    private static func sharedScript(scopedToRoot: Bool, markHosts: Bool, maxBlocks: Int) -> String {
        let body = #"""
(function(){
  var INLINE = '__INLINE__';
  var SKIP = '__SKIP__';
  var MAX = __MAX__;
  var BUDGET = __BUDGET__;
  var MARK_HOSTS = __MARK_HOSTS__;
  var DEDUPE = !MARK_HOSTS;

  var inlineSet = {};
  INLINE.split(',').forEach(function(t){ inlineSet[t] = 1; });
  var skipSet = {};
  SKIP.split(',').forEach(function(t){ skipSet[t] = 1; });

  function tagOf(el){ return (el.tagName || '').toLowerCase(); }
  function isSkip(el){ return !!skipSet[tagOf(el)] || el.matches(SKIP); }
  function isBlock(el){ return !inlineSet[tagOf(el)]; }

  // `checkVisibility` is a single native call; fall back to computed style on older engines.
  function hidden(el){
    if(el.checkVisibility){
      try { return !el.checkVisibility({checkOpacity: true, checkVisibilityCSS: true}); } catch(e){}
    }
    var s;
    try { s = getComputedStyle(el); } catch(e){ return true; }
    if(!s) return true;
    return s.display === 'none' || s.visibility === 'hidden' || parseFloat(s.opacity || '1') === 0;
  }

  function clean(s){
    return (s || '').replace(/\u00a0/g, ' ').replace(/\s+/g, ' ').trim();
  }

  // Text belonging to `el` itself: text nodes plus inline descendants, stopping at any
  // block-level descendant (those contribute their own blocks when the walk reaches them).
  function ownText(el){
    var acc = [];
    (function rec(node){
      var kids = node.childNodes;
      for(var i = 0; i < kids.length; i++){
        var c = kids[i];
        if(c.nodeType === 3){ acc.push(c.nodeValue); continue; }
        if(c.nodeType !== 1) continue;
        if(isSkip(c)) continue;
        if(isBlock(c)) continue;
        rec(c);
      }
    })(el);
    return clean(acc.join(' '));
  }

  // Re-entry guard: a second call reports the existing selection instead of re-picking elements.
  if(MARK_HOSTS && window.__ptNodes && window.__ptNodes.length){
    var existing = window.__ptNodes.map(function(n){ return clean(n.__ptOrig || n.innerText || n.textContent); });
    return JSON.stringify({v:1, title:document.title||'', url:location.href,
      lang:(document.documentElement && document.documentElement.lang)||'',
      blocks:existing, total:existing.length, candidates:existing.length, reinject:true});
  }

  var root = document.body;
  if(__SCOPED__){
    root = document.querySelector('article')
        || document.querySelector('main')
        || document.querySelector('[role="main"]')
        || document.body;
  }
  if(!root) root = document.body;

  var out = [], picked = [], seen = {}, candidates = 0, visited = 0;

  function take(text, el){
    if(text.length < 2) return;
    if(DEDUPE && seen[text]) return;
    candidates++;
    if(out.length >= MAX) return;
    seen[text] = 1;
    out.push(text);
    if(el && MARK_HOSTS){ el.__ptHost = true; picked.push(el); }
  }

  function walk(el){
    if(out.length >= MAX || visited >= BUDGET) return;
    visited++;
    if(isSkip(el)) return;
    if(el !== root && hidden(el)) return;

    if(el === root || isBlock(el)){
      var own = ownText(el);
      if(own.length >= 2) take(own, MARK_HOSTS ? el : null);
    }

    var kids = el.children;
    for(var i = 0; i < kids.length; i++) walk(kids[i]);
  }

  walk(root);

  // Fallback for pages that expose nothing through the element tree (canvas-only, exotic markup).
  if(out.length === 0 && document.body){
    var lines = (document.body.innerText || '').split('\n');
    for(var j = 0; j < lines.length && out.length < MAX; j++){
      take(clean(lines[j]), null);
    }
  }

  if(MARK_HOSTS) window.__ptNodes = picked;

  return JSON.stringify({
    v: 1,
    title: document.title || '',
    url: location.href,
    lang: (document.documentElement && document.documentElement.lang) || '',
    blocks: out,
    total: out.length,
    candidates: candidates,
    visited: visited,
    reinject: false
  });
})()
"""#
        return body
            .replacingOccurrences(of: "__INLINE__", with: inlineSelector)
            .replacingOccurrences(of: "__SKIP__", with: skipSelector)
            .replacingOccurrences(of: "__MAX__", with: String(maxBlocks))
            .replacingOccurrences(of: "__BUDGET__", with: String(elementVisitBudget))
            .replacingOccurrences(of: "__MARK_HOSTS__", with: markHosts ? "true" : "false")
            .replacingOccurrences(of: "__SCOPED__", with: scopedToRoot ? "true" : "false")
    }

    static func applyInjection(payloadB64: String) -> String { NativeDOM.apply(payloadB64: payloadB64) }
    static let restore = NativeDOM.restore
}

/// Shape of the JSON the extraction scripts hand back.
struct BrowserExtraction: Decodable {
    let v: Int?
    let title: String?
    let url: String?
    let lang: String?
    let blocks: [String]?
    let total: Int?
    let candidates: Int?
    let visited: Int?
    let reinject: Bool?
    let error: String?
}
