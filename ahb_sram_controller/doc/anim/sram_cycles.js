/*
 * Interactive AHB SRAM controller timeline, for the ahb_sram_controller documentation
 * ("Operation").
 *
 * Mounts on every element with data-arv-anim="sram-cycles". Self-contained. The user lists
 * up to six address phases (read, write of byte / half-word / word, or idle); the widget
 * runs a cycle-exact transcription of ahb_sram_controller.v on them (hsel_i = hready_i = 1,
 * NONSEQ) and shows every cycle:
 *  - aph_valid = hsel & hready & htrans[1]; state_nxt per the four-state FSM;
 *  - write strobes from hsize[1:0] and haddr[1:0] (half-word: haddr[1] only; word: all
 *    lanes; 2'b11: none), captured with the word address at the write address phase;
 *  - write data phase (state WRITE): sram_din_o = hwdata_i, committed at the edge that
 *    ends it, unless a read address phase takes the port: hwdata_i goes to hwdata_pause
 *    and the write is restored on the first cycle without a read address phase;
 *  - a read of the paused word takes the enabled lanes from hwdata_pause, the others from
 *    the SRAM (two 4-bit gates registered at the read address phase);
 *  - hreadyout_o = 1, hresp_o = 0 always: no wait state, no ERROR.
 * The SRAM model: a read at edge k returns its word throughout cycle k+1; a word written
 * at edge k reads back written at edge k+1.
 *
 * Record mode (for the GIF on GitHub): ?record=1&preset=P&frame=N; &count=1 writes the
 * number of frames into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvsr{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);--c-rd:#facc15;--c-pw:#a78bfa;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvsr *{box-sizing:border-box}',
    '.arvsr .top{display:flex;flex-wrap:wrap;gap:6px 16px;align-items:center;justify-content:space-between;margin-bottom:8px}',
    '.arvsr .ttl{font-weight:700;font-size:15px}.arvsr .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvsr .row{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px}',
    '.arvsr button,.arvsr select,.arvsr input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:2px 6px}',
    '.arvsr button{cursor:pointer;padding:3px 9px}',
    '.arvsr button:focus-visible,.arvsr select:focus-visible,.arvsr input:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.arvsr .slots{display:grid;grid-template-columns:repeat(6,1fr);gap:6px;margin-bottom:8px}',
    '.arvsr .slot{background:var(--c-card);border:1px solid var(--c-line);border-radius:8px;padding:5px 6px;font-size:11.5px;color:var(--c-mu);display:flex;flex-direction:column;gap:3px}',
    '.arvsr .slot.cur{border-color:var(--c-tan)}.arvsr .slot b{color:var(--c-fg);font-weight:600}',
    '.arvsr .slot select,.arvsr .slot input{width:100%;font-size:12px}.arvsr .slot input{font-family:ui-monospace,Menlo,monospace}',
    '.arvsr .slot .pr{display:flex;gap:3px}.arvsr .slot .pr>*{min-width:0}.arvsr .slot .pr input{flex:0 0 34px;padding:2px 4px}.arvsr .slot .pr select{flex:1 1 auto;padding:2px 2px}.arvsr .slot :disabled{opacity:.4}',
    '.arvsr .wrap{overflow-x:auto}',
    '.arvsr table{border-collapse:collapse;width:100%;table-layout:fixed;font:11.5px ui-monospace,Menlo,monospace}',
    '.arvsr th,.arvsr td{border-bottom:1px solid var(--c-line);padding:2px 3px;text-align:center;white-space:nowrap;overflow:hidden;height:21px}',
    '.arvsr th{color:var(--c-mu);font:600 11px Inter,system-ui,sans-serif}.arvsr th.cur,.arvsr td.cur{background:rgba(217,180,143,.13)}',
    '.arvsr .l{position:sticky;left:0;z-index:1;background:var(--c-bg);text-align:left;color:var(--c-mu);width:108px;font:11.5px ui-monospace,Menlo,monospace}.arvsr .vh{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}.arvsr tr.g td,.arvsr tr.g th{border-bottom:0;color:var(--c-mu);font:600 10px Inter,system-ui,sans-serif;letter-spacing:.06em;text-align:left;padding-top:5px;height:auto}',
    '.arvsr .W{color:var(--c-or);font-weight:700}.arvsr .R{color:var(--c-rd);font-weight:700}.arvsr .P{color:var(--c-pw);font-weight:700}.arvsr .z{color:var(--c-mu)}',
    '.arvsr .f{color:var(--c-or);font-weight:700}',
    '.arvsr .mem{display:flex;flex-wrap:wrap;gap:6px 14px;margin:8px 0 2px;font-size:11.5px;color:var(--c-mu);align-items:flex-end}',
    '.arvsr .wd{display:flex;flex-direction:column;gap:2px}.arvsr .ln{display:flex;gap:2px}',
    '.arvsr .by{width:30px;text-align:center;font:600 12px ui-monospace,Menlo,monospace;border:1px solid var(--c-line);border-radius:4px;background:var(--c-card);color:var(--c-fg);padding:1px 0}',
    '.arvsr .by.wr{border-color:var(--c-or);background:var(--c-or);color:#0b0f17}.arvsr .by.en{border-color:var(--c-pw)}.arvsr .by.off{color:var(--c-mu);opacity:.55}',
    '.arvsr .say{margin:8px 0;padding:9px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:70px;font-size:13.5px}',
    '.arvsr .bot{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center}',
    '.arvsr .key{font-size:11.5px;color:var(--c-mu)}',
    '.arvsr .foot{margin-top:6px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvsr.rec{border-radius:0;border:0}',
    '@media (max-width:640px){.arvsr{padding:12px}.arvsr .slots{grid-template-columns:repeat(3,1fr)}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvsr-style')) return;
    var s = document.createElement('style'); s.id = 'arvsr-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  function hx(v, n) { return (v >>> 0).toString(16).toUpperCase().padStart(n, '0'); }
  var NS = 6, SZ = ['byte', 'half', 'word', "2'b11"], SZO = ['byte', 'half', 'word', '11'];
  var IDLE = 0, READ = 2, RPW = 3, WRITE = 4, SNAME = { 0: 'IDLE', 2: 'READ', 3: 'RPW', 4: 'WRITE' };

  var PRESETS = [
    { t: 'Write then read another word (pause and restore)', s: [['I', 0, 2], ['I', 0, 2], ['W', 0x10, 2, 0xDEADBEEF], ['R', 0x14, 2]] },
    { t: 'Write then read the same word (forwarding)', s: [['I', 0, 2], ['I', 0, 2], ['W', 0x12, 1, 0xBEEF], ['R', 0x10, 2]] },
    { t: 'Byte, odd half-word and word stores, then reads', s: [['W', 0x11, 0, 0xAB], ['W', 0x17, 1, 0xBEEF], ['W', 0x18, 2, 0xDEADBEEF], ['R', 0x10, 2], ['R', 0x14, 2]] },
    { t: 'A read stream holds the paused write', s: [['W', 0x13, 0, 0x5A], ['R', 0x14, 2], ['R', 0x10, 2], ['R', 0x18, 2]] },
    { t: 'Write during a pause: restore and capture in one cycle', s: [['W', 0x10, 2, 0xDEADBEEF], ['R', 0x14, 2], ['W', 0x14, 0, 0x99], ['R', 0x14, 2]] },
    { t: "hsize = 2'b11: no lane written, still OKAY", s: [['W', 0x10, 3, 0x12345678], ['R', 0x10, 2]] }
  ];

  function memInit(w) { return (((w & 15) << 28) | ((w & 15) << 20) | ((w & 15) << 12) | ((w & 15) << 4) | 0x03020100) >>> 0; }
  function strobes(a, sz) {
    if (sz === 0) return 1 << (a & 3);
    if (sz === 1) return (a & 2) ? 0xC : 0x3;
    if (sz === 2) return 0xF;
    return 0;
  }
  function placed(a, sz, d) {   // what the manager drives on hwdata_i: the data on its lanes
    if (sz === 0) return { v: ((d & 0xFF) << (8 * (a & 3))) >>> 0, m: 1 << (a & 3) };
    if (sz === 1) return { v: ((d & 0xFFFF) << ((a & 2) ? 16 : 0)) >>> 0, m: (a & 2) ? 0xC : 0x3 };
    return { v: d >>> 0, m: 0xF };
  }
  function lane(v, l) { return (v >>> (8 * l)) & 0xFF; }

  /* cycle-exact transcription of ahb_sram_controller.v */
  function simulate(slots) {
    var n = slots.length; while (n > 0 && slots[n - 1].k === 'I') n--;
    var NC = Math.max(n, 1) + 2, mem = {}, out = [];
    function rd(w) { return w in mem ? mem[w] : memInit(w); }
    var st = IDLE, bufA = 0, bufE = 0, pauseV = 0, pauseM = 0, rdPost = 0, rfpPost = 0, dout = null, hw = null;
    for (var c = 0; c < NC; c++) {
      var t = c < slots.length ? slots[c] : { k: 'I' };
      var ar = t.k === 'R', aw = t.k === 'W', av = ar || aw, wa = (t.a >> 2) & 63;
      var nx;
      if (st === IDLE || st === READ) nx = aw ? WRITE : ar ? READ : IDLE;
      else if (st === WRITE) nx = ar ? RPW : aw ? WRITE : IDLE;
      else nx = aw ? WRITE : ar ? RPW : IDLE;
      var rdc = (nx >> 1) & 1, wrc = st === WRITE, pause = wrc && ar, restore = st === RPW && !ar;
      var act = (wrc && !pause) || restore;
      var o = { c: c, t: t, st: st, nx: nx, hw: hw, pause: pause, restore: restore, act: act, rdc: rdc };
      o.cen = (rdc || act) ? 0 : 1;
      o.addr = rdc ? wa : act ? bufA : null;
      o.wen = act ? (~bufE & 0xF) : 0xF;
      o.din = (wrc && !pause) ? (hw ? hw.v : 0) : restore ? pauseV : null;
      o.dinM = (wrc && !pause) ? (hw ? hw.m : 0) : restore ? pauseM : 0;
      var rfp = rdc && (nx & 1) && bufA === wa;
      o.rfp = rfp;
      o.dout = dout; o.rdPost = rdPost; o.rfpPost = rfpPost; o.pauseV = pauseV; o.pauseM = pauseM; o.bufA = bufA; o.bufE = bufE;
      var hr = 0; for (var l = 0; l < 4; l++) {
        if ((rdPost >> l) & 1) hr |= lane(dout || 0, l) << (8 * l);
        if ((rfpPost >> l) & 1) hr |= lane(pauseV, l) << (8 * l);
      }
      o.hrdata = hr >>> 0; o.rdata = (rdPost | rfpPost) !== 0;
      o.hclk = av || st !== IDLE;
      // the edge that ends cycle c
      o.wrote = 0; var nd = null;
      if (!o.cen) {
        if (o.wen !== 0xF) {
          var w = rd(o.addr), e = ~o.wen & 0xF;
          for (l = 0; l < 4; l++) if ((e >> l) & 1) w = (w & ~(0xFF << (8 * l))) | (lane(o.din, l) << (8 * l));
          mem[o.addr] = w >>> 0; o.wrote = e;
        } else nd = rd(o.addr);
      }
      o.mem = {}; for (var k in mem) o.mem[k] = mem[k];
      var nHw = aw ? placed(t.a, t.sz, t.d) : null;
      if (nx & 4) { bufA = wa; bufE = strobes(t.a, t.sz); }
      if (pause) { pauseV = hw ? hw.v : 0; pauseM = hw ? hw.m : 0; }
      var rfpE = rfp ? o.bufE : 0;
      rdPost = rdc ? (~rfpE & 0xF) : 0; rfpPost = rfpE;
      dout = nd; hw = nHw; st = nx;
      out.push(o);
    }
    return { cyc: out, NC: NC, memInit: memInit };
  }

  function mount(root, opt) {
    addStyle();
    var S = { preset: 0, cyc: 0, slots: [] }, R = null, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = 'arvsr' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive AHB SRAM controller timeline: byte lanes, the write path and read-after-write');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">AHB SRAM controller, cycle by cycle<small>one address phase per cycle &middot; zero wait states</small></div></div>' +
      '<div class="row"><label>example <select name="preset" aria-label="Example sequence">' + PRESETS.map(function (p, i) { return '<option value="' + i + '">' + p.t + '</option>'; }).join('') + '</select></label></div>' +
      '<div class="slots"></div><div class="wrap"><table></table></div><div class="mem"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">ahb_sram_controller &middot; cycle by cycle &middot; interactive on the documentation website</div>' :
        '<div class="bot"><button data-a="reset" aria-label="Back to cycle 0">&#x23EE;</button><button data-a="back" aria-label="Previous cycle">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button>' +
        '<span class="key"><span class="W">W</span> write &middot; <span class="R">R</span> read &middot; <span class="P">RPW</span> read with a write paused &middot; <span class="f">orange bytes</span>: from the pause buffer</span></div>');

    function loadPreset(i) {
      S.preset = i; S.slots = [];
      for (var k = 0; k < NS; k++) {
        var p = PRESETS[i].s[k];
        S.slots.push(p ? { k: p[0], a: p[1], sz: p[2], d: p[3] || 0 } : { k: 'I', a: 0, sz: 2, d: 0 });
      }
      run(); S.cyc = 0;
    }
    function run() { R = simulate(S.slots); if (S.cyc >= R.NC) S.cyc = R.NC - 1; }
    function slotsUI() {
      var h = '';
      S.slots.forEach(function (s, i) {
        h += '<div class="slot" data-i="' + i + '"><b>cycle ' + i + '</b>' +
          '<select name="k" aria-label="Cycle ' + i + ' transfer"><option value="I">idle</option><option value="R">read</option><option value="W">write</option></select>' +
          '<div class="pr"><input name="a" aria-label="Cycle ' + i + ' byte address, hexadecimal" maxlength="2"><select name="sz" aria-label="Cycle ' + i + ' size">' +
          SZO.map(function (z, j) { return '<option value="' + j + '">' + z + '</option>'; }).join('') + '</select></div>' +
          '<input name="d" aria-label="Cycle ' + i + ' write data, hexadecimal" maxlength="8"></div>';
      });
      el.querySelector('.slots').innerHTML = h;
      syncSlots();
    }
    function syncSlots() {
      [].forEach.call(el.querySelectorAll('.slot'), function (d, i) {
        var s = S.slots[i];
        d.querySelector('[name=k]').value = s.k; d.querySelector('[name=a]').value = hx(s.a, 2);
        d.querySelector('[name=sz]').value = String(s.sz); d.querySelector('[name=d]').value = hx(s.d, s.sz === 0 ? 2 : s.sz === 1 ? 4 : 8);
        d.querySelector('[name=a]').disabled = s.k === 'I'; d.querySelector('[name=sz]').disabled = s.k === 'I';
        d.querySelector('[name=d]').disabled = s.k !== 'W';
        d.classList.toggle('cur', i === S.cyc);
      });
      el.querySelector('[name=preset]').value = String(S.preset);
    }
    function lanesTxt(v, m, hiM) {   // bytes high to low, '··' where the manager drives nothing
      var s = '0x'; for (var l = 3; l >= 0; l--) {
        var b = (m >> l) & 1 ? hx(lane(v, l), 2) : '··';
        s += (hiM >> l) & 1 ? '<span class="f">' + b + '</span>' : b;
      }
      return s;
    }
    function cell(o, k) {
      var t = o.t;
      switch (k) {
        case 'aph': return t.k === 'I' ? '<span class="z">idle</span>' : '<span class="' + t.k + '">' + t.k + ' ' + hx(t.a, 2) + ' ' + (t.k === 'W' ? SZ[t.sz].replace("2'b11", '11') : '') + '</span>';
        case 'hw': return o.hw ? '<span class="W">' + (o.hw.m === 0xF ? '0x' + hx(o.hw.v, 8) : lanesTxt(o.hw.v, o.hw.m, 0)) + '</span>' : '<span class="z">&ndash;</span>';
        case 'rdy': return '1';
        case 'hr': return o.rdata ? '<span class="R">' + lanesTxt(o.hrdata, 0xF, o.rfpPost) + '</span>' : '<span class="z">0</span>';
        case 'st': return '<span class="' + (o.st === WRITE ? 'W' : o.st === READ ? 'R' : o.st === RPW ? 'P' : 'z') + '">' + SNAME[o.st] + '</span>';
        case 'cen': return o.cen ? '<span class="z">1</span>' : '<b>0</b>';
        case 'ad': return o.addr === null ? '<span class="z">0</span>' : '<span class="' + (o.rdc ? 'R' : 'W') + '">0x' + hx(o.addr, 2) + '</span>';
        case 'wen': return o.wen === 0xF ? '<span class="z">1111</span>' : '<span class="W">' + (o.wen | 16).toString(2).slice(1) + '</span>';
        case 'din': return o.din === null ? '<span class="z">0</span>' : '<span class="W">' + (o.dinM === 0xF ? '0x' + hx(o.din, 8) : lanesTxt(o.din, o.dinM, 0)) + '</span>';
        case 'dout': return o.dout === null ? '<span class="z">&ndash;</span>' : '0x' + hx(o.dout, 8);
        case 'pb': return o.pauseM ? lanesTxt(o.pauseV, o.pauseM, 0) : '<span class="z">0</span>';
        case 'ce': return o.hclk ? '1' : '<span class="z">0</span>';
      }
      return '';
    }
    var ROWS = [['g', 'AHB'], ['aph', 'address phase'], ['hw', 'hwdata_i'], ['rdy', 'hreadyout_o'], ['hr', 'hrdata_o'],
      ['g', 'FSM'], ['st', 'state'], ['g', 'SRAM PORT'], ['cen', 'sram_cen_o'], ['ad', 'sram_addr_o'], ['wen', 'sram_wen_o'], ['din', 'sram_din_o'], ['dout', 'sram_dout_i'],
      ['g', 'INSIDE'], ['pb', 'hwdata_pause'], ['ce', 'hclk_en_o']];
    function drawTable() {
      var h = '<caption class="vh">AHB SRAM controller signals per cycle, up to cycle ' + S.cyc + '</caption><colgroup><col style="width:108px">' + R.cyc.map(function () { return '<col>'; }).join('') + '</colgroup><tr><th scope="col" class="l"><span class="vh">signal</span></th>';
      R.cyc.forEach(function (o) { h += '<th scope="col" class="' + (o.c === S.cyc ? 'cur' : '') + '">' + o.c + '</th>'; });
      h += '</tr>';
      ROWS.forEach(function (r) {
        if (r[0] === 'g') { h += '<tr class="g"><th scope="rowgroup" class="l">' + r[1] + '</th><td colspan="' + R.NC + '"></td></tr>'; return; }
        h += '<tr><th scope="row" class="l">' + r[1] + '</th>';
        R.cyc.forEach(function (o) { h += '<td class="' + (o.c === S.cyc ? 'cur' : '') + '">' + (o.c <= S.cyc ? cell(o, r[0]) : '') + '</td>'; });
        h += '</tr>';
      });
      var tb = el.querySelector('table'); tb.style.minWidth = (108 + R.NC * 80) + 'px'; tb.innerHTML = h;
      var wr = el.querySelector('.wrap'), cur = tb.querySelector('th.cur');
      if (cur && wr.scrollWidth > wr.clientWidth) wr.scrollLeft = Math.max(0, cur.offsetLeft - 108 - (wr.clientWidth - 108 - cur.offsetWidth) / 2);
    }
    function drawMem() {
      var o = R.cyc[S.cyc], words = {}, list = [];
      S.slots.forEach(function (s) { if (s.k !== 'I') { var w = (s.a >> 2) & 63; if (!words[w]) { words[w] = 1; list.push(w); } } });
      list.sort(function (a, b) { return a - b; });
      var h = '<span style="align-self:center">SRAM after the edge<br>that ends cycle ' + S.cyc + ':</span>';
      list.forEach(function (w) {
        var v = w in o.mem ? o.mem[w] : memInit(w), wr = o.wrote && o.addr === w && !o.rdc ? o.wrote : 0, ln = '';
        for (var l = 3; l >= 0; l--) ln += '<span class="by' + ((wr >> l) & 1 ? ' wr' : '') + '" title="lane ' + l + '">' + hx(lane(v, l), 2) + '</span>';
        h += '<div class="wd"><span>0x' + hx(w * 4, 2) + ' (word ' + hx(w, 2) + ')</span><div class="ln">' + ln + '</div></div>';
      });
      var pb = '', pm = o.pause ? (o.hw ? o.hw.m : 0) : o.pauseM, pv = o.pause ? (o.hw ? o.hw.v : 0) : o.pauseV;
      var pending = o.pause || (o.st === RPW && !o.restore);
      for (var l = 3; l >= 0; l--) pb += '<span class="by ' + ((pm >> l) & 1 ? 'en' : 'off') + '">' + ((pm >> l) & 1 ? hx(lane(pv, l), 2) : '··') + '</span>';
      h += '<div class="wd"><span class="P">pause buffer' + (pending ? ' (pending)' : '') + '</span><div class="ln">' + (pending ? pb : '<span class="by off">&ndash;</span>') + '</div></div>';
      el.querySelector('.mem').innerHTML = h;
    }
    function lanesList(m) { var a = []; for (var l = 3; l >= 0; l--) if ((m >> l) & 1) a.push(l); return a.length ? (a.length > 1 ? 'lanes ' : 'lane ') + a.join(', ') : 'no lane'; }
    function explain() {
      var o = R.cyc[S.cyc], t = o.t, s = [];
      if (t.k === 'W') {
        var e = strobes(t.a, t.sz);
        s.push('<b>Write address phase</b> to 0x' + hx(t.a, 2) + ' (' + SZ[t.sz] + '). The controller only records the word address 0x' + hx((t.a >> 2) & 63, 2) + ' and the strobes for ' + lanesList(e) +
          (t.sz === 1 && (t.a & 1) ? ' (haddr[0] is ignored: the aligned half-word)' : t.sz === 2 && (t.a & 3) ? ' (haddr[1:0] is ignored: the aligned word)' : t.sz === 3 ? " (hsize[1:0] = 2'b11 matches no strobe)" : '') + '; the data comes in the next cycle.');
      } else if (t.k === 'R') {
        s.push('<b>Read address phase</b> to 0x' + hx(t.a, 2) + ': <code>sram_cen_o</code> drops and the word address 0x' + hx((t.a >> 2) & 63, 2) + ' goes to the SRAM in this same cycle.');
      }
      if (o.st === WRITE && !o.pause) s.push(o.bufE ? 'This is the write&rsquo;s <b>data phase</b>: <code>hwdata_i</code> goes straight to <code>sram_din_o</code> and ' + lanesList(o.bufE) + ' of word 0x' + hx(o.bufA, 2) + (o.bufE & (o.bufE - 1) ? ' are' : ' is') + ' written at the edge that ends the cycle.' : 'This is the write&rsquo;s <b>data phase</b>, but no strobe is set: <code>sram_cen_o</code> is low with <code>sram_wen_o</code> = 1111, so the macro sees a read whose data is never used, and the word is unchanged. The transfer still completes with OKAY.');
      if (o.pause) s.push('The read and the write&rsquo;s data phase want the single SRAM port in the same cycle: the <b>read gets it</b>. <code>hwdata_i</code> is captured into <code>hwdata_pause</code> and the write waits (state RPW next).');
      if (o.rfp) s.push('The read targets the <b>paused word</b>: next cycle the pause buffer supplies ' + lanesList(o.bufE) + ' and the SRAM the other lanes.');
      if (o.st === RPW && !o.restore) s.push('Another read address phase: the paused write keeps waiting.');
      if (o.restore) s.push('No read address phase: the paused write is <b>restored</b> from the buffers and written at the edge that ends this cycle.');
      if (o.rdata) s.push('<code>hrdata_o</code> returns word 0x' + hx(R.cyc[o.c - 1].addr, 2) + (o.rfpPost ? ', merged: orange bytes from the pause buffer, the rest from the SRAM, so the read sees the earlier write' : ' from <code>sram_dout_i</code>') + '.');
      if (!s.length) s.push(o.st === IDLE ? 'Nothing to do: the SRAM is idle and <code>hclk_en_o</code> is low.' : 'The data phase ends.');
      if (S.cyc === 0) s.push('<code>hreadyout_o</code> is 1 in every cycle: no wait state, ever.');
      return '<b>Cycle ' + S.cyc + '.</b> ' + s.join(' ');
    }
    function draw() { syncSlots(); drawTable(); drawMem(); var sy = el.querySelector('.say'); sy.setAttribute('aria-live', timer ? 'off' : 'polite'); sy.innerHTML = explain(); var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play'; }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (S.cyc >= R.NC - 1) { stop(); draw(); return; } S.cyc++; draw(); timer = setTimeout(tick, 1600); }

    if (opt.record) {
      loadPreset(Math.min(opt.preset || 0, PRESETS.length - 1));
      if (opt.count) root.setAttribute('data-count', R.NC);
      slotsUI(); S.cyc = Math.min(opt.frame || 0, R.NC - 1); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (a === 'reset') { stop(); S.cyc = 0; }
      else if (a === 'back') { stop(); S.cyc = Math.max(0, S.cyc - 1); }
      else if (a === 'step') { stop(); S.cyc = Math.min(R.NC - 1, S.cyc + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) S.cyc = R.NC - 1; else { if (S.cyc >= R.NC - 1) S.cyc = 0; tick(); return; } }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name'); stop();
      if (n === 'preset') { loadPreset(+t.value); draw(); return; }
      var d = t.closest('.slot'); if (!d) return;
      var s = S.slots[+d.getAttribute('data-i')];
      if (n === 'k') s.k = t.value;
      else if (n === 'sz') s.sz = +t.value;
      else if (n === 'a') { var v = parseInt(t.value, 16); if (!isNaN(v) && v >= 0 && v <= 0xFF) s.a = v; }
      else if (n === 'd') { var x = parseInt(t.value, 16); if (!isNaN(x)) s.d = x >>> 0; }
      if (s.sz === 0) s.d &= 0xFF; else if (s.sz === 1) s.d &= 0xFFFF;
      run(); draw();
    });
    loadPreset(0); slotsUI(); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="sram-cycles"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, preset: +qs.preset || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
