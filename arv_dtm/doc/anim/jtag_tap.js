/*
 * Interactive JTAG TAP, for the arv_dtm_jtag documentation.
 *
 * Mounts on every element with data-arv-anim="jtag-tap". Self-contained. The IEEE
 * 1149.1 TAP state machine, clocked one TCK at a time with TMS and TDI, over the
 * arv_dtm_jtag register model: a 5-bit IR (Test-Logic-Reset selects IDCODE, Capture-IR
 * loads 0b00001), IDCODE 0x01 (32 bits), DTMCS 0x10 (32 bits), DMI 0x11 (41 bits),
 * BYPASS for every other opcode (1 bit). Registers shift LSB first; a register is
 * captured on the TCK that leaves Capture-xR and updated on the TCK that leaves
 * Update-xR (the clock spent in it); Test-Logic-Reset reloads IDCODE the same way.
 * DMI operations launched at Update-DR are not simulated.
 *
 * Record mode (for the GIF on GitHub): ?record=1&preset=P&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';
  var IDCODE = 0x000001F7, DTMCS = 0x00103071;
  var T = {
    TLR: ['RTI', 'TLR'], RTI: ['RTI', 'SelDR'],
    SelDR: ['CapDR', 'SelIR'], CapDR: ['ShDR', 'Ex1DR'], ShDR: ['ShDR', 'Ex1DR'], Ex1DR: ['PauDR', 'UpdDR'], PauDR: ['PauDR', 'Ex2DR'], Ex2DR: ['ShDR', 'UpdDR'], UpdDR: ['RTI', 'SelDR'],
    SelIR: ['CapIR', 'TLR'], CapIR: ['ShIR', 'Ex1IR'], ShIR: ['ShIR', 'Ex1IR'], Ex1IR: ['PauIR', 'UpdIR'], PauIR: ['PauIR', 'Ex2IR'], Ex2IR: ['ShIR', 'UpdIR'], UpdIR: ['RTI', 'SelDR']
  };
  var NAME = { TLR: 'Test-Logic-Reset', RTI: 'Run-Test/Idle', SelDR: 'Select-DR', CapDR: 'Capture-DR', ShDR: 'Shift-DR', Ex1DR: 'Exit1-DR', PauDR: 'Pause-DR',
               Ex2DR: 'Exit2-DR', UpdDR: 'Update-DR', SelIR: 'Select-IR', CapIR: 'Capture-IR', ShIR: 'Shift-IR', Ex1IR: 'Exit1-IR', PauIR: 'Pause-IR', Ex2IR: 'Exit2-IR', UpdIR: 'Update-IR' };
  var BW = 128, BH = 30, COL = { L: 40, DR: 200, IR: 404 };
  var POS = { TLR: [COL.L, 26], RTI: [COL.L, 112] };
  ['Sel', 'Cap', 'Sh', 'Ex1', 'Pau', 'Ex2', 'Upd'].forEach(function (k, i) { POS[k + 'DR'] = [COL.DR, 26 + i * 50]; POS[k + 'IR'] = [COL.IR, 26 + i * 50]; });

  function drOf(ir) { return ir === 0x01 ? { n: 'IDCODE', len: 32 } : ir === 0x10 ? { n: 'DTMCS', len: 32 } : ir === 0x11 ? { n: 'DMI', len: 41 } : { n: 'BYPASS', len: 1 }; }
  function bits(v, len) { var a = []; for (var i = 0; i < len; i++) a.push(Number((BigInt(v) >> BigInt(i)) & 1n)); return a; }
  function toNum(a) { var v = 0n; for (var i = a.length - 1; i >= 0; i--) v = (v << 1n) | BigInt(a[i]); return v; }
  function hex(v, len) { var d = Math.ceil(len / 4); return '0x' + v.toString(16).toUpperCase().padStart(d, '0'); }

  function initial() { return { st: 'TLR', ir: 0x01, irsh: bits(1, 5), dr: bits(IDCODE, 32), tdo: [], last: null, note: 'Test-Logic-Reset: the IR holds IDCODE, the TAP does nothing until TMS goes low.' }; }

  function clock(S, tms, tdi) {
    var s = JSON.parse(JSON.stringify(S)), st = s.st, out = null, note;
    if (st === 'CapIR') { s.irsh = bits(1, 5); note = 'Capture-IR loads 00001 into the IR shift register.'; }
    else if (st === 'CapDR') {
      var d = drOf(s.ir); s.dr = bits(d.n === 'IDCODE' ? IDCODE : d.n === 'DTMCS' ? DTMCS : 0, d.len);
      note = 'Capture-DR loads the selected register (' + d.n + ', ' + d.len + ' bit' + (d.len > 1 ? 's' : '') + ') into the shift register.';
    } else if (st === 'ShIR' || st === 'ShDR') {
      var r = st === 'ShIR' ? s.irsh : s.dr;
      out = r.shift(); r.push(tdi); s.tdo.push(out);
      note = 'Shift: TDO gives the low bit (' + out + '), TDI (' + tdi + ') enters at the top.';
    }
    var nx = T[st][tms];
    if (st === 'UpdIR') { s.ir = Number(toNum(s.irsh)); note = 'In Update-IR the instruction takes effect: IR = ' + hex(BigInt(s.ir), 5) + ' selects ' + drOf(s.ir).n + '.'; }
    if (st === 'UpdDR') {
      var dd = drOf(s.ir);
      note = 'In Update-DR' + (dd.n === 'DMI' ? ' a DMI operation launches if op is not 0 (not simulated here).' : dd.n === 'DTMCS' ? ' only the dmireset / dmihardreset strobes act.' : ' there is nothing to update in ' + dd.n + '.');
    }
    if (st === 'TLR') { s.ir = 0x01; if (!note) note = 'In Test-Logic-Reset the IR holds IDCODE.'; }
    if (nx === 'TLR' && st !== 'TLR') note = 'TMS = 1 from Select-IR (or five TMS = 1 clocks from any state) reaches Test-Logic-Reset.';
    if (nx === 'CapIR' || nx === 'CapDR') s.tdo = [];
    s.st = nx; s.last = { tms: tms, tdi: tdi, out: out, from: st };
    s.note = note || (NAME[st] + ' &rarr; ' + NAME[nx] + '.');
    return s;
  }

  function seq(tmsStr, tdiBits) { var a = []; for (var i = 0; i < tmsStr.length; i++) a.push([+tmsStr[i], tdiBits ? tdiBits[i] || 0 : 0]); return a; }
  var PRESETS = {
    idcode: { name: 'Read the IDCODE', hint: 'Reset, then one DR scan of 32 bits: the IDCODE comes out on TDO, low bit first.',
      steps: function () { return seq('11111' + '0' + '100' + '0'.repeat(31) + '1' + '1' + '0'); } },
    dtmcs: { name: 'Select DTMCS and read it', hint: 'An IR scan writes 0x10 (DTMCS); the DR scan then reads dtmcs.',
      steps: function () { var ir = [0, 0, 0, 0, 1]; return seq('0' + '1100' + '0000' + '1' + '1' + '0', [0, 0, 0, 0].concat([0]).concat(ir.slice(0, 4)).concat([ir[4], 0, 0])).concat(seq('100' + '0'.repeat(31) + '1' + '1' + '0')); } },
    free: { name: 'Free play', hint: 'Choose TMS and TDI and press Clock.', steps: function () { return []; } }
  };

  var CSS = [
    '.arvj{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvj *{box-sizing:border-box}',
    '.arvj .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvj .ttl{font-weight:700;font-size:15px}.arvj .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvj button,.arvj select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:4px 10px}',
    '.arvj button{cursor:pointer}.arvj button:hover{border-color:var(--blue,#7cc0ea)}.arvj button.on{background:var(--blue,#7cc0ea);color:var(--bg,#0b0f17);font-weight:600}',
    '.arvj .grid{display:grid;grid-template-columns:584px 1fr;gap:14px}',
    '.arvj svg{display:block;max-width:100%;height:auto}',
    '.arvj .side{font-size:12.5px;color:var(--c-mu)}',
    '.arvj .reg{margin-bottom:10px}.arvj .reg b{color:var(--c-fg);font-weight:600}',
    '.arvj .cells{display:flex;flex-wrap:wrap;gap:1px;margin-top:3px}.arvj .cells span{width:13px;text-align:center;font:10px/16px ui-monospace,Menlo,monospace;background:#0d1320;color:#8d9ab2;border-radius:2px}',
    '.arvj .cells span.one{background:#26344f;color:var(--fg,#e6eaf2)}.arvj .cells span.lsb{outline:1px solid var(--orange,#f07f2e)}',
    '.arvj .val{font:12.5px ui-monospace,Menlo,monospace;color:var(--c-fg)}',
    '.arvj .say{margin:10px 0;padding:10px 12px;border-left:3px solid var(--blue,#7cc0ea);background:var(--c-card);border-radius:0 8px 8px 0;min-height:58px}',
    '.arvj .bot{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;justify-content:space-between}',
    '.arvj .ctl{display:flex;gap:6px;flex-wrap:wrap;align-items:center;font-size:12.5px;color:var(--c-mu)}',
    '.arvj .hint{color:var(--c-mu);font-size:12.5px;margin-top:6px}',
    '.arvj .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvj.rec{border-radius:0;border:0}',
    '@media (max-width:760px){.arvj .grid{grid-template-columns:1fr}}',
    '.arvj :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvj .seg button:focus-visible{outline-offset:-3px}',
    '.arvj .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvj,.arvj *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvj-style')) return;
    var s = document.createElement('style'); s.id = 'arvj-style'; s.textContent = CSS; document.head.appendChild(s);
  }

  function diagram(S) {
    var W = BW, H = BH, M = '#3d4d6b', L = '#6b7891';
    var h = '<svg viewBox="0 0 584 410" width="584" role="img" aria-label="TAP state diagram; current state ' + NAME[S.st] + '"><defs><marker id="arvja" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="6" markerHeight="6" orient="auto"><path d="M0,0L10,5L0,10z" fill="#5d6b86"/></marker></defs>';
    function P(d, lab, lx, ly) {
      return '<path d="' + d + '" fill="none" stroke="' + M + '" stroke-width="1.3" marker-end="url(#arvja)"/>' +
        (lab !== undefined ? '<text x="' + lx + '" y="' + ly + '" fill="' + L + '" font-size="10" font-family="ui-monospace,Menlo,monospace">' + lab + '</text>' : '');
    }
    function box(k) { var p = POS[k]; return { l: p[0], r: p[0] + W, t: p[1], b: p[1] + H, cx: p[0] + W / 2, cy: p[1] + H / 2 }; }
    function loop(k, lab) { var q = box(k); return P('M' + q.l + ',' + (q.cy - 6) + ' C' + (q.l - 22) + ',' + (q.cy - 14) + ' ' + (q.l - 22) + ',' + (q.cy + 14) + ' ' + (q.l + 1) + ',' + (q.cy + 6), lab, q.l - 26, q.cy + 4); }
    ['DR', 'IR'].forEach(function (x, ci) {
      var sel = box('Sel' + x), cap = box('Cap' + x), sh = box('Sh' + x), e1 = box('Ex1' + x), pa = box('Pau' + x), e2 = box('Ex2' + x), up = box('Upd' + x);
      function v(a, b, lab) { return P('M' + a.cx + ',' + a.b + ' L' + b.cx + ',' + (b.t - 1), lab, a.cx + 4, (a.b + b.t) / 2 + 4); }
      h += v(sel, cap, '0') + v(cap, sh, '0') + v(sh, e1, '1') + v(e1, pa, '0') + v(pa, e2, '1') + v(e2, up, '1');
      var r1 = sel.r + 10, r2 = sel.r + 22, r3 = sel.r + 34;
      h += P('M' + cap.r + ',' + (cap.cy + 4) + ' L' + r1 + ',' + (cap.cy + 4) + ' L' + r1 + ',' + (e1.cy - 4) + ' L' + (e1.r + 1) + ',' + (e1.cy - 4), '1', r1 + 3, (cap.cy + e1.cy) / 2);
      h += P('M' + e1.r + ',' + (e1.cy + 4) + ' L' + r2 + ',' + (e1.cy + 4) + ' L' + r2 + ',' + (up.cy - 4) + ' L' + (up.r + 1) + ',' + (up.cy - 4), '1', r2 + 3, (e1.cy + up.cy) / 2 + 30);
      h += P('M' + e2.r + ',' + (e2.cy - 4) + ' L' + r3 + ',' + (e2.cy - 4) + ' L' + r3 + ',' + (sh.cy + 4) + ' L' + (sh.r + 1) + ',' + (sh.cy + 4), '0', r3 + 3, (sh.cy + e2.cy) / 2 - 20);
      h += loop('Sh' + x, '0') + loop('Pau' + x, '0');
      // Update -> Run-Test/Idle (0), along the bottom
      h += P('M' + (up.cx - 20) + ',' + up.b + ' L' + (up.cx - 20) + ',' + (392 - ci * 8) + ' L' + (box('RTI').cx - 16 + ci * 8) + ',' + (392 - ci * 8) + ' L' + (box('RTI').cx - 16 + ci * 8) + ',' + (box('RTI').b + 1), '0', up.cx - 34, up.b + 14);
      // Update -> Select-DR (1), along the top
      h += P('M' + (up.cx + 20) + ',' + up.b + ' L' + (up.cx + 20) + ',' + (404 - ci * 8) + ' L' + (sel.r + 46 + ci * 0) + ',' + (404 - ci * 8) + ' L' + (sel.r + 46) + ',' + 12 + ' L' + (box('SelDR').cx - 30) + ',' + 12 + ' L' + (box('SelDR').cx - 30) + ',' + (box('SelDR').t - 1), '1', up.cx + 24, up.b + 14);
    });
    var sd = box('SelDR'), si = box('SelIR'), tl = box('TLR'), rt = box('RTI');
    h += P('M' + sd.r + ',' + sd.cy + ' L' + (si.l - 1) + ',' + sd.cy, '1', (sd.r + si.l) / 2 + 10, sd.cy - 5);
    h += P('M' + si.cx + ',' + si.t + ' L' + si.cx + ',' + 4 + ' L' + tl.cx + ',' + 4 + ' L' + tl.cx + ',' + (tl.t - 1), '1', si.cx + 4, 16);
    h += P('M' + tl.cx + ',' + tl.b + ' L' + tl.cx + ',' + (rt.t - 1), '0', tl.cx + 4, (tl.b + rt.t) / 2 + 4);
    h += P('M' + rt.r + ',' + rt.cy + ' L' + (sd.l - 10) + ',' + rt.cy + ' L' + (sd.l - 10) + ',' + sd.cy + ' L' + (sd.l - 1) + ',' + sd.cy, '1', rt.r + 6, rt.cy - 5);
    h += loop('TLR', '1') + loop('RTI', '0');
    for (var k in POS) {
      var on = S.st === k, p = POS[k], nx0 = T[S.st][0] === k, nx1 = T[S.st][1] === k;
      h += '<rect x="' + p[0] + '" y="' + p[1] + '" width="' + W + '" height="' + H + '" rx="8" fill="' + (on ? '#7cc0ea' : '#172033') + '" stroke="' + (on ? '#7cc0ea' : nx0 || nx1 ? '#d9b48f' : '#2a3a57') + '" stroke-width="' + (nx0 || nx1 ? 1.6 : 1) + '" ' + (!on && (nx0 || nx1) ? 'stroke-dasharray="4 3"' : '') + '/>';
      h += '<text x="' + (p[0] + W / 2) + '" y="' + (p[1] + 19) + '" text-anchor="middle" font-size="11.5" font-weight="' + (on ? 700 : 500) + '" fill="' + (on ? '#0b0f17' : '#cfd8e6') + '" font-family="Inter,system-ui,sans-serif">' + NAME[k] + '</text>';
      if (!on && (nx0 || nx1)) h += '<text x="' + (p[0] + W - 4) + '" y="' + (p[1] - 3) + '" text-anchor="end" font-size="10" style="fill:var(--tan,#d9b48f)" font-family="ui-monospace,Menlo,monospace">TMS ' + (nx0 && nx1 ? '0/1' : nx0 ? '0' : '1') + '</text>';
    }
    h += '<text x="104" y="200" fill="#6b7891" font-size="10.5" font-family="Inter,system-ui,sans-serif">dashed: the</text><text x="104" y="214" fill="#6b7891" font-size="10.5" font-family="Inter,system-ui,sans-serif">next state,</text><text x="104" y="228" fill="#6b7891" font-size="10.5" font-family="Inter,system-ui,sans-serif">by TMS</text>';
    return h + '</svg>';
  }

  function regCells(a, label, val) {
    var h = '<div class="reg"><b>' + label + '</b> <span class="val">' + val + '</span><div class="cells">';
    for (var i = a.length - 1; i >= 0; i--) h += '<span class="' + (a[i] ? 'one' : '') + (i === 0 ? ' lsb' : '') + '">' + a[i] + '</span>';
    return h + '</div></div>';
  }

  function mount(root, opt) {
    addStyle();
    var preset = PRESETS[opt.preset] ? opt.preset : 'idcode', tl, pos = 0, timer = null, tms = 0, tdi = 0, free = initial();
    var el = document.createElement('div'); el.className = 'arvj' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'JTAG TAP state machine, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    var opts = ''; for (var p in PRESETS) opts += '<option value="' + p + '">' + PRESETS[p].name + '</option>';
    el.innerHTML = '<div class="top"><div class="ttl">JTAG TAP<small>arv_dtm_jtag, one TCK at a time</small></div>' + (opt.record ? '' : '<select class="pre" aria-label="scenario">' + opts + '</select>') + '</div>' +
      '<div class="grid"><div class="dia"></div><div class="side"></div></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">arv_dtm &middot; JTAG TAP &middot; interactive on the documentation website</div>' :
      '<div class="bot"><div class="ctl scr"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div>' +
      '<div class="ctl man">TMS <button data-tms="0" aria-label="TMS 0">0</button><button data-tms="1" aria-label="TMS 1">1</button> TDI <button data-tdi="0" aria-label="TDI 0">0</button><button data-tdi="1" aria-label="TDI 1">1</button> <button data-a="clk">Clock TCK</button> <button data-a="trst">TRST (reset)</button></div></div><div class="hint"></div>');

    function rebuild() {
      var s = initial(); tl = [s];
      PRESETS[preset].steps().forEach(function (x) { s = clock(s, x[0], x[1]); tl.push(s); });
      pos = 0;
    }
    function cur() { return preset === 'free' ? free : tl[pos]; }
    function draw() {
      var S = cur(), d = drOf(S.ir);
      el.querySelector('.dia').innerHTML = diagram(S);
      var side = '<div class="reg"><b>State</b> <span class="val">' + NAME[S.st] + '</span></div>';
      side += regCells(S.irsh, 'IR shift register', '');
      side += '<div class="reg"><b>IR</b> <span class="val">' + hex(BigInt(S.ir), 5) + ' &rarr; ' + d.n + '</span></div>';
      side += regCells(S.dr, d.n + ' shift register', '(' + S.dr.length + ' bit' + (S.dr.length > 1 ? 's' : '') + ')');
      var t = S.tdo;
      side += '<div class="reg"><b>TDO so far</b> <span class="val">' + (t.length ? t.length + ' bit' + (t.length > 1 ? 's' : '') + ' = ' + hex(toNum(t), t.length) : '&ndash;') + '</span></div>';
      if (S.last) side += '<div class="reg"><b>Last clock</b> <span class="val">TMS ' + S.last.tms + ', TDI ' + S.last.tdi + (S.last.out !== null ? ', TDO ' + S.last.out : '') + '</span></div>';
      if (preset !== 'free') side += '<div class="reg"><b>Clock</b> <span class="val">' + pos + ' / ' + (tl.length - 1) + '</span></div>';
      el.querySelector('.side').innerHTML = side;
      el.querySelector('.say').innerHTML = S.note;
      var hn = el.querySelector('.hint'); if (hn) hn.textContent = PRESETS[preset].hint;
      var scr = el.querySelector('.scr'), man = el.querySelector('.man');
      if (scr) { scr.style.display = preset === 'free' ? 'none' : ''; man.style.display = preset === 'free' ? '' : 'none'; }
      [].forEach.call(el.querySelectorAll('[data-tms]'), function (b) { b.classList.toggle('on', +b.getAttribute('data-tms') === tms); b.setAttribute('aria-pressed', String(!!(+b.getAttribute('data-tms') === tms))); });
      [].forEach.call(el.querySelectorAll('[data-tdi]'), function (b) { b.classList.toggle('on', +b.getAttribute('data-tdi') === tdi); b.setAttribute('aria-pressed', String(!!(+b.getAttribute('data-tdi') === tdi))); });
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (pos >= tl.length - 1) { stop(); draw(); return; } pos++; draw(); var st = tl[pos].st; timer = setTimeout(tick, st === 'ShDR' || st === 'ShIR' ? 260 : 900); }
    rebuild();
    if (opt.record) {
      var frames = []; tl.forEach(function (s, i) { if (!(s.st === 'ShDR' && tl[i - 1] && tl[i - 1].st === 'ShDR' && i % 6)) frames.push(i); });
      if (opt.count) root.setAttribute('data-count', frames.length);
      pos = frames[Math.max(0, Math.min(opt.frame || 0, frames.length - 1))]; draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (b.hasAttribute('data-tms')) tms = +b.getAttribute('data-tms');
      else if (b.hasAttribute('data-tdi')) tdi = +b.getAttribute('data-tdi');
      else if (a === 'clk') free = clock(free, tms, tdi);
      else if (a === 'trst') free = initial();
      else if (a === 'reset') { stop(); pos = 0; }
      else if (a === 'back') { stop(); pos = Math.max(0, pos - 1); }
      else if (a === 'step') { stop(); pos = Math.min(tl.length - 1, pos + 1); }
      else if (a === 'play') { if (timer) stop(); else { if (pos >= tl.length - 1) pos = 0; tick(); return; } }
      draw();
    });
    var sel = el.querySelector('.pre'); sel.value = preset;
    sel.addEventListener('change', function () { stop(); preset = sel.value; free = initial(); rebuild(); draw(); });
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="jtag-tap"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, preset: qs.preset, frame: +qs.frame || 0, count: !!qs.count } : { preset: root.getAttribute('data-preset') || 'idcode' });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
