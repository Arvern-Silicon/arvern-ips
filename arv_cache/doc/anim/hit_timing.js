/*
 * Interactive hit timing, for the arv_cache documentation: HIT_MODE and MICROTAG_N.
 *
 * Mounts on every element with data-arv-anim="hit-timing". Self-contained.
 * Every load hits in the cache (misses are another figure); what changes is when
 * HREADYOUT rises: in the data phase itself ("LATE"), one cycle later from a flop
 * ("REG"), or at once again on a micro-tag match (round-robin replacement).
 *
 * Record mode (for the GIF on GitHub): ?record=1&mode=M&preset=P&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';

  var LINE_WORDS = 8;
  var MODES = [
    { id: 'late',  name: 'LATE',     reg: 0, ut: 0 },
    { id: 'reg',   name: 'REG',      reg: 1, ut: 0 },
    { id: 'reg8',  name: 'REG + 8',  reg: 1, ut: 8 },
    { id: 'reg16', name: 'REG + 16', reg: 1, ut: 16 }
  ];

  function lines(n, passes, word) {
    var s = [];
    for (var p = 0; p < passes; p++) for (var l = 0; l < n; l++) s.push(l * LINE_WORDS + ((word + l) % LINE_WORDS));
    return s;
  }
  function code(nl, passes) {
    var s = [];
    for (var p = 0; p < passes; p++) for (var w = 0; w < nl * LINE_WORDS; w++) s.push(w);
    return s;
  }
  var PRESETS = {
    hot6:  { name: 'Loop over 6 hot lines',  hint: '6 lines in turn: 8 micro-tags hold them all.', seq: lines(6, 4, 2) },
    hot12: { name: 'Loop over 12 hot lines', hint: '12 lines in turn: 8 micro-tags are overwritten before reuse, 16 hold them.', seq: lines(12, 3, 1) },
    code:  { name: 'Straight-line code',     hint: 'Fetches walk through each line: after its first word, the line is in a micro-tag.', seq: code(2, 2) }
  };

  function modeOf(id) { for (var i = 0; i < MODES.length; i++) if (MODES[i].id === id) return MODES[i]; return MODES[0]; }
  function hex(v) { var s = (0x1000 + v * 4).toString(16).toUpperCase(); return '0x' + s; }
  function lname(w) { return 'L' + Math.floor(w / LINE_WORDS); }

  /* ---- simulation: one step per load ---- */
  function simulate(m, seq) {
    var ut = [], rr = 0, cyc = 1, waits = 0, out = [], cycles = [];
    for (var i = 0; i < m.ut; i++) ut.push(-1);
    cycles.push({ addr: seq.length ? seq[0] : null, rdy: 1, data: null, ld: -1 });
    out.push({ phase: 'idle', ut: ut.slice(), rr: rr, cyc: cyc, waits: 0, n: 0, cycles: cycles.slice() });
    seq.forEach(function (w, n) {
      var line = Math.floor(w / LINE_WORDS), slot = -1, repl = -1, old = -1, len;
      if (!m.reg) len = 1;
      else if (m.ut) {
        slot = ut.indexOf(line);
        if (slot >= 0) len = 1;
        else { len = 2; repl = rr; old = ut[rr]; ut[rr] = line; rr = (rr + 1) % m.ut; }
      } else len = 2;
      var next = n + 1 < seq.length ? seq[n + 1] : null;
      for (var c = 0; c < len; c++) {
        var last = c === len - 1;
        cycles.push({ addr: next, held: !last, rdy: last ? 1 : 0, data: last ? w : null, ld: n });
      }
      cyc += len; if (len === 2) waits++;
      out.push({ phase: 'load', n: n + 1, w: w, line: line, len: len, slot: slot, repl: repl, old: old,
                 ut: ut.slice(), rr: rr, cyc: cyc, waits: waits, cycles: cycles.slice() });
    });
    return out;
  }

  function narrate(s, m) {
    if (s.phase === 'idle') return 'Every load below hits in the cache. Press <b>Step</b> or <b>Play</b> and watch when ' +
      '<code>HREADYOUT</code> rises: that is when the core gets its word and moves on.';
    var a = 'Load <b>' + hex(s.w) + '</b> (line ' + s.line + ', word ' + (s.w % LINE_WORDS) + '): ';
    if (!m.reg) return a + 'the tag compare answers inside the data phase, so <code>HREADYOUT</code> rises in the same cycle. ' +
      '<b class="ok">No wait state.</b> The price is the long path in red, all in one cycle.';
    if (!m.ut) return a + 'the tag compare result goes into a flop first, so <code>HREADYOUT</code> rises one cycle later. ' +
      '<b class="ko">One wait state</b>, on every read hit.';
    if (s.slot >= 0) return a + 'its line is in micro-tag ' + s.slot + '. The address phase already matched it, so <code>HREADYOUT</code> ' +
      'comes from a flop at once. <b class="ok">No wait state.</b>';
    return a + 'no micro-tag holds line ' + s.line + ': <b class="ko">one wait state</b> while the tag compare is registered. ' +
      'The line then enters micro-tag ' + s.repl + (s.old >= 0 ? ', replacing line ' + s.old : '') + ' (round-robin).';
  }

  /* ---- styles ---- */
  var CSS = [
    '.arvh{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);--c-t:var(--orange,#f07f2e);--c-i:var(--blue,#7cc0ea);',
    '--c-ok:#4ade80;--c-ko:#f87171;background:var(--c-bg);color:var(--c-fg);border:1px solid var(--c-line);border-radius:12px;',
    'padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:780px}',
    '.arvh *{box-sizing:border-box}.arvh table{width:auto;font-size:inherit;border-collapse:separate}.arvh th,.arvh td{border:0;background:none}',
    '.arvh code{font:12.5px ui-monospace,Menlo,monospace;background:var(--c-card);padding:1px 5px;border-radius:4px}',
    '.arvh .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:12px}',
    '.arvh .ttl{font-weight:700;font-size:15px}.arvh .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvh .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden}',
    '.arvh button,.arvh select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:4px 10px}',
    '.arvh button{cursor:pointer}.arvh button:hover{border-color:var(--c-i)}',
    '.arvh .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvh .seg button:last-child{border-right:0}',
    '.arvh .seg button.on{background:var(--c-i);color:var(--bg,#0b0f17);font-weight:600}',
    /* path */
    '.arvh .path{display:flex;align-items:center;flex-wrap:wrap;gap:4px;margin:2px 0 8px;font-size:12px}.arvh .pl{width:96px;color:var(--muted,#9aa6bd);font-size:11px}',
    '.arvh .bx{padding:5px 8px;border-radius:6px;border:1px solid var(--c-line);background:var(--c-card);white-space:nowrap}',
    '.arvh .bx.hot{border-color:var(--c-ko);color:#fecaca;background:rgba(248,113,113,.12)}',
    '.arvh .bx.ff{border-color:var(--c-i);color:var(--c-i);font-weight:600}',
    '.arvh .bx.ut{border-color:var(--c-ok);color:#bbf7d0}',
    '.arvh .ar{color:var(--c-mu)}.arvh .ar.hot{color:var(--c-ko)}',
    '.arvh .pnote{color:var(--c-mu);font-size:12px;margin:-6px 0 12px}',
    /* waveform */
    '.arvh .wave{overflow-x:auto}.arvh .wave table{border-spacing:0}',
    '.arvh .wave th{font:600 11px ui-monospace,Menlo,monospace;color:var(--c-mu);text-align:right;padding:0 8px 0 0;white-space:nowrap}',
    '.arvh .wave td{width:34px;min-width:34px;height:24px;padding:0;text-align:center;font:10.5px ui-monospace,Menlo,monospace;border-left:1px dashed #223049}',
    '.arvh .wave tr.clk td{color:#5d6b86;font-size:10px;height:16px}',
    '.arvh .wave td.a{color:var(--c-i)}.arvh .wave td.a.h{color:#4f6f8c}',
    '.arvh .wave td.r1{box-shadow:inset 0 -2px 0 var(--c-ok)}.arvh .wave td.r0{box-shadow:inset 0 2px 0 var(--c-ko);color:var(--c-ko)}',
    '.arvh .wave td.d{color:var(--c-fg);background:rgba(74,222,128,.10)}',
    '.arvh .wave td.cur{background:rgba(124,192,234,.10)}.arvh .wave td.d.cur{background:rgba(74,222,128,.22)}',
    /* micro-tags */
    '.arvh .ut{display:flex;flex-wrap:wrap;gap:3px;align-items:center;margin:12px 0 0;min-height:26px}',
    '.arvh .ut .lb{color:var(--c-mu);font-size:12px;margin-right:6px}',
    '.arvh .ut span.s{width:32px;text-align:center;font:11px/20px ui-monospace,Menlo,monospace;border:1px solid var(--c-line);border-radius:5px;background:var(--c-card);color:var(--c-mu)}',
    '.arvh .ut span.s.v{color:var(--c-fg)}.arvh .ut span.s.m{border-color:var(--c-ok);background:rgba(74,222,128,.18)}',
    '.arvh .ut span.s.n{border-color:var(--c-t);background:rgba(240,127,46,.18)}.arvh .ut span.s.p{box-shadow:0 2px 0 var(--c-i)}',
    '.arvh .say{margin:12px 0 10px;padding:10px 12px;border-left:3px solid var(--c-i);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvh .ok{color:var(--c-ok)}.arvh .ko{color:var(--c-ko)}',
    /* bars */
    '.arvh .bars{display:grid;grid-template-columns:72px 1fr 120px;gap:4px 10px;align-items:center;font-size:12.5px;margin-top:12px}',
    '.arvh .bars .nm{color:var(--c-mu);text-align:right;font-family:ui-monospace,Menlo,monospace}.arvh .bars .nm.on{color:var(--c-fg);font-weight:700}',
    '.arvh .bars .tr{height:12px;background:#0d1320;border-radius:4px;overflow:hidden}',
    '.arvh .bars .fl{height:100%;background:#33507a;border-radius:4px}.arvh .bars .fl.on{background:var(--c-i)}',
    '.arvh .bars .vl{color:var(--c-mu);font-variant-numeric:tabular-nums}.arvh .bars .vl.on{color:var(--c-fg)}',
    '.arvh .bh{color:var(--c-mu);font-size:12px;margin-top:12px}',
    '.arvh .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;justify-content:space-between;margin-top:4px}',
    '.arvh .ctl{display:flex;gap:6px;flex-wrap:wrap;align-items:center}',
    '.arvh .tally{color:var(--c-mu);font-size:13px}.arvh .tally b{color:var(--c-fg)}',
    '.arvh .hint{color:var(--c-mu);font-size:12.5px;margin-top:6px}',
    '.arvh .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvh.rec{border-radius:0;border:0}',
    '.arvh :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvh .seg button:focus-visible{outline-offset:-3px}',
    '.arvh .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvh,.arvh *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvh-style')) return;
    var s = document.createElement('style'); s.id = 'arvh-style'; s.textContent = CSS; document.head.appendChild(s);
  }

  /* ---- rendering ---- */
  function renderPath(m) {
    var A = '<span class="ar">&rarr;</span>', H = '<span class="ar hot">&rarr;</span>';
    if (!m.reg) {
      return '<div class="path"><span class="bx hot">tag/data RAM out</span>' + H + '<span class="bx hot">tag compare</span>' + H +
        '<span class="bx hot">HREADYOUT</span>' + H + '<span class="bx hot">core: next HADDR</span>' + H + '<span class="bx hot">RAM address</span></div>' +
        '<div class="pnote">One clock cycle holds the whole red path: RAM clock-to-output, about log2(TAG_W) + log2(WAYS) + 3 gate levels, and the core\'s own path.</div>';
    }
    var h = '<div class="path"><span class="pl">tag-RAM path</span><span class="bx">tag/data RAM out</span>' + A + '<span class="bx">tag compare</span>' + A +
      '<span class="bx ff">flop</span>' + A + '<span class="bx">HREADYOUT</span>' + A + '<span class="bx">core: next HADDR</span></div>';
    if (m.ut) h += '<div class="path"><span class="pl">micro-tag path</span><span class="bx ut">HADDR vs ' + m.ut + ' micro-tags</span>' + A + '<span class="bx ff">flop</span>' + A + '<span class="bx">HREADYOUT</span></div>';
    return h + '<div class="pnote">The flop cuts the path in two short ones; ' +
      (m.ut ? 'the micro-tags are compared during the address phase, so a match is ready at once.' : 'each read hit pays it with a wait state.') + '</div>';
  }

  function renderWave(s, win) {
    var cyc = s.cycles, from = Math.max(0, cyc.length - win), h = '<div class="wave"><table>';
    var cur = s.phase === 'load' ? s.n - 1 : -2;
    h += '<tr class="clk"><th>cycle</th>';
    for (var c = from; c < from + win; c++) h += '<td>' + (c < cyc.length ? c : '') + '</td>';
    h += '</tr><tr><th>HADDR</th>';
    for (c = from; c < from + win; c++) {
      var e = cyc[c];
      h += e ? '<td class="a' + (e.held ? ' h' : '') + (e.ld === cur ? ' cur' : '') + '">' + (e.addr !== null ? lname(e.addr) + '.' + (e.addr % LINE_WORDS) : '') + '</td>' : '<td></td>';
    }
    h += '</tr><tr><th>HREADYOUT</th>';
    for (c = from; c < from + win; c++) {
      e = cyc[c];
      h += e ? '<td class="r' + e.rdy + (e.ld === cur ? ' cur' : '') + '">' + (e.rdy ? '' : 'wait') + '</td>' : '<td></td>';
    }
    h += '</tr><tr><th>HRDATA</th>';
    for (c = from; c < from + win; c++) {
      e = cyc[c];
      h += e ? '<td class="' + (e.data !== null ? 'd' : '') + (e.ld === cur ? ' cur' : '') + '">' + (e.data !== null ? lname(e.data) + '.' + (e.data % LINE_WORDS) : '') + '</td>' : '<td></td>';
    }
    return h + '</tr></table></div>';
  }

  function renderUt(s, m) {
    if (!m.ut) return '<div class="ut"><span class="lb">' + (m.reg ? 'No micro-tags (MICROTAG_N = 0).' : 'Micro-tags are not used with HIT_MODE = "LATE".') + '</span></div>';
    var h = '<div class="ut"><span class="lb">micro-tags</span>';
    for (var i = 0; i < m.ut; i++) {
      var c = 's' + (s.ut[i] >= 0 ? ' v' : '') + (s.phase === 'load' && s.slot === i ? ' m' : '') +
        (s.phase === 'load' && s.repl === i ? ' n' : '') + (s.rr === i ? ' p' : '');
      h += '<span class="' + c + '">' + (s.ut[i] >= 0 ? 'L' + s.ut[i] : '&middot;') + '</span>';
    }
    return h + '</div>';
  }

  function renderBars(preset, m) {
    var seq = PRESETS[preset].seq, res = MODES.map(function (x) { var t = simulate(x, seq); return t[t.length - 1].cyc; });
    var mx = Math.max.apply(null, res), h = '<div class="bh">The whole sequence (' + seq.length + ' loads), in cycles:</div><div class="bars">';
    MODES.forEach(function (x, i) {
      var on = x.id === m.id ? ' on' : '';
      h += '<span class="nm' + on + '">' + x.name + '</span><span class="tr"><span class="fl' + on + '" style="display:block;width:' +
        (100 * res[i] / mx).toFixed(1) + '%"></span></span><span class="vl' + on + '">' + res[i] + ' cycles' +
        (i ? ' (+' + Math.round(100 * (res[i] - res[0]) / res[0]) + ' %)' : '') + '</span>';
    });
    return h + '</div>';
  }

  function mount(root, opt) {
    addStyle();
    var m = modeOf(opt.mode || 'reg8'), preset = PRESETS[opt.preset] ? opt.preset : 'hot6', tl, pos = 0, timer = null;
    var el = document.createElement('div'); el.className = 'arvh' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Cache hit timing, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    var seg = '', opts = '';
    MODES.forEach(function (x) { seg += '<button data-m="' + x.id + '">' + x.name + '</button>'; });
    for (var p in PRESETS) opts += '<option value="' + p + '">' + PRESETS[p].name + '</option>';
    el.innerHTML = '<div class="top"><div class="ttl">Hit timing<small>every load hits; HIT_MODE and MICROTAG_N</small></div>' +
      '<div class="seg" role="group" aria-label="hit mode">' + seg + '</div></div>' +
      '<div class="pathw"></div><div class="wavew"></div><div class="utw"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="barw"></div><div class="foot">aRVern &middot; arv_cache &middot; interactive on the documentation website</div>' :
      '<div class="bot"><div class="ctl"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button>' +
      '<button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button><span class="tally"></span></div>' +
      '<div class="ctl"><select class="pre" aria-label="workload">' + opts + '</select></div></div><div class="hint"></div><div class="barw"></div>');

    function rebuild() { tl = simulate(m, PRESETS[preset].seq); pos = 0; }
    function draw() {
      var s = tl[pos];
      el.querySelector('.pathw').innerHTML = renderPath(m);
      el.querySelector('.wavew').innerHTML = renderWave(s, 18);
      el.querySelector('.utw').innerHTML = renderUt(s, m);
      el.querySelector('.say').innerHTML = narrate(s, m);
      el.querySelector('.barw').innerHTML = renderBars(preset, m);
      var t = el.querySelector('.tally');
      if (t) t.innerHTML = '&nbsp;<b>' + s.n + '</b>/' + PRESETS[preset].seq.length + ' loads, <b>' + s.cyc + '</b> cycle' + (s.cyc === 1 ? '' : 's') + ', <b>' + s.waits + '</b> wait state' + (s.waits === 1 ? '' : 's');
      var hn = el.querySelector('.hint'); if (hn) hn.textContent = PRESETS[preset].hint;
      [].forEach.call(el.querySelectorAll('.seg button'), function (b) { b.classList.toggle('on', b.getAttribute('data-m') === m.id); b.setAttribute('aria-pressed', String(!!(b.getAttribute('data-m') === m.id))); });
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() {
      if (pos >= tl.length - 1) { stop(); draw(); return; }
      pos++; draw(); timer = setTimeout(tick, tl[pos].len === 2 ? 1400 : 900);
    }
    rebuild();
    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', tl.length);
      pos = Math.max(0, Math.min(opt.frame || 0, tl.length - 1)); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var mm = b.getAttribute('data-m'), a = b.getAttribute('data-a');
      if (mm) { stop(); m = modeOf(mm); rebuild(); }
      else if (a === 'reset') { stop(); pos = 0; }
      else if (a === 'back') { stop(); pos = Math.max(0, pos - 1); }
      else if (a === 'step') { stop(); pos = Math.min(tl.length - 1, pos + 1); }
      else if (a === 'play') { if (timer) stop(); else { if (pos >= tl.length - 1) pos = 0; tick(); return; } }
      draw();
    });
    var sel = el.querySelector('.pre'); sel.value = preset;
    sel.addEventListener('change', function () { stop(); preset = sel.value; rebuild(); draw(); });
    draw();
  }

  function init() {
    var q = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { q[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="hit-timing"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, q.record ? { record: 1, mode: q.mode, preset: q.preset, frame: +q.frame || 0, count: !!q.count }
                           : { mode: root.getAttribute('data-mode') || 'reg8', preset: root.getAttribute('data-preset') || 'hot6' });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
