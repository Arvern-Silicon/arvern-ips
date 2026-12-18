/*
 * Interactive GPIO pin, for the apb_gpio documentation ("Interrupts").
 *
 * Mounts on every element with data-arv-anim="gpio-pin". Self-contained. One pin, clock
 * cycle by clock cycle, with the register-level model of the input path: the two-stage
 * synchroniser (SYNC_EN=1) or none (SYNC_EN=0), the input register held at 0 while IN_EN=0,
 * the flush pipeline after IN_EN is set, edge detection against the previous sample, the
 * latched edge bit with its write-1-to-clear (a same-cycle edge wins), the live level
 * conditions, IRQ_EN, the wake request, and the internal input-path clock gate
 * (INP_CGATE_EN=1). With OE set the pin carries OUTPUT, toggled by OUT_TGL writes, and
 * reads back through the input path. The user clicks the pin, IN_EN, W1C and OUT_TGL rows.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N; &count=1 writes the number of
 * frames into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvgp{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvgp *{box-sizing:border-box}',
    '.arvgp .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvgp .ttl{font-weight:700;font-size:15px}.arvgp .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvgp .row{display:flex;flex-wrap:wrap;gap:6px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px;min-height:30px}',
    '.arvgp .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.arvgp button,.arvgp select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvgp button{cursor:pointer}.arvgp .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvgp .seg button:last-child{border-right:0}',
    '.arvgp .seg button.on{background:var(--c-ac);color:#0b0f17;font-weight:600}',
    '.arvgp label.ck{display:inline-flex;gap:4px;align-items:center;font:12px ui-monospace,Menlo,monospace;color:var(--c-fg)}',
    '.arvgp input[type=checkbox]{accent-color:var(--c-ac);margin:0}',
    '.arvgp button:focus-visible,.arvgp select:focus-visible,.arvgp input:focus-visible,.arvgp svg [tabindex]:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.arvgp .state{font:700 13px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.arvgp svg{display:block;max-width:100%;height:auto}.arvgp svg [data-cell]{cursor:pointer}',
    '.arvgp .pic{overflow-x:auto}.arvgp .pic svg{min-width:640px}',
    '.arvgp .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvgp .say ul{margin:4px 0 0;padding-left:18px}',
    '.arvgp .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvgp.rec{border-radius:0;border:0}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvgp-style')) return;
    var s = document.createElement('style'); s.id = 'arvgp-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  var MONO = 'ui-monospace,Menlo,monospace', SANS = 'Inter,system-ui,sans-serif', N = 22;

  /* presets: p0 pin level at the start, flushed = IN_EN set long before cycle 0 */
  var PRE = {
    rise: { name: 'Rising-edge interrupt', sync: 1, flushed: 1, p0: 0, pin: [3, 13], en: [], w1c: [17], tgl: [], m: { R: 1 }, ien: 1, we: 0, oe: 0,
      say: 'The pin rises in cycle 3. With <code>SYNC_EN=1</code> it crosses two synchroniser stages and lands in the input register on the <b>3rd</b> edge after the change: that is when <code>INPUT</code> reads 1. The input register now differs from its previous sample, so the rising edge is seen for one cycle and <b>latched</b> into <code>IRQ_PEND</code> on the 4th edge; with <code>IRQ_EN</code> set, <code>irq_o</code> rises with it. The fall in cycle 13 reports nothing (no <code>IRQ_FALL</code>). The bit stays set until the handler writes 1 to it (cycle 17): it clears on the edge that ends the write&rsquo;s ACCESS cycle.' },
    w1c: { name: 'Write 1 meets a new edge', sync: 1, flushed: 1, p0: 0, pin: [1, 7], en: [], w1c: [10, 15], tgl: [], m: { R: 1, F: 1 }, ien: 1, we: 0, oe: 0,
      say: 'Rising and falling edges are both enabled. The rise latches <code>IRQ_PEND</code>; the handler&rsquo;s write of 1 in cycle 10 falls in the very cycle the fall is detected. The new event wins: the bit stays set, so no edge is lost. The second write (cycle 15) clears it.' },
    high: { name: 'High-level interrupt', sync: 1, flushed: 1, p0: 0, pin: [3, 13], en: [], w1c: [9], tgl: [], m: { H: 1 }, ien: 1, we: 0, oe: 0,
      say: 'A level is not latched: <code>IRQ_PEND</code> reads 1 for as long as the input register is high, one edge sooner than an edge mode would report. Writing 1 to it (cycle 9) changes nothing; it falls when the pin is back low and the input register has followed. A level interrupt is cleared by removing its cause.' },
    both: { name: 'Edge and level together', sync: 1, flushed: 1, p0: 0, pin: [2, 12], en: [], w1c: [8], tgl: [], m: { R: 1, H: 1 }, ien: 1, we: 0, oe: 0,
      say: '<code>IRQ_RISE</code> and <code>IRQ_HIGH</code> on one pin. The write of 1 in cycle 8 does clear the latched edge bit (the dotted line), but the high level still holds <code>IRQ_PEND</code> at 1, so the clear cannot be confirmed by reading back until the pin goes low.' },
    flush: { name: 'Enabling a pin', sync: 1, flushed: 0, p0: 1, pin: [12, 15], en: [3], w1c: [], tgl: [], m: { R: 1 }, ien: 1, we: 0, oe: 0,
      say: 'The pin is already high when software sets <code>IN_EN</code> (in force from cycle 3). The input clock gate opens, the stage is flushed, and only after the stage depth (3 edges) does the input register hold a real sample: <code>INPUT</code> reads 1, and no rising edge is reported for the step from the held 0. Edge detection starts one edge later. The fall and the rise that follow are seen normally.' },
    oe: { name: 'Driven pin reads back', sync: 1, flushed: 1, p0: 0, pin: [], en: [], w1c: [], tgl: [2, 10], m: { R: 1, F: 1 }, ien: 0, we: 0, oe: 1,
      say: 'With <code>OE</code> set the pin carries <code>OUTPUT</code>. A write of 1 to <code>OUT_TGL</code> inverts it on the edge that ends the write&rsquo;s ACCESS cycle, without a read-modify-write. Pins are sampled whatever their <code>OE</code>, so the input path reads the pin back three edges later and its edge modes fire. <code>IRQ_EN</code> is off here: the edges are recorded in <code>IRQ_PEND</code> but <code>irq_o</code> stays low.' },
    wake: { name: 'Wake request', sync: 1, flushed: 1, p0: 0, pin: [3, 13], en: [], w1c: [], tgl: [], m: { R: 1 }, ien: 0, we: 1, oe: 0,
      say: '<code>gpio_wake_o</code> is combinational from the pad: it rises as soon as the pin differs from the input register in a direction the modes report (here rising), with no clock, and falls when the input register catches up. With the oscillator running it pulses for a few cycles; with the oscillator stopped it holds until the clock is back. The fall in cycle 13 does not wake: <code>IRQ_RISE</code> only.' }
  };
  var ORDER = ['rise', 'w1c', 'high', 'both', 'flush', 'oe', 'wake'];
  var REC = [['rise', 1], ['w1c', 1], ['high', 1], ['both', 1], ['flush', 1], ['flush', 0], ['oe', 1], ['wake', 1]];

  /* ---- the model: one pin, edge by edge ---- */
  /*SIM*/
  function simulate(S) {
    var sync = S.sync, R = S.m.R | 0, F = S.m.F | 0, H = S.m.H | 0, L = S.m.L | 0;
    function has(a, c) { return a.indexOf(c) >= 0; }
    var EN = [], e0 = S.flushed ? 1 : 0;
    for (var c = 0; c < N; c++) { if (has(S.en, c)) e0 ^= 1; EN.push(e0); }
    var OUT = [], o = 0;
    for (c = 0; c < N; c++) { OUT.push(o); if (has(S.tgl, c)) o ^= 1; }
    /* pin level sampled at edge e (= level during the second half of cycle e-1) */
    function pinAt(e) {
      if (S.oe) return OUT[Math.max(0, Math.min(N - 1, e - 1))];
      var v = S.p0; S.pin.forEach(function (k) { if (k <= e - 1) v ^= 1; }); return v;
    }
    var X = [], p0 = pinAt(0);
    var x = S.flushed ? { s1: p0, s2: p0, gin: p0, prev: p0, v1: 1, v2: 1, fl: 1, pv: 1, latch: 0 }
      : { s1: 0, s2: 0, gin: 0, prev: 0, v1: 0, v2: 0, fl: 0, pv: 0, latch: 0 };
    for (c = 0; c < N; c++) {
      var en = EN[c], w = has(S.w1c, c) ? 1 : 0;
      var inOk = en & x.fl, prevOk = en & x.pv;
      var rise = inOk & prevOk & x.gin & (x.prev ^ 1), fall = inOk & prevOk & (x.gin ^ 1) & x.prev;
      var edge = (rise & R) | (fall & F);
      var level = inOk & ((x.gin & H) | ((x.gin ^ 1) & L));
      var vany = sync ? (x.v1 | x.v2 | x.fl | x.pv) : (x.fl | x.pv);
      var gate = en | vany | w;
      var none = (R | F | H | L) ? 0 : 1, wk = [];
      for (var h = 0; h < 2; h++) {
        var pin = S.oe ? OUT[c] : pinAt(c + (S.sync ? h : 1));
        wk.push(S.we & inOk & ((pin & (x.gin ^ 1) & (R | H)) | ((pin ^ 1) & x.gin & (F | L)) | ((pin ^ x.gin) & none)));
      }
      X.push({ en: en, w1c: w, out: OUT[c], pin: S.oe ? OUT[c] : pinAt(c + 1), s1: x.s1, s2: x.s2, gin: x.gin, inOk: inOk, input: x.gin & inOk, rise: rise, fall: fall, edge: edge,
        latch: x.latch, pend: x.latch | level, irq: (x.latch | level) & S.ien, wake: wk, gate: gate, tgl: has(S.tgl, c) ? 1 : 0 });
      if (gate) {
        var pe = pinAt(c + 1);
        x = { s1: pe, s2: x.s1, gin: (sync ? x.s2 : pe) & en, prev: x.gin, v1: en, v2: en & x.v1, fl: sync ? en & x.v2 : en, pv: inOk,
          latch: (x.latch & (w ^ 1)) | edge };
      }
    }
    return { X: X, pinAt: pinAt, EN: EN };
  }
  /*ENDSIM*/

  function mount(root, opt) {
    addStyle();
    var S = {}, edited = false, FOC = {};
    function load(k, sync) {
      var p = PRE[k];
      S = { pre: k, sync: sync === undefined ? p.sync : sync, flushed: p.flushed, p0: p.p0, pin: p.pin.slice(), en: p.en.slice(), w1c: p.w1c.slice(), tgl: p.tgl.slice(),
        m: { R: p.m.R | 0, F: p.m.F | 0, H: p.m.H | 0, L: p.m.L | 0 }, ien: p.ien, we: p.we, oe: p.oe };
      edited = false;
    }
    load('rise');
    var el = document.createElement('div'); el.className = 'arvgp' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive GPIO pin: input synchroniser, edge and level interrupts, cycle by cycle');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">One GPIO pin, cycle by cycle<small>input path on <code>pclk_aon_i</code></small></div><span class="state"></span></div>' +
      '<div class="row"><label>scenario <select name="pre" aria-label="Scenario">' + ORDER.map(function (k) { return '<option value="' + k + '">' + PRE[k].name + '</option>'; }).join('') + '</select></label>' +
      '<span>SYNC_EN<span class="seg" data-g="sync" role="group" aria-label="SYNC_EN: synchroniser stages"><button data-v="1">1</button><button data-v="0">0</button></span></span></div>' +
      '<div class="row ctl">' + [['R', 'IRQ_RISE'], ['F', 'IRQ_FALL'], ['H', 'IRQ_HIGH'], ['L', 'IRQ_LOW']].map(function (m) { return '<label class="ck"><input type="checkbox" name="m' + m[0] + '">' + m[1] + '</label>'; }).join('') +
      '<label class="ck"><input type="checkbox" name="ien">IRQ_EN</label><label class="ck"><input type="checkbox" name="we">WAKE_EN</label><label class="ck"><input type="checkbox" name="oe">OE</label></div>' +
      '<div class="pic"></div><div class="say" aria-live="polite"></div>' + (opt.record ? '' : '<div class="hint" style="font-size:12px;color:var(--c-mu)">Shaded rows: click a cycle, or Tab to the row, move with the arrow keys and press Enter.</div>') +
      (opt.record ? '<div class="foot">apb_gpio &middot; one pin &middot; interactive on the documentation website</div>' : '');
    function col(n, fb) { var v = getComputedStyle(el).getPropertyValue(n).trim(); return v || fb; }

    function sync() {
      el.querySelector('[name=pre]').value = S.pre;
      ['R', 'F', 'H', 'L'].forEach(function (k) { el.querySelector('[name=m' + k + ']').checked = !!S.m[k]; });
      el.querySelector('[name=ien]').checked = !!S.ien; el.querySelector('[name=we]').checked = !!S.we; el.querySelector('[name=oe]').checked = !!S.oe;
      [].forEach.call(el.querySelectorAll('.seg button'), function (b) { var on = String(S.sync) === b.getAttribute('data-v'); b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false'); });
    }

    function draw() {
      sync();
      var R = simulate(S), X = R.X;
      var cAc = col('--c-ac', '#7cc0ea'), cOr = col('--c-or', '#f07f2e'), cFg = col('--c-fg', '#e6eaf2'), cMu = col('--c-mu', '#9aa6bd'), cTan = col('--c-tan', '#d9b48f'),
        cLine = col('--c-line', '#2a3a57'), cCard = col('--c-card', '#172033'), cGr = '#4ade80';
      var rows = [['clk', 'input clock', 'clk']];
      rows.push(['pin', S.oe ? 'gpio_i (= OUTPUT)' : S.sync ? 'gpio_i (pin)' : 'gpio_i (on-chip)', S.oe ? 'wave' : 'edit']);
      if (S.oe) rows.push(['tgl', 'write OUT_TGL', 'editp']);
      rows.push(['en', 'IN_EN', 'edit'], ['w1c', 'write 1 to IRQ_PEND', 'editp']);
      if (S.sync) rows.push(['s1', 'sync stage 1', 'wave'], ['s2', 'sync stage 2', 'wave']);
      rows.push(['gin', 'input register', 'wave'], ['inOk', 'sample valid', 'wave'], ['input', 'INPUT (read)', 'wave'], ['edge', 'edge seen', 'edge'],
        ['pend', 'IRQ_PEND', 'pend'], ['irq', 'irq_o', 'wave']);
      if (S.we) rows.push(['wake', 'gpio_wake_o', 'wake']);
      var W = 760, x0 = 132, cw = (W - x0 - 8) / N, RH = 25, top = 20, H = top + rows.length * RH + 6;
      function X0(c) { return x0 + c * cw; }
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" role="' + (opt.record ? 'img' : 'group') + '" aria-label="Timing diagram of one GPIO pin">';
      for (var c = 1; c < N; c++) {
        s += '<line x1="' + X0(c) + '" y1="' + (top - 4) + '" x2="' + X0(c) + '" y2="' + (H - 4) + '" stroke="' + cLine + '" stroke-dasharray="2 3"/>';
        if (c % 2 === 0 || cw > 30) s += '<text x="' + X0(c) + '" y="' + (top - 8) + '" text-anchor="middle" fill="' + cMu + '" font-size="9.5" font-family="' + MONO + '">' + c + '</text>';
      }
      s += '<text x="8" y="' + (top - 8) + '" fill="' + cMu + '" font-size="9.5" font-family="' + SANS + '">edge</text>';
      rows.forEach(function (rw, ri) {
        var y = top + ri * RH, yh = y + 5, yl = y + RH - 6, k = rw[0], kind = rw[2];
        var editable = kind === 'edit' || kind === 'editp';
        if (editable) s += '<rect x="' + x0 + '" y="' + (y + 1) + '" width="' + (W - x0 - 8) + '" height="' + (RH - 2) + '" rx="4" fill="' + cTan + '" fill-opacity="0.08"/>';
        s += '<text x="8" y="' + (y + 16) + '" fill="' + (editable ? cTan : cFg) + '" font-size="11" font-family="' + (k === 'w1c' || k === 'tgl' ? SANS : MONO) + '">' + rw[1] + '</text>';
        if (k === 'clk') {
          for (var i = 0; i < N; i++) {
            var on = i === 0 ? 1 : X[i - 1].gate, a = X0(i), m = a + cw / 2, cl = on ? cAc : cMu;
            s += '<path d="M' + a + ',' + yl + 'L' + a + ',' + yh + 'L' + m + ',' + yh + 'L' + m + ',' + yl + 'L' + (a + cw) + ',' + yl + '" fill="none" stroke="' + cl + '" stroke-width="1.4"' + (on ? '' : ' stroke-dasharray="2 2" stroke-opacity="0.6"') + '/>';
          }
          return;
        }
        var d = '';
        function lv(v) { return v ? yh : yl; }
        if (k === 'pin' && !S.oe) {
          var v = R.pinAt(0); d = 'M' + X0(0) + ',' + lv(v);
          for (var j = 0; j < N; j++) { var nv = R.pinAt(j + 1), xm = X0(j) + (S.sync ? cw / 2 : 0); if (nv !== v) { d += 'L' + xm + ',' + lv(v) + 'L' + xm + ',' + lv(nv); v = nv; } }
          d += 'L' + X0(N) + ',' + lv(v);
          s += '<path d="' + d + '" fill="none" stroke="' + cTan + '" stroke-width="2"/>';
        } else if (k === 'wake') {
          d = 'M' + X0(0) + ',' + lv(X[0].wake[0]);
          for (j = 0; j < N; j++) [0, 1].forEach(function (h) { var a2 = X0(j) + h * cw / 2, v2 = X[j].wake[h]; d += 'L' + a2 + ',' + lv(v2) + 'L' + (a2 + cw / 2) + ',' + lv(v2); });
          s += '<path d="' + d + '" fill="none" stroke="' + cOr + '" stroke-width="2"/>';
        } else if (kind === 'editp') {
          for (j = 0; j < N; j++) if (X[j][k]) {
            s += '<rect x="' + (X0(j) + 2) + '" y="' + (yh) + '" width="' + (cw - 4) + '" height="' + (yl - yh) + '" rx="3" fill="' + cTan + '" fill-opacity="0.35" stroke="' + cTan + '"/>';
            s += '<text x="' + (X0(j) + cw / 2) + '" y="' + (yl - 3) + '" text-anchor="middle" fill="' + cFg + '" font-size="9" font-family="' + MONO + '">' + (k === 'w1c' ? 'W1C' : 'TGL') + '</text>';
          }
        } else if (kind === 'edge') {
          for (j = 0; j < N; j++) if (X[j].rise || X[j].fall) {
            var rep = X[j].edge, cc = rep ? cGr : cMu;
            s += '<rect x="' + (X0(j) + 2) + '" y="' + yh + '" width="' + (cw - 4) + '" height="' + (yl - yh) + '" rx="3" fill="' + cc + '" fill-opacity="' + (rep ? 0.3 : 0.12) + '" stroke="' + cc + '"' + (rep ? '' : ' stroke-dasharray="2 2"') + '/>';
            s += '<text x="' + (X0(j) + cw / 2) + '" y="' + (yl - 3) + '" text-anchor="middle" fill="' + cFg + '" font-size="11" font-family="' + MONO + '">' + (X[j].rise ? '↑' : '↓') + '</text>';
          }
        } else {
          var key = k, pv = X[0][key]; d = 'M' + X0(0) + ',' + lv(pv);
          for (j = 1; j < N; j++) { var q = X[j][key]; if (q !== pv) { d += 'L' + X0(j) + ',' + lv(pv) + 'L' + X0(j) + ',' + lv(q); pv = q; } }
          d += 'L' + X0(N) + ',' + lv(pv);
          var stc = k === 'irq' ? cOr : k === 'pend' ? cOr : k === 'input' ? cGr : k === 'en' ? cTan : k === 'pin' ? cTan : cAc;
          if (k === 'pend' && X.some(function (z) { return z.latch !== z.pend; })) {
            var dl = '', pl = X[0].latch; dl = 'M' + X0(0) + ',' + lv(pl);
            for (j = 1; j < N; j++) { var ql = X[j].latch; if (ql !== pl) { dl += 'L' + X0(j) + ',' + lv(pl) + 'L' + X0(j) + ',' + lv(ql); pl = ql; } }
            dl += 'L' + X0(N) + ',' + lv(pl);
            s += '<path d="' + dl + '" fill="none" stroke="' + cFg + '" stroke-width="1.2" stroke-dasharray="1.5 2.5" transform="translate(0,2)"/>';
          }
          s += '<path d="' + d + '" fill="none" stroke="' + stc + '" stroke-width="2"/>';
        }
        if (editable && !opt.record) {
          for (j = 0; j < N; j++) {
            var stt = k === 'pin' ? (X[j].pin ? 'high' : 'low') + ', click to make it change here' : k === 'en' ? (X[j].en ? 'on' : 'off') + ', click to change it here' : (X[j][k] ? 'write in this cycle' : 'no write');
            var pr = kind === 'editp' ? ' aria-pressed="' + (X[j][k] ? 'true' : 'false') + '"' : '';
            s += '<rect data-cell="' + k + '" data-c="' + j + '" tabindex="' + (j === (FOC[k] || 0) ? 0 : -1) + '" role="button"' + pr + ' aria-label="' + rw[1].replace(/&[a-z]+;/g, '') + ', cycle ' + j + ': ' + stt + '" x="' + X0(j) + '" y="' + y + '" width="' + cw + '" height="' + RH + '" fill="transparent"/>';
          }
        }
      });
      el.querySelector('.pic').innerHTML = s + '</svg>';
      el.querySelector('.state').textContent = 'INPUT latency ' + (S.sync ? 3 : 1) + ' edge' + (S.sync ? 's' : '');
      el.querySelector('.say').innerHTML = (edited ? '' : PRE[S.pre].say) + (S.sync ? '' : ' <i>With <code>SYNC_EN=0</code> there is no synchroniser and every step comes two edges earlier. That build is only for an on-chip source already synchronous to <code>pclk_aon_i</code>, which changes just after a clock edge, never for a pad.</i>') + events(R) +
        (opt.record ? '' : ' <span style="color:var(--c-mu)">Click the shaded rows to change the pin, <code>IN_EN</code> or the writes.</span>');
    }

    /* what the model did, edge by edge, for the reader to check against the diagram */
    function events(R) {
      var X = R.X, L = [];
      for (var c = 0; c < N && L.length < 4; c++) {
        var a = R.pinAt(c), b = R.pinAt(c + 1);
        if (a === b) continue;
        var t = S.oe || !S.sync ? 'after edge ' + c : 'cycle ' + c, dep = S.sync ? 3 : 1, inp = c + dep;
        var txt = 'pin ' + (b ? 'rises' : 'falls') + ' (' + t + ')';
        if (inp >= N) { L.push(txt + ': beyond the diagram'); continue; }
        if (X[inp].input === b && X[inp - 1].input !== b) {
          txt += ' &rarr; <code>INPUT</code> on edge ' + inp + ' (' + ord(dep) + ' edge after)';
          if (X[inp].edge && inp + 1 < N) txt += ', edge latched in <code>IRQ_PEND</code> on edge ' + (inp + 1);
          else if (X[inp].rise || X[inp].fall) txt += ', edge seen but not reported (no ' + (b ? 'IRQ_RISE' : 'IRQ_FALL') + ')';
          else if (!X[inp].inOk || !X[inp - 1].inOk) txt += '; no edge: the previous sample is not valid yet';
        } else txt += ': not seen in <code>INPUT</code>' + (X[inp].inOk ? '' : ' (pin not enabled, or its stage still flushing)');
        L.push(txt);
      }
      return L.length ? '<ul><li>' + L.join('</li><li>') + '</li></ul>' : '';
    }
    function ord(n) { return n + (n === 1 ? 'st' : n === 2 ? 'nd' : n === 3 ? 'rd' : 'th'); }

    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', REC.length);
      var r = REC[Math.min(opt.frame || 0, REC.length - 1)];
      load(r[0], r[1]); draw(); return;
    }
    function toggle(k, c) {
      var arr = k === 'pin' ? S.pin : k === 'en' ? S.en : k === 'w1c' ? S.w1c : S.tgl, i = arr.indexOf(c);
      if (i >= 0) arr.splice(i, 1); else arr.push(c);
      arr.sort(function (p, q) { return p - q; }); edited = true; FOC[k] = c; draw();
      var f = el.querySelector('[data-cell="' + k + '"][data-c="' + c + '"]'); if (f) f.focus();
    }
    el.addEventListener('click', function (e) {
      var cell = e.target.closest('[data-cell]');
      if (cell) { toggle(cell.getAttribute('data-cell'), +cell.getAttribute('data-c')); return; }
      var b = e.target.closest('button'); if (!b) return;
      if (b.parentNode.getAttribute('data-g') === 'sync') { S.sync = +b.getAttribute('data-v'); draw(); }
    });
    el.addEventListener('keydown', function (e) {
      var cell = e.target.closest && e.target.closest('[data-cell]');
      if (!cell) return;
      var k = cell.getAttribute('data-cell'), c = +cell.getAttribute('data-c');
      if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); toggle(k, c); return; }
      var nc = e.key === 'ArrowRight' ? c + 1 : e.key === 'ArrowLeft' ? c - 1 : e.key === 'Home' ? 0 : e.key === 'End' ? N - 1 : -9;
      if (nc === -9) return;
      e.preventDefault(); nc = Math.max(0, Math.min(N - 1, nc)); FOC[k] = nc;
      [].forEach.call(el.querySelectorAll('[data-cell="' + k + '"]'), function (r) { r.setAttribute('tabindex', +r.getAttribute('data-c') === nc ? 0 : -1); });
      var f = el.querySelector('[data-cell="' + k + '"][data-c="' + nc + '"]'); if (f) f.focus();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name');
      if (n === 'pre') load(t.value);
      else if (n && n.charAt(0) === 'm' && n.length === 2) { S.m[n.charAt(1)] = t.checked ? 1 : 0; edited = true; }
      else if (n === 'ien') { S.ien = t.checked ? 1 : 0; edited = true; }
      else if (n === 'we') { S.we = t.checked ? 1 : 0; edited = true; }
      else if (n === 'oe') { S.oe = t.checked ? 1 : 0; edited = true; }
      draw();
    });
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="gpio-pin"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
