import 'dart:ui';

import '../core/theme.dart';
import '../models/prefs.dart';

/// Injected into every chapter. Handles pagination (CSS columns), progress
/// reporting, tap zones, selection -> highlight ranges, user highlights and
/// the read-aloud fragment highlight.
const readerScript = r'''
(function(){
// A book element with id="ST" also shows up as window.ST, so test for our own marker.
if (window.ST && window.ST.isReader === true) return;
var ST = window.ST = {isReader: true};
var cfg = {scroll:false, columns:'auto', maxCols:2, mt:22, mb:22, ml:22, mr:22, gapPct:0, maxInline:720, maxBlock:1440};
var raOn = false, lpTimer = null, lpFired = false;
var activeId = null, fragList = [], fragSet = {}, hl = [], relayoutTimer = null, repTimer = null, selTimer = null;

function call(n, d){ try { return window.flutter_inappwebview.callHandler(n, d); } catch(e) {} }
function W(){ return window.innerWidth; }
function H(){ return window.innerHeight; }
function cols(){
  var cap = Math.max(1, cfg.maxCols || 2);
  if (cfg.columns === '1') return 1;
  if (cfg.columns === '2') return Math.min(2, cap);
  return Math.min(cap, Math.max(1, Math.floor(W() / 350)));
}
function styleEl(id){
  var s = document.getElementById(id);
  if (!s) { s = document.createElement('style'); s.id = id; (document.head || document.documentElement).appendChild(s); }
  return s;
}
function ensureViewport(){
  if (!document.head || document.querySelector('meta[name=viewport]')) return;
  var m = document.createElement('meta'); m.name = 'viewport';
  m.content = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no';
  document.head.appendChild(m);
}
// Side margins + "additional margin %", with the column width capped by
// maxInline: slack is moved into the margins. Page period must stay exactly
// one viewport wide, so the multi-column gap is always (left + right margin).
function metrics(){
  var w = W(), h = H(), n = cols();
  var ml = cfg.ml, mr = cfg.mr, mt = cfg.mt, mb = cfg.mb;
  var extra = w * (cfg.gapPct || 0) / 200;
  ml += extra; mr += extra;
  var maxI = cfg.maxInline > 0 ? cfg.maxInline : 99999;
  var gap = ml + mr, colw = (w - gap - (n - 1) * gap) / n;
  if (colw > maxI) {
    var g2 = Math.max(0, w / n - maxI), tot = ml + mr;
    ml = tot > 0 ? g2 * ml / tot : g2 / 2;
    mr = g2 - ml;
  }
  var maxB = cfg.maxBlock > 0 ? cfg.maxBlock : 99999;
  if (h - mt - mb > maxB) { var ex = (h - mt - mb - maxB) / 2; mt += ex; mb += ex; }
  return {w: w, h: h, n: n, ml: Math.round(ml), mr: Math.round(mr), mt: Math.round(mt), mb: Math.round(mb)};
}
function layoutCss(){
  var m = metrics(), w = m.w, h = m.h;
  if (cfg.scroll) {
    var maxI = cfg.maxInline > 0 ? cfg.maxInline : 99999;
    return 'html{overflow-x:hidden!important;overflow-y:auto!important;height:auto!important}' +
      'body{margin:0 auto!important;padding:' + m.mt + 'px ' + cfg.mr + 'px ' + m.mb + 'px ' + cfg.ml + 'px!important;width:auto!important;max-width:' + (maxI + cfg.ml + cfg.mr) + 'px!important;box-sizing:border-box!important;height:auto!important}' +
      'img,svg,video{max-width:100%!important;height:auto!important}';
  }
  var cw = w - m.ml - m.mr, ch = h - m.mt - m.mb;
  return 'html{overflow:hidden!important;width:' + w + 'px!important;height:' + h + 'px!important}' +
    'body{margin:' + m.mt + 'px ' + m.mr + 'px ' + m.mb + 'px ' + m.ml + 'px!important;padding:0!important;width:' + cw + 'px!important;max-width:none!important;height:' + ch + 'px!important;' +
    'column-count:' + m.n + '!important;column-gap:' + (m.ml + m.mr) + 'px!important;column-fill:auto!important;box-sizing:content-box!important;position:static!important}' +
    'img,svg,video{max-width:100%!important;max-height:' + ch + 'px!important;object-fit:contain!important;break-inside:avoid!important}';
}
// The scroll range ends at the last column that has text, not at a page
// boundary: it misses the right margin, or a whole column when the last page is
// half filled. The WebView then clamps the scroll to the last page (text pushed
// right and cut off) or the page is not counted at all. An invisible 1px
// element at the far edge of the last page pads the range to whole pages.
function pages(){
  var el = document.getElementById('st-tail');
  if (cfg.scroll) { if (el) el.parentNode.removeChild(el); return 1; }
  if (!el) { el = document.createElement('st-tail'); el.id = 'st-tail'; document.documentElement.appendChild(el); }
  var x = window.scrollX;
  el.style.cssText = 'display:none!important';
  var sw = Math.max(document.documentElement.scrollWidth, document.body ? document.body.scrollWidth : 0);
  // A new page starts one left margin past the boundary; smaller spills don't count.
  var n = Math.max(1, Math.ceil((sw - metrics().ml - 1) / W()));
  el.style.cssText = 'display:block!important;position:absolute!important;top:0!important;left:' + (n * W() - 1) + 'px!important;width:1px!important;height:1px!important;margin:0!important;padding:0!important;visibility:hidden!important;pointer-events:none!important';
  if (window.scrollX !== x) window.scrollTo(x, window.scrollY);
  return n;
}
function curPage(){ return Math.round((window.scrollX || document.documentElement.scrollLeft || 0) / W()); }
function scrollMax(){ return Math.max(0, document.documentElement.scrollHeight - H()); }

ST.progression = function(){
  if (cfg.scroll) { var m = scrollMax(); return m <= 0 ? 0 : Math.min(1, window.scrollY / m); }
  return curPage() / pages();
};
ST.goProg = function(p){
  if (cfg.scroll) { window.scrollTo(0, p < 0 ? scrollMax() : p * scrollMax()); }
  else { var n = pages(); var pg = p < 0 ? n - 1 : Math.min(n - 1, Math.floor(p * n + 1e-6)); window.scrollTo(pg * W(), 0); }
  report();
};
function showEl(el, force){
  var r = el.getBoundingClientRect();
  if (cfg.scroll) {
    var vis = r.top >= 0 && r.bottom <= H();
    if (force || !vis) window.scrollTo(0, Math.max(0, window.scrollY + r.top - H() * 0.25));
  } else {
    var x = r.left + (window.scrollX || 0);
    var pg = Math.max(0, Math.floor((x + 1) / W()));
    pages(); // make sure the last page is fully scrollable
    if (pg !== curPage()) window.scrollTo(pg * W(), 0);
  }
  report();
}
ST.goTo = function(t){
  if (!t) return;
  var el = null;
  if (t.fragment) {
    el = document.getElementById(t.fragment) || document.getElementsByName(t.fragment)[0];
    if (el) { showEl(el, true); return; }
  }
  if (t.domRange && t.domRange.start) {
    try {
      var n = fromInfo(t.domRange.start);
      if (n) { showEl(n.parentElement || n, true); return; }
    } catch(e) {}
  }
  if (typeof t.progression === 'number') ST.goProg(t.progression);
};

function firstVisible(){
  for (var i = 0; i < fragList.length; i++) {
    var el = document.getElementById(fragList[i]);
    if (!el) continue;
    var r = el.getBoundingClientRect();
    if (cfg.scroll ? (r.bottom > 0 && r.top < H()) : (r.left >= -1 && r.left < W() && r.bottom > 0)) return fragList[i];
  }
  return null;
}
// Position in [ids] of the last anchor at or before the current view.
ST.lastAnchor = function(ids){
  var best = 0;
  for (var i = 0; i < ids.length; i++) {
    var el = ids[i] ? (document.getElementById(ids[i]) || document.getElementsByName(ids[i])[0]) : null;
    if (!el) continue;
    var r = el.getBoundingClientRect();
    if (cfg.scroll ? r.top <= H() * 0.4 : r.left < W()) best = i;
  }
  return best;
};
function report(){
  clearTimeout(repTimer);
  repTimer = setTimeout(function(){
    call('progress', {progression: ST.progression(), page: curPage(), pages: pages(), fragment: activeId || firstVisible()});
  }, 120);
}
ST.next = function(){
  if (cfg.scroll) {
    if (window.scrollY >= scrollMax() - 2) { call('edge', 'next'); return; }
    window.scrollBy(0, H() * 0.9); return;
  }
  var p = curPage();
  if (p >= pages() - 1) { call('edge', 'next'); return; }
  window.scrollTo((p + 1) * W(), 0); report();
};
ST.prev = function(){
  if (cfg.scroll) {
    if (window.scrollY <= 2) { call('edge', 'prev'); return; }
    window.scrollBy(0, -H() * 0.9); return;
  }
  var p = curPage();
  if (p <= 0) { call('edge', 'prev'); return; }
  window.scrollTo((p - 1) * W(), 0); report();
};

// ---- style / layout
function applyCss(css, c){
  cfg = c;
  styleEl('st-style').textContent = css;
  styleEl('st-layout').textContent = layoutCss();
}
function restyle(){
  ST.applyPublisherFonts(cfg.ignorePub || []);
  ST.fixDark();
  ST.markDialogue();
  ST.updateRuler();
}
ST.setStyle = function(css, c){
  var p = ST.progression();
  applyCss(css, c);
  restyle();
  requestAnimationFrame(function(){ ST.goProg(p); });
};
function relayout(){
  clearTimeout(relayoutTimer);
  relayoutTimer = setTimeout(function(){
    var p = ST.progression();
    styleEl('st-layout').textContent = layoutCss();
    ST.updateRuler();
    requestAnimationFrame(function(){ ST.goProg(p); });
  }, 200);
}

// ---- book styles that must be rewritten by script, not by CSS
var ffKey = '', ffOrig = [];
function splitFamilies(v){
  var parts = [], depth = 0, cur = '', q = null;
  for (var i = 0; i < v.length; i++) {
    var ch = v.charAt(i);
    if (q) { cur += ch; if (ch === q && v.charAt(i - 1) !== '\\') q = null; continue; }
    if (ch === '"' || ch === "'") { q = ch; cur += ch; continue; }
    if (ch === '(') depth++;
    if (ch === ')') depth--;
    if (ch === ',' && depth === 0) { parts.push(cur); cur = ''; continue; }
    cur += ch;
  }
  parts.push(cur);
  return parts;
}
var GENERIC_VAR = {'serif': '--st-serif', 'sans-serif': '--st-sans', 'monospace': '--st-mono'};
function mapFamilies(v, list){
  var changed = false;
  var out = splitFamilies(v).map(function(p){
    var t = p.trim().toLowerCase();
    if (list.indexOf(t) >= 0 && GENERIC_VAR[t]) { changed = true; return ' var(' + GENERIC_VAR[t] + ')'; }
    return p;
  });
  return changed ? out.join(',') : null;
}
function rewriteRule(r, list){
  var s = r.style; if (!s) return;
  var cur = s.getPropertyValue('font-family');
  if (!cur) return;
  var nv = mapFamilies(cur, list);
  if (nv === null) return;
  var pri = s.getPropertyPriority('font-family');
  ffOrig.push([r, cur, pri]);
  s.setProperty('font-family', nv, pri);
}
function walkRules(rules, list){
  for (var i = 0; i < rules.length; i++) {
    var r = rules[i];
    if (r.type === 5) continue;            // @font-face declares a name, never rewrite it
    rewriteRule(r, list);
    if (r.cssRules) walkRules(r.cssRules, list);
  }
}
// "Ignore publisher font names": a book asking for plain serif / sans-serif /
// monospace gets the reader's own font for that family instead of the system's.
ST.applyPublisherFonts = function(list){
  var key = (list || []).join(',');
  if (key === ffKey) return;
  ffKey = key;
  for (var i = 0; i < ffOrig.length; i++) {
    try { ffOrig[i][0].style.setProperty('font-family', ffOrig[i][1], ffOrig[i][2]); } catch(e) {}
  }
  ffOrig = [];
  if (!list || !list.length) return;
  for (var s = 0; s < document.styleSheets.length; s++) {
    var sh = document.styleSheets[s];
    if (sh.ownerNode && sh.ownerNode.id && sh.ownerNode.id.indexOf('st-') === 0) continue;
    try { walkRules(sh.cssRules, list); } catch(e) {}
  }
  var inl = document.querySelectorAll('[style*="font"]');
  for (var k = 0; k < inl.length; k++) rewriteRule(inl[k], list);
};

// Remember how the book aligned each block *before* our styles are applied, so
// Override Book Layout can still respect centered / right-aligned text.
function classifyBook(){
  var els = document.querySelectorAll('div, p, blockquote, dd'), cls = [], i;
  for (i = 0; i < els.length; i++) {
    var a = getComputedStyle(els[i]).textAlign;
    cls[i] = a === 'center' ? 'aligned-center' : a === 'left' ? 'aligned-left' : a === 'right' ? 'aligned-right' : a === 'justify' ? 'aligned-justify' : null;
  }
  for (i = 0; i < els.length; i++) if (cls[i]) els[i].classList.add(cls[i]);
  var ps = document.querySelectorAll('p');
  for (i = 0; i < ps.length; i++) {
    var f = ps[i].firstChild;
    while (f && f.nodeType === 3 && !f.nodeValue.trim()) f = f.nextSibling;
    if (f && f.nodeType === 1 && (f.localName === 'img' || f.localName === 'svg')) ps[i].classList.add('leading-image');
  }
}

// Dark theme without "Override Book Color": light boxes drawn by the book are
// made transparent and dark text is lifted (brightness mirrored, hue kept).
var fixKey = '';
function parseRgb(v){
  var m = /^rgba?\(\s*([\d.]+)\s*,\s*([\d.]+)\s*,\s*([\d.]+)\s*(?:,\s*([\d.]+)\s*)?\)$/.exec(v || '');
  if (!m) return null;
  var r = +m[1], g = +m[2], b = +m[3];
  return {r: r, g: g, b: b, a: m[4] === undefined ? 1 : +m[4], y: 0.299 * r + 0.587 * g + 0.114 * b};
}
ST.fixDark = function(){
  var key = cfg.fixDark ? String(cfg.bg) : '';
  if (key === fixKey) return;
  fixKey = key;
  var old = document.querySelectorAll('[data-st-fix]'), i;
  for (i = 0; i < old.length; i++) {
    var o = old[i], saved = o.getAttribute('data-st-fix');
    if (saved === '-') o.removeAttribute('style'); else o.setAttribute('style', saved);
    o.removeAttribute('data-st-fix');
  }
  if (!key || !document.body) return;
  var els = document.body.querySelectorAll('*'), todo = [];
  for (i = 0; i < els.length; i++) {
    var el = els[i], tag = el.localName;
    if (tag === 'img' || tag === 'video' || tag === 'audio' || tag === 'canvas') continue;
    var cs = getComputedStyle(el), bg = parseRgb(cs.backgroundColor), fg = parseRgb(cs.color);
    var lightBg = !!(bg && bg.a > 0.3 && bg.y > 170);
    var lift = null;
    if (fg && fg.y < 128) {
      var shift = Math.round(255 - 2 * fg.y);
      lift = 'rgba(' + [fg.r, fg.g, fg.b].map(function(c){ return Math.min(255, Math.round(c + shift)); }).join(',') + ',' + fg.a + ')';
    }
    if (lightBg || lift) todo.push([el, lightBg, lift]);
  }
  for (i = 0; i < todo.length; i++) {
    var t = todo[i], e = t[0];
    if (!e.hasAttribute('data-st-fix')) e.setAttribute('data-st-fix', e.hasAttribute('style') ? e.getAttribute('style') : '-');
    if (t[1]) e.style.setProperty('background-color', 'transparent', 'important');
    if (t[2]) e.style.setProperty('color', t[2], 'important');
  }
};

// ---- dialogue highlighting (CSS Custom Highlight API: no DOM changes, so
// saved highlight locators keep matching)
var dlgRanges = null;
var DLG_RE = /“[^“”]+?[”"]|„[^„“]+?[“"]|"[^"\n]+?"|«[^«»]+?»|「[^「」]+?」|『[^『』]+?』|‘(?:[^‘’]|’(?=\p{L})){1,300}?’(?!\p{L})/gu;
var DLG_BLOCK = 'p,li,blockquote,dd,dt,h1,h2,h3,h4,h5,h6,td,th,figcaption,caption,div,section,article,aside,body';
var DLG_SKIP = 'pre,code,kbd,samp,script,style,textarea,rt,rp';
function locate(nodes, pos, isEnd){
  for (var i = 0; i < nodes.length; i++) {
    var nd = nodes[i];
    if (isEnd ? pos <= nd.end : pos < nd.end) return {node: nd.node, off: pos - nd.start};
  }
  return null;
}
function scanDialogue(){
  var out = [];
  if (!document.body) return out;
  var w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT), n, blk = null, nodes = [], text = '';
  function flush(){
    if (nodes.length) {
      var m; DLG_RE.lastIndex = 0;
      while ((m = DLG_RE.exec(text))) {
        var s = locate(nodes, m.index, false), e = locate(nodes, m.index + m[0].length, true);
        if (s && e) { try { var r = document.createRange(); r.setStart(s.node, s.off); r.setEnd(e.node, e.off); out.push(r); } catch(x) {} }
        if (m[0].length === 0) DLG_RE.lastIndex++;
      }
    }
    nodes = []; text = '';
  }
  while ((n = w.nextNode())) {
    var pe = n.parentElement;
    if (!pe || pe.closest(DLG_SKIP)) continue;
    var b = pe.closest(DLG_BLOCK);
    if (b !== blk) { flush(); blk = b; }
    nodes.push({node: n, start: text.length, end: text.length + n.nodeValue.length});
    text += n.nodeValue;
  }
  flush();
  return out;
}
ST.markDialogue = function(){
  if (!window.CSS || !CSS.highlights || typeof Highlight === 'undefined') return;
  if (!cfg.dialogue) { CSS.highlights.delete('st-dialogue'); return; }
  if (!dlgRanges) dlgRanges = scanDialogue();
  var h = new Highlight();
  dlgRanges.forEach(function(r){ h.add(r); });
  h.priority = 0;
  CSS.highlights.set('st-dialogue', h);
};

// ---- reading ruler (visual only; taps pass straight through it)
ST.updateRuler = function(){
  var r = cfg.ruler, el = document.getElementById('st-ruler');
  if (!r || !r.on) { if (el) el.parentNode.removeChild(el); return; }
  if (!el) { el = document.createElement('div'); el.id = 'st-ruler'; document.documentElement.appendChild(el); }
  var top = Math.round(r.pos / 100 * H());
  var base = 'position:fixed;left:0;right:0;pointer-events:none;z-index:2147483647;top:' + top + 'px;';
  if (r.style === 'line') { el.style.cssText = base + 'height:' + r.thick + 'px;background:' + r.lineColor + ';'; return; }
  var p = document.querySelector('p') || document.body;
  var cs = getComputedStyle(p), lh = parseFloat(cs.lineHeight);
  if (!(lh > 0)) lh = (parseFloat(cs.fontSize) || 16) * 1.4;
  el.style.cssText = base + 'height:' + Math.round(lh * r.lines) + 'px;background:' + r.tint + ';box-shadow:0 0 0 100vmax ' + r.dim + ';';
};
window.addEventListener('resize', relayout);
window.addEventListener('scroll', function(){ if (cfg.scroll) report(); }, {passive: true});

// ---- selectors / ranges
function cssPath(el){
  var parts = [];
  while (el && el.nodeType === 1 && el !== document.documentElement) {
    var p = el.parentElement; if (!p) break;
    parts.unshift(el.localName + ':nth-child(' + (Array.prototype.indexOf.call(p.children, el) + 1) + ')');
    el = p;
  }
  return ':root > ' + parts.join(' > ');
}
function pt(node, off){
  var tn = node;
  if (node.nodeType !== 3) {
    var w = document.createTreeWalker(node, NodeFilter.SHOW_TEXT);
    var t = w.nextNode(); if (!t) return null; tn = t; off = 0;
  }
  var el = tn.parentElement;
  return {cssSelector: cssPath(el), textNodeIndex: Array.prototype.indexOf.call(el.childNodes, tn), charOffset: off};
}
function fromInfo(i){
  var el = document.querySelector(i.cssSelector);
  return el ? el.childNodes[i.textNodeIndex] : null;
}
function rangeFromInfo(d){
  var s = fromInfo(d.start), e = fromInfo(d.end || d.start);
  if (!s || !e) return null;
  var r = document.createRange();
  r.setStart(s, d.start.charOffset); r.setEnd(e, (d.end || d.start).charOffset);
  return r;
}

// ---- user highlights (CSS Custom Highlight API)
ST.setHighlights = function(list){
  hl = list || [];
  if (!window.CSS || !CSS.highlights || typeof Highlight === 'undefined') return;
  var drop = []; CSS.highlights.forEach(function(v, k){ if (String(k).indexOf('st-hl-') === 0) drop.push(k); });
  drop.forEach(function(k){ CSS.highlights.delete(k); });
  var by = {};
  hl.forEach(function(h){
    try { var r = rangeFromInfo(h.range); if (r) { h._r = r; (by[h.color] = by[h.color] || []).push(r); } } catch(e) {}
  });
  Object.keys(by).forEach(function(c){
    var x = new Highlight(); by[c].forEach(function(r){ x.add(r); }); x.priority = 1; CSS.highlights.set('st-hl-' + c, x);
  });
};
ST.clearSelection = function(){ var s = window.getSelection(); if (s) s.removeAllRanges(); };

document.addEventListener('selectionchange', function(){
  clearTimeout(selTimer);
  selTimer = setTimeout(function(){
    var s = window.getSelection();
    if (!s || s.isCollapsed || s.rangeCount === 0) { call('selection', null); return; }
    var r = s.getRangeAt(0);
    var a = pt(r.startContainer, r.startOffset), b = pt(r.endContainer, r.endOffset);
    if (!a || !b) { call('selection', null); return; }
    call('selection', {text: s.toString(), domRange: {start: a, end: b}, fragment: fragOfRange(r)});
  }, 250);
});

// The sentence a selection starts in, for "read aloud from here".
function fragOfRange(r){
  var id = fragOf(r.startContainer);
  if (id) return id;
  for (var i = 0; i < fragList.length; i++) {
    var el = document.getElementById(fragList[i]);
    if (el && r.intersectsNode(el)) return fragList[i];
  }
  return null;
}

// ---- read aloud
ST.setFragments = function(ids){
  fragList = ids || []; fragSet = {};
  fragList.forEach(function(i){ fragSet[i] = true; });
};
ST.setClip = function(id, scroll){
  var old = document.querySelector('.st-ra');
  if (old) old.classList.remove('st-ra');
  activeId = id;
  if (!id) return;
  var el = document.getElementById(id);
  if (!el) return;
  el.classList.add('st-ra');
  if (scroll) showEl(el, false); else report();
};
ST.clearClip = function(){ ST.setClip(null, false); };
// Read-aloud on/off. Sentences stay known (fragList) either way, so the reader
// can still report the visible sentence; only highlight / long-press depend on raOn.
ST.setReadaloud = function(on){
  raOn = !!on;
  styleEl('st-ra-lock').textContent = '.st-ra-on, .st-ra-on *{-webkit-user-select:none!important;user-select:none!important;-webkit-touch-callout:none!important}';
  document.documentElement.classList.toggle('st-ra-on', raOn);
  if (!raOn) ST.setClip(null, false);
};

// ---- footnotes
function footnote(a){
  var u = a.href;
  fetch(u.split('#')[0]).then(function(r){ return r.text(); }).then(function(t){
    var d = new DOMParser().parseFromString(t, 'text/html');
    var id = u.split('#')[1];
    var el = id && d.getElementById(id);
    var box = el && (el.closest('aside,li,p,div') || el);
    call('footnote', {text: box ? box.textContent.trim() : ''});
  }).catch(function(){});
}

// ---- input
var sx = 0, sy = 0;
function fragOf(n){
  while (n && n !== document.body) { if (n.id && fragSet[n.id]) return n.id; n = n.parentElement; }
  return null;
}
function cancelLp(){ clearTimeout(lpTimer); }
document.addEventListener('touchstart', function(e){
  var t = e.changedTouches[0]; sx = t.clientX; sy = t.clientY; lpFired = false; cancelLp();
  if (!raOn || e.touches.length !== 1) return;
  var id = fragOf(e.target);
  if (!id) return;
  // Long press on a sentence while reading aloud: jump the narration there.
  lpTimer = setTimeout(function(){ lpFired = true; ST.clearSelection(); call('seekFragment', {id: id}); }, 450);
}, {passive: true});
document.addEventListener('touchmove', function(e){
  var t = e.changedTouches[0];
  if (Math.abs(t.clientX - sx) > 10 || Math.abs(t.clientY - sy) > 10) cancelLp();
}, {passive: true});
document.addEventListener('touchcancel', cancelLp, {passive: true});
document.addEventListener('contextmenu', function(e){ if (raOn) e.preventDefault(); }, true);
document.addEventListener('touchend', function(e){
  cancelLp();
  if (cfg.scroll) return;
  var s = window.getSelection(); if (s && !s.isCollapsed) return;
  var t = e.changedTouches[0], dx = t.clientX - sx, dy = t.clientY - sy;
  if (Math.abs(dx) > 60 && Math.abs(dy) < Math.abs(dx) * 0.6) { if (dx < 0) ST.next(); else ST.prev(); }
}, {passive: true});

// ---- scroll mode: pull past the end of a chapter into the next one (and back).
// The text is dragged with rubber-band resistance, a pill shows what happens
// on release, and the phone ticks once when the pull is long enough.
var OV_NEXT = 40, OV_PREV = 90; // finger travel (px) needed to commit
var OV_EDGE = 40;           // touches starting this close to the bottom are system gestures
function ovNeed(dir){ return dir > 0 ? OV_NEXT : OV_PREV; }
var ov = {dir: 0, base: 0, pull: 0, armed: false, active: false, el: null, moved: false};
function ovColor(){ try { return getComputedStyle(document.body).color || '#888'; } catch(e) { return '#888'; } }
function ovEl(){
  if (ov.el && ov.el.parentNode) return ov.el;
  var el = document.createElement('div');
  el.id = 'st-overscroll';
  el.style.cssText = 'position:fixed;left:0;right:0;z-index:2147483647;display:flex;justify-content:center;pointer-events:none;opacity:0;';
  var pill = document.createElement('div');
  pill.style.cssText = 'display:flex;align-items:center;gap:10px;padding:10px 18px;border-radius:999px;font:600 14px/1.2 system-ui,sans-serif;max-width:86%;';
  var ic = document.createElement('span'); ic.className = 'ic'; ic.style.cssText = 'display:inline-block;font-size:18px;transition:transform .15s;';
  var tx = document.createElement('span'); tx.className = 'tx'; tx.style.cssText = 'white-space:nowrap;overflow:hidden;text-overflow:ellipsis;';
  pill.appendChild(ic); pill.appendChild(tx); el.appendChild(pill);
  document.documentElement.appendChild(el);
  ov.el = el; return el;
}
function ovRender(pull, armed, dir){
  var el = ovEl(), pill = el.firstChild, c = ovColor();
  var has = dir > 0 ? cfg.hasNext : cfg.hasPrev;
  var title = dir > 0 ? cfg.nextTitle : cfg.prevTitle;
  var prog = Math.min(1, pull / ovNeed(dir));
  var label;
  if (!has) label = dir > 0 ? 'End of book' : 'Start of book';
  else if (armed) label = 'Release for ' + (dir > 0 ? 'next' : 'previous') + ' chapter';
  else label = (dir > 0 ? 'Next: ' : 'Previous: ') + (title || 'chapter');
  pill.style.background = armed && has ? c : 'transparent';
  pill.style.color = armed && has ? (cfg.bg || '#fff') : c;
  pill.style.boxShadow = armed && has ? 'none' : 'inset 0 0 0 1.5px ' + c;
  pill.querySelector('.tx').textContent = label;
  var ic = pill.querySelector('.ic');
  ic.textContent = has ? '\u2191' : '\u2014';
  // Arrow points up toward the next chapter (finger moves up), down toward the previous.
  ic.style.transform = 'rotate(' + ((dir > 0 ? 0 : 180) + (armed ? 180 : 0)) + 'deg)';
  el.style.opacity = String(Math.max(0.15, prog));
  if (dir > 0) { el.style.bottom = Math.max(10, rubber(pull) - 54) + 'px'; el.style.top = ''; }
  else { el.style.top = Math.max(10, rubber(pull) - 54) + 'px'; el.style.bottom = ''; }
}
// Diminishing returns: the further you pull, the less the text follows.
function rubber(pull){ return Math.round(110 * (1 - Math.exp(-pull / 190))); }
function ovApply(offset, anim){
  var b = document.body;
  b.style.transition = anim ? 'transform .28s cubic-bezier(.2,.8,.2,1)' : 'none';
  b.style.willChange = 'transform';
  b.style.transform = offset ? 'translateY(' + offset + 'px)' : '';
}
function ovReset(){
  ovApply(0, true);
  if (ov.el) { ov.el.style.transition = 'opacity .2s'; ov.el.style.opacity = '0'; }
  ov.dir = 0; ov.pull = 0; ov.armed = false; ov.active = false; ov.moved = false;
}
function atBottom(){ return window.scrollY >= scrollMax() - 4; }
function atTop(){ return window.scrollY <= 0; }
document.addEventListener('touchstart', function(e){
  if (!cfg.scroll || e.touches.length !== 1) return;
  ov.skip = e.touches[0].clientY > H() - OV_EDGE;
  ov.dir = 0; ov.pull = 0; ov.armed = false; ov.active = false; ov.base = e.touches[0].clientY;
  document.body.style.transition = 'none';
  if (ov.el) ov.el.style.transition = 'none';
}, {passive: true});
document.addEventListener('touchmove', function(e){
  if (!cfg.scroll || ov.skip || e.touches.length !== 1) return;
  var s = window.getSelection(); if (s && !s.isCollapsed) return;
  var y = e.touches[0].clientY;
  if (!ov.active) {
    // Overscroll begins the moment a drag pushes against an edge it already sits on.
    // `base` follows the finger until then, so a drag that scrolled to the edge starts from zero.
    // At the edge it stays put: a slow drag moves under 3px per event and must add up.
    // (Moving it here to `y` would make `raw` 0 below and cancel the pull at once.)
    var dy = y - ov.base;
    if (atBottom() && dy < 0) { if (dy > -3) return; ov.dir = 1; }
    else if (atTop() && dy > 0) { if (dy < 3) return; ov.dir = -1; }
    else { ov.base = y; return; }
    ov.active = true;
  }
  var raw = ov.dir > 0 ? ov.base - y : y - ov.base;
  if (raw <= 0) { ovReset(); ov.base = y; return; }
  if (e.cancelable) e.preventDefault();
  var has = ov.dir > 0 ? cfg.hasNext : cfg.hasPrev;
  // No chapter on that side: much heavier resistance, nothing to commit.
  var pull = has ? raw : raw * 0.35;
  ov.pull = pull; ov.moved = true;
  var armed = has && pull >= ovNeed(ov.dir);
  if (armed !== ov.armed) { ov.armed = armed; call('haptic', armed ? 'armed' : 'disarmed'); }
  ovApply(ov.dir > 0 ? -rubber(pull) : rubber(pull), false);
  ovRender(pull, armed, ov.dir);
}, {passive: false});
function ovEnd(){
  if (!ov.active) return;
  var go = ov.armed, dir = ov.dir;
  if (go) {
    // Slide the page away a touch further, then hand over to the next chapter.
    ovApply(dir > 0 ? -140 : 140, true);
    if (ov.el) { ov.el.style.transition = 'opacity .2s'; ov.el.style.opacity = '0'; }
    ov.active = false;
    setTimeout(function(){ call('edge', dir > 0 ? 'next' : 'prev'); }, 140);
  } else {
    if (ov.moved && ov.pull > 8) call('haptic', 'release');
    ovReset();
  }
}
document.addEventListener('touchend', ovEnd, {passive: true});
document.addEventListener('touchcancel', function(){ if (ov.active) ovReset(); }, {passive: true});

document.addEventListener('click', function(e){
  if (lpFired) { lpFired = false; e.preventDefault(); e.stopPropagation(); return; }
  var s = window.getSelection();
  if (s && !s.isCollapsed) return;
  var a = e.target.closest && e.target.closest('a[href]');
  if (a) {
    e.preventDefault(); e.stopPropagation();
    var type = a.getAttribute('epub:type') || a.getAttribute('type') || '';
    if (/noteref/.test(type)) { footnote(a); return; }
    // An SVG link's href is an object, not a string.
    call('link', {href: typeof a.href === 'string' ? a.href : new URL(a.href.baseVal, document.baseURI).href}); return;
  }
  var x = e.clientX, y = e.clientY, w = W();
  if (document.caretRangeFromPoint && hl.length) {
    var c = document.caretRangeFromPoint(x, y);
    if (c) {
      for (var i = 0; i < hl.length; i++) {
        try { if (hl[i]._r && hl[i]._r.isPointInRange(c.startContainer, c.startOffset)) { call('highlightTap', {id: hl[i].id}); return; } } catch(err) {}
      }
    }
  }
  if (y < H() * 0.12) { call('toggleUi', null); return; }
  if (!cfg.scroll && x < w * 0.2) { ST.prev(); return; }
  if (!cfg.scroll && x > w * 0.8) { ST.next(); return; }
  call('toggleUi', null);
}, true);

// ---- boot
ST.init = function(c){
  cfg = c.cfg;
  ensureViewport();
  try { classifyBook(); } catch(e) {}
  applyCss(c.css, c.cfg);
  ST.setFragments(c.fragments);
  ST.setReadaloud(c.readaloud);
  var go = function(){
    restyle();
    ST.setHighlights(c.highlights);
    if (c.activeFragment) ST.setClip(c.activeFragment, false);
    if (c.target) ST.goTo(c.target); else ST.goProg(0);
    call('ready', {pages: pages()});
  };
  var fonts = document.fonts && document.fonts.ready ? document.fonts.ready : Promise.resolve();
  fonts.then(function(){ requestAnimationFrame(go); });
};
})();
''';

class FontFace {
  final String family, file;
  final String weight, style;
  const FontFace(this.family, this.file, [this.weight = '400', this.style = 'normal']);
}

const bundledFontFiles = [
  FontFace('EB Garamond', 'EBGaramond-Regular.ttf'),
  FontFace('EB Garamond', 'EBGaramond-Bold.ttf', '700'),
  FontFace('EB Garamond', 'EBGaramond-Italic.ttf', '400', 'italic'),
  FontFace('EB Garamond', 'EBGaramond-BoldItalic.ttf', '700', 'italic'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Regular.otf'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Bold.otf', '700'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Italic.otf', '400', 'italic'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Bold-Italic.otf', '700', 'italic'),
];

/// System fonts offered next to the bundled and custom ones. A name that is not
/// installed simply falls through to the generic family at the end of the chain.
const systemFontChoices = [
  'Georgia', 'Palatino', 'Times New Roman', 'Noto Serif',
  'Roboto', 'Noto Sans', 'Helvetica', 'Arial',
  'Courier New', 'Consolas',
];

String _css(Color c, [double? alpha]) =>
    'rgba(${c.red},${c.green},${c.blue},${alpha ?? c.a})';

String _q(String family) =>
    '"${family.replaceAll('\\', '\\\\').replaceAll('"', '\\"')}"';

// Same filter Readest uses to turn near-white image backgrounds transparent.
final _whiteTransparencyFilter = () {
  const svg = '<svg xmlns="http://www.w3.org/2000/svg"><filter id="st-white-transparent" '
      'color-interpolation-filters="sRGB"><feComponentTransfer>'
      '<feFuncR type="linear" slope="255" intercept="-244"/>'
      '<feFuncG type="linear" slope="255" intercept="-244"/>'
      '<feFuncB type="linear" slope="255" intercept="-244"/></feComponentTransfer>'
      '<feColorMatrix type="matrix" values="0 0 0 0 0 0 0 0 0 0 0 0 0 0 0 1 1 1 0 -2"/>'
      '<feComposite in="SourceGraphic" operator="out"/></filter></svg>';
  return 'url("data:image/svg+xml,${Uri.encodeComponent(svg)}#st-white-transparent")';
}();

/// True when any dialogue option is on (colour, text colour or weight).
bool dialogueActive(Preferences p) =>
    p.dialogueHighlight || p.dialogueTextColor.isNotEmpty || p.dialogueWeight != 'normal';

/// Link colour for a theme: its own, or the app default.
String themeLink(ColorTheme t) => t.link.isNotEmpty ? t.link : '#c2410c';

const _inlineTags = 'a, b, em, i, strong, u, span, font, sup, sub, small, mark';

/// Paragraph rules (Readest "Paragraph" section). With [Preferences.overrideLayout]
/// every value is !important and beats the book; without it the rules only win
/// where the book says nothing more specific.
String _paragraphCss(Preferences p) {
  final ov = p.overrideLayout ? '!important' : '';
  final justify = p.alignment == 'justify';
  final hy = p.hyphenation ? 'auto' : 'manual';
  return '''
html{--default-text-align:${justify ? 'justify' : 'start'};hanging-punctuation:allow-end last;orphans:2;widows:2}
html,body{text-align:var(--default-text-align)}
${justify ? 'html,body,p,li,blockquote,dd{text-wrap-style:auto!important}' : ''}
[align="left"]{text-align:left}[align="right"]{text-align:right}
[align="center"]{text-align:center}[align="justify"]{text-align:justify}
body{line-height:unset}
:is(hgroup,header) p{text-align:unset;hyphens:unset}
p,blockquote,dd,div:not(:has(*:not($_inlineTags))){
line-height:${p.lineHeight} $ov;
word-spacing:${p.wordSpacing}px $ov;
letter-spacing:${p.letterSpacing}px $ov;
text-indent:${p.textIndent}em $ov;
-webkit-hyphens:$hy $ov;hyphens:$hy $ov;
-webkit-hyphenate-limit-before:3;-webkit-hyphenate-limit-after:2;-webkit-hyphenate-limit-lines:2;
hanging-punctuation:allow-end last;widows:2}
li{line-height:${p.lineHeight} $ov;-webkit-hyphens:$hy $ov;hyphens:$hy $ov;${p.overrideLayout ? 'margin-inline-end:unset!important;' : ''}}
${p.overrideLayout ? '@layer list-indent{ul,ol{padding-inline-start:min(1.5em,40px)}}' : ''}
p.aligned-center,blockquote.aligned-center,dd.aligned-center,div.aligned-center{text-align:center $ov}
p.aligned-left,blockquote.aligned-left,dd.aligned-left,div.aligned-left{${justify && p.overrideLayout ? 'text-align:justify!important;' : ''}}
p.aligned-right,blockquote.aligned-right,dd.aligned-right,div.aligned-right{text-align:right $ov}
p.aligned-justify,blockquote.aligned-justify,dd.aligned-justify,div.aligned-justify{${!justify && p.overrideLayout ? 'text-align:initial!important;' : ''}}
p.leading-image{text-indent:initial!important}
blockquote[align="center"],div[align="center"],p[align="center"],dd[align="center"],
p.aligned-center,blockquote.aligned-center,dd.aligned-center,div.aligned-center,
li p,ol p,ul p,td p{text-indent:initial!important}
p${p.overrideLayout ? ',blockquote:not(:has(*:not($_inlineTags)))' : ''}{
margin-top:${p.paragraphMargin}em $ov;margin-bottom:${p.paragraphMargin}em $ov;
margin-left:unset $ov;margin-right:unset $ov}
${p.overrideLayout ? 'div{margin-top:${p.paragraphMargin}em!important;margin-bottom:${p.paragraphMargin}em!important}' : ''}
p>font:only-child{display:flow-root}
div.left *,p.left *{text-align:left}div.right *,p.right *{text-align:right}
div.center *,p.center *{text-align:center}div.justify *,p.justify *{text-align:justify}
.nonindent,.noindent{text-indent:unset!important}
''';
}

/// Builds the whole theme / typography stylesheet from preferences. Page layout
/// (margins, columns) is handled by the injected script, not here.
String buildReaderCss(Preferences p, ColorTheme theme, {required String fontBase}) {
  final fg = theme.foreground, bg = theme.background, dark = theme.isDark;
  final hasImage = p.bgImage.isNotEmpty;
  final link = themeLink(theme);
  final b = StringBuffer();

  // ---- fonts
  for (final f in bundledFontFiles) {
    b.write("@font-face{font-family:'${f.family}';src:url('$fontBase${f.file}');font-weight:${f.weight};font-style:${f.style}}");
  }
  for (final f in p.customFonts) {
    b.write("@font-face{font-family:'${f['name']}';src:url('$fontBase${Uri.encodeComponent(f['filename']!)}')}");
  }
  final ovf = p.overrideFont ? '!important' : '';
  b.write('html{--st-serif:${_q(p.serifFont)},Georgia,"Times New Roman",serif;'
      '--st-sans:${_q(p.sansFont)},Roboto,"Noto Sans",Helvetica,Arial,sans-serif;'
      '--st-mono:${_q(p.monoFont)},"Courier New",Consolas,monospace;'
      '--st-default:var(${p.defaultFont == 'sans-serif' ? '--st-sans' : '--st-serif'});'
      'color-scheme:${dark ? 'dark' : 'light'}}');
  b.write('html{font-size:${(p.scale * 100).round()}%!important}');
  b.write('html,body{font-weight:${p.fontWeight};-webkit-text-size-adjust:none;text-size-adjust:none}');
  // Zero specificity: any font the book names, even on <html>, still wins unless overriding.
  b.write(':where(html){font-family:var(--st-default) $ovf}');
  b.write('${p.overrideFont ? 'html body :is(pre,code,kbd)' : ':where(pre,code,kbd)'}'
      '{font-family:var(--st-mono) $ovf;font-variant-ligatures:none}');
  if (p.overrideFont) {
    b.write('html body{font-family:var(--st-default)!important}');
    // revert = drop every font-family the book declared, so text inherits ours.
    b.write('body *:not(pre,code,kbd,.code):not(pre *,code *,kbd *,.code *){font-family:revert!important}');
    b.write('p,li,div,pre,dd{font-size:1rem!important}');
  }

  // ---- colours
  b.write('html{background-color:${hasImage ? 'transparent' : bg}${hasImage || p.overrideColor ? '!important' : ''};'
      'color:$fg${p.overrideColor ? '!important' : ''}}');
  b.write('body{color:$fg${p.overrideColor ? '!important' : ''}'
      '${p.overrideColor || dark || hasImage ? ';background-color:transparent!important' : ''}}');
  if (p.overrideColor) {
    b.write('body *{color:inherit!important;background-color:transparent!important;border-color:$fg!important}');
    b.write('a:any-link,a:any-link *{color:$link!important}');
  } else if (dark) {
    b.write('a:any-link{color:${theme.link.isNotEmpty ? theme.link : 'lightblue'}}');
  }
  b.write('a:any-link:where(:not(:hover)){text-decoration:none}');
  b.write('::selection{background:rgba(120,120,255,.35)}');
  highlightColors.forEach((name, c) {
    b.write('::highlight(st-hl-$name){background-color:${_css(c, p.highlightOpacity)};color:inherit}');
  });

  // ---- images
  final filters = <String>[
    if (p.transparentImageBg) _whiteTransparencyFilter,
    if (dark && p.invertImagesInDark) 'invert(100%)',
  ];
  if (filters.isNotEmpty) {
    b.write('img,svg image{filter:${filters.join(' ')}}');
  }
  if (p.transparentImageBg) {
    b.write('img,svg image{mix-blend-mode:normal!important;background-color:transparent!important}');
  }

  // ---- paragraphs
  if (!p.useBookLayout) b.write(_paragraphCss(p));

  // ---- dialogue (the script paints these ranges with ::highlight(st-dialogue))
  if (dialogueActive(p)) {
    final base = p.dialogueColor.isNotEmpty ? parseHex(p.dialogueColor) : parseHex(link);
    final textColor = p.dialogueTextColor.isNotEmpty ? p.dialogueTextColor : null;
    final stroke = switch (p.dialogueWeight) {
      'slightly-heavier' => '-webkit-text-stroke:0.2px ${textColor ?? fg};',
      'bold' => '-webkit-text-stroke:0.5px ${textColor ?? fg};',
      _ => '',
    };
    b.write('::highlight(st-dialogue){'
        '${p.dialogueHighlight ? 'background-color:${_css(base, .22)};' : ''}'
        '${textColor != null ? 'color:$textColor;' : ''}$stroke}');
    if (p.dialogueItalic) {
      b.write(':is(i,em){${p.dialogueHighlight ? 'background-color:${_css(base, .22)}!important;' : ''}'
          '${textColor != null ? 'color:$textColor!important;' : ''}'
          'border-radius:.2em;box-decoration-break:clone;-webkit-box-decoration-break:clone}');
    }
  }

  // ---- read-aloud highlight
  final ra = p.readaloudCustomColor.isNotEmpty
      ? parseHex(p.readaloudCustomColor, fallback: highlightColors['yellow']!)
      : (highlightColors[p.readaloudColor] ?? highlightColors['yellow']!);
  switch (p.readaloudStyle) {
    case 'underline':
      b.write('.st-ra{text-decoration:underline!important;text-decoration-color:${_css(ra, .9)}!important;text-decoration-thickness:3px!important;text-underline-offset:3px}');
    case 'strikethrough':
      b.write('.st-ra{text-decoration:line-through!important;text-decoration-color:${_css(ra, .9)}!important;text-decoration-thickness:2px!important}');
    case 'squiggly':
      b.write('.st-ra{text-decoration:underline wavy!important;text-decoration-color:${_css(ra, .9)}!important;text-decoration-thickness:2px!important;text-underline-offset:3px}');
    case 'outline':
      b.write('.st-ra{outline:2px solid ${_css(ra, .9)};outline-offset:1px;border-radius:3px}');
    default:
      b.write('.st-ra,.st-ra *{background-color:${_css(ra, .3)}!important;border-radius:3px}');
  }

  // ---- the person's own stylesheet goes last so it can override the above
  if (p.customCss.trim().isNotEmpty) b.write('\n${p.customCss}\n');
  return b.toString();
}
