/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_uart_regs.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * UART register map: a structure overlaying the register window and the field
 * position / mask macros (CMSIS naming: APB_UART_<REG>_<FIELD>_Pos and _Msk).
 * Reference: doc/apb_uart.md.
 *----------------------------------------------------------------------------*/
#ifndef APB_UART_REGS_H
#define APB_UART_REGS_H

#include <stddef.h>
#include <stdint.h>

#define APB_UART_IO  volatile               /* read-write register */
#define APB_UART_I   volatile const         /* read-only register  */
#define APB_UART_O   volatile               /* write-only register, reads 0 */

/* The register window: 128 bytes at the minimum ADDRW = 7; a wider window
 * only adds unmapped space above 0x7C. */
typedef struct {
    APB_UART_I   uint32_t INFO;             /* 0x000: build parameters                         */
    APB_UART_IO  uint32_t CTRL;             /* 0x004: enables, frame, loopback, break, flow    */
             uint32_t RESERVED0[2];     /* 0x008 .. 0x00C: unmapped, read 0                */
    APB_UART_IO  uint32_t BAUD;             /* 0x010: FRAC, DIV (bit period in pclk cycles)    */
    APB_UART_IO  uint32_t RXTO;             /* 0x014: receive timeout in bit times, 0 = none   */
             uint32_t RESERVED1;        /* 0x018: unmapped, reads 0                        */
    APB_UART_I   uint32_t STATUS;           /* 0x01C: levels, lines, activity, TX_IDLE, BUSY   */
    APB_UART_IO  uint32_t THRESH;           /* 0x020: TX_THR, RX_THR                           */
    APB_UART_IO  uint32_t IRQ_EN;           /* 0x024: interrupt enables                        */
    APB_UART_O   uint32_t IRQ_EN_SET;       /* 0x028: write 1 sets the IRQ_EN bit              */
    APB_UART_O   uint32_t IRQ_EN_CLR;       /* 0x02C: write 1 clears the IRQ_EN bit            */
    APB_UART_IO  uint32_t IRQ_PEND;         /* 0x030: causes, write 1 clears a sticky one      */
    APB_UART_O   uint32_t TXDATA;           /* 0x034: a byte write pushes the byte             */
    APB_UART_I   uint32_t RXDATA;           /* 0x038: read pops {BRK, PE, FE, byte}            */
    APB_UART_O   uint32_t ACTION;           /* 0x03C: TX_FLUSH, RX_FLUSH                       */
             uint32_t RESERVED2[8];     /* 0x040 .. 0x05C: unmapped, read 0                */
    APB_UART_IO  uint32_t MDELEG;           /* 0x060: privilege gates, Machine mode only       */
             uint32_t RESERVED3[7];     /* 0x064 .. 0x07C: unmapped, read 0                */
} APB_UART_TypeDef;

_Static_assert(offsetof(APB_UART_TypeDef, INFO)       == 0x000, "UART INFO offset");
_Static_assert(offsetof(APB_UART_TypeDef, CTRL)       == 0x004, "UART CTRL offset");
_Static_assert(offsetof(APB_UART_TypeDef, BAUD)       == 0x010, "UART BAUD offset");
_Static_assert(offsetof(APB_UART_TypeDef, RXTO)       == 0x014, "UART RXTO offset");
_Static_assert(offsetof(APB_UART_TypeDef, STATUS)     == 0x01C, "UART STATUS offset");
_Static_assert(offsetof(APB_UART_TypeDef, THRESH)     == 0x020, "UART THRESH offset");
_Static_assert(offsetof(APB_UART_TypeDef, IRQ_EN)     == 0x024, "UART IRQ_EN offset");
_Static_assert(offsetof(APB_UART_TypeDef, IRQ_EN_SET) == 0x028, "UART IRQ_EN_SET offset");
_Static_assert(offsetof(APB_UART_TypeDef, IRQ_EN_CLR) == 0x02C, "UART IRQ_EN_CLR offset");
_Static_assert(offsetof(APB_UART_TypeDef, IRQ_PEND)   == 0x030, "UART IRQ_PEND offset");
_Static_assert(offsetof(APB_UART_TypeDef, TXDATA)     == 0x034, "UART TXDATA offset");
_Static_assert(offsetof(APB_UART_TypeDef, RXDATA)     == 0x038, "UART RXDATA offset");
_Static_assert(offsetof(APB_UART_TypeDef, ACTION)     == 0x03C, "UART ACTION offset");
_Static_assert(offsetof(APB_UART_TypeDef, MDELEG)     == 0x060, "UART MDELEG offset");
_Static_assert(sizeof(APB_UART_TypeDef)               == 0x080, "UART register window size");

#define APB_UART_FIELD(pos, width)          (((1u << (width)) - 1u) << (pos))

/* INFO */
#define APB_UART_INFO_TX_FIFO_AW_Pos        0u
#define APB_UART_INFO_TX_FIFO_AW_Msk        APB_UART_FIELD(0u, 4u)
#define APB_UART_INFO_RX_FIFO_AW_Pos        4u
#define APB_UART_INFO_RX_FIFO_AW_Msk        APB_UART_FIELD(4u, 4u)
#define APB_UART_INFO_DBG_Msk               APB_UART_FIELD(16u, 1u)
#define APB_UART_INFO_VERSION_Pos           28u
#define APB_UART_INFO_VERSION_Msk           APB_UART_FIELD(28u, 4u)
#define APB_UART_INFO_VERSION_1             1u

/* CTRL */
#define APB_UART_CTRL_TX_EN                 (1u << 0)
#define APB_UART_CTRL_RX_EN                 (1u << 1)
#define APB_UART_CTRL_DBITS_Pos             2u
#define APB_UART_CTRL_DBITS_Msk             APB_UART_FIELD(2u, 2u)
#define APB_UART_CTRL_PAR_EN                (1u << 4)
#define APB_UART_CTRL_PAR_ODD               (1u << 5)
#define APB_UART_CTRL_STOP2                 (1u << 6)
#define APB_UART_CTRL_LOOPBACK              (1u << 7)
#define APB_UART_CTRL_BREAK                 (1u << 8)
#define APB_UART_CTRL_DBG_POP               (1u << 9)
#define APB_UART_CTRL_CTS_EN                (1u << 10)
#define APB_UART_CTRL_RTS_EN                (1u << 11)
#define APB_UART_CTRL_FRAME_Msk             (APB_UART_CTRL_DBITS_Msk | APB_UART_CTRL_PAR_EN | \
                                             APB_UART_CTRL_PAR_ODD | APB_UART_CTRL_STOP2)

/* BAUD */
#define APB_UART_BAUD_FRAC_Msk              APB_UART_FIELD(0u, 4u)
#define APB_UART_BAUD_DIV_Pos               4u
#define APB_UART_BAUD_DIV_Msk               APB_UART_FIELD(4u, 16u)
#define APB_UART_BAUD_Msk                   APB_UART_FIELD(0u, 20u)

/* STATUS */
#define APB_UART_STATUS_TX_LVL_Pos          0u
#define APB_UART_STATUS_TX_LVL_Msk          APB_UART_FIELD(0u, 9u)
#define APB_UART_STATUS_RX_LVL_Pos          16u
#define APB_UART_STATUS_RX_LVL_Msk          APB_UART_FIELD(16u, 9u)
#define APB_UART_STATUS_RX_LINE             (1u << 25)
#define APB_UART_STATUS_CTS_N               (1u << 26)
#define APB_UART_STATUS_RTS_N               (1u << 27)
#define APB_UART_STATUS_RX_ACTIVE           (1u << 28)
#define APB_UART_STATUS_TX_ACTIVE           (1u << 29)
#define APB_UART_STATUS_TX_IDLE             (1u << 30)
#define APB_UART_STATUS_BUSY                (1u << 31)

/* THRESH */
#define APB_UART_THRESH_TX_THR_Pos          0u
#define APB_UART_THRESH_RX_THR_Pos          16u

/* IRQ_EN / IRQ_PEND */
#define APB_UART_IRQ_TX_LOW                 (1u << 0)
#define APB_UART_IRQ_RX_HIGH                (1u << 1)
#define APB_UART_IRQ_TX_DONE                (1u << 2)
#define APB_UART_IRQ_TX_OVF                 (1u << 3)
#define APB_UART_IRQ_RX_UDF                 (1u << 4)
#define APB_UART_IRQ_RX_OVR                 (1u << 5)
#define APB_UART_IRQ_RX_ERR                 (1u << 6)
#define APB_UART_IRQ_BREAK                  (1u << 7)
#define APB_UART_IRQ_RX_TO                  (1u << 8)
#define APB_UART_IRQ_STICKY                 0x1FCu

/* RXDATA */
#define APB_UART_RXDATA_DATA_Msk            APB_UART_FIELD(0u, 8u)
#define APB_UART_RXDATA_FE                  (1u << 8)
#define APB_UART_RXDATA_PE                  (1u << 9)
#define APB_UART_RXDATA_BRK                 (1u << 10)

/* ACTION */
#define APB_UART_ACTION_TX_FLUSH            (1u << 0)
#define APB_UART_ACTION_RX_FLUSH            (1u << 1)

#endif /* APB_UART_REGS_H */
