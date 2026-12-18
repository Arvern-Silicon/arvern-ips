/*
 * Interactive UART frame, for the apb_uart documentation ("Frames").
 *
 * Mounts on every element with data-arv-anim="uart-frame". Self-contained. One character
 * as a sender puts it on the line (start bit, DBITS data bits LSB first, optional parity,
 * one or two stop bits, then idle or the next character), and as the receiver takes it:
 * the receiver restarts its tick count at the start edge, a bit lasts 16 of its ticks, and
 * each bit is the majority of the samples at ticks 7, 8 and 9 (the start bit must vote 0,
 * else the edge was a glitch). The sender's speed can differ from the receiver's, so the
 * sample points drift through the frame. The receive FIFO entry gets the byte and the
 * FE / PE / BRK flags. Ideal timing: the start edge is seen at once (the synchroniser and
 * the tick rounding take a little of the margin in the real block).
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N draws one of the presets;
 * &count=1 writes their number into data-count.
 */
(function () {
  'use strict';
  var PRESETS = [
    ['8N1, 0x55', { D: 8, P: 0, S2: 0, B: 0x55, E: 0, ERR: 'none', NEXT: 0 }],
    ['7E1, 0x4B', { D: 7, P: 1, S2: 0, B: 0x4B, E: 0, ERR: 'none', NEXT: 0 }],
    ['8O2, 0xA7', { D: 8, P: 2, S2: 1, B: 0xA7, E: 0, ERR: 'none', NEXT: 0 }],
    ['Sender 4 % fast, back to back', { D: 8, P: 0, S2: 0, B: 0x3C, E: 4, ERR: 'none', NEXT: 1 }],
    ['Sender 7 % slow: an error', { D: 8, P: 0, S2: 0, B: 0x3C, E: -7, ERR: 'none', NEXT: 1 }],
    ['Parity error', { D: 8, P: 1, S2: 0, B: 0x5A, E: 0, ERR: 'par', NEXT: 0 }],
    ['Framing error', { D: 8, P: 0, S2: 0, B: 0x5A, E: 0, ERR: 'stop', NEXT: 0 }],
    ['Break', { D: 8, P: 1, S2: 0, B: 0x00, E: 0, ERR: 'brk', NEXT: 0 }],
    ['Glitch', { D: 8, P: 0, S2: 0, B: 0x55, E: 0, ERR: 'glitch', NEXT: 0 }]
  ];
  var ERRS = [['none', 'a good character'], ['par', 'a wrong parity bit'], ['stop', 'a 0 stop bit'], ['brk', 'a break'], ['glitch', 'a short glitch']];

  function names(F) {
    var n = ['S'];
    for (var i = 0; i < F.D; i++) n.push('D' + i);
    if (F.P) n.push('P');
    n.push('SP'); if (F.S2) n.push('SP2');
    return n;
  }
  function parityBit(F, b) {
    var ones = 0; for (var i = 0; i < F.D; i++) ones += (b >> i) & 1;
    return F.P === 1 ? ones & 1 : 1 - (ones & 1);          // even: data + parity even
  }
  /* the levels the sender puts on the line, one per bit time, and what follows */
  function sent(F) {
    var b = F.B & ((1 << F.D) - 1), v = [0], i;
    if (F.ERR === 'brk') {
      var n = names(F).length - (F.S2 ? 1 : 0);          // data, parity and the stop bit all 0
      for (i = 1; i < n + 4; i++) v.push(0);              // a break outlasts a frame
      return { bits: v, tail: 1, frameLen: names(F).length };
    }
    for (i = 0; i < F.D; i++) v.push((b >> i) & 1);
    if (F.P) v.push(parityBit(F, b) ^ (F.ERR === 'par' ? 1 : 0));
    v.push(F.ERR === 'stop' ? 0 : 1); if (F.S2) v.push(1);
    var frame = v.slice();
    if (F.NEXT) v = v.concat(frame);                       // the next character at once
    return { bits: v, tail: 1, frameLen: frame.length };
  }

  function receive(F) {
    var tx = sent(F), Ls = 16 / (1 + F.E / 100), nm = names(F), nRx = nm.length - (F.S2 ? 1 : 0);
    function line(t) {
      if (F.ERR === 'glitch') return t >= 0 && t < 3 ? 0 : 1;
      var j = Math.floor(t / Ls);
      return j < tx.bits.length ? tx.bits[j] : tx.tail;
    }
    var bits = [], ok = true, margin = 99;
    for (var k = 0; k < nRx; k++) {
      var s = [7, 8, 9].map(function (q) { return line(16 * k + q); });
      var vote = s[0] + s[1] + s[2] >= 2 ? 1 : 0, want = F.ERR === 'glitch' ? vote : tx.bits[k];
      bits.push({ s: s, vote: vote, want: want });
      if (F.ERR !== 'glitch' && F.ERR !== 'brk') margin = Math.min(margin, 16 * k + 8 - k * Ls, (k + 1) * Ls - (16 * k + 8));
      if (k === 0 && vote) { ok = false; break; }           // the start bit did not hold: no character
    }
    var r = { tx: tx, Ls: Ls, line: line, bits: bits, nRx: nRx, started: ok, margin: margin };
    if (!ok) return r;
    var data = 0, ones = 0, zero = true;
    for (var d = 0; d < F.D; d++) { data |= bits[1 + d].vote << d; ones += bits[1 + d].vote; if (bits[1 + d].vote) zero = false; }
    var pv = F.P ? bits[1 + F.D].vote : 0; if (pv) zero = false;
    var stop = bits[nRx - 1].vote;
    r.FE = stop ? 0 : 1;
    r.BRK = r.FE && zero ? 1 : 0;
    r.PE = F.P && !r.BRK ? (((ones + pv) & 1) !== (F.P === 1 ? 0 : 1) ? 1 : 0) : 0;
    r.data = r.BRK ? 0 : data;
    return r;
  }

  var CSS = [
    '.arvi{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvi *{box-sizing:border-box}',
    '.arvi .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvi .ttl{font-weight:700;font-size:15px}.arvi .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvi select,.arvi input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 8px}',
    '.arvi .bits{display:flex;flex-wrap:wrap;gap:6px 12px;font:12px ui-monospace,Menlo,monospace;color:var(--c-mu);margin-bottom:10px}',
    '.arvi .bits label{display:inline-flex;gap:4px;align-items:center;cursor:pointer}',
    '.arvi .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px}',
    '.arvi input[type=text]{width:70px;font-family:ui-monospace,Menlo,monospace}',
    '.arvi .pic{overflow-x:auto}.arvi svg{display:block;width:100%;min-width:640px;height:auto}',
    '.arvi .say{margin:10px 0 0;padding:10px 12px;border-left:3px solid var(--blue,#7cc0ea);background:var(--c-card);border-radius:0 8px 8px 0;font-size:13.5px}',
    '.arvi .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvi.rec{border-radius:0;border:0}',
    '.arvi :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvi .seg button:focus-visible{outline-offset:-3px}',
    '.arvi .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvi,.arvi *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvi-style')) return;
    var s = document.createElement('style'); s.id = 'arvi-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  function hex2(v) { return ('0' + v.toString(16).toUpperCase()).slice(-2); }

  function mount(root, opt) {
    addStyle();
    var pi = opt.record ? Math.max(0, Math.min(opt.frame || 0, PRESETS.length - 1)) : 0, F = JSON.parse(JSON.stringify(PRESETS[pi][1]));
    var el = document.createElement('div'); el.className = 'arvi' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'UART frame, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    var sel = function (nm, lab, opts) { return '<label>' + lab + ' <select name="' + nm + '" aria-label="' + lab + '">' + opts.map(function (o) { return '<option value="' + o[0] + '">' + o[1] + '</option>'; }).join('') + '</select></label>'; };
    el.innerHTML = '<div class="top"><div class="ttl">UART frame<small>one character, as sent and as received</small></div>' +
      '<select class="pre" aria-label="example">' + PRESETS.map(function (p, i) { return '<option value="' + i + '">' + p[0] + '</option>'; }).join('') + '<option value="-1">custom</option></select></div>' +
      '<div class="bits" role="group" aria-label="frame format">' +
      sel('D', 'DBITS', [[5, '5'], [6, '6'], [7, '7'], [8, '8']]) +
      sel('P', 'parity', [[0, 'none'], [1, 'even'], [2, 'odd']]) +
      sel('S2', 'stop bits', [[0, '1'], [1, '2']]) +
      (opt.record ? '' : '<label>byte 0x<input type="text" name="B" aria-label="byte, hexadecimal"></label>') + '</div>' +
      (opt.record ? '' : '<div class="row">' + sel('ERR', 'the sender sends', ERRS) +
        '<label>sender speed <input type="range" name="E" min="-8" max="8" step="0.5" aria-label="sender speed, percent"> <span class="ev"></span></label>' +
        '<label><input type="checkbox" name="NEXT"> next character at once</label></div>') +
      '<div class="pic"></div><div class="say" aria-live="polite"></div>' + (opt.record ? '<div class="foot">apb_uart &middot; interactive on the documentation website</div>' : '');

    function draw() {
      var R = receive(F), nm = names(F), Ls = R.Ls, tx = R.tx;
      var shown = F.ERR === 'glitch' ? 2 : Math.max(tx.frameLen + (F.NEXT ? 1 : 0), Math.ceil(16 * R.nRx / Ls) + 1);
      var span = Math.max(16 * (R.started ? R.nRx : 1) + 6, shown * Ls + 4), W = 780, x0 = 74, top = 22;
      var px = (W - x0 - 10) / span, X = function (t) { return x0 + t * px; };
      var Y0 = top, Y1 = top + 74, Y2 = top + 124, H = Y2 + 70;
      var mono = 'font-family="ui-monospace,Menlo,monospace"', sans = 'font-family="Inter,system-ui,sans-serif"';
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '">';
      [['TX line', Y0 + 26], ['receiver', Y1 + 10], ['samples', Y2 + 8]].forEach(function (r) { s += '<text x="8" y="' + r[1] + '" fill="#cfd8e6" font-size="12" ' + mono + '>' + r[0] + '</text>'; });
      // sender cells and the line
      var hi = Y0 + 10, lo = Y0 + 40, lineD = 'M' + X(-2) + ',' + hi + 'L' + X(0) + ',' + hi, prev = 1, t, c;
      if (F.ERR === 'glitch') {
        lineD += 'L' + X(0) + ',' + lo + 'L' + X(3) + ',' + lo + 'L' + X(3) + ',' + hi + 'L' + X(span) + ',' + hi;
        s += '<text x="' + X(1.5) + '" y="' + (top - 6) + '" text-anchor="middle" fill="#f0a46e" font-size="10" ' + mono + '>glitch</text>';
      } else {
        for (c = 0; c * Ls < span; c++) {
          var v = c < tx.bits.length ? tx.bits[c] : tx.tail, x = X(c * Ls), lab = c < tx.frameLen ? nm[c] : (F.NEXT && c < 2 * tx.frameLen ? (c === tx.frameLen ? 'S' : '') : '');
          if (F.ERR === 'brk' && c >= 1 && c < tx.bits.length) lab = c < nm.length ? nm[c] : '';
          var fill = c >= tx.frameLen ? '#141c2b' : lab === 'S' ? '#2a3a57' : /^D/.test(lab) ? '#1f4a63' : lab === 'P' ? '#4a3a6a' : '#1f4a2f';
          s += '<rect x="' + (x + 0.5) + '" y="' + (top - 16) + '" width="' + Math.max(0, Math.min(Ls, span - c * Ls) * px - 1) + '" height="14" rx="2" fill="' + fill + '" opacity=".75"/>';
          if (lab) s += '<text x="' + (x + Ls * px / 2) + '" y="' + (top - 5) + '" text-anchor="middle" fill="#e6eaf2" font-size="10" ' + mono + '>' + lab + '</text>';
          lineD += (v !== prev ? 'L' + x + ',' + (prev ? hi : lo) + 'L' + x + ',' + (v ? hi : lo) : '') + 'L' + X(Math.min((c + 1) * Ls, span)) + ',' + (v ? hi : lo);
          prev = v;
        }
      }
      s += '<path d="' + lineD + '" fill="none" style="stroke:var(--blue,#7cc0ea)" stroke-width="2"/>';
      // the receiver's ticks: 16 per bit, counted from the start edge
      var nb = R.started ? R.nRx : 1;
      for (t = 0; t <= 16 * nb; t++) {
        var big = t % 16 === 0;
        s += '<line x1="' + X(t) + '" x2="' + X(t) + '" y1="' + (Y1 + (big ? 0 : 8)) + '" y2="' + (Y1 + 16) + '" stroke="' + (big ? '#9aa6bd' : '#3a4a67') + '" stroke-width="1"/>';
        if (big && t < 16 * nb) s += '<text x="' + X(t + 8) + '" y="' + (Y1 + 32) + '" text-anchor="middle" fill="#9aa6bd" font-size="10" ' + mono + '>' + (nm[t / 16] || '') + '</text>';
        if (big) s += '<line x1="' + X(t) + '" x2="' + X(t) + '" y1="' + (top - 16) + '" y2="' + (Y2 + 30) + '" stroke="#3a4a67" stroke-dasharray="2 3" stroke-width="1"/>';
      }
      // samples 7, 8, 9 and the vote
      R.bits.forEach(function (b, k) {
        b.s.forEach(function (sv, q) {
          var tx_ = X(16 * k + 7 + q);
          var dx = X(16 * k + 8) + (q - 1) * 8;                  // the dots spread out, the lines at the true sample times
          s += '<path d="M' + tx_ + ',' + (sv ? hi : lo) + 'L' + tx_ + ',' + (Y2 - 10) + 'L' + dx + ',' + (Y2 - 1) + '" fill="none" stroke="#5b6680" stroke-width=".8"/>';
          s += '<circle cx="' + dx + '" cy="' + (Y2 + 4) + '" r="3.2" fill="' + (sv ? '#7cc0ea' : '#f0a46e') + '"/>';
        });
        var bad = b.vote !== b.want;
        s += '<text x="' + X(16 * k + 8) + '" y="' + (Y2 + 24) + '" text-anchor="middle" fill="' + (bad ? '#ff6b6b' : '#e6eaf2') + '" font-size="12" font-weight="700" ' + mono + '>' + b.vote + '</text>';
      });
      s += '<text x="8" y="' + (Y2 + 24) + '" fill="#9aa6bd" font-size="11" ' + sans + '>vote</text>';
      s += '<g font-size="10.5" ' + sans + '><circle cx="' + (W - 196) + '" cy="' + (H - 10) + '" r="3.2" fill="#7cc0ea"/><text x="' + (W - 188) + '" y="' + (H - 6) + '" fill="#9aa6bd">sample 1</text>' +
        '<circle cx="' + (W - 128) + '" cy="' + (H - 10) + '" r="3.2" fill="#f0a46e"/><text x="' + (W - 120) + '" y="' + (H - 6) + '" fill="#9aa6bd">sample 0</text>' +
        '<text x="' + (W - 60) + '" y="' + (H - 6) + '" fill="#ff6b6b">wrong</text></g>';
      el.querySelector('.pic').innerHTML = s + '</svg>';

      var notes = [];
      if (!R.started) notes.push('The falling edge restarts the receiver, but the samples at ticks 7, 8 and 9 of the start bit vote 1: it was a glitch, not a start bit. Nothing is stored and the receiver waits for the next falling edge.');
      else {
        notes.push('Receive FIFO entry: byte <b>0x' + hex2(R.data) + '</b>, FE ' + R.FE + ', PE ' + R.PE + ', BRK ' + R.BRK +
          (R.BRK ? ' (IRQ_PEND.BREAK)' : R.FE || R.PE ? ' (IRQ_PEND.RX_ERR)' : '') + '.');
        if (F.ERR === 'brk') notes.push('A break: data, parity and stop bit all 0. The byte reads 0, FE is set too and PE is not; the receiver then waits for the line to return high, so a long break gives one entry.');
        else if (F.ERR === 'par') notes.push('The count of 1s in the data and the parity bit is ' + (F.P === 1 ? 'odd' : 'even') + ', so PE is set; the byte is stored as received.');
        else if (F.ERR === 'stop') notes.push('The stop bit is sampled 0: a framing error.' + (F.S2 ? ' The second stop bit is not checked.' : ''));
        var wrong = R.bits.filter(function (b) { return b.vote !== b.want; }).length;
        if (F.E && F.ERR === 'none') notes.push('The sender runs ' + Math.abs(F.E) + ' % ' + (F.E > 0 ? 'fast' : 'slow') + ': its bits last ' + Ls.toFixed(2) + ' ticks instead of 16, so the samples drift ' + (F.E > 0 ? 'late' : 'early') + ' in its bits, ' +
          (wrong ? 'and by the end of the frame they fall in the ' + (F.E > 0 ? 'next' : 'previous') + ' bit: ' + wrong + ' bit' + (wrong > 1 ? 's' : '') + ' wrong.' : 'but every middle sample stays ' + R.margin.toFixed(1) + ' ticks or more inside its bit.'));
        else if (F.ERR === 'none') notes.push('Every middle sample is ' + R.margin.toFixed(1) + ' ticks or more from a bit edge.');
        if (F.E && F.ERR === 'none') notes.push('The receiver restarts at every start edge, so the error does not build up from one character to the next. The document guarantees senders within ±3 %: the synchroniser and the tick rounding, ignored here, take a little of the margin.');
      }
      el.querySelector('.say').innerHTML = notes.join(' ');
      ['D', 'P', 'S2', 'ERR'].forEach(function (k) { var e = el.querySelector('[name=' + k + ']'); if (e) e.value = String(F[k]); });
      var bi = el.querySelector('[name=B]'); if (bi && document.activeElement !== bi) bi.value = hex2(F.B & ((1 << F.D) - 1));
      var ei = el.querySelector('[name=E]'); if (ei) { ei.value = F.E; el.querySelector('.ev').textContent = (F.E > 0 ? '+' : '') + F.E + ' %'; el.querySelector('[name=NEXT]').checked = !!F.NEXT; }
      var po = el.querySelector('[name=ERR] option[value=par]'); if (po) po.disabled = !F.P;
      var match = -1; PRESETS.forEach(function (pp, i) { if (Object.keys(pp[1]).every(function (k) { return pp[1][k] === F[k]; })) match = i; });
      el.querySelector('.pre').value = String(match);
    }
    function upd(e) {
      var t = e.target;
      if (t.classList.contains('pre')) { if (+t.value >= 0) F = JSON.parse(JSON.stringify(PRESETS[+t.value][1])); }
      else if (t.name === 'B') { var v = parseInt(t.value, 16); if (!isNaN(v)) F.B = v & 0xFF; }
      else if (t.name === 'ERR') F.ERR = t.value;
      else if (t.name === 'NEXT') F.NEXT = t.checked ? 1 : 0;
      else if (t.name === 'E') F.E = +t.value;
      else if (t.name) F[t.name] = +t.value;
      if (F.ERR === 'par' && !F.P) F.ERR = 'none';
      draw();
    }
    el.addEventListener('change', upd);
    el.addEventListener('input', function (e) { if (e.target.name === 'E') upd(e); });
    if (opt.record && opt.count) root.setAttribute('data-count', PRESETS.length);
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="uart-frame"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
