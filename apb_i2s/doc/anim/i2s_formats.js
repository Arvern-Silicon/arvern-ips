/*
 * Interactive serial-audio frame, for the apb_i2s documentation ("Frame format").
 *
 * Mounts on every element with data-arv-anim="i2s-formats". Self-contained. One frame
 * (left slot, right slot) plus the first BCLK of the next, from the FORMAT bits:
 * DELAY puts the sample one BCLK after the slot edge (16-bit slots: its LSB falls in the
 * next slot); RJUST puts it in the last 16 bits of a 32-bit slot (ignoring DELAY);
 * LRCK_INV selects which LRCK level is the left slot (or the pulse polarity); FSYNC makes
 * LRCK a one-BCLK frame-sync pulse at the start of the left slot; BCLK_INV swaps the
 * launch / sample edges and the idle level; SLOT16 selects 16-bit slots. MSB first.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N draws one of the presets;
 * &count=1 writes their number into data-count.
 */
(function () {
  'use strict';
  var PRESETS = [
    ['I2S (Philips)', { DELAY: 1, RJUST: 0, LRCK_INV: 0, FSYNC: 0, BCLK_INV: 0, SLOT16: 0 }],
    ['I2S, 16-bit slots', { DELAY: 1, RJUST: 0, LRCK_INV: 0, FSYNC: 0, BCLK_INV: 0, SLOT16: 1 }],
    ['Left-justified', { DELAY: 0, RJUST: 0, LRCK_INV: 1, FSYNC: 0, BCLK_INV: 0, SLOT16: 0 }],
    ['Right-justified 16-bit', { DELAY: 0, RJUST: 1, LRCK_INV: 1, FSYNC: 0, BCLK_INV: 0, SLOT16: 0 }],
    ['DSP / PCM mode A', { DELAY: 1, RJUST: 0, LRCK_INV: 0, FSYNC: 1, BCLK_INV: 0, SLOT16: 1 }],
    ['DSP / PCM mode B', { DELAY: 0, RJUST: 0, LRCK_INV: 0, FSYNC: 1, BCLK_INV: 0, SLOT16: 1 }]
  ];
  var BITS = ['DELAY', 'RJUST', 'LRCK_INV', 'FSYNC', 'BCLK_INV', 'SLOT16'];

  /* what SD carries at each BCLK position of the frame (plus one): {ch, bit} or null (zero) */
  function layout(F) {
    var S = F.SLOT16 ? 16 : 32, n = 2 * S + 1, pos = [];
    for (var i = 0; i < n; i++) pos.push(null);
    ['L', 'R'].forEach(function (ch, c) {
      var start = c * S + (F.RJUST && !F.SLOT16 ? S - 16 : F.DELAY ? 1 : 0);
      for (var b = 0; b < 16; b++) { var p = start + b; if (p < n) pos[p] = { ch: ch, bit: 15 - b }; }
    });
    // position 2S belongs to the next frame: keep only a straddling right LSB there
    if (F.DELAY && F.SLOT16) pos[0] = { ch: 'R', bit: 0, prev: 1 };   // the previous frame's right LSB (RJUST has no effect with 16-bit slots)
    else pos[2 * S] = null;
    return { S: S, n: n, pos: pos };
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

  function mount(root, opt) {
    addStyle();
    var pi = opt.record ? Math.max(0, Math.min(opt.frame || 0, PRESETS.length - 1)) : 0, F = JSON.parse(JSON.stringify(PRESETS[pi][1])), L = 0xA5C3, R = 0x3C5A;
    var el = document.createElement('div'); el.className = 'arvi' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Serial audio frame formats, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">Serial audio frame<small>one stereo frame of 16-bit samples</small></div>' +
      '<select class="pre" aria-label="format">' + PRESETS.map(function (p, i) { return '<option value="' + i + '">' + p[0] + '</option>'; }).join('') + '<option value="-1">custom</option></select></div>' +
      '<div class="bits" role="group" aria-label="FORMAT bits">' + BITS.map(function (b) { return '<label><input type="checkbox" data-b="' + b + '">' + b + '</label>'; }).join('') + '</div>' +
      (opt.record ? '' : '<div class="row"><span>left 0x<input type="text" name="l" aria-label="left sample, hexadecimal"></span><span>right 0x<input type="text" name="r" aria-label="right sample, hexadecimal"></span></div>') +
      '<div class="pic"></div><div class="say" aria-live="polite"></div>' + (opt.record ? '<div class="foot">apb_i2s &middot; interactive on the documentation website</div>' : '');

    function draw() {
      var Y = layout(F), n = Y.n, W = 780, x0 = 70, cw = (W - x0 - 10) / n, top = 10, RH = 44;
      var X = function (p) { return x0 + p * cw; };
      var s = '<svg viewBox="0 0 ' + W + ' ' + (top + 3 * RH + 46) + '" width="' + W + '">';
      ['BCLK', F.FSYNC ? 'LRCK (FS)' : 'LRCK', 'SD'].forEach(function (nm, i) { s += '<text x="8" y="' + (top + i * RH + 22) + '" fill="#cfd8e6" font-size="12" font-family="ui-monospace,Menlo,monospace">' + nm + '</text>'; });
      function y(i, v) { return top + i * RH + (v ? 8 : 32); }
      // slot shading
      s += '<rect x="' + X(0) + '" y="' + (top - 4) + '" width="' + (Y.S * cw) + '" height="' + (3 * RH + 4) + '" fill="#1f4a63" opacity=".18"/>';
      s += '<rect x="' + X(Y.S) + '" y="' + (top - 4) + '" width="' + (Y.S * cw) + '" height="' + (3 * RH + 4) + '" fill="#6a3d1f" opacity=".18"/>';
      s += '<rect x="' + X(2 * Y.S) + '" y="' + (top - 4) + '" width="' + cw + '" height="' + (3 * RH + 4) + '" fill="#1f4a63" opacity=".1"/>';
      // BCLK: launch edge at each position start, sample edge mid-position
      var lo = F.BCLK_INV ? 1 : 0, d = 'M' + X(0) + ',' + y(0, 1 - lo);
      for (var p = 0; p < n; p++) { d += 'L' + X(p) + ',' + y(0, lo) + 'L' + (X(p) + cw / 2) + ',' + y(0, lo) + 'L' + (X(p) + cw / 2) + ',' + y(0, 1 - lo) + 'L' + X(p + 1) + ',' + y(0, 1 - lo); }
      s += '<path d="' + d + '" fill="none" style="stroke:var(--blue,#7cc0ea)" stroke-width="1.3"/>';
      // LRCK / FS
      var leftLvl = F.LRCK_INV ? 1 : 0, dd = '';
      for (p = 0; p < n; p++) {
        var v = F.FSYNC ? ((p === 0 || p === 2 * Y.S) ? (F.LRCK_INV ? 0 : 1) : (F.LRCK_INV ? 1 : 0)) : ((p < Y.S || p >= 2 * Y.S) ? leftLvl : 1 - leftLvl);
        dd += (p ? 'L' + X(p) + ',' + y(1, v) : 'M' + X(p) + ',' + y(1, v)) + 'L' + X(p + 1) + ',' + y(1, v);
      }
      s += '<path d="' + dd + '" fill="none" stroke="#cfd8e6" stroke-width="1.5"/>';
      // SD cells
      for (p = 0; p < n; p++) {
        var c = Y.pos[p], val = c ? (((c.ch === 'L' ? L : R) >> c.bit) & 1) : 0, x = X(p);
        s += '<rect x="' + (x + 0.5) + '" y="' + y(2, 1) + '" width="' + (cw - 1) + '" height="' + (y(2, 0) - y(2, 1)) + '" rx="2" fill="' + (c ? (c.ch === 'L' ? '#1f4a63' : '#6a3d1f') : '#141c2b') + '" opacity="' + (c ? (val ? 1 : .55) : 1) + '"/>';
        if (cw > 9) s += '<text x="' + (x + cw / 2) + '" y="' + (y(2, 0) - 8) + '" text-anchor="middle" fill="' + (c ? '#e6eaf2' : '#4a5874') + '" font-size="' + Math.min(10, cw - 1) + '" font-family="ui-monospace,Menlo,monospace">' + val + '</text>';
        if (c && (c.bit === 15 || c.bit === 0)) s += '<text x="' + (x + cw / 2) + '" y="' + (y(2, 0) + 14) + '" text-anchor="middle" fill="' + (c.ch === 'L' ? '#7cc0ea' : '#f0a46e') + '" font-size="10" font-family="ui-monospace,Menlo,monospace">' + c.ch + c.bit + (c.prev ? '\u2032' : '') + '</text>';
      }
      var ly = top + 3 * RH + 34;
      s += '<text x="' + X(Y.S / 2) + '" y="' + ly + '" text-anchor="middle" style="fill:var(--blue,#7cc0ea)" font-size="11.5" font-family="Inter,system-ui,sans-serif">left slot (' + Y.S + ' BCLK)</text>';
      s += '<text x="' + X(Y.S * 1.5) + '" y="' + ly + '" text-anchor="middle" fill="#f0a46e" font-size="11.5" font-family="Inter,system-ui,sans-serif">right slot (' + Y.S + ' BCLK)</text>';
      s += '<text x="' + X(2 * Y.S + 0.5) + '" y="' + ly + '" text-anchor="middle" style="fill:var(--muted,#9aa6bd)" font-size="10" font-family="Inter,system-ui,sans-serif">next</text>';
      el.querySelector('.pic').innerHTML = s + '</svg>';
      var notes = [];
      notes.push((F.FSYNC ? 'LRCK is a one-BCLK frame-sync pulse, ' + (F.LRCK_INV ? 'low' : 'high') + ', at the start of the left slot' : 'LRCK is a word clock: the left slot while it is ' + (F.LRCK_INV ? 'high' : 'low')) + '.');
      if (F.RJUST && !F.SLOT16) notes.push('RJUST: the sample sits in the last 16 bits of each 32-bit slot and ends on the slot edge (DELAY has no effect).');
      else if (F.DELAY) notes.push('DELAY: the MSB comes one BCLK after the slot edge' + (F.SLOT16 ? ', so each LSB falls in the first BCLK of the next slot: the right LSB in the next frame (R0\u2032 at the start is the previous frame\'s).' : '.'));
      else notes.push('No delay: the MSB is on the slot edge.');
      if (!F.SLOT16 && !F.RJUST) notes.push('The 16 bits of a 32-bit slot not carrying the sample are zeros.');
      notes.push('Data change on the ' + (F.BCLK_INV ? 'rising' : 'falling') + ' BCLK edge and are sampled on the ' + (F.BCLK_INV ? 'falling' : 'rising') + ' one.');
      el.querySelector('.say').innerHTML = notes.join(' ');
      [].forEach.call(el.querySelectorAll('[data-b]'), function (c) { c.checked = !!F[c.getAttribute('data-b')]; });
      var match = -1; PRESETS.forEach(function (pp, i) { if (BITS.every(function (b) { return pp[1][b] === F[b]; })) match = i; });
      el.querySelector('.pre').value = String(match);
      var li = el.querySelector('[name=l]'); if (li) { li.value = L.toString(16).toUpperCase().padStart(4, '0'); el.querySelector('[name=r]').value = R.toString(16).toUpperCase().padStart(4, '0'); }
    }
    el.addEventListener('change', function (e) {
      var t = e.target;
      if (t.classList.contains('pre') && +t.value >= 0) F = JSON.parse(JSON.stringify(PRESETS[+t.value][1]));
      else if (t.hasAttribute('data-b')) F[t.getAttribute('data-b')] = t.checked ? 1 : 0;
      else if (t.name === 'l' || t.name === 'r') { var v = parseInt(t.value, 16); if (!isNaN(v)) { if (t.name === 'l') L = v & 0xFFFF; else R = v & 0xFFFF; } }
      draw();
    });
    if (opt.record && opt.count) root.setAttribute('data-count', PRESETS.length);
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="i2s-formats"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
