//----------------------------------------------------------------------------
//          _    _           Family:    aRVern System IPs
//         / \__/ \          Module:    filelist
//        /   /\   \         --------------------------------------------
//    ===/   /=========      Copyright: (c) 2026, aRVern-dev
//      /   / RV \   \       Contact:   arvernsilicon@gmail.com
//     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
//
// SPDX-License-Identifier: BSD-3-Clause
// Full license text is available in the LICENSE file at the repository root.
//----------------------------------------------------------------------------
// File Name          : filelist.f
// Module Description : RTL source file list for arv_sdram_controller.
//----------------------------------------------------------------------------

//=============================================================================
// Shared common library (arv_ipdff reset primitive, synchronizers, etc.)
//=============================================================================
-f ../../../arv_primitives/rtl/verilog/filelist.f

//=============================================================================
// Module specific modules
//=============================================================================
arv_sdram_fifo.v
arv_sdram_engine.v
arv_sdram_regs.v
arv_sdram_controller.v
arv_sdram_ahb_port.v
