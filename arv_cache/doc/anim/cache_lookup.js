/*
 * Interactive set-associative cache lookup, for the arv_cache documentation.
 *
 * Mounts on every element with data-arv-anim="cache-lookup". Self-contained:
 * no dependency, its own scoped styles. A teaching cache of 256 bytes with
 * 8-word lines (the arv_cache default line) and 12-bit addresses; 1, 2 or 4
 * ways, invalid way first, then pseudo-LRU, critical word first, streaming
 * fill, tag and valid written when the line is committed.
 *
 * Record mode (for the GIF on GitHub): ?record=1&ways=W&preset=P&frame=N
 * draws one step without controls or timers; &count=1 writes the number of
 * steps into the element's data-count attribute.
 */
(function () {
  'use strict';

  var ADDR_BITS = 12, LINE_WORDS = 8, OFF_BITS = 5, CACHE_BYTES = 256;

  var PRESETS = {
    walk: {
      name: 'Walk through an array',
      hint: 'One miss per line, then hits: the line brings its neighbours along.',
      seq: [0x000, 0x008, 0x010, 0x018, 0x020, 0x028, 0x030, 0x038,
            0x000, 0x010, 0x020, 0x030]
    },
    conflict2: {
      name: 'Two lines, same set',
      hint: 'Addresses 256 bytes apart share a set. Compare 1 way with 2 ways.',
      seq: [0x04C, 0x154, 0x040, 0x15C, 0x048, 0x150]
    },
    conflict3: {
      name: 'Three lines, same set',
      hint: 'Three lines in one set: 2 ways thrash, 4 ways hold them all.',
      seq: [0x04C, 0x154, 0x258, 0x040, 0x144, 0x248]
    }
  };

  function log2(n) { var b = 0; while ((1 << b) < n) b++; return b; }
  function hex(v, d) { var s = v.toString(16).toUpperCase(); while (s.length < d) s = '0' + s; return '0x' + s; }

  function geom(ways) {
    var sets = CACHE_BYTES / (4 * LINE_WORDS * ways), ib = log2(sets);
    return { ways: ways, sets: sets, ib: ib, tb: ADDR_BITS - OFF_BITS - ib };
  }

  function split(a, g) {
    return { byte: a & 3, word: (a >> 2) & (LINE_WORDS - 1),
             set: (a >> OFF_BITS) & (g.sets - 1), tag: a >> (OFF_BITS + g.ib) };
  }

  /* ---- replacement: 2 ways one bit (names the next victim), 4 ways a tree ---- */
  function plruVictim(bits, ways) {
    if (ways === 1) return 0;
    if (ways === 2) return bits[0];
    return bits[0] === 0 ? bits[1] : 2 + bits[2];
  }
  function plruTouch(bits, ways, w) {
    if (ways === 2) bits[0] = 1 - w;
    else if (ways === 4) {
      bits[0] = w < 2 ? 1 : 0;
      if (w < 2) bits[1] = 1 - (w & 1); else bits[2] = 1 - (w & 1);
    }
  }
  function plruText(bits, ways) {
    if (ways === 1) return '';
    if (ways === 2) return String(bits[0]);
    return bits.join('');
  }

  /* ---- simulation: one snapshot per step ---- */
  function newState(g) {
    var lines = [], plru = [];
    for (var s = 0; s < g.sets; s++) {
      var row = [];
      for (var w = 0; w < g.ways; w++) row.push({ v: 0, tag: 0, words: 0 });
      lines.push(row);
      plru.push(g.ways === 4 ? [0, 0, 0] : [0]);
    }
    return { lines: lines, plru: plru, hits: 0, misses: 0, log: [] };
  }
  function clone(o) { return JSON.parse(JSON.stringify(o)); }

  function fieldSpans(f, g) {
    return '<span class="t">tag ' + hex(f.tag, 2) + '</span>, ' +
      (g.ib ? '<span class="i">index ' + f.set + '</span>' : '<span class="i">set 0</span>') +
      ' and <span class="o">offset: word ' + f.word + ', byte ' + f.byte + '</span>';
  }

  function timeline(seq, ways) {
    var g = geom(ways), st = newState(g), out = [];
    function push(snap) { snap.st = clone(st); out.push(snap); }

    push({ phase: 'idle', text: 'Press <b>Step</b> or <b>Play</b>. Each load goes through the same steps: ' +
      'split the address, read one set, compare the tags, then hit or fill.' });

    seq.forEach(function (a, n) {
      var f = split(a, g), set = st.lines[f.set], cmp = [], hitWay = -1;
      for (var w = 0; w < g.ways; w++) {
        if (!set[w].v) cmp.push('inv');
        else if (set[w].tag === f.tag) { cmp.push('hit'); hitWay = w; }
        else cmp.push('diff');
      }
      var base = { acc: n, a: a, f: f };
      function snap(extra) { var o = {}; for (var k in base) o[k] = base[k]; for (k in extra) o[k] = extra[k]; return o; }

      push(snap({ phase: 'split', text: 'Load <b>' + hex(a, 3) + '</b>. The address splits into ' +
        fieldSpans(f, g) + ' of the 32-byte line.' }));

      var parts = [];
      for (w = 0; w < g.ways; w++) {
        parts.push('way ' + w + ': ' + (cmp[w] === 'inv' ? 'invalid' :
          cmp[w] === 'hit' ? 'tag ' + hex(f.tag, 2) + ' matches' :
          'tag ' + hex(set[w].tag, 2) + ' differs'));
      }
      var who = g.ways === 1 ? 'Its one way is' : 'All ' + g.ways + ' ways are';
      if (hitWay >= 0) st.hits++; else st.misses++;
      st.log.push({ a: a, hit: hitWay >= 0 });
      push(snap({ phase: 'lookup', cmp: cmp, text: (g.ib ? 'Set ' + f.set : 'The set') + ' is read. ' + who +
        ' checked at once (' + parts.join('; ') + '). ' +
        (hitWay >= 0 ? '<b class="ok">Hit.</b>' : '<b class="ko">Miss.</b>') }));

      if (hitWay >= 0) {
        plruTouch(st.plru[f.set], g.ways, hitWay);
        var nv = plruVictim(st.plru[f.set], g.ways);
        push(snap({ phase: 'hit', way: hitWay, cmp: cmp, text: 'Word ' + f.word + ' comes straight from way ' + hitWay +
          ', in the same cycle with HIT_MODE = "LATE": no trip to memory.' +
          (g.ways > 1 ? ' The pseudo-LRU bits now point at way ' + nv + ', the next victim.' : '') }));
        return;
      }

      var victim = -1, why;
      for (w = 0; w < g.ways; w++) if (!set[w].v) { victim = w; break; }
      if (victim >= 0) {
        why = g.ways === 1 ? 'The line can only go to way 0, which is empty.'
          : 'Victim: way ' + victim + '. An invalid way is always taken first.';
      } else {
        victim = plruVictim(st.plru[f.set], g.ways);
        var old = hex(set[victim].tag, 2);
        why = g.ways === 1
          ? 'Direct-mapped: the line can only go to way 0, so the line with tag ' + old + ' is evicted. That is a <b>conflict miss</b>.'
          : (g.ways === 2 ? 'Both ways are valid: the LRU bit names way ' + victim + ', the least recently used.'
                    : 'Every way is valid: the tree pseudo-LRU bits pick way ' + victim + ', an approximation of the least recently used.') +
            ' Its line (tag ' + old + ') is evicted.';
      }
      set[victim].v = 0; set[victim].words = 0;
      plruTouch(st.plru[f.set], g.ways, victim);
      push(snap({ phase: 'victim', way: victim, cmp: cmp, text: why +
        (g.ways > 1 ? ' The new line becomes the most recently used.' : '') }));

      var order = [];
      for (var k = 0; k < LINE_WORDS; k++) order.push((f.word + k) % LINE_WORDS);
      set[victim].words = 0xFF; set[victim].tag = f.tag;
      push(snap({ phase: 'fill', way: victim, order: order, text: 'The line is read from memory, ' + LINE_WORDS +
        ' words, <b>critical word first</b>: ' + order.join(' ') + '. The load completes in the cycle after word ' + f.word +
        ' arrives; the rest of the line fills behind it.' }));

      set[victim].v = 1;
      push(snap({ phase: 'commit', way: victim, text: 'The last word is in: tag ' + hex(f.tag, 2) +
        ' and the valid bit are written. The line is committed, and the next load from it hits.' }));
    });
    return out;
  }

  /* ---- styles ---- */
  var CSS = [
    '.arvc{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-t:var(--orange,#f07f2e);--c-i:var(--blue,#7cc0ea);--c-o:var(--tan,#d9b48f);--c-ok:#4ade80;--c-ko:#f87171;',
    'background:var(--c-bg);color:var(--c-fg);border:1px solid var(--c-line);border-radius:12px;',
    'padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:780px}',
    '.arvc *{box-sizing:border-box}',
    '.arvc table{width:auto;font-size:inherit}.arvc th,.arvc td{border:0;background:none}',
    '.arvc .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:12px}',
    '.arvc .ttl{font-weight:700;font-size:15px}.arvc .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvc .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden}',
    '.arvc button,.arvc select,.arvc input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:4px 10px}',
    '.arvc button{cursor:pointer}.arvc button:hover{border-color:var(--c-i)}',
    '.arvc .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvc .seg button:last-child{border-right:0}',
    '.arvc .seg button.on{background:var(--c-i);color:var(--bg,#0b0f17);font-weight:600}',
    '.arvc .addr{display:flex;align-items:flex-end;gap:14px;margin:4px 0 14px;min-height:54px}',
    '.arvc .addr .lbl{color:var(--c-mu);font-size:12px;min-width:86px}.arvc .addr .lbl b{display:block;color:var(--c-fg);font:600 18px ui-monospace,Menlo,monospace}',
    '.arvc .bits{display:flex;gap:2px}.arvc .bit{width:22px;text-align:center}',
    '.arvc .bit span{display:block;font:600 14px ui-monospace,Menlo,monospace;padding:3px 0;border-radius:4px;background:var(--c-card)}',
    '.arvc .bit.t span{background:rgba(240,127,46,.22);color:var(--c-t)}.arvc .bit.i span{background:rgba(124,192,234,.2);color:var(--c-i)}',
    '.arvc .bit.o span{background:rgba(217,180,143,.18);color:var(--c-o)}',
    '.arvc .bit i{display:block;font-style:normal;font-size:10px;color:var(--c-mu)}',
    '.arvc .flds{display:flex;gap:2px;margin-top:2px}.arvc .fld{font-size:11px;text-align:center;border-top:2px solid;white-space:nowrap}',
    '.arvc .fld.t{color:var(--c-t)}.arvc .fld.i{color:var(--c-i)}.arvc .fld.o{color:var(--c-o)}',
    '.arvc .tbl{overflow-x:auto}.arvc table{border-collapse:separate;border-spacing:0 4px;margin:0 auto 0 0}',
    '.arvc th{font-weight:600;font-size:11px;color:var(--c-mu);text-align:left;padding:0 6px}',
    '.arvc td{padding:0 6px;vertical-align:middle}.arvc td.sn{font:12px ui-monospace,Menlo,monospace;color:var(--c-mu);text-align:right}',
    '.arvc tr.sel td.sn{color:var(--c-i);font-weight:700}',
    '.arvc .way{display:flex;align-items:center;gap:4px;padding:4px 6px;border:1px solid var(--c-line);border-radius:7px;background:var(--c-card);transition:border-color .2s,box-shadow .2s}',
    '.arvc tr.sel .way{border-color:rgba(124,192,234,.55)}',
    '.arvc .way.hit{border-color:var(--c-ok);box-shadow:0 0 0 2px rgba(74,222,128,.25)}',
    '.arvc .way.miss{border-color:rgba(248,113,113,.55)}',
    '.arvc .way.vic{border-color:var(--c-t);box-shadow:0 0 0 2px rgba(240,127,46,.3)}',
    '.arvc .v{font:600 11px ui-monospace,Menlo,monospace;width:14px;text-align:center;color:var(--c-mu)}.arvc .v.on{color:var(--c-ok)}',
    '.arvc .tg{font:600 12px ui-monospace,Menlo,monospace;width:38px;color:var(--c-t)}.arvc .tg.off{color:#4a5874}',
    '.arvc .wd{display:flex;gap:2px}.arvc .w{width:13px;height:16px;border-radius:3px;background:#0d1320;border:1px solid #223049;font:9px/14px ui-monospace,Menlo,monospace;text-align:center;color:var(--bg,#0b0f17)}',
    '.arvc .w.f{background:#33507a;border-color:#3d5f8f}.arvc .w.r{background:var(--c-ok);border-color:var(--c-ok)}',
    '.arvc .w.n{background:#7a5a33;border-color:#8f6a3d;color:var(--c-fg)}.arvc .w.n.r{background:var(--c-ok);color:var(--bg,#0b0f17)}',
    '.arvc .w4 .w{width:9px}.arvc .w4 .tg{width:32px}.arvc .w4 td{padding:0 3px}.arvc .w4 .way{padding:4px 4px;gap:3px}',
    '.arvc .lru{font:12px ui-monospace,Menlo,monospace;color:var(--c-mu)}',
    '.arvc .say{margin:12px 0 10px;padding:10px 12px;border-left:3px solid var(--c-i);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvc .say .t{color:var(--c-t)}.arvc .say .i{color:var(--c-i)}.arvc .say .o{color:var(--c-o)}.arvc .ok{color:var(--c-ok)}.arvc .ko{color:var(--c-ko)}',
    '.arvc .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;justify-content:space-between}',
    '.arvc .ctl{display:flex;gap:6px;flex-wrap:wrap;align-items:center}.arvc input{width:76px;font-family:ui-monospace,Menlo,monospace}',
    '.arvc .tally{color:var(--c-mu);font-size:13px}.arvc .tally b{color:var(--c-fg)}',
    '.arvc .log{display:flex;gap:4px;flex-wrap:wrap;margin-top:10px;min-height:22px}',
    '.arvc .log span{font:11px ui-monospace,Menlo,monospace;padding:1px 6px;border-radius:5px;background:var(--c-card);border:1px solid var(--c-line)}',
    '.arvc .log span.h{color:var(--c-ok)}.arvc .log span.m{color:var(--c-ko)}.arvc .log span.cur{border-color:var(--c-fg)}',
    '.arvc .hint{color:var(--c-mu);font-size:12.5px;margin-top:6px}',
    '.arvc .calc{margin-top:14px;padding-top:12px;border-top:1px dashed var(--c-line);color:var(--c-mu);font-size:13px}',
    '.arvc .calc select{padding:2px 6px}.arvc .calc b{color:var(--c-fg);font-family:ui-monospace,Menlo,monospace}',
    '.arvc .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvc.rec{border-radius:0;border:0}',
    '.arvc :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvc .seg button:focus-visible{outline-offset:-3px}',
    '.arvc .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvc,.arvc *{transition:none!important;animation:none!important}}'
  ].join('');

  function addStyle() {
    if (document.getElementById('arvc-style')) return;
    var s = document.createElement('style'); s.id = 'arvc-style'; s.textContent = CSS;
    document.head.appendChild(s);
  }

  /* ---- rendering ---- */
  function renderAddr(snap, g) {
    if (!snap.f) {
      return '<div class="addr"><div class="lbl">address<b>&ndash;</b></div><div class="hint">' +
        ADDR_BITS + '-bit addresses here (32 in arv_cache): offset ' + OFF_BITS + ' bits, index ' + g.ib +
        ' bits, tag ' + g.tb + ' bits.</div></div>';
    }
    var a = snap.a, h = '<div class="addr"><div class="lbl">load<b>' + hex(a, 3) + '</b></div><div><div class="bits">';
    for (var b = ADDR_BITS - 1; b >= 0; b--) {
      var c = b >= OFF_BITS + g.ib ? 't' : b >= OFF_BITS ? 'i' : 'o';
      h += '<div class="bit ' + c + '"><span>' + ((a >> b) & 1) + '</span><i>' + b + '</i></div>';
    }
    h += '</div><div class="flds">';
    function fld(c, n, txt) { return n ? '<div class="fld ' + c + '" style="width:' + (n * 24 - 2) + 'px">' + txt + '</div>' : ''; }
    h += fld('t', g.tb, 'tag ' + hex(snap.f.tag, 2)) + fld('i', g.ib, 'index ' + snap.f.set) +
         fld('o', OFF_BITS, 'word ' + snap.f.word + ' byte ' + snap.f.byte);
    return h + '</div></div></div>';
  }

  function renderTable(snap, g) {
    var st = snap.st, active = snap.phase !== 'idle', h = '<div class="tbl' + (g.ways === 4 ? ' w4' : '') + '"><table><tr><th>set</th>';
    for (var w = 0; w < g.ways; w++) h += '<th>way ' + w + '</th>';
    h += (g.ways > 1 ? '<th>LRU</th>' : '') + '</tr>';
    for (var s = 0; s < g.sets; s++) {
      var sel = active && snap.f && snap.f.set === s && snap.phase !== 'split';
      h += '<tr' + (sel ? ' class="sel"' : '') + '><td class="sn">' + s + '</td>';
      for (w = 0; w < g.ways; w++) {
        var L = st.lines[s][w], cls = '';
        if (sel) {
          if ((snap.phase === 'lookup' || snap.phase === 'hit') && snap.cmp) cls = snap.cmp[w] === 'hit' ? ' hit' : ' miss';
          if ((snap.phase === 'victim' || snap.phase === 'fill' || snap.phase === 'commit') && snap.way === w) cls = ' vic';
          if (snap.phase === 'hit' && snap.way === w) cls = ' hit';
        }
        h += '<td><div class="way' + cls + '"><span class="v' + (L.v ? ' on' : '') + '">' + (L.v ? 'V' : '&middot;') +
          '</span><span class="tg' + (L.v || (sel && snap.way === w && snap.phase === 'fill') ? '' : ' off') + '">' +
          (L.v || L.words ? hex(L.tag, 2) : '&ndash;&ndash;') + '</span><span class="wd">';
        for (var k = 0; k < LINE_WORDS; k++) {
          var wc = 'w', txt = '';
          var mine = sel && snap.way === w;
          if (L.words & (1 << k)) wc += ' f';
          if (mine && snap.phase === 'fill') { wc += ' n'; txt = snap.order.indexOf(k) + 1; }
          if (mine && (snap.phase === 'hit' || snap.phase === 'fill' || snap.phase === 'commit') && snap.f.word === k) wc += ' r';
          h += '<span class="' + wc + '">' + txt + '</span>';
        }
        h += '</span></div></td>';
      }
      if (g.ways > 1) h += '<td class="lru">' + plruText(st.plru[s], g.ways) + '</td>';
      h += '</tr>';
    }
    return h + '</table></div>';
  }

  function renderLog(snap) {
    var h = '<div class="log">';
    snap.st.log.forEach(function (e, n) {
      h += '<span class="' + (e.hit ? 'h' : 'm') + (n === snap.acc ? ' cur' : '') + '">' + hex(e.a, 3) + ' ' + (e.hit ? 'hit' : 'miss') + '</span>';
    });
    return h + '</div>';
  }

  function calc(el) {
    var kb = +el.querySelector('[name=kb]').value, ways = +el.querySelector('[name=ways]').value,
        lw = +el.querySelector('[name=lw]').value;
    var sets = Math.max(2, kb * 1024 / (4 * lw * ways)), ob = log2(lw) + 2, ib = log2(sets);
    el.querySelector('.res').innerHTML = 'SETS = <b>' + sets + '</b>, offset <b>' + ob + '</b> bits, index <b>' +
      ib + '</b> bits, TAG_W = <b>' + (32 - ib - log2(lw) - 2) + '</b> bits';
  }

  function mount(root, opt) {
    addStyle();
    var ways = opt.ways || 2, preset = PRESETS[opt.preset] ? opt.preset : 'conflict2';
    var seq = PRESETS[preset].seq.slice(), tl, pos = 0, timer = null;
    var el = document.createElement('div'); el.className = 'arvc' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Cache lookup, interactive figure');
    root.innerHTML = ''; root.appendChild(el);

    var opts = '';
    for (var p in PRESETS) opts += '<option value="' + p + '">' + PRESETS[p].name + '</option>';
    el.innerHTML =
      '<div class="top"><div class="ttl">Cache lookup<small>256-byte cache, 32-byte lines</small></div>' +
      '<div class="seg" role="group" aria-label="ways"><button data-w="1">1 way</button><button data-w="2">2 ways</button><button data-w="4">4 ways</button></div></div>' +
      '<div class="view"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="logw"></div><div class="foot">aRVern &middot; arv_cache &middot; interactive on the documentation website</div>' :
      '<div class="bot"><div class="ctl"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button>' +
      '<button data-a="step" title="Step">Step &#x25B6;</button><button data-a="play">Play</button></div>' +
      '<div class="ctl"><select class="pre" aria-label="example">' + opts + '</select>' +
      '<input class="ain" value="0x0A4" aria-label="address"><button data-a="load">Load</button></div></div>' +
      '<div class="hint phint"></div><div class="logw"></div>' +
      '<div class="calc">Real configuration: <select name="kb" aria-label="cache size in KB"><option>1</option><option>2</option><option>4</option><option>8</option>' +
      '<option selected>16</option><option>32</option><option>64</option></select> KB, <select name="ways" aria-label="ways"><option>1</option>' +
      '<option selected>2</option><option>4</option></select> ways, <select name="lw" aria-label="words per line"><option selected>8</option><option>16</option></select>' +
      '-word lines &rarr; <span class="res" aria-live="polite"></span></div>');

    var view = el.querySelector('.view'), say = el.querySelector('.say'), logw = el.querySelector('.logw');

    function rebuild(keepPos) { tl = timeline(seq, ways); pos = keepPos ? Math.min(keepPos, tl.length - 1) : 0; }
    function draw() {
      var g = geom(ways), snap = tl[pos];
      view.innerHTML = renderAddr(snap, g) + renderTable(snap, g);
      say.innerHTML = snap.text;
      logw.innerHTML = renderLog(snap) + '<div class="tally" style="margin-top:6px"><b>' + snap.st.hits + '</b> hits, <b>' +
        snap.st.misses + '</b> misses' + (snap.st.log.length ? ' (' + Math.round(100 * snap.st.hits / snap.st.log.length) + ' % hit rate)' : '') + '</div>';
      [].forEach.call(el.querySelectorAll('.seg button'), function (b) { b.classList.toggle('on', +b.getAttribute('data-w') === ways); b.setAttribute('aria-pressed', String(!!(+b.getAttribute('data-w') === ways))); });
      var hint = el.querySelector('.phint'); if (hint) hint.textContent = PRESETS[preset] && seq.length === PRESETS[preset].seq.length ? PRESETS[preset].hint : '';
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() {
      if (pos >= tl.length - 1) { stop(); draw(); return; }
      pos++; draw();
      var ph = tl[pos].phase;
      timer = setTimeout(tick, ph === 'hit' || ph === 'split' ? 1300 : 2200);
    }

    rebuild();
    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', tl.length);
      pos = Math.max(0, Math.min(opt.frame || 0, tl.length - 1));
      draw(); return;
    }

    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var w = b.getAttribute('data-w'), a = b.getAttribute('data-a');
      if (w) { stop(); ways = +w; rebuild(); }
      else if (a === 'reset') { stop(); pos = 0; }
      else if (a === 'back') { stop(); pos = Math.max(0, pos - 1); }
      else if (a === 'step') { stop(); pos = Math.min(tl.length - 1, pos + 1); }
      else if (a === 'play') { if (timer) stop(); else { if (pos >= tl.length - 1) pos = 0; tick(); return; } }
      else if (a === 'load') {
        var v = parseInt(el.querySelector('.ain').value, 16);
        if (isNaN(v)) return;
        stop(); seq.push(v & ((1 << ADDR_BITS) - 1) & ~3);
        var start = tl.length; rebuild(); pos = start;
      }
      draw();
    });
    el.querySelector('.pre').value = preset;
    el.querySelector('.pre').addEventListener('change', function (e) {
      stop(); preset = e.target.value; seq = PRESETS[preset].seq.slice(); rebuild(); draw();
    });
    var cel = el.querySelector('.calc');
    [].forEach.call(cel.querySelectorAll('select'), function (s) { s.addEventListener('change', function () { calc(cel); }); });
    calc(cel);
    draw();
  }

  function init() {
    var q = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (m, k, v) { q[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="cache-lookup"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, q.record ? { record: 1, ways: +q.ways || 2, preset: q.preset, frame: +q.frame || 0, count: !!q.count }
                           : { ways: +(root.getAttribute('data-ways') || 2), preset: root.getAttribute('data-preset') || 'conflict2' });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
