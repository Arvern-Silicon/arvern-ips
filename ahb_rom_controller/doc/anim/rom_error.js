/*
 * Interactive AHB ROM controller timeline, for the ahb_rom_controller documentation
 * ("Operation").
 *
 * Mounts on every element with data-arv-anim="rom-error". Self-contained. The manager
 * issues up to six transfers (read, write or idle) to a ROM that is its only subordinate,
 * so hready_i = hreadyout_o. The widget runs a cycle-exact transcription of
 * ahb_rom_controller.v:
 *  - aph_valid = hsel & hready & htrans[1]; rom_cen_o = ~aph_read; rom_addr_o = haddr[..:2];
 *  - rd_active <= aph_read; hrdata_o = rom_dout_i & rd_active;
 *  - wr_denied <= aph_write; err_state <= wr_denied & ~err_state;
 *    hreadyout_o = ~(wr_denied & ~err_state); hresp_o = (wr_denied & ~err_state) | err_state:
 *    a write gets the two-cycle ERROR (HREADY low then high, HRESP high in both);
 *  - an address phase presented while hready_i is low is not sampled: the manager holds it
 *    and it is taken in the second ERROR cycle; a write taken there starts a fresh ERROR.
 * The manager may instead cancel the transfer that follows an ERROR (IDLE in the second
 * ERROR cycle), as AHB allows.
 *
 * Record mode (for the GIF on GitHub): ?record=1&preset=P&frame=N; &count=1 writes the
 * number of frames into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvro{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);--c-rd:#facc15;--c-bad:#f87171;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvro *{box-sizing:border-box}',
    '.arvro .top{display:flex;flex-wrap:wrap;gap:6px 16px;align-items:center;justify-content:space-between;margin-bottom:8px}',
    '.arvro .ttl{font-weight:700;font-size:15px}.arvro .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvro .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px}',
    '.arvro button,.arvro select,.arvro input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:2px 6px}',
    '.arvro button{cursor:pointer;padding:3px 9px}.arvro input[type=checkbox]{accent-color:var(--c-ac);vertical-align:middle}',
    '.arvro button:focus-visible,.arvro select:focus-visible,.arvro input:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.arvro .slots{display:grid;grid-template-columns:repeat(6,1fr);gap:6px;margin-bottom:8px}',
    '.arvro .slot{background:var(--c-card);border:1px solid var(--c-line);border-radius:8px;padding:5px 6px;font-size:11.5px;color:var(--c-mu);display:flex;flex-direction:column;gap:3px}',
    '.arvro .slot b{color:var(--c-fg);font-weight:600}.arvro .slot select,.arvro .slot input{width:100%;font-size:12px}.arvro .slot input{font-family:ui-monospace,Menlo,monospace}',
    '.arvro .slot :disabled{opacity:.4}',
    '.arvro .wrap{overflow-x:auto}',
    '.arvro table{border-collapse:collapse;width:100%;table-layout:fixed;font:11.5px ui-monospace,Menlo,monospace}',
    '.arvro th,.arvro td{border-bottom:1px solid var(--c-line);padding:2px 3px;text-align:center;white-space:nowrap;overflow:hidden;height:21px;line-height:1.15}',
    '.arvro th{color:var(--c-mu);font:600 11px Inter,system-ui,sans-serif}.arvro th.cur,.arvro td.cur{background:rgba(217,180,143,.13)}',
    '.arvro .l{position:sticky;left:0;z-index:1;background:var(--c-bg);text-align:left;color:var(--c-mu);font:11.5px ui-monospace,Menlo,monospace}.arvro .vh{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}.arvro tr.g td,.arvro tr.g th{border-bottom:0;color:var(--c-mu);font:600 10px Inter,system-ui,sans-serif;letter-spacing:.06em;text-align:left;padding-top:5px;height:auto}',
    '.arvro .W{color:var(--c-or);font-weight:700}.arvro .R{color:var(--c-rd);font-weight:700}.arvro .E{color:var(--c-bad);font-weight:700}.arvro .z{color:var(--c-mu)}',
    '.arvro .say{margin:8px 0;padding:9px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px;font-size:13.5px}',
    '.arvro .say.err{border-left-color:var(--c-bad)}',
    '.arvro .bot{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center}',
    '.arvro .foot{margin-top:6px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvro.rec{border-radius:0;border:0}',
    '@media (max-width:640px){.arvro{padding:12px}.arvro .slots{grid-template-columns:repeat(3,1fr)}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvro-style')) return;
    var s = document.createElement('style'); s.id = 'arvro-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  function hx(v, n) { return (v >>> 0).toString(16).toUpperCase().padStart(n, '0'); }
  function romWord(w) { return (0xC0DE0000 | ((w * 4) & 0xFFFF)) >>> 0; }
  var NS = 6;
  var PRESETS = [
    { t: 'An isolated write: the two-cycle ERROR', cancel: 0, s: [['W', 0x20]] },
    { t: 'Read, write, read: the next transfer waits', cancel: 0, s: [['R', 0x10], ['W', 0x20], ['R', 0x14], ['R', 0x18]] },
    { t: 'Two writes in a row: the ERRORs never merge', cancel: 0, s: [['W', 0x20], ['W', 0x24], ['R', 0x10]] },
    { t: 'The manager cancels the transfer after an ERROR', cancel: 1, s: [['R', 0x10], ['W', 0x20], ['R', 0x14], ['R', 0x18]] }
  ];

  /* cycle-exact transcription of ahb_rom_controller.v, hready_i = hreadyout_o */
  function simulate(slots, cancel) {
    var q = slots.slice(); while (q.length && q[q.length - 1].k === 'I') q.pop();
    var p = 0, rdA = 0, wrD = 0, errS = 0, lastA = 0, out = [], c = 0, CAP = 3 * NS + 2;
    while (c < CAP) {
      var quiet = p >= q.length && !rdA && !wrD && !errS;   // this cycle is the trailing idle one
      var p1 = wrD && !errS, p2 = errS, hready = p1 ? 0 : 1;
      var t = p < q.length ? q[p] : { k: 'I' }, note = '';
      if (p2 && cancel && t.k !== 'I') { note = 'cancel'; }
      var drv = note === 'cancel' ? { k: 'I' } : t;
      var av = drv.k !== 'I' && hready, ar = av && drv.k === 'R', aw = av && drv.k === 'W';
      if (drv.k !== 'I' && !hready) note = 'held';
      var o = { c: c, drv: drv, orig: t, note: note, hready: hready, hresp: (p1 || p2) ? 1 : 0, p1: p1, p2: p2, av: av, ar: ar, aw: aw,
        rdA: rdA, wrD: wrD, errS: errS, cen: ar ? 0 : 1, addr: drv.k !== 'I' ? (drv.a >> 2) : null,
        dout: rdA ? romWord(lastA) : null, hrdata: rdA ? romWord(lastA) : 0, readA: lastA };
      o.hclk = av || rdA || wrD || errS;
      out.push(o);
      if (note === 'cancel' || drv.k === 'I' || av) { if (p < q.length) p++; }
      var nErr = wrD && !errS ? 1 : 0;
      rdA = ar ? 1 : 0; wrD = aw ? 1 : 0; errS = nErr; if (ar) lastA = drv.a >> 2;
      c++;
      if (quiet) break;
    }
    return out;
  }

  function mount(root, opt) {
    addStyle();
    var S = { preset: 0, cyc: 0, cancel: 0, slots: [] }, R = null, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = 'arvro' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive AHB ROM controller timeline: reads and the two-cycle ERROR answer to a write');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">AHB ROM controller: a write gets an ERROR<small>the ROM is the only subordinate: hready_i = hreadyout_o</small></div></div>' +
      '<div class="row"><label>example <select name="preset" aria-label="Example sequence">' + PRESETS.map(function (p, i) { return '<option value="' + i + '">' + p.t + '</option>'; }).join('') + '</select></label>' +
      '<label><input type="checkbox" name="cancel"> manager cancels the transfer after an ERROR</label></div>' +
      '<div class="slots"></div><div class="wrap"><table></table></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">ahb_rom_controller &middot; write ERROR &middot; interactive on the documentation website</div>' :
        '<div class="bot"><button data-a="reset" aria-label="Back to cycle 0">&#x23EE;</button><button data-a="back" aria-label="Previous cycle">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div>');

    function run() { R = simulate(S.slots, S.cancel); if (S.cyc >= R.length) S.cyc = R.length - 1; }
    function loadPreset(i) {
      var P = PRESETS[i]; S.preset = i; S.cancel = P.cancel; S.slots = [];
      for (var k = 0; k < NS; k++) { var p = P.s[k]; S.slots.push(p ? { k: p[0], a: p[1] } : { k: 'I', a: 0 }); }
      S.cyc = 0; run();
    }
    function slotsUI() {
      var h = '';
      S.slots.forEach(function (s, i) {
        h += '<div class="slot" data-i="' + i + '"><b>transfer ' + (i + 1) + '</b><select name="k" aria-label="Transfer ' + (i + 1) + ' type"><option value="I">idle</option><option value="R">read</option><option value="W">write</option></select>' +
          '<input name="a" aria-label="Transfer ' + (i + 1) + ' byte address, hexadecimal" maxlength="2"></div>';
      });
      el.querySelector('.slots').innerHTML = h; sync();
    }
    function sync() {
      [].forEach.call(el.querySelectorAll('.slot'), function (d, i) {
        var s = S.slots[i]; d.querySelector('[name=k]').value = s.k; var a = d.querySelector('[name=a]'); a.value = hx(s.a, 2); a.disabled = s.k === 'I';
      });
      el.querySelector('[name=preset]').value = String(S.preset); el.querySelector('[name=cancel]').checked = !!S.cancel;
    }
    function cell(o, k) {
      var d = o.drv;
      switch (k) {
        case 'aph':
          if (o.note === 'cancel') return '<span class="z">idle<br><small>cancel</small></span>';
          return d.k === 'I' ? '<span class="z">idle</span>' : '<span class="' + d.k + '">' + d.k + ' ' + hx(d.a, 2) + '</span>' + (o.note === 'held' ? '<br><small class="z">held</small>' : '');
        case 'smp': return d.k === 'I' ? '<span class="z">&ndash;</span>' : o.av ? 'yes' : '<span class="E">no</span>';
        case 'rdy': return o.hready ? '1' : '<span class="E">0</span>';
        case 'rsp': return o.hresp ? '<span class="E">ERROR</span>' : '<span class="z">OKAY</span>';
        case 'hr': return o.rdA ? '<span class="R">0x' + hx(o.hrdata, 8) + '</span>' : '<span class="z">0</span>';
        case 'cen': return o.cen ? '<span class="z">1</span>' : '<b>0</b>';
        case 'ad': return o.addr === null ? '<span class="z">&ndash;</span>' : '<span class="' + (o.ar ? 'R' : 'z') + '">0x' + hx(o.addr, 2) + '</span>';
        case 'dout': return o.dout === null ? '<span class="z">&ndash;</span>' : '0x' + hx(o.dout, 8);
        case 'ra': return o.rdA ? '1' : '<span class="z">0</span>';
        case 'wd': return o.wrD ? '<span class="E">1</span>' : '<span class="z">0</span>';
        case 'es': return o.errS ? '<span class="E">1</span>' : '<span class="z">0</span>';
        case 'ce': return o.hclk ? '1' : '<span class="z">0</span>';
      }
      return '';
    }
    var ROWS = [['g', 'MANAGER'], ['aph', 'address phase'], ['smp', 'sampled?'], ['g', 'AHB RESPONSE'], ['rdy', 'hreadyout_o'], ['rsp', 'hresp_o'], ['hr', 'hrdata_o'],
      ['g', 'ROM PORT'], ['cen', 'rom_cen_o'], ['ad', 'rom_addr_o'], ['dout', 'rom_dout_i'],
      ['g', 'FLOPS'], ['ra', 'rd_active'], ['wd', 'wr_denied'], ['es', 'err_state'], ['ce', 'hclk_en_o']];
    function drawTable() {
      var h = '<caption class="vh">AHB ROM controller signals per cycle, up to cycle ' + S.cyc + '</caption><colgroup><col style="width:104px">' + R.map(function () { return '<col>'; }).join('') + '</colgroup><tr><th scope="col" class="l"><span class="vh">signal</span></th>';
      R.forEach(function (o) { h += '<th scope="col" class="' + (o.c === S.cyc ? 'cur' : '') + '">' + o.c + '</th>'; });
      h += '</tr>';
      ROWS.forEach(function (r) {
        if (r[0] === 'g') { h += '<tr class="g"><th scope="rowgroup" class="l">' + r[1] + '</th><td colspan="' + R.length + '"></td></tr>'; return; }
        h += '<tr><th scope="row" class="l">' + r[1] + '</th>';
        R.forEach(function (o) { h += '<td class="' + (o.c === S.cyc ? 'cur' : '') + '">' + (o.c <= S.cyc ? cell(o, r[0]) : '') + '</td>'; });
        h += '</tr>';
      });
      var tb = el.querySelector('table'); tb.style.minWidth = (104 + R.length * 80) + 'px'; tb.innerHTML = h;
      var wr = el.querySelector('.wrap'), cur = tb.querySelector('th.cur');
      if (cur && wr.scrollWidth > wr.clientWidth) wr.scrollLeft = Math.max(0, cur.offsetLeft - 104 - (wr.clientWidth - 104 - cur.offsetWidth) / 2);
    }
    function explain() {
      var o = R[S.cyc], d = o.drv, s = [];
      if (o.p1) s.push('<b>First ERROR cycle</b> of the write: <code>hresp_o</code> = ERROR with <code>hreadyout_o</code> low, so the data phase is extended by one cycle. Nothing reaches the ROM.');
      if (o.p2) s.push('<b>Second ERROR cycle</b>: <code>hresp_o</code> still ERROR, <code>hreadyout_o</code> back high, and the write ends. The two cycles give the manager time to react before the next transfer is committed.');
      if (o.note === 'held') s.push('The manager&rsquo;s next transfer (' + (d.k === 'R' ? 'read' : 'write') + ' 0x' + hx(d.a, 2) + ') is <b>not sampled</b>, because <code>hready_i</code> is low; the manager must hold it.');
      else if (o.note === 'cancel') s.push('The manager uses the ERROR to <b>cancel</b> the transfer it was holding: it drives IDLE, so nothing is sampled (it may issue the transfer again later).');
      else if (o.ar) s.push('<b>Read address phase</b> to 0x' + hx(d.a, 2) + ' sampled: <code>rom_cen_o</code> drops in this cycle and the word comes back in the next.');
      else if (o.aw) s.push('<b>Write address phase</b> to 0x' + hx(d.a, 2) + ' sampled: no ROM command; <code>wr_denied</code> is set at the edge and the ERROR starts in the next cycle' + (o.p2 ? ' (a fresh one: two ERRORs never merge)' : '') + '.');
      if (o.rdA) s.push('<code>hrdata_o</code> returns ROM word 0x' + hx(o.readA, 2) + ' with OKAY.');
      if (!s.length) s.push(o.hclk ? 'The last flop clears.' : 'Bus idle: no ROM command, <code>hclk_en_o</code> low.');
      return '<b>Cycle ' + S.cyc + '.</b> ' + s.join(' ');
    }
    function draw() {
      sync(); drawTable();
      var sy = el.querySelector('.say'), o = R[S.cyc]; sy.setAttribute('aria-live', timer ? 'off' : 'polite'); sy.innerHTML = explain(); sy.classList.toggle('err', !!o.hresp);
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (S.cyc >= R.length - 1) { stop(); draw(); return; } S.cyc++; draw(); timer = setTimeout(tick, 1600); }

    if (opt.record) {
      loadPreset(Math.min(opt.preset || 0, PRESETS.length - 1)); slotsUI();
      if (opt.count) root.setAttribute('data-count', R.length);
      S.cyc = Math.min(opt.frame || 0, R.length - 1); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (a === 'reset') { stop(); S.cyc = 0; }
      else if (a === 'back') { stop(); S.cyc = Math.max(0, S.cyc - 1); }
      else if (a === 'step') { stop(); S.cyc = Math.min(R.length - 1, S.cyc + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) S.cyc = R.length - 1; else { if (S.cyc >= R.length - 1) S.cyc = 0; tick(); return; } }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name'); stop();
      if (n === 'preset') { loadPreset(+t.value); draw(); return; }
      if (n === 'cancel') { S.cancel = t.checked ? 1 : 0; run(); draw(); return; }
      var d = t.closest('.slot'); if (!d) return;
      var s = S.slots[+d.getAttribute('data-i')];
      if (n === 'k') s.k = t.value;
      else if (n === 'a') { var v = parseInt(t.value, 16); if (!isNaN(v) && v >= 0 && v <= 0xFF) s.a = v; }
      run(); draw();
    });
    loadPreset(0); slotsUI(); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="rom-error"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, preset: +qs.preset || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
