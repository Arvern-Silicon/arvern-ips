/*
 * Interactive write policy, for the arv_cache documentation: write-through with a
 * write buffer, or write-back (WRITE_BACK = 1, CTRL.WB = 1).
 *
 * Mounts on every element with data-arv-anim="write-policy". Self-contained.
 * A 128-byte data cache (2 sets, 2 ways, 8-word lines), the 4-entry write buffer,
 * and a simplified memory: every request costs a fixed latency plus one cycle per
 * word, one request at a time. The rules are arv_cache's: write-through stores
 * always enter the buffer (merged into the youngest entry when it is for the same
 * word and not yet on the port) and never allocate; a load miss first waits for
 * the buffer to drain; write-back stores set the dirty bit, a store miss allocates
 * with a blocking fill, a dirty victim is written back after the fill, and a
 * clean writes every dirty line back.
 *
 * Record mode (for the GIF on GitHub): ?record=1&policy=wt|wb&lat=L&preset=P&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';

  var LINE_WORDS = 8, SETS = 2, WAYS = 2, WBUF_N = 4;

  function st(a) { return { op: 'st', a: a }; }
  function ld(a) { return { op: 'ld', a: a }; }
  function upd() {
    var s = [ld(0x000), ld(0x020)];
    for (var i = 0; i < 5; i++) s.push(st(0x000), st(0x004), st(0x020), st(0x024));
    s.push({ op: 'clean' });
    return s;
  }
  function fill() {
    var s = [];
    for (var a = 0x100; a < 0x180; a += 4) s.push(st(a));
    s.push({ op: 'clean' });
    return s;
  }
  var PRESETS = {
    update: { name: 'Update a few variables', hint: 'The same words stored again and again (a stack, a struct): write-back keeps them in the cache.', seq: upd() },
    fill:   { name: 'Fill a buffer once',     hint: 'Every word stored once: write-back first reads lines it then overwrites. Try a short memory latency.', seq: fill() },
    evict:  { name: 'Evict a dirty line',     hint: 'A dirty line chosen as victim is written back after the fill.', seq: [ld(0x000), st(0x000), st(0x004), ld(0x040), ld(0x080), { op: 'clean' }] }
  };

  function hex(v) { var s = v.toString(16).toUpperCase(); while (s.length < 3) s = '0' + s; return '0x' + s; }
  function clone(o) { return JSON.parse(JSON.stringify(o)); }

  /* ---- simulation ---- */
  function simulate(wb, lat, seq) {
    var S = { t: 0, port: 0, lines: [], lru: [], wbuf: [], rd: 0, wr: 0, reqs: 0, swait: 0, log: [] }, out = [];
    for (var s = 0; s < SETS; s++) { S.lines.push([{ v: 0, d: 0, tag: 0 }, { v: 0, d: 0, tag: 0 }]); S.lru.push(0); }

    function req(t0, words) { var start = Math.max(S.port, t0), done = start + lat + words; S.port = done; S.reqs++; return { start: start, done: done }; }
    function retire(t) { S.wbuf = S.wbuf.filter(function (e) { return e.done > t; }); }
    function drained(t) { var d = t; S.wbuf.forEach(function (e) { if (e.done > d) d = e.done; }); return d; }
    function look(a) {
      var set = (a >> 5) & (SETS - 1), tag = a >> 6, L = S.lines[set];
      for (var w = 0; w < WAYS; w++) if (L[w].v && L[w].tag === tag) return { set: set, tag: tag, way: w };
      return { set: set, tag: tag, way: -1 };
    }
    function victim(set) { var L = S.lines[set]; for (var w = 0; w < WAYS; w++) if (!L[w].v) return w; return S.lru[set]; }
    function touch(set, w) { S.lru[set] = 1 - w; }
    function base(set, tag) { return (tag << 6) | (set << 5); }
    function push(x) { x.st = clone(S); out.push(x); }

    push({ phase: 'idle', text: 'Press <b>Step</b> or <b>Play</b>. Watch where each store goes, and the memory counters.' });

    seq.forEach(function (op, n) {
      var t0 = S.t, x = { n: n, op: op.op, a: op.a }, txt;
      retire(S.t);
      if (op.op === 'clean') {
        if (wb) {
          var cnt = 0;
          for (var s2 = 0; s2 < SETS; s2++) for (var w2 = 0; w2 < WAYS; w2++) {
            var Lc = S.lines[s2][w2];
            if (Lc.v && Lc.d) { req(S.t, LINE_WORDS); S.wr += LINE_WORDS; Lc.d = 0; cnt++; }
          }
          S.t = Math.max(S.t + 1, S.port);
          txt = 'Clean (as for FENCE.I, or before the cache is disabled): ' + (cnt ? 'the ' + cnt + ' dirty line' + (cnt > 1 ? 's are' : ' is') +
            ' written back, ' + LINE_WORDS + ' words each, as bursts.' : 'no line is dirty, nothing to write.');
        } else {
          S.t = Math.max(S.t + 1, drained(S.t));
          txt = 'Clean: write-through has no dirty line, so a clean does nothing; a FENCE.I still waits for the write buffer to empty (wbuf_empty_o).';
        }
      } else {
        var h = look(op.a), L = S.lines[h.set];
        x.set = h.set;
        if (op.op === 'ld') {
          if (h.way >= 0) {
            touch(h.set, h.way); S.t += 1; x.way = h.way; x.hit = 1;
            txt = 'Load ' + hex(op.a) + ' hits: one cycle, memory is not involved.';
          } else {
            var wait = drained(S.t) - S.t;
            S.t += wait; retire(S.t);
            var v = victim(h.set), dirty = L[v].v && L[v].d, oldb = base(h.set, L[v].tag);
            var r = req(S.t, LINE_WORDS); S.rd += LINE_WORDS; var pw = r.start - S.t;
            if (dirty) { req(r.done, LINE_WORDS); S.wr += LINE_WORDS; }
            L[v] = { v: 1, d: 0, tag: h.tag }; touch(h.set, v);
            S.t = r.start + lat + 2; x.way = v; x.fill = 1; x.wbk = dirty;
            txt = 'Load ' + hex(op.a) + ' misses. ' + (wait ? 'It first waits ' + wait + ' cycles for the write buffer to drain (a load must see the stores before it). ' : '') +
              (pw ? 'The memory port is still busy with the previous request for ' + pw + ' cycles. ' : '') + 'The line is filled: ' + LINE_WORDS + ' words read; the load completes once its word is in.' +
              (dirty ? ' The victim (' + hex(oldb) + '&ndash;' + hex(oldb + 31) + ') is <b>dirty</b>: it is written back after the fill, ' + LINE_WORDS + ' more words.' : '');
          }
        } else if (!wb) {
          var y = S.wbuf.length ? S.wbuf[S.wbuf.length - 1] : null, word = op.a >> 2;
          if (h.way >= 0) { touch(h.set, h.way); x.way = h.way; x.hit = 1; }
          if (y && y.word === word && y.start > S.t) {
            S.t += 1; x.merge = 1;
            txt = 'Store ' + hex(op.a) + ': the youngest write-buffer entry holds the same word and has not left yet, so the store <b>merges</b> into it. No extra memory write.';
          } else {
            var sw = 0;
            if (S.wbuf.length >= WBUF_N) { sw = S.wbuf[0].done - S.t; S.t = S.wbuf[0].done; retire(S.t); S.swait += sw; }
            var e = req(S.t + 1, 1); S.wr += 1;
            S.wbuf.push({ word: word, start: e.start, done: e.done });
            S.t += 1; x.stall = sw;
            txt = 'Store ' + hex(op.a) + (h.way >= 0 ? ' hits: the cached line is updated, and the store' : ' misses: write-through does not allocate, the store only') +
              ' enters the write buffer, which writes it to memory as a one-word request.' +
              (sw ? ' <b class="ko">The buffer was full: the store waited ' + sw + ' cycles.</b>' : '');
          }
        } else if (h.way >= 0) {
          L[h.way].d = 1; touch(h.set, h.way); S.t += 1; x.way = h.way; x.hit = 1;
          txt = 'Store ' + hex(op.a) + ' hits: only the cached line changes and is marked <b>dirty</b>. Memory is not touched.';
        } else {
          var wt = drained(S.t) - S.t; S.t += wt;
          var v2 = victim(h.set), d2 = L[v2].v && L[v2].d, ob = base(h.set, L[v2].tag);
          var r2 = req(S.t, LINE_WORDS); S.rd += LINE_WORDS;
          if (d2) { req(r2.done, LINE_WORDS); S.wr += LINE_WORDS; }
          L[v2] = { v: 1, d: 1, tag: h.tag }; touch(h.set, v2);
          S.t = r2.done + 1; x.way = v2; x.fill = 1; x.wbk = d2;
          txt = 'Store ' + hex(op.a) + ' misses: write-back <b>allocates</b>. The whole line is read first (' + LINE_WORDS +
            ' words, the store waits for all of them), then written and marked dirty.' +
            (d2 ? ' The victim (' + hex(ob) + '&ndash;' + hex(ob + 31) + ') was dirty: written back after the fill.' : '');
        }
      }
      x.cyc = S.t - t0;
      S.log.push({ op: op.op, a: op.a, cyc: x.cyc, hit: x.hit, merge: x.merge });
      x.text = txt;
      retire(S.t);
      push(x);
    });
    return out;
  }

  /* ---- styles ---- */
  var CSS = [
    '.arvw{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);--c-t:var(--orange,#f07f2e);--c-i:var(--blue,#7cc0ea);--c-o:var(--tan,#d9b48f);',
    '--c-ok:#4ade80;--c-ko:#f87171;background:var(--c-bg);color:var(--c-fg);border:1px solid var(--c-line);border-radius:12px;',
    'padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:780px}',
    '.arvw *{box-sizing:border-box}.arvw table{width:auto;font-size:inherit;border-collapse:separate;border-spacing:0 4px}.arvw th,.arvw td{border:0;background:none}',
    '.arvw .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:12px}',
    '.arvw .ttl{font-weight:700;font-size:15px}.arvw .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvw .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden}',
    '.arvw button,.arvw select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:4px 10px}',
    '.arvw button{cursor:pointer}.arvw button:hover{border-color:var(--c-i)}',
    '.arvw .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvw .seg button:last-child{border-right:0}',
    '.arvw .seg button.on{background:var(--c-i);color:var(--bg,#0b0f17);font-weight:600}',
    '.arvw .opts{display:flex;gap:10px;align-items:center;flex-wrap:wrap}.arvw .opts label{color:var(--c-mu);font-size:12.5px}',
    '.arvw .cur{display:flex;align-items:baseline;gap:10px;min-height:30px;margin-bottom:6px}',
    '.arvw .cur b{font:600 17px ui-monospace,Menlo,monospace}.arvw .cur .op{color:var(--c-mu);font-size:12px;text-transform:uppercase;letter-spacing:.08em}',
    '.arvw .cur .cy{color:var(--c-mu);font-size:12.5px}',
    '.arvw .flow{display:grid;grid-template-columns:auto 1fr auto;gap:18px;align-items:center}',
    '@media (max-width:640px){.arvw .flow{grid-template-columns:1fr;justify-items:center}.arvw .bars{grid-template-columns:96px 1fr auto;font-size:11.5px}}',
    '.arvw th{font-weight:600;font-size:11px;color:var(--c-mu);text-align:left;padding:0 6px}',
    '.arvw td{padding:0 4px;vertical-align:middle}.arvw td.sn{font:12px ui-monospace,Menlo,monospace;color:var(--c-mu);text-align:right}',
    '.arvw tr.sel td.sn{color:var(--c-i);font-weight:700}',
    '.arvw .ln{display:flex;gap:6px;align-items:center;padding:5px 8px;border:1px solid var(--c-line);border-radius:7px;background:var(--c-card);min-width:150px;font:12px ui-monospace,Menlo,monospace}',
    '.arvw .ln .v{color:var(--c-mu);width:10px}.arvw .ln .v.on{color:var(--c-ok)}',
    '.arvw .ln .d{width:14px;text-align:center;border-radius:3px;color:var(--bg,#0b0f17);font-weight:700}.arvw .ln .d.on{background:var(--c-t)}',
    '.arvw .ln .rg{color:var(--c-fg)}.arvw .ln .rg.off{color:#4a5874}',
    '.arvw .ln.hit{border-color:var(--c-ok);box-shadow:0 0 0 2px rgba(74,222,128,.22)}.arvw .ln.fill{border-color:var(--c-t);box-shadow:0 0 0 2px rgba(240,127,46,.25)}',
    '.arvw .mid{display:flex;flex-direction:column;align-items:center;gap:6px}',
    '.arvw .mid .lb{color:var(--c-mu);font-size:11px}',
    '.arvw .wbf{display:flex;gap:3px}.arvw .wbf span{width:46px;height:24px;border:1px solid var(--c-line);border-radius:5px;background:#0d1320;font:10.5px/22px ui-monospace,Menlo,monospace;text-align:center;color:var(--c-mu)}',
    '.arvw .wbf span.f{background:#33507a;border-color:#3d5f8f;color:var(--c-fg)}.arvw .wbf span.p{border-color:var(--c-ok)}',
    '.arvw .wbf.full span.f{border-color:var(--c-ko)}',
    '.arvw .pipe{height:3px;width:100%;background:linear-gradient(90deg,var(--line,#2a3a57),var(--line,#2a3a57));border-radius:2px;position:relative}',
    '.arvw .pipe.on{background:linear-gradient(90deg,var(--c-i),var(--c-t))}',
    '.arvw .mem{border:1px solid var(--c-line);border-radius:10px;background:var(--c-card);padding:8px 12px;min-width:150px;font-size:12.5px}',
    '.arvw .mem .h{font-weight:700;font-size:12px;color:var(--c-o);margin-bottom:2px}.arvw .mem div{color:var(--c-mu)}.arvw .mem b{color:var(--c-fg);font-variant-numeric:tabular-nums}',
    '.arvw .say{margin:12px 0 10px;padding:10px 12px;border-left:3px solid var(--c-i);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvw .ok{color:var(--c-ok)}.arvw .ko{color:var(--c-ko)}',
    '.arvw .log{display:flex;gap:4px;flex-wrap:wrap;min-height:22px}',
    '.arvw .log span{font:10.5px ui-monospace,Menlo,monospace;padding:1px 5px;border-radius:5px;background:var(--c-card);border:1px solid var(--c-line);color:var(--c-mu)}',
    '.arvw .log span.s{color:var(--c-o)}.arvw .log span.l{color:var(--c-i)}.arvw .log span.c{color:var(--c-t)}.arvw .log span.now{border-color:var(--c-fg)}',
    '.arvw .bars{display:grid;grid-template-columns:150px 1fr 160px;gap:4px 10px;align-items:center;font-size:12.5px;margin-top:6px}',
    '.arvw .bars .nm{color:var(--c-mu);text-align:right}.arvw .bars .nm.on{color:var(--c-fg);font-weight:700}',
    '.arvw .bars .tr{height:12px;background:#0d1320;border-radius:4px;overflow:hidden}',
    '.arvw .bars .fl{display:block;height:100%;background:#33507a;border-radius:4px}.arvw .bars .fl.on{background:var(--c-i)}',
    '.arvw .bars .vl{color:var(--c-mu);font-variant-numeric:tabular-nums}.arvw .bars .vl.on{color:var(--c-fg)}',
    '.arvw .bh{color:var(--c-mu);font-size:12px;margin-top:12px}',
    '.arvw .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;justify-content:space-between;margin-top:10px}',
    '.arvw .ctl{display:flex;gap:6px;flex-wrap:wrap;align-items:center}',
    '.arvw .hint{color:var(--c-mu);font-size:12.5px;margin-top:6px}.arvw .note{color:#6b7891;font-size:11.5px;margin-top:8px}',
    '.arvw .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvw.rec{border-radius:0;border:0}',
    '.arvw :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvw .seg button:focus-visible{outline-offset:-3px}',
    '.arvw .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvw,.arvw *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvw-style')) return;
    var s = document.createElement('style'); s.id = 'arvw-style'; s.textContent = CSS; document.head.appendChild(s);
  }

  /* ---- rendering ---- */
  function renderFlow(s) {
    var S = s.st, h = '<div class="cur">';
    if (s.phase === 'idle') h += '<span class="op">ready</span>';
    else h += '<span class="op">' + (s.op === 'st' ? 'store' : s.op === 'ld' ? 'load' : 'clean') + '</span>' +
      (s.op !== 'clean' ? '<b>' + hex(s.a) + '</b>' : '') + '<span class="cy">' + s.cyc + ' cycle' + (s.cyc > 1 ? 's' : '') + '</span>';
    h += '</div><div class="flow"><table><tr><th>set</th><th>way 0</th><th>way 1</th></tr>';
    for (var set = 0; set < SETS; set++) {
      var sel = s.phase !== 'idle' && s.set === set;
      h += '<tr' + (sel ? ' class="sel"' : '') + '><td class="sn">' + set + '</td>';
      for (var w = 0; w < WAYS; w++) {
        var L = S.lines[set][w], c = '', b = (L.tag << 6) | (set << 5);
        if (sel && s.way === w) c = s.fill ? ' fill' : ' hit';
        h += '<td><div class="ln' + c + '"><span class="v' + (L.v ? ' on' : '') + '">' + (L.v ? 'V' : '&middot;') + '</span>' +
          '<span class="d' + (L.v && L.d ? ' on' : '') + '">' + (L.v && L.d ? 'D' : '') + '</span>' +
          '<span class="rg' + (L.v ? '' : ' off') + '">' + (L.v ? hex(b) + '&ndash;' + hex(b + 31) : 'empty') + '</span></div></td>';
      }
      h += '</tr>';
    }
    h += '</table><div class="mid"><span class="lb">write buffer (' + S.wbuf.length + ' of ' + WBUF_N + ')</span><div class="wbf' + (S.wbuf.length >= WBUF_N ? ' full' : '') + '">';
    for (var i = 0; i < WBUF_N; i++) {
      var e = S.wbuf[i];
      h += e ? '<span class="f' + (e.start <= S.t ? ' p' : '') + '">' + hex(e.word << 2) + '</span>' : '<span>&middot;</span>';
    }
    var busy = S.port > S.t;
    h += '</div><div class="pipe' + (busy ? ' on' : '') + '"></div><span class="lb">memory port ' + (busy ? 'busy' : 'idle') + '</span></div>';
    h += '<div class="mem"><div class="h">Memory</div><div>read <b>' + S.rd + '</b> words</div><div>written <b>' + S.wr +
      '</b> words</div><div><b>' + S.reqs + '</b> requests</div></div></div>';
    return h;
  }

  function renderLog(s) {
    var h = '<div class="log">';
    s.st.log.forEach(function (e, n) {
      h += '<span class="' + (e.op === 'st' ? 's' : e.op === 'ld' ? 'l' : 'c') + (n === s.n ? ' now' : '') + '">' +
        (e.op === 'clean' ? 'clean' : e.op + ' ' + hex(e.a)) + ' &middot; ' + e.cyc + '</span>';
    });
    return h + '</div>';
  }

  function renderBars(preset, wb, lat) {
    var seq = PRESETS[preset].seq, r = [0, 1].map(function (p) { var t = simulate(p, lat, seq), z = t[t.length - 1].st; return { t: z.t, w: z.rd + z.wr, q: z.reqs }; });
    var mt = Math.max(r[0].t, r[1].t), mw = Math.max(r[0].w, r[1].w, 1), h = '<div class="bh">The whole sequence, both policies (memory latency ' + lat + '):</div><div class="bars">';
    ['Write-through', 'Write-back'].forEach(function (nm, p) {
      var on = p === wb ? ' on' : '';
      h += '<span class="nm' + on + '">' + nm + ' time</span><span class="tr"><span class="fl' + on + '" style="width:' + (100 * r[p].t / mt).toFixed(1) + '%"></span></span><span class="vl' + on + '">' + r[p].t + ' cycles</span>';
    });
    ['Write-through', 'Write-back'].forEach(function (nm, p) {
      var on = p === wb ? ' on' : '';
      h += '<span class="nm' + on + '">' + nm + ' traffic</span><span class="tr"><span class="fl' + on + '" style="width:' + (100 * r[p].w / mw).toFixed(1) + '%"></span></span><span class="vl' + on + '">' + r[p].w + ' words, ' + r[p].q + ' requests</span>';
    });
    return h + '</div>';
  }

  function mount(root, opt) {
    addStyle();
    var wb = opt.policy === 'wb' ? 1 : 0, lat = [2, 6, 10].indexOf(opt.lat) >= 0 ? opt.lat : 6;
    var preset = PRESETS[opt.preset] ? opt.preset : 'update', tl, pos = 0, timer = null;
    var el = document.createElement('div'); el.className = 'arvw' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Cache write policy, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    var opts = '';
    for (var p in PRESETS) opts += '<option value="' + p + '">' + PRESETS[p].name + '</option>';
    el.innerHTML = '<div class="top"><div class="ttl">Write policy<small>128-byte data cache, 4-entry write buffer</small></div>' +
      '<div class="opts"><div class="seg" role="group" aria-label="policy"><button data-p="0">Write-through</button><button data-p="1">Write-back</button></div>' +
      (opt.record ? '<label>memory latency ' + lat + '</label>' :
      '<label>memory latency <select class="lat"><option>2</option><option>6</option><option>10</option></select></label>') + '</div></div>' +
      '<div class="view"></div><div class="say" aria-live="polite"></div><div class="logw"></div>' +
      (opt.record ? '<div class="barw"></div><div class="foot">aRVern &middot; arv_cache &middot; interactive on the documentation website</div>' :
      '<div class="bot"><div class="ctl"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button>' +
      '<button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div>' +
      '<div class="ctl"><select class="pre" aria-label="example">' + opts + '</select></div></div><div class="hint"></div><div class="barw"></div>' +
      '<div class="note">Simplified memory: one request at a time, each costing the latency plus one cycle per word.</div>');

    function rebuild() { tl = simulate(wb, lat, PRESETS[preset].seq); pos = 0; }
    function draw() {
      var s = tl[pos];
      el.querySelector('.view').innerHTML = renderFlow(s);
      el.querySelector('.say').innerHTML = s.text;
      el.querySelector('.logw').innerHTML = renderLog(s);
      el.querySelector('.barw').innerHTML = renderBars(preset, wb, lat);
      var hn = el.querySelector('.hint'); if (hn) hn.textContent = PRESETS[preset].hint;
      [].forEach.call(el.querySelectorAll('.seg button'), function (b) { b.classList.toggle('on', +b.getAttribute('data-p') === wb); b.setAttribute('aria-pressed', String(!!(+b.getAttribute('data-p') === wb))); });
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() {
      if (pos >= tl.length - 1) { stop(); draw(); return; }
      pos++; draw(); timer = setTimeout(tick, tl[pos].cyc > 1 || tl[pos].op !== 'st' ? 1800 : 1000);
    }
    rebuild();
    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', tl.length);
      pos = Math.max(0, Math.min(opt.frame || 0, tl.length - 1)); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var pp = b.getAttribute('data-p'), a = b.getAttribute('data-a');
      if (pp !== null) { stop(); wb = +pp; rebuild(); }
      else if (a === 'reset') { stop(); pos = 0; }
      else if (a === 'back') { stop(); pos = Math.max(0, pos - 1); }
      else if (a === 'step') { stop(); pos = Math.min(tl.length - 1, pos + 1); }
      else if (a === 'play') { if (timer) stop(); else { if (pos >= tl.length - 1) pos = 0; tick(); return; } }
      draw();
    });
    var sel = el.querySelector('.pre'); sel.value = preset;
    sel.addEventListener('change', function () { stop(); preset = sel.value; rebuild(); draw(); });
    var ls = el.querySelector('.lat'); ls.value = String(lat);
    ls.addEventListener('change', function () { stop(); lat = +ls.value; rebuild(); draw(); });
    draw();
  }

  function init() {
    var q = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { q[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="write-policy"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, q.record ? { record: 1, policy: q.policy, lat: +q.lat || 6, preset: q.preset, frame: +q.frame || 0, count: !!q.count }
                           : { policy: root.getAttribute('data-policy') || 'wt', lat: +(root.getAttribute('data-lat') || 6), preset: root.getAttribute('data-preset') || 'update' });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
