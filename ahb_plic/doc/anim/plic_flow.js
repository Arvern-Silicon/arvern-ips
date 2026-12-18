/*
 * Interactive PLIC, for the ahb_plic documentation (gateway, arbiter, claim / complete).
 *
 * Mounts on every element with data-arv-anim="plic-flow". Self-contained. Six sources and
 * one context, following ahb_plic: a level-triggered gateway (pending sets on a clock
 * edge while the line is high and the source is not in service, and is cleared only by a
 * claim); a claim returns the highest-priority pending and enabled source of non-zero
 * priority, ties to the lowest ID, threshold not applied, and sets in_service; the
 * interrupt output needs a qualifying source of priority strictly above the threshold;
 * a completion is accepted only for an enabled source and clears in_service, after which
 * a line still high pends again on the next edge.
 *
 * Record mode (for the GIF on GitHub): ?record=1&preset=P&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';
  var NS = 6, DEV = ['', 'UART', 'timer', 'SPI', 'GPIO', 'USB', 'I2S'];

  function fresh() {
    var s = { line: [], prio: [], en: [], pend: [], ins: [], thr: 0, last: null };
    for (var i = 0; i <= NS; i++) { s.line.push(0); s.prio.push(0); s.en.push(0); s.pend.push(0); s.ins.push(0); }
    return s;
  }
  function clone(s) { return JSON.parse(JSON.stringify(s)); }
  function edge(s) { for (var i = 1; i <= NS; i++) if (s.line[i] && !s.ins[i]) s.pend[i] = 1; }
  function winner(s) {
    var w = 0;
    for (var i = 1; i <= NS; i++) if (s.pend[i] && s.en[i] && s.prio[i] > 0 && (w === 0 || s.prio[i] > s.prio[w])) w = i;
    return w;
  }
  function irq(s) { for (var i = 1; i <= NS; i++) if (s.pend[i] && s.en[i] && s.prio[i] > s.thr) return true; return false; }
  function claim(s) { var w = winner(s); if (w) { s.pend[w] = 0; s.ins[w] = 1; } edge(s); return w; }
  function complete(s, n) {
    var ok = n >= 1 && n <= NS && s.en[n];
    if (ok) s.ins[n] = 0;
    edge(s);
    return ok;
  }

  /* scenarios: each step = [label, fn(state) -> narration] */
  function setup(s, cfg) { cfg.forEach(function (c) { s.prio[c[0]] = c[1]; s.en[c[0]] = 1; }); }
  var PRESETS = {
    prio: { name: 'Two devices, two priorities', steps: [
      ['configure', function (s) { setup(s, [[3, 2], [5, 5]]); s.thr = 0; return 'Firmware gives SPI (source 3) priority 2 and USB (source 5) priority 5, enables both for the context, and leaves the threshold at 0.'; }],
      ['SPI line rises', function (s) { s.line[3] = 1; edge(s); return 'The SPI line rises. On the next clock edge the gateway latches it: <code>pending[3] = 1</code>. Priority 2 &gt; threshold 0, so the core\'s external interrupt rises.'; }],
      ['USB line rises', function (s) { s.line[5] = 1; edge(s); return 'USB asks too: <code>pending[5] = 1</code>. Two sources wait; the output was already high.'; }],
      ['claim', function (s) { var w = claim(s); s.last = w; return 'The handler reads <code>claim_complete</code>: it returns <b>' + w + '</b>, the highest priority. On the same edge <code>pending[5]</code> clears and <code>in_service[5]</code> sets; the USB line is now ignored.'; }],
      ['USB handled', function (s) { s.line[5] = 0; edge(s); return 'The handler services the USB device, which drops its line.'; }],
      ['complete 5', function (s) { var ok = complete(s, 5); return 'The handler writes 5 to <code>claim_complete</code>: ' + (ok ? 'accepted (source 5 is enabled), <code>in_service[5]</code> clears.' : 'ignored.') + ' SPI is still pending, so the interrupt stays high.'; }],
      ['claim', function (s) { var w = claim(s); return 'The next claim returns <b>' + w + '</b>: SPI.'; }],
      ['SPI handled, complete 3', function (s) { s.line[3] = 0; edge(s); complete(s, 3); return 'SPI is serviced and completed. Nothing is pending: the output falls.'; }]
    ] },
    thr: { name: 'The threshold masks, claims still work', steps: [
      ['configure', function (s) { setup(s, [[2, 3], [4, 6]]); s.thr = 4; return 'Timer (source 2) at priority 3, GPIO (source 4) at priority 6, threshold 4.'; }],
      ['timer line rises', function (s) { s.line[2] = 1; edge(s); return 'The timer line rises and is pending, but priority 3 is not <b>strictly above</b> the threshold 4: the context is <b>not notified</b>.'; }],
      ['GPIO line rises', function (s) { s.line[4] = 1; edge(s); return 'GPIO at priority 6 is above the threshold: the interrupt rises.'; }],
      ['claim', function (s) { var w = claim(s); return 'The claim returns <b>' + w + '</b>, the highest priority.'; }],
      ['GPIO done, complete 4', function (s) { s.line[4] = 0; edge(s); complete(s, 4); return 'GPIO is completed. The timer is still pending but below the threshold: the output stays low.'; }],
      ['claim anyway', function (s) { var w = claim(s); return 'A claim read is <b>not affected by the threshold</b>: it returns <b>' + w + '</b>. Polling software can drain masked sources this way.'; }],
      ['timer done, complete 2', function (s) { s.line[2] = 0; edge(s); complete(s, 2); return 'A polled source must still be completed: otherwise <code>in_service[2]</code> stays set and the timer can never interrupt again.'; }]
    ] },
    level: { name: 'A line still high after completion', steps: [
      ['configure', function (s) { setup(s, [[1, 4]]); return 'UART (source 1) at priority 4, enabled.'; }],
      ['UART line rises', function (s) { s.line[1] = 1; edge(s); return 'The UART raises its line: pending, and the interrupt rises.'; }],
      ['claim', function (s) { var w = claim(s); return 'Claim returns <b>' + w + '</b>; <code>in_service[1]</code> sets and the line is ignored.'; }],
      ['complete 1 too early', function (s) { complete(s, 1); return 'The handler completes, but the UART still has data and keeps its line high. <code>in_service[1]</code> clears and on the next edge the gateway sees the line: <b><code>pending[1]</code> sets again</b> (a claim in the very next transfer would not see it yet; one a cycle later does). A level-triggered source is delivered again until the device is really served.'; }]
    ] },
    disable: { name: 'Disabling before completing', steps: [
      ['configure', function (s) { setup(s, [[6, 3]]); return 'I2S (source 6) at priority 3, enabled.'; }],
      ['I2S line rises', function (s) { s.line[6] = 1; edge(s); return 'I2S asks for service.'; }],
      ['claim', function (s) { var w = claim(s); return 'Claim returns <b>' + w + '</b>.'; }],
      ['disable 6', function (s) { s.en[6] = 0; s.line[6] = 0; edge(s); return 'The handler disables source 6 first (and the device drops its line).'; }],
      ['complete 6', function (s) { var ok = complete(s, 6); return 'The completion of 6 is <b class="ko">' + (ok ? 'accepted' : 'ignored') + '</b>: a completion for a source not enabled for the context is silently dropped. <code>in_service[6]</code> stays set, and source 6 can never interrupt again until it is re-enabled and completed. Complete first, then disable.'; }]
    ] },
    free: { name: 'Free play', steps: [] }
  };

  var CSS = [
    '.arvq{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);--c-ok:#4ade80;--c-ko:#f87171;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvq *{box-sizing:border-box}',
    '.arvq code{font:12.5px ui-monospace,Menlo,monospace;background:var(--c-card);padding:1px 5px;border-radius:4px}',
    '.arvq .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvq .ttl{font-weight:700;font-size:15px}.arvq .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvq button,.arvq select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvq button{cursor:pointer}.arvq button:hover{border-color:var(--blue,#7cc0ea)}',
    '.arvq .grid{display:grid;grid-template-columns:1fr 200px;gap:14px}',
    '.arvq table{width:100%;border-collapse:collapse;font-size:12.5px}.arvq th,.arvq td{border:0;background:none;padding:4px 6px;text-align:center}',
    '.arvq th{color:var(--c-mu);font-weight:600;font-size:11px}.arvq td.l{text-align:left}',
    '.arvq tr.win td{background:rgba(124,192,234,.12)}',
    '.arvq .lamp{display:inline-block;width:14px;height:14px;border-radius:50%;background:#1d2840;border:1px solid var(--line,#2a3a57);vertical-align:-2px}',
    '.arvq .lamp.on{background:var(--orange,#f07f2e);border-color:var(--orange,#f07f2e);box-shadow:0 0 8px rgba(240,127,46,.6)}.arvq .lamp.ins{background:#b794f4;border-color:#b794f4}',
    '.arvq .lamp.line{background:var(--blue,#7cc0ea);border-color:var(--blue,#7cc0ea)}',
    '.arvq td.ch{background:rgba(240,127,46,.16)}',
    '.arvq .ctx{border:1px solid var(--c-line);border-radius:10px;padding:10px 12px;background:var(--c-card);font-size:12.5px;color:var(--c-mu)}',
    '.arvq .ctx b{color:var(--c-fg)}.arvq .ctx .big{display:flex;align-items:center;gap:8px;margin:8px 0;font-size:13px;color:var(--c-fg)}',
    '.arvq .ctx .big .lamp{width:20px;height:20px}',
    '.arvq .say{margin:10px 0;padding:10px 12px;border-left:3px solid var(--blue,#7cc0ea);background:var(--c-card);border-radius:0 8px 8px 0;min-height:62px}',
    '.arvq .ko{color:var(--c-ko)}',
    '.arvq .bot{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;justify-content:space-between}',
    '.arvq .ctl{display:flex;gap:6px;flex-wrap:wrap;align-items:center;font-size:12.5px;color:var(--c-mu)}',
    '.arvq .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvq.rec{border-radius:0;border:0}',
    '@media (max-width:700px){.arvq .grid{grid-template-columns:1fr}}',
    '.arvq :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvq .seg button:focus-visible{outline-offset:-3px}',
    '.arvq .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvq,.arvq *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvq-style')) return;
    var s = document.createElement('style'); s.id = 'arvq-style'; s.textContent = CSS; document.head.appendChild(s);
  }

  function mount(root, opt) {
    addStyle();
    var preset = PRESETS[opt.preset] ? opt.preset : 'prio', tl, pos = 0, timer = null, free = fresh(), freeNote = 'Free play: toggle device lines, set priorities and enables, then claim and complete. Every action is followed by a clock edge.';
    var el = document.createElement('div'); el.className = 'arvq' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'PLIC gateway, claim and complete, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    var opts = ''; for (var p in PRESETS) opts += '<option value="' + p + '">' + PRESETS[p].name + '</option>';
    el.innerHTML = '<div class="top"><div class="ttl">PLIC<small>six sources, one context</small></div>' + (opt.record ? '' : '<select class="pre" aria-label="scenario">' + opts + '</select>') + '</div>' +
      '<div class="grid"><div class="tbl"></div><div class="ctx"></div></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">ahb_plic &middot; interactive on the documentation website</div>' :
      '<div class="bot"><div class="ctl scr"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button><span class="lbl"></span></div>' +
      '<div class="ctl man"><button data-a="claim">Claim (read)</button> complete <select name="cid" aria-label="source ID to complete"><option>1</option><option>2</option><option>3</option><option>4</option><option>5</option><option>6</option></select><button data-a="complete">Write</button></div></div>');

    function rebuild() {
      var s = fresh(); tl = [{ s: clone(s), label: 'reset', note: 'After reset every priority, enable, threshold and pending bit is 0.' }];
      PRESETS[preset].steps.forEach(function (st) { var prev = clone(s), n = st[1](s); tl.push({ s: clone(s), prev: prev, label: st[0], note: n }); });
      pos = 0;
    }
    function draw() {
      var isFree = preset === 'free', T = isFree ? { s: free, note: freeNote } : tl[pos], s = T.s, pv = T.prev || s, w = winner(s);
      function ch(k, i) { return T.prev && pv[k][i] !== s[k][i] ? ' ch' : ''; }
      var h = '<table><tr><th>ID</th><th class="l">device</th><th>line</th><th>priority</th><th>enable</th><th>pending</th><th>in service</th></tr>';
      for (var i = 1; i <= NS; i++) {
        h += '<tr' + (i === w ? ' class="win"' : '') + '><td>' + i + '</td><td class="l">' + DEV[i] + '</td>' +
          '<td class="' + ch('line', i) + '">' + (isFree ? '<button data-line="' + i + '" data-f="l' + i + '" aria-label="' + DEV[i] + ' line" aria-pressed="' + !!s.line[i] + '"><span class="lamp' + (s.line[i] ? ' line' : '') + '"></span></button>' : '<span class="lamp' + (s.line[i] ? ' line' : '') + '"></span>') + '</td>' +
          '<td class="' + ch('prio', i) + '">' + (isFree ? '<select data-prio="' + i + '" data-f="p' + i + '" aria-label="' + DEV[i] + ' priority">' + [0, 1, 2, 3, 4, 5, 6, 7].map(function (v) { return '<option' + (v === s.prio[i] ? ' selected' : '') + '>' + v + '</option>'; }).join('') + '</select>' : s.prio[i]) + '</td>' +
          '<td class="' + ch('en', i) + '">' + (isFree ? '<input type="checkbox" data-en="' + i + '" data-f="e' + i + '" aria-label="' + DEV[i] + ' enable"' + (s.en[i] ? ' checked' : '') + '>' : (s.en[i] ? '&#10003;' : '&middot;')) + '</td>' +
          '<td class="' + ch('pend', i) + '"><span class="lamp' + (s.pend[i] ? ' on' : '') + '"></span></td>' +
          '<td class="' + ch('ins', i) + '"><span class="lamp' + (s.ins[i] ? ' ins' : '') + '"></span></td></tr>';
      }
      var foc = document.activeElement, fi = foc && el.contains(foc) && foc.getAttribute('data-f');
      el.querySelector('.tbl').innerHTML = h + '</table>';
      el.querySelector('.ctx').innerHTML = '<b>Context (hart M-mode)</b><div>threshold ' + (isFree ? '<select name="thr" data-f="thr" aria-label="threshold">' + [0, 1, 2, 3, 4, 5, 6, 7].map(function (v) { return '<option' + (v === s.thr ? ' selected' : '') + '>' + v + '</option>'; }).join('') + '</select>' : '<b>' + s.thr + '</b>') + '</div>' +
        '<div class="big"><span class="lamp' + (irq(s) ? ' on' : '') + '"></span> irq_m_external_o</div>' +
        '<div>a claim now returns <b>' + w + '</b>' + (w ? ' (' + DEV[w] + ')' : ' (nothing)') + '</div>' +
        '<div style="margin-top:8px;font-size:11.5px">highlighted row: the claim winner (highest priority, lowest ID on a tie, threshold ignored)</div>';
      if (fi) { var nf = el.querySelector('[data-f="' + fi + '"]'); if (nf) nf.focus(); }
      [].forEach.call(el.querySelectorAll('.lamp'), function (l) { l.setAttribute('role', 'img'); l.setAttribute('aria-label', / (on|ins|line)/.test(l.className) ? 'set' : 'clear'); });
      el.querySelector('.say').innerHTML = T.note;
      var scr = el.querySelector('.scr'), man = el.querySelector('.man');
      if (scr) { scr.style.display = isFree ? 'none' : ''; man.style.display = isFree ? '' : 'none'; el.querySelector('.lbl').textContent = isFree ? '' : 'step ' + pos + ' / ' + (tl.length - 1) + ': ' + T.label; }
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (pos >= tl.length - 1) { stop(); draw(); return; } pos++; draw(); timer = setTimeout(tick, 3000); }
    rebuild();
    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', tl.length);
      pos = Math.max(0, Math.min(opt.frame || 0, tl.length - 1)); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (b.hasAttribute('data-line')) { var i = +b.getAttribute('data-line'); free.line[i] = 1 - free.line[i]; edge(free); freeNote = DEV[i] + ' line ' + (free.line[i] ? 'raised' : 'dropped') + ': ' + (free.line[i] ? (free.ins[i] ? 'the gateway ignores it while the source is in service.' : 'on the next edge the gateway latches it as pending.') : (free.pend[i] ? 'the pending bit stays latched (only a claim clears it).' : 'nothing to latch.')); }
      else if (a === 'claim') { var w = claim(free); freeNote = 'Claim returned ' + w + (w ? ': pending[' + w + '] cleared, in_service[' + w + '] set.' : ': nothing qualifies.'); }
      else if (a === 'complete') { var n = +el.querySelector('[name=cid]').value, ok = complete(free, n); freeNote = 'Complete ' + n + ': ' + (ok ? 'accepted, in_service[' + n + '] cleared' + (free.pend[n] ? '; the line is still high, so it is pending again.' : '.') : 'ignored (source not enabled for this context).'); }
      else if (a === 'reset') { stop(); pos = 0; }
      else if (a === 'back') { stop(); pos = Math.max(0, pos - 1); }
      else if (a === 'step') { stop(); pos = Math.min(tl.length - 1, pos + 1); }
      else if (a === 'play') { if (timer) stop(); else { if (pos >= tl.length - 1) pos = 0; tick(); return; } }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target;
      if (t.classList.contains('pre')) { stop(); preset = t.value; free = fresh(); rebuild(); }
      else if (t.hasAttribute('data-prio')) { free.prio[+t.getAttribute('data-prio')] = +t.value; edge(free); freeNote = 'Priority set.'; }
      else if (t.hasAttribute('data-en')) { free.en[+t.getAttribute('data-en')] = t.checked ? 1 : 0; edge(free); freeNote = 'Enable ' + (t.checked ? 'set' : 'cleared') + '.'; }
      else if (t.name === 'thr') { free.thr = +t.value; freeNote = 'Threshold ' + free.thr + ': only priorities above it notify the context.'; }
      draw();
    });
    var sel = el.querySelector('.pre'); sel.value = preset;
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="plic-flow"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, preset: qs.preset, frame: +qs.frame || 0, count: !!qs.count } : { preset: root.getAttribute('data-preset') || 'prio' });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
