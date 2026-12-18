/*
 * Interactive custom CSR access, for the arv_custom_csr documentation
 * ("Custom CSR Transfer Example").
 *
 * Mounts on every element with data-arv-anim="ccsr-access". Self-contained. One CSR
 * instruction of an aRVern core built with CCSR_EN = 1 travels to the IP:
 *  - the address splits into csr[11:10] (11 = read-only), csr[9:8] (privilege) and
 *    csr[11:6] (bank), csr[5:0] (offset);
 *  - the core checks it: csr[9:8] = 11 below M, 01 from U and 10 always are illegal; a
 *    write to a csr[11:10] = 11 address is illegal. A write is csrrw/csrrwi always and
 *    csrrs/csrrc(i) with rs1 != x0 (uimm != 0), whatever the operand value. An illegal
 *    access asserts no bank, select or write enable;
 *  - a legal one drives the one-hot bank and select for one cycle; 0x7FD-0x7FF and
 *    0xFFC-0xFFF keep the select all-zero (core-owned); csrrw with rd = x0 selects and writes, no read (ccsr_ren low);
 *  - the IP returns the selected value combinationally (0 at an offset >= NR_*), captures
 *    ccsr_wdata_i at the edge that ends the cycle on a write to an implemented RW
 *    register, with hclk_en_o high in that cycle; rd is written at the same edge.
 *
 * Record mode (for the GIF on GitHub): ?record=1&frame=N; &count=1 writes the number of
 * frames into data-count.
 */
(function () {
  'use strict';
  var CSS = [
    '.arvcc{--c-bg:var(--bg2,#101725);--c-card:var(--card,#172033);--c-line:var(--line,#2a3a57);--c-fg:var(--fg,#e6eaf2);--c-mu:var(--muted,#9aa6bd);',
    '--c-ac:var(--blue,#7cc0ea);--c-or:var(--orange,#f07f2e);--c-tan:var(--tan,#d9b48f);--c-ok:#4ade80;--c-bad:#f87171;background:var(--c-bg);color:var(--c-fg);',
    'border:1px solid var(--c-line);border-radius:12px;padding:16px 18px;font:14px/1.5 Inter,-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;max-width:820px}',
    '.arvcc *{box-sizing:border-box}',
    '.arvcc .top{display:flex;flex-wrap:wrap;gap:6px 16px;align-items:center;justify-content:space-between;margin-bottom:8px}',
    '.arvcc .ttl{font-weight:700;font-size:15px}.arvcc .ttl small{color:var(--c-mu);font-weight:400;margin-left:8px}',
    '.arvcc .row{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center;font-size:12.5px;color:var(--c-mu);margin-bottom:8px}',
    '.arvcc .seg{display:inline-flex;border:1px solid var(--c-line);border-radius:8px;overflow:hidden;margin-left:4px;vertical-align:middle}',
    '.arvcc button,.arvcc select,.arvcc input{font:inherit;color:var(--c-fg);background:var(--c-card);border:1px solid var(--c-line);border-radius:7px;padding:3px 8px}',
    '.arvcc button{cursor:pointer}.arvcc .seg button{border:0;border-radius:0;border-right:1px solid var(--c-line)}.arvcc .seg button:last-child{border-right:0}',
    '.arvcc .seg button.on{background:var(--c-ac);color:#0b0f17;font-weight:600}',
    '.arvcc button:focus-visible,.arvcc select:focus-visible,.arvcc input:focus-visible{outline:2px solid var(--c-or);outline-offset:2px}',
    '.arvcc input{width:92px;font-family:ui-monospace,Menlo,monospace}.arvcc input.a{width:58px}.arvcc input.u{width:52px}',
    '.arvcc .asm{font:600 14px ui-monospace,Menlo,monospace;color:var(--c-tan)}',
    '.arvcc .box{background:var(--c-card);border:1px solid var(--c-line);border-radius:9px;padding:9px 11px;margin-bottom:8px}',
    '.arvcc .box h4{margin:0 0 6px;font-size:11.5px;letter-spacing:.04em;text-transform:uppercase;color:var(--c-mu);font-weight:600}',
    '.arvcc .dec{display:flex;flex-wrap:wrap;gap:10px 14px;align-items:flex-start}',
    '.arvcc .fld{text-align:center}.arvcc .bits{display:flex;gap:2px;justify-content:center}',
    '.arvcc .bit{width:19px;height:22px;line-height:22px;text-align:center;font:600 12px ui-monospace,Menlo,monospace;border:1px solid var(--c-line);border-radius:4px;background:var(--c-bg)}',
    '.arvcc .fld .lb{font-size:11.5px;color:var(--c-mu);margin-top:3px;line-height:1.3}.arvcc .fld .lb b{color:var(--c-fg);font-weight:600}',
    '.arvcc .f0 .bit{border-color:var(--c-or)}.arvcc .f1 .bit{border-color:var(--c-ac)}.arvcc .f2 .bit{border-color:var(--c-tan)}',
    '.arvcc ul.chk{list-style:none;margin:0;padding:0;font-size:12.5px}.arvcc ul.chk li{padding:1px 0}',
    '.arvcc .ok{color:var(--c-ok);font-weight:700}.arvcc .bad{color:var(--c-bad);font-weight:700}.arvcc .dim{color:var(--c-mu)}',
    '.arvcc .strip{display:flex;gap:2px;flex-wrap:nowrap;margin:2px 0 6px}',
    '.arvcc .cell{flex:1 1 0;min-width:0;height:16px;border:1px solid var(--c-line);border-radius:2px;background:var(--c-bg)}',
    '.arvcc .strip.bk .cell{height:24px;font:10px/22px ui-monospace,Menlo,monospace;text-align:center;color:var(--c-mu)}',
    '.arvcc .strip .cell.on{background:var(--c-ac);border-color:var(--c-ac);color:#0b0f17;font-weight:700}.arvcc .cell.own{border-color:var(--c-or);border-style:dashed}',
    '.arvcc .cell.mask{background:repeating-linear-gradient(45deg,var(--c-bg),var(--c-bg) 3px,var(--c-or) 3px,var(--c-or) 4px)}',
    '.arvcc .sl{display:flex;justify-content:space-between;font:11.5px ui-monospace,Menlo,monospace;color:var(--c-mu)}.arvcc .sl b{color:var(--c-fg)}',
    '.arvcc table{border-collapse:collapse;width:100%;font-size:12.5px}',
    '.arvcc th,.arvcc td{border-bottom:1px solid var(--c-line);padding:3px 8px;text-align:left;vertical-align:top}',
    '.arvcc th{color:var(--c-mu);font-weight:600;font-size:11.5px}.arvcc td.s{font-family:ui-monospace,Menlo,monospace;white-space:nowrap}',
    '.arvcc td.v{font-family:ui-monospace,Menlo,monospace;width:28%}.arvcc td.v.hi{color:var(--c-tan);font-weight:700}.arvcc td.n{color:var(--c-mu);font-size:11.5px}',
    '.arvcc .say{margin:8px 0;padding:10px 12px;border-left:3px solid var(--c-ac);background:var(--c-card);border-radius:0 8px 8px 0;min-height:66px}',
    '.arvcc .say.err{border-left-color:var(--c-bad)}',
    '.arvcc .bot{display:flex;flex-wrap:wrap;gap:8px 12px;align-items:center}',
    '.arvcc .foot{margin-top:8px;color:var(--c-mu);font-size:12px;text-align:right}',
    '.arvcc.rec{border-radius:0;border:0}',
    '.arvcc .tw{overflow-x:auto;max-width:100%}.arvcc input.inv{border-color:var(--c-bad)}.arvcc .msg{color:var(--c-bad);font-size:12px}',
    '@media (max-width:560px){.arvcc{padding:12px}.arvcc td.n,.arvcc .lg{display:none}.arvcc td.v{width:auto}.arvcc td.s{white-space:normal;word-break:break-all}.arvcc th,.arvcc td{padding:3px 4px}}'
  ].join('');
  function addStyle() {
    if (document.getElementById('arvcc-style')) return;
    var s = document.createElement('style'); s.id = 'arvcc-style'; s.textContent = CSS; document.head.appendChild(s);
  }
  function hx(v, n) { return (v >>> 0).toString(16).toUpperCase().padStart(n, '0'); }
  function h8(v) { return '0x' + hx(v, 8); }

  /* csr[11:6] -> bank: [index, privilege, RO, group, base register index] */
  var BANKS = {
    0x20: [0, 'U', 0, 'usr_rw', 0], 0x21: [1, 'U', 0, 'usr_rw', 64], 0x22: [2, 'U', 0, 'usr_rw', 128], 0x23: [3, 'U', 0, 'usr_rw', 192],
    0x33: [4, 'U', 1, 'usr_ro', 0], 0x17: [5, 'S', 0, 'sup_rw', 0], 0x27: [6, 'S', 0, 'sup_rw', 64], 0x37: [7, 'S', 1, 'sup_ro', 0],
    0x1F: [8, 'M', 0, 'mac_rw', 0], 0x2F: [9, 'M', 0, 'mac_rw', 64], 0x3F: [10, 'M', 1, 'mac_ro', 0]
  };
  var BANK_ADDR = ['800', '840', '880', '8C0', 'CC0', '5C0', '9C0', 'DC0', '7C0', 'BC0', 'FC0'];
  var GNAME = { usr_rw: 'User RW', usr_ro: 'User RO', sup_rw: 'Supervisor RW', sup_ro: 'Supervisor RO', mac_rw: 'Machine RW', mac_ro: 'Machine RO' };
  var NR_SETS = {
    def: { usr_rw: 6, usr_ro: 2, sup_rw: 4, sup_ro: 2, mac_rw: 2, mac_ro: 1 },
    max: { usr_rw: 256, usr_ro: 64, sup_rw: 128, sup_ro: 64, mac_rw: 128, mac_ro: 60 }
  };
  var RO_VAL = { usr_ro: [0x5A5A0001, 0x12345678], sup_ro: [0x9ABCDEF0, 0x00C0FFEE], mac_ro: [0xA5A5A5A5] };
  function roVal(g, i) { var t = RO_VAL[g]; return t && i < t.length ? t[i] : (0x0F000000 | (i << 8)) >>> 0; }
  var CORE_OWN = { 0x7FD: 'marv_nmvec', 0x7FE: 'marv_estat', 0x7FF: 'marv_ctl', 0xFFC: 'marv_epc', 0xFFD: 'marv_eaddr', 0xFFE: 'reset_vector', 0xFFF: 'marv_cfg' };
  var OPS = ['csrrw', 'csrrs', 'csrrc', 'csrrwi', 'csrrsi', 'csrrci'];

  var PRESETS = [
    { t: 'Write a User RW register', op: 'csrrw', addr: 0x801, rd: 5, rs1: 6, x6: 0x000000F0, priv: 'U' },
    { t: 'Set bits: read, OR, write back', op: 'csrrs', addr: 0x801, rd: 5, rs1: 6, x6: 0x0000000F, priv: 'U' },
    { t: 'Pure read (rs1 = x0)', op: 'csrrs', addr: 0xCC1, rd: 5, rs1: 0, x6: 0x0000000F, priv: 'U' },
    { t: 'Write a read-only CSR: illegal', op: 'csrrw', addr: 0xCC1, rd: 5, rs1: 0, x6: 0, priv: 'M' },
    { t: 'Machine CSR from S-mode: illegal', op: 'csrrs', addr: 0xBC0, rd: 5, rs1: 0, x6: 0, priv: 'S' },
    { t: 'Offset above NR_USR_RW: reads 0, no trap', op: 'csrrw', addr: 0x806, rd: 5, rs1: 6, x6: 0x12345678, priv: 'M' },
    { t: 'Core-owned address 0x7FF', op: 'csrrw', addr: 0x7FF, rd: 5, rs1: 6, x6: 0x00000007, priv: 'M' },
    { t: 'csrw: selected, written, not read', op: 'csrrw', addr: 0x5C2, rd: 0, rs1: 6, x6: 0xCAFE0000, priv: 'S' },
    { t: 'Clear bits with an immediate', op: 'csrrci', addr: 0x7C1, rd: 5, uimm: 3, x6: 0, priv: 'M' }
  ];
  var REC = [[0, 0], [0, 1], [0, 2], [0, 3], [1, 3], [2, 3], [3, 3], [4, 3], [5, 3], [6, 3]];

  function fresh() { return { usr_rw: {}, sup_rw: {}, mac_rw: {}, x5: 0, x0: 0 }; }

  function evaluate(S, M) {
    var NR = NR_SETS[S.nr], op = S.op, imm = op.length === 6, kind = op.charAt(4);
    var rs1zero = imm ? S.uimm === 0 : S.rs1 === 0, operand = imm ? S.uimm : (S.rs1 === 0 ? 0 : S.x6 >>> 0);
    var a = S.addr & 0xFFF, b = BANKS[a >> 6], prv = (a >> 8) & 3, ro = ((a >> 10) & 3) === 3, off = a & 63;
    var dw = (kind === 's' || kind === 'c') && rs1zero;           // disable_write
    var dr = kind === 'w' && S.rd === 0;                          // disable_read
    var P = { M: 3, S: 1, U: 0 }[S.priv];
    var r = { a: a, b: b, prv: prv, ro: ro, off: off, dw: dw, dr: dr, kind: kind, operand: operand, rs1zero: rs1zero, imm: imm };
    var hyp = ((a >> 6) === 0x1B || (a >> 6) === 0x2B || (a >> 6) === 0x3B);
    r.checks = [];
    r.checks.push({ ok: !(prv === 3 && P !== 3), t: 'csr[9:8] = ' + ['00 User', '01 Supervisor', '10 Hypervisor', '11 Machine'][prv] + ' level, hart in ' + S.priv + '-mode' });
    if (prv === 1 && P === 0) r.checks[0].ok = false;
    if (prv === 2) r.checks[0].ok = false;
    r.checks.push({ ok: !(ro && !dw), t: ro ? (dw ? 'csr[11:10] = 11 read-only window, and this access does not write' : 'csr[11:10] = 11 read-only window, and ' + op + (kind === 'w' ? ' always writes' : ' with ' + (imm ? 'uimm' : 'rs1') + ' &ne; ' + (imm ? '0' : 'x0') + ' writes')) : 'csr[11:10] &ne; 11: a read-write window' });
    r.checks.push({ ok: !!b, neutral: !b && !hyp, t: b ? 'csr[11:6] = custom bank ' + b[0] + ' (known to the core with CCSR_EN = 1)' : hyp ? 'Hypervisor custom window: no H extension, not a custom bank' : 'not one of the eleven custom banks' });
    r.custom = !!b;
    r.wdIdle = (kind === 'c' ? 0 : operand) >>> 0;   // ccsr_wdata_o with ccsr_rdata_i = 0 (nothing selected)
    r.illegal = !r.checks[0].ok || !r.checks[1].ok || (!b && hyp);
    if (!b) return r;
    r.group = b[3]; r.isRO = !!b[2]; r.idx = b[4] + off;
    r.own = CORE_OWN[a] || null;
    r.exists = !r.own && r.idx < NR[r.group];
    if (r.illegal) { r.bank = 0; r.sel = -1; r.wen = 0; r.hclk = 0; return r; }
    r.bank = b[0]; r.sel = r.own ? -1 : off; r.wen = dw ? 0 : 1;
    var old = 0;
    if (r.exists) old = r.isRO ? roVal(r.group, r.idx) : (M[r.group][r.idx] || 0);
    r.rdata = r.exists ? old >>> 0 : 0; r.old = old >>> 0;
    r.wdata = (kind === 'w' ? operand : kind === 's' ? (r.rdata | operand) : (r.rdata & ~operand)) >>> 0;
    r.hclk = (r.wen && r.exists && !r.isRO) ? 1 : 0;
    r.after = r.hclk ? r.wdata : r.old;
    r.rdOld = S.rd ? M['x' + S.rd] >>> 0 : 0;
    r.rdNew = S.rd && !dr ? (r.own ? null : r.rdata) : r.rdOld;
    return r;
  }

  var uidN = 0;
  function mount(root, opt) {
    addStyle();
    var UID = ++uidN;
    var S = { op: 'csrrw', addr: 0x801, rd: 5, rs1: 6, uimm: 3, x6: 0xF0, priv: 'M', nr: 'def', step: 0, preset: 0 };
    var M = fresh(), R = null, done = false, timer = null;
    var reduce = window.matchMedia && window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    var el = document.createElement('div'); el.className = 'arvcc' + (opt.record ? ' rec' : '');
    el.setAttribute('role', 'group'); el.setAttribute('aria-label', 'Interactive custom CSR access: from a CSR instruction to the arv_custom_csr interface');
    root.innerHTML = ''; root.appendChild(el);
    el.innerHTML = '<div class="top"><div class="ttl">A custom CSR access<small>aRVern core (CCSR_EN = 1) &rarr; arv_custom_csr</small></div><span class="asm"></span></div>' +
      '<div class="row"><label>example <select name="preset" aria-label="Example access">' + PRESETS.map(function (p, i) { return '<option value="' + i + '">' + p.t + '</option>'; }).join('') + '</select></label>' +
      '<label>IP parameters <select name="nr" aria-label="IP register counts"><option value="def">defaults (NR 6/2/4/2/2/1)</option><option value="max">maximum (256/64/128/64/128/60)</option></select></label></div>' +
      '<div class="row ctl"><select name="op" aria-label="CSR instruction">' + OPS.map(function (o) { return '<option>' + o + '</option>'; }).join('') + '</select>' +
      '<label>rd <select name="rd" aria-label="Destination register"><option value="5">x5</option><option value="0">x0</option></select></label>' +
      '<label>csr 0x<input class="a" name="addr" aria-label="CSR address, hexadecimal" aria-describedby="arvcc-msg-' + UID + '" maxlength="3"></label><span class="msg" id="arvcc-msg-' + UID + '" aria-live="polite"></span>' +
      '<span class="src"></span>' +
      '<span>hart<span class="seg" data-g="priv"><button data-v="M">M</button><button data-v="S">S</button><button data-v="U">U</button></span></span></div>' +
      '<div class="box"><h4>1 &middot; the address, decoded by the core</h4><div class="dec"></div></div>' +
      '<div class="box"><h4>2 &middot; the core&rsquo;s checks</h4><ul class="chk"></ul></div>' +
      '<div class="box"><h4>3 &middot; on the interface, one cycle</h4><div class="ifc"></div></div>' +
      '<div class="say" aria-live="polite"></div>' +
      (opt.record ? '<div class="foot">arv_custom_csr &middot; custom CSR access &middot; interactive on the documentation website</div>' :
        '<div class="bot"><button data-a="reset" aria-label="Back to the start">&#x23EE;</button><button data-a="back" aria-label="Previous step">&#x25C0;</button><button data-a="step">Step &#x25B6;</button><button data-a="play">Play</button><button data-a="clear">Reset registers</button><span class="dim" style="font-size:12px">S- and U-mode need a core built with SU_MODE_EN = 1.</span></div>');

    function srcCtl() {
      var c = el.querySelector('.src');
      if (S.op.length === 6) c.innerHTML = '<label>uimm <input class="u" name="uimm" type="number" min="0" max="31" aria-label="5-bit immediate"></label>';
      else c.innerHTML = '<label>rs1 <select name="rs1" aria-label="Source register"><option value="6">x6</option><option value="0">x0</option></select></label> <label>x6 = 0x<input name="x6" aria-label="Value of x6, hexadecimal"></label>';
      var u = el.querySelector('[name=uimm]'); if (u) u.value = S.uimm;
      var r = el.querySelector('[name=rs1]'); if (r) r.value = String(S.rs1);
      var x = el.querySelector('[name=x6]'); if (x) { x.value = hx(S.x6, 8); x.disabled = false; }
    }
    function syncCtl() {
      var ai = el.querySelector('[name=addr]'); ai.classList.remove('inv'); ai.setAttribute('aria-invalid', 'false'); el.querySelector('.msg').textContent = '';
      el.querySelector('[name=op]').value = S.op; el.querySelector('[name=rd]').value = String(S.rd);
      el.querySelector('[name=addr]').value = hx(S.addr, 3); el.querySelector('[name=nr]').value = S.nr;
      el.querySelector('[name=preset]').value = String(S.preset);
      srcCtl();
    }
    function asm() {
      var src = S.op.length === 6 ? String(S.uimm) : 'x' + S.rs1;
      return S.op + ' x' + S.rd + ', 0x' + hx(S.addr, 3) + ', ' + src;
    }
    function recompute() { R = evaluate(S, M); done = false; }
    function commit() {
      if (done || !R || R.illegal || !R.custom) { done = true; return; }
      if (R.hclk) M[R.group][R.idx] = R.wdata;
      if (S.rd && !R.dr && R.rdNew !== null) M['x' + S.rd] = R.rdNew;
      done = true;
    }

    function bits(v, hi, lo) { var s = ''; for (var i = hi; i >= lo; i--) s += '<span class="bit">' + ((v >> i) & 1) + '</span>'; return '<div class="bits">' + s + '</div>'; }
    function drawDecode() {
      var r = R, a = r.a, d = el.querySelector('.dec');
      var gl = r.b ? GNAME[r.group] + ' register ' + r.idx : '&mdash;';
      d.innerHTML =
        '<div class="fld f0">' + bits(a, 11, 10) + '<div class="lb">csr[11:10]<br><b>' + (r.ro ? 'read-only' : 'read-write') + '</b></div></div>' +
        '<div class="fld f1">' + bits(a, 9, 8) + '<div class="lb">csr[9:8]<br><b>' + ['User', 'Supervisor', 'Hypervisor', 'Machine'][r.prv] + '</b></div></div>' +
        '<div class="fld f2">' + bits(a, 7, 6) + '<div class="lb">csr[7:6]; bank field<br>csr[11:6] = 0x' + hx(a >> 6, 2) + ': <b>' + (r.b ? 'bank ' + r.b[0] : 'no custom bank') + '</b></div></div>' +
        '<div class="fld">' + bits(a, 5, 0) + '<div class="lb">csr[5:0]<br><b>offset ' + r.off + '</b></div></div>' +
        '<div class="fld" style="text-align:left;flex:1 1 170px"><div class="lb" style="margin-top:0">' + (r.b ? 'IP register:<br><b>' + gl + '</b><br>' +
          (r.own ? '<span class="bad">core-owned (' + r.own + ')</span>' : r.exists ? '<span class="ok">implemented</span> (NR_' + r.group.toUpperCase() + ' = ' + NR_SETS[S.nr][r.group] + ')' : '<span class="bad">not implemented</span>: index &ge; NR_' + r.group.toUpperCase() + ' = ' + NR_SETS[S.nr][r.group]) : 'Not on the custom CSR interface.') + '</div></div>';
    }
    function drawChecks() {
      var u = el.querySelector('.chk'), r = R;
      if (S.step < 1) { u.innerHTML = '<li class="dim">&hellip;</li>'; return; }
      var h = r.checks.map(function (c) { return '<li><span class="' + (c.neutral ? 'dim' : c.ok ? 'ok' : 'bad') + '">' + (c.neutral ? '&ndash;' : c.ok ? '&#x2713;' : '&#x2717;') + '</span> ' + c.t + '</li>'; }).join('');
      h += '<li><b>' + (r.illegal ? '<span class="bad">Illegal instruction</span>: no bank, no select, no write enable; rd is not written.' : r.custom ? '<span class="ok">Legal</span>: the access goes out on the interface.' : 'Not a custom CSR: the core&rsquo;s own CSR unit handles it; bank, select and write enable stay zero.') + '</b></li>';
      u.innerHTML = h;
    }
    function drawIfc() {
      var r = R, f = el.querySelector('.ifc'), on = S.step >= 2 && r.custom && !r.illegal, nx = S.step >= 3;
      var bk = '', i;
      for (i = 0; i < 11; i++) bk += '<span class="cell' + (on && r.bank === i ? ' on' : '') + '" title="bank ' + i + ' 0x' + BANK_ADDR[i] + '">' + i + '</span>';
      var rs = '';
      for (i = 0; i < 64; i++) {
        var own = on && r.b && ((r.bank === 8 && i >= 61) || (r.bank === 10 && i >= 60));
        rs += '<span class="cell' + (on && r.sel === i ? ' on' : '') + (on && r.own && i === r.off ? ' mask' : '') + (own ? ' own' : '') + '"></span>';
      }
      var bankTxt = on ? '<b>0x' + hx(1 << r.bank, 3) + '</b> &middot; bit ' + r.bank + ' (0x' + BANK_ADDR[r.bank] + ')' : '<b>0</b>';
      var selTxt = on ? (r.sel >= 0 ? '<b>bit ' + r.sel + '</b>' : '<b>all zero</b> (masked: core-owned)') : '<b>0</b>';
      var h = '<div class="sl"><span>ccsr_bank_i[10:0]</span><span>' + bankTxt + '</span></div><div class="strip bk">' + bk + '</div>' +
        '<div class="sl"><span>ccsr_reg_sel_i[63:0] &nbsp;(bit 0 left)</span><span>' + selTxt + '</span></div><div class="strip">' + rs + '</div>';
      var regName = r.b && r.exists ? 'ccsr_' + r.group.slice(0, 3) + '_' + r.group.slice(4) + (r.isRO ? '_i' : '_o') + '[' + (32 * r.idx + 31) + ':' + (32 * r.idx) + ']' : 'IP register';
      function row(s, n, v1, v2, note, hi) {
        return '<tr><td class="s">' + s + '</td><td class="v' + (hi === 1 ? ' hi' : '') + '">' + v1 + '</td><td class="v' + (hi === 2 ? ' hi' : '') + '">' + v2 + '</td><td class="n">' + note + '</td></tr>';
      }
      var t = '<table><tr><th>signal</th><th>cycle N<span class="lg"> (the instruction in EX)</span></th><th>cycle N+1</th><th></th></tr>';
      if (!on) {
        t += row('ccsr_wen_i', '', S.step >= 2 ? '0' : '', S.step >= 3 ? '0' : '', r.illegal && S.step >= 2 ? 'the trap is taken instead' : '');
        t += row('ccsr_rdata_o', '', S.step >= 2 ? '0' : '', S.step >= 3 ? '0' : '', S.step >= 2 ? 'nothing selected' : '');
        t += row('ccsr_wdata_i', '', S.step >= 2 ? '<span class="dim">' + h8(r.wdIdle) + '</span>' : '', '', S.step >= 2 ? 'driven on every CSR instruction, meaningless without wen' : '');
        t += row('hclk_en_o', '', S.step >= 2 ? '0' : '', S.step >= 3 ? '0' : '', '');
      } else {
        t += row('ccsr_wen_i', '', r.wen ? '1' : '0', nx ? '0' : '', r.wen ? (r.kind === 'w' ? 'csrrw(i) always writes' : (r.imm ? 'uimm' : 'rs1') + ' &ne; ' + (r.imm ? '0' : 'x0') + ', whatever its value') : (r.imm ? 'uimm = 0' : 'rs1 = x0') + ': a pure read', r.wen ? 1 : 0);
        t += row('ccsr_rdata_o', '', h8(r.rdata), nx ? '0x00000000' : '', r.own ? 'ignored: the core serves ' + r.own : r.exists ? 'the value before the access, combinational' : 'unimplemented offset reads 0', 1);
        t += row('ccsr_wdata_i', '', r.wen ? h8(r.wdata) : '<span class="dim">' + h8(r.wdata) + '</span>', '', r.wen ? (r.kind === 'w' ? 'rs1 operand' : r.kind === 's' ? 'rdata | operand' : 'rdata &amp; ~operand') : 'driven, ignored (wen = 0)');
        t += row('hclk_en_o', '', String(r.hclk), nx ? '0' : '', r.hclk ? 'a write to an implemented RW register' : r.wen ? 'no RW register selected: nothing to clock' : 'reads never clock', r.hclk ? 1 : 0);
        t += row(regName, '', !r.exists ? '&mdash;' : h8(r.old), nx ? (!r.exists ? '&mdash;' : h8(r.after)) : '', r.hclk ? 'captured at the edge that ends cycle N' : r.own ? 'not in the IP' : !r.exists ? 'none at this offset' : r.isRO ? 'driven by the SoC, no storage' : 'unchanged', nx && r.hclk ? 2 : 0);
        t += row('rd (x' + S.rd + ')', '', S.rd ? h8(r.rdOld) : '0', nx ? (S.rd ? (r.rdNew === null ? 'core value' : h8(r.rdNew)) : '0') : '', S.rd ? 'written at the same edge' : (r.dr ? 'rd = x0: no read (core ccsr_ren_o low), still selected' : 'x0 is never written'), nx && S.rd ? 2 : 0);
      }
      f.innerHTML = h + '<div class="tw">' + t + '</table></div>';
    }
    function explain() {
      var r = R;
      if (S.step === 0) return 'The core decodes the 12-bit CSR address itself: <b>csr[11:10] = 11</b> marks a read-only window, <b>csr[9:8]</b> the lowest privilege allowed, and <b>csr[11:6]</b> one of eleven 64-entry custom banks. The IP does no address decoding: it only sees one-hot vectors.';
      if (S.step === 1) {
        if (r.illegal) return 'The access fails a check, so the core raises an <b>illegal-instruction exception</b> and keeps bank, select and write enable at zero; <code>ccsr_wdata_i</code> may carry the operand and means nothing without <code>ccsr_wen_i</code>. The IP never sees the access: privilege and read-only are the core&rsquo;s checks, not the IP&rsquo;s.';
        if (!r.custom) return 'This address is outside the custom banks. The core handles it like any standard CSR (or traps it as non-existent); bank, select and write enable stay zero; <code>ccsr_wdata_i</code> may carry the operand and means nothing without <code>ccsr_wen_i</code>.';
        return 'All checks pass. The core checks privilege, read-only and existence of the <b>bank</b>, not of the register: the core does not know how many registers the IP implements.';
      }
      if (!r.custom || r.illegal) return r.illegal ? 'Nothing reaches the IP: <code>ccsr_bank_i</code>, <code>ccsr_reg_sel_i</code> and <code>ccsr_wen_i</code> stay zero (<code>ccsr_wdata_i</code> may carry the operand, meaningless without <code>ccsr_wen_i</code>), no register changes and the trap handler receives the faulting instruction.' : 'For a standard CSR, bank, select and write enable stay zero; <code>ccsr_wdata_i</code> may carry the operand and means nothing without <code>ccsr_wen_i</code>.';
      var s;
      if (S.step === 2) {
        if (r.own) return 'Address 0x' + hx(r.a, 3) + ' is <b>' + r.own + '</b>, one of the core&rsquo;s own CSRs inside a Machine bank. The core asserts the bank bit' + (r.wen ? ' and <code>ccsr_wen_i</code>' : '') + ' but masks <code>ccsr_reg_sel_i</code> to all-zero, so no IP register is selected and <code>ccsr_rdata_o</code> is ignored.';
        s = 'For one cycle the core drives the one-hot bank and select. The IP ANDs them into a per-register select and returns its value on <code>ccsr_rdata_o</code> <b>combinationally</b>, in the same cycle. ';
        if (!r.exists) s += 'Offset ' + r.off + ' is at or above <code>NR_' + r.group.toUpperCase() + '</code>: no register answers, so it reads <b>0</b>' + (r.wen ? ' and the write goes nowhere' : '') + '. There is <b>no exception</b>.';
        else if (r.wen && r.kind !== 'w') s += 'For ' + S.op + ' the core folds that value into the write data in the same cycle (' + (r.kind === 's' ? 'OR' : 'AND NOT') + ' the operand) and raises <code>ccsr_wen_i</code>, even if the operand is zero.';
        else if (r.wen) s += 'For ' + S.op + ' the write data is the operand itself; the write enable is high whatever its value.';
        else s += 'With ' + (r.imm ? 'uimm = 0' : 'rs1 = x0') + ', ' + S.op + ' is a pure read: <code>ccsr_wen_i</code> stays low. <code>ccsr_wdata_i</code> is still driven but means nothing.';
        if (r.dr) s += ' With rd = x0 the instruction does not read the CSR: the core keeps its <code>ccsr_ren_o</code> low, so a register with a read side effect would not fire, but it still selects the register for the write. This IP has no read side effects: its <code>ccsr_ren_i</code> input is connected but unused.';
        return s;
      }
      if (r.own) return 'At the edge the core ' + (r.wen ? 'updates its own ' + r.own + ' and ' : 'reads its own ' + r.own + ' and ') + (S.rd && !r.dr ? 'x' + S.rd + ' receives its previous value' : 'discards the value read') + '. The IP saw a bank bit' + (r.wen ? ' and a write enable' : '') + ' but no select, so nothing changed in it: a peripheral of its own must qualify an access on <code>|ccsr_reg_sel_i</code>, not on <code>|ccsr_bank_i</code>.';
      if (r.hclk) s = 'At the edge that ends cycle N the IP captures <code>ccsr_wdata_i</code> = ' + h8(r.wdata) + ' (<code>hclk_en_o</code> was high to let that edge through), and the <code>ccsr_*_rw_o</code> slice shows it from cycle N+1. ';
      else s = 'Nothing is written in the IP' + (r.wen && r.isRO ? ': read-only groups have no storage' : r.wen ? ': no implemented register was selected' : '') + ', and <code>hclk_en_o</code> stayed low. ';
      s += S.rd && !r.dr ? 'The value read, ' + h8(r.rdata) + ', lands in x' + S.rd + ' at the same edge.' : 'rd is x0, so no register-file write.';
      return s + ' Bank, select and write enable are back to zero in cycle N+1.';
    }
    function draw() {
      [].forEach.call(el.querySelectorAll('.seg button'), function (b) { var on = S.priv === b.getAttribute('data-v'); b.classList.toggle('on', on); b.setAttribute('aria-pressed', on ? 'true' : 'false'); });
      el.querySelector('.asm').textContent = asm() + '   (' + S.priv + '-mode)';
      drawDecode(); drawChecks(); drawIfc();
      var say = el.querySelector('.say'); say.setAttribute('aria-live', timer ? 'off' : 'polite'); say.innerHTML = explain(); say.classList.toggle('err', S.step >= 1 && R.illegal);
      var pb = el.querySelector('[data-a=play]'); if (pb) pb.textContent = timer ? 'Pause' : 'Play';
    }
    function setStep(n) { S.step = Math.max(0, Math.min(3, n)); if (S.step === 3) commit(); }
    function stop() { if (timer) { clearTimeout(timer); timer = null; } }
    function tick() { if (S.step >= 3) { stop(); draw(); return; } setStep(S.step + 1); draw(); timer = setTimeout(tick, 1500); }
    function loadPreset(i) {
      var p = PRESETS[i]; S.preset = i; S.op = p.op; S.addr = p.addr; S.rd = p.rd; S.priv = p.priv; S.x6 = p.x6 >>> 0;
      if (p.rs1 !== undefined) S.rs1 = p.rs1; if (p.uimm !== undefined) S.uimm = p.uimm;
      S.step = 0; recompute();
    }

    if (opt.record) {
      if (opt.count) root.setAttribute('data-count', REC.length);
      var f = REC[Math.min(opt.frame || 0, REC.length - 1)];
      // replay the earlier examples so the register values carry over
      var seen = {};
      for (var k = 0; k <= Math.min(opt.frame || 0, REC.length - 1); k++) {
        var pi = REC[k][0]; if (seen[pi] || pi === f[0]) continue; seen[pi] = 1;
        loadPreset(pi); setStep(3);
      }
      loadPreset(f[0]); syncCtl(); setStep(f[1]); draw(); return;
    }
    el.addEventListener('click', function (e) {
      var b = e.target.closest('button'); if (!b) return;
      var a = b.getAttribute('data-a');
      if (b.parentNode.getAttribute('data-g') === 'priv') { stop(); S.priv = b.getAttribute('data-v'); S.step = 0; recompute(); }
      else if (a === 'reset') { stop(); S.step = 0; recompute(); }
      else if (a === 'back') { stop(); S.step = Math.max(0, S.step - 1); }
      else if (a === 'step') { stop(); setStep(S.step + 1); }
      else if (a === 'play') { if (timer) stop(); else if (reduce) setStep(3); else { if (S.step >= 3) { S.step = 0; recompute(); } tick(); return; } }
      else if (a === 'clear') { stop(); M = fresh(); S.step = 0; recompute(); }
      draw();
    });
    el.addEventListener('change', function (e) {
      var t = e.target, n = t.getAttribute('name'); stop();
      if (n === 'preset') { loadPreset(+t.value); syncCtl(); draw(); return; }
      if (n === 'nr') S.nr = t.value;
      else if (n === 'op') { S.op = t.value; srcCtl(); }
      else if (n === 'rd') S.rd = +t.value;
      else if (n === 'rs1') S.rs1 = +t.value;
      else if (n === 'uimm') { var u = parseInt(t.value, 10); if (u >= 0 && u <= 31) S.uimm = u; t.value = S.uimm; }
      else if (n === 'x6') { var x = parseInt(t.value, 16); if (!isNaN(x)) S.x6 = x >>> 0; t.value = hx(S.x6, 8); }
      else if (n === 'addr') {
        var ok = /^[0-9a-fA-F]{1,3}$/.test(t.value.trim()), m = el.querySelector('.msg');
        t.classList.toggle('inv', !ok); t.setAttribute('aria-invalid', ok ? 'false' : 'true');
        m.textContent = ok ? '' : 'not a hex address 000-FFF; still showing 0x' + hx(S.addr, 3);
        if (!ok) { draw(); return; }
        S.addr = parseInt(t.value, 16); t.value = hx(S.addr, 3);
      }
      S.step = 0; recompute(); draw();
    });
    loadPreset(0); syncCtl(); draw();
  }

  function init() {
    var qs = {};
    location.search.replace(/[?&]([^=&]+)=([^&]*)/g, function (x, k, v) { qs[k] = decodeURIComponent(v); });
    [].forEach.call(document.querySelectorAll('[data-arv-anim="ccsr-access"]'), function (root) {
      if (root.getAttribute('data-mounted')) return;
      root.setAttribute('data-mounted', '1');
      mount(root, qs.record ? { record: 1, frame: +qs.frame || 0, count: !!qs.count } : {});
    });
  }
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', init); else init();
})();
