/*
 * Interactive cJTAG (IEEE 1149.7 OScan1) link, for the arv_dtm_cjtag documentation
 * ("Protocol").
 *
 * Mounts on every element with data-arv-anim="cjtag-link". Self-contained. Three scenes on
 * the two wires TCKC and TMSC:
 *  - escape: TMSC changes while TCKC is high, classified as in Table 10-9 (2-3 custom,
 *    4-5 deselection, 6-7 selection, 8+ reset; an odd count reads as the even one below);
 *  - bring-up: selection escape, OAC 0xC, EC (SHORT=1: 0x8, short form; SHORT=0: 0x0, then
 *    the 24-bit Global Register Load whose last five bits are SCNFMT = 9), Check Packet
 *    0000, then Online. Every field LSB-first, sampled on the TCKC rising edge;
 *  - scan packet: three TCKC cycles per TAP clock: nTDI and TMS driven by the probe, TDO
 *    driven by the target; the TAP advances on the third rising edge.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N; &count=1 writes the number of
 * frames into data-count. The frames walk the three scenes.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvcj{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvcj *{box-sizing:border-box}',
    '.arvcj .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvcj .ttl{font-weight:700;font-size:15px}.arvcj .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvcj .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px;min-height:30px}',
    '.arvcj .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.arvcj button{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px;cursor:pointer}',
    '.arvcj .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvcj .seg button:last-child{border-right:0}',
    '.arvcj .seg button.on{background:var(--c-ac);color:#0b0f17;font-weight:600}',
    '.arvcj button:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}.arvcj .seg button:focus-visible{outline-offset:-3px}',
    '.arvcj .state{font:700 13px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.arvcj svg{display:block;max-width:100%;height:auto}',
    '.arvcj .pic{overflow-x:auto}@media (max-width:640px){.arvcj .pic svg{min-width:620px;max-width:none}}',
    '.arvcj .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvcj .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}',
    '.arvcj .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvcj.rec{border-radius:0;border:0}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvcj-style')) return;
    var s = document.createElement('style'); s.id = 'arvcj-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  var MONO = 'ui-monospace,Menlo,monospace', SANS = 'Inter,system-ui,sans-serif';

  function escClass(n) {
    var e = n - (n % 2);
    if (e >= 8) return { k: 'reset', s: 'Offline', t: '<b>Reset escape</b> (8 or more changes): the node goes Offline and releases TMSC from the 8th change; the TAP returns to Test-Logic-Reset.' };
    if (e === 6) return { k: 'selection', s: 'framing', t: '<b>Selection escape</b> (6 or 7 changes): the next TCKC rising edge carries <code>OAC[0]</code>, the first bit of the activation frame.' };
    if (e === 4) return { k: 'deselection', s: 'Offline', t: '<b>Deselection escape</b> (4 or 5 changes): the node goes Offline and stops driving TMSC, and the TAP returns to Test-Logic-Reset.' };
    if (e === 2) return { k: 'custom', s: 'unchanged', t: '<b>Custom / end-of-transfer escape</b> (2 or 3 changes): a no-op for this node, as Table 10-9 specifies.' };
    return { k: 'none', s: 'unchanged', t: 'No escape: with fewer than two changes while TCKC is high, nothing is signalled.' };
  }

  /* activation bit list: {f: field, v: bit, l: label} */
  function actBits(short) {
    var b = [], i;
    var oac = 0xC, ec = short ? 0x8 : 0x0;
    for (i = 0; i < 4; i++) b.push({ f: 'OAC', v: (oac >> i) & 1, l: 'OAC' + i });
    for (i = 0; i < 4; i++) b.push({ f: 'EC', v: (ec >> i) & 1, l: 'EC' + i });
    if (!short) {
      b.push({ f: 'GRL', v: 'x', l: 'GRL 0-18', w: 3 });
      for (i = 0; i < 5; i++) b.push({ f: 'GRL', v: (9 >> i) & 1, l: 'SF' + i });
    }
    for (i = 0; i < 4; i++) b.push({ f: 'CP', v: 0, l: ['pre', 'b0', 'b1', 'post'][i] });
    return b;
  }
  var FIELDS = { OAC: 'OAC = 0xC: TAP.7 technology, Star-2 topology, which forces OScan1.',
    EC: 'EC: STATE = 00 (park in Test-Logic-Reset / Run-Test/Idle), PROTECT = 0, SHORT = ',
    GRL: 'Global Register Load, 24 bits. This node checks only SCNFMT, the last five bits on the wire: it must be 9 (OScan1), LSB-first 1, 0, 0, 1, 0.',
    CP: 'Check Packet: a preamble bit, a body read through a two-bit window (00 = CP_END) and a postamble bit.' };

  function mount(root, opt) {
    addStyle();
    var S = { scene: 'esc', n: 6, short: 0, at: 0, tdi: 1, tms: 0, tdo: 1, ph: 3 }, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = 'arvcj' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive cJTAG link: escapes, bring-up and scan packets');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">cJTAG on two wires<small>TCKC clocks, TMSC carries everything else</small></div><span class="state"></span></div>' +
      '<div class="row"><span>show<span class="seg" data-g="scene"><button data-v="esc">Escape</button><button data-v="act">Bring-up</button><button data-v="scan">Scan packet</button></span></span></div>' +
      '<div class="row ctl"></div><div class="pic"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">arv_dtm_cjtag &middot; cJTAG link &middot; interactive on the documentation website</div>' :
      '<div class="bot"><button data-a="reset" aria-label="Back to the start">&#x23EE;</button><button data-a="back" aria-label="Previous step">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div>');

    function col(n, fb) { var v = getComputedStyle(el).getPropertyValue(n).trim(); return v || fb; }
    function seg(g, items) {
      var gn = { scene: 'show', short: 'connect sequence', tdi: 'TDI', tms: 'TMS', tdo: 'TDO' }[g] || g;
      return '<span class="seg" role="group" aria-label="' + gn + '" data-g="' + g + '">' + items.map(function (it) { return '<button data-v="' + it[0] + '" aria-label="' + gn + ': ' + it[1] + '">' + it[1] + '</button>'; }).join('') + '</span>';
    }
    function controls() {
      var c = el.querySelector('.ctl');
      if (S.scene === 'esc') c.innerHTML = '<span>TMSC changes while TCKC is high</span><button data-a="dec" aria-label="One change fewer">&minus;</button><b class="nv"></b><button data-a="inc" aria-label="One change more">+</button>';
      else if (S.scene === 'act') c.innerHTML = '<span>connect sequence' + seg('short', [[0, 'standard (long)'], [1, 'short']]) + '</span>';
      else c.innerHTML = '<span>TDI' + seg('tdi', [[0, '0'], [1, '1']]) + '</span><span>TMS' + seg('tms', [[0, '0'], [1, '1']]) + '</span><span>TDO (from the target)' + seg('tdo', [[0, '0'], [1, '1']]) + '</span>';
    }
    function maxStep() {
      if (S.scene === 'esc') return 10;
      if (S.scene === 'act') return S.short ? 5 : 6;
      return 3;
    }

    /* draw a TCKC/TMSC timeline. units: list of {d, ck, v, drv, lab, sm, hl} */
    function wave(units, extra, opts) {
      opts = opts || {};
      var W = 700, x0 = 70, tot = 0; units.forEach(function (u) { tot += u.d; });
      var uw = (W - x0 - 10) / tot, top = 14, RH = 50, X = function (u) { return x0 + u * uw; };
      var cP = col('--c-ac', '#7cc0ea'), cT = col('--c-or', '#f07f2e'), cF = col('--c-fg', '#e6eaf2'), cM = col('--c-mu', '#9aa6bd'), cL = col('--c-line', '#2a3a57');
      var grp = units.some(function (u) { return u.g; }), rows = extra ? 3 : 2, H = top + rows * RH + 34 + (grp ? 18 : 0);
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" role="img" aria-label="TCKC and TMSC waveform">';
      ['TCKC', 'TMSC'].concat(extra ? [extra.name] : []).forEach(function (r, i) {
        s += '<text x="8" y="' + (top + i * RH + 24) + '" fill="' + cF + '" font-size="12" font-family="' + MONO + '">' + r + '</text>';
      });
      function y(i, v) { return top + i * RH + (v ? 8 : 34); }
      var t = 0, dck = '', prevck = null;
      units.forEach(function (u) {
        if (u.hl) s += '<rect x="' + X(t) + '" y="' + (top - 4) + '" width="' + (u.d * uw) + '" height="' + (rows * RH) + '" fill="' + cF + '" opacity=".07"/>';
        if (prevck === null) dck = 'M' + X(t) + ',' + y(0, u.ck); else if (prevck !== u.ck) dck += 'L' + X(t) + ',' + y(0, u.ck);
        dck += 'L' + X(t + u.d) + ',' + y(0, u.ck); prevck = u.ck; t += u.d;
      });
      s += '<path d="' + dck + '" fill="none" stroke="' + cF + '" stroke-width="1.6"/>';
      t = 0; var pv = null;
      units.forEach(function (u) {
        var a = X(t), z = X(t + u.d), c = u.drv === 't' ? cT : u.drv === 'p' ? cP : cM, dash = u.drv === 'k' ? ' stroke-dasharray="5 3"' : '';
        if (u.v === 'x' || u.v === 'z') {
          var yT = y(1, 1), yB = y(1, 0);
          s += '<rect x="' + (a + 1) + '" y="' + yT + '" width="' + (z - a - 2) + '" height="' + (yB - yT) + '" fill="' + cL + '" opacity=".55" rx="3"/>';
          if (u.v === 'z') s += '<line x1="' + a + '" y1="' + ((yT + yB) / 2) + '" x2="' + z + '" y2="' + ((yT + yB) / 2) + '" stroke="' + cM + '" stroke-dasharray="3 3"/>';
          pv = null;
        } else {
          if (pv !== null && pv !== u.v) s += '<line x1="' + a + '" y1="' + y(1, 0) + '" x2="' + a + '" y2="' + y(1, 1) + '" stroke="' + c + '" stroke-width="1.8"/>';
          s += '<line x1="' + a + '" y1="' + y(1, u.v) + '" x2="' + z + '" y2="' + y(1, u.v) + '" stroke="' + c + '" stroke-width="2.2"' + dash + '/>';
          pv = u.v;
        }
        if (u.lab) s += '<text x="' + ((a + z) / 2) + '" y="' + (y(1, 0) + 14) + '" text-anchor="middle" fill="' + cM + '" font-size="' + (u.d * uw < 26 ? 8.5 : 10) + '" font-family="' + MONO + '">' + u.lab + '</text>';
        if (u.sm) s += '<circle cx="' + a + '" cy="' + (y(1, 1) - 4) + '" r="3.2" fill="#4ade80"/>';
        if (u.tap) s += '<path d="M' + (a - 5) + ',' + (y(0, 1) - 8) + 'l10,0l-5,7z" fill="' + cT + '"/>';
        t += u.d;
      });
      if (grp) {
        t = 0; var g0 = null, ga = 0;
        units.concat([{ d: 0, g: null }]).forEach(function (u) {
          if (u.g !== g0) {
            if (g0) {
              var a1 = X(ga) + 2, z1 = X(t) - 2, yy = y(1, 0) + 24;
              s += '<path d="M' + a1 + ',' + (yy - 4) + 'L' + a1 + ',' + yy + 'L' + z1 + ',' + yy + 'L' + z1 + ',' + (yy - 4) + '" fill="none" stroke="' + cM + '" stroke-width="1"/>';
              s += '<text x="' + ((a1 + z1) / 2) + '" y="' + (yy + 13) + '" text-anchor="middle" fill="' + cF + '" font-size="10.5" font-family="' + SANS + '">' + g0 + '</text>';
            }
            g0 = u.g; ga = t;
          }
          t += u.d;
        });
      }
      if (extra) s += extra.draw(X, function (v) { return y(2, v); }, cF, cM);
      var ly = H - 8;
      s += '<line x1="' + x0 + '" y1="' + (ly - 4) + '" x2="' + (x0 + 18) + '" y2="' + (ly - 4) + '" stroke="' + cP + '" stroke-width="2.2"/><text x="' + (x0 + 24) + '" y="' + ly + '" fill="' + cM + '" font-size="11.5" font-family="' + SANS + '">probe drives</text>';
      s += '<line x1="' + (x0 + 120) + '" y1="' + (ly - 4) + '" x2="' + (x0 + 138) + '" y2="' + (ly - 4) + '" stroke="' + cT + '" stroke-width="2.2"/><text x="' + (x0 + 144) + '" y="' + ly + '" fill="' + cM + '" font-size="11.5" font-family="' + SANS + '">target drives</text>';
      s += '<circle cx="' + (x0 + 252) + '" cy="' + (ly - 4) + '" r="3.2" fill="#4ade80"/><text x="' + (x0 + 260) + '" y="' + ly + '" fill="' + cM + '" font-size="11.5" font-family="' + SANS + '">sampled on the TCKC rising edge</text>';
      if (opts.keeper) s += '<line x1="' + (x0 + 470) + '" y1="' + (ly - 4) + '" x2="' + (x0 + 488) + '" y2="' + (ly - 4) + '" stroke="' + cM + '" stroke-width="2.2" stroke-dasharray="5 3"/><text x="' + (x0 + 494) + '" y="' + ly + '" fill="' + cM + '" font-size="11.5" font-family="' + SANS + '">held by the bus keeper</text>';
      if (opts.nts) s += '<text x="' + (W - 10) + '" y="' + (top - 2) + '" text-anchor="end" fill="' + cM + '" font-size="10" font-family="' + SANS + '">timing not to scale</text>';
      return s + '</svg>';
    }

    function drawEsc() {
      var n = S.n, u = [{ d: 2, ck: 0, v: 1, drv: 'p' }, { d: 1.5, ck: 1, v: 1, drv: 'p' }], v = 1;
      for (var i = 0; i < n; i++) { v = 1 - v; u.push({ d: 1, ck: 1, v: v, drv: 'p', lab: String(i + 1) }); }
      u.push({ d: 1.5, ck: 1, v: v, drv: 'p' }); u.push({ d: 2, ck: 0, v: v, drv: 'p' });
      var c = escClass(n);
      el.querySelector('.pic').innerHTML = wave(u);
      el.querySelector('.state').textContent = 'escape: ' + c.k + ' → node ' + c.s;
      var nv = el.querySelector('.nv'); if (nv) nv.textContent = n;
      return 'An escape is the one thing that is not a bit: TMSC changes while TCKC stays <b>high</b>, so no rising edge samples it. The DTM counts the changes on its own clock and classifies them when TCKC falls. ' + c.t +
        (n % 2 ? ' An odd count reads as the even count below it, so a probe should send the even count: one edge of skew on a 7-change selection would read as a reset.' : '');
    }

    function drawAct() {
      var bits = actBits(S.short), u = [{ d: 1.5, ck: 0, v: 1, drv: 'p' }, { d: 1, ck: 1, v: 1, drv: 'p', hl: S.at === 0, g: 'escape' }], v = 1, i;
      for (i = 0; i < 6; i++) { v = 1 - v; u.push({ d: 0.5, ck: 1, v: v, drv: 'p', hl: S.at === 0, g: 'escape' }); }
      u.push({ d: 1, ck: 1, v: v, drv: 'p', hl: S.at === 0, g: 'escape' });
      var order = ['OAC', 'EC'].concat(S.short ? [] : ['GRL']).concat(['CP']), fi = function (f) { return order.indexOf(f) + 1; };
      bits.forEach(function (b) {
        var shown = S.at >= fi(b.f), hl = S.at === fi(b.f), w = b.w || 1, g = b.l.indexOf('SF') === 0 ? 'SCNFMT' : b.f === 'GRL' ? 'GRL' : b.f;
        if (b.v === 'x') { u.push({ d: w, ck: 0, v: shown ? 'x' : 'z', drv: 'p', lab: shown ? 'bits 0-18' : '', hl: hl, g: g }); return; }
        u.push({ d: w * 0.5, ck: 0, v: shown ? b.v : 'z', drv: 'p', hl: hl, g: g });
        u.push({ d: w * 0.5, ck: 1, v: shown ? b.v : 'z', drv: 'p', sm: shown, lab: shown ? String(b.v) : '', hl: hl, g: g });
      });
      var online = S.at >= order.length + 1;
      u.push({ d: 1.6, ck: 0, v: online ? 1 : 'z', drv: 'p', hl: online, g: online ? 'scan' : '' });
      u.push({ d: 1.4, ck: 1, v: online ? 1 : 'z', drv: 'p', sm: online, hl: online, g: online ? 'scan' : '' });
      el.querySelector('.pic').innerHTML = wave(u, null, { nts: 1 });
      el.querySelector('.state').textContent = 'node: ' + (online ? 'Online' : S.at === 0 ? 'Offline' : 'activation frame');
      if (S.at === 0) return 'The node starts <b>Offline</b>, not driving TMSC. The probe opens with a <b>selection escape</b>: six TMSC changes while TCKC is high. The frame that follows starts on the very next rising edge.';
      if (online) return 'After <code>CP_END</code> and its postamble the node is <b>Online</b>. The TAP sits in Test-Logic-Reset, and the next bit is the first bit of the first scan packet. Nothing outside an armed frame can bring the node online: random traffic never activates it.';
      var f = order[S.at - 1];
      return FIELDS[f] + (f === 'EC' ? (S.short ? '1: the short form, straight to the Check Packet.' : '0: the standard (long) form. A Global Register Load comes next. This is the form a J-Link sends by default.') : '') +
        ' Each field goes <b>LSB-first</b>, one bit per TCKC cycle: the probe sets TMSC while TCKC is low, and the node samples it on the rising edge.';
    }

    function drawScan() {
      var vals = [1 - S.tdi, S.tms, S.tdo], drv = ['p', 'p', 't'], lab = ['nTDI', 'TMS', 'TDO'], u = [{ d: 1, ck: 1, v: 'z', drv: '' }];
      for (var i = 0; i < 3; i++) {
        var shown = S.ph > i, hl = S.ph === i + 1;
        u.push({ d: 1, ck: 0, v: shown ? vals[i] : 'z', drv: drv[i], lab: lab[i], hl: hl });
        u.push({ d: 1, ck: 1, v: shown ? vals[i] : 'z', drv: 'k', sm: shown && i < 2, tap: shown && i === 2, hl: hl });
      }
      u.push({ d: 1, ck: 0, v: 'z', drv: '' });
      el.querySelector('.pic').innerHTML = wave(u, { name: 'TCK (4-wire)', draw: function (X, y, cF, cM) {
        var d = 'M' + X(0) + ',' + y(0) + 'L' + X(6) + ',' + y(0) + 'L' + X(6) + ',' + y(1) + 'L' + X(7) + ',' + y(1) + 'L' + X(7) + ',' + y(0) + 'L' + X(8) + ',' + y(0);
        return '<path d="' + d + '" fill="none" stroke="' + cM + '" stroke-width="1.4" stroke-dasharray="4 3"/><text x="' + X(1.1) + '" y="' + (y(0) + 15) + '" fill="' + cM + '" font-size="10.5" font-family="' + SANS + '">4-wire JTAG: one TCK edge per TAP clock, TDI/TMS/TDO on three pins</text>';
      } }, { keeper: 1 });
      el.querySelector('.state').textContent = 'TAP clocks: ' + (S.ph >= 3 ? 1 : 0) + ' of 1 · TCKC cycles: ' + S.ph + ' of 3';
      var say = ['One <b>scan packet</b> carries one TAP clock in three TCKC cycles. It carries the same three signals 4-wire JTAG has on TDI, TMS and TDO, but one after another on a single wire.',
        'Phase 1, <b>nTDI</b>: the probe drives TMSC with TDI <b>inverted</b> (TDI = ' + S.tdi + ' goes out as ' + (1 - S.tdi) + '); the node samples it on the rising edge.',
        'Phase 2, <b>TMS</b>: the probe drives TMS = ' + S.tms + ' as is. While TCKC is high a bus keeper holds the level, so nobody has to drive it.',
        'Phase 3, <b>TDO</b>: the probe lets go and the <b>target</b> drives TDO = ' + S.tdo + ' while TCKC is low. Its rising edge is the one edge the TAP advances on, with TMS and TDI already stable. That is why a TAP clock costs three TCKC periods.'];
      return say[S.ph];
    }

    function draw() {
      [].forEach.call(el.querySelectorAll('.seg'), function (g) {
        var k = g.getAttribute('data-g');
        [].forEach.call(g.querySelectorAll('button'), function (b) { var on = String(S[k]) === b.getAttribute('data-v'); b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false'); });
      });
      var say = S.scene === 'esc' ? drawEsc() : S.scene === 'act' ? drawAct() : drawScan();
      el.querySelector('.say').innerHTML = say;
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play'; el.querySelector('.say').setAttribute('aria-live', timer ? 'off' : 'polite');
    }
    function pos() { return S.scene === 'esc' ? S.n : S.scene === 'act' ? S.at : S.ph; }
    function setPos(p) { p = Math.max(0, Math.min(maxStep(), p)); if (S.scene === 'esc') S.n = p; else if (S.scene === 'act') S.at = p; else S.ph = p; }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (pos() >= maxStep()) { stop(); draw(); return; } setPos(pos() + 1); draw(); timer = setTimeout(tick, 1100); }

    /* record frames: scene, setting, position */
    var REC = [['esc', 2], ['esc', 4], ['esc', 6], ['esc', 7], ['esc', 8],
      ['act', 0], ['act', 1], ['act', 2], ['act', 3], ['act', 4], ['act', 5], ['act', 6],
      ['scan', 0], ['scan', 1], ['scan', 2], ['scan', 3]];
    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', REC.length);
      var r = REC[Math.min(opt.frame || 0, REC.length - 1)];
      S.scene = r[0]; controls(); setPos(r[1]); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var g = b.parentNode.getAttribute('data-g'), a = b.getAttribute('data-a');
      if (g === 'scene') { stop(); S.scene = b.getAttribute('data-v'); if (S.scene === 'act') S.at = 0; if (S.scene === 'scan') S.ph = 0; controls(); }
      else if (g) { S[g] = +b.getAttribute('data-v'); if (g === 'short') S.at = Math.min(S.at, maxStep()); }
      else if (a === 'inc') { stop(); setPos(pos() + 1); }
      else if (a === 'dec') { stop(); setPos(pos() - 1); }
      else if (a === 'reset') { stop(); setPos(0); }
      else if (a === 'back') { stop(); setPos(pos() - 1); }
      else if (a === 'step') { stop(); setPos(pos() + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) setPos(maxStep()); else { if (pos() >= maxStep()) setPos(0); tick(); return; } }
      draw();
    });
    controls(); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="cjtag-link"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
