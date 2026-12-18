/*
 * Interactive AHB-to-APB transfer, for the ahb_apb_bridge documentation ("Operation").
 *
 * Mounts on every element with data-arv-anim="apb-bridge". Self-contained. One AHB
 * transfer crosses the bridge, cycle by cycle. The waveform is computed from the RTL's
 * own equations on the default map (completer 0 at 0x000, completer 1 at 0x100, 256 bytes
 * each, in a 4 KB window):
 *  - state: IDLE -> SETUP -> ACCESS (n + 1 cycles) -> DONE, or -> ERR1 -> ERR2;
 *    a transfer the bridge rejects (no completer, wider than a word, misaligned) goes
 *    IDLE -> ERR1 -> ERR2 with no APB transfer;
 *  - HREADYOUT is high in IDLE, DONE and ERR2, HRESP in ERR1 and ERR2, both from flops;
 *  - PSEL in SETUP and ACCESS, PENABLE in ACCESS; PREADY, PSLVERR and PRDATA count only
 *    in ACCESS; PADDR, PWRITE and PSTRB load with every taken address phase, a rejected
 *    one included; PSTRB is 0 for reads; PWDATA is HWDATA;
 *  - HRDATA loads PRDATA when a read ends without PSLVERR, clears when an ERROR starts,
 *    holds otherwise.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N; &count=1 writes the number of
 * frames into data-count.
 */
(function () {
  'use strict';
  var P = 'arvapb';
  var CSS = [
    '.P{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);--c-ok:#4ade80;--c-err:#f87171;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.P *{box-sizing:border-box}',
    '.P .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.P .ttl{font-weight:700;font-size:15px}.P .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.P .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px;min-height:30px}',
    '.P .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.P button,.P select{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.P button{cursor:pointer}.P .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.P .seg button:last-child{border-right:0}',
    '.P .seg button.on{background:var(--c-ac);color:#0b0f17;font-weight:600}',
    '.P button:focus-visible,.P select:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.P .state{font:700 13px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.P svg{display:block;max-width:100%;height:auto}.P .pic{overflow-x:auto}.P .pic:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '@media (max-width:640px){.P .pic svg{min-width:640px}}',
    '.P .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:88px}',
    '.P .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}',
    '.P .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.P.rec{border-radius:0;border:0}'
  ].join('').replace(/\.P/g, '.' + P);
  function addStyle() {
    if (document.getElementById(P + '-style')) return;
    var s = document.createElement('style'); s.id = P + '-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  var MONO = 'ui-monospace,Menlo,monospace', SANS = 'Inter,system-ui,sans-serif';
  var NCOL = 10;

  /* default map: completer 0 at 0x000, completer 1 at 0x100, SLV_AW = 8 each, ADDRW = 12 */
  var CASES = {
    ok:     { addr: 0x104, size: 2, lab: 'completer answers OKAY' },
    slverr: { addr: 0x104, size: 2, lab: 'completer answers PSLVERR' },
    unmap:  { addr: 0x200, size: 2, lab: 'address no completer decodes' },
    misal:  { addr: 0x102, size: 2, lab: 'word at a misaligned address' },
    wide:   { addr: 0x100, size: 3, lab: 'HSIZE wider than a word' },
    idle:   { addr: 0x104, size: 2, lab: 'HTRANS IDLE (no transfer)' }
  };
  var ST = ['IDLE', 'SETUP', 'ACCESS', 'DONE', 'ERR1', 'ERR2'];
  function h3(v) { return '0x' + v.toString(16).toUpperCase().padStart(3, '0'); }

  /* One AHB transfer presented in cycle 0, HSEL high, HREADY = the bridge's HREADYOUT. */
  function simulate(o) {
    var cs = CASES[o.cs], rd = !o.wr, out = [];
    var state = 0, sel = 0, addr = null, write = null, strb = null, rdata = 'old', acc = 0;
    var a = cs.addr, sz = cs.size, s10 = sz & 3;
    var aSel = [((a & 0xF00) === 0x000) ? 1 : 0, ((a & 0xF00) === 0x100) ? 1 : 0];
    var misal = (s10 === 1 && (a & 1)) || (s10 === 2 && (a & 3));
    var bad = !(aSel[0] || aSel[1]) || (sz & 4) || s10 === 3 || misal;
    var b = a & 3, mask = [0, 1, 2, 3].map(function (i) {
      return (s10 === 0 && b === i) || (s10 === 1 && ((i >> 1) === ((a >> 1) & 1))) || s10 === 2 ? 1 : 0;
    });
    var strbStr = o.wr ? mask.reverse().join('') : '0000';
    var dphOpen = false, ended = false;
    for (var c = 0; c < NCOL; c++) {
      var open = state === 0 || state === 3 || state === 5;
      var htrans = (c === 0 && o.cs !== 'idle') ? 'NONSEQ' : 'IDLE';
      var aph = open && htrans === 'NONSEQ';
      var pready = state === 2 ? (acc >= o.n ? 1 : 0) : 'x';
      var rspEn = state === 2 && pready === 1;
      var rspErr = rspEn && o.cs === 'slverr';
      var r = {
        c: c, st: ST[state], htrans: htrans, haddr: c === 0 ? h3(a) : 'x', hwrite: c === 0 ? (o.wr ? 1 : 0) : 'x',
        hsize: c === 0 ? ['byte', 'half', 'word', 'dword'][sz] : 'x',
        hwdata: (o.wr && dphOpen) ? 'D' : 'x',
        hreadyout: open ? 1 : 0, hresp: (state === 4 || state === 5) ? 1 : 0, hrdata: rdata,
        psel: (state === 1 || state === 2) && sel ? 1 : 0, penable: state === 2 ? 1 : 0,
        paddr: addr === null ? 'prev' : addr, pwrite: write === null ? 'prev' : write ? '1 write' : '0 read', pstrb: strb === null ? 'prev' : strb,
        pready: pready, pslverr: rspEn ? (rspErr ? 1 : 0) : 'x',
        prdata: rspEn && !rspErr && rd ? 'R' : 'x',
        aph: aph, bad: aph && bad, acc: acc, rspEn: rspEn, rspErr: rspErr, sel: sel
      };
      if (state === 2 && !rspEn) r.wait = true;
      out.push(r);
      /* next state, as in the RTL's priority ternary */
      var nxt = (open && aph) ? (bad ? 4 : 1) : open ? 0 : state === 1 ? 2 : (state === 2 && rspEn) ? (rspErr ? 4 : 3) : state === 2 ? 2 : state === 4 ? 5 : 0;
      if (open && aph) { sel = bad ? 0 : (aSel[1] ? 2 : 1); addr = h3(a); write = o.wr ? 1 : 0; strb = strbStr; }
      if (rspEn && !rspErr && rd) rdata = 'R';
      if ((open && aph && bad) || rspErr) rdata = '0';
      if (aph) dphOpen = true; else if (open && dphOpen) { dphOpen = false; ended = true; }
      acc = (nxt === 2 && state === 2) ? acc + 1 : 0;
      state = nxt;
    }
    return { cyc: out, bad: bad, ws: out.filter(function (x) { return !x.hreadyout; }).length };
  }

  var REC = [];
  [['ok', 0, 2], ['slverr', 1, 0], ['unmap', 0, 0]].forEach(function (t) {
    var n = simulate({ cs: t[0], wr: t[1], n: t[2] }).cyc.length;
    var last = 0; simulate({ cs: t[0], wr: t[1], n: t[2] }).cyc.forEach(function (x, i) { if (x.st !== 'IDLE' || i === 0) last = i; });
    for (var i = 0; i <= Math.min(n - 1, last + 1); i++) REC.push([t[0], t[1], t[2], i]);
  });

  function mount(root, opt) {
    addStyle();
    var S = { cs: 'ok', wr: 0, n: 2, at: 0 }, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = P + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive AHB to APB bridge transfer, cycle by cycle');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">One AHB transfer through the bridge<small>PCLK = HCLK &middot; default map: completer 0 at 0x000, completer 1 at 0x100</small></div><span class="state"></span></div>' +
      '<div class="row"><span>direction<span class="seg" data-g="wr"><button data-v="0">Read</button><button data-v="1">Write</button></span></span>' +
      '<label>completer wait states <select name="n" aria-label="Completer wait states: PREADY low cycles in ACCESS"><option>0</option><option>1</option><option>2</option><option>3</option></select></label>' +
      '<label>case <select name="cs" aria-label="Transfer case"></select></label></div>' +
      '<div class="pic" tabindex="0" role="region" aria-label="Waveform, scrolls sideways on narrow screens"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">ahb_apb_bridge &middot; one transfer, cycle by cycle &middot; interactive on the documentation website</div>' :
        '<div class="bot"><button data-a="reset" aria-label="Back to the first cycle">&#x23EE;</button><button data-a="back" aria-label="Previous cycle">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div>');
    var csSel = el.querySelector('[name=cs]');
    csSel.innerHTML = Object.keys(CASES).map(function (k) { return '<option value="' + k + '">' + CASES[k].lab + '</option>'; }).join('');
    function col(n, fb) { var v = getComputedStyle(el).getPropertyValue(n).trim(); return v || fb; }
    function lastCycle(sim) { var l = 0; sim.cyc.forEach(function (x, i) { if (x.st !== 'IDLE' || i === 0) l = i; }); return Math.min(sim.cyc.length - 1, l + 1); }

    function svg(sim) {
      var W = 760, LX = 118, cw = (W - LX - 8) / NCOL, RH = 21, GH = 18, y = 22;
      var cF = col('--c-fg', '#e6eaf2'), cM = col('--c-mu', '#9aa6bd'), cA = col('--c-ac', '#7cc0ea'), cO = col('--c-or', '#f07f2e'),
        cT = col('--c-tan', '#d9b48f'), cL = col('--c-line', '#2a3a57'), cG = col('--c-ok', '#4ade80'), cE = col('--c-err', '#f87171');
      var cyc = sim.cyc, at = S.at, X = function (i) { return LX + i * cw; };
      var rows = [
        ['state', 'bus', 'st'], ['g', 'AHB'],
        ['htrans_i', 'bus', 'htrans'], ['haddr_i', 'bus', 'haddr'], ['hwrite_i', 'bit', 'hwrite'], ['hsize_i', 'bus', 'hsize'], ['hwdata_i', 'bus', 'hwdata'],
        ['hreadyout_o', 'bit', 'hreadyout'], ['hresp_o', 'bit', 'hresp'], ['hrdata_o', 'bus', 'hrdata'],
        ['g', 'APB'],
        ['psel_o[1]', 'bit', 'psel'], ['penable_o', 'bit', 'penable'], ['paddr_o', 'bus', 'paddr'], ['pwrite_o', 'bus', 'pwrite'], ['pstrb_o', 'bus', 'pstrb'],
        ['pready_i[1]', 'bit', 'pready'], ['pslverr_i[1]', 'bit', 'pslverr'], ['prdata_i[1]', 'bus', 'prdata']
      ];
      var H = y + rows.reduce(function (s, r) { return s + (r[0] === 'g' ? GH : RH); }, 0) + 6;
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" role="img" aria-label="Waveform of the transfer, cycles 0 to ' + at + '">';
      for (var i = 0; i < NCOL; i++) {
        if (i <= at && !cyc[i].hreadyout) s += '<rect x="' + X(i) + '" y="16" width="' + cw + '" height="' + (H - 18) + '" fill="' + cA + '" opacity="0.10"/>';
        s += '<text x="' + (X(i) + cw / 2) + '" y="12" text-anchor="middle" fill="' + (i === at ? cT : cM) + '" font-size="10.5" font-family="' + MONO + '">' + i + '</text>';
        s += '<line x1="' + X(i) + '" y1="16" x2="' + X(i) + '" y2="' + (H - 2) + '" stroke="' + cL + '" stroke-width="0.6" stroke-dasharray="2 3"/>';
      }
      s += '<rect x="' + X(at) + '" y="15" width="' + cw + '" height="' + (H - 16) + '" fill="none" stroke="' + cT + '" stroke-width="1.4" rx="3"/>';
      s += '<text x="8" y="12" fill="' + cM + '" font-size="10.5" font-family="' + SANS + '">HCLK cycle</text>';
      rows.forEach(function (r) {
        if (r[0] === 'g') {
          s += '<text x="8" y="' + (y + 13) + '" fill="' + cT + '" font-size="11" font-weight="700" font-family="' + SANS + '">' + r[1] + '</text>';
          s += '<line x1="40" y1="' + (y + 9) + '" x2="' + (W - 8) + '" y2="' + (y + 9) + '" stroke="' + cL + '" stroke-width="1"/>';
          y += GH; return;
        }
        var apb = ['psel', 'penable', 'paddr', 'pwrite', 'pstrb', 'pready', 'pslverr', 'prdata'].indexOf(r[2]) >= 0, inp = r[0].indexOf('_i') > 0;
        var lc = r[2] === 'st' ? cT : (inp ? cM : cF), wc = apb ? cO : cA;
        s += '<text x="8" y="' + (y + 14) + '" fill="' + lc + '" font-size="11" font-family="' + MONO + '">' + r[0] + '</text>';
        var t = y + 4, b = y + 16, m = (t + b) / 2;
        if (r[1] === 'bit') {
          var prev = null;
          for (var k = 0; k <= at; k++) {
            var v = cyc[k][r[2]], x0 = X(k), x1 = X(k + 1);
            if (v === 'x') { s += '<rect x="' + (x0 + 1) + '" y="' + t + '" width="' + (cw - 2) + '" height="' + (b - t) + '" fill="' + cM + '" opacity="0.16"/>'; prev = null; continue; }
            var yy = v ? t : b, hi = (r[2] === 'hresp' || r[2] === 'pslverr') && v ? cE : wc;
            s += '<path d="' + (prev === null || prev === v ? 'M' + x0 + ',' + yy : 'M' + x0 + ',' + (prev ? t : b) + 'L' + x0 + ',' + yy) + 'L' + x1 + ',' + yy + '" fill="none" stroke="' + hi + '" stroke-width="2"/>';
            prev = v;
          }
        } else {
          var k0 = 0;
          while (k0 <= at) {
            var v0 = cyc[k0][r[2]], k1 = k0;
            while (k1 + 1 <= at && cyc[k1 + 1][r[2]] === v0 && r[2] !== 'st') k1++;
            var xa = X(k0) + 1, xb = X(k1 + 1) - 1;
            if (v0 === 'x') {
              s += '<rect x="' + xa + '" y="' + t + '" width="' + (xb - xa) + '" height="' + (b - t) + '" fill="' + cM + '" opacity="0.16"/>';
            } else {
              var lab = String(v0), fc = wc, tc = cF;
              if (r[2] === 'hrdata') { lab = v0 === 'R' ? 'PRDATA' : v0 === '0' ? '0' : 'previous'; tc = v0 === 'old' ? cM : cF; }
              if (r[2] === 'prdata') lab = 'rd data';
              if (r[2] === 'hwdata') lab = 'write data (held)';
              if (r[2] === 'paddr' || r[2] === 'pstrb' || r[2] === 'pwrite') { if (v0 === 'prev') { lab = 'previous'; tc = cM; } }
              if (r[2] === 'st') { fc = v0 === 'ERR1' || v0 === 'ERR2' ? cE : v0 === 'DONE' ? cG : v0 === 'IDLE' ? cM : cT; }
              if (r[2] === 'htrans' && v0 === 'IDLE') tc = cM;
              s += '<path d="M' + (xa + 4) + ',' + t + 'L' + (xb - 4) + ',' + t + 'L' + xb + ',' + m + 'L' + (xb - 4) + ',' + b + 'L' + (xa + 4) + ',' + b + 'L' + xa + ',' + m + 'Z" fill="' + fc + '" fill-opacity="0.13" stroke="' + fc + '" stroke-width="1.3"/>';
              var maxc = Math.floor((xb - xa - 8) / 6.4);
              if (lab.length > maxc) lab = lab.slice(0, Math.max(1, maxc - 1)) + '…';
              s += '<text x="' + ((xa + xb) / 2) + '" y="' + (m + 3.8) + '" text-anchor="middle" fill="' + tc + '" font-size="10.5" font-family="' + MONO + '">' + lab + '</text>';
            }
            k0 = k1 + 1;
          }
        }
        y += RH;
      });
      return s + '</svg>';
    }

    function say(sim) {
      var r = sim.cyc[S.at], cs = CASES[S.cs], n = S.n, rd = !S.wr, k = r.c;
      var dir = rd ? 'read' : 'write';
      if (S.cs === 'idle') return k === 0 ? '<b>Cycle 0.</b> <code>HTRANS</code> is IDLE: not a transfer. The bridge answers with a zero-wait OKAY (<code>HREADYOUT</code> stays high), starts no APB transfer and keeps its attribute registers.' :
        '<b>Cycle ' + k + '.</b> Nothing happens: IDLE and BUSY start nothing, on AHB or on APB. <b>0 AHB wait states.</b>';
      if (k === 0) {
        var why = S.cs === 'unmap' ? 'No completer window holds ' + h3(cs.addr) + ': the bridge will answer ERROR without an APB transfer.' :
          S.cs === 'misal' ? 'A word whose <code>HADDR[1:0]</code> is not 0 is misaligned: the bridge will answer ERROR without an APB transfer.' :
          S.cs === 'wide' ? '<code>HSIZE</code> = 3 (a double-word) is wider than the 32-bit APB: the bridge will answer ERROR without an APB transfer.' :
          'Completer 1 decodes it (window 0x100&ndash;0x1FF), the size is a word and the address is aligned: accepted.';
        return '<b>Cycle 0, AHB address phase.</b> <code>HSEL</code>, <code>HREADY</code> and <code>HTRANS</code> NONSEQ: the bridge takes a ' + (S.cs === 'wide' ? 'double-word' : 'word') + ' ' + dir + ' at ' + h3(cs.addr) +
          '. In this same cycle it decodes the completer and checks size and alignment. ' + why + ' At the clock edge, address, direction, strobes and protection go into the attribute register.';
      }
      if (r.st === 'SETUP') return '<b>Cycle ' + k + ', APB SETUP.</b> <code>PSEL</code> rises for completer 1, <code>PENABLE</code> is low; <code>PADDR</code>, <code>PWRITE</code> and <code>PSTRB</code> come from the attribute register' +
        (rd ? ' (<code>PSTRB</code> is 0 for a read).' : ', and <code>PWDATA</code> is <code>HWDATA</code> itself: the manager holds it while <code>HREADYOUT</code> is low.') +
        ' On AHB this is the first cycle of the data phase, and <code>HREADYOUT</code> is low: wait state 1.';
      if (r.st === 'ACCESS' && !r.rspEn) return '<b>Cycle ' + k + ', APB ACCESS.</b> <code>PENABLE</code> is high. The completer holds <code>PREADY</code> low (wait state ' + (r.acc + 1) + ' of ' + n +
        '): the bridge stays in ACCESS with every APB signal stable, and the AHB data phase gets one more wait state.';
      if (r.st === 'ACCESS' && r.rspErr) return '<b>Cycle ' + k + ', APB ACCESS ends with an error.</b> <code>PREADY</code> is high with <code>PSLVERR</code>. The bridge samples them at this edge; <code>HREADYOUT</code> stays low in this cycle, because the AHB response only ever comes from flops. Next: the two-cycle ERROR, with <code>HRDATA</code> cleared to 0.';
      if (r.st === 'ACCESS') return '<b>Cycle ' + k + ', APB ACCESS ends.</b> <code>PREADY</code> is high: the APB transfer completes at this edge' +
        (rd ? ' and the bridge loads <code>PRDATA</code> into its read data register.' : '; the completer takes <code>PWDATA</code>. The write is not posted: the AHB manager has been waiting for this answer.') +
        ' <code>HREADYOUT</code> is still low: <code>PREADY</code> never reaches the AHB side in the same cycle, so it costs one more cycle and keeps slow completers off the AHB return path.';
      if (r.st === 'DONE') return '<b>Cycle ' + k + ', DONE.</b> <code>HREADYOUT</code> high, <code>HRESP</code> OKAY' + (rd ? ', <code>HRDATA</code> holds the read data' : '; <code>HRDATA</code> keeps the previous read data, a write does not change it') +
        '. The data phase ends here. A next address phase presented in this cycle is taken in it: back-to-back transfers need no idle cycle. <b>' + sim.ws + ' AHB wait states = ' + n + ' completer wait states + 2.</b>';
      if (r.st === 'ERR1') return '<b>Cycle ' + k + ', ERR1.</b> <code>HREADYOUT</code> low with <code>HRESP</code> high: the first cycle of the two-cycle ERROR response, which gives the manager time to cancel its next transfer. <code>HRDATA</code> is 0.' +
        (sim.bad ? ' No APB transfer started: <code>PSEL</code> stayed low, while <code>PADDR</code>, <code>PWRITE</code> and <code>PSTRB</code> took the rejected address phase.' : '');
      if (r.st === 'ERR2') return '<b>Cycle ' + k + ', ERR2.</b> <code>HREADYOUT</code> and <code>HRESP</code> high: the manager takes the error (an aRVern hart as a resumable NMI with the address in <code>marv_eaddr</code>). A next address phase can be taken in this cycle. <b>' +
        sim.ws + ' AHB wait state' + (sim.ws > 1 ? 's' : '') + (sim.bad ? ', raised by the bridge.' : ' = ' + n + ' completer wait states + 3.') + '</b>' +
        (sim.bad ? ' No completer saw anything.' : ' The completer may have acted on the failed ' + dir + ': its own document says what it does.');
      return '<b>Cycle ' + k + ', IDLE.</b> Back to idle. <code>PADDR</code>, <code>PWRITE</code> and <code>PSTRB</code> keep their value until the next address phase; <code>HRDATA</code> keeps its value until the next read or ERROR.';
    }

    function draw() {
      [].forEach.call(el.querySelectorAll('.seg'), function (g) {
        var k = g.getAttribute('data-g');
        [].forEach.call(g.querySelectorAll('button'), function (b) { var on = String(S[k]) === b.getAttribute('data-v'); b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false'); });
      });
      el.querySelector('[name=n]').value = String(S.n); csSel.value = S.cs;
      var sim = simulate({ cs: S.cs, wr: S.wr, n: S.n });
      S.at = Math.min(S.at, NCOL - 1);
      el.querySelector('.pic').innerHTML = svg(sim);
      el.querySelector('.say').innerHTML = say(sim);
      var wsSoFar = sim.cyc.slice(0, S.at + 1).filter(function (x) { return !x.hreadyout; }).length;
      el.querySelector('.state').textContent = sim.cyc[S.at].st + ' · AHB wait states: ' + wsSoFar;
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function endAt() { return lastCycle(simulate({ cs: S.cs, wr: S.wr, n: S.n })); }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } el.querySelector('.say').setAttribute('aria-live', 'polite'); }
    function tick() { if (S.at >= endAt()) { stop(); draw(); return; } S.at++; el.querySelector('.say').setAttribute('aria-live', 'off'); draw(); timer = setTimeout(tick, 1300); }

    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', REC.length);
      var r = REC[Math.min(opt.frame || 0, REC.length - 1)];
      S.cs = r[0]; S.wr = r[1]; S.n = r[2]; S.at = r[3]; draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var g = b.parentNode.getAttribute('data-g'), a = b.getAttribute('data-a');
      if (g === 'wr') { stop(); S.wr = +b.getAttribute('data-v'); }
      else if (a === 'reset') { stop(); S.at = 0; }
      else if (a === 'back') { stop(); S.at = Math.max(0, S.at - 1); }
      else if (a === 'step') { stop(); S.at = Math.min(endAt(), S.at + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) S.at = endAt(); else { if (S.at >= endAt()) S.at = 0; tick(); return; } }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name');
      stop();
      if (n === 'n') S.n = +t.value;
      else if (n === 'cs') S.cs = t.value;
      S.at = endAt();
      draw();
    });
    S.at = endAt(); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="apb-bridge"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
