/*
 * Interactive SDRAM banks and rows, for the arv_sdram_controller documentation
 * ("Address map", "Command engine").
 *
 * Mounts on every element with data-arv-anim="sdram-banks". Self-contained. Word
 * addresses split, from bit 0, into the column word (COL - 1 = 9 bits), the row
 * (13 bits) and the bank (2 bits), as with the reset geometry. Open-row policy, one open
 * row per bank: a word in the open row is a READ; in a closed bank, ACTIVE then READ; in
 * a bank with another row open, PRECHARGE, ACTIVE, READ. The delay to the data is shown
 * in memory-clock cycles from the default timings T_RP = T_RCD = T_CL = 3 (the
 * controller's own latency is in "Latency").
 *
 * Record mode (for the GIF on GitHub): ?record=1&preset=P&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';
  var CW = 9, RW = 13, T_RP = 3, T_RCD = 3, T_CL = 3;
  function split(a) { return { col: a & ((1 << CW) - 1), row: (a >> CW) & ((1 << RW) - 1), bank: (a >> (CW + RW)) & 3 }; }
  function hx(v, d) { return '0x' + (v >>> 0).toString(16).toUpperCase().padStart(d || 6, '0'); }

  var PRESETS = {
    stream: { name: 'Stream through one row', hint: 'Consecutive words stay in one bank and row: one ACTIVE, then every word is a row hit.',
      seq: [0x000040, 0x000041, 0x000042, 0x000043, 0x000044, 0x000045, 0x000046, 0x000047] },
    banks: { name: 'Code, data and a frame buffer', hint: 'Regions far apart fall in different banks, so each keeps its own row open.',
      seq: [0x000100, 0x400200, 0x800300, 0x000101, 0x400201, 0x800301, 0x000102, 0x400202, 0x800302] },
    conflict: { name: 'Two regions in one bank', hint: 'Two rows of the same bank used in turn: every access closes one row and opens the other.',
      seq: [0x000100, 0x002100, 0x000101, 0x002101, 0x000102, 0x002102] }
  };

  function timeline(seq) {
    var open = [-1, -1, -1, -1], out = [{ open: open.slice(), tot: 0, n: { hit: 0, closed: 0, conflict: 0 } }], tot = 0, n = { hit: 0, closed: 0, conflict: 0 };
    seq.forEach(function (a, i) {
      var f = split(a), kind, cmds, cyc;
      if (open[f.bank] === f.row) { kind = 'hit'; cmds = ['READ']; cyc = T_CL; }
      else if (open[f.bank] < 0) { kind = 'closed'; cmds = ['ACTIVE', 'READ']; cyc = T_RCD + T_CL; }
      else { kind = 'conflict'; cmds = ['PRECHARGE', 'ACTIVE', 'READ']; cyc = T_RP + T_RCD + T_CL; }
      var was = open[f.bank]; open[f.bank] = f.row; tot += cyc; n[kind]++;
      out.push({ i: i, a: a, f: f, kind: kind, cmds: cmds, cyc: cyc, was: was, open: open.slice(), tot: tot, n: JSON.parse(JSON.stringify(n)) });
    });
    return out;
  }

  var CSS = [
    '.arvb{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);--c-ok:#4ade80;--c-ko:#f87171;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvb *{box-sizing:border-box}',
    '.arvb code{font:12.5px ui-monospace,Menlo,monospace;background:var(--c-card);padding:1px 5px;border-radius:4px}',
    '.arvb .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvb .ttl{font-weight:700;font-size:15px}.arvb .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvb button,.arvb select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvb button{cursor:pointer}',
    '.arvb .addr{display:flex;gap:14px;align-items:center;flex-wrap:wrap;margin-bottom:12px;min-height:46px}',
    '.arvb .addr .a{font:600 17px ui-monospace,Menlo,monospace}.arvb .addr .lb{font-size:11px;color:var(--c-mu)}',
    '.arvb .fld{display:inline-block;padding:3px 8px;border-radius:6px;font:12.5px ui-monospace,Menlo,monospace;margin-right:4px}',
    '.arvb .fb{background:rgba(240,127,46,.2);color:#f0a46e}.arvb .fr{background:rgba(124,192,234,.2);color:var(--blue,#7cc0ea)}.arvb .fc{background:rgba(217,180,143,.18);color:var(--tan,#d9b48f)}',
    '.arvb .banks{display:grid;grid-template-columns:repeat(4,1fr);gap:8px}',
    '.arvb .bank{border:1px solid var(--c-line);border-radius:10px;padding:8px 10px;background:var(--c-card);font-size:12.5px}',
    '.arvb .bank b{display:block;font-size:11px;letter-spacing:.1em;color:var(--c-mu)}.arvb .bank .rw{font:14px ui-monospace,Menlo,monospace}',
    '.arvb .bank.cur{border-color:var(--orange,#f07f2e)}.arvb .bank.hit{box-shadow:0 0 0 2px rgba(74,222,128,.35)}.arvb .bank.conflict{box-shadow:0 0 0 2px rgba(248,113,113,.35)}',
    '.arvb .cmds{display:flex;gap:6px;align-items:center;flex-wrap:wrap;margin:12px 0 4px;min-height:30px}',
    '.arvb .cmd{font:600 12px ui-monospace,Menlo,monospace;padding:4px 10px;border-radius:6px;border:1px solid}',
    '.arvb .cmd.PRECHARGE{color:#f87171;border-color:#f87171}.arvb .cmd.ACTIVE{color:#f0a46e;border-color:#f0a46e}.arvb .cmd.READ{color:#4ade80;border-color:#4ade80}',
    '.arvb .cyc{color:var(--c-mu);font-size:12.5px}',
    '.arvb .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--blue,#7cc0ea);background:var(--c-card);border-radius:0 8px 8px 0;min-height:48px}',
    '.arvb .log{display:flex;gap:3px;flex-wrap:wrap;min-height:22px;margin-top:6px}',
    '.arvb .log span{font:10.5px ui-monospace,Menlo,monospace;padding:1px 5px;border-radius:4px;border:1px solid var(--c-line)}',
    '.arvb .log span.hit{color:var(--c-ok)}.arvb .log span.closed{color:#f0a46e}.arvb .log span.conflict{color:var(--c-ko)}.arvb .log span.now{border-color:var(--c-fg)}',
    '.arvb .tally{color:var(--c-mu);font-size:12.5px;margin-top:6px}.arvb .tally b{color:var(--c-fg)}',
    '.arvb .bot{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;justify-content:space-between;margin-top:8px}',
    '.arvb .ctl{display:flex;gap:6px;align-items:center}.arvb .hint{color:var(--c-mu);font-size:12.5px;margin-top:6px}',
    '.arvb .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvb.rec{border-radius:0;border:0}',
    '@media (max-width:640px){.arvb .banks{grid-template-columns:repeat(2,1fr)}}',
    '.arvb :focus-visible{outline:2px solid var(--blue,#7cc0ea);outline-offset:2px}.arvb .seg button:focus-visible{outline-offset:-3px}',
    '.arvb .sr{position:absolute;width:1px;height:1px;overflow:hidden;clip:rect(0 0 0 0);white-space:nowrap}',
    '@media (prefers-reduced-motion:reduce){.arvb,.arvb *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvb-style')) return;
    var s = document.createElement('style'); s.id = 'arvb-style'; s.textContent = CSS; document.head.appendChild(s);
  }

  function mount(root, opt) {
    addStyle();
    var preset = PRESETS[opt.preset] ? opt.preset : 'banks', tl, pos = 0, timer = null;
    var el = document.createElement('div'); el.className = 'arvb' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'SDRAM banks and rows, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    var opts = ''; for (var p in PRESETS) opts += '<option value="' + p + '">' + PRESETS[p].name + '</option>';
    el.innerHTML = '<div class="top"><div class="ttl">SDRAM banks and rows<small>open-row policy, one open row per bank</small></div>' + (opt.record ? '' : '<select class="pre" aria-label="scenario">' + opts + '</select>') + '</div>' +
      '<div class="addr"></div><div class="banks"></div><div class="cmds"></div><div class="say" aria-live="polite"></div><div class="logw"></div>' +
      (opt.record ? '<div class="foot">arv_sdram_controller &middot; interactive on the documentation website</div>' :
      '<div class="bot"><div class="ctl"><button data-a="reset" title="Restart" aria-label="Restart">&#x23EE;</button><button data-a="back" title="Step back" aria-label="Step back">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div></div><div class="hint"></div>');
    function rebuild() { tl = timeline(PRESETS[preset].seq); pos = 0; }
    function draw() {
      var st = tl[pos], f = st.f;
      el.querySelector('.addr').innerHTML = f ? '<div><div class="lb">word address</div><div class="a">' + hx(st.a) + '</div></div><div><span class="fld fb">bank ' + f.bank + '</span><span class="fld fr">row ' + hx(f.row, 4) + '</span><span class="fld fc">column word ' + hx(f.col, 3) + '</span></div>'
        : '<div class="lb">Word addresses split into column word (9 bits), row (13 bits) and bank (2 bits), from bit 0. All banks start closed.</div>';
      var h = '';
      for (var b = 0; b < 4; b++) {
        var cur = f && f.bank === b;
        h += '<div class="bank' + (cur ? ' cur ' + st.kind : '') + '"><b>BANK ' + b + '</b><span class="rw">' + (st.open[b] < 0 ? 'closed' : (cur ? 'now open: ' : '') + 'row ' + hx(st.open[b], 4)) + '</span></div>';
      }
      el.querySelector('.banks').innerHTML = h;
      el.querySelector('.cmds').innerHTML = f ? st.cmds.map(function (c) { return '<span class="cmd ' + c + '">' + c + '</span>'; }).join('<span class="cyc">&rarr;</span>') + '<span class="cyc">&nbsp;' + st.cyc + ' memory cycles to the data</span>' : '';
      var say;
      if (!f) say = 'Press <b>Step</b> or <b>Play</b>. ' + PRESETS[preset].hint;
      else if (st.kind === 'hit') say = 'Bank ' + f.bank + ' already has row ' + hx(f.row, 4) + ' open: a <b class="ok" style="color:#4ade80">row hit</b>, just a READ. The data come T_CL = ' + T_CL + ' cycles later.';
      else if (st.kind === 'closed') say = 'Bank ' + f.bank + ' is closed: ACTIVE opens row ' + hx(f.row, 4) + ', and the READ follows T_RCD = ' + T_RCD + ' cycles later. The row then stays open.';
      else say = 'Bank ' + f.bank + ' has row ' + hx(st.was, 4) + ' open, not ' + hx(f.row, 4) + ': a <b style="color:#f87171">row conflict</b>. PRECHARGE closes it (T_RP = ' + T_RP + '), ACTIVE opens the new row (T_RCD = ' + T_RCD + '), then the READ.';
      el.querySelector('.say').innerHTML = say;
      var lg = '<div class="log">';
      tl.slice(1, pos + 1).forEach(function (t, i) { lg += '<span class="' + t.kind + (i === pos - 1 ? ' now' : '') + '">' + hx(t.a) + ' ' + t.kind + '</span>'; });
      el.querySelector('.logw').innerHTML = lg + '</div><div class="tally"><b>' + st.n.hit + '</b> hits, <b>' + st.n.closed + '</b> opens, <b>' + st.n.conflict + '</b> conflicts &middot; command-to-data delays summed: <b>' + st.tot + '</b> memory cycles</div>';
      var hn = el.querySelector('.hint'); if (hn) hn.textContent = pos ? PRESETS[preset].hint : '';
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (pos >= tl.length - 1) { stop(); draw(); return; } pos++; draw(); timer = setTimeout(tick, 1800); }
    rebuild();
    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', tl.length);
      pos = Math.max(0, Math.min(opt.frame || 0, tl.length - 1)); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (a === 'reset') { stop(); pos = 0; } else if (a === 'back') { stop(); pos = Math.max(0, pos - 1); } else if (a === 'step') { stop(); pos = Math.min(tl.length - 1, pos + 1); }
      else if (a === 'play') { if (timer) stop(); else { if (pos >= tl.length - 1) pos = 0; tick(); return; } }
      draw();
    });
    var sel = el.querySelector('.pre'); sel.value = preset;
    sel.addEventListener('change', function () { stop(); preset = sel.value; rebuild(); draw(); });
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="sdram-banks"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, preset: qs.preset, frame: +qs.frame || 0, count: !!qs.count } : { preset: root.getAttribute('data-preset') || 'banks' });
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
