//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    submit_x_split
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : submit_x_split.f
// Module Description : Simulation submit file: ahb_x_split testbench + RTL.
//----------------------------------------------------------------------------

+incdir+.
tb_ahb_x_split.v

-f ../../../arv_primitives/rtl/verilog/filelist.f


+incdir+../../rtl/verilog/
../../rtl/verilog/ahb_x_split.v
