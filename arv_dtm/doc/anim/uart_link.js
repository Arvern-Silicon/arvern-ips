/*
 * Interactive UART debug link, for the arv_dtm_uart documentation ("Wire protocol").
 *
 * Mounts on every element with data-arv-anim="uart-link". Self-contained. Two scenes:
 *  - open the link: the host's first byte on RX (8-N-1, LSB-first). 0x80 is low for exactly
 *    8 bit-times, the DTM sets baud_div = round(low_run / 8), checks the line stays high
 *    about 1.5 bit-times, locks and echoes 0x80 at the measured rate. 0x40 fails that check
 *    (no lock, no echo); 0x00 is low for 9 bit-times, locks 12.5 % slow, and its echo
 *    reads 0x00 at the host's rate;
 *  - DMI request: [0x55][addr][d31:24..d7:0][op] -> [status][d31:24..d7:0] against a small
 *    model: data0 (0x04) holds what was written, DTMSTS (0x7F) is answered by the DTM
 *    (RX FIFO depth 64, overrun flag), op 0 returns the last completed result (DTMSTS
 *    and dmihardreset leave it unchanged), op 3 returns status 0, data 0. A write's
 *    response data has no defined meaning.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N; &count=1 writes the number of
 * frames into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvua{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvua *{box-sizing:border-box}',
    '.arvua .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvua .ttl{font-weight:700;font-size:15px}.arvua .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvua .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px;min-height:30px}',
    '.arvua .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.arvua button,.arvua select,.arvua input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvua button{cursor:pointer}.arvua .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvua .seg button:last-child{border-right:0}',
    '.arvua .seg button.on{background:var(--c-ac);color:#0b0f17;font-weight:600}',
    '.arvua button:focus-visible,.arvua select:focus-visible,.arvua input:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}.arvua .seg button:focus-visible{outline-offset:-3px}',
    '.arvua input{width:96px;font-family:ui-monospace,Menlo,monospace}.arvua input.n{width:64px}',
    '.arvua .state{font:700 13px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.arvua svg{display:block;max-width:100%;height:auto}',
    '.arvua .pic{overflow-x:auto}@media (max-width:640px){.arvua .pic svg{min-width:620px;max-width:none}}',
    '.arvua .frames{display:grid;grid-template-columns:auto 1fr;gap:6px 10px;align-items:center;margin:4px 0 6px;font-size:12px;color:var(--c-mu)}',
    '.arvua .bytes{display:flex;flex-wrap:wrap;gap:4px}',
    '.arvua .by{font:600 12.5px ui-monospace,Menlo,monospace;padding:3px 0;width:62px;text-align:center;border-radius:6px;border:1px solid var(--c-line);background:var(--c-card);line-height:1.25}',
    '.arvua .by small{display:block;font:10px Inter,system-ui,sans-serif;color:var(--c-mu)}',
    '.arvua .by.h{border-color:var(--c-ac)}.arvua .by.t{border-color:var(--c-or)}.arvua .by.sel{box-shadow:0 0 0 2px var(--c-tan)}',
    '.arvua .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvua .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}',
    '.arvua .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvua.rec{border-radius:0;border:0}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvua-style')) return;
    var s = document.createElement('style'); s.id = 'arvua-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  var MONO = 'ui-monospace,Menlo,monospace', SANS = 'Inter,system-ui,sans-serif';
  function hx(v, n) { return (v >>> 0).toString(16).toUpperCase().padStart(n, '0'); }
  /* 8-N-1 levels, one per bit-time: start, d0..d7, stop */
  function frame(b) { var l = [0]; for (var i = 0; i < 8; i++) l.push((b >> i) & 1); l.push(1); return l; }

  var REC = [['open', 0x80, 0], ['open', 0x80, 1], ['open', 0x80, 2], ['open', 0x80, 3],
    ['open', 0x00, 3], ['open', 0x40, 3],
    ['dmi', 0], ['dmi', 1], ['dmi', 2], ['dmi', 3]];
  var SCRIPT = [{ op: 2, addr: 0x04, data: 0x12345678 }, { op: 1, addr: 0x04, data: 0 }, { op: 0, addr: 0x04, data: 0 }, { op: 1, addr: 0x7F, data: 0 }];

  function mount(root, opt) {
    addStyle();
    var S = { scene: 'open', first: 0x80, n: 54, at: 3, op: 1, addr: 0x04, data: 0x12345678, sel: 0 };
    var M = { data0: 0, ovr: 0, last: { st: 0, d: 0 }, req: null, rsp: null, why: '' }, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = 'arvua' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive UART debug link: auto-baud and DMI requests');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">Debug over a UART<small>RX: host to DTM &middot; TX: DTM to host &middot; 8-N-1, LSB-first</small></div><span class="state"></span></div>' +
      '<div class="row"><span>show<span class="seg" data-g="scene"><button data-v="open">Open the link</button><button data-v="dmi">DMI request</button></span></span></div>' +
      '<div class="row ctl"></div><div class="mid"></div><div class="pic"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">arv_dtm_uart &middot; UART link &middot; interactive on the documentation website</div>' : '<div class="bot"></div>');
    function col(n, fb) { var v = getComputedStyle(el).getPropertyValue(n).trim(); return v || fb; }

    function controls() {
      var c = el.querySelector('.ctl'), b = el.querySelector('.bot');
      if (S.scene === 'open') {
        c.innerHTML = '<label>host&rsquo;s first byte <select name="first" aria-label="First byte the host sends"><option value="128">0x80 (the sync byte)</option><option value="0">0x00</option><option value="64">0x40</option></select></label>' +
          '<label>host bit period <input class="n" name="n" type="number" min="16" max="4096" aria-label="Host bit period in clk_i cycles"> <code>clk_i</code> cycles</label>';
        if (b) b.innerHTML = '<button data-a="reset" aria-label="Back to the start">&#x23EE;</button><button data-a="back" aria-label="Previous step">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button>';
        el.querySelector('[name=first]').value = String(S.first); el.querySelector('[name=n]').value = S.n;
      } else {
        c.innerHTML = '<label>op <select name="op" aria-label="DMI operation"><option value="1">1 read</option><option value="2">2 write</option><option value="0">0 poll</option><option value="3">3 dmihardreset</option></select></label>' +
          '<label>addr <select name="addr" aria-label="DMI address"><option value="4">0x04 data0</option><option value="127">0x7F DTMSTS</option></select></label>' +
          '<label>data 0x<input name="data" aria-label="Write data, hexadecimal"></label>';
        if (b) b.innerHTML = '<button data-a="send">Send request</button><button data-a="clear" aria-label="Reset the model">Reset model</button>';
        el.querySelector('[name=op]').value = String(S.op); el.querySelector('[name=addr]').value = String(S.addr); el.querySelector('[name=data]').value = hx(S.data, 8);
      }
    }

    /* ------- open the link ------- */
    function openModel() {
      var lv = frame(S.first), run = 0;
      while (run < lv.length && lv[run] === 0) run++;
      var after = 0; for (var i = run; i < lv.length && lv[i] === 1; i++) after++;
      if (run === lv.length) after = 0;
      var tail = run + after >= lv.length ? 99 : after;     // stop bit then idle: high for good
      var ok = tail >= 1.5, div = Math.round(run * S.n / 8);
      return { lv: lv, run: run, ok: ok, div: div, ratio: div / S.n };
    }
    function drawOpen() {
      var m = openModel(), W = 700, x0 = 92, span = 25, bw = (W - x0 - 10) / span, top = 22, RH = 62, X = function (u) { return x0 + u * bw; };
      var cP = col('--c-ac', '#7cc0ea'), cT = col('--c-or', '#f07f2e'), cF = col('--c-fg', '#e6eaf2'), cM = col('--c-mu', '#9aa6bd'), cTan = col('--c-tan', '#d9b48f');
      var s = '<svg viewBox="0 0 ' + W + ' ' + (top + 2 * RH + 26) + '" width="' + W + '" role="img" aria-label="RX and TX lines">';
      s += '<text x="8" y="' + (top + 24) + '" fill="' + cF + '" font-size="12" font-family="' + MONO + '">RX</text><text x="8" y="' + (top + 38) + '" fill="' + cM + '" font-size="10" font-family="' + SANS + '">host &rarr; DTM</text>';
      s += '<text x="8" y="' + (top + RH + 24) + '" fill="' + cF + '" font-size="12" font-family="' + MONO + '">TX</text><text x="8" y="' + (top + RH + 38) + '" fill="' + cM + '" font-size="10" font-family="' + SANS + '">DTM &rarr; host</text>';
      function y(r, v) { return top + r * RH + (v ? 8 : 34); }
      function line(r, levels, t0, w, c) {
        var d = 'M' + X(0) + ',' + y(r, 1) + 'L' + X(t0) + ',' + y(r, 1), cur = 1;
        levels.forEach(function (v, i) { var a = X(t0 + i * w); if (v !== cur) { d += 'L' + a + ',' + y(r, v); cur = v; } d += 'L' + X(t0 + (i + 1) * w) + ',' + y(r, v); });
        if (cur !== 1) d += 'L' + X(t0 + levels.length * w) + ',' + y(r, 1);
        d += 'L' + X(span) + ',' + y(r, 1);
        return '<path d="' + d + '" fill="none" stroke="' + c + '" stroke-width="2"/>';
      }
      var t0 = 1, lab = ['st', 'd0', 'd1', 'd2', 'd3', 'd4', 'd5', 'd6', 'd7', 'sp'];
      if (S.at >= 1) {
        s += line(0, m.lv, t0, 1, cP);
        lab.forEach(function (l, i) { s += '<text x="' + X(t0 + i + 0.5) + '" y="' + (y(0, 0) + 14) + '" text-anchor="middle" fill="' + cM + '" font-size="9.5" font-family="' + MONO + '">' + l + '</text>'; });
      } else s += line(0, [], 0, 1, cP);
      if (S.at >= 2) {
        var a = X(t0), z = X(t0 + m.run), yy = y(0, 1) - 6;
        s += '<path d="M' + a + ',' + (yy + 4) + 'L' + a + ',' + yy + 'L' + z + ',' + yy + 'L' + z + ',' + (yy + 4) + '" fill="none" stroke="' + cTan + '" stroke-width="1.4"/>';
        s += '<text x="' + ((a + z) / 2) + '" y="' + (yy - 4) + '" text-anchor="middle" fill="' + cTan + '" font-size="11" font-family="' + SANS + '">low run: ' + m.run + ' bit-times = ' + (m.run * S.n) + ' clk_i</text>';
      }
      var e0 = t0 + m.run + 1.6;
      if (S.at >= 3 && m.ok) {
        var w = m.ratio, ev = frame(0x80);
        s += line(1, ev, e0, w, cT);
        for (var k = 0; k < 10; k++) {
          var tm = e0 + k + 0.5, v = tm < e0 + 10 * w ? ev[Math.floor((tm - e0) / w)] : 1;
          s += '<circle cx="' + X(tm) + '" cy="' + (y(1, v) + (v ? -6 : 6)) + '" r="3" fill="#4ade80"/>';
        }
        s += '<text x="' + X(0.3) + '" y="' + (y(1, 1) - 8) + '" fill="' + cM + '" font-size="10.5" font-family="' + SANS + '">echo 0x80 at the measured rate &middot; green dots: where the host samples it</text>';
      } else s += line(1, [], 0, 1, cT);
      el.querySelector('.pic').innerHTML = s + '</svg>';
      el.querySelector('.mid').innerHTML = '';
      var host = 0; if (m.ok) { var ev2 = frame(0x80); for (var j = 1; j <= 8; j++) { var tt = j + 0.5; host |= (tt < 10 * m.ratio ? ev2[Math.floor(tt / m.ratio)] : 1) << (j - 1); } }
      el.querySelector('.state').textContent = S.at < 2 ? 'link: unlocked' : !m.ok ? 'link: not locked' : host === 0x80 ? (S.at >= 3 ? 'link: up' : 'locked, div ' + m.div) : 'locked wrong, div ' + m.div;
      var b0 = '0x' + hx(S.first, 2);
      if (S.at === 0) return 'The line idles <b>high</b>. The DTM does not know the host&rsquo;s baud rate: until it is locked it decodes no byte at all; it only measures the first low run it sees.';
      if (S.at === 1) return 'The host sends ' + b0 + ': a start bit (low), eight data bits <b>LSB-first</b>, a stop bit (high). ' + (S.first === 0x80 ? 'Sent LSB-first, 0x80 is the start bit and d0..d6 low, then d7 high: <b>exactly 8 bit-times low</b>.' : 'Its low run is ' + m.run + ' bit-times.');
      if (S.at === 2) return 'The DTM counts <code>clk_i</code> cycles across the low run (' + (m.run * S.n) + ') and divides by 8: <code>baud_div</code> = ' + m.div + '. ' +
        (m.ok ? 'The line then stays high for more than 1.5 bit-times, so the measurement is accepted.' : 'But the line goes low again after only ' + (frame(S.first).slice(m.run).indexOf(0)) + ' bit-time: a byte with an early internal falling edge. The measurement is rejected and the DTM re-arms.');
      if (!m.ok) return 'No lock, so no echo. The host times out and sends <b>0x80</b>, the only byte whose low run is exactly 8 bit-times.';
      if (host === 0x80) return 'Locked at the host&rsquo;s rate. The DTM sends <b>0x80</b> back at the measured rate; the host reads 0x80, so the link is up. This echo is the only byte the DTM ever sends unasked. Requests can start.';
      return 'Nine bit-times low, so the DTM locks <b>about 12.5 % slow</b> (<code>baud_div</code> ' + m.div + ' instead of ' + S.n + '). Its echo comes back stretched, and the host, sampling at its own rate, reads <b>0x' + hx(host, 2) + '</b>, not 0x80. A garbled echo tells the host something is wrong. It resends 0x80 a bounded number of times, then sends a <b>break</b> (RX held low): the break unlocks the DTM from any state and is what recovers this case.';
    }

    /* ------- DMI request ------- */
    function exec(r) {
      var st = 0, d = 0, why;
      if (r.addr === 0x7F && (r.op === 1 || r.op === 2)) {
        d = (64 << 8) | M.ovr;
        if (r.op === 2 && (r.data & 1)) M.ovr = 0;
        why = 'Address 0x7F is <b>DTMSTS</b>, answered by the DTM itself: it never reaches the Debug Module. It reads the RX FIFO depth (64 = 0x40, bits 15:8) and the overrun flag (bit 0)' + (r.op === 2 ? '; a write with bit 0 = 1 clears the flag and returns the word as it was before.' : '.') + ' A later poll still returns the last DMI result.';
        return { st: 0, d: d, why: why };
      }
      if (r.op === 3) return { st: 0, d: 0, why: '<b>dmihardreset</b> returns status 0 and data 0 and changes nothing: the DTM only parses a request after the previous one has completed, so there is never a transfer to abandon. It exists so that the op set matches JTAG. A later poll still returns the last DMI result.' };
      if (r.op === 0) return { st: M.last.st, d: M.last.d, und: M.last.und, why: 'A <b>poll</b> makes no bus access: it returns the last completed DMI result again. A host uses it to fetch a result it missed.' };
      if (r.op === 2) { M.data0 = r.data >>> 0; M.last = { st: 0, d: 0, und: 1 }; return { st: 0, d: 0, und: 1, why: 'The write goes to the Debug Module over the DMI bus; <code>data0</code> now holds 0x' + hx(r.data, 8) + '. Status 0 = success. The data bytes of a write&rsquo;s response are whatever the DM drove during the write: they carry no meaning.' }; }
      M.last = { st: 0, d: M.data0 };
      return { st: 0, d: M.data0, why: 'The read goes to the Debug Module over the DMI bus. The response waits until the access completes, so the host never sees a &ldquo;busy&rdquo; code, only a status byte that arrives later. Status 0 = success.' };
    }
    function send(r) { M.req = r; M.rsp = exec(r); S.sel = 0; }
    function drawDmi() {
      var r = M.req, p = M.rsp, mid = el.querySelector('.mid');
      if (!r) { mid.innerHTML = ''; el.querySelector('.pic').innerHTML = ''; el.querySelector('.state').textContent = 'link: up'; return 'Pick an op, an address and data, then send. Every request is the same 7 bytes, starting with the sync byte 0x55; every response is 5 bytes.'; }
      var rq = [[0x55, 'sync'], [r.addr, 'addr'], [(r.data >>> 24) & 255, 'd31:24'], [(r.data >>> 16) & 255, 'd23:16'], [(r.data >>> 8) & 255, 'd15:8'], [r.data & 255, 'd7:0'], [r.op, 'op']];
      var rs = [[p.st, 'status'], [(p.d >>> 24) & 255, 'd31:24'], [(p.d >>> 16) & 255, 'd23:16'], [(p.d >>> 8) & 255, 'd15:8'], [p.d & 255, 'd7:0']];
      var all = rq.map(function (x) { return [x[0], x[1], 'h']; }).concat(rs.map(function (x, i) { return [x[0], x[1], 't', p.und && i > 0]; }));
      function box(x, i) { return '<button class="by ' + x[2] + (S.sel === i ? ' sel' : '') + '" data-b="' + i + '" aria-label="byte ' + x[1] + ', 0x' + hx(x[0], 2) + '">' + (x[3] ? '??' : hx(x[0], 2)) + '<small>' + x[1] + '</small></button>'; }
      mid.innerHTML = '<div class="frames"><span>request</span><div class="bytes">' + all.slice(0, 7).map(box).join('') + '</div><span>response</span><div class="bytes">' + all.slice(7).map(function (x, i) { return box(x, i + 7); }).join('') + '</div></div>';
      // one byte on the wire
      var b = all[S.sel], lv = frame(b[0]), W = 700, x0 = 92, bw = (W - x0 - 40) / 10, top = 14, X = function (u) { return x0 + u * bw; };
      var c = b[2] === 'h' ? col('--c-ac', '#7cc0ea') : col('--c-or', '#f07f2e'), cF = col('--c-fg', '#e6eaf2'), cM = col('--c-mu', '#9aa6bd');
      var s = '<svg viewBox="0 0 ' + W + ' 78" width="' + W + '" role="img" aria-label="the selected byte on the wire">';
      s += '<text x="8" y="' + (top + 22) + '" fill="' + cF + '" font-size="12" font-family="' + MONO + '">' + (b[2] === 'h' ? 'RX' : 'TX') + ' 0x' + (b[3] ? '??' : hx(b[0], 2)) + '</text>';
      var d = 'M' + (x0 - 14) + ',' + (top + 8) + 'L' + X(0) + ',' + (top + 8), cur = 1;
      lv.forEach(function (v, i) { if (v !== cur) { d += 'L' + X(i) + ',' + (top + (v ? 8 : 34)); cur = v; } d += 'L' + X(i + 1) + ',' + (top + (v ? 8 : 34)); });
      d += 'L' + (W - 10) + ',' + (top + 8);
      if (!b[3]) s += '<path d="' + d + '" fill="none" stroke="' + c + '" stroke-width="2"/>';
      ['start', 'd0', 'd1', 'd2', 'd3', 'd4', 'd5', 'd6', 'd7', 'stop'].forEach(function (l, i) {
        s += '<text x="' + X(i + 0.5) + '" y="' + (top + 52) + '" text-anchor="middle" fill="' + cM + '" font-size="10" font-family="' + MONO + '">' + l + (i > 0 && i < 9 && !b[3] ? '=' + lv[i] : '') + '</text>';
      });
      el.querySelector('.pic').innerHTML = s + '</svg>';
      el.querySelector('.state').textContent = 'op ' + r.op + ' → status ' + p.st;
      return p.why + (opt.record ? '' : ' <span style="color:var(--c-mu)">Click a byte to see it on the wire, LSB first.</span>');
    }

    function draw() {
      var fa = document.activeElement, fk = fa && el.contains(fa) && fa.getAttribute('data-b');
      draw0();
      if (fk !== null && fk !== undefined && fk !== false) { var nf = el.querySelector('[data-b="' + fk + '"]'); if (nf) nf.focus(); }
    }
    function draw0() {
      [].forEach.call(el.querySelectorAll('.seg'), function (g) {
        var k = g.getAttribute('data-g');
        [].forEach.call(g.querySelectorAll('button'), function (b) { var on = String(S[k]) === b.getAttribute('data-v'); b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false'); });
      });
      el.querySelector('.say').innerHTML = S.scene === 'open' ? drawOpen() : drawDmi();
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play'; el.querySelector('.say').setAttribute('aria-live', timer ? 'off' : 'polite');
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (S.at >= 3) { stop(); draw(); return; } S.at++; draw(); timer = setTimeout(tick, 1400); }

    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', REC.length);
      var r = REC[Math.min(opt.frame || 0, REC.length - 1)];
      S.scene = r[0];
      if (r[0] === 'open') { S.first = r[1]; S.at = r[2]; }
      else { for (var i = 0; i <= r[1]; i++) send(SCRIPT[i]); S.op = SCRIPT[r[1]].op; S.addr = SCRIPT[r[1]].addr; S.data = SCRIPT[r[1]].data || 0x12345678; S.sel = 0; }
      controls(); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var g = b.parentNode.getAttribute('data-g'), a = b.getAttribute('data-a');
      if (b.hasAttribute('data-b')) { S.sel = +b.getAttribute('data-b'); }
      else if (g === 'scene') { stop(); S.scene = b.getAttribute('data-v'); controls(); }
      else if (a === 'reset') { stop(); S.at = 0; }
      else if (a === 'back') { stop(); S.at = Math.max(0, S.at - 1); }
      else if (a === 'step') { stop(); S.at = Math.min(3, S.at + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) S.at = 3; else { if (S.at >= 3) S.at = 0; tick(); return; } }
      else if (a === 'send') { send({ op: S.op, addr: S.addr, data: S.data }); }
      else if (a === 'clear') { M = { data0: 0, ovr: 0, last: { st: 0, d: 0 }, req: null, rsp: null }; }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name');
      if (n === 'first') { S.first = +t.value; S.at = 3; }
      else if (n === 'n') { var v = parseInt(t.value, 10); if (v >= 16 && v <= 4096) S.n = v; else t.value = S.n; }
      else if (n === 'op') S.op = +t.value;
      else if (n === 'addr') S.addr = +t.value;
      else if (n === 'data') { var d = parseInt(t.value, 16); if (!isNaN(d)) S.data = d >>> 0; t.value = hx(S.data, 8); }
      draw();
    });
    controls(); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="uart-link"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
