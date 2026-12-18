/*
 * Interactive I2C debug link, for the arv_dtm_i2c documentation ("Wire protocol").
 *
 * Mounts on every element with data-arv-anim="i2c-link". Self-contained. One DMI
 * transaction as the bus sees it, token by token: START, {addr, W}, the 7 request bytes
 * [0x55][addr][d31:24..d7:0][op] each ACKed by the target (never stretched; the op is
 * launched as the op byte is ACKed), a repeated START, {addr, R}, an optional SCL stretch
 * while the DMI access completes, the 5 response bytes [status][d31:24..d7:0] ACKed by the
 * host except the last, which it NACKs, then STOP. Host mistakes: a STOP before the read
 * (the op executes, its response is lost, a later read stretches until the watchdog and
 * reads 0xFF), an ACK on the 5th byte (stretch until the watchdog), a NACK before the 5th
 * byte (response abandoned, immediate resync). Bytes go MSB-first; target address 0x30.
 *
 * Record mode (for the GIF on GitHub): ?record=1&case=ok|stop|ack5|nack&slow=0|1&frame=N;
 * &count=1 writes the number of steps into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvic{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvic *{box-sizing:border-box}',
    '.arvic .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvic .ttl{font-weight:700;font-size:15px}.arvic .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvic .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px}',
    '.arvic button,.arvic select,.arvic input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvic button{cursor:pointer}',
    '.arvic button:focus-visible,.arvic select:focus-visible,.arvic input:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.arvic input[type=checkbox]{accent-color:var(--c-ac)}',
    '.arvic .state{font:700 13px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.arvic .toks{display:flex;flex-wrap:wrap;gap:4px;margin:6px 0 8px;padding:0;list-style:none}',
    '.arvic .tk{font:600 11.5px ui-monospace,Menlo,monospace;padding:2px 6px;border-radius:6px;border:1px solid var(--c-line);background:var(--c-card);line-height:1.3;text-align:center;min-width:30px}',
    '.arvic .tk small{display:block;font:9.5px Inter,system-ui,sans-serif;color:var(--c-mu)}',
    '.arvic .tk.h{border-color:var(--c-ac)}.arvic .tk.n{border-style:dotted}.arvic .tk.t{border-color:var(--c-or)}.arvic .tk.w{border-style:dashed;border-color:var(--c-or)}',
    '.arvic .tk.future{opacity:.3}.arvic .tk.now{box-shadow:0 0 0 2px var(--c-tan)}.arvic .tk.bad{background:#3a1d22}',
    '.arvic .tk .a{color:#4ade80}.arvic .tk .n{color:#f87171}',
    '.arvic svg{display:block;max-width:100%;height:auto}',
    '.arvic .pic{overflow-x:auto}@media (max-width:640px){.arvic .pic svg{min-width:620px;max-width:none}}',
    '.arvic .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvic .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}',
    '.arvic .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvic.rec{border-radius:0;border:0}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvic-style')) return;
    var s = document.createElement('style'); s.id = 'arvic-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  var MONO = 'ui-monospace,Menlo,monospace', SANS = 'Inter,system-ui,sans-serif', TA = 0x30;
  function hx(v, n) { return (v >>> 0).toString(16).toUpperCase().padStart(n, '0'); }

  /* token list. kind: S, Sr, P, B (byte + ack), W (stretch). by: who drives the byte. */
  function tokens(P) {
    var t = [], d = P.data >>> 0, dtm = P.addr === 0x7F && P.op !== 0, rd = dtm ? 0x800 : P.op === 2 ? 0 : 0x12345678;
    var req = [[0x55, 'sync'], [P.addr, 'addr'], [d >>> 24, 'd31:24'], [(d >>> 16) & 255, 'd23:16'], [(d >>> 8) & 255, 'd15:8'], [d & 255, 'd7:0'], [P.op, 'op']];
    var rsp = [[0, 'status'], [rd >>> 24, 'd31:24'], [(rd >>> 16) & 255, 'd23:16'], [(rd >>> 8) & 255, 'd15:8'], [rd & 255, 'd7:0']];
    var und = P.op === 2 && !dtm, local = P.op === 0 || P.addr === 0x7F;
    t.push({ k: 'S', l: 'S', s: 'START', by: 'h', say: '<b>START</b>: the host pulls SDA low while SCL is high. Every target on the bus starts listening.' });
    t.push({ k: 'B', v: (TA << 1) | 0, l: '60', s: '0x30 W', by: 'h', ack: 'A', say: 'The address byte, <b>MSB-first</b>: the 7-bit target address 0x30 and R/W = 0 (write). The DTM recognises its address and pulls SDA low in the 9th clock: <b>ACK</b>. Any other target stays silent.' });
    req.forEach(function (r, i) {
      t.push({ k: 'B', v: r[0], l: hx(r[0], 2), s: r[1], by: 'h', ack: 'A', say: i === 0 ? 'The request: the same 7 bytes as on the UART link, starting with the sync byte <b>0x55</b>. The target ACKs every byte and never stretches the clock while it is written.' :
        i === 6 ? 'The <b>op</b> byte (' + ['0 poll', '1 read', '2 write', '3 dmihardreset'][P.op] + '). ' + (local ? 'This request is answered by the DTM itself (' + (P.op === 0 ? 'a poll returns the last result' : 'DTMSTS') + '), with no DMI access, so the response is ready at once.' : 'As the target ACKs it, the DMI access to the Debug Module starts.') : 'Request byte <code>' + r[1] + '</code>, ACKed by the target.' });
    });
    if (P.mis === 'stop') {
      t.push({ k: 'P', l: 'P', s: 'STOP', by: 'h', bad: 1, say: '<b>Mistake: STOP before the read.</b> The op still executes (a write takes effect), but its response is thrown away. This is the split write / STOP / read sequence many I2C host APIs produce by default, and it is not supported.' });
      t.push({ k: 'S', l: 'S', s: 'START', by: 'h', say: 'A new START: the host comes back for the response.' });
      t.push({ k: 'B', v: (TA << 1) | 1, l: '61', s: '0x30 R', by: 'h', ack: 'A', say: 'Address byte with R/W = 1 (read), ACKed.' });
      t.push({ k: 'W', l: 'SCL', s: 'held low', by: 't', bad: 1, say: 'There is no response to send, so the target holds SCL low until its <b>watchdog</b> fires (2<sup>WD_BITS</sup> <code>clk_i</code>), then releases the bus.' });
      for (var i = 0; i < 5; i++) t.push({ k: 'B', v: 0xFF, l: 'FF', s: 'idle bus', by: 'n', ack: i < 4 ? 'A' : 'N', bad: 1, say: 'The host reads <b>0xFF</b>: the idle bus, not a status code. To recover the lost result it sends a new request with <b>op = 0</b> (poll) and reads that one by repeated START.' });
      t.push({ k: 'P', l: 'P', s: 'STOP', by: 'h', say: 'STOP.' });
      return t;
    }
    t.push({ k: 'Sr', l: 'Sr', s: 'rep. START', by: 'h', say: 'A <b>repeated START</b>, with no STOP before it: the response is read inside the same bus transaction. This is the only supported sequence.' });
    t.push({ k: 'B', v: (TA << 1) | 1, l: '61', s: '0x30 R', by: 'h', ack: 'A', say: 'Address byte with R/W = 1 (read). The target ACKs and now drives SDA.' });
    if (P.slow && !local) t.push({ k: 'W', l: 'SCL', s: 'stretched', by: 't', say: 'The DMI access is still running, so the target <b>stretches the clock</b>: it holds SCL low until the response is ready. The host simply waits; it never sees a &ldquo;busy&rdquo; code. Only the first response byte can be stretched; the watchdog bounds the wait.' });
    var last = P.mis === 'nack' ? 1 : 4;
    for (var j = 0; j <= last; j++) {
      var r = rsp[j], ack = j < 4 ? 'A' : (P.mis === 'ack5' ? 'A' : 'N');
      if (P.mis === 'nack' && j === last) ack = 'N';
      t.push({ k: 'B', v: r[0], l: und && j > 0 ? '??' : hx(r[0], 2), s: r[1], by: 't', ack: ack, bad: (P.mis === 'nack' && j === last) || (P.mis === 'ack5' && j === 4),
        say: j === 0 ? 'The <b>status</b> byte: 0 = success. The host ACKs to ask for the next byte.' + (dtm ? ' (Address 0x7F is <b>DTMSTS</b>, answered by the DTM itself: RX FIFO depth 8 in bits 15:8, overrun flag in bit 0.)' : P.op === 0 ? ' A poll returns the last completed DMI result without a new bus access.' : '') :
          P.mis === 'nack' && j === last ? '<b>Mistake: NACK before the 5th byte.</b> The target abandons the response and resynchronises at once. The op has already executed; the next request is served normally.' :
          j === 4 ? (P.mis === 'ack5' ? '<b>Mistake: ACK on the 5th byte.</b> An ACK asks for a 6th byte that does not exist.' : 'The 5th and last byte. The host <b>NACKs</b> it to say &ldquo;no more&rdquo;.') :
          und ? 'Response data of a write: whatever the Debug Module drove during the write; no defined meaning.' : 'Response byte <code>' + r[1] + '</code>, ACKed by the host.' });
    }
    if (P.mis === 'ack5') t.push({ k: 'W', l: 'SCL', s: 'held low', by: 't', bad: 1, say: 'With no 6th byte to send, the target holds SCL low until the <b>watchdog</b> releases the bus. The five bytes the host already has are valid.' });
    t.push({ k: 'P', l: 'P', s: 'STOP', by: 'h', say: '<b>STOP</b>: SDA rises while SCL is high. One request, one response, one bus transaction.' });
    return t;
  }

  function mount(root, opt) {
    addStyle();
    var P = { op: 1, addr: 0x04, data: 0x12345678, mis: opt.mis || 'ok', slow: opt.slow || 0 }, at = 0, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = 'arvic' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive I2C debug link: one DMI transaction on the bus');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">Debug over I2C<small>SDA + SCL, target address 0x30, bytes MSB-first</small></div><span class="state"></span></div>' +
      '<div class="row"><label>op <select name="op" aria-label="DMI operation"><option value="1">1 read</option><option value="2">2 write</option><option value="0">0 poll</option></select></label>' +
      '<label>addr <select name="addr" aria-label="DMI address"><option value="4">0x04 data0</option><option value="127">0x7F DTMSTS</option></select></label>' +
      '<label>host <select name="mis" aria-label="What the host does"><option value="ok">does it right</option><option value="stop">sends STOP before the read</option><option value="ack5">ACKs the 5th byte</option><option value="nack">NACKs after 2 bytes</option></select></label>' +
      '<label><input type="checkbox" name="slow"> slow DMI access (clock stretch)</label></div>' +
      '<ul class="toks" aria-label="bus transaction, step by step"></ul><div class="pic"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">arv_dtm_i2c &middot; I2C link &middot; interactive on the documentation website</div>' :
      '<div class="bot"><button data-a="reset" aria-label="Back to the start">&#x23EE;</button><button data-a="back" aria-label="Previous step">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button></div>');
    function col(n, fb) { var v = getComputedStyle(el).getPropertyValue(n).trim(); return v || fb; }

    function wave(tk) {
      var W = 700, x0 = 70, top = 14, RH = 46, cF = col('--c-fg', '#e6eaf2'), cM = col('--c-mu', '#9aa6bd'), cP = col('--c-ac', '#7cc0ea'), cT = col('--c-or', '#f07f2e');
      var s = '<svg viewBox="0 0 ' + W + ' 128" width="' + W + '" role="img" aria-label="SCL and SDA for the current step">';
      s += '<text x="8" y="' + (top + 22) + '" fill="' + cF + '" font-size="12" font-family="' + MONO + '">SCL</text><text x="8" y="' + (top + RH + 22) + '" fill="' + cF + '" font-size="12" font-family="' + MONO + '">SDA</text>';
      function y(r, v) { return top + r * RH + (v ? 8 : 32); }
      var scl = '', sda = [];
      if (tk.k === 'S' || tk.k === 'Sr' || tk.k === 'P') {
        var st = tk.k !== 'P', X = function (u) { return x0 + u * 100; };
        scl = 'M' + X(0) + ',' + y(0, tk.k === 'Sr' ? 0 : 1) + (tk.k === 'Sr' ? 'L' + X(0.6) + ',' + y(0, 0) + 'L' + X(0.6) + ',' + y(0, 1) : '') + 'L' + X(3.4) + ',' + y(0, 1) + 'L' + X(3.4) + ',' + y(0, 0) + 'L' + X(4.2) + ',' + y(0, 0);
        if (tk.k === 'P') scl = 'M' + X(0) + ',' + y(0, 0) + 'L' + X(1) + ',' + y(0, 0) + 'L' + X(1) + ',' + y(0, 1) + 'L' + X(4.2) + ',' + y(0, 1);
        var e = tk.k === 'P' ? 2.2 : 2;
        s += '<path d="M' + X(0) + ',' + y(1, st ? 1 : 0) + 'L' + X(e) + ',' + y(1, st ? 1 : 0) + 'L' + X(e) + ',' + y(1, st ? 0 : 1) + 'L' + X(4.2) + ',' + y(1, st ? 0 : 1) + '" fill="none" stroke="' + cP + '" stroke-width="2"/>';
        s += '<text x="' + (X(e) + 8) + '" y="' + (y(1, 0) + 24) + '" fill="' + cM + '" font-size="11" font-family="' + SANS + '">SDA ' + (st ? 'falls' : 'rises') + ' while SCL is high: ' + (st ? (tk.k === 'Sr' ? 'repeated START' : 'START') : 'STOP') + '</text>';
      } else if (tk.k === 'W') {
        var Xw = function (u) { return x0 + u * 100; };
        scl = 'M' + Xw(0) + ',' + y(0, 0) + 'L' + Xw(4.6) + ',' + y(0, 0) + (tk.bad ? '' : 'L' + Xw(4.6) + ',' + y(0, 1) + 'L' + Xw(5.4) + ',' + y(0, 1));
        s += '<text x="' + Xw(0.2) + '" y="' + (y(0, 0) + 14) + '" fill="' + cT + '" font-size="11" font-family="' + SANS + '">the target holds SCL low' + (tk.bad ? ' until its watchdog releases the bus' : ' until the response is ready') + '</text>';
        s += '<line x1="' + Xw(0) + '" y1="' + y(1, 1) + '" x2="' + Xw(5.4) + '" y2="' + y(1, 1) + '" stroke="' + cM + '" stroke-dasharray="4 3"/>';
      } else {
        var bw = (W - x0 - 20) / 9.4, Xb = function (u) { return x0 + 10 + u * bw; };
        scl = 'M' + (x0) + ',' + y(0, 0);
        for (var i = 0; i < 9; i++) scl += 'L' + Xb(i + 0.3) + ',' + y(0, 0) + 'L' + Xb(i + 0.3) + ',' + y(0, 1) + 'L' + Xb(i + 0.8) + ',' + y(0, 1) + 'L' + Xb(i + 0.8) + ',' + y(0, 0);
        scl += 'L' + (W - 10) + ',' + y(0, 0);
        var und = tk.l === '??';
        for (var b = 0; b < 9; b++) {
          var v = b < 8 ? (tk.v >> (7 - b)) & 1 : (tk.ack === 'A' ? 0 : 1), drv = b < 8 ? tk.by : (tk.by === 'h' ? 't' : 'h');
          var c = drv === 'h' ? cP : drv === 't' ? cT : cM, a = Xb(b - 0.1), z = Xb(b + 0.9);
          if (und && b < 8) s += '<rect x="' + (a + 2) + '" y="' + y(1, 1) + '" width="' + (z - a - 4) + '" height="' + (y(1, 0) - y(1, 1)) + '" rx="3" fill="' + cM + '" opacity=".25"/>';
          else s += '<line x1="' + a + '" y1="' + y(1, v) + '" x2="' + z + '" y2="' + y(1, v) + '" stroke="' + c + '" stroke-width="2.2"/>' + (b ? '<line x1="' + a + '" y1="' + y(1, 0) + '" x2="' + a + '" y2="' + y(1, 1) + '" stroke="' + c + '" stroke-width="1" opacity=".5"/>' : '');
          s += '<text x="' + ((a + z) / 2) + '" y="' + (y(1, 0) + 15) + '" text-anchor="middle" fill="' + (b < 8 ? cM : (tk.ack === 'A' ? '#4ade80' : '#f87171')) + '" font-size="10" font-family="' + MONO + '">' + (b < 8 ? 'b' + (7 - b) + (und ? '' : '=' + v) : (tk.ack === 'A' ? 'ACK' : 'NACK')) + '</text>';
        }
        s += '<text x="' + x0 + '" y="' + (y(1, 0) + 32) + '" fill="' + cM + '" font-size="10.5" font-family="' + SANS + '">blue: the host drives SDA &middot; orange: the target drives it &middot; the 9th clock is the receiver&rsquo;s ACK (low) or NACK (high)</text>';
      }
      if (scl) s += '<path d="' + scl + '" fill="none" stroke="' + cF + '" stroke-width="1.6"/>';
      return s + '</svg>';
    }

    function draw() {
      var fa = document.activeElement, fk = fa && el.contains(fa) && fa.getAttribute('data-i');
      draw0();
      if (fk !== null && fk !== undefined && fk !== false) { var nf = el.querySelector('[data-i="' + fk + '"]'); if (nf) nf.focus(); }
    }
    function draw0() {
      var T = tokens(P); at = Math.min(at, T.length - 1);
      el.querySelector('.toks').innerHTML = T.map(function (t, i) {
        var cls = 'tk ' + (t.k === 'W' ? 'w' : t.by) + (i > at ? ' future' : '') + (i === at ? ' now' : '') + (t.bad && i <= at ? ' bad' : '');
        var ack = t.ack ? ' <span class="' + (t.ack === 'A' ? 'a' : 'n') + '">' + t.ack + '</span>' : '';
        return '<li><button class="' + cls + '" data-i="' + i + '"' + (i === at ? ' aria-current="step"' : '') + ' aria-label="step ' + (i + 1) + ': ' + t.s + (t.k === 'B' ? ', 0x' + t.l + (t.ack === 'A' ? ', ACK' : ', NACK') : '') + '">' + t.l + ack + '<small>' + t.s + '</small></button></li>';
      }).join('');
      el.querySelector('.pic').innerHTML = wave(T[at]);
      el.querySelector('.say').innerHTML = T[at].say;
      el.querySelector('.state').textContent = 'step ' + (at + 1) + ' of ' + T.length;
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play'; el.querySelector('.say').setAttribute('aria-live', timer ? 'off' : 'polite');
      el.querySelector('[name=op]').value = String(P.op); el.querySelector('[name=addr]').value = String(P.addr);
      el.querySelector('[name=mis]').value = P.mis; el.querySelector('[name=slow]').checked = !!P.slow;
      return T;
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { var n = tokens(P).length; if (at >= n - 1) { stop(); draw(); return; } at++; draw(); timer = setTimeout(tick, 1300); }

    if (opt.record) {
      var n = tokens(P).length;
      if (opt.count) root.setAttribute('data-count', n);
      at = Math.min(opt.frame || 0, n - 1); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (b.hasAttribute('data-i')) { stop(); at = +b.getAttribute('data-i'); }
      else if (a === 'reset') { stop(); at = 0; }
      else if (a === 'back') { stop(); at = Math.max(0, at - 1); }
      else if (a === 'step') { stop(); at++; }
      else if (a === 'play') { if (timer) stop(); else if (reduce) at = 99; else { if (at >= tokens(P).length - 1) at = 0; tick(); return; } }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name');
      if (n === 'slow') P.slow = t.checked ? 1 : 0; else if (n === 'mis') P.mis = t.value; else P[n] = +t.value;
      stop(); at = 0; draw();
    });
    draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="i2c-link"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, mis: qs['case'] || 'ok', slow: +qs.slow || 0, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
