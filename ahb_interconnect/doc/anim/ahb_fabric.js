/*
 * Interactive generic AHB-Lite fabric, for the ahb_interconnect documentation ("Operation").
 *
 * Mounts on every element with data-arv-anim="ahb-fabric". Self-contained. Two managers on
 * ahb_interconnect_generic, cycle by cycle, computed from the RTL's equations:
 *  - ahb_manager_if: m_hready_o = dph_ongoing ? bus HREADYOUT : aph_pending ? 0 : 1; an
 *    address phase not granted (or presented while the bus is stalled) is cached and
 *    replayed when granted; m_request_o = (aph_valid | aph_pending) & bus HREADYOUT;
 *    m_hrdata_o / m_hresp_o are gated by dph_ongoing;
 *  - ahb_subordinate_mux: HSEL straight from the decoder, latched on the address phase to
 *    route HREADYOUT / HRESP / HRDATA back; HTRANS IDLE unless a granted address phase;
 *  - ahb_default_subordinate: selected when the decoder one-hot is all zero, answers the
 *    two-cycle ERROR (HREADYOUT low + HRESP, then HREADYOUT high + HRESP);
 *  - the arbiter and the decoder are the integrator's. Shown: a round-robin arbiter like
 *    the bench reference (M0 first after reset, every grant moves the priority on) and
 *    the bench's example map. Subordinates have registered HREADYOUT; ROM and SRAM answer
 *    with no wait state, the peripherals with the chosen number.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N; &count=1 writes the number of
 * frames into data-count.
 */
(function () {
  'use strict';
  var P = 'arvahf';
  var CSS = [
    '.P{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);--c-m0:#e8c75a;--c-ok:#4ade80;--c-err:#f87171;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.P *{box-sizing:border-box}',
    '.P .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.P .ttl{font-weight:700;font-size:15px}.P .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.P .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px;min-height:30px}',
    '.P .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.P button,.P select,.P input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.P button{cursor:pointer}.P .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.P .seg button:last-child{border-right:0}',
    '.P .seg button.on{background:var(--c-ac);color:#0b0f17;font-weight:600}',
    '.P button:focus-visible,.P select:focus-visible,.P input:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.P input{width:112px;font-family:ui-monospace,Menlo,monospace}',
    '.P .state{font:700 13px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.P svg{display:block;max-width:100%;height:auto}.P .pic{overflow-x:auto}.P .pic:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '@media (max-width:640px){.P .pic svg{min-width:640px}}',
    '.P .xs{display:flex;flex-wrap:wrap;gap:6px;margin:0 0 6px}',
    '.P .x{font:12px ui-monospace,Menlo,monospace;padding:2px 8px;border-radius:6px;border:1px solid var(--c-line);background:var(--c-card)}',
    '.P .x b{margin-right:6px}.P .x.m0{border-color:var(--c-m0)}.P .x.m1{border-color:var(--c-or)}',
    '.P .map{display:grid;grid-template-columns:repeat(5,minmax(0,1fr));gap:6px;margin:0 0 8px}',
    '.P .sub{font-size:11.5px;line-height:1.3;padding:4px 6px;border-radius:6px;border:1px solid var(--c-line);background:var(--c-card);color:var(--c-mu)}',
    '.P .sub b{display:block;color:var(--c-fg);font-size:12px}.P .sub code{font-size:10.5px}',
    '.P .sub.hit{border-color:var(--c-ok);box-shadow:0 0 0 1px var(--c-ok)}.P .sub.hit.err{border-color:var(--c-err);box-shadow:0 0 0 1px var(--c-err)}',
    '.P .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:88px}',
    '.P .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}',
    '.P .note{font-size:12px;color:var(--c-mu);margin:2px 0 6px}',
    '.P .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.P.rec{border-radius:0;border:0}'
  ].join('').replace(/\.P/g, '.' + P);
  function addStyle() {
    if (document.getElementById(P + '-style')) return;
    var s = document.createElement('style'); s.id = P + '-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  var MONO = 'ui-monospace,Menlo,monospace', SANS = 'Inter,system-ui,sans-serif';
  var NCOL = 10;

  /* bench/verilog/ahb_decoder.v, the example map; slot 4 = default subordinate */
  var SUBS = [
    { n: 'ROM', lo: 0x00400000, hi: 0x00400800, ws: 0 },
    { n: 'SRAM', lo: 0x00401000, hi: 0x00401800, ws: 0 },
    { n: 'PERIPH0', lo: 0x00402000, hi: 0x00402080, ws: -1 },
    { n: 'PERIPH1', lo: 0x00403000, hi: 0x00403080, ws: -1 }
  ];
  function decode(a) { for (var i = 0; i < SUBS.length; i++) if (a >= SUBS[i].lo && a < SUBS[i].hi) return i; return 4; }
  function subName(i) { return i === 4 ? 'default' : SUBS[i].n; }
  function subShort(i) { return ['ROM', 'SRAM', 'PER0', 'PER1', 'DFLT'][i]; }
  function hx(v) { var h = (v >>> 0).toString(16).toUpperCase().padStart(8, '0'); return '0x' + h.slice(0, 4) + '_' + h.slice(4); }

  function scene(S) {
    if (S.scene === 'pipe') return [[{ id: 'A', a: 0x00400010, w: 0 }, { id: 'B', a: 0x00402004, w: 0 }, { id: 'C', a: 0x00401008, w: 1 }], []];
    if (S.scene === 'arb') return [[{ id: 'A', a: 0x00402000, w: 0 }, { id: 'C', a: 0x00400010, w: 0 }], [{ id: 'B', a: 0x00401010, w: 1 }]];
    return [[{ id: 'A', a: S.addr >>> 0, w: 0 }], []];
  }

  /* cycle-by-cycle model of ahb_interconnect_generic with two managers */
  function simulate(S) {
    var Q = scene(S), out = [], ws = S.ws;
    var pend = [0, 0], dph = [0, 0], cache = [null, null], prio = S.prio;
    var sel = 4, busDph = null, cnt = [0, 0, 0, 0], dp = [0, 0], qi = [0, 0];
    for (var t = 0; t < NCOL; t++) {
      var sRdy = [cnt[0] === 0, cnt[1] === 0, cnt[2] === 0, cnt[3] === 0, !dp[0]];
      var sRsp = [0, 0, 0, 0, dp[0] | dp[1]];
      var hrdy = sRdy[sel] ? 1 : 0, hrsp = sRsp[sel] ? 1 : 0;
      var M = [0, 1].map(function (k) {
        var x = t >= 1 && qi[k] < Q[k].length ? Q[k][qi[k]] : null;
        var rdy = dph[k] ? hrdy : pend[k] ? 0 : 1;
        var av = x && rdy ? 1 : 0;
        return { x: x, rdy: rdy, av: av, req: (av | pend[k]) & hrdy, pend: pend[k], dph: dph[k], resp: hrsp & dph[k], cache: cache[k] };
      });
      var g = -1;
      if (M[prio].req) g = prio; else if (M[1 - prio].req) g = 1 - prio;
      var bus = null;
      M.forEach(function (m, k) {
        var geff = g === k && hrdy;
        m.grant = g === k ? 1 : 0;
        m.latch = m.av && !geff; m.imm = m.av && geff; m.del = m.pend && geff;
        if (m.imm || m.del) bus = { k: k, x: m.del ? cache[k] : m.x };
      });
      var slot = bus ? decode(bus.x.a) : null;
      out.push({ t: t, M: M, g: g, bus: bus, slot: slot, hrdy: hrdy, hrsp: hrsp, busDph: busDph, sel: sel, cnt: cnt.slice(), dp: dp.slice() });
      /* clock edge */
      M.forEach(function (m, k) {
        if (m.av) { qi[k]++; }
        if (m.latch) { pend[k] = 1; cache[k] = m.x; } else if (m.del) { pend[k] = 0; }
        if (m.imm || m.del) dph[k] = 1; else if (hrdy) dph[k] = 0;
      });
      if (g >= 0) prio = 1 - g;
      for (var j = 0; j < 4; j++) if (cnt[j] > 0) cnt[j]--;
      var ndp0 = 0;
      if (bus) {
        sel = slot; busDph = bus.x.id + '|' + bus.k;
        if (slot < 4) cnt[slot] = SUBS[slot].ws < 0 ? ws : SUBS[slot].ws; else ndp0 = 1;
      } else if (hrdy) busDph = null;
      dp = [ndp0, dp[0]];
    }
    return out;
  }

  var REC = [];
  [['pipe', 2, 0, 0x00400010], ['arb', 1, 0, 0x00400010], ['dec', 0, 0, 0xDEAD0000]].forEach(function (r) {
    var e = endAt({ scene: r[0], ws: r[1], prio: r[2], addr: r[3] });
    for (var i = 1; i <= e; i++) REC.push(r.concat([i]));
  });
  function endAt(S) {
    var sim = simulate(S), e = 1;
    sim.forEach(function (c, i) { if (c.bus || c.busDph || c.M[0].x || c.M[1].x || c.M[0].pend || c.M[1].pend || !c.hrdy || c.hrsp) e = i; });
    return Math.min(NCOL - 1, e + 1);
  }

  function mount(root, opt) {
    addStyle();
    var S = { scene: 'pipe', ws: 2, prio: 0, addr: 0x00402004, at: 1 }, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = P + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive AHB-Lite fabric: pipelined transfers, wait states, arbitration and address decode');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">Generic fabric, two managers<small>address phase, then data phase, one cycle later</small></div><span class="state"></span></div>' +
      '<div class="row"><span>show<span class="seg" data-g="scene"><button data-v="pipe">Pipeline and wait states</button><button data-v="arb">Two managers at once</button><button data-v="dec">Address decode</button></span></span></div>' +
      '<div class="row ctl"></div><div class="mid"></div><div class="pic" tabindex="0" role="region" aria-label="Waveform, scrolls sideways on narrow screens"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">ahb_interconnect &middot; generic fabric, cycle by cycle &middot; interactive on the documentation website</div>' :
        '<div class="bot"><button data-a="reset" aria-label="Back to the first cycle">&#x23EE;</button><button data-a="back" aria-label="Previous cycle">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div>');
    function col(n, fb) { var v = getComputedStyle(el).getPropertyValue(n).trim(); return v || fb; }

    function controls() {
      var c = el.querySelector('.ctl'), h = '';
      h += '<label>peripheral wait states <select name="ws" aria-label="Wait states of PERIPH0 and PERIPH1"><option>0</option><option>1</option><option>2</option><option>3</option></select></label>';
      if (S.scene === 'arb') h += '<span>arbiter priority<span class="seg" data-g="prio"><button data-v="0">M0 first (after reset)</button><button data-v="1">M1 first</button></span></span>';
      if (S.scene === 'dec') h += '<label>M0 reads address <input name="addr" aria-label="Address M0 reads, hexadecimal" spellcheck="false"></label>' +
        '<span class="seg" data-g="pre"><button data-p="00402004">PERIPH0</button><button data-p="00400800">gap after ROM</button><button data-p="DEAD0000">0xDEAD_0000</button></span>';
      c.innerHTML = h;
      var w = c.querySelector('[name=ws]'); if (w) w.value = String(S.ws);
      var a = c.querySelector('[name=addr]'); if (a) a.value = hx(S.addr);
    }

    function svg(sim) {
      var W = 760, LX = 128, cw = (W - LX - 8) / NCOL, RH = 21, GH = 18, y = 22, at = S.at;
      var cF = col('--c-fg', '#e6eaf2'), cM = col('--c-mu', '#9aa6bd'), cA = col('--c-ac', '#7cc0ea'), cO = col('--c-or', '#f07f2e'),
        cT = col('--c-tan', '#d9b48f'), cL = col('--c-line', '#2a3a57'), c0 = col('--c-m0', '#e8c75a'), cE = col('--c-err', '#f87171'), cG = col('--c-ok', '#4ade80');
      var X = function (i) { return LX + i * cw; }, mc = function (k) { return k ? cO : c0; };
      var two = S.scene === 'arb';
      function mrows(k) {
        return [['g', 'Manager M' + k], ['m_htrans/haddr', 'bus', function (c) { var x = c.M[k].x; return x ? { v: x.id, l: x.id + (x.w ? ' wr' : ' rd'), c: mc(k) } : { v: 'I', l: 'IDLE', c: cM, dim: 1 }; }],
          ['m_hready_o', 'bit', function (c) { return c.M[k].rdy; }],
          ['aph cached', 'bus', function (c) { return c.M[k].pend ? { v: c.M[k].cache.id, l: c.M[k].cache.id + ' cached', c: mc(k) } : 'x'; }],
          ['m_hresp_o', 'bit', function (c) { return c.M[k].resp; }, 'r']];
      }
      var rows = mrows(0);
      if (two) rows = rows.concat(mrows(1));
      rows = rows.concat([['g', 'Arbiter (integrator’s)'], ['m_request_o[0]', 'bit', function (c) { return c.M[0].req; }]]);
      if (two) rows.push(['m_request_o[1]', 'bit', function (c) { return c.M[1].req; }]);
      rows.push(['m_grant_i', 'bus', function (c) { return c.g >= 0 ? { v: 'g' + c.g, l: 'M' + c.g, c: mc(c.g) } : 'x'; }]);
      rows = rows.concat([['g', 'Subordinate side'],
        ['address phase', 'bus', function (c) { return c.bus ? { v: c.bus.x.id, l: c.bus.x.id + '\u2192' + subShort(c.slot), c: mc(c.bus.k), err: c.slot === 4 } : 'x'; }],
        ['data phase', 'bus', function (c) { if (!c.busDph) return 'x'; var p = c.busDph.split('|'); return { v: p[0], l: p[0], c: mc(+p[1]) }; }],
        ['s_hready_o', 'bit', function (c) { return c.hrdy; }],
        ['hresp', 'bit', function (c) { return c.hrsp; }, 'r']]);
      var H = y + rows.reduce(function (s, r) { return s + (r[0] === 'g' ? GH : RH); }, 0) + 6;
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" role="img" aria-label="Waveform, cycles 0 to ' + at + '">';
      for (var i = 0; i < NCOL; i++) {
        if (i <= at && !sim[i].hrdy) s += '<rect x="' + X(i) + '" y="16" width="' + cw + '" height="' + (H - 18) + '" fill="' + cA + '" opacity="0.10"/>';
        s += '<text x="' + (X(i) + cw / 2) + '" y="12" text-anchor="middle" fill="' + (i === at ? cT : cM) + '" font-size="10.5" font-family="' + MONO + '">' + i + '</text>';
        s += '<line x1="' + X(i) + '" y1="16" x2="' + X(i) + '" y2="' + (H - 2) + '" stroke="' + cL + '" stroke-width="0.6" stroke-dasharray="2 3"/>';
      }
      s += '<rect x="' + X(at) + '" y="15" width="' + cw + '" height="' + (H - 16) + '" fill="none" stroke="' + cT + '" stroke-width="1.4" rx="3"/>';
      s += '<text x="8" y="12" fill="' + cM + '" font-size="10.5" font-family="' + SANS + '">HCLK cycle</text>';
      rows.forEach(function (r) {
        if (r[0] === 'g') {
          s += '<text x="8" y="' + (y + 13) + '" fill="' + cT + '" font-size="11" font-weight="700" font-family="' + SANS + '">' + r[1] + '</text>';
          var tw = 8 + r[1].length * 6.3 + 8;
          s += '<line x1="' + tw + '" y1="' + (y + 9) + '" x2="' + (W - 8) + '" y2="' + (y + 9) + '" stroke="' + cL + '" stroke-width="1"/>';
          y += GH; return;
        }
        s += '<text x="8" y="' + (y + 14) + '" fill="' + cF + '" font-size="11" font-family="' + (r[0].indexOf(' ') > 0 ? SANS : MONO) + '">' + r[0] + '</text>';
        var t = y + 4, b = y + 16, m = (t + b) / 2;
        if (r[1] === 'bit') {
          var prev = null;
          for (var k = 0; k <= at; k++) {
            var v = r[2](sim[k]), x0 = X(k), x1 = X(k + 1), yy = v ? t : b, hc = r[3] === 'r' && v ? cE : cA;
            s += '<path d="' + (prev === null || prev === v ? 'M' + x0 + ',' + yy : 'M' + x0 + ',' + (prev ? t : b) + 'L' + x0 + ',' + yy) + 'L' + x1 + ',' + yy + '" fill="none" stroke="' + hc + '" stroke-width="2"/>';
            prev = v;
          }
        } else {
          var k0 = 0;
          while (k0 <= at) {
            var v0 = r[2](sim[k0]), k1 = k0, key = v0 === 'x' ? 'x' : v0.v;
            while (k1 + 1 <= at) { var vn = r[2](sim[k1 + 1]); if ((vn === 'x' ? 'x' : vn.v) !== key || (r[0] === 'address phase' || r[0] === 'm_grant_i') && key !== 'x') break; k1++; }
            var xa = X(k0) + 1, xb = X(k1 + 1) - 1;
            if (v0 === 'x') s += '<rect x="' + xa + '" y="' + t + '" width="' + (xb - xa) + '" height="' + (b - t) + '" fill="' + cM + '" opacity="0.16"/>';
            else {
              var fc = v0.err ? cE : v0.c, lab = v0.l, maxc = Math.floor((xb - xa - 8) / 6.4);
              s += '<path d="M' + (xa + 4) + ',' + t + 'L' + (xb - 4) + ',' + t + 'L' + xb + ',' + m + 'L' + (xb - 4) + ',' + b + 'L' + (xa + 4) + ',' + b + 'L' + xa + ',' + m + 'Z" fill="' + fc + '" fill-opacity="' + (v0.dim ? 0 : 0.14) + '" stroke="' + fc + '" stroke-width="1.3"/>';
              if (lab.length > maxc) lab = lab.slice(0, Math.max(1, maxc - 1)) + '…';
              s += '<text x="' + ((xa + xb) / 2) + '" y="' + (m + 3.8) + '" text-anchor="middle" fill="' + (v0.dim ? cM : cF) + '" font-size="10.5" font-family="' + MONO + '">' + lab + '</text>';
            }
            k0 = k1 + 1;
          }
        }
        y += RH;
      });
      return s + '</svg>';
    }

    function mid() {
      var Q = scene(S), h = '<div class="xs">';
      [0, 1].forEach(function (k) {
        Q[k].forEach(function (x) {
          var sl = decode(x.a), w = sl < 4 && SUBS[sl].ws < 0 ? S.ws : 0;
          h += '<span class="x m' + k + '"><b>' + x.id + '</b>M' + k + ' ' + (x.w ? 'write' : 'read') + ' ' + hx(x.a) + ' &rarr; ' + subName(sl) + (sl === 4 ? ' (ERROR)' : w ? ' (' + w + ' wait)' : '') + '</span>';
        });
      });
      h += '</div>';
      if (S.scene === 'dec') {
        var hit = decode(S.addr);
        h += '<div class="map" role="list" aria-label="Example decoder map">' + SUBS.map(function (u, i) {
          return '<div role="listitem" class="sub' + (hit === i ? ' hit' : '') + '"><b>' + i + ' ' + u.n + '</b><code>' + hx(u.lo).slice(2) + '</code><br><code>&ndash;' + hx(u.hi - 1).slice(2) + '</code></div>';
        }).join('') + '<div role="listitem" class="sub' + (hit === 4 ? ' hit err' : '') + '"><b>default</b>one-hot all zero: ERROR</div></div>' +
          '<div class="note">The decoder is the integrator&rsquo;s; this is the bench&rsquo;s example map. One-hot <code>s_decoder_1hot_i</code> = ' +
          (hit === 4 ? '0000, so the fabric selects its default subordinate.' : [3, 2, 1, 0].map(function (i) { return i === hit ? 1 : 0; }).join('') + '.') + '</div>';
      } else if (S.scene === 'arb') {
        h += '<div class="note">The arbiter is the integrator&rsquo;s, used in the same cycle as the requests. Shown: round-robin, like the bench reference: M0 first after reset, and every grant hands priority to the other manager.</div>';
      }
      el.querySelector('.mid').innerHTML = h;
    }

    function say(sim) {
      var c = sim[S.at], t = c.t, parts = [];
      if (t === 0) return '<b>Cycle 0.</b> ' + (S.scene === 'arb' ? 'Both managers drive' : 'The manager drives') + ' <code>HTRANS</code> IDLE. ' + (S.scene === 'arb' ? 'Every manager sees' : 'It sees') + ' <code>HREADY</code> high: nothing is waiting.';
      [0, 1].forEach(function (k) {
        var m = c.M[k], nm = 'M' + k;
        if (m.x && m.av && m.imm) parts.push(nm + ' presents ' + m.x.id + '&rsquo;s address phase and is granted in the same cycle: ' + m.x.id + ' goes straight to ' + subName(c.slot) + (c.slot === 4 ? ', the default subordinate (the decoder returned all zeros)' : '') + '.');
        else if (m.x && m.av && m.latch) parts.push(nm + ' presents ' + m.x.id + '&rsquo;s address phase, but ' + (c.hrdy ? 'the arbiter grants M' + c.g : 'the bus is stalled (<code>HREADY</code> low)') + '. Its <code>ahb_manager_if</code> caches the address phase: ' + nm + ' has finished it as far as AHB goes, and from the next cycle sees <code>HREADY</code> low until the transfer is done.');
        else if (m.del) parts.push(nm + '&rsquo;s cached address phase ' + c.bus.x.id + ' is granted and replayed on the bus, to ' + subName(c.slot) + '.');
        else if (m.pend) parts.push(nm + '&rsquo;s cached ' + m.cache.id + ' still waits' + (c.hrdy ? ' for the grant' : ': no request while the bus is stalled') + '; ' + nm + ' sees <code>HREADY</code> low.');
        else if (m.x && !m.rdy) parts.push(nm + ' holds ' + m.x.id + '&rsquo;s address phase: its <code>HREADY</code> is low, so AHB extends the address phase of the next transfer.');
      });
      if (c.busDph) {
        var bp = c.busDph.split('|'), id = bp[0], ow = 'M' + bp[1];
        var wr = scene(S)[+bp[1]].filter(function (x) { return x.id === id; })[0].w;
        if (c.sel === 4 && c.dp[0]) parts.push('The default subordinate answers ' + id + ': <code>HREADY</code> low with <code>HRESP</code> high, the first ERROR cycle. It gives ' + ow + ' time to cancel its next transfer.');
        else if (c.sel === 4) parts.push('Second ERROR cycle: <code>HREADY</code> and <code>HRESP</code> high, and ' + ow + ' takes the error, with <code>HRDATA</code> 0. The fabric never hangs on an unmapped address.');
        else if (!c.hrdy) parts.push(id + '&rsquo;s data phase: ' + subName(c.sel) + ' holds <code>HREADYOUT</code> low, a wait state. The fabric returns it as the bus <code>HREADY</code>, and to ' + ow + ' only.');
        else parts.push(id + '&rsquo;s data phase completes: ' + ow + (wr ? '&rsquo;s write data reaches ' : ' takes the read data from ') + subName(c.sel) + '.');
      }
      if (!parts.length) {
        var tot = sim.filter(function (x) { return !x.hrdy; }).length;
        if (S.scene === 'pipe') parts.push('All three transfers are done. Whenever the bus could, it carried one transfer&rsquo;s address phase and the previous one&rsquo;s data phase in the same cycle. ' +
          (S.ws ? 'B&rsquo;s ' + S.ws + ' wait state' + (S.ws > 1 ? 's' : '') + ' stretched B&rsquo;s data phase and, with it, C&rsquo;s address phase.' : 'With no wait state, one transfer completes every cycle.'));
        else if (S.scene === 'arb') parts.push('All three transfers are done, and no address phase was lost: each one that was not granted at once waited in its manager&rsquo;s <code>ahb_manager_if</code> cache and was replayed when granted, while its manager saw only its own <code>HREADY</code> low.');
        else parts.push(decode(S.addr) === 4 ? 'Done. The default subordinate&rsquo;s ERROR took two cycles, the first of them a wait state; no real subordinate saw the transfer.' :
          'Done: ' + subName(decode(S.addr)) + ' answered' + (tot ? ' after ' + tot + ' wait state' + (tot > 1 ? 's' : '') : ' with no wait state') + '. Try an address outside the map.');
      }
      return '<b>Cycle ' + t + '.</b> ' + parts.filter(function (p) { return p; }).join(' ');
    }

    function draw() {
      [].forEach.call(el.querySelectorAll('.seg[data-g]'), function (g) {
        var k = g.getAttribute('data-g'); if (k === 'pre') return;
        [].forEach.call(g.querySelectorAll('button'), function (b) { var on = String(S[k]) === b.getAttribute('data-v'); b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false'); });
      });
      var sim = simulate(S);
      mid();
      el.querySelector('.pic').innerHTML = svg(sim);
      el.querySelector('.say').innerHTML = say(sim);
      var c = sim[S.at];
      el.querySelector('.state').textContent = 'cycle ' + S.at + ' · HREADY ' + c.hrdy + (c.hrsp ? ' · HRESP ERROR' : '');
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } el.querySelector('.say').setAttribute('aria-live', 'polite'); }
    function tick() { if (S.at >= endAt(S)) { stop(); draw(); return; } S.at++; el.querySelector('.say').setAttribute('aria-live', 'off'); draw(); timer = setTimeout(tick, 1300); }

    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', REC.length);
      var r = REC[Math.min(opt.frame || 0, REC.length - 1)];
      S.scene = r[0]; S.ws = r[1]; S.prio = r[2]; S.addr = r[3]; S.at = r[4]; controls(); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var g = b.parentNode.getAttribute('data-g'), a = b.getAttribute('data-a');
      if (g === 'scene') { stop(); S.scene = b.getAttribute('data-v'); controls(); S.at = endAt(S); }
      else if (g === 'prio') { stop(); S.prio = +b.getAttribute('data-v'); S.at = endAt(S); }
      else if (b.hasAttribute('data-p')) { stop(); S.addr = parseInt(b.getAttribute('data-p'), 16) >>> 0; controls(); S.at = endAt(S); }
      else if (a === 'reset') { stop(); S.at = 0; }
      else if (a === 'back') { stop(); S.at = Math.max(0, S.at - 1); }
      else if (a === 'step') { stop(); S.at = Math.min(endAt(S), S.at + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) S.at = endAt(S); else { if (S.at >= endAt(S)) S.at = 0; tick(); return; } }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name');
      stop();
      if (n === 'ws') S.ws = +t.value;
      else if (n === 'addr') { var v = parseInt(t.value.replace(/^0x/i, '').replace(/_/g, ''), 16); if (!isNaN(v)) S.addr = v >>> 0; t.value = hx(S.addr); }
      S.at = endAt(S);
      draw();
    });
    controls(); S.at = endAt(S); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="ahb-fabric"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
