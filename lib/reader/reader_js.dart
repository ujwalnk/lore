import 'dart:ui';

import '../core/constants.dart';
import '../core/theme.dart';
import '../models/prefs.dart';

/// Injected into every chapter. Handles pagination (CSS columns), progress
/// reporting, tap zones, selection -> highlight ranges, user highlights and
/// the read-aloud fragment highlight.
const readerScript = r'''
(function(){
if (window.ST) return;
var ST = window.ST = {};
var cfg = {scroll:false, columns:'auto', mh:22, mv:22};
var activeId = null, fragList = [], fragSet = {}, hl = [], relayoutTimer = null, repTimer = null, selTimer = null;

function call(n, d){ try { return window.flutter_inappwebview.callHandler(n, d); } catch(e) {} }
function W(){ return window.innerWidth; }
function H(){ return window.innerHeight; }
function cols(){ if (cfg.columns === '1') return 1; if (cfg.columns === '2') return 2; return W() >= 700 ? 2 : 1; }
function styleEl(){
  var s = document.getElementById('st-style');
  if (!s) { s = document.createElement('style'); s.id = 'st-style'; (document.head || document.documentElement).appendChild(s); }
  return s;
}
function ensureViewport(){
  if (!document.head || document.querySelector('meta[name=viewport]')) return;
  var m = document.createElement('meta'); m.name = 'viewport';
  m.content = 'width=device-width, initial-scale=1, maximum-scale=1, user-scalable=no';
  document.head.appendChild(m);
}
function layoutCss(){
  var w = W(), h = H(), mh = cfg.mh, mv = cfg.mv;
  if (cfg.scroll) {
    return 'html{overflow-x:hidden!important;overflow-y:auto!important;height:auto!important}' +
      'body{margin:0!important;padding:' + mv + 'px ' + mh + 'px!important;width:auto!important;max-width:none!important;box-sizing:border-box!important;height:auto!important}' +
      'img,svg,video{max-width:100%!important;height:auto!important}';
  }
  var cw = w - 2*mh, ch = h - 2*mv, n = cols();
  return 'html{overflow:hidden!important;width:' + w + 'px!important;height:' + h + 'px!important}' +
    'body{margin:' + mv + 'px ' + mh + 'px!important;padding:0!important;width:' + cw + 'px!important;max-width:none!important;height:' + ch + 'px!important;' +
    'column-count:' + n + '!important;column-gap:' + (2*mh) + 'px!important;column-fill:auto!important;box-sizing:content-box!important;position:static!important}' +
    'img,svg,video{max-width:100%!important;max-height:' + ch + 'px!important;object-fit:contain!important;break-inside:avoid!important}';
}
function pages(){
  var sw = Math.max(document.documentElement.scrollWidth, document.body ? document.body.scrollWidth : 0);
  return Math.max(1, Math.round(sw / W()));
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
ST.setStyle = function(css, c){
  var p = ST.progression();
  cfg = c;
  styleEl().textContent = css + '/*L*/' + layoutCss();
  requestAnimationFrame(function(){ ST.goProg(p); });
};
function relayout(){
  clearTimeout(relayoutTimer);
  relayoutTimer = setTimeout(function(){
    var p = ST.progression();
    styleEl().textContent = styleEl().textContent.replace(/\/\*L\*\/[\s\S]*$/, '') + '/*L*/' + layoutCss();
    requestAnimationFrame(function(){ ST.goProg(p); });
  }, 200);
}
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
  CSS.highlights.clear();
  var by = {};
  hl.forEach(function(h){
    try { var r = rangeFromInfo(h.range); if (r) { h._r = r; (by[h.color] = by[h.color] || []).push(r); } } catch(e) {}
  });
  Object.keys(by).forEach(function(c){
    var x = new Highlight(); by[c].forEach(function(r){ x.add(r); }); CSS.highlights.set('st-hl-' + c, x);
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
    call('selection', {text: s.toString(), domRange: {start: a, end: b}});
  }, 250);
});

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
document.addEventListener('touchstart', function(e){ var t = e.changedTouches[0]; sx = t.clientX; sy = t.clientY; }, {passive: true});
document.addEventListener('touchend', function(e){
  if (cfg.scroll) return;
  var s = window.getSelection(); if (s && !s.isCollapsed) return;
  var t = e.changedTouches[0], dx = t.clientX - sx, dy = t.clientY - sy;
  if (Math.abs(dx) > 60 && Math.abs(dy) < Math.abs(dx) * 0.6) { if (dx < 0) ST.next(); else ST.prev(); }
}, {passive: true});

document.addEventListener('click', function(e){
  var s = window.getSelection();
  if (s && !s.isCollapsed) return;
  var a = e.target.closest && e.target.closest('a[href]');
  if (a) {
    e.preventDefault(); e.stopPropagation();
    var type = a.getAttribute('epub:type') || a.getAttribute('type') || '';
    if (/noteref/.test(type)) { footnote(a); return; }
    call('link', {href: a.href}); return;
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
  var n = e.target;
  while (n && n !== document.body) {
    if (n.id && fragSet[n.id]) { call('seekFragment', {id: n.id}); return; }
    n = n.parentElement;
  }
  call('toggleUi', null);
}, true);

// ---- boot
ST.init = function(c){
  cfg = c.cfg;
  ensureViewport();
  styleEl().textContent = c.css + '/*L*/' + layoutCss();
  ST.setFragments(c.fragments);
  var go = function(){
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
  FontFace('Literata', 'Literata-Regular.ttf'),
  FontFace('Literata', 'Literata-Bold.ttf', '700'),
  FontFace('Literata', 'Literata-Italic.ttf', '400', 'italic'),
  FontFace('Literata', 'Literata-BoldItalic.ttf', '700', 'italic'),
  FontFace('Bookerly', 'Bookerly-Regular.ttf'),
  FontFace('Bookerly', 'Bookerly-Bold.ttf', '700'),
  FontFace('Bookerly', 'Bookerly-Italic.ttf', '400', 'italic'),
  FontFace('Bookerly', 'Bookerly-BoldItalic.ttf', '700', 'italic'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Regular.otf'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Bold.otf', '700'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Italic.otf', '400', 'italic'),
  FontFace('OpenDyslexic', 'OpenDyslexic-Bold-Italic.otf', '700', 'italic'),
];

String _css(Color c, [double? alpha]) =>
    'rgba(${c.red},${c.green},${c.blue},${alpha ?? c.opacity})';

/// Builds the theme / typography stylesheet from preferences.
String buildReaderCss(Preferences p, ColorTheme theme) {
  final fg = theme.foreground, bg = theme.background;
  final b = StringBuffer();
  for (final f in bundledFontFiles) {
    b.write("@font-face{font-family:'${f.family}';src:url('$kFontRoute${f.file}');font-weight:${f.weight};font-style:${f.style}}");
  }
  for (final f in p.customFonts) {
    b.write("@font-face{font-family:'${f['name']}';src:url('$kFontRoute${Uri.encodeComponent(f['filename']!)}')}");
  }
  b.write('html{font-size:${(p.scale * 100).round()}%!important;background:$bg!important;color:$fg!important}');
  b.write('body{background:$bg!important;color:$fg!important;line-height:${p.lineHeight}!important;'
      'text-align:${p.alignment}!important;'
      '${p.fontFamily == 'Original' ? '' : "font-family:'${p.fontFamily}',Georgia,serif!important;"}'
      '-webkit-text-size-adjust:none;hyphens:auto}');
  if (p.fontFamily != 'Original') {
    b.write("body *{font-family:'${p.fontFamily}',Georgia,serif!important}");
  }
  b.write('body *{color:inherit!important;background-color:transparent!important}');
  b.write('a,a *{color:#c2410c!important;text-decoration:none}');
  b.write('::selection{background:rgba(120,120,255,.35)}');
  highlightColors.forEach((name, c) {
    b.write('::highlight(st-hl-$name){background-color:${_css(c, .3)};color:inherit}');
  });
  final ra = highlightColors[p.readaloudColor] ?? highlightColors['yellow']!;
  if (p.readaloudStyle == 'underline') {
    b.write('.st-ra{text-decoration:underline!important;text-decoration-color:${_css(ra, .9)}!important;text-decoration-thickness:3px!important;text-underline-offset:3px}');
  } else {
    b.write('.st-ra,.st-ra *{background-color:${_css(ra, .3)}!important;border-radius:3px}');
  }
  return b.toString();
}
