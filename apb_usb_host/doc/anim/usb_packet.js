/*
 * Interactive low-speed USB packet encoder, for the apb_usb_host documentation
 * ("Transactions").
 *
 * Mounts on every element with data-arv-anim="usb-packet". Self-contained. Two scenes:
 *  - one packet as the host sends it: SETUP / IN / OUT token (address 0 or 1), DATA0 /
 *    DATA1 with 0-8 bytes, ACK, or the keep-alive (EOP only). Fields, bits LSB-first,
 *    bit stuffing (a 0 after six 1s, the sync's last 1 counted, also before the EOP),
 *    NRZI (a 0 is a transition, a 1 none) on D+/D- with the low-speed polarity
 *    (J = D- high), then the EOP: two bit times of SE0, one of driven J, lines released.
 *    The encoder below is a transcription of the serial engine's transmit state machine;
 *  - a transaction: the packets in order, who drives each, the gaps (4 idle bit times
 *    before a host packet, a device answer within 24 bit times) and what the port does
 *    with the outcome.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N; &count=1 writes the number of
 * frames into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvup{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);--c-gr:#4ade80;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvup *{box-sizing:border-box}',
    '.arvup .top{display:flex;flex-wrap:wrap;gap:10px 16px;align-items:center;justify-content:space-between;margin-bottom:10px}',
    '.arvup .ttl{font-weight:700;font-size:15px}.arvup .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvup .row{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px;min-height:30px}',
    '.arvup .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.arvup button,.arvup select,.arvup input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 9px}',
    '.arvup button{cursor:pointer}.arvup .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvup .seg button:last-child{border-right:0}',
    '.arvup .seg button.on{background:var(--c-ac);color:#0b0f17;font-weight:600}',
    '.arvup button:focus-visible,.arvup select:focus-visible,.arvup input:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.arvup input{font-family:ui-monospace,Menlo,monospace}.arvup input.n{width:56px}.arvup input.b{width:215px}',
    '.arvup .state{font:700 13px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.arvup svg{display:block;max-width:100%;height:auto}.arvup .pic{overflow-x:auto}.arvup .pic svg{min-width:640px}',
    '.arvup input[aria-invalid=true]{border-color:#f87171;box-shadow:0 0 0 1px #f87171}.arvup .err{color:#f87171;font-size:12px}',
    '.arvup .flds{display:flex;flex-wrap:wrap;gap:4px;margin:2px 0 8px}',
    '.arvup .fd{font:600 12.5px ui-monospace,Menlo,monospace;padding:3px 8px;border-radius:6px;border:1px solid var(--c-line);background:var(--c-card);line-height:1.3;text-align:center}',
    '.arvup .fd small{display:block;font:10.5px Inter,system-ui,sans-serif;color:var(--c-mu)}',
    '.arvup .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvup .bot{display:flex;flex-wrap:wrap;gap:8px 14px;align-items:center}',
    '.arvup .foot{margin-top:10px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvup.rec{border-radius:0;border:0}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvup-style')) return;
    var s = document.createElement('style'); s.id = 'arvup-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  var MONO = 'ui-monospace,Menlo,monospace', SANS = 'Inter,system-ui,sans-serif';
  function hx(v, n) { return (v >>> 0).toString(16).toUpperCase().padStart(n, '0'); }

  /*ENC*/
  var PID = { OUT: 0x1, IN: 0x9, SETUP: 0xD, DATA0: 0x3, DATA1: 0xB, ACK: 0x2, NAK: 0xA, STALL: 0xE };
  /* CRC5 as the serial engine computes it: x^5 + x^2 + 1, preset 11111, over {ep, addr} LSB first */
  function crc5(addr, ep) {
    var d = (ep << 7) | addr, c = 0x1F;
    for (var i = 0; i < 11; i++) { var f = ((d >> i) & 1) ^ ((c >> 4) & 1); c = ((c << 1) & 0x1F) ^ (f ? 0x05 : 0); }
    return c;
  }
  /* one CRC16 step: x^16 + x^15 + x^2 + 1, register MSB-first */
  function crc16(c, b) { var f = b ^ ((c >> 15) & 1); return ((c << 1) & 0xFFFF) ^ (f ? 0x8005 : 0); }
  /*
   * Transmit one packet, tick by tick, as the serial engine's S_TX / S_EOP states do.
   * kind: 'KEEP' | 'TOKEN' | 'DATA' | 'HS'. Returns symbols
   * {lv:'J'|'K'|'SE0'|'REL', bit, stuff, ph:'SYNC'|'PID'|'PAY'|'CRC'|'EOP', byte, pos}.
   */
  function encode(p) {
    var out = [], kind = p.kind;
    if (kind === 'KEEP') return [{ lv: 'SE0', ph: 'EOP' }, { lv: 'SE0', ph: 'EOP' }, { lv: 'J', ph: 'EOP', drv: 1 }, { lv: 'REL', ph: 'EOP' }];
    var tok = kind === 'TOKEN', len = p.data ? p.data.length : 0;
    var c5 = tok ? crc5(p.addr, p.ep) : 0;
    var tb1 = tok ? ((((~c5 >> 0) & 1) << 7) | (((~c5 >> 1) & 1) << 6) | (((~c5 >> 2) & 1) << 5) | (((~c5 >> 3) & 1) << 4) | (((~c5 >> 4) & 1) << 3) | (p.ep >> 1)) : 0;
    var ones = 0, lvl = 0, sr = 0x80, ph = 'SYNC', bitn = 0, bcnt = 0, crc = 0xFFFF, byteNo = 0, guard = 0;
    for (;;) {
      if (++guard > 400) break;
      if (ones === 6) { ones = 0; lvl ^= 1; out.push({ lv: lvl ? 'K' : 'J', bit: 0, stuff: 1, ph: ph, byte: byteNo }); continue; }
      if (ph === 'CRC' && bcnt === 0) break;                                   /* first SE0 bit of the EOP */
      var bit = ph === 'CRC' ? ((crc >> 15) & 1) ^ 1 : sr & 1;
      ones = bit ? ones + 1 : 0;
      lvl = lvl ^ (bit ^ 1);
      out.push({ lv: lvl ? 'K' : 'J', bit: bit, ph: ph, byte: byteNo, pos: bitn });
      sr = sr >> 1;
      if (ph === 'PAY') crc = crc16(crc, bit); else if (ph === 'CRC') crc = ((crc << 1) & 0xFFFF) | 1;
      if (bitn === 7) {
        bitn = 0;
        if (ph === 'SYNC') { ph = 'PID'; sr = ((~p.pid & 0xF) << 4) | p.pid; byteNo = 0; }
        else if (ph === 'PID') {
          if (kind === 'HS') ph = 'CRC';
          else if (!tok && len === 0) { ph = 'CRC'; bcnt = 14; }
          else { ph = 'PAY'; sr = tok ? (((p.ep & 1) << 7) | p.addr) : p.data[0]; bcnt = 1; byteNo = 0; }
        } else if (ph === 'PAY') {
          byteNo++;
          if (tok ? bcnt === 2 : bcnt === len) { ph = 'CRC'; bcnt = tok ? 0 : 14; byteNo = 0; }
          else { sr = tok ? tb1 : p.data[bcnt]; bcnt++; }
        } else { bcnt = (bcnt + 1) & 15; byteNo++; }
      } else bitn++;
    }
    out.push({ lv: 'SE0', ph: 'EOP' }, { lv: 'SE0', ph: 'EOP' }, { lv: 'J', ph: 'EOP', drv: 1 }, { lv: 'REL', ph: 'EOP' });
    return out;
  }
  function crc16Of(bytes) { var c = 0xFFFF; bytes.forEach(function (b) { for (var i = 0; i < 8; i++) c = crc16(c, (b >> i) & 1); }); return c; }
  /* the CRC16 as transmitted: complemented, MSB of the register first -> wire bytes low, high */
  function crc16Wire(bytes) { var c = crc16Of(bytes) ^ 0xFFFF, r = 0; for (var i = 0; i < 16; i++) r |= ((c >> (15 - i)) & 1) << i; return r; }
  function crc5Wire(addr, ep) { var c = crc5(addr, ep) ^ 0x1F, r = 0; for (var i = 0; i < 5; i++) r |= ((c >> (4 - i)) & 1) << i; return r; }
  /*END*/

  var PKT = {
    IN: { kind: 'TOKEN', pid: 'IN' }, SETUP: { kind: 'TOKEN', pid: 'SETUP' }, OUT: { kind: 'TOKEN', pid: 'OUT' },
    DATA0: { kind: 'DATA', pid: 'DATA0' }, DATA1: { kind: 'DATA', pid: 'DATA1' }, ACK: { kind: 'HS', pid: 'ACK' }, KEEP: { kind: 'KEEP' }
  };
  var REPORT = [0x00, 0x00, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00];
  var GETDESC = [0x80, 0x06, 0x00, 0x01, 0x00, 0x00, 0x08, 0x00];
  var REC = [['enc', 'IN', 0], ['enc', 'IN', 1], ['enc', 'IN', 2], ['enc', 'IN', 3], ['enc', 'IN', 4],
    ['enc', 'DATA0', 4, GETDESC], ['enc', 'DATA1', 4, [0xFF, 0xFF]], ['enc', 'KEEP', 4],
    ['txn', 'poll', 'report'], ['txn', 'poll', 'nak'], ['txn', 'poll', 'none'], ['txn', 'setup', 'ack'], ['txn', 'status', 'stall']];

  function mount(root, opt) {
    addStyle();
    var S = { scene: 'enc', pkt: 'IN', addr: 1, ep: 1, data: GETDESC.slice(), at: 4, txn: 'poll', ans: 'report' }, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = 'arvup' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive low-speed USB packet encoder and transactions');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">Low-speed USB on the wire<small>1.5 Mbit/s &middot; LSB-first &middot; NRZI &middot; idle J = D&minus; high</small></div><span class="state"></span></div>' +
      '<div class="row"><span>show<span class="seg" data-g="scene"><button data-v="enc">One packet</button><button data-v="txn">A transaction</button></span></span></div>' +
      '<div class="row ctl"></div><div class="mid"></div><div class="pic"></div><div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">apb_usb_host &middot; packets on the wire &middot; interactive on the documentation website</div>' : '<div class="bot"></div>');
    function col(n, fb) { var v = getComputedStyle(el).getPropertyValue(n).trim(); return v || fb; }
    function C() {
      return { ac: col('--c-ac', '#7cc0ea'), or: col('--c-or', '#f07f2e'), fg: col('--c-fg', '#e6eaf2'), mu: col('--c-mu', '#9aa6bd'),
        tan: col('--c-tan', '#d9b48f'), gr: '#4ade80', line: col('--c-line', '#2a3a57'), card: col('--c-card', '#172033') };
    }

    function controls() {
      var c = el.querySelector('.ctl'), b = el.querySelector('.bot');
      if (S.scene === 'enc') {
        c.innerHTML = '<label>packet <select name="pkt" aria-label="Packet the host sends">' +
          '<option value="IN">IN token</option><option value="SETUP">SETUP token</option><option value="OUT">OUT token</option>' +
          '<option value="DATA0">DATA0</option><option value="DATA1">DATA1</option><option value="ACK">ACK handshake</option><option value="KEEP">keep-alive (EOP only)</option></select></label>' +
          '<span class="tk"><label>address <select name="addr" aria-label="Device address"><option value="0">0</option><option value="1">1</option></select></label> ' +
          '<label>endpoint <input class="n" name="ep" type="number" min="0" max="15" aria-label="Endpoint number, 0 to 15" aria-describedby="arvup-err"></label></span>' +
          '<span class="dt"><label>bytes <input class="b" name="data" aria-label="Data bytes, hexadecimal, at most 8" aria-describedby="arvup-err"></label></span><span class="err" id="arvup-err" role="status"></span>';
        if (b) b.innerHTML = '<button data-a="reset" aria-label="Back to the start">&#x23EE;</button><button data-a="back" aria-label="Previous step">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button>';
        el.querySelector('[name=pkt]').value = S.pkt; el.querySelector('[name=addr]').value = String(S.addr);
        el.querySelector('[name=ep]').value = S.ep; el.querySelector('[name=data]').value = S.data.map(function (x) { return hx(x, 2); }).join(' ');
        var k = PKT[S.pkt].kind;
        el.querySelector('.tk').style.display = k === 'TOKEN' ? '' : 'none';
        el.querySelector('[name=ep]').disabled = S.pkt !== 'IN';
        el.querySelector('.dt').style.display = k === 'DATA' ? '' : 'none';
      } else {
        c.innerHTML = '<label>transaction <select name="txn" aria-label="Transaction"><option value="poll">IN poll of the interrupt endpoint</option>' +
          '<option value="setup">SETUP stage of a control request</option><option value="status">OUT status stage</option></select></label>' +
          '<label>device answers <select name="ans" aria-label="What the device answers"></select></label>';
        if (b) b.innerHTML = '';
        var o = ANS[S.txn]; if (!o.some(function (x) { return x[0] === S.ans; })) S.ans = o[0][0];
        el.querySelector('[name=ans]').innerHTML = o.map(function (x) { return '<option value="' + x[0] + '">' + x[1] + '</option>'; }).join('');
        el.querySelector('[name=txn]').value = S.txn; el.querySelector('[name=ans]').value = S.ans;
      }
    }

    function packet() {
      var d = PKT[S.pkt], p = { kind: d.kind, pid: PID[d.pid] || 0, addr: S.addr, ep: S.pkt === 'IN' ? S.ep : 0, data: d.kind === 'DATA' ? S.data : [] };
      return p;
    }

    /* ------- one packet ------- */
    function fieldOf(s, p) {
      if (s.ph === 'SYNC') return 'SYNC';
      if (s.ph === 'PID') return 'PID';
      if (s.ph === 'EOP') return 'EOP';
      if (p.kind === 'TOKEN') return null; /* by bit index, below */
      return s.ph === 'PAY' ? 'DATA' : 'CRC16';
    }
    function drawEnc() {
      var p = packet(), all = encode(p), k = p.kind, c = C();
      /* label each symbol with its field; token payload bits by their index (stuff bits take the field of the bit before) */
      var tokIdx = 0, prevF = 'SYNC';
      all.forEach(function (s) {
        var f = fieldOf(s, p);
        if (f === null) { if (s.stuff) f = prevF; else { f = tokIdx < 7 ? 'ADDR' : tokIdx < 11 ? 'ENDP' : 'CRC5'; tokIdx++; } }
        if (s.stuff && f !== 'EOP') f = prevF;
        s.f = f; prevF = f;
      });
      var at = S.at;
      var sym = all.filter(function (s) { return (at >= 2 || !s.stuff) && (at >= 4 || s.ph !== 'EOP'); });
      if (k === 'KEEP') sym = at >= 4 ? all : [];
      /* field strip */
      var pidByte = ((~p.pid & 0xF) << 4) | p.pid, F = [];
      F.push(['SYNC', k === 'KEEP' ? '&mdash;' : '0x80', k === 'KEEP' ? 'none' : '8 bits']);
      if (k !== 'KEEP') F.push(['PID', '0x' + hx(pidByte, 2), S.pkt + ': ' + bin(p.pid, 4) + ' + check ' + bin(~p.pid & 0xF, 4)]);
      if (k === 'TOKEN') { F.push(['ADDR', String(p.addr), '7 bits']); F.push(['ENDP', String(p.ep), '4 bits']); F.push(['CRC5', bin(crc5Wire(p.addr, p.ep), 5, 1), '5 bits, first sent on the left']); }
      if (k === 'DATA') { F.push(['DATA', p.data.length ? p.data.map(function (x) { return hx(x, 2); }).join(' ') : '(none)', p.data.length + ' byte' + (p.data.length === 1 ? '' : 's')]); var w = crc16Wire(p.data); F.push(['CRC16', hx(w & 255, 2) + ' ' + hx(w >> 8, 2), '2 bytes, low first']); }
      F.push(['EOP', 'SE0 SE0 J', 'then released']);
      var FC = { SYNC: c.mu, PID: c.ac, ADDR: c.tan, ENDP: c.gr, CRC5: c.or, DATA: c.ac, CRC16: c.or, EOP: c.fg };
      el.querySelector('.mid').innerHTML = '<div class="flds">' + F.map(function (f) { return '<div class="fd" style="border-color:' + FC[f[0]] + '"><small>' + f[0] + '</small>' + f[1] + '<small>' + f[2] + '</small></div>'; }).join('') + '</div>';
      /* lanes */
      var PER = 40, pre = 2, W = 760, x0 = 50, bw = (W - x0 - 6) / PER, LH = 128;
      var seq = [];
      for (var i = 0; i < pre; i++) seq.push({ lv: 'IDLE', f: '' });
      sym.forEach(function (s) { seq.push(s); });
      if (at >= 4) seq.push({ lv: 'IDLE', f: '' }, { lv: 'IDLE', f: '' });
      var lanes = Math.max(1, Math.ceil(seq.length / PER)), H = lanes * LH + 4;
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" role="img" aria-label="Packet bits and D+ D- levels">';
      var stuffN = all.filter(function (x) { return x.stuff; }).length;
      for (var L = 0; L < lanes; L++) {
        var y0 = L * LH + 2, part = seq.slice(L * PER, (L + 1) * PER);
        var yF = y0, yB = y0 + 32, yL = y0 + 47, yP = y0 + 58, yM = y0 + 98, amp = 18;
        s += lab(8, yB, 'bit', c.mu) + (at >= 3 ? lab(8, yL, 'line', c.mu) + lab(8, yP + 14, 'D+', c.fg, MONO, 12) + lab(8, yM + 14, 'D−', c.fg, MONO, 12) : '');
        /* field bands */
        var j = 0;
        while (j < part.length) {
          var f = part[j].f, e = j; while (e + 1 < part.length && part[e + 1].f === f) e++;
          if (f) {
            var xa = x0 + j * bw + 1, xb = x0 + (e + 1) * bw - 1, cc = FC[f] || c.mu;
            s += '<rect x="' + xa + '" y="' + (yF + 2) + '" width="' + (xb - xa) + '" height="16" rx="3" fill="' + cc + '" fill-opacity="0.18" stroke="' + cc + '" stroke-opacity="0.7"/>';
            if (xb - xa > 34) s += '<text x="' + ((xa + xb) / 2) + '" y="' + (yF + 14) + '" text-anchor="middle" fill="' + c.fg + '" font-size="10.5" font-family="' + SANS + '">' + f + '</text>';
          }
          j = e + 1;
        }
        /* bits, line letters, waves */
        var dP = '', dM = '', relP = '', relM = '';
        part.forEach(function (q, ii) {
          var x = x0 + ii * bw, xm = x + bw / 2;
          if (q.stuff && at >= 2) {
            if (at >= 3) s += '<rect x="' + x + '" y="' + (yB + 4) + '" width="' + bw + '" height="' + (yM + amp + 6 - yB - 4) + '" fill="' + c.tan + '" fill-opacity="0.13"/>';
            s += '<rect x="' + (x + 1) + '" y="' + (yB - 12) + '" width="' + (bw - 2) + '" height="16" rx="3" fill="' + c.tan + '" fill-opacity="0.25" stroke="' + c.tan + '"/>';
          }
          if (q.bit !== undefined && at >= 1) s += '<text x="' + xm + '" y="' + yB + '" text-anchor="middle" fill="' + (q.stuff ? c.tan : c.fg) + '" font-size="11" font-weight="' + (q.stuff ? 700 : 400) + '" font-family="' + MONO + '">' + q.bit + '</text>';
          if (at >= 3 && q.lv !== 'IDLE') s += '<text x="' + xm + '" y="' + yL + '" text-anchor="middle" fill="' + (q.lv === 'REL' ? c.mu : q.lv === 'SE0' ? c.or : c.ac) + '" font-size="' + (q.lv === 'SE0' ? 8 : 9.5) + '" font-family="' + MONO + '">' + (q.lv === 'SE0' ? 'SE0' : q.lv === 'REL' ? '' : q.lv) + '</text>';
          if (at >= 3) {
            var hp = q.lv === 'K', hm = q.lv === 'J' || q.lv === 'IDLE' || q.lv === 'REL';
            var undriven = q.lv === 'IDLE' || q.lv === 'REL';
            var yp = hp ? yP : yP + amp + 4, ym = hm ? yM : yM + amp + 4;
            var segP = 'M' + x + ',' + yp + 'L' + (x + bw) + ',' + yp, segM = 'M' + x + ',' + ym + 'L' + (x + bw) + ',' + ym;
            if (undriven) { relP += segP; relM += segM; } else { dP += segP; dM += segM; }
            if (ii > 0) {
              var pq = part[ii - 1], php = pq.lv === 'K', phm = pq.lv === 'J' || pq.lv === 'IDLE' || pq.lv === 'REL';
              if (php !== hp) dP += 'M' + x + ',' + yP + 'L' + x + ',' + (yP + amp + 4);
              if (phm !== hm) dM += 'M' + x + ',' + yM + 'L' + x + ',' + (yM + amp + 4);
            }
          }
        });
        if (at >= 3) {
          s += '<path d="' + dP + '" fill="none" stroke="' + c.ac + '" stroke-width="2"/><path d="' + dM + '" fill="none" stroke="' + c.ac + '" stroke-width="2"/>';
          s += '<path d="' + relP + '" fill="none" stroke="' + c.mu + '" stroke-width="1.5" stroke-dasharray="3 3"/><path d="' + relM + '" fill="none" stroke="' + c.mu + '" stroke-width="1.5" stroke-dasharray="3 3"/>';
        }
      }
      el.querySelector('.pic').innerHTML = s + '</svg>';
      var nb = all.filter(function (x) { return x.bit !== undefined; }).length;
      el.querySelector('.state').textContent = k === 'KEEP' ? 'keep-alive: 4 bit times' : nb + ' bits' + (stuffN ? ' + ' + stuffN + ' stuffed' : '') + ' + EOP';
      return say(p, at, stuffN);
    }
    function bin(v, n, lsbFirst) { var s = ''; for (var i = 0; i < n; i++) s = lsbFirst ? s + ((v >> i) & 1) : ((v >> i) & 1) + s; return s; }
    function lab(x, y, t, cl, ff, fs) { return '<text x="' + x + '" y="' + y + '" fill="' + cl + '" font-size="' + (fs || 10.5) + '" font-family="' + (ff || SANS) + '">' + t + '</text>'; }
    function say(p, at, stuffN) {
      var k = p.kind;
      if (k === 'KEEP') return 'The <b>keep-alive</b> is a low-speed EOP alone: two bit times of SE0 and one of J, then the lines are released. Low speed has no start-of-frame token; the host sends this at the start of every 1 ms frame from <code>RECOVERY</code> to the end of <code>RUN</code>, so the device does not suspend. Like any host packet it waits for 4 idle samples of J first; a bus that is not idle turns it into a transaction error.';
      if (at === 0) return k === 'TOKEN' ? 'A <b>token</b> names the transaction and its target. After the sync come the PID, the 7-bit address, the 4-bit endpoint and a CRC5 over address and endpoint. This host only ever uses address 0 (before <code>SET_ADDRESS</code>) and 1, endpoint 0 for every control-transfer token (SETUP, IN, OUT), and the interrupt endpoint for the IN of a poll.'
        : k === 'DATA' ? 'A <b>data packet</b>: sync, PID (DATA0 or DATA1, the data toggle), 0 to 8 payload bytes at low speed, then a CRC16 over the payload only. The host sends DATA0 with the 8 SETUP bytes, DATA1 for the zero-length OUT status stage, and DATA0/DATA1 packets of a software OUT data stage.'
        : 'A <b>handshake</b> is a sync and a PID, nothing else. The host sends only ACK, after an accepted data packet; NAK and STALL come only from the device.';
      if (at === 1) return 'Every field goes out <b>least significant bit first</b>. The PID nibble is followed by its complement, so a receiver can check it without a CRC. ' + (k === 'TOKEN' ? 'The CRC5 (x<sup>5</sup>+x<sup>2</sup>+1, preset to all ones, complemented) is sent most significant bit first: the strip above shows its bits in the order they leave.' : k === 'DATA' ? 'The CRC16 (x<sup>16</sup>+x<sup>15</sup>+x<sup>2</sup>+1, preset to all ones, complemented) is sent most significant bit first, which puts its low byte first on the wire.' : '');
      if (at === 2) return stuffN ? '<b>Bit stuffing</b>: after six 1s in a row the sender inserts a 0 (highlighted), so the line never goes more than six bit times without an edge for the receiver to resynchronise on. The count starts with the sync, whose last bit is a 1, and runs up to the last CRC bit: a CRC that ends in six 1s gets its stuffed 0 before the EOP. The receiver drops the stuffed bit; a 1 there is a stuffing error.'
        : '<b>Bit stuffing</b>: after six 1s in a row the sender inserts a 0, so the line never stays without an edge for more than six bit times. This packet never has six 1s in a row, so nothing is inserted. Try DATA1 with bytes <code>FF FF</code>.';
      if (at === 3) return '<b>NRZI</b>: a 0 is sent as a change of line state, a 1 as no change. The line states are J and K: at low speed J is D&minus; high (the idle state, set by the device&rsquo;s pull-up on D&minus;) and K is D+ high. The sync <code>00000001</code> becomes <b>KJKJKJKK</b>, a clock pattern the receiver locks on.';
      return 'The <b>EOP</b>: two bit times of SE0 (both lines low), one of driven J, then the host releases the lines (dashed): the device&rsquo;s pull-up holds them at J. ' + (p.pid === PID.IN ? 'After an IN the host listens: no start of packet within 24 bit times of the SE0-to-J edge is a response timeout.' : p.kind === 'DATA' ? 'After a data packet the host listens for the device&rsquo;s handshake, at most 24 bit times.' : p.kind === 'TOKEN' ? 'A SETUP or OUT token is followed by the host&rsquo;s own data packet, 4 idle bit times later.' : 'The transaction is over.');
    }

    /* ------- a transaction ------- */
    var ANS = {
      poll: [['report', 'DATA0, the expected toggle'], ['dup', 'DATA1, the wrong toggle'], ['zlp', 'zero-length DATA0'], ['nak', 'NAK'], ['stall', 'STALL'], ['none', 'nothing, or a corrupt packet']],
      setup: [['ack', 'ACK'], ['none', 'nothing, or a corrupt packet']],
      status: [['ack', 'ACK'], ['nak', 'NAK'], ['stall', 'STALL'], ['none', 'nothing, or a corrupt packet']]
    };
    function hs(pid) { return { kind: 'HS', pid: PID[pid] }; }
    function txnPlan() {
      var a = S.ans, t = S.txn, L = [];
      if (t === 'poll') {
        L.push({ who: 'H', name: 'IN', p: { kind: 'TOKEN', pid: PID.IN, addr: 1, ep: 1 } });
        if (a === 'report') L.push({ who: 'D', name: 'DATA0 (8 bytes)', p: { kind: 'DATA', pid: PID.DATA0, data: REPORT } }, { who: 'H', name: 'ACK', p: hs('ACK') });
        if (a === 'dup') L.push({ who: 'D', name: 'DATA1 (8 bytes)', p: { kind: 'DATA', pid: PID.DATA1, data: REPORT } }, { who: 'H', name: 'ACK', p: hs('ACK') });
        if (a === 'zlp') L.push({ who: 'D', name: 'DATA0', p: { kind: 'DATA', pid: PID.DATA0, data: [] } }, { who: 'H', name: 'ACK', p: hs('ACK') });
        if (a === 'nak') L.push({ who: 'D', name: 'NAK', p: hs('NAK') });
        if (a === 'stall') L.push({ who: 'D', name: 'STALL', p: hs('STALL') });
      } else if (t === 'setup') {
        L.push({ who: 'H', name: 'SETUP', p: { kind: 'TOKEN', pid: PID.SETUP, addr: 0, ep: 0 } }, { who: 'H', name: 'DATA0 (8 setup bytes)', p: { kind: 'DATA', pid: PID.DATA0, data: GETDESC } });
        if (a === 'ack') L.push({ who: 'D', name: 'ACK', p: hs('ACK') });
      } else {
        L.push({ who: 'H', name: 'OUT', p: { kind: 'TOKEN', pid: PID.OUT, addr: 1, ep: 0 } }, { who: 'H', name: 'DATA1 (0 bytes)', p: { kind: 'DATA', pid: PID.DATA1, data: [] } });
        if (a !== 'none') L.push({ who: 'D', name: a.toUpperCase(), p: hs(a.toUpperCase()) });
      }
      return L;
    }
    function drawTxn() {
      var L = txnPlan(), c = C(), seq = [], boxes = [], gaps = [];
      function idle(n) { for (var i = 0; i < n; i++) seq.push({ lv: 'IDLE' }); }
      idle(3);
      L.forEach(function (it, i) {
        if (i > 0) { var g = it.who === 'H' ? 4 : 5; gaps.push({ a: seq.length, n: g, who: it.who }); idle(g); }
        var e = encode(it.p), a = seq.length;
        e.forEach(function (q) { if (q.lv !== 'REL') { q.who = it.who; seq.push(q); } });
        boxes.push({ a: a, b: seq.length, it: it });
      });
      var waits = L[L.length - 1].who === 'H' && (L[L.length - 1].p.kind !== 'HS');
      var tmo = waits ? seq.length : -1;
      idle(waits ? 26 : 4);
      var W = 760, x0 = 50, n = seq.length, bw = (W - x0 - 6) / n, yB = 8, yP = 66, yM = 110, amp = 18, H = 174;
      var s = '<svg viewBox="0 0 ' + W + ' ' + H + '" width="' + W + '" role="img" aria-label="Packets of the transaction on D+ and D-">';
      s += lab(8, yP + 14, 'D+', c.fg, MONO, 12) + lab(8, yM + 14, 'D−', c.fg, MONO, 12);
      boxes.forEach(function (bx, i) {
        var xa = x0 + bx.a * bw, xb = x0 + bx.b * bw, cc = bx.it.who === 'H' ? c.ac : c.or, row = i % 2;
        s += '<rect x="' + xa + '" y="' + (yB + row * 22) + '" width="' + (xb - xa) + '" height="18" rx="4" fill="' + cc + '" fill-opacity="0.2" stroke="' + cc + '"/>';
        var tx = bx.it.name + ' · ' + (bx.it.who === 'H' ? 'host' : 'device');
        var tw = tx.length * 6.1, cx = Math.max(x0 + tw / 2, Math.min(W - 4 - tw / 2, (xa + xb) / 2));
        s += '<text x="' + cx + '" y="' + (yB + row * 22 + 13) + '" text-anchor="middle" fill="' + c.fg + '" font-size="10.5" font-family="' + SANS + '">' + tx + '</text>';
      });
      gaps.forEach(function (g) {
        var xa = x0 + g.a * bw, xb = x0 + (g.a + g.n) * bw, yy = yM + amp + 18;
        s += '<path d="M' + xa + ',' + (yy - 4) + 'L' + xa + ',' + yy + 'L' + xb + ',' + yy + 'L' + xb + ',' + (yy - 4) + '" fill="none" stroke="' + c.tan + '" stroke-width="1.2"/>';
      });
      if (tmo >= 0) {
        var xa = x0 + (tmo - 1) * bw, xb = x0 + (tmo - 1 + 24) * bw, yy = yM + amp + 18;
        s += '<path d="M' + xa + ',' + (yy - 4) + 'L' + xa + ',' + yy + 'L' + xb + ',' + yy + 'L' + xb + ',' + (yy - 4) + '" fill="none" stroke="' + c.or + '" stroke-width="1.2"/>';
        s += '<text x="' + ((xa + xb) / 2) + '" y="' + (yy + 13) + '" text-anchor="middle" fill="' + c.or + '" font-size="10.5" font-family="' + SANS + '">24 bit times: timeout</text>';
      }
      var dP = { H: '', D: '', R: '' }, dM = { H: '', D: '', R: '' };
      seq.forEach(function (q, i) {
        var x = x0 + i * bw, hp = q.lv === 'K', hm = q.lv === 'J' || q.lv === 'IDLE', k = q.lv === 'IDLE' ? 'R' : q.who;
        var yp = hp ? yP : yP + amp + 4, ym = hm ? yM : yM + amp + 4;
        dP[k] += 'M' + x + ',' + yp + 'L' + (x + bw) + ',' + yp; dM[k] += 'M' + x + ',' + ym + 'L' + (x + bw) + ',' + ym;
        if (i > 0) {
          var pq = seq[i - 1], k2 = k === 'R' ? (pq.lv === 'IDLE' ? 'R' : pq.who) : k;
          if ((pq.lv === 'K') !== hp) dP[k2] += 'M' + x + ',' + yP + 'L' + x + ',' + (yP + amp + 4);
          if ((pq.lv === 'J' || pq.lv === 'IDLE') !== hm) dM[k2] += 'M' + x + ',' + yM + 'L' + x + ',' + (yM + amp + 4);
        }
      });
      [['H', c.ac, ''], ['D', c.or, ''], ['R', c.mu, ' stroke-dasharray="3 3"']].forEach(function (z) {
        s += '<path d="' + dP[z[0]] + '" fill="none" stroke="' + z[1] + '" stroke-width="' + (z[0] === 'R' ? 1.5 : 1.8) + '"' + z[2] + '/>';
        s += '<path d="' + dM[z[0]] + '" fill="none" stroke="' + z[1] + '" stroke-width="' + (z[0] === 'R' ? 1.5 : 1.8) + '"' + z[2] + '/>';
      });
      var ly = H - 6;
      s += '<rect x="' + x0 + '" y="' + (ly - 9) + '" width="10" height="10" fill="' + c.ac + '"/>' + lab(x0 + 14, ly, 'host drives', c.mu) +
        '<rect x="' + (x0 + 100) + '" y="' + (ly - 9) + '" width="10" height="10" fill="' + c.or + '"/>' + lab(x0 + 114, ly, 'device drives', c.mu) +
        '<path d="M' + (x0 + 208) + ',' + (ly - 4) + 'h14" stroke="' + c.mu + '" stroke-dasharray="3 3" stroke-width="1.5"/>' + lab(x0 + 226, ly, 'released (pull-up: J)', c.mu) +
        '<path d="M' + (x0 + 362) + ',' + (ly - 8) + 'v4h14v-4" fill="none" stroke="' + c.tan + '" stroke-width="1.2"/>' + lab(x0 + 380, ly, 'gap between packets', c.mu);
      el.querySelector('.pic').innerHTML = s + '</svg>';
      el.querySelector('.mid').innerHTML = '';
      return txnSay();
    }
    function txnSay() {
      var a = S.ans, t = S.txn, st = el.querySelector('.state');
      var retry = 'A <b>transaction error</b>: retried in the next frame, which also gives the bus the idle time the spec requires after a timeout or a corrupted packet. The third consecutive error ';
      if (t === 'poll') {
        if (a === 'report') { st.textContent = 'report committed'; return 'The host sends IN to address 1, the interrupt endpoint. The device answers DATA0, the toggle the host expects, with a valid CRC16: the host answers <b>ACK</b>, advances its toggle, copies the bytes to the report buffer, increments <code>REPORT_INFO.SEQ</code> and raises <code>IRQ_PEND.REPORT</code>. The host answers a data packet with ACK or not at all.'; }
        if (a === 'dup') { st.textContent = 'ACKed, discarded'; return 'A data packet with the <b>wrong toggle</b> is a retransmission: the device missed the host&rsquo;s last ACK. The host acknowledges it, so the device moves on, and discards it: nothing is committed and the expected toggle stays.'; }
        if (a === 'zlp') { st.textContent = 'ACKed, not committed'; return 'A <b>zero-length</b> data packet with the expected toggle is acknowledged and advances the toggle, but it is not a report: nothing is committed and <code>IRQ_PEND.REPORT</code> does not rise.'; }
        if (a === 'nak') { st.textContent = 'NAK: nothing new'; return '<b>NAK</b>: the device has nothing new. It is not an error; the host does not answer a handshake. While polling, NAK is retried indefinitely: a keyboard with no key change answers NAK to almost every poll.'; }
        if (a === 'stall') { st.textContent = 'poll failed'; return '<b>STALL</b> fails the poll: a failure in the sense of <i>Attempts</i>, leading to <code>BACKOFF</code> and a new enumeration, or to <code>FAILED</code> on the third failure.'; }
        st.textContent = 'transaction error'; return 'The host waits 24 bit times after its IN for a start of packet. Silence, or a packet with a bad sync, PID check, stuffing or CRC16, gets no answer from the host. ' + retry + 'fails the poll.';
      }
      if (t === 'setup') {
        if (a === 'ack') { st.textContent = 'SETUP accepted'; return 'A SETUP stage is two host packets back to back: the SETUP token, then 4 idle bit times later the 8 request bytes in a <b>DATA0</b> (here <code>GET_DESCRIPTOR(DEVICE)</code>, <code>wLength</code> 8, the first enumeration request, to address 0). The device answers <b>ACK</b>.'; }
        st.textContent = 'transaction error'; return 'After its DATA0 the host waits 24 bit times for the device&rsquo;s handshake. ' + retry + 'fails the enumeration step or the control transfer.';
      }
      if (a === 'ack') { st.textContent = 'status stage done'; return 'The status stage of a control request with an IN data stage: an OUT token, then a zero-length <b>DATA1</b> (its CRC16 is all zeros: the CRC of no data). The device answers <b>ACK</b>: the request is complete.'; }
      if (a === 'nak') { st.textContent = 'retried'; return '<b>NAK</b>: the device is not ready yet. The same transaction is retried in the next frame, until the control-request progress timeout.'; }
      if (a === 'stall') { st.textContent = 'request refused'; return '<b>STALL</b>: the device refuses the request. It fails an enumeration step (steps 7 and 8, which a device may legally refuse, are skipped instead) and ends a software control transfer with <code>XFER.RESULT</code> = STALL.'; }
      st.textContent = 'transaction error'; return 'After its DATA1 the host waits 24 bit times for the device&rsquo;s handshake. ' + retry + 'fails the enumeration step or the control transfer.';
    }

    function draw() {
      [].forEach.call(el.querySelectorAll('.seg'), function (g) {
        var k = g.getAttribute('data-g');
        [].forEach.call(g.querySelectorAll('button'), function (b) { var on = String(S[k]) === b.getAttribute('data-v'); b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false'); });
      });
      el.querySelector('.say').innerHTML = S.scene === 'enc' ? drawEnc() : drawTxn();
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (S.at >= 4) { stop(); draw(); return; } S.at++; draw(); timer = setTimeout(tick, 1600); }

    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', REC.length);
      var r = REC[Math.min(opt.frame || 0, REC.length - 1)];
      S.scene = r[0];
      if (r[0] === 'enc') { S.pkt = r[1]; S.at = r[2]; if (r[3]) S.data = r[3].slice(); }
      else { S.txn = r[1]; S.ans = r[2]; }
      controls(); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var g = b.parentNode.getAttribute('data-g'), a = b.getAttribute('data-a');
      if (g === 'scene') { stop(); S.scene = b.getAttribute('data-v'); controls(); }
      else if (a === 'reset') { stop(); S.at = 0; }
      else if (a === 'back') { stop(); S.at = Math.max(0, S.at - 1); }
      else if (a === 'step') { stop(); S.at = Math.min(4, S.at + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) S.at = 4; else { if (S.at >= 4) S.at = 0; draw(); timer = setTimeout(tick, 1600); } }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name');
      if (n === 'pkt') { S.pkt = t.value; S.at = 4; if (S.pkt === 'DATA1' && S.data.join() === GETDESC.join()) S.data = [0xFF, 0xFF]; controls(); }
      else if (n === 'addr') S.addr = +t.value;
      else if (n === 'ep' || n === 'data') {
        var okv, msg = '';
        if (n === 'ep') { var v = /^\d+$/.test(t.value.trim()) ? parseInt(t.value, 10) : -1; okv = v >= 0 && v <= 15; if (okv) S.ep = v; else msg = 'endpoint: 0 to 15; still showing ' + S.ep; }
        else {
          var toks = t.value.trim() === '' ? [] : t.value.trim().split(/[\s,]+/);
          okv = toks.length <= 8 && toks.every(function (x) { return /^(0x)?[0-9a-f]{1,2}$/i.test(x); });
          if (okv) { S.data = toks.map(function (x) { return parseInt(x.replace(/^0x/i, ''), 16); }); t.value = S.data.map(function (x) { return hx(x, 2); }).join(' '); }
          else msg = 'bytes: up to 8 hex bytes such as 80 06 00 01; still showing the last valid packet';
        }
        t.setAttribute('aria-invalid', okv ? 'false' : 'true');
        var er = el.querySelector('.err'); if (er) er.textContent = msg;
      }
      else if (n === 'txn') { S.txn = t.value; controls(); }
      else if (n === 'ans') S.ans = t.value;
      draw();
    });
    controls(); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="usb-packet"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
