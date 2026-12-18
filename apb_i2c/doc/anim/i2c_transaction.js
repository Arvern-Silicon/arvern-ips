/*
 * Interactive I2C transaction, for the apb_i2c documentation ("Commands").
 *
 * Mounts on every element with data-arv-anim="i2c-transaction". Self-contained. A
 * transaction as software pushes it (command FIFO entries: START, STOP, READ, NACK_LAST
 * and the DATA byte) and as it appears on the bus: SCL and SDA, each drawn in the colour
 * of the side pulling it low (controller or target; a released line is pulled up), the
 * START / repeated START / STOP conditions, the acknowledge bits, and the STATUS.OWNED /
 * STALL flags and the DONE / NACK interrupt causes. A schematic time axis: one unit per
 * SCL phase, not the timing counts. Click an entry to see which part of the bus it makes.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N draws one of the presets;
 * &count=1 writes their number into data-count.
 */
(function () {
  'use strict';
  /* entry: {S: START, P: STOP, R: READ, N: NACK_LAST, D: DATA}; a: the entry arrives late (stall) */
  var PRESETS = [
    ['Write a register', { e: function (a, r) { return [{ S: 1, D: a << 1 }, { D: r }, { P: 1, D: 0x5A }]; } }],
    ['Read 2 bytes from a register', { e: function (a, r) { return [{ S: 1, D: a << 1 }, { D: r }, { S: 1, D: a << 1 | 1 }, { R: 1, P: 1, D: 1 }]; }, rd: [0x12, 0x34] }],
    ['Probe an address', { e: function (a) { return [{ S: 1, P: 1, D: a << 1 }]; } }],
    ['Probe: no device', { e: function (a) { return [{ S: 1, P: 1, D: a << 1 }]; }, nack: 0 }],
    ['Data byte not acknowledged', { e: function (a, r) { return [{ S: 1, D: a << 1 }, { D: r }, { D: 0x5A }, { P: 1, D: 0xC3 }]; }, nack: 1 }],
    ['Clock stretching', { e: function (a, r) { return [{ S: 1, D: a << 1 }, { D: r }, { P: 1, D: 0x5A }]; }, stretch: [0, 1] }],
    ['Command FIFO runs empty', { e: function (a, r) { return [{ S: 1, D: a << 1 }, { D: r }, { P: 1, D: 0x5A, a: 1 }]; } }],
    ['Bus recovery', { recover: 3 }]
  ];
  var BLUE = '#7cc0ea', ORANGE = '#f0a46e', GREY = '#7d889e';

  function gen(P, A, Rg) {
    var st = [], t = 0, owned = false, own0 = 0, owns = [], stalls = [], marks = [], groups = [], dropped = [], ev = [];
    var scl = 1, sda = 1, sclBy = '-', sdaBy = '-';
    function push(d, nscl, nsda, nsclBy, nsdaBy, ent) {
      st.push({ t: t, d: d, scl: nscl, sda: nsda, sclBy: nsclBy, sdaBy: nsdaBy, ent: ent });
      scl = nscl; sda = nsda; sclBy = nsclBy; sdaBy = nsdaBy; t += d;
    }
    var stretchNext = false;
    function bit(v, by, ent) {                            // SDA moves only once SCL is low
      var b = v ? '-' : by; push(0.3, 0, sda, 'c', sdaBy, ent); push(0.7, 0, v, 'c', b, ent);
      if (stretchNext) { marks.push({ t: t + 1.25, s: 'stretch', small: 1, by: 't' }); push(2.5, 0, v, 't', b, ent); stretchNext = false; }   // released by the controller, held low by the target
      push(1, 1, v, '-', b, ent);
    }
    function stop(ent) {
      marks.push({ t: t + 1, s: 'P' });
      push(0.25, 0, sda, 'c', sdaBy, ent); push(0.5, 0, 0, 'c', 'c', ent); push(0.5, 1, 0, '-', 'c', ent); push(0.5, 1, 1, '-', '-', ent);
      owns.push([own0, t]); owned = false; ev.push({ t: t, s: 'DONE' });
    }
    push(1, 1, 1, '-', '-', -1);
    if (P.recover) {
      st[0].sda = 0; st[0].sdaBy = 't'; sda = 0; sdaBy = 't';
      push(1, 1, 0, '-', 't', -1);
      var g0 = t;
      for (var k = 1; k <= P.recover; k++) {
        var rel = k === P.recover;
        if (rel) { push(0.5, 0, 0, 'c', 't', 0); push(0.5, 0, 1, 'c', '-', 0); } else push(1, 0, 0, 'c', 't', 0);
        push(1, 1, rel ? 1 : 0, '-', rel ? '-' : 't', 0);
        marks.push({ t: t - 0.5, s: String(k), small: 1 });
      }
      own0 = t; stop(0);
      groups.push({ t0: g0, t1: t, ent: 0 });
      push(1, 1, 1, '-', '-', -1);
      return { st: st, T: t, owns: [], stalls: [], marks: marks, groups: groups, dropped: [], ev: ev, entries: [{ txt: 'ACTION.RECOVER' }], labels: [] };
    }
    var E = P.e(A, Rg), labels = [], drop = false, rd = (P.rd || []).slice();
    E.forEach(function (e, i) {
      if (drop) { dropped.push(i); if (e.P) drop = false; return; }
      var t0 = t;
      if (e.a && owned) { push(0.3, 0, sda, 'c', sdaBy, i); if (sdaBy === 't') push(2.7, 0, 1, 'c', '-', i); else push(2.7, 0, sda, 'c', sdaBy, i); stalls.push([t0, t]); }   // the target lets SDA go after its acknowledge
      if (e.S) {
        if (!owned) { marks.push({ t: t + 0.75, s: 'S' }); push(0.75, 1, 1, '-', '-', i); own0 = t; push(0.75, 1, 0, '-', 'c', i); owned = true; }
        else { marks.push({ t: t + 1.5, s: 'Sr' }); push(0.25, 0, sda, 'c', sdaBy, i); push(0.5, 0, 1, 'c', '-', i); push(0.75, 1, 1, '-', '-', i); push(0.75, 1, 0, '-', 'c', i); }
      }
      var nack = false;
      if (!e.R) {
        var b0 = t;
        for (var b = 7; b >= 0; b--) bit((e.D >> b) & 1, 'c', i);
        labels.push({ t0: b0, t1: t, s: '0x' + ('0' + e.D.toString(16).toUpperCase()).slice(-2) + (e.S ? (e.D & 1 ? ' addr R' : ' addr W') : ''), by: 'c' });
        nack = P.nack === i;
        bit(nack ? 1 : 0, 't', i);
        marks.push({ t: t - 1, s: nack ? 'N' : 'A', by: nack ? '-' : 't' });
        if (nack) ev.push({ t: t, s: 'NACK' });
        if (P.stretch && P.stretch.indexOf(i) >= 0 && !(nack || e.P)) stretchNext = true;
      } else {
        for (var n = 0; n <= e.D; n++) {
          var v = rd.length ? rd.shift() : 0xA5, r0 = t;
          for (b = 7; b >= 0; b--) bit((v >> b) & 1, 't', i);
          labels.push({ t0: r0, t1: t, s: '0x' + ('0' + v.toString(16).toUpperCase()).slice(-2), by: 't' });
          var last = n === e.D, nk = last && (e.N || e.P);
          bit(nk ? 1 : 0, 'c', i);
          marks.push({ t: t - 1, s: nk ? 'N' : 'A', by: nk ? '-' : 'c' });
        }
      }
      if (nack) { stop(i); if (!e.P) drop = true; }
      else if (e.P) stop(i);
      groups.push({ t0: t0, t1: t, ent: i });
    });
    push(1, 1, 1, '-', '-', -1);
    var txt = E.map(function (e) {
      var f = []; if (e.S) f.push('START'); if (e.R) f.push('READ'); if (e.N) f.push('NACK_LAST'); if (e.P) f.push('STOP');
      return { txt: (f.length ? f.join(' ') + ' ' : '') + (e.R ? 'n=' + (e.D + 1) : '0x' + ('0' + e.D.toString(16).toUpperCase()).slice(-2)), e: e };
    });
    return { st: st, T: t, owns: owns, stalls: stalls, marks: marks, groups: groups, dropped: dropped, ev: ev, entries: txt, labels: labels };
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
    '.arvi .ents{display:flex;flex-wrap:wrap;gap:6px;margin-bottom:10px}',
    '.arvi .ents button{font:12px ui-monospace,Menlo,monospace;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 8px;cursor:pointer}',
    '.arvi .ents button.on{border-color:var(--blue,#7cc0ea);background:#1f4a63}.arvi .ents button.drop{text-decoration:line-through;color:var(--c-mu)}',
    '.arvi .ents span{font-size:12px;color:var(--c-mu);align-self:center}',
    '@media (prefers-reduced-motion:reduce){.arvi,.arvi *{transition:none!important;animation:none!important}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvi-style-i2c')) return;
    var s = document.createElement('style'); s.id = 'arvi-style-i2c'; s.textContent = CSS; document.head.appendChild(s);
  }

  var SAY = [
    'Three entries: START with the address byte (write), the register number, then the value with STOP. The target acknowledges each byte; DONE rises when the STOP completes.',
    'Write the register number, then a repeated START (Sr) with the address and the read bit, and one READ entry of 2 bytes (DATA = count − 1) with STOP. The controller acknowledges the first byte and answers the last with NACK, as a read entry with STOP always does, so the target releases SDA for the STOP.',
    'One entry with START and STOP: the address byte alone. The acknowledge answers whether a target is there: NACK clear when DONE rises.',
    'Nobody pulls SDA low in the acknowledge bit: a NACK. The controller sends the STOP and sets NACK and DONE; the entry carried STOP, so nothing is dropped.',
    'The target answers the register number with NACK. The controller sends a STOP at once and sets NACK; the rest of that transaction, up to and including the next entry with STOP, is dropped without bus activity (STATUS.DROP meanwhile).',
    'After an acknowledge, the controller pulls SCL low and sets SDA, then releases SCL; the target keeps it low (orange) to gain time. The controller counts the high phase only from the cycle it sees SCL high, so stretching lengthens the period instead of shortening tHIGH.',
    'The last entry arrives late: with the bus owned and the command FIFO empty, the controller holds SCL low (STATUS.STALL) for as long as it takes. The entry pushed by software resumes the transaction.',
    'A target that missed clock edges holds SDA low. ACTION.RECOVER clocks SCL while the SDA sampled at the end of the high phase is low (nine clocks at most); here the target lets go during the third clock, and the controller sends a STOP and sets DONE.'
  ];

  function mount(root, opt) {
    addStyle();
    var pi = opt.record ? Math.max(0, Math.min(opt.frame || 0, PRESETS.length - 1)) : 0, A = 0x50, Rg = 0x10, sel = -1;
    var el = document.createElement('div'); el.className = 'arvi' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'I2C transaction, interactive figure');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">I2C transaction<small>command FIFO entries and the bus</small></div>' +
      '<select class="pre" aria-label="transaction">' + PRESETS.map(function (p, i) { return '<option value="' + i + '">' + p[0] + '</option>'; }).join('') + '</select></div>' +
      (opt.record ? '' : '<div class="row"><span>target address 0x<input type="text" name="a" aria-label="7-bit target address, hexadecimal"></span><span>register 0x<input type="text" name="r" aria-label="register number, hexadecimal"></span></div>') +
      '<div class="ents" role="group" aria-label="command FIFO entries"></div>' +
      '<div class="pic"></div><div class="say" aria-live="polite"></div>' + (opt.record ? '<div class="foot">apb_i2c &middot; interactive on the documentation website</div>' : '');

    function draw() {
      var P = PRESETS[pi][1], G = gen(P, A, Rg), W = 780, x0 = 70, top = 34, px = (W - x0 - 10) / G.T;
      var X = function (t) { return x0 + t * px; };
      var mono = 'font-family="ui-monospace,Menlo,monospace"', sans = 'font-family="Inter,system-ui,sans-serif"';
      var ySCL = top + 10, ySDA = top + 62, yOWN = top + 112, ySTL = top + 132, H = top + 196, AMP = 26;
      var col = function (by) { return by === 'c' ? BLUE : by === 't' ? ORANGE : GREY; };
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '">';
      // the selected entry's span
      G.groups.forEach(function (g) {
        if (g.ent !== sel) return;
        s += '<rect x="' + X(g.t0) + '" y="' + (top - 30) + '" width="' + (X(g.t1) - X(g.t0)) + '" height="' + (yOWN - top + 22) + '" rx="4" fill="#1f4a63" opacity=".35"/>';
      });
      [['SCL', ySCL + 16], ['SDA', ySDA + 16], ['OWNED', yOWN + 9], ['STALL', ySTL + 9]].forEach(function (r) { s += '<text x="8" y="' + r[1] + '" fill="#cfd8e6" font-size="' + (r[0].length > 3 ? 10.5 : 12) + '" ' + mono + '>' + r[0] + '</text>'; });
      // the lines, one segment per step, coloured by the side pulling low
      function wave(key, by, y0) {
        var out = '', prev = null;
        G.st.forEach(function (p) {
          var y = y0 + (p[key] ? 0 : AMP), c = col(p[by]);
          if (prev !== null && prev !== y) out += '<line x1="' + X(p.t) + '" x2="' + X(p.t) + '" y1="' + prev + '" y2="' + y + '" stroke="' + c + '" stroke-width="2"/>';
          out += '<line x1="' + X(p.t) + '" x2="' + X(p.t + p.d) + '" y1="' + y + '" y2="' + y + '" stroke="' + c + '" stroke-width="2"/>';
          prev = y;
        });
        return out;
      }
      s += wave('scl', 'sclBy', ySCL) + wave('sda', 'sdaBy', ySDA);
      // byte labels above SDA, conditions and acknowledge marks
      G.labels.forEach(function (l) {
        s += '<line x1="' + (X(l.t0) + 2) + '" x2="' + (X(l.t1) - 2) + '" y1="' + (ySDA - 8) + '" y2="' + (ySDA - 8) + '" stroke="' + col(l.by) + '" stroke-width="1" opacity=".6"/>';
        s += '<text x="' + X((l.t0 + l.t1) / 2) + '" y="' + (ySDA - 12) + '" text-anchor="middle" fill="' + col(l.by) + '" font-size="10.5" ' + mono + '>' + l.s + '</text>';
      });
      G.marks.forEach(function (m) {
        var big = !m.small && m.s.length <= 2;
        s += '<text x="' + X(m.t) + '" y="' + (big ? top - 12 : ySDA - 12) + '" text-anchor="middle" fill="' + (m.by ? col(m.by) : '#e6eaf2') + '" font-size="' + (big ? 12 : 10) + '" font-weight="' + (big ? 700 : 400) + '" ' + (big ? mono : sans) + '>' + m.s + '</text>';
        if (big && /^(S|Sr|P)$/.test(m.s)) s += '<line x1="' + X(m.t) + '" x2="' + X(m.t) + '" y1="' + (top - 8) + '" y2="' + (ySDA + AMP + 4) + '" stroke="#5b6680" stroke-dasharray="2 3"/>';
      });
      // status flags and interrupt causes
      G.owns.forEach(function (o) { s += '<rect x="' + X(o[0]) + '" y="' + yOWN + '" width="' + (X(o[1]) - X(o[0])) + '" height="10" rx="3" fill="' + BLUE + '" opacity=".55"/>'; });
      G.stalls.forEach(function (o) { s += '<rect x="' + X(o[0]) + '" y="' + ySTL + '" width="' + (X(o[1]) - X(o[0])) + '" height="10" rx="3" fill="#c79bf2" opacity=".7"/>'; });
      G.ev.forEach(function (e, i) {
        var c = e.s === 'NACK' ? '#ff6b6b' : '#7ee0a0';
        s += '<path d="M' + X(e.t) + ',' + (ySTL + 22) + 'l-4,8h8z" fill="' + c + '"/><text x="' + X(e.t) + '" y="' + (ySTL + 42) + '" text-anchor="middle" fill="' + c + '" font-size="10.5" ' + mono + '>' + e.s + '</text>';
      });
      s += '<g font-size="10.5" ' + sans + '><line x1="' + (W - 300) + '" x2="' + (W - 284) + '" y1="' + (H - 8) + '" y2="' + (H - 8) + '" stroke="' + BLUE + '" stroke-width="2"/><text x="' + (W - 280) + '" y="' + (H - 4) + '" fill="#9aa6bd">controller pulls low</text>' +
        '<line x1="' + (W - 176) + '" x2="' + (W - 160) + '" y1="' + (H - 8) + '" y2="' + (H - 8) + '" stroke="' + ORANGE + '" stroke-width="2"/><text x="' + (W - 156) + '" y="' + (H - 4) + '" fill="#9aa6bd">target pulls low</text>' +
        '<line x1="' + (W - 64) + '" x2="' + (W - 48) + '" y1="' + (H - 8) + '" y2="' + (H - 8) + '" stroke="' + GREY + '" stroke-width="2"/><text x="' + (W - 44) + '" y="' + (H - 4) + '" fill="#9aa6bd">pull-up</text></g>';
      el.querySelector('.pic').innerHTML = s + '</svg>';

      el.querySelector('.ents').innerHTML = '<span>' + (P.recover ? 'action:' : 'CMD entries:') + '</span>' + G.entries.map(function (e, i) {
        var dr = G.dropped.indexOf(i) >= 0;
        return '<button type="button" data-i="' + i + '" class="' + (i === sel ? 'on ' : '') + (dr ? 'drop' : '') + '" aria-pressed="' + (i === sel) + '"' + (dr ? ' title="dropped"' : '') + '>' + e.txt + '</button>';
      }).join('');
      var say = SAY[pi];
      if (sel >= 0 && !P.recover) {
        var e = G.entries[sel].e, dr = G.dropped.indexOf(sel) >= 0;
        say = '<b>Entry ' + (sel + 1) + '</b>: ' + (dr ? 'dropped without bus activity, the rest of the not-acknowledged transaction' + (e.P ? ' up to this STOP entry, which ends the drop' : '') + '.' :
          (e.S ? (sel && !G.entries[sel - 1].e.P ? 'a repeated START, then ' : 'a START, then ') : '') +
          (e.R ? 'read ' + (e.D + 1) + ' byte' + (e.D ? 's' : '') + ' (DATA = ' + e.D + '), each pushed into the receive FIFO and acknowledged, the last answered with NACK' + (e.P ? ' (STOP)' : e.N ? ' (NACK_LAST)' : '') :
            'write 0x' + ('0' + e.D.toString(16).toUpperCase()).slice(-2) + (e.S ? ' (address ' + '0x' + (e.D >> 1).toString(16).toUpperCase() + ', ' + (e.D & 1 ? 'read' : 'write') + ')' : '') + ' and read the acknowledge') +
          (e.P ? ', then a STOP.' : '.') + (e.a ? ' It reaches the FIFO late, so the controller stalls first.' : ''));
      }
      el.querySelector('.say').innerHTML = say;
      el.querySelector('.pre').value = String(pi);
      var ai = el.querySelector('[name=a]');
      if (ai) { ai.value = A.toString(16).toUpperCase(); el.querySelector('[name=r]').value = ('0' + Rg.toString(16).toUpperCase()).slice(-2); ai.disabled = !!P.recover; el.querySelector('[name=r]').disabled = !!P.recover || pi === 2 || pi === 3; }
    }
    el.addEventListener('change', function (e) {
      var t = e.target;
      if (t.classList.contains('pre')) { pi = +t.value; sel = -1; }
      else if (t.name === 'a') { var v = parseInt(t.value, 16); if (!isNaN(v)) A = v & 0x7F; }
      else if (t.name === 'r') { var w = parseInt(t.value, 16); if (!isNaN(w)) Rg = w & 0xFF; }
      draw();
    });
    el.addEventListener('click', function (e) {
      var b = e.target.closest ? e.target.closest('button[data-i]') : null;
      if (!b) return;
      var i = +b.getAttribute('data-i'); sel = sel === i ? -1 : i; draw();
    });
    if (opt.record && opt.count) root.setAttribute('data-count', PRESETS.length);
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="i2c-transaction"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
