"""Repository-specific settings of cov_const.py (arv_cache).

TOP                 default top module elaborated by Yosys
rtl_files()         RTL sources, absolute paths (filelist.f, nested -f followed)
coverage_configs()  [(label, {PARAM: value}, top)] -- every DUT parameterisation the
                    coverage sweep (runcov = run_all -cov) builds, once per top
                    (arv_icache, arv_dcache): the SIM_CONFIGS builds of
                    sim_configs.py, their bench defines mapped to parameters.
"""
import os, sys

_BIN = os.path.dirname(os.path.abspath(__file__))
RTL_DIR = os.path.normpath(os.path.join(_BIN, '..', '..', '..', 'rtl', 'verilog'))

TOP = 'arv_dcache'


def _read(flist):
    out, base = [], os.path.dirname(flist)
    for l in open(flist):
        l = l.strip()
        if not l or l.startswith('//') or l.startswith('+'):
            continue
        if l.startswith('-f'):
            out += _read(os.path.normpath(os.path.join(base, l[2:].strip())))
        elif not l.startswith('-'):
            out.append(os.path.normpath(os.path.join(base, l)))
    return out


def rtl_files():
    return _read(os.path.join(RTL_DIR, 'filelist.f'))


# bench defines that are DUT parameters, per top
_COMMON = ('WAYS', 'LINE_WORDS', 'UC_ALIAS_BIT', 'SU_MODE_EN', 'ASYNC_RST_EN')
_I_ONLY = ('PREFETCH',)
_D_ONLY = ('UC_WINDOWS',)
_TB_WAYS = 1                                        # the bench defaults (tb_arv_cache.v)
_TB_MICROTAG_N = 8


def _params(defines, side):
    p = dict((d, v) for d, v in defines.items() if d in _COMMON + (_I_ONLY if side == 'i' else _D_ONLY))
    p['WAYS'] = defines.get('WAYS', _TB_WAYS)
    size = defines.get('I_SIZE_KB' if side == 'i' else 'D_SIZE_KB', defines.get('SIZE_KB'))
    if size is not None:
        p['SIZE_KB'] = size
    if side == 'i' and defines.get('HIT_REG_I'):
        p['HIT_MODE'] = '"REG"'
    if side == 'i' and defines.get('HIT_MICROTAG'):
        p['HIT_MODE'] = '"REG"'
        p['MICROTAG_N'] = defines.get('MICROTAG_N', _TB_MICROTAG_N)
    if side == 'd' and defines.get('NOALLOC_HM'):
        p['NOALLOC_HMASTER'] = "4'h%x" % defines['NOALLOC_HM']
        p['NOALLOC_HMASTER_MASK'] = "4'hF"
    if side == 'd' and defines.get('D_PREFETCH'):
        p['PREFETCH'] = defines['D_PREFETCH']          # (the bench's D-side name)
    if side == 'd' and defines.get('D_HIT_MT'):
        p['HIT_MODE'] = '"REG"'
        p['MICROTAG_N'] = defines.get('D_MICROTAG_N', _TB_MICROTAG_N)
    if side == 'd' and defines.get('D_HIT_REG'):
        p['HIT_MODE'] = '"REG"'
    if side == 'd' and defines.get('WP_WT_WB'):
        p['WRITE_BACK'] = 1
    return p


def coverage_configs():
    sys.path.insert(0, _BIN)
    from sim_configs import SIM_CONFIGS
    out = []
    for label, defines, _ in SIM_CONFIGS:
        out.append((label + '_i', _params(defines, 'i'), 'arv_icache'))
        out.append((label + '_d', _params(defines, 'd'), 'arv_dcache'))
    return out
