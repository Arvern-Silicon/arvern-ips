/*----------------------------------------------------------------------------
 *          _    _           Family:    aRVern System IPs
 *         / \__/ \          File:      apb_i2c_regs.h
 *        /   /\   \         --------------------------------------------
 *    ===/   /=========      Copyright: (c) 2026, aRVern-dev
 *      /   / RV \   \       Contact:   arvernsilicon@gmail.com
 *     /___/______\___\      GitHub:    https://github.com/Arvern-Silicon
 *
 * SPDX-License-Identifier: BSD-3-Clause
 * Full license text is available in the LICENSE file at the repository root.
 *----------------------------------------------------------------------------
 * I2C controller register map: a structure overlaying the register window and
 * the field position / mask macros (CMSIS naming: APB_I2C_<REG>_<FIELD>_Pos
 * and _Msk). Reference: doc/apb_i2c.md.
 *----------------------------------------------------------------------------*/
#ifndef APB_I2C_REGS_H
#define APB_I2C_REGS_H

#include <stddef.h>
#include <stdint.h>

#define APB_I2C_IO  volatile                /* read-write register */
#define APB_I2C_I   volatile const          /* read-only register  */
#define APB_I2C_O   volatile                /* write-only register, reads 0 */

/*---------------------------------------------------------------------------
 * Register structure
 *---------------------------------------------------------------------------*/

/* The register window: 128 bytes at the minimum ADDRW = 7; a wider window
 * only adds unmapped space above 0x7C. */
typedef struct {
    APB_I2C_I    uint32_t INFO;             /* 0x000: build parameters                         */
    APB_I2C_IO   uint32_t CTRL;             /* 0x004: EN, DBG_POP                              */
             uint32_t RESERVED0[2];     /* 0x008 .. 0x00C: unmapped, read 0                */
    APB_I2C_IO   uint32_t TIMING0;          /* 0x010: SCL_LOW, SCL_HIGH                        */
    APB_I2C_IO   uint32_t TIMING1;          /* 0x014: SDA_HOLD, FILT                           */
    APB_I2C_IO   uint32_t TIMEOUT;          /* 0x018: units of 256 cycles, 0 = none            */
    APB_I2C_I    uint32_t STATUS;           /* 0x01C: FIFO levels, DROP, lines, OWNED, STALL, IDLE, BUSY */
    APB_I2C_IO   uint32_t THRESH;           /* 0x020: CMD_THR, RX_THR                          */
    APB_I2C_IO   uint32_t IRQ_EN;           /* 0x024: interrupt enables                        */
    APB_I2C_O    uint32_t IRQ_EN_SET;       /* 0x028: write 1 sets the IRQ_EN bit              */
    APB_I2C_O    uint32_t IRQ_EN_CLR;       /* 0x02C: write 1 clears the IRQ_EN bit            */
    APB_I2C_IO   uint32_t IRQ_PEND;         /* 0x030: causes, write 1 clears a sticky one      */
    APB_I2C_O    uint32_t CMD;              /* 0x034: whole-word write pushes an entry         */
    APB_I2C_I    uint32_t RXDATA;           /* 0x038: read pops the receive FIFO               */
    APB_I2C_O    uint32_t ACTION;           /* 0x03C: CMD_FLUSH, RX_FLUSH, ABORT, RECOVER      */
             uint32_t RESERVED1[8];     /* 0x040 .. 0x05C: unmapped, read 0                */
    APB_I2C_IO   uint32_t MDELEG;           /* 0x060: privilege gates, Machine mode only       */
             uint32_t RESERVED2[7];     /* 0x064 .. 0x07C: unmapped, read 0                */
} APB_I2C_TypeDef;

_Static_assert(offsetof(APB_I2C_TypeDef, INFO)       == 0x000, "I2C INFO offset");
_Static_assert(offsetof(APB_I2C_TypeDef, CTRL)       == 0x004, "I2C CTRL offset");
_Static_assert(offsetof(APB_I2C_TypeDef, TIMING0)    == 0x010, "I2C TIMING0 offset");
_Static_assert(offsetof(APB_I2C_TypeDef, TIMING1)    == 0x014, "I2C TIMING1 offset");
_Static_assert(offsetof(APB_I2C_TypeDef, TIMEOUT)    == 0x018, "I2C TIMEOUT offset");
_Static_assert(offsetof(APB_I2C_TypeDef, STATUS)     == 0x01C, "I2C STATUS offset");
_Static_assert(offsetof(APB_I2C_TypeDef, THRESH)     == 0x020, "I2C THRESH offset");
_Static_assert(offsetof(APB_I2C_TypeDef, IRQ_EN)     == 0x024, "I2C IRQ_EN offset");
_Static_assert(offsetof(APB_I2C_TypeDef, IRQ_EN_SET) == 0x028, "I2C IRQ_EN_SET offset");
_Static_assert(offsetof(APB_I2C_TypeDef, IRQ_EN_CLR) == 0x02C, "I2C IRQ_EN_CLR offset");
_Static_assert(offsetof(APB_I2C_TypeDef, IRQ_PEND)   == 0x030, "I2C IRQ_PEND offset");
_Static_assert(offsetof(APB_I2C_TypeDef, CMD)        == 0x034, "I2C CMD offset");
_Static_assert(offsetof(APB_I2C_TypeDef, RXDATA)     == 0x038, "I2C RXDATA offset");
_Static_assert(offsetof(APB_I2C_TypeDef, ACTION)     == 0x03C, "I2C ACTION offset");
_Static_assert(offsetof(APB_I2C_TypeDef, MDELEG)     == 0x060, "I2C MDELEG offset");
_Static_assert(sizeof(APB_I2C_TypeDef)               == 0x080, "I2C register window size");

/*---------------------------------------------------------------------------
 * Field definitions
 *---------------------------------------------------------------------------*/
#define APB_I2C_FIELD(pos, width)           (((1u << (width)) - 1u) << (pos))

/* INFO */
#define APB_I2C_INFO_CMD_FIFO_AW_Pos        0u
#define APB_I2C_INFO_CMD_FIFO_AW_Msk        APB_I2C_FIELD(0u, 4u)
#define APB_I2C_INFO_RX_FIFO_AW_Pos         4u
#define APB_I2C_INFO_RX_FIFO_AW_Msk         APB_I2C_FIELD(4u, 4u)
#define APB_I2C_INFO_DBG_Pos                16u
#define APB_I2C_INFO_DBG_Msk                APB_I2C_FIELD(16u, 1u)
#define APB_I2C_INFO_VERSION_Pos            28u
#define APB_I2C_INFO_VERSION_Msk            APB_I2C_FIELD(28u, 4u)
#define APB_I2C_INFO_VERSION_1              1u

/* CTRL */
#define APB_I2C_CTRL_EN_Pos                 0u
#define APB_I2C_CTRL_EN_Msk                 APB_I2C_FIELD(0u, 1u)
#define APB_I2C_CTRL_DBG_POP_Pos            9u
#define APB_I2C_CTRL_DBG_POP_Msk            APB_I2C_FIELD(9u, 1u)

/* TIMING0, TIMING1, TIMEOUT */
#define APB_I2C_TIMING0_SCL_LOW_Pos         0u
#define APB_I2C_TIMING0_SCL_LOW_Msk         APB_I2C_FIELD(0u, 16u)
#define APB_I2C_TIMING0_SCL_HIGH_Pos        16u
#define APB_I2C_TIMING0_SCL_HIGH_Msk        APB_I2C_FIELD(16u, 16u)
#define APB_I2C_TIMING1_SDA_HOLD_Pos        0u
#define APB_I2C_TIMING1_SDA_HOLD_Msk        APB_I2C_FIELD(0u, 16u)
#define APB_I2C_TIMING1_FILT_Pos            16u
#define APB_I2C_TIMING1_FILT_Msk            APB_I2C_FIELD(16u, 4u)
#define APB_I2C_TIMEOUT_Msk                 APB_I2C_FIELD(0u, 16u)

/* STATUS */
#define APB_I2C_STATUS_CMD_LVL_Pos          0u
#define APB_I2C_STATUS_CMD_LVL_Msk          APB_I2C_FIELD(0u, 9u)
#define APB_I2C_STATUS_RX_LVL_Pos           16u
#define APB_I2C_STATUS_RX_LVL_Msk           APB_I2C_FIELD(16u, 9u)
#define APB_I2C_STATUS_DROP_Msk             APB_I2C_FIELD(25u, 1u)
#define APB_I2C_STATUS_SCL_Msk              APB_I2C_FIELD(26u, 1u)
#define APB_I2C_STATUS_SDA_Msk              APB_I2C_FIELD(27u, 1u)
#define APB_I2C_STATUS_OWNED_Msk            APB_I2C_FIELD(28u, 1u)
#define APB_I2C_STATUS_STALL_Msk            APB_I2C_FIELD(29u, 1u)
#define APB_I2C_STATUS_IDLE_Msk             APB_I2C_FIELD(30u, 1u)
#define APB_I2C_STATUS_BUSY_Msk             APB_I2C_FIELD(31u, 1u)

/* THRESH */
#define APB_I2C_THRESH_CMD_THR_Pos          0u
#define APB_I2C_THRESH_CMD_THR_Msk          APB_I2C_FIELD(0u, 9u)
#define APB_I2C_THRESH_RX_THR_Pos           16u
#define APB_I2C_THRESH_RX_THR_Msk           APB_I2C_FIELD(16u, 9u)

/* IRQ_EN / IRQ_PEND */
#define APB_I2C_IRQ_CMD_LOW                 (1u << 0)
#define APB_I2C_IRQ_RX_HIGH                 (1u << 1)
#define APB_I2C_IRQ_DONE                    (1u << 2)
#define APB_I2C_IRQ_CMD_OVF                 (1u << 3)
#define APB_I2C_IRQ_RX_UDF                  (1u << 4)
#define APB_I2C_IRQ_CMD_ERR                 (1u << 5)
#define APB_I2C_IRQ_NACK                    (1u << 6)
#define APB_I2C_IRQ_BUS_ERR                 (1u << 7)
#define APB_I2C_IRQ_STICKY                  0xFCu

/* CMD entry */
#define APB_I2C_CMD_DATA_Msk                APB_I2C_FIELD(0u, 8u)
#define APB_I2C_CMD_START                   (1u << 8)
#define APB_I2C_CMD_STOP                    (1u << 9)
#define APB_I2C_CMD_READ                    (1u << 10)
#define APB_I2C_CMD_NACK_LAST               (1u << 11)

/* ACTION */
#define APB_I2C_ACTION_CMD_FLUSH            (1u << 0)
#define APB_I2C_ACTION_RX_FLUSH             (1u << 1)
#define APB_I2C_ACTION_ABORT                (1u << 2)
#define APB_I2C_ACTION_RECOVER              (1u << 3)

#endif /* APB_I2C_REGS_H */
