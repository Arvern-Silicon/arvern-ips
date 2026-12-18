/*
 * Interactive MTIMECMP update, for the ahb_aclint documentation (MTIMER).
 *
 * Mounts on every element with data-arv-anim="mtimecmp-write". Self-contained. A 32-bit
 * hart moves a 64-bit deadline with 32-bit stores. MTIMECMP_LO and MTIMECMP_HI are
 * separate registers read straight by the MTIP comparator (MTIP = MTIME >= MTIMECMP,
 * following each store), so between the stores the comparand is a mix of old and new
 * halves. The two-store orders can raise MTIP spuriously; the three-store sequence of the
 * privileged spec (LO = all ones, then HI, then LO) never does. MTIME is held still here.
 *
 * Record mode (for the GIF on GitHub): ?record=1&case=C&method=M&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';
  var CASES = {
    lower: { name: 'Move the deadline earlier (lower HI)', mtime: [0x1, 0xFFFFFF00], old: [0x2, 0x00000100], neu: [0x1, 0xFFFFFFF8] },
    higher: { name: 'Move the deadline later (higher HI)', mtime: [0x1, 0xFFFFFF00], old: [0x1, 0xFFFFFFF8], neu: [0x2, 0x00000010] }
  };
  var METHODS = {
    hilo: { name: 'HI, then LO', stores: function (n) { return [['HI', n[0]], ['LO', n[1]]]; } },
    lohi: { name: 'LO, then HI', stores: function (n) { return [['LO', n[1]], ['HI', n[0]]]; } },
    three: { name: 'LO = -1, HI, LO', stores: function (n) { return [['LO', 0xFFFFFFFF], ['HI', n[0]], ['LO', n[1]]]; } }
  };
  function h8(v) { return (v >>> 0).toString(16).toUpperCase().padStart(8, '0'); }
  function ge(a, b) { return a[0] > b[0] || (a[0] === b[0] && a[1] >= b[1]); }

  function timeline(c, m) {
    var C = CASES[c], cmp = C.old.slice(), out = [{ cmp: cmp.slice(), mtip: ge(C.mtime, cmp), st: null }];
    METHODS[m].stores(C.neu).forEach(function (s) {
      if (s[0] === 'HI') cmp[0] = s[1]; else cmp[1] = s[1];
      out.push({ cmp: cmp.slice(), mtip: ge(C.mtime, cmp), st: s });
    });
    return out;
  }

  var CSS = [
    '.arvc2{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);--c-ok:#4ade80;--c-ko:#f87171;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvc2 *{box-sizing:border-box}',
    '.arvc2 .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvc2 .ttl{font-weight:700;font-size:15px}.arvc2 .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvc2 button,.arvc2 select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvc2 button{cursor:pointer}.arvc2 .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden}',
    '.arvc2 .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvc2 .seg button:last-child{border-right:0}.arvc2 .seg button.on{background:var(--blue,#7cc0ea);color:var(--bg,#0b0f17);font-weight:600}',
    '.arvc2 .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:10px}',
    '.arvc2 .tbl{overflow-x:auto}.arvc2 td.v{white-space:nowrap}.arvc2 table{border-collapse:collapse;width:100%;font-size:13px}.arvc2 th,.arvc2 td{border:0;background:none;padding:5px 8px;text-align:left}',
    '.arvc2 th{color:var(--c-mu);font-weight:600;font-size:11.5px}',
    '.arvc2 td.v{font:13px ui-monospace,Menlo,monospace}.arvc2 .half{padding:2px 5px;border-radius:4px}.arvc2 .half.ch{background:rgba(240,127,46,.28);color:#ffd2ad}',
    '.arvc2 tr.cur td{background:rgba(124,192,234,.1)}.arvc2 tr.fut td{opacity:.35}',
    '.arvc2 .lamp{display:inline-block;width:14px;height:14px;border-radius:50%;background:#1d2840;border:1px solid var(--line,#2a3a57);vertical-align:-2px}',
    '.arvc2 .lamp.on{background:var(--c-ko);border-color:var(--c-ko);box-shadow:0 0 8px rgba(248,113,113,.6)}',
    '.arvc2 .say{margin:10px 0;padding:10px 12px;border-left:3px solid var(--blue,#7cc0ea);background:var(--c-card);border-radius:0 8px 8px 0;min-height:52px}',
    '.arvc2 .say.bad{border-left-color:var(--c-ko)}.arvc2 .say.good{border-left-color:var(--c-ok)}',
    '.arvc2 .ko{color:var(--c-ko)}.arvc2 .ok{color:var(--c-ok)}',
    '.arvc2 .bot{display:flex;gap:6px;align-items:center}',
    '.arvc2 .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvc2.rec{border-radius:0;border:0}',
    '.arvc2 :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvc2 .seg button:focus-visible{outline-offset:-3px}',
    '.arvc2 .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvc2,.arvc2 *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvc2-style')) return;
    var s = document.createElement('style'); s.id = 'arvc2-style'; s.textContent = CSS; document.head.appendChild(s);
  }

  function mount(root, opt) {
    addStyle();
    var c = CASES[opt.case] ? opt.case : 'lower', m = METHODS[opt.method] ? opt.method : 'hilo', tl, pos = 0;
    var el = document.createElement('div'); el.className = 'arvc2' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Writing MTIMECMP, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    var copt = ''; for (var k in CASES) copt += '<option value="' + k + '">' + CASES[k].name + '</option>';
    var mseg = ''; for (k in METHODS) mseg += '<button data-m="' + k + '">' + METHODS[k].name + '</button>';
    el.innerHTML = '<div class="top"><div class="ttl">Writing MTIMECMP<small>a 64-bit deadline from 32-bit stores</small></div></div>' +
      '<div class="row">' + (opt.record ? '<span class="cn"></span>' : '<select class="cs" aria-label="case">' + copt + '</select>') + '<span class="seg" role="group" aria-label="store order">' + mseg + '</span></div>' +
      '<div class="tbl"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">ahb_aclint &middot; interactive on the documentation website</div>' :
      '<div class="bot"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button><button data-a="step">Next store &#x25B6;</button></div>');
    function rebuild() { tl = timeline(c, m); pos = 0; }
    function draw() {
      var C = CASES[c];
      var h = '<table><tr><th>step</th><th>store to MTIMECMP_</th><th>MTIMECMP (HI | LO)</th><th>MTIME</th><th>MTIP</th></tr>';
      tl.forEach(function (r, i) {
        var p = i ? tl[i - 1].cmp : r.cmp, cur = i === pos, fut = i > pos;
        h += '<tr class="' + (cur ? 'cur' : fut ? 'fut' : '') + '"><td>' + (i === 0 ? 'before' : i) + '</td><td class="v">' + (r.st ? r.st[0] + ' = 0x' + h8(r.st[1]) : 'old deadline') + '</td>' +
          '<td class="v"><span class="half' + (i && p[0] !== r.cmp[0] ? ' ch' : '') + '">' + h8(r.cmp[0]) + '</span> | <span class="half' + (i && p[1] !== r.cmp[1] ? ' ch' : '') + '">' + h8(r.cmp[1]) + '</span></td>' +
          '<td class="v">' + h8(C.mtime[0]) + ' | ' + h8(C.mtime[1]) + '</td><td><span class="lamp' + (r.mtip && !fut ? ' on' : '') + '"></span></td></tr>';
      });
      el.querySelector('.tbl').innerHTML = h + '</table>';
      [].forEach.call(el.querySelectorAll('.lamp'), function (l) { l.setAttribute('role', 'img'); l.setAttribute('aria-label', / on/.test(l.className) ? 'MTIP high' : 'MTIP low'); });
      var r = tl[pos], say = el.querySelector('.say'), txt, cls = '';
      if (pos === 0) txt = 'MTIME is just below both deadlines: old 0x' + h8(C.old[0]) + '_' + h8(C.old[1]) + ', new 0x' + h8(C.neu[0]) + '_' + h8(C.neu[1]) + '. Neither should fire yet. Press <b>Next store</b>.';
      else if (r.mtip && pos < tl.length - 1) { txt = 'After this store the comparator sees <b>0x' + h8(r.cmp[0]) + '_' + h8(r.cmp[1]) + '</b>, a mix of old and new halves that is <b>below MTIME</b>: <b class="ko">MTIP rises, a spurious timer interrupt</b>.'; cls = 'bad'; }
      else if (pos < tl.length - 1) txt = 'Intermediate comparand 0x' + h8(r.cmp[0]) + '_' + h8(r.cmp[1]) + ' is still above MTIME: no interrupt.' + (m === 'three' ? ' With LO at all ones, the value is never below the smaller of the old and new deadlines.' : '');
      else {
        var any = tl.slice(1, -1).some(function (x) { return x.mtip; });
        txt = 'The new deadline is in place. ' + (any ? '<b class="ko">This order raised a spurious interrupt on the way.</b> It is safe only for the other direction.' : m === 'three' ? '<b class="ok">The three-store sequence is safe in both directions.</b>' : '<b class="ok">No spurious interrupt in this direction</b>, but try the other case.');
        cls = any ? 'bad' : 'good';
      }
      say.className = 'say ' + cls; say.innerHTML = txt;
      [].forEach.call(el.querySelectorAll('[data-m]'), function (b) { b.classList.toggle('on', b.getAttribute('data-m') === m); b.setAttribute('aria-pressed', String(!!(b.getAttribute('data-m') === m))); });
      var cn = el.querySelector('.cn'); if (cn) cn.textContent = C.name;
    }
    rebuild();
    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', tl.length);
      pos = Math.max(0, Math.min(opt.frame || 0, tl.length - 1)); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (b.hasAttribute('data-m')) { m = b.getAttribute('data-m'); rebuild(); }
      else if (a === 'reset') pos = 0; else if (a === 'back') pos = Math.max(0, pos - 1); else if (a === 'step') pos = Math.min(tl.length - 1, pos + 1);
      draw();
    });
    var cs = el.querySelector('.cs'); cs.value = c;
    cs.addEventListener('change', function () { c = cs.value; rebuild(); draw(); });
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="mtimecmp-write"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, case: qs.case, method: qs.method, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
