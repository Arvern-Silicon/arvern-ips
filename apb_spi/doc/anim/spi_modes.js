/*
 * Interactive SPI frame, for the apb_spi documentation ("Frame format and clock modes",
 * "Chip selects").
 *
 * Mounts on every element with data-arv-anim="spi-modes". Self-contained. One frame on a
 * single lane, full duplex, timed in SCK half-periods: the chip select asserts, SETUP
 * half-periods later the first SCK edge, 2 x BITS edges, HOLD half-periods after the
 * last edge the release. CPOL is the SCK idle level; with CPHA = 0 the first bit is
 * launched at the chip-select assertion and each next one on the trailing edge, every bit
 * sampled on the leading edge; with CPHA = 1 bits are launched on the leading edge and
 * sampled on the trailing edge. MSB first unless LSB_FIRST.
 *
 * Record mode (for the GIF on GitHub): ?record=1&cpol=&cpha=&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvs{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvs *{box-sizing:border-box}',
    '.arvs .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvs .ttl{font-weight:700;font-size:15px}.arvs .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvs .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px}',
    '.arvs .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.arvs button,.arvs input,.arvs select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvs button{cursor:pointer}.arvs .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvs .seg button:last-child{border-right:0}',
    '.arvs .seg button.on{background:var(--blue,#7cc0ea);color:var(--bg,#0b0f17);font-weight:600}',
    '.arvs input{width:62px;font-family:ui-monospace,Menlo,monospace}',
    '.arvs .mode{font:700 13px ui-monospace,Menlo,monospace;color:var(--tan,#d9b48f)}',
    '.arvs svg{display:block;max-width:100%;height:auto}',
    '.arvs .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--blue,#7cc0ea);background:var(--c-card);border-radius:0 8px 8px 0;min-height:44px}',
    '.arvs .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}',
    '.arvs .rx{font:12.5px ui-monospace,Menlo,monospace;color:var(--c-mu)}.arvs .rx b{color:var(--c-fg)}',
    '.arvs .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvs.rec{border-radius:0;border:0}',
    '.arvs :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvs .seg button:focus-visible{outline-offset:-3px}',
    '.arvs .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvs,.arvs *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvs-style')) return;
    var s = document.createElement('style'); s.id = 'arvs-style'; s.textContent = CSS; document.head.appendChild(s);
  }

  /* timing model, in half-periods */
  function model(P) {
    var n = P.bits, e0 = P.setup, edges = [], last;
    for (var k = 0; k < 2 * n; k++) edges.push(e0 + k);
    last = edges[edges.length - 1];
    var end = last + P.hold, order = [];
    for (var i = 0; i < n; i++) order.push(P.lsb ? i : n - 1 - i);   // payload bit index sent i-th
    var launch = [], sample = [];
    for (i = 0; i < n; i++) {
      if (P.cpha === 0) { launch.push(i === 0 ? 0 : edges[2 * i - 1]); sample.push(edges[2 * i]); }
      else { launch.push(edges[2 * i]); sample.push(edges[2 * i + 1]); }
    }
    return { edges: edges, end: end, total: end + 2, order: order, launch: launch, sample: sample };
  }

  function mount(root, opt) {
    addStyle();
    var P = { cpol: opt.cpol || 0, cpha: opt.cpha || 0, lsb: 0, bits: 8, setup: 1, hold: 1, tx: 0xA5, rx: 0x3C }, t = 0, timer = null;
    var el = document.createElement('div'); el.className = 'arvs' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'SPI frame and clock modes, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    function seg(g, a, b) { return '<span class="seg" data-g="' + g + '" role="group" aria-label="' + { cpol: 'CPOL', cpha: 'CPHA', lsb: 'bit order' }[g] + '"><button data-v="0">' + a + '</button><button data-v="1">' + b + '</button></span>'; }
    el.innerHTML = '<div class="top"><div class="ttl">SPI frame<small>one 8-bit frame, full duplex, on one lane</small></div><span class="mode"></span></div>' +
      '<div class="row"><span>CPOL' + seg('cpol', '0', '1') + '</span><span>CPHA' + seg('cpha', '0', '1') + '</span><span>bit order' + seg('lsb', 'MSB first', 'LSB first') + '</span>' +
      '<span>sent 0x<input name="tx" aria-label="byte sent, hexadecimal"></span><span>device answers 0x<input name="rx" aria-label="byte the device answers, hexadecimal"></span></div>' +
      '<div class="pic"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">apb_spi &middot; SPI modes &middot; interactive on the documentation website</div>' :
      '<div class="bot"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button><span class="rx"></span></div>');
    function q(n) { return el.querySelector('[name=' + n + ']'); }

    function draw() {
      var M = model(P), W = 700, x0 = 92, hw = (W - x0 - 10) / M.total, rows = ['CS', 'SCK', 'MOSI', 'MISO'], RH = 46, top = 16;
      var X = function (h) { return x0 + h * hw; };
      var s = '<svg viewBox="0 0 ' + W + ' ' + (top + rows.length * RH + 40) + '" width="' + W + '">';
      s += '<defs><pattern id="arvsx" width="6" height="6" patternUnits="userSpaceOnUse" patternTransform="rotate(45)"><line x1="0" y1="0" x2="0" y2="6" stroke="#3a4763" stroke-width="1.3"/></pattern></defs>';
      rows.forEach(function (r, i) {
        s += '<text x="10" y="' + (top + i * RH + 22) + '" fill="#cfd8e6" font-size="12" font-family="ui-monospace,Menlo,monospace">' + r + '</text>';
      });
      M.edges.forEach(function (e, k) {
        s += '<line x1="' + X(e) + '" y1="' + top + '" x2="' + X(e) + '" y2="' + (top + rows.length * RH) + '" stroke="' + (k % 2 ? '#1b2740' : '#22314d') + '" stroke-dasharray="2 3"/>';
      });
      function lvl(i, v) { return top + i * RH + (v ? 8 : 32); }
      // CS (active low)
      s += '<path d="M' + X(0 - 1) + ',' + lvl(0, 1) + 'L' + X(0) + ',' + lvl(0, 1) + 'L' + X(0) + ',' + lvl(0, 0) + 'L' + X(M.end) + ',' + lvl(0, 0) + 'L' + X(M.end) + ',' + lvl(0, 1) + 'L' + X(M.total) + ',' + lvl(0, 1) + '" fill="none" stroke="#cfd8e6" stroke-width="1.6"/>';
      // SCK
      var lv = P.cpol, d = 'M' + X(-1) + ',' + lvl(1, lv);
      M.edges.forEach(function (e) { d += 'L' + X(e) + ',' + lvl(1, lv); lv = 1 - lv; d += 'L' + X(e) + ',' + lvl(1, lv); });
      d += 'L' + X(M.total) + ',' + lvl(1, lv);
      s += '<path d="' + d + '" fill="none" style="stroke:var(--blue,#7cc0ea)" stroke-width="1.6"/>';
      // data lines
      function dataRow(i, val) {
        var h = '', yT = lvl(i, 1), yB = lvl(i, 0), yM = (yT + yB) / 2, sl = 3;
        var segs = [];
        for (var b = 0; b < P.bits; b++) segs.push({ a: M.launch[b], z: b + 1 < P.bits ? M.launch[b + 1] : (P.cpha === 0 ? M.edges[M.edges.length - 1] : M.edges[M.edges.length - 1] + 1), bit: (val >> M.order[b]) & 1, idx: M.order[b] });
        var first = segs[0].a;
        h += '<polygon points="' + X(-1) + ',' + yT + ' ' + X(first) + ',' + yT + ' ' + X(first) + ',' + yB + ' ' + X(-1) + ',' + yB + '" fill="url(#arvsx)"/>';
        segs.forEach(function (g) {
          var a = X(g.a), z = X(g.z);
          h += '<polygon points="' + a + ',' + yM + ' ' + (a + sl) + ',' + yT + ' ' + (z - sl) + ',' + yT + ' ' + z + ',' + yM + ' ' + (z - sl) + ',' + yB + ' ' + (a + sl) + ',' + yB + '" fill="' + (g.bit ? '#1f4a63' : '#172033') + '" stroke="#6b7fa3" stroke-width="1.1"/>';
          h += '<text x="' + ((a + z) / 2) + '" y="' + (yM + 4) + '" text-anchor="middle" style="fill:var(--fg,#e6eaf2)" font-size="11.5" font-family="ui-monospace,Menlo,monospace">' + g.bit + '</text>';
          h += '<text x="' + ((a + z) / 2) + '" y="' + (yB + 11) + '" text-anchor="middle" fill="#5d6b86" font-size="9" font-family="ui-monospace,Menlo,monospace">b' + g.idx + '</text>';
        });
        var lz = segs[segs.length - 1].z;
        h += '<polygon points="' + X(lz) + ',' + yT + ' ' + X(M.total) + ',' + yT + ' ' + X(M.total) + ',' + yB + ' ' + X(lz) + ',' + yB + '" fill="url(#arvsx)"/>';
        return h;
      }
      s += dataRow(2, P.tx) + dataRow(3, P.rx);
      // launch / sample markers up to the cursor
      M.sample.forEach(function (h, b) {
        if (h > t) return;
        [2, 3].forEach(function (r) { s += '<circle cx="' + X(h) + '" cy="' + (lvl(r, 1) - 3) + '" r="4" fill="#4ade80" stroke="#0f1626" stroke-width="1.5"/>'; });
      });
      M.launch.forEach(function (h) {
        if (h > t) return;
        s += '<path d="M' + (X(h) - 4) + ',' + (top + 2 * RH - 2) + 'L' + (X(h) + 4) + ',' + (top + 2 * RH - 2) + 'L' + X(h) + ',' + (top + 2 * RH + 4) + 'z" style="fill:var(--orange,#f07f2e)"/>';
      });
      s += '<line x1="' + X(t) + '" y1="' + (top - 6) + '" x2="' + X(t) + '" y2="' + (top + rows.length * RH + 2) + '" style="stroke:var(--fg,#e6eaf2)" stroke-width="1.2" opacity=".6"/>';
      var ly = top + rows.length * RH + 24;
      s += '<path d="M' + x0 + ',' + (ly - 8) + 'l8,0l-4,6z" style="fill:var(--orange,#f07f2e)"/><text x="' + (x0 + 14) + '" y="' + (ly - 2) + '" style="fill:var(--muted,#9aa6bd)" font-size="11.5" font-family="Inter,system-ui,sans-serif">bit launched</text>';
      s += '<circle cx="' + (x0 + 112) + '" cy="' + (ly - 5) + '" r="4.5" fill="#4ade80"/><text x="' + (x0 + 122) + '" y="' + (ly - 2) + '" style="fill:var(--muted,#9aa6bd)" font-size="11.5" font-family="Inter,system-ui,sans-serif">bit sampled (master samples MISO, device samples MOSI)</text>';
      el.querySelector('.pic').innerHTML = s + '</svg>';

      var lead = P.cpol ? 'falling' : 'rising', trail = P.cpol ? 'rising' : 'falling';
      el.querySelector('.mode').textContent = 'mode ' + (P.cpol * 2 + P.cpha) + ' (CPOL ' + P.cpol + ', CPHA ' + P.cpha + ')';
      var say;
      if (t === 0) say = 'The chip select asserts. ' + (P.cpha === 0 ? 'With CPHA = 0 the first bit is already on the line, so the device can sample it on the very first edge.' : 'With CPHA = 1 nothing is launched yet: the first bit goes out on the first (leading) edge.');
      else if (M.edges.indexOf(t) >= 0) {
        var k = M.edges.indexOf(t), leading = k % 2 === 0;
        say = 'Edge ' + (k + 1) + ' of ' + M.edges.length + ': a <b>' + (leading ? 'leading' : 'trailing') + '</b> (' + (leading ? lead : trail) + ') edge. ' +
          ((P.cpha === 0) === leading ? 'Both sides <b>sample</b> here.' : (k === M.edges.length - 1 && P.cpha === 0 ? 'The last edge returns SCK to idle.' : 'Both sides <b>launch</b> the ' + (k === 0 ? 'first' : 'next') + ' bit here.'));
      } else if (t >= M.end) say = 'HOLD half-periods after the last edge the chip select releases: the frame is over.';
      else if (t < M.edges[0]) say = 'SETUP (CSCFG): ' + P.setup + ' half-period' + (P.setup > 1 ? 's' : '') + ' from the chip-select assertion to the first SCK edge.';
      else say = 'Between edges: the lines are stable.';
      el.querySelector('.say').innerHTML = say;
      var got = 0, n = 0;
      M.sample.forEach(function (h, b) { if (h <= t) { got |= ((P.rx >> M.order[b]) & 1) << M.order[b]; n++; } });
      var rx = el.querySelector('.rx'); if (rx) rx.innerHTML = 'received so far: <b>' + n + '</b> bits' + (n === P.bits ? ' = <b>0x' + got.toString(16).toUpperCase().padStart(2, '0') + '</b>' : '');
      [].forEach.call(el.querySelectorAll('.seg'), function (g) {
        var k2 = g.getAttribute('data-g');
        [].forEach.call(g.querySelectorAll('button'), function (b) { b.classList.toggle('on', +b.getAttribute('data-v') === P[k2]); b.setAttribute('aria-pressed', String(!!(+b.getAttribute('data-v') === P[k2]))); });
      });
      q('tx').value = P.tx.toString(16).toUpperCase().padStart(2, '0'); q('rx').value = P.rx.toString(16).toUpperCase().padStart(2, '0');
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
      return M;
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { var M = model(P); if (t >= M.total) { stop(); draw(); return; } t++; draw(); timer = setTimeout(tick, 650); }
    if (opt.record) {
      var M = model(P);
      if (opt.count) root.setAttribute('data-count', M.total + 1);
      t = Math.min(opt.frame || 0, M.total); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var g = b.parentNode.getAttribute('data-g'), a = b.getAttribute('data-a');
      if (g) { P[g] = +b.getAttribute('data-v'); }
      else if (a === 'reset') { stop(); t = 0; }
      else if (a === 'back') { stop(); t = Math.max(0, t - 1); }
      else if (a === 'step') { stop(); t = Math.min(model(P).total, t + 1); }
      else if (a === 'play') { if (timer) stop(); else { if (t >= model(P).total) t = 0; tick(); return; } }
      draw();
    });
    ['tx', 'rx'].forEach(function (n) { q(n).addEventListener('change', function () { var v = parseInt(q(n).value, 16); if (!isNaN(v)) P[n] = v & 0xFF; draw(); }); });
    t = model(P).total; draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="spi-modes"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, cpol: +qs.cpol || 0, cpha: +qs.cpha || 0, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
