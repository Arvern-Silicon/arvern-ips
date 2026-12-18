"""Repository-specific settings of cov_const.py (apb_i2c).

TOP                 top module elaborated by Yosys
rtl_files()         RTL sources, absolute paths (filelist.f, nested -f followed)
coverage_configs()  [(label, {PARAM: value})] -- every DUT parameterisation the
                    coverage sweep (runcov = run_all) builds; a bit is waived only
                    if it is constant in all of them: the SIM_CONFIGS builds of
                    sim_configs.py, their I2C_TB_* defines mapped to parameters.
"""
import os, sys

_BIN = os.path.dirname(os.path.abspath(__file__))
RTL_DIR = os.path.normpath(os.path.join(_BIN, '..', '..', '..', 'rtl', 'verilog'))

TOP = 'apb_i2c'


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


_DEFINE_TO_PARAM = {
    'I2C_TB_CMD_FIFO_AW':  'CMD_FIFO_AW',
    'I2C_TB_RX_FIFO_AW':   'RX_FIFO_AW',
    'I2C_TB_ADDRW':        'ADDRW',
    'I2C_TB_ASYNC_RST_EN': 'ASYNC_RST_EN',
}


def _param(define, value):
    if define == 'I2C_TB_MDELEG_RST':
        return 'MDELEG_RST', "9'h%03x" % int(value)
    if define == 'I2C_TB_DBG_MASK':
        return 'DBG_PMASTER_MASK', "4'b{:04b}".format(int(value))
    return _DEFINE_TO_PARAM[define], value


def coverage_configs():
    sys.path.insert(0, _BIN)
    from sim_configs import SIM_CONFIGS
    # I2C_TB_FREE_CLK, _TR and _TF are bench settings, not DUT parameters
    return [(label, dict(_param(d, v) for d, v in defines.items()
                         if d not in ('I2C_TB_FREE_CLK', 'I2C_TB_TR', 'I2C_TB_TF', 'I2C_TB_TF_SCL')))
            for label, defines, _ in SIM_CONFIGS]
