-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Michael Hartman
--
-- VIC-X: graphics and memory extension for the C64 (spec 0.2, v2; the v3 features too, each behind its capability bit)
--
-- Steps 1 and 2 of the FPGA block: the unlock, the ID and capability
-- registers, the two data ports with their auto-increment, VRAM, the
-- register space behind the ports, the palette, VIC-II colour remapping
-- (CTRL bit 3), the frame counter and the IRQ (step 1); bitmap layers
-- (step 2, CAP_FEAT bit 1); tile layers, layer 1 and the layer order
-- (step 3, CAP_FEAT bit 0); the DMA engine (step 5, CAP_FEAT bit 3).  The
-- sprite engine and the XRAM windows come later; their registers already
-- hold and read back their values.
--
-- Behaviour follows the VICE fork (src/vicx/vicx.c) register for register.
-- Plain VHDL-93 with inferred block RAM and no vendor IP, so the same file
-- builds in Quartus (MiSTer) and Vivado (Artix-7) and simulates in GHDL.
--
-- Bus interface
--   cpu_wr / cpu_rd are one-clock strobes, one per CPU access, with
--   cpu_addr / cpu_din valid in the same clock.  vic_cs qualifies them: the
--   access is to $D000-$D3FF with I/O mapped in; cpu_addr is the offset
--   within that range.  The VIC-II's own registers are not here: the core
--   keeps them, and leaves an access to VIC-X while `claim' is high.
--   cpu_dout is valid from the third clock after cpu_rd and held until the
--   next read, so the core must issue cpu_rd at least three clocks before it
--   samples the data.
--
-- Video interface
--   frame_start and line_start are one-clock strobes at raster line 0 and at
--   the start of each raster line; raster_y is the line number, valid with
--   line_start.  Each clock the block takes the VIC-II's colour index and the
--   core's RGB for it, and returns the RGB to show one clock later.
--   pix_ce marks the first clock of each pixel, four clocks apart or more
--   (the layers' and sprites' pixel takes four to work out); with it come vic_bg (the
--   VIC-II drew this pixel from $D021: background, not foreground, sprite or
--   border) and vic_win (the pixel is in the 320x200 display window, lines
--   51-250, the area the border opens on with 40 columns and 25 rows).
--
-- Wide window
--   $20842-$20845 move the window's left, right, top and bottom edges out
--   into the border, up to 32 pixels each side, 35 lines up and 37 down
--   (the visible frame); top and bottom are latched per frame, left and
--   right per line.  Layers and sprites count pixels from the widened
--   corner.  The horizontal position comes from counting pix_ce from
--   line_start, with the 320x200 area's first pixel learned from vic_win.
--
-- Layers (vicx_layer.vhd)
--   CTRL, the layer setups and the layer order are latched at line_start.
--   Each layer fetches its line from then on, in 8-byte blocks, into a line
--   buffer that the display reads as it goes; the fetch starts about 16 C64
--   cycles before the window's left edge and runs faster than the display
--   uses it.  A pixel whose block has not arrived is drawn transparent and
--   pulses lay_late.  vic_border marks the VIC-II's border pixels, which
--   stay in front over the 320x200 area whatever the order says.
--
-- External VRAM (EXT_VRAM = true)
--   VRAM is not block RAM inside the block but a memory reached through the
--   vx_* port (on the MiSTer, the SDRAM controller's VIC-X port).  Hold vx_req
--   with vx_we / vx_addr / vx_din / vx_be until vx_ack; a read returns the
--   8-byte-aligned block holding vx_addr in vx_rdata (byte n in bits
--   8n+7..8n) when vx_rvalid is high.  Requests go one at a time.
--   The CPU takes port data three clocks after its read, far sooner than
--   external memory answers, so each port keeps a copy of the 8-byte block
--   it points at, fetched ahead whenever its address leaves that block.
--   Port writes go into a 16-entry queue (the DMA engine's VRAM writes too,
--   which leave four entries free for the CPU) and update any copy holding
--   the same byte; a fetch in flight when a write to its block arrives is
--   discarded and made again.  A read that finds no copy ready gets $FF and
--   pulses vx_miss: that needs reads closer together than any 6510 code
--   makes them, or a memory too slow for this block.
--   port_rdy(p) says a read of port p's data register finds its byte: the
--   port's address is not in VRAM, or its copy is there (always, without
--   EXT_VRAM, and while locked: $D04F and $D053 are the VIC-II's then).  It
--   is right from two clocks after an access that moved the port.  A core
--   whose CPU reads faster than its memory answers (a turbo CPU: two port
--   reads a C64 cycle apart) holds a read of $D04F or $D053 that the block
--   claims while that port's bit is low, as it would for BA, and makes the
--   read when the bit is high; then that read does not miss.  The wait is
--   what the queued writes and one fetch take, some hundred clocks at most:
--   the DMA engine stops adding to the write queue while a port waits for
--   its block.  A read the core cannot hold (the REU's cycle on a data
--   port, a byte a C64 cycle) can still miss.
--   With port offsets (v3) a port's bit covers both its copies, the one at
--   its address and the one at address + offset: the core holds a read of
--   $D05E (bit 0) or $D060 (bit 1) the same way, and with the Kawari
--   front-end unlocked a read of its VRAM data registers, which go
--   through the offset copies.
--
-- XRAM windows (CAP_FEAT bit 4)
--   bus_addr is the address of the CPU's access, or the REU's on the C64
--   side; win_hit says a window takes it, and win_addr is the SDRAM
--   address it goes to instead (the core makes the access a RAM access
--   there, so it reads and writes XRAM over RAM, ROM and cartridge; no slot
--   covers $C000-$DFFF, so a window is never over I/O).  The decode is
--   combinational from bus_addr: the core must only use win_hit and
--   win_addr while bus_addr is the address of the access being made (a CPU
--   core may change its address some time after the bus was sampled, not
--   at the cycle's edge), and may register them where the path through
--   its memory map is long.
--
-- DMA engine (EXT_VRAM and CAP_FEAT bit 3)
--   Every space is reached through the vx_* port: C64 RAM at C64_BASE, VRAM
--   at VRAM_BASE, XRAM (the REU's memory, xram_mb MB) at XRAM_BASE.  The
--   engine works a byte at a time from an 8-byte read cache and writes words
--   (two bytes) at a time; VRAM writes go through the port write queue, so
--   the port copies stay right.  It takes the port after the CPU's writes,
--   the port fetches and the line fetch, and not at all while a layer or the
--   sprite engine is fetching its line (u_busy): a read slipped in between
--   two of their blocks brings four queued writes that go before them, and
--   that made a layer late once the window starts early in the line (seen
--   on the MiSTer as black lines while the blitter ran during the display;
--   tb_vicx_step2 with DMA and WX 40).  While a descriptor that touches C64
--   RAM runs, cpu_halt is high; the core holds the CPU the way the VIC-II's
--   BA does.
--   With CAP_BLIT bit 7, IRQ_STAT and IRQ_EN have bit 3, the DMA fault: set
--   by a write to DMA_CMD while the engine is busy (ignored, as without the
--   bit), by a list that ends after 4096 entries, and by a protected list
--   (DMA_CMD bits 2 and 3) at an entry whose destination space is not 1
--   (VRAM and registers): the list ends there, that entry is not run.  See
--   dma-fault-protected-lists.md.
--   Optional operations (CAP_BLIT generic, read at $D05B): bit 0 expand and
--   masked expand (operations 3, 4), a source byte per 8 destination
--   pixels, most significant bit first; bit 1 remap (operation 5): the
--   256-byte table is read from VRAM through the read cache as the
--   descriptor starts, into a block RAM, and each byte is looked up there
--   (two more clocks a byte); bit 3 mirror and backwards (+1 bits 6-7):
--   each byte's source and destination come from its row start and its
--   pixel in the row (DM_SEEK finds the first, with a multiply for a
--   backwards 2D transfer).  Strides are signed on every build.  Bit 2
--   scaled copy (operation 6): source row (r * Y step) >> 8 and byte
--   (x * X step) >> 8 (DM_SEEK works out each row's start from its number,
--   for every operation).  Bit 6 start fractions for it (+28 Y, +29 X, in
--   256ths of a source byte or row): source row (Y fraction + r * Y step)
--   >> 8 and byte (X fraction + x * X step) >> 8, where r and x count from
--   the transfer's first row and first byte before mirror or backwards
--   change where they go or when they run; with both 0 it is bit 2's copy.
--   +28 and +29 are the scaled copy's here, as +28-+30 are the pixel
--   blitter's for operations 7 and 8: the bytes are per operation.  The
--   descriptor is then read up to +29 (two clocks more each; +30 anyway
--   with the pixel blitter).  Bit 4 lists in VRAM (DMA_CMD bit 2): each
--   entry's bytes 0-27 (0-29 with bit 6, 0-30 with the pixel blitter) come
--   through the read cache into a fifth descriptor slot (4) as its turn
--   comes, and it runs from there.  Bit 5 the pixel blitter (CAP_FEAT2 bit
--   4, below).
--
-- v2 and v3 (CAP_FEAT bit 7, CAP_FEAT2 generic, read at $D05C; v2 is bits
--   5 and 7, the maths unit and no badlines, and the other six are v3)
--   CAP_FEAT2 bit 1, 2-bit bitmaps (X2), with bitmaps: layer mode bits
--   5-6 = 01, four pixels a byte; pixel p is entry bank * 16 + group * 4
--   + p, the group in bits 4-5 of +14 (vicx_layer).
--   CAP_FEAT2 bit 2, text layers and 1-bit bitmaps (X3), with layers: mode
--   bits 5-6 = 10 a text layer of 8x8 cells with an attribute byte each and
--   a hardware cursor, its character set read into a font cache in each
--   layer at the start of every frame; 11 a 1-bit bitmap (vicx_layer).
--   CAP_FEAT2 bit 4, the pixel blitter (X5), with the DMA engine: DMA
--   operations 7 PIXCOPY and 8 PIXFILL (CAP_BLIT bit 5 too), in VRAM only,
--   a pixel at a time at 1, 2, 4 or 8 bits (descriptor +28-+30): the byte
--   loop steps x in pixels, and each pixel reads its source byte through the
--   read cache and its destination byte through a second 8-byte cache, then
--   stores the destination byte with that pixel changed; the DMA's writes
--   update both caches, so an overlapping copy sees them.
--   CAP_FEAT2 bit 3, opaque colour 0 (X4): layer mode bit 4 makes the
--   layer's colour 0 opaque: palette entry 0, or a 4-bit bank's entry 0
--   (vicx_layer).
--   CAP_FEAT2 bit 6, port offsets (X7): P0_OFS/P1_OFS ($D05D/$D05F) and
--   P0_ODATA/P1_ODATA ($D05E/$D060) read and write at the port's address
--   plus its offset, and nothing steps.  With external VRAM each port then
--   keeps a second block copy, for address + offset, fetched ahead like the
--   first (views 2 and 3 below; with offset 0 one fetch fills both).
--   CAP_FEAT2 bit 5, the maths unit (X6): MATH_A/MATH_B ($D061-$D064), a
--   write to MATH_OP ($D065) starts 0 unsigned multiply, 1 signed multiply,
--   2 unsigned divide or 3 signed divide; the result is in MATH_R
--   ($D066-$D069).  A multiply takes 2 clocks, a divide 18; MATH_OP bit 7
--   reads 1 meanwhile.  Bit 0 is set by a divide by zero (quotient $FFFF,
--   remainder A) and cleared by the next multiply or divide (codes 0-3; a
--   reserved code leaves it).  STATUS2 ($D06A) reads 0: it has no bits
--   defined yet.  Features this build leaves out read $FF, as reserved
--   registers do.
--   CAP_FEAT2 bit 7, no badlines (X8): CTRL bit 5, latched with the rest of
--   CTRL at the start of each line, comes out on vic_nobadl for that line.
--   The host's VIC-II does the work: no badline condition on the line, and
--   its character and bitmap pixels drawn as $D021 background, behind its
--   sprites and never colliding with them (v3-plan.md section 1.6).  Set
--   the generic bit only where the VIC-II takes vic_nobadl; without it CTRL
--   bit 5 reads 0.  vic_hidegfx is the same bit, or a Kawari hires line
--   (below): the VIC-II hides its graphics then, and stops its badlines
--   only with vic_nobadl.
-- v2.1 frame latch (CAP_FEAT bit 5, notes/v2.md): CTRL bit 6.  While it is
--   set the layers take f_set, a copy of both setups made at frame_start
--   and in the clock after the bit is set, instead of the live setup at
--   each line_start; CTRL, the palette, the order and the wide window stay
--   per line.  Without the generic bit CTRL bit 6 reads 0.
--
-- Kawari front-end (CAP_FEAT bit 6, v3-plan.md section 8; needs X7, and
-- uses the maths unit, the layers, the DMA engine and the pixel blitter as
-- far as the build has them)
--   VIC-II Kawari's registers drive the VIC-X engine.  "VIC2" written to
--   $D03F unlocks them (a wrong byte restarts the key; refused while VIC-X
--   is unlocked, as VIC-X's key is while they are); $D03F with bit 7 set
--   relocks, and so does reset.  Unlocked, $D02F-$D03F are the front-end's
--   (claim and cpu_dout as for VIC-X's registers; not at the mirrors) and
--   kw_unlocked is high, so the core gives $D030 to VIC-X, not its turbo
--   register.  $D02F-$D032: maths operands, high byte first, reading the
--   X6 result highest byte first; $D033 starts X6 (Kawari's 0-3 are X6's
--   0, 2, 1, 3); $D034 reads $20; $D035/$D036 (IDX A/B) are the port
--   offsets (X7); $D037/$D038 VIDEO_MODE1/2; $D039-$D03B port A (port 0,
--   16-bit address) and $D03C-$D03E port B (port 1): a data access goes
--   through view 2 or 3 (address + offset, wrapping at 64 KB), then steps
--   the address by VIDEO_MEM_FLAGS ($D03F bits 0-3: +1, -1 or none).  With
--   flags bit 5 it reaches the overlay file at the address's low byte
--   instead: a 256-byte block RAM (cleared by the reset sweep, "VIC2" at
--   0-3), with $40-$7F mapped onto palette entries 0-15 (6 bits scaled to 8
--   on a write, >> 2 on a read; the spare bytes are the palette's own) and
--   the fixed bytes made up here (chip from the lines a frame, version
--   1.16, CAP $8A, "VICX").  The core merges kw_irq_flag / kw_irq_en into
--   $D019/$D01A bit 4; the block hears the CPU's writes there, and at
--   $D018 (bit 1, the case) and $D021, itself, and ORs flag and enable
--   into irq.
--   A $D03B write with both port functions 3 is an operation for the DMA
--   engine: its registers are kept (one waiting at most: a start while one
--   waits holds the CPU through cpu_halt until that one goes) and made into a
--   descriptor in slot 4 when the engine is free (VICE's kw_dma): copy and
--   copy backwards, fill, C64 RAM in vic_bank to VRAM and back, a copy into
--   the overlay (bytes landing in $40-$7F to the palette, scaled; the rest
--   skipped), and the blit as a PIXCOPY at the mode's depth (32 keeps its
--   source).  When it ends $D019 bit 4 is set and, unless another waits,
--   IDX A/B read 0 (after a blit, port B's high byte), but not a byte the
--   CPU wrote while it ran (kw_iw).
--   Kawari mode, from the first unlock until reset or a VIC-X unlock after
--   a relock: VIC-II colours go through palette entries 0-15, no wide
--   window; a line with VIDEO_MODE1 bit 4 is drawn by layer 0 with a setup
--   made here (kw_set, also for the font at frame_start), CTRL and order
--   overridden (ctrl_eff, ord_eff), vic_hidegfx high, and vic_nobadl high
--   unless VIDEO_MODE1 bit 3.  The text mode uses the text layer's
--   swapped-sets bit (mode bit 0, vicx_layer) for the case.
--
-- Reset
--   reset locks VIC-X, clears CTRL, IRQ, the ports and the layer setup, and restores the
--   stock palette.  The register space is then cleared by a sweep of about
--   2,500 clocks; VRAM keeps its contents (queued writes still go out).
--   A read on the vx_* port that is in flight at reset is still waited
--   for (its data are thrown away when they come): the memory side must
--   answer every request it has seen, reset or not.  If it is reset with
--   the block and forgets the read, no later request is made and VRAM
--   stays dead (tb_vicx_step1 -gEXT=true -gDROP=true shows it).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

package vicx_pkg is
    type rgb_array is array (0 to 15) of std_logic_vector(23 downto 0);
end package;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use work.vicx_pkg.all;

entity vicx is
    generic (
        VRAM_BITS    : natural := 17;           -- 2^17 = 128 KB
        -- what this build provides; with sprites (CAP_FEAT bit 2) also the
        -- sprite engine's size: 128 or 64 entries, 32 or 16 a line
        CAP_SPR      : natural := 0;
        CAP_SPRLINE  : natural := 0;
        CAP_FEAT     : std_logic_vector(7 downto 0) := x"00";
        -- optional blitter operations (CAP_BLIT, $D05B): bits 0-4, 6 and 7
        -- (see the DMA engine above); bit 5 follows CAP_FEAT2 bit 4
        CAP_BLIT     : std_logic_vector(7 downto 0) := x"00";
        -- v2 and v3 features (CAP_FEAT2, $D05C): bit 0 hires layers (X1),
        -- bit 1 2-bit bitmaps (X2), bit 2 text layers and 1-bit bitmaps
        -- (X3), bit 3 opaque colour 0 (X4), bit 4 pixel blitter (X5), bit 5
        -- maths unit (X6), bit 6 port offsets (X7) and bit 7 no badlines
        -- (X8, which needs a VIC-II that takes vic_nobadl)
        CAP_FEAT2    : std_logic_vector(7 downto 0) := x"00";
        EXT_VRAM     : boolean := false;        -- VRAM through the vx_* port
        -- both layers from one fetch and decode engine (vicx_layers) in
        -- place of two vicx_layer: the same pixels from fewer LUTs
        LAYER_SHARED : boolean := false;
        -- where the vx_* port finds each space (SDRAM byte addresses)
        VRAM_BASE    : natural := 16#0100000#;
        XRAM_BASE    : natural := 16#1000000#;
        C64_BASE     : natural := 16#0000000#
    );
    port (
        clk          : in  std_logic;
        reset        : in  std_logic;

        -- CPU bus
        vic_cs       : in  std_logic;
        cpu_addr     : in  std_logic_vector(9 downto 0);   -- offset in $D000-$D3FF
        cpu_din      : in  std_logic_vector(7 downto 0);
        cpu_wr       : in  std_logic;
        cpu_rd       : in  std_logic;
        claim        : out std_logic;                      -- VIC-X owns this access
        cpu_dout     : out std_logic_vector(7 downto 0);
        irq          : out std_logic;

        -- configuration from the core
        xram_mb      : in  std_logic_vector(7 downto 0);   -- REU size in MB, 0 = none
        stock_rgb    : in  rgb_array;                      -- the core's C64 palette

        -- video
        frame_start  : in  std_logic;
        line_start   : in  std_logic;
        vic_idx      : in  std_logic_vector(3 downto 0);
        vic_rgb      : in  std_logic_vector(23 downto 0);
        pix_ce       : in  std_logic := '1';               -- a new pixel this clock
        raster_y     : in  std_logic_vector(8 downto 0) := (others => '0');
        vic_bg       : in  std_logic := '0';               -- pixel drawn from $D021
        vic_win      : in  std_logic := '0';               -- pixel in the 320x200 window
        vic_border   : in  std_logic := '0';               -- pixel is the VIC-II's border
        rgb_out      : out std_logic_vector(23 downto 0);
        lay_late     : out std_logic;                      -- layer data not fetched in time
        vic_nobadl   : out std_logic;                      -- v2 (X8): CTRL bit 5 for this line
        -- v2: VIC-II character and bitmap graphics hidden this line (X8's
        -- CTRL bit 5, or a Kawari hires line); without the Kawari front-end
        -- the same as vic_nobadl
        vic_hidegfx  : out std_logic;

        -- v3 Kawari front-end (CAP_FEAT bit 6): its registers are live; the
        -- $D019/$D01A bit 4 state for the core to merge into its reads
        kw_unlocked  : out std_logic;
        kw_irq_flag  : out std_logic;
        kw_irq_en    : out std_logic;
        vic_bank     : in  std_logic_vector(1 downto 0) := "00";   -- VIC bank (address bits 15-14)

        -- external VRAM (EXT_VRAM only)
        vx_req       : out std_logic;
        vx_we        : out std_logic;
        vx_addr      : out std_logic_vector(24 downto 0);
        vx_din       : out std_logic_vector(15 downto 0);
        vx_be        : out std_logic_vector(1 downto 0);
        vx_ack       : in  std_logic := '0';
        vx_rdata     : in  std_logic_vector(63 downto 0) := (others => '0');
        vx_rvalid    : in  std_logic := '0';
        vx_miss      : out std_logic;
        port_rdy     : out std_logic_vector(1 downto 0);   -- a read of P0_DATA or P0_ODATA (bit 0) / P1_DATA or P1_ODATA (bit 1) finds its byte
        cpu_halt     : out std_logic;                      -- DMA touching C64 RAM: hold the CPU
        dma_pend     : out std_logic;                      -- DMA busy, its descriptor not yet decoded

        -- XRAM windows: the address of the CPU's (or the REU's) access to
        -- C64 memory, and whether a window takes it, with its SDRAM address
        bus_addr     : in  std_logic_vector(15 downto 0) := (others => '0');
        win_hit      : out std_logic;
        win_addr     : out std_logic_vector(24 downto 0)
    );
end entity;

architecture rtl of vicx is

    constant VERSION      : std_logic_vector(7 downto 0) := x"02";   -- spec 0.2 (v2)
    constant VRAM_SIZE    : natural := 2 ** VRAM_BITS;
    constant REGSPACE_SZ  : natural := 16#0A00#;           -- $20000-$209FF
    constant PAL_LO_SZ    : natural := 16#40#;             -- entries 0-15, in registers

    constant UNLOCK_REG   : natural := 16#6F#;

    type step_table_t is array (0 to 15) of natural range 0 to 640;
    constant STEP_TABLE : step_table_t :=
        (0, 1, 2, 4, 8, 16, 32, 40, 64, 80, 128, 160, 256, 320, 512, 640);

    type byte_array is array (natural range <>) of std_logic_vector(7 downto 0);
    type addr_array is array (0 to 1) of unsigned(17 downto 0);
    type step_array is array (0 to 1) of std_logic_vector(7 downto 0);

    -- lock state
    signal unlocked   : std_logic := '0';
    signal seq        : natural range 0 to 2 := 0;

    -- direct registers
    signal ctrl       : std_logic_vector(5 downto 0) := (others => '0');   -- bit 5 only with X8
    signal flat       : std_logic := '0';  -- v2.1: CTRL bit 6, the frame latch (only with HAS_FLAT)
    signal flat_d     : std_logic := '0';  -- flat a clock ago: the copy is taken when it rises
    signal irq_en     : std_logic_vector(3 downto 0) := (others => '0');     -- bit 3: with HAS_FAULT
    signal irq_stat   : std_logic_vector(3 downto 0) := (others => '0');
    signal frame      : unsigned(7 downto 0) := (others => '0');
    signal win        : byte_array(0 to 5) := (others => (others => '0'));
    signal port_addr  : addr_array := (others => (others => '0'));
    signal port_step  : step_array := (others => (others => '0'));
    type ofs_array is array (0 to 1) of unsigned(7 downto 0);
    signal port_ofs   : ofs_array := (others => (others => '0'));    -- v3 (X7)

    -- v2 maths unit (X6): operands from the CPU, the rest in `maths'
    signal math_a     : std_logic_vector(15 downto 0) := (others => '0');
    signal math_b     : std_logic_vector(15 downto 0) := (others => '0');
    signal math_go    : std_logic := '0';                  -- a write to MATH_OP, codes 0-3
    signal math_op    : std_logic_vector(1 downto 0) := "00";
    signal math_r     : std_logic_vector(31 downto 0) := (others => '0');
    signal math_busy  : std_logic := '0';
    signal math_dz    : std_logic := '0';
    type mt_state_t is (MT_IDLE, MT_MUL, MT_DIV, MT_SIGN);
    signal mt_st      : mt_state_t := MT_IDLE;
    signal mt_ma, mt_mb : signed(16 downto 0) := (others => '0');   -- sign- or zero-extended
    signal mt_num     : unsigned(15 downto 0) := (others => '0');   -- dividend, then quotient
    signal mt_den     : unsigned(15 downto 0) := (others => '0');
    signal mt_rem     : unsigned(16 downto 0) := (others => '0');
    signal mt_k       : natural range 0 to 15 := 0;
    signal mt_qneg, mt_rneg : std_logic := '0';

    -- v3 Kawari front-end (HAS_KAWARI): lock state, its registers, what it
    -- hears of the VIC-II's, and the line's layer 0 setup it makes
    signal kw_unl     : std_logic := '0';                  -- unlocked
    signal kw_seq     : unsigned(1 downto 0) := "00";      -- "VIC2" bytes matched
    signal kw_act     : std_logic := '0';                  -- Kawari mode: display, palette
    signal kw_ops     : byte_array(0 to 3) := (others => (others => '0'));  -- $D02F-$D032
    signal kw_m1      : std_logic_vector(7 downto 0) := (others => '0');   -- VIDEO_MODE1
    signal kw_m2      : std_logic_vector(7 downto 0) := (others => '0');   -- VIDEO_MODE2
    signal kw_fl      : std_logic_vector(6 downto 0) := (others => '0');   -- VIDEO_MEM_FLAGS
    signal kw_irqf    : std_logic := '0';                  -- $D019 bit 4
    signal kw_irqe    : std_logic := '0';                  -- $D01A bit 4
    signal kw_d018    : std_logic := '0';                  -- $D018 bit 1 (case)
    signal kw_d021    : std_logic_vector(3 downto 0) := (others => '0');
    signal kw_cur     : unsigned(15 downto 0) := (others => '0');          -- overlay $85/$86
    signal kw_ry      : unsigned(8 downto 0) := (others => '0');           -- last line's number
    signal kw_chip    : std_logic_vector(1 downto 0) := "01";              -- overlay $1F
    -- the cursor's cell, worked out over and over by subtracting 80
    signal kc_go      : std_logic := '1';
    signal kc_rem     : unsigned(10 downto 0) := (others => '0');
    signal kc_row     : unsigned(4 downto 0) := (others => '0');
    signal kc_none    : std_logic := '1';
    signal kw_ccol    : std_logic_vector(7 downto 0) := (others => '0');
    signal kw_crow    : std_logic_vector(7 downto 0) := (others => '1');
    -- the blit source (operation 32): width, height, pointer, x, y, stride
    signal kb_w, kb_h : unsigned(9 downto 0) := (others => '0');
    signal kb_sp, kb_sx : unsigned(15 downto 0) := (others => '0');
    signal kb_y, kb_st : unsigned(7 downto 0) := (others => '0');
    -- the operation waiting for the DMA engine, as the registers were at the
    -- $D03B write: 1 copy, 2 copy backwards, 3 fill, 4 C64 RAM to VRAM,
    -- 5 VRAM to C64 RAM, 6 blit
    signal kq_v       : std_logic := '0';
    signal kq_op      : std_logic_vector(2 downto 0) := "000";
    signal kq_ovl     : std_logic := '0';                  -- a copy into the overlay
    signal kq_a, kq_b, kq_len : unsigned(15 downto 0) := (others => '0');
    signal kq_fl      : std_logic_vector(7 downto 0) := (others => '0');   -- $D02F (blit flags)
    signal kq_bank    : std_logic_vector(1 downto 0) := "00";
    signal kq_m       : std_logic_vector(2 downto 0) := "000";             -- VIDEO_MODE1 bits 5-7
    signal kw_hold    : std_logic := '0';      -- a start while one waits: the CPU held until it goes
    signal kh_op      : std_logic_vector(7 downto 0) := x"00";             -- that start's code
    signal kw_iw      : std_logic_vector(1 downto 0) := "00";  -- IDX A/B written since the last start
    signal dm_kw      : std_logic := '0';                  -- the engine runs a Kawari operation
    signal dm_kblit   : std_logic := '0';                  -- ... a blit
    signal dm_ovl     : std_logic := '0';                  -- ... into the overlay's palette
    -- the overlay file (bytes the front-end does not make up itself)
    signal ov_we      : std_logic := '0';
    signal ov_wa, ov_ra : unsigned(7 downto 0) := (others => '0');
    signal ov_wd, ov_q : std_logic_vector(7 downto 0) := (others => '0');
    -- the display: a hires line drawn by layer 0 with the front-end's setup
    signal kw_lay     : std_logic;
    signal kw_set     : std_logic_vector(183 downto 0);
    signal ctrl_eff   : std_logic_vector(5 downto 0);      -- CTRL as the line latches it
    signal line_hide  : std_logic := '0';                  -- a Kawari hires line
    signal claim_i    : std_logic;
    signal kw_nxt     : addr_array;                       -- each port's address after a step

    -- palette entries 0-15 (R, G, B, spare each); until the first access
    -- after a reset they follow the core's stock palette
    signal pal_pend   : std_logic := '1';
    -- held in LUT RAM, a byte lane (R, G, B, spare) of 16 entries each.
    -- One store a clock (pl_we / pl_wa / pl_wd), taken in by the RAM a
    -- clock later; until then readers take it from pl_wd. The first access
    -- copies the stock palette in, an entry a clock (pl_cp, pl_k): until an
    -- entry is copied its bytes read as stock, unless stored since (pl_wm).
    type pl_mem_t is array (0 to 15) of std_logic_vector(7 downto 0);
    type pl_lane_t is array (0 to 3) of std_logic_vector(7 downto 0);
    -- each lane's RAM read at the four readers' entries
    signal pl_q_lay, pl_q_vic, pl_q_cpu, pl_q_dma : pl_lane_t;
    signal pl_we      : std_logic_vector(3 downto 0) := "0000";
    signal pl_wa      : unsigned(3 downto 0) := (others => '0');
    signal pl_wd      : pl_lane_t := (others => (others => '0'));
    signal pl_cp      : std_logic := '0';
    signal pl_k       : unsigned(3 downto 0) := (others => '0');
    signal pl_wm      : std_logic_vector(63 downto 0) := (others => '0');
    -- what each reader sees: a layer pixel's entry, a VIC-II colour's
    -- entry, the CPU port's byte, the DMA's byte
    signal pl_lay, pl_vic : std_logic_vector(23 downto 0);
    signal pl_cpu, pl_dma : std_logic_vector(7 downto 0);
    signal pl_cpa     : unsigned(5 downto 0);
    signal pl_stk     : std_logic_vector(7 downto 0);     -- the stock byte at pl_cpa

    -- memories
    signal regs      : byte_array(0 to REGSPACE_SZ - 1);
    signal regs_rd    : std_logic_vector(7 downto 0);
    signal regs_hi    : std_logic := '0';         -- read address past the space

    signal vram_q     : std_logic_vector(7 downto 0);
    signal regs_q     : std_logic_vector(7 downto 0);
    signal mem_raddr  : unsigned(17 downto 0) := (others => '0');

    signal vram_we    : std_logic := '0';
    signal regs_we    : std_logic := '0';
    signal mem_waddr  : unsigned(17 downto 0) := (others => '0');
    signal mem_wdata  : std_logic_vector(7 downto 0) := (others => '0');

    -- register-space clear after reset
    signal sweeping   : std_logic := '1';
    signal sweep_ptr  : unsigned(11 downto 0) := to_unsigned(PAL_LO_SZ, 12);

    -- read pipeline
    type rd_kind_t is (RD_NONE, RD_DIRECT, RD_PORT);
    -- (REG_OVL: the Kawari overlay file's RAM)
    type region_t is (REG_VRAM, REG_REGS, REG_PALLO, REG_ZERO, REG_UNMAPPED, REG_OVL);
    signal rd_kind    : rd_kind_t := RD_NONE;
    signal rd_kind2   : rd_kind_t := RD_NONE;
    signal rd_val  : std_logic_vector(7 downto 0) := (others => '0');
    signal rd_val2 : std_logic_vector(7 downto 0) := (others => '0');
    signal rd_region  : region_t := REG_UNMAPPED;
    signal rd_region2 : region_t := REG_UNMAPPED;
    signal rd_pal     : std_logic_vector(7 downto 0) := (others => '0');
    signal rd_pal2    : std_logic_vector(7 downto 0) := (others => '0');
    signal dout       : std_logic_vector(7 downto 0) := (others => '1');

    -- external VRAM: each port's copy of its 8-byte block, the write queue
    -- and the request engine
    -- block copies: 0 and 1 for the ports' addresses, 2 and 3 (v3, X7) for
    -- address + offset
    type blk_data_t is array (0 to 3) of std_logic_vector(63 downto 0);
    type blk_addr_t is array (0 to 3) of unsigned(13 downto 0);
    -- the write queue: 16 entries of byte enables (34-33), data (32-17)
    -- and VRAM address (16-0), in LUT RAM: one write a clock (the CPU's or
    -- the DMA's), stored a clock after it is queued
    type wq_mem_t   is array (0 to 15) of std_logic_vector(34 downto 0);
    type eng_t      is (E_IDLE, E_WREQ, E_DWREQ, E_RREQ);
    -- reads in flight, oldest first (data come back in order): a port's
    -- block, a layer's or the sprites' block, or the DMA's
    type rqk_t      is (K_PORT, K_LINE, K_DMA);
    signal blk_data   : blk_data_t := (others => (others => '0'));
    signal blk_addr   : blk_addr_t := (others => (others => '0'));
    signal blk_valid  : std_logic_vector(3 downto 0) := "0000";
    signal wq_mem     : wq_mem_t;
    signal wq_we      : std_logic := '0';
    signal wq_wa      : unsigned(3 downto 0) := (others => '0');
    signal wq_wd      : std_logic_vector(34 downto 0) := (others => '0');
    signal wq_q       : std_logic_vector(34 downto 0);
    signal wq_rd      : unsigned(3 downto 0) := (others => '0');
    signal wq_wr      : unsigned(3 downto 0) := (others => '0');
    signal wq_count   : natural range 0 to 16 := 0;
    signal eng        : eng_t := E_IDLE;
    signal f_blk      : unsigned(13 downto 0) := (others => '0');
    signal f_stale    : std_logic := '0';
    signal req_r      : std_logic := '0';
    signal we_r       : std_logic := '0';
    signal addr_r     : std_logic_vector(24 downto 0) := (others => '0');
    signal din_r      : std_logic_vector(15 downto 0) := (others => '0');
    signal be_r       : std_logic_vector(1 downto 0) := "00";
    signal miss_r     : std_logic := '0';
    signal port_rdy_r : std_logic_vector(1 downto 0) := "11";
    -- how far the DMA engine fills the 16-entry port write queue.  The four
    -- entries left are for the CPU's port writes: at most one a C64 cycle,
    -- and the queue empties faster than that while the engine adds none.
    constant WQ_DMA   : natural := 12;
    signal rd_ext     : std_logic_vector(7 downto 0) := (others => '0');
    signal rd_ext2    : std_logic_vector(7 downto 0) := (others => '0');

    -- the port's block is in its copy
    function has_blk(bv : std_logic_vector(3 downto 0); ba : blk_addr_t;
                     q : natural; a : unsigned(17 downto 0)) return boolean is
    begin
        return bv(q) = '1' and ba(q) = a(16 downto 3);
    end function;

    -- DMA engine
    constant HAS_DMA  : boolean := EXT_VRAM and CAP_FEAT(3) = '1';
    constant HAS_MATH : boolean := CAP_FEAT2(5) = '1';     -- v2 (X6)
    constant HAS_OFS  : boolean := CAP_FEAT2(6) = '1';     -- v3 (X7)
    constant HAS_OPQ  : boolean := CAP_FEAT2(3) = '1'      -- v3 (X4), only
        and (CAP_FEAT(0) = '1' or CAP_FEAT(1) = '1');      -- with layers
    constant HAS_HIRES : boolean := CAP_FEAT2(0) = '1'     -- v3 (X1), only
        and (CAP_FEAT(0) = '1' or CAP_FEAT(1) = '1');      -- with layers
    constant HAS_BMP2 : boolean := CAP_FEAT2(1) = '1'      -- v3 (X2), only
        and CAP_FEAT(1) = '1';                             -- with bitmaps
    constant HAS_TEXT : boolean := CAP_FEAT2(2) = '1'      -- v3 (X3), only
        and (CAP_FEAT(0) = '1' or CAP_FEAT(1) = '1');      -- with layers
    constant HAS_PIX  : boolean := HAS_DMA and CAP_FEAT2(4) = '1';  -- v3 (X5)
    constant HAS_NOBADL : boolean := CAP_FEAT2(7) = '1';          -- v2 (X8)
    constant HAS_KAWARI : boolean := CAP_FEAT(6) = '1';           -- v3 Kawari front-end
    constant HAS_FLAT : boolean := CAP_FEAT(5) = '1';             -- v2.1 frame latch
    -- CAP_FEAT2 as read: only the features this build has
    constant FEAT2_CAPS : std_logic_vector(7 downto 0) :=
        (0 => CAP_FEAT2(0) and (CAP_FEAT(0) or CAP_FEAT(1)),
         1 => CAP_FEAT2(1) and CAP_FEAT(1),
         2 => CAP_FEAT2(2) and (CAP_FEAT(0) or CAP_FEAT(1)),
         3 => CAP_FEAT2(3) and (CAP_FEAT(0) or CAP_FEAT(1)),
         4 => CAP_FEAT2(4) and CAP_FEAT(3) and std_logic'val(boolean'pos(EXT_VRAM) + 2),
         5 => CAP_FEAT2(5), 6 => CAP_FEAT2(6), 7 => CAP_FEAT2(7));
    -- block copies in use: one per port, and with offsets one more per port
    constant NVIEW    : natural := 2 + 2 * boolean'pos(HAS_OFS);

    -- the address each block copy follows: a port's, or (v3) a port's plus
    -- its offset.  Without offsets only views 0 and 1 are used (NVIEW).
    -- With the Kawari front-end unlocked (kw) the sum wraps at 64 KB.
    function view_addr(pa : addr_array; po : ofs_array; kw : std_logic; q : natural) return unsigned is
        variable r : unsigned(17 downto 0);
    begin
        if q < 2 then
            return pa(q);
        elsif HAS_OFS then
            r := pa(q - 2) + resize(po(q - 2), 18);
            if HAS_KAWARI and kw = '1' then
                r(17 downto 16) := "00";
            end if;
            return r;
        end if;
        return pa(q - 2);
    end function;
    constant HAS_EXPAND : boolean := HAS_DMA and CAP_BLIT(0) = '1';
    constant HAS_REMAP  : boolean := HAS_DMA and CAP_BLIT(1) = '1';
    constant HAS_DIR    : boolean := HAS_DMA and CAP_BLIT(3) = '1';
    constant HAS_SCALED : boolean := HAS_DMA and CAP_BLIT(2) = '1';
    constant HAS_LIST   : boolean := HAS_DMA and CAP_BLIT(4) = '1';
    constant HAS_FRAC   : boolean := HAS_SCALED and CAP_BLIT(6) = '1';
    constant HAS_FAULT  : boolean := HAS_DMA and CAP_BLIT(7) = '1';     -- the fault bit, protected lists
    -- the last descriptor byte the engine reads as each starts: +27, +29
    -- with the fractions, +30 with the pixel blitter (the bytes from +28 are
    -- per operation: the scaled copy's fractions, the pixel blitter's fields)
    function dsc_last_of return natural is
    begin
        if HAS_PIX then return 30; elsif HAS_FRAC then return 29; else return 27; end if;
    end function;
    constant DSC_LAST   : natural := dsc_last_of;
    function blit_caps return std_logic_vector is
        variable c : std_logic_vector(7 downto 0) := x"00";
    begin
        if HAS_EXPAND then c(0) := '1'; end if;
        if HAS_REMAP then c(1) := '1'; end if;
        if HAS_SCALED then c(2) := '1'; end if;
        if HAS_DIR then c(3) := '1'; end if;
        if HAS_LIST then c(4) := '1'; end if;
        if HAS_PIX then c(5) := '1'; end if;
        if HAS_FRAC then c(6) := '1'; end if;
        if HAS_FAULT then c(7) := '1'; end if;
        return c;
    end function;
    -- the descriptor about to run (the fields the engine uses): descriptors
    -- 0-3 are read from the register space at $20880 as each starts
    -- (DM_DLOAD), a list entry from VRAM (DM_LFETCH). The four are not kept
    -- in flip-flops: the register space already holds them.
    signal dsc_op, dsc_sp, dsc_fill, dsc_tr : std_logic_vector(7 downto 0) := (others => '0');
    signal dsc_src, dsc_dst : unsigned(23 downto 0) := (others => '0');
    signal dsc_w, dsc_h, dsc_ss, dsc_ds : unsigned(15 downto 0) := (others => '0');
    signal dsc_tbl    : unsigned(23 downto 0) := (others => '0');   -- remap table (+21-+23)
    signal dsc_xs, dsc_ys : unsigned(15 downto 0) := (others => '0'); -- scaled steps (+24-+27)
    signal dsc_pm, dsc_spx, dsc_dpx : std_logic_vector(7 downto 0) := (others => '0'); -- +28-+30 (X5)
    signal dsc_yf, dsc_xf : unsigned(7 downto 0) := (others => '0');  -- start fractions (+28, +29, operation 6)
    -- the descriptor loader: next byte to read, and the two reads in flight
    -- (valid, byte offset, reads as 0 because the reset sweep has not
    -- cleared it yet)
    signal dl_k       : unsigned(4 downto 0) := (others => '0');
    signal dl_v1, dl_v2, dl_z1, dl_z2 : std_logic := '0';
    signal dl_o1, dl_o2 : unsigned(4 downto 0) := (others => '0');
    -- remap: the table, loaded from VRAM as the descriptor starts
    type lut_t is array (0 to 255) of std_logic_vector(7 downto 0);
    signal lut        : lut_t;
    signal lut_we     : std_logic := '0';
    signal lut_wa, lut_ra : unsigned(7 downto 0) := (others => '0');
    signal lut_wd, lut_q  : std_logic_vector(7 downto 0) := (others => '0');
    signal dm_tbl     : unsigned(23 downto 0) := (others => '0');
    signal dm_ti      : unsigned(8 downto 0) := (others => '0');
    type dmst_t is (DM_IDLE, DM_START, DM_BYTE, DM_RWAIT, DM_RRD, DM_RR1, DM_RR2,
                  DM_PUT, DM_FLUSH, DM_WWAIT, DM_NEXT,
                  DM_TLOAD, DM_TWAIT, DM_LUT1, DM_LUT2, DM_SEEK,
                  DM_LFETCH, DM_LWAIT, DM_DLOAD, DM_NRD, DM_NR1, DM_NR2,
                  DM_SEEK2, DM_SEEK3, DM_PR1, DM_RWAIT2);
    signal dm_st      : dmst_t := DM_IDLE;
    signal dm_ret     : dmst_t := DM_IDLE;          -- where a flush goes back to
    signal dm_busy    : std_logic := '0';
    signal dm_c64     : std_logic := '0';
    signal dm_n       : natural range 0 to 4 := 0;
    signal dm_ran     : std_logic_vector(4 downto 0) := (others => '0');
    -- lists in VRAM: the list address ($2085C-$2085E, as last written), and
    -- while one runs: the entry's address, how many ran, the byte fetched
    signal dm_lreg    : unsigned(23 downto 0) := (others => '0');
    signal dm_list    : std_logic := '0';
    signal dm_la      : unsigned(23 downto 0) := (others => '0');
    signal dm_lc      : unsigned(11 downto 0) := (others => '0');
    signal dm_lk      : unsigned(4 downto 0) := (others => '0');
    signal dm_irqp    : std_logic := '0';
    signal dm_prot    : std_logic := '0';         -- the list is protected (DMA_CMD bit 3)
    signal dm_op      : std_logic_vector(2 downto 0) := "000";
    signal dm_ex      : std_logic := '0';           -- expand or masked expand
    signal dm_ss      : std_logic_vector(1 downto 0) := "00";
    signal dm_ds      : std_logic_vector(1 downto 0) := "00";
    signal dm_fill    : std_logic_vector(7 downto 0) := (others => '0');
    signal dm_tr      : std_logic_vector(7 downto 0) := (others => '0');
    signal dm_s, dm_t, dm_srow, dm_trow : unsigned(23 downto 0) := (others => '0');
    signal dm_sst, dm_dst : unsigned(15 downto 0) := (others => '0');
    signal dm_w, dm_i, dm_h, dm_r : unsigned(15 downto 0) := (others => '0');
    signal dm_x       : unsigned(15 downto 0) := (others => '0');  -- source pixel in the row
    -- X fraction + dm_x * X step (scaled copy), kept as x moves a pixel at a time
    signal dm_xacc    : unsigned(31 downto 0) := (others => '0');
    -- where dm_s and dm_t go (see dm_map), worked out with them in dm_pos
    signal dm_sk, dm_dk : natural range 0 to 3 := 0;
    signal dm_pv      : std_logic_vector(7 downto 0) := (others => '0');  -- a palette byte read
    signal dm_sa, dm_da : unsigned(24 downto 0) := (others => '0');
    -- a register-space store, for the register copies a clock later
    signal snq_v      : std_logic := '0';
    signal snq_a      : unsigned(11 downto 0) := (others => '0');
    signal snq_d      : std_logic_vector(7 downto 0) := (others => '0');
    -- a row's start over three clocks (DM_SEEK, 2, 3): the row, row * Y
    -- step, the destination and source offsets, last pixel * X step
    signal dm_ra      : unsigned(15 downto 0) := (others => '0');
    signal dm_yp      : unsigned(31 downto 0) := (others => '0');
    signal dm_tprod, dm_sprod : unsigned(23 downto 0) := (others => '0');
    signal dm_xw      : unsigned(31 downto 0) := (others => '0');
    signal dm_mir, dm_bwd : std_logic := '0';       -- mirror, backwards (+1 bits 6, 7)
    signal dm_sc      : std_logic := '0';           -- scaled copy
    signal dm_xs, dm_ys : unsigned(15 downto 0) := (others => '0');  -- its steps, 8.8
    signal dm_xf, dm_yf : unsigned(7 downto 0) := (others => '0');   -- start fractions (0 without bit 6)
    signal dm_s0, dm_t0 : unsigned(23 downto 0) := (others => '0');  -- source, destination
    -- the pixel blitter (X5): PIXCOPY or PIXFILL, depth, raster operation,
    -- skip, the first source and destination pixel (masked to the depth),
    -- and the source and destination pixel inside dm_s / dm_t's byte
    signal dm_px, dm_pf, dm_pskip : std_logic := '0';
    signal dm_dep, dm_rop : std_logic_vector(1 downto 0) := "00";
    signal dm_sp0, dm_dp0, dm_spi, dm_dpi : unsigned(2 downto 0) := (others => '0');
    -- its destination cache: 8 bytes at dm_c2key
    signal dm_c2valid : std_logic := '0';
    signal dm_c2key   : unsigned(21 downto 0) := (others => '0');
    signal dm_c2data  : std_logic_vector(63 downto 0) := (others => '0');
    signal dm_cvalid  : std_logic := '0';         -- read cache: 8 bytes at dm_ckey
    signal dm_ckey    : unsigned(21 downto 0) := (others => '0');
    signal dm_cdata   : std_logic_vector(63 downto 0) := (others => '0');
    signal dm_wa      : unsigned(24 downto 0) := (others => '0');   -- write buffer
    signal dm_wd      : std_logic_vector(15 downto 0) := (others => '0');
    signal dm_wbe     : std_logic_vector(1 downto 0) := "00";
    signal dm_wvram   : std_logic := '0';         -- the buffer is for VRAM
    signal dm_val     : std_logic_vector(7 downto 0) := (others => '0');
    signal dmr_req    : std_logic := '0';         -- request to the engine
    signal dmr_we     : std_logic := '0';
    signal dmr_addr   : unsigned(24 downto 0) := (others => '0');
    signal cur_k      : rqk_t := K_PORT;          -- the read being requested
    signal rq_n       : natural range 0 to 2 := 0;
    signal rq_k0, rq_k1 : rqk_t := K_PORT;
    signal rq_u0, rq_u1 : natural range 0 to 2 := 0;
    signal pf_busy    : std_logic := '0';         -- a port fetch requested or in flight
    signal xmask      : unsigned(23 downto 0);

    -- video
    constant HAS_BMP  : boolean := CAP_FEAT(1) = '1';
    constant WIN_TOP  : natural := 51;
    signal line_ctrl  : std_logic_vector(5 downto 0) := (others => '0');
    signal rgb_q      : std_logic_vector(23 downto 0) := (others => '0');

    -- layer setups as last written ($20800 and $20820, bytes 0-14; 15-22
    -- with text layers, X3), and the layer order ($20840)
    type lset_t is array (0 to 1) of std_logic_vector(183 downto 0);
    signal l_set      : lset_t := (others => (others => '0'));
    signal lay_set    : lset_t;          -- what the layers take (Kawari: its own layer 0)
    signal f_set      : lset_t := (others => (others => '0'));  -- v2.1: the setup for the frame
    signal s_set      : lset_t;          -- the setup the layers use: f_set or l_set
    signal s_order    : std_logic_vector(7 downto 0) := (others => '0');
    signal ord_eff    : std_logic_vector(7 downto 0);   -- the order a line latches
    constant HAS_TILES : boolean := CAP_FEAT(0) = '1';

    -- this line: each source's place in the order, 0 = in front
    -- (sprites, sprites behind, VIC-II, layer 0, layer 1)
    type pos_t is array (0 to 4) of unsigned(2 downto 0);
    constant SP_SPR   : natural := 0;
    constant SP_BEH   : natural := 1;
    constant SP_VIC   : natural := 2;
    constant SP_L0    : natural := 3;
    constant SP_L1    : natural := 4;
    signal line_pos   : pos_t := ("000", "001", "010", "011", "100");
    constant HAS_SPR  : boolean := CAP_FEAT(2) = '1';
    -- the sprite engine's sizes are CAP_SPR entries and CAP_SPRLINE a line

    -- the layers and their fetches
    -- fetch clients: layer 0, layer 1, sprites
    type uaddr_t is array (0 to 2) of unsigned(13 downto 0);
    type uidx_t  is array (0 to 1) of std_logic_vector(7 downto 0);
    signal u_req      : std_logic_vector(2 downto 0);
    signal u_addr     : uaddr_t;
    signal u_gnt      : std_logic_vector(2 downto 0) := "000";
    signal u_busy     : std_logic_vector(2 downto 0);   -- a client is fetching its line
    signal u_valid    : std_logic_vector(2 downto 0) := "000";
    signal u_data     : std_logic_vector(63 downto 0) := (others => '0');
    signal u_pref     : std_logic := '0';          -- whose turn when both ask
    signal f_lu       : natural range 0 to 2 := 0;
    signal q_idx      : uidx_t;
    signal q_ok       : std_logic_vector(1 downto 0);
    signal q_late     : std_logic_vector(1 downto 0);
    signal win_y      : unsigned(8 downto 0);
    signal in_win     : std_logic;

    -- the wide window: edges as written ($20842-$20845: left, right, top,
    -- bottom), top and bottom latched per frame, left and right per line,
    -- each stopped at the edge of the visible frame (VICE's PAL screen:
    -- 32 pixels each side, 35 lines above the 320x200 area, 37 below)
    type wide_t is array (0 to 3) of unsigned(7 downto 0);
    signal s_wide     : wide_t := (others => (others => '0'));
    signal f_top      : unsigned(5 downto 0) := (others => '0');
    signal f_bot      : unsigned(5 downto 0) := (others => '0');
    signal l_left     : unsigned(5 downto 0) := (others => '0');
    signal l_right    : unsigned(5 downto 0) := (others => '0');
    signal c_left, c_right : unsigned(5 downto 0);
    signal win_w      : unsigned(8 downto 0);        -- this line's window width
    signal win_first  : unsigned(8 downto 0);        -- the window's first and last raster lines
    signal win_last   : unsigned(8 downto 0);
    signal line_in    : std_logic := '0';            -- this line is in the window
    signal hx         : unsigned(8 downto 0) := (others => '0');   -- pixel in the line
    signal wx0        : unsigned(8 downto 0) := to_unsigned(136, 9); -- the 320x200 area's first pixel
    signal vic_win_d  : std_logic := '0';
    signal in_wwin    : std_logic;                   -- the pixel coming in is in the window

    -- the sprite engine
    signal sp_front   : std_logic_vector(7 downto 0) := (others => '0');
    signal sp_behind  : std_logic_vector(7 downto 0) := (others => '0');
    signal sp_tw_we   : std_logic;
    signal sp_tw_a    : unsigned(11 downto 0);
    signal sp_tw_d    : std_logic_vector(7 downto 0);
    signal sp_preq    : std_logic := '0';
    signal sp_paddr   : unsigned(11 downto 0) := (others => '0');
    signal sp_pdata   : std_logic_vector(7 downto 0) := (others => '0');
    signal sp_pack    : std_logic := '0';
    signal sp_irq     : std_logic := '0';
    signal x_done     : std_logic;

    -- block RAM VRAM: a layer's block read a byte at a time, on clocks the
    -- CPU leaves the read port free
    signal br_busy    : std_logic := '0';
    signal br_u       : natural range 0 to 2 := 0;
    signal br_blk     : unsigned(13 downto 0) := (others => '0');
    signal br_n       : natural range 0 to 8 := 0;
    signal br_i       : unsigned(2 downto 0) := (others => '0');
    signal br_iss     : std_logic := '0';
    signal br_ib      : unsigned(2 downto 0) := (others => '0');
    signal br_buf     : std_logic_vector(63 downto 0) := (others => '0');
    signal br_addr    : unsigned(16 downto 0);
    signal vram_ra    : unsigned(16 downto 0);

    -- palette entries 16-255 for the display (copies of the register space)
    type pal_ram_t is array (0 to 255) of std_logic_vector(7 downto 0);
    signal pal_r, pal_g, pal_b : pal_ram_t := (others => (others => '0'));
    signal pal_ra     : unsigned(7 downto 0);
    signal pal_q      : std_logic_vector(23 downto 0) := (others => '0');
    signal pal_wa     : unsigned(11 downto 0);
    signal pal_wd     : std_logic_vector(7 downto 0);
    signal pal_we     : std_logic;

    -- display: the frontmost opaque layer for each pixel, then its colour
    signal vx_x       : unsigned(8 downto 0) := (others => '0');   -- window pixel
    signal w_idx      : std_logic_vector(7 downto 0);
    -- the winner a clock later, for the palette RAM's address (a pixel
    -- lasts four clocks or more, so there is a clock to spare)
    signal w_idx_r    : std_logic_vector(7 downto 0) := (others => '0');
    signal w_ok_r, w_vf_r, w_late_r : std_logic := '0';
    signal w_ok       : std_logic;
    signal w_vf       : std_logic;                 -- the VIC-II is in front of it
    signal b_idx      : std_logic_vector(7 downto 0) := (others => '0');
    signal b_ok       : std_logic := '0';
    signal b_vf       : std_logic := '0';
    signal b_late     : std_logic := '0';
    signal cur_ok     : std_logic := '0';
    signal cur_vf     : std_logic := '0';
    signal cur_rgb    : std_logic_vector(23 downto 0) := (others => '0');
    signal late_r     : std_logic := '0';
    -- v3 hires (X1): the layers' x counts half pixels; the second half of
    -- each pixel starts two clocks after pix_ce (pix_h)
    signal lay_x      : unsigned(9 downto 0);
    signal half       : std_logic := '0';
    signal pix_d1     : std_logic := '0';
    signal pix_h      : std_logic := '0';
    signal win_h      : std_logic := '0';   -- the pixel's in_wwin, for its second half

    function in_regs(off : natural) return boolean is
    begin
        return off >= 16#40# and off <= 16#6F#;
    end function;

    -- v3 Kawari front-end: its registers, $D02F-$D03F
    function in_kw(off : natural) return boolean is
    begin
        return off >= 16#2F# and off <= 16#3F#;
    end function;

    -- a Kawari port's address after a data access: port function f (1 +1,
    -- 2 -1, 0 and 3 none), wrapping at 64 KB
    function kw_stepped(a : unsigned(17 downto 0); f : std_logic_vector(1 downto 0))
        return unsigned is
        variable r : unsigned(15 downto 0);
    begin
        r := a(15 downto 0);
        if f = "01" then
            r := r + 1;
        elsif f = "10" then
            r := r - 1;
        end if;
        return "00" & r;
    end function;

    -- which memory a port address reaches
    function region_of(a : unsigned(17 downto 0)) return region_t is
    begin
        if to_integer(a) < VRAM_SIZE then
            return REG_VRAM;
        elsif a(17) = '1' and to_integer(a(16 downto 0)) < REGSPACE_SZ then
            if to_integer(a(16 downto 0)) < PAL_LO_SZ then
                return REG_PALLO;
            end if;
            return REG_REGS;
        end if;
        return REG_UNMAPPED;
    end function;

    function stepped(a : unsigned(17 downto 0); s : std_logic_vector(7 downto 0))
        return unsigned is
        variable d : unsigned(17 downto 0);
    begin
        d := to_unsigned(STEP_TABLE(to_integer(unsigned(s(6 downto 3)))), 18);
        if s(7) = '1' then
            return a - d;
        end if;
        return a + d;
    end function;

    function stock_byte(p : rgb_array; i : natural) return std_logic_vector is
        variable c : std_logic_vector(23 downto 0);
    begin
        c := p(i / 4);
        case i mod 4 is
            when 0      => return c(23 downto 16);
            when 1      => return c(15 downto 8);
            when 2      => return c(7 downto 0);
            when others => return x"00";
        end case;
    end function;


    -- the order register as places, 0 = in front: higher priority first,
    -- ties sprite engine, VIC-II, layer 0, layer 1; sprites with the behind
    -- bit right behind the source that follows the sprite engine
    function order_pos(o : std_logic_vector(7 downto 0)) return pos_t is
        type four_t is array (0 to 3) of natural range 0 to 4;
        variable pri  : four_t;
        variable sq   : four_t := (SP_SPR, SP_VIC, SP_L0, SP_L1);
        variable t    : natural range 0 to 4;
        variable pos  : pos_t;
        variable n    : natural range 0 to 5 := 0;
        variable pend : boolean := false;
    begin
        pri(0) := to_integer(unsigned(o(7 downto 6)));     -- in sq's starting order
        pri(1) := to_integer(unsigned(o(5 downto 4)));
        pri(2) := to_integer(unsigned(o(1 downto 0)));
        pri(3) := to_integer(unsigned(o(3 downto 2)));
        -- stable sort of the four sources, high priority first
        for a in 0 to 2 loop
            for c in 2 downto 0 loop
                if c >= a and pri(c + 1) > pri(c) then
                    t := pri(c); pri(c) := pri(c + 1); pri(c + 1) := t;
                    t := sq(c); sq(c) := sq(c + 1); sq(c + 1) := t;
                end if;
            end loop;
        end loop;
        for k in 0 to 3 loop
            pos(sq(k)) := to_unsigned(n, 3);
            n := n + 1;
            if sq(k) = SP_SPR then
                pend := true;
            elsif pend then
                pos(SP_BEH) := to_unsigned(n, 3);
                n := n + 1;
                pend := false;
            end if;
        end loop;
        if pend then
            pos(SP_BEH) := to_unsigned(n, 3);
        end if;
        return pos;
    end function;

    function byte_of(d : std_logic_vector(63 downto 0); n : unsigned(2 downto 0))
        return std_logic_vector is
        variable i : natural range 0 to 7;
    begin
        i := to_integer(n);
        return d(8 * i + 7 downto 8 * i);
    end function;

    -- the pixel blitter (X5): pixel i of a byte at depth dep (0 1-bit to 3
    -- 8-bit), the leftmost pixel in the high bits; its value in the low bits
    function pix_get(b : std_logic_vector(7 downto 0); dep : std_logic_vector(1 downto 0);
                     i : unsigned(2 downto 0)) return std_logic_vector is
        variable v : std_logic_vector(7 downto 0) := x"00";
    begin
        case dep is
            when "00"   => v(0) := b(7 - to_integer(i));
            when "01"   =>
                case i(1 downto 0) is       -- (constant slices: Quartus 17)
                    when "00"   => v(1 downto 0) := b(7 downto 6);
                    when "01"   => v(1 downto 0) := b(5 downto 4);
                    when "10"   => v(1 downto 0) := b(3 downto 2);
                    when others => v(1 downto 0) := b(1 downto 0);
                end case;
            when "10"   => if i(0) = '0' then v(3 downto 0) := b(7 downto 4);
                           else v(3 downto 0) := b(3 downto 0); end if;
            when others => v := b;
        end case;
        return v;
    end function;
    function pix_put(b : std_logic_vector(7 downto 0); dep : std_logic_vector(1 downto 0);
                     i : unsigned(2 downto 0); v : std_logic_vector(7 downto 0))
        return std_logic_vector is
        variable r : std_logic_vector(7 downto 0) := b;
    begin
        case dep is
            when "00"   => r(7 - to_integer(i)) := v(0);
            when "01"   =>
                case i(1 downto 0) is
                    when "00"   => r(7 downto 6) := v(1 downto 0);
                    when "01"   => r(5 downto 4) := v(1 downto 0);
                    when "10"   => r(3 downto 2) := v(1 downto 0);
                    when others => r(1 downto 0) := v(1 downto 0);
                end case;
            when "10"   => if i(0) = '0' then r(7 downto 4) := v(3 downto 0);
                           else r(3 downto 0) := v(3 downto 0); end if;
            when others => r := v;
        end case;
        return r;
    end function;
    -- a pixel's value bits at depth dep
    function pix_mask(dep : std_logic_vector(1 downto 0)) return std_logic_vector is
    begin
        case dep is
            when "00"   => return x"01";
            when "01"   => return x"03";
            when "10"   => return x"0F";
            when others => return x"FF";
        end case;
    end function;

begin

    assert not HAS_SPR or ((CAP_SPR = 128 or CAP_SPR = 64) and
                           (CAP_SPRLINE = 32 or CAP_SPRLINE = 16))
        report "vicx: sprites need CAP_SPR 128 or 64 and CAP_SPRLINE 32 or 16"
        severity failure;

    -- the remap table: one write and one registered read a clock
    lut_mem : process (clk)
    begin
        if rising_edge(clk) then
            if lut_we = '1' then
                lut(to_integer(lut_wa)) <= lut_wd;
            end if;
            lut_q <= lut(to_integer(lut_ra));
        end if;
    end process;

    assert not HAS_KAWARI or HAS_OFS
        report "vicx: the Kawari front-end (CAP_FEAT bit 6) needs port offsets (CAP_FEAT2 bit 6)"
        severity failure;

    -- VIC-X owns $D040-$D06F while unlocked, the Kawari front-end $D02F-$D03F
    -- while it is; the mirrors at $D100-$D3FF never
    claim_i <= '1' when vic_cs = '1' and cpu_addr(9 downto 8) = "00" and
                        ((unlocked = '1' and in_regs(to_integer(unsigned(cpu_addr(7 downto 0))))) or
                         (HAS_KAWARI and kw_unl = '1' and in_kw(to_integer(unsigned(cpu_addr(7 downto 0))))))
               else '0';
    claim <= claim_i;

    irq      <= '1' when (irq_stat and irq_en) /= "0000" or (kw_irqf = '1' and kw_irqe = '1') else '0';
    kw_unlocked <= kw_unl;
    kw_irq_flag <= kw_irqf;
    kw_irq_en   <= kw_irqe;
    vic_hidegfx <= line_ctrl(5) or line_hide;
    cpu_dout <= dout;
    rgb_out  <= rgb_q;

    vx_req   <= req_r;
    vx_we    <= we_r;
    vx_addr  <= addr_r;
    vx_din   <= din_r;
    vx_be    <= be_r;
    vx_miss  <= miss_r;
    port_rdy <= port_rdy_r;
    lay_late <= late_r;
    vic_nobadl <= line_ctrl(5);
    cpu_halt <= dm_c64 or kw_hold;
    -- From DMA_CMD's write (and between descriptors) until DM_START has
    -- decided whether the descriptor touches C64 RAM (dm_c64), the DMA may
    -- be about to: a core whose CPU runs faster than the halt is sampled can
    -- hold its reads from C64 memory on this as well.
    dma_pend <= '1' when dm_busy = '1' and
                         (dm_st = DM_DLOAD or dm_st = DM_LFETCH or dm_st = DM_LWAIT or
                          dm_st = DM_NEXT or dm_st = DM_NRD or dm_st = DM_NR1 or
                          dm_st = DM_NR2 or dm_st = DM_START) else '0';

    -- XRAM windows: W0 and W1, each in one of the slots $2000, $4000,
    -- $6000, $8000, $A000 or $E000 (codes 0-5) when bit 7 of its slot
    -- register is set; W0 wins if both sit in one slot.  Page n of XRAM
    -- (8 KB each) shows there, over RAM, ROM and cartridge whatever $01
    -- says.  Without XRAM no window takes an access (VICE reads $FF there).
    win_dec : process (bus_addr, win, xram_mb, xmask)
        variable code : integer range -1 to 5;
        variable hit  : boolean;
        variable xa   : unsigned(23 downto 0);
    begin
        case bus_addr(15 downto 13) is
            when "001"  => code := 0;
            when "010"  => code := 1;
            when "011"  => code := 2;
            when "100"  => code := 3;
            when "101"  => code := 4;
            when "111"  => code := 5;
            when others => code := -1;
        end case;
        hit := false;
        xa  := (others => '0');
        for w in 1 downto 0 loop                    -- W0 last, so it wins
            if code >= 0 and win(3 * w + 2)(7) = '1' and
               to_integer(unsigned(win(3 * w + 2)(2 downto 0))) = code then
                hit := true;
                xa  := unsigned(win(3 * w + 1)(2 downto 0)) & unsigned(win(3 * w)) &
                       unsigned(bus_addr(12 downto 0));
            end if;
        end loop;
        if hit and unsigned(xram_mb) /= 0 then
            win_hit <= '1';
        else
            win_hit <= '0';
        end if;
        win_addr <= std_logic_vector(to_unsigned(XRAM_BASE, 25) + resize(xa and xmask, 25));
    end process;

    -- XRAM wraps at its size (a power of two MB; 16 MB and up: 24 bits)
    xmask <= (others => '1') when unsigned(xram_mb) >= 16 else
             shift_left(resize(unsigned(xram_mb), 24), 20) - 1;

    ---------------------------------------------------------------------------
    -- memories: one read port and one write port each

    gen_bram : if not EXT_VRAM generate
        signal vram : byte_array(0 to VRAM_SIZE - 1);
    begin
        vram_mem : process (clk)
        begin
            if rising_edge(clk) then
                if vram_we = '1' then
                    vram(to_integer(mem_waddr(VRAM_BITS - 1 downto 0))) <= mem_wdata;
                end if;
                vram_q <= vram(to_integer(vram_ra(VRAM_BITS - 1 downto 0)));
            end if;
        end process;
    end generate;

    gen_ext : if EXT_VRAM generate
        vram_q <= x"FF";
    end generate;

    -- the block RAM's read port: a CPU port read in its clock, else the
    -- line fetch
    vram_ra <= mem_raddr(16 downto 0) when rd_kind = RD_PORT else br_addr;
    br_addr <= br_blk & br_i;

    -- the window: lines from the frame's top edge, width from the edges as
    -- written (each layer and the sprites latch it at line_start)
    -- (a Kawari hires line has no wide window)
    c_left    <= to_unsigned(0, 6) when kw_lay = '1' else
                 to_unsigned(32, 6) when s_wide(0) > 32 else s_wide(0)(5 downto 0);
    c_right   <= to_unsigned(0, 6) when kw_lay = '1' else
                 to_unsigned(32, 6) when s_wide(1) > 32 else s_wide(1)(5 downto 0);
    win_w     <= to_unsigned(320, 9) + c_left + c_right;
    win_first <= to_unsigned(WIN_TOP, 9) - f_top;
    win_last  <= to_unsigned(WIN_TOP + 199, 9) + f_bot;
    win_y     <= unsigned(raster_y) - win_first;
    in_win    <= '1' when unsigned(raster_y) >= win_first and unsigned(raster_y) <= win_last else '0';
    in_wwin   <= '1' when line_in = '1' and (vic_win = '1' or (hx + l_left >= wx0 and hx < wx0 + 320 + l_right)) else '0';

    -- the two layers, at half-pixel x (both halves the same without X1)
    lay_x <= vx_x & half when HAS_HIRES else vx_x & '0';

    gen_layers : for n in 0 to 1 generate
        gen_own : if not LAYER_SHARED generate
            lay : entity work.vicx_layer
                generic map (HAS_TILES => HAS_TILES, HAS_BMP => HAS_BMP, HAS_OPQ => HAS_OPQ,
                             HAS_HIRES => HAS_HIRES, HAS_BMP2 => HAS_BMP2, HAS_TEXT => HAS_TEXT)
                port map (
                    clk => clk, reset => reset,
                    frame_start => frame_start, line_start => line_start, enable => ctrl_eff(n),
                    win_y => win_y, in_win => in_win, width => win_w, setup => lay_set(n),
                    f_req => u_req(n), f_addr => u_addr(n), f_gnt => u_gnt(n),
                    f_valid => u_valid(n), f_data => u_data, f_busy => u_busy(n),
                    x => lay_x, q_idx => q_idx(n), q_ok => q_ok(n), q_late => q_late(n));
        end generate;
    end generate;

    -- or both from one engine
    gen_shared : if LAYER_SHARED generate
        lays : entity work.vicx_layers
            generic map (HAS_TILES => HAS_TILES, HAS_BMP => HAS_BMP, HAS_OPQ => HAS_OPQ,
                         HAS_HIRES => HAS_HIRES, HAS_BMP2 => HAS_BMP2, HAS_TEXT => HAS_TEXT)
            port map (
                clk => clk, reset => reset,
                frame_start => frame_start, line_start => line_start,
                enable => ctrl_eff(1 downto 0),
                win_y => win_y, in_win => in_win, width => win_w,
                setup0 => lay_set(0), setup1 => lay_set(1),
                f_req => u_req(1 downto 0), f_addr0 => u_addr(0), f_addr1 => u_addr(1),
                f_gnt => u_gnt(1 downto 0), f_valid => u_valid(1 downto 0), f_data => u_data,
                f_busy => u_busy(1 downto 0),
                x => lay_x, q_idx0 => q_idx(0), q_idx1 => q_idx(1),
                q_ok => q_ok, q_late => q_late);
    end generate;

    ---------------------------------------------------------------------------
    -- v3 Kawari front-end: the display.  In Kawari mode a line with
    -- VIDEO_MODE1 bit 4 (hires) is drawn by layer 0 with the setup below in
    -- place of the one in the register space (which is left alone): CTRL
    -- layer 0 on for modes 000, 010, 011 and 100, layer 1 and the sprites
    -- off, background transparent, no badlines unless VIDEO_MODE1 bit 3;
    -- order 0 (VIC-II in front, so its border and sprites stay on top), no
    -- wide window.  Kawari mode also maps VIC-II colours through palette
    -- entries 0-15 (CTRL bit 3).  The layers take setup and enable at
    -- line_start (and the setup at frame_start for the font), the line
    -- latches ctrl_eff and the order then.

    kw_lay <= '1' when HAS_KAWARI and kw_act = '1' and kw_m1(4) = '1' else '0';

    kw_ctrl : process (ctrl, kw_act, kw_lay, kw_m1)
        variable c : std_logic_vector(5 downto 0);
    begin
        c := ctrl;
        if HAS_KAWARI and kw_act = '1' then
            c(3) := '1';                                -- PALMAP
        end if;
        if kw_lay = '1' then
            case kw_m1(7 downto 5) is
                when "000" | "010" | "011" | "100" => c(0) := '1';
                when others => c(0) := '0';             -- undocumented: no layer
            end case;
            c(1) := '0';
            c(2) := '0';
            c(4) := '1';                                -- BGTRANS
            c(5) := not kw_m1(3);                       -- no badlines
        end if;
        ctrl_eff <= c;
    end process;

    ord_eff    <= x"00" when kw_lay = '1' else s_order;

    -- a Kawari port's address after a data access (one adder per port)
    kw_nxt(0) <= kw_stepped(port_addr(0), kw_fl(1 downto 0));
    kw_nxt(1) <= kw_stepped(port_addr(1), kw_fl(3 downto 2));
    -- v2.1 frame latch (CTRL bit 6): the layers take a copy of their setup
    -- made at frame_start and in the clock after the bit is set, not the
    -- live one.  In those clocks they take the live setup, which is what the
    -- copy becomes, so line 0 and the line the bit is set on are not a
    -- frame behind.
    flat_copy : process (clk)
    begin
        if rising_edge(clk) then
            if HAS_FLAT then
                flat_d <= flat;
                if frame_start = '1' or (flat = '1' and flat_d = '0') then
                    f_set <= l_set;
                end if;
            end if;
        end if;
    end process;
    s_set <= f_set when HAS_FLAT and flat = '1' and flat_d = '1' and frame_start = '0' else l_set;

    lay_set(0) <= kw_set when kw_lay = '1' else s_set(0);
    lay_set(1) <= s_set(1);

    -- the layer 0 setup for the mode (VICE's kw_make_layer); bytes the mode
    -- does not use are 0
    kw_setup : process (kw_m1, kw_m2, kw_d018, kw_d021, kw_ccol, kw_crow)
        variable s : std_logic_vector(183 downto 0);
        procedure put(n : natural; v : std_logic_vector(7 downto 0)) is
        begin
            s(8 * n + 7 downto 8 * n) := v;
        end procedure;
    begin
        s := (others => '0');
        case kw_m1(7 downto 5) is
            when "000" =>                               -- 80x25 text, hires, opaque 0
                put(0, "1101000" & kw_d018);            -- bit 0: the sets swapped
                put(3, '0' & kw_m2(3 downto 0) & "000");    -- matrix: x 2 KB
                put(12, x"50");                         -- stride 80
                put(17, '0' & kw_m2(7 downto 4) & "000");   -- attributes: x 2 KB
                put(19, kw_ccol);
                put(20, kw_crow);
                put(21, x"78");                         -- cursor lines 0-7, blinking
                put(22, x"10");                         -- blink period 16 frames
            when "010" =>                               -- 320x200x16
                put(0, x"12");
                put(3, kw_m2(0) & "0000000");           -- base: x 32 KB
                put(12, x"A0");                         -- stride 160
            when "011" =>                               -- 640x200x4: hires 2-bit
                put(0, x"B0");
                put(3, kw_m2(0) & "0000000");
                put(12, x"A0");
                put(14, "00" & kw_m2(5 downto 4) & "0000");     -- the colour group
            when "100" =>                               -- 160x200x16: double width
                put(0, x"1A");
                put(3, kw_m2(1 downto 0) & "000000");   -- base: x 16 KB
                put(12, x"50");
            when others =>
                null;
        end case;
        put(6, '0' & kw_m1(2 downto 0) & "0000");       -- text: character set x 4 KB
        put(15, "0000" & kw_d021);                      -- text: background $D021
        kw_set <= s;
    end process;

    gen_kw : if HAS_KAWARI generate
        signal ov : byte_array(0 to 255);
    begin
        -- the overlay file's RAM: one write, one registered read a clock
        ov_mem : process (clk)
        begin
            if rising_edge(clk) then
                if ov_we = '1' then
                    ov(to_integer(ov_wa)) <= ov_wd;
                end if;
                ov_q <= ov(to_integer(ov_ra));
            end if;
        end process;

        -- the text cursor's cell: (cursor - matrix) mod 80 and / 80, or row
        -- $FF (none) from 2000 on; worked out again every 26 clocks or less
        kw_cursor : process (clk)
            variable cu : unsigned(15 downto 0);
        begin
            if rising_edge(clk) then
                if kc_go = '1' then
                    cu := kw_cur - shift_left(resize(unsigned(kw_m2(3 downto 0)), 16), 11);
                    if cu >= 2000 then kc_none <= '1'; else kc_none <= '0'; end if;
                    kc_rem <= cu(10 downto 0);
                    kc_row <= (others => '0');
                    kc_go  <= '0';
                elsif kc_rem >= 80 then
                    kc_rem <= kc_rem - 80;
                    kc_row <= kc_row + 1;
                else
                    kw_ccol <= '0' & std_logic_vector(kc_rem(6 downto 0));
                    if kc_none = '1' then
                        kw_crow <= x"FF";
                    else
                        kw_crow <= "000" & std_logic_vector(kc_row);
                    end if;
                    kc_go <= '1';
                end if;
            end if;
        end process;

        -- overlay $1F, the chip: from the lines in a frame (6569R3 312,
        -- 6567R8 263, 6567R56A 262)
        kw_model : process (clk)
        begin
            if rising_edge(clk) then
                if line_start = '1' then
                    kw_ry <= unsigned(raster_y);
                    if unsigned(raster_y) = 0 then
                        if kw_ry = 262 then
                            kw_chip <= "00";
                        elsif kw_ry = 261 then
                            kw_chip <= "10";
                        else
                            kw_chip <= "01";
                        end if;
                    end if;
                end if;
            end if;
        end process;
    end generate;

    -- the frontmost opaque source other than the VIC-II (the VIC-II's
    -- place in the order is settled per pixel in the video process)
    winner : process (q_idx, q_ok, sp_front, sp_behind, line_pos, line_ctrl)
        variable best : unsigned(2 downto 0);
        variable idx  : std_logic_vector(7 downto 0);
        variable ok   : std_logic;
    begin
        best := "111";
        idx  := x"00";
        ok   := '0';
        if q_ok(0) = '1' and line_pos(SP_L0) < best then
            best := line_pos(SP_L0); idx := q_idx(0); ok := '1';
        end if;
        if q_ok(1) = '1' and line_pos(SP_L1) < best then
            best := line_pos(SP_L1); idx := q_idx(1); ok := '1';
        end if;
        if HAS_SPR and line_ctrl(2) = '1' then
            if sp_front /= x"00" and line_pos(SP_SPR) < best then
                best := line_pos(SP_SPR); idx := sp_front; ok := '1';
            end if;
            if sp_behind /= x"00" and line_pos(SP_BEH) < best then
                best := line_pos(SP_BEH); idx := sp_behind; ok := '1';
            end if;
        end if;
        w_idx <= idx;
        w_ok  <= ok;
        if line_pos(SP_VIC) < best then
            w_vf <= '1';
        else
            w_vf <= '0';
        end if;
    end process;

    -- the sprite engine and what it hears of the register space
    x_done   <= pix_ce and in_wwin;
    sp_tw_a  <= sweep_ptr when sweeping = '1' else mem_waddr(11 downto 0);
    sp_tw_d  <= x"00" when sweeping = '1' else mem_wdata;
    sp_tw_we <= '1' when (regs_we = '1' or sweeping = '1') and sp_tw_a(11 downto 10) = "01" else '0';

    gen_spr : if HAS_SPR generate
        spr : entity work.vicx_sprites
            generic map (N_ENT => CAP_SPR, N_LINE => CAP_SPRLINE)
            port map (
                clk => clk, reset => reset,
                tw_we => sp_tw_we, tw_addr => sp_tw_a(9 downto 0), tw_data => sp_tw_d,
                frame_start => frame_start, line_start => line_start,
                raster_y => unsigned(raster_y), line_on => ctrl_eff(2),
                win_first => win_first, win_last => win_last, width => win_w,
                f_req => u_req(2), f_addr => u_addr(2), f_gnt => u_gnt(2),
                f_valid => u_valid(2), f_data => u_data, f_busy => u_busy(2),
                x => vx_x, x_done => x_done, q_front => sp_front, q_behind => sp_behind,
                p_req => sp_preq, p_addr => sp_paddr, p_data => sp_pdata, p_ack => sp_pack,
                coll_irq => sp_irq);
    end generate;
    gen_nospr : if not HAS_SPR generate
        u_req(2)  <= '0';
        u_addr(2) <= (others => '0');
        u_busy(2) <= '0';
    end generate;

    -- palette entries 16-255 for the display: follow every write to them
    -- in the register space, and the clear after reset. One process per
    -- colour, each with a single write enable and an unconditional read,
    -- so that GHDL's synthesis (for Yosys) infers them as RAM as Quartus
    -- does; split by a case, GHDL builds them from flip-flops.
    pal_wa <= sweep_ptr when sweeping = '1' else mem_waddr(11 downto 0);
    pal_wd <= x"00" when sweeping = '1' else mem_wdata;
    pal_we <= '1' when (regs_we = '1' or sweeping = '1')
                       and pal_wa(11 downto 10) = "00" else '0';

    pal_mem_r : process (clk)
    begin
        if rising_edge(clk) then
            if pal_we = '1' and pal_wa(1 downto 0) = "00" then
                pal_r(to_integer(pal_wa(9 downto 2))) <= pal_wd;
            end if;
            pal_q(23 downto 16) <= pal_r(to_integer(pal_ra));
        end if;
    end process;

    pal_mem_g : process (clk)
    begin
        if rising_edge(clk) then
            if pal_we = '1' and pal_wa(1 downto 0) = "01" then
                pal_g(to_integer(pal_wa(9 downto 2))) <= pal_wd;
            end if;
            pal_q(15 downto 8) <= pal_g(to_integer(pal_ra));
        end if;
    end process;

    pal_mem_b : process (clk)
    begin
        if rising_edge(clk) then
            if pal_we = '1' and pal_wa(1 downto 0) = "10" then
                pal_b(to_integer(pal_wa(9 downto 2))) <= pal_wd;
            end if;
            pal_q(7 downto 0) <= pal_b(to_integer(pal_ra));
        end if;
    end process;

    pal_ra <= unsigned(w_idx_r);

    -- the register space: one write with its data chosen first, and a read
    -- that always happens (at address 0 when past the space, then replaced
    -- by $FF), so that GHDL's synthesis infers RAM here too
    regs_mem : process (clk)
        variable wa : natural range 0 to 4095;
        variable wd : std_logic_vector(7 downto 0);
        variable ra : natural range 0 to 4095;
    begin
        if rising_edge(clk) then
            if sweeping = '1' then
                wa := to_integer(sweep_ptr);
                wd := x"00";
            else
                wa := to_integer(mem_waddr(11 downto 0));
                wd := mem_wdata;
            end if;
            if (regs_we = '1' or sweeping = '1') and wa < REGSPACE_SZ then
                regs(wa) <= wd;
            end if;
            ra := to_integer(mem_raddr(11 downto 0));
            if ra < REGSPACE_SZ then
                regs_hi <= '0';
            else
                ra := 0;
                regs_hi <= '1';
            end if;
            regs_rd <= regs(ra);
        end if;
    end process;

    regs_q <= x"FF" when regs_hi = '1' else regs_rd;

    -- palette entries 0-15 (see pal_pend): the RAM, and what each reader sees
    -- (Kawari: port A / B data in the overlay, the address's low byte)
    pl_cpa <= port_addr(0)(5 downto 0) when cpu_addr(7 downto 0) = x"4F" or
                                            (HAS_KAWARI and cpu_addr(7 downto 0) = x"3B") else
              port_addr(1)(5 downto 0) when cpu_addr(7 downto 0) = x"53" or not HAS_OFS or
                                            (HAS_KAWARI and cpu_addr(7 downto 0) = x"3E") else
              view_addr(port_addr, port_ofs, kw_unl, 2)(5 downto 0) when cpu_addr(7 downto 0) = x"5E" else
              view_addr(port_addr, port_ofs, kw_unl, 3)(5 downto 0);

    -- (one stock-palette mux for the CPU's port reads, VIC-X's and Kawari's)
    pl_stk <= stock_byte(stock_rgb, to_integer(pl_cpa));

    pl_lanes : for l in 0 to 3 generate
        signal lane : pl_mem_t;
    begin
        process (clk)
        begin
            if rising_edge(clk) then
                if pl_we(l) = '1' then
                    lane(to_integer(pl_wa)) <= pl_wd(l);
                end if;
            end if;
        end process;
        pl_q_lay(l) <= lane(to_integer(unsigned(b_idx(3 downto 0))));
        pl_q_vic(l) <= lane(to_integer(unsigned(vic_idx)));
        pl_q_cpu(l) <= lane(to_integer(pl_cpa(5 downto 2)));
        pl_q_dma(l) <= lane(to_integer(dm_s(5 downto 2)));
    end generate;

    pl_read : process (pl_q_lay, pl_q_vic, pl_q_cpu, pl_q_dma, pl_we, pl_wa, pl_wd,
                       pl_cp, pl_k, pl_wm, stock_rgb, b_idx, vic_idx, pl_cpa, dm_s)
        -- byte b (0-63), with q its lane's RAM output at b's entry: stored
        -- this clock, not copied yet, or in the RAM
        impure function pl_byte(b : natural; q : std_logic_vector(7 downto 0))
            return std_logic_vector is
            variable e : natural range 0 to 15;
            variable l : natural range 0 to 3;
        begin
            e := b / 4; l := b mod 4;
            if pl_we(l) = '1' and to_integer(pl_wa) = e then
                return pl_wd(l);
            elsif pl_cp = '1' and e >= to_integer(pl_k) and pl_wm(b) = '0' then
                return stock_byte(stock_rgb, b);
            else
                return q;
            end if;
        end function;
        variable li, vi, cb, db : natural range 0 to 63;
    begin
        li := 4 * to_integer(unsigned(b_idx(3 downto 0)));
        vi := 4 * to_integer(unsigned(vic_idx));
        cb := to_integer(pl_cpa);
        db := to_integer(dm_s(5 downto 0));
        pl_lay <= pl_byte(li, pl_q_lay(0)) & pl_byte(li + 1, pl_q_lay(1)) & pl_byte(li + 2, pl_q_lay(2));
        pl_vic <= pl_byte(vi, pl_q_vic(0)) & pl_byte(vi + 1, pl_q_vic(1)) & pl_byte(vi + 2, pl_q_vic(2));
        pl_cpu <= pl_byte(cb, pl_q_cpu(cb mod 4));
        pl_dma <= pl_byte(db, pl_q_dma(db mod 4));
    end process;

    -- the external VRAM write queue (see wq_mem_t)
    wq_ram : process (clk)
    begin
        if rising_edge(clk) then
            if wq_we = '1' then
                wq_mem(to_integer(wq_wa)) <= wq_wd;
            end if;
        end if;
    end process;
    wq_q <= wq_mem(to_integer(wq_rd));

    ---------------------------------------------------------------------------
    -- registers, unlock and ports

    -- v2 maths unit (X6).  A multiply goes through one registered 17x17
    -- signed multiplier (one DSP block), the operands sign-extended for a
    -- signed multiply and zero-extended for an unsigned one: operands in on
    -- the first clock, the product out on the second.  A divide is a restoring divider on magnitudes, one quotient
    -- bit a clock, then the signs.  Divide by zero: quotient $FFFF,
    -- remainder A, math_dz set.  Signed divide truncates toward zero and the
    -- remainder takes A's sign; $8000 / $FFFF gives $8000 remainder 0.
    maths : process (clk)
        variable rem_v  : unsigned(16 downto 0);
        variable q_v    : unsigned(15 downto 0);
        variable prod   : signed(33 downto 0);
    begin
        if rising_edge(clk) then
            if HAS_MATH then
                case mt_st is
                    when MT_IDLE =>
                        null;
                    when MT_MUL =>
                        prod := mt_ma * mt_mb;
                        math_r <= std_logic_vector(prod(31 downto 0));
                        math_busy <= '0';
                        mt_st <= MT_IDLE;
                    when MT_DIV =>
                        -- one step: shift in the next dividend bit, try to subtract
                        rem_v := mt_rem(15 downto 0) & mt_num(15);
                        q_v   := mt_num(14 downto 0) & '0';
                        if rem_v >= ('0' & mt_den) then
                            rem_v := rem_v - ('0' & mt_den);
                            q_v(0) := '1';
                        end if;
                        mt_rem <= rem_v;
                        mt_num <= q_v;                  -- the quotient shifts in behind the dividend
                        if mt_k = 15 then
                            mt_st <= MT_SIGN;
                        else
                            mt_k <= mt_k + 1;
                        end if;
                    when MT_SIGN =>
                        if mt_qneg = '1' then
                            math_r(15 downto 0) <= std_logic_vector(0 - mt_num);
                        else
                            math_r(15 downto 0) <= std_logic_vector(mt_num);
                        end if;
                        if mt_rneg = '1' then
                            math_r(31 downto 16) <= std_logic_vector(0 - mt_rem(15 downto 0));
                        else
                            math_r(31 downto 16) <= std_logic_vector(mt_rem(15 downto 0));
                        end if;
                        math_busy <= '0';
                        mt_st <= MT_IDLE;
                end case;

                if math_go = '1' then
                    math_busy <= '1';
                    mt_ma <= signed((math_op(0) and math_a(15)) & math_a);
                    mt_mb <= signed((math_op(0) and math_b(15)) & math_b);
                    if math_op(1) = '0' then
                        mt_st <= MT_MUL;
                    elsif math_b = x"0000" then
                        math_r    <= math_a & x"FFFF";
                        math_dz   <= '1';
                        math_busy <= '0';
                        mt_st     <= MT_IDLE;
                    else
                        math_dz <= '0';
                        -- magnitudes, and the result signs
                        if math_op(0) = '1' and math_a(15) = '1' then
                            mt_num <= unsigned(0 - signed(math_a));
                        else
                            mt_num <= unsigned(math_a);
                        end if;
                        if math_op(0) = '1' and math_b(15) = '1' then
                            mt_den <= unsigned(0 - signed(math_b));
                        else
                            mt_den <= unsigned(math_b);
                        end if;
                        mt_qneg <= math_op(0) and (math_a(15) xor math_b(15));
                        mt_rneg <= math_op(0) and math_a(15);
                        mt_rem  <= (others => '0');
                        mt_k    <= 0;
                        mt_st   <= MT_DIV;
                    end if;
                    if math_op(1) = '0' then
                        math_dz <= '0';
                    end if;
                end if;
            end if;
            if reset = '1' then
                mt_st     <= MT_IDLE;
                math_busy <= '0';
                math_dz   <= '0';
                math_r    <= (others => '0');
            end if;
        end if;
    end process;

    main : process (clk)
        -- (Kawari) an operation waits for the DMA engine, one deep, from the
        -- registers as they are now; op is the code written to $D03B
        procedure kq_load (op : std_logic_vector(7 downto 0)) is
        begin
            kq_v <= '1';
            kw_iw <= "00";
            case op is
                when x"01"  => kq_op <= "001";
                when x"02"  => kq_op <= "010";
                when x"04"  => kq_op <= "011";
                when x"08"  => kq_op <= "100";
                when x"10"  => kq_op <= "101";
                when others => kq_op <= "110";
            end case;
            if op(7 downto 2) = "000000" then
                kq_ovl <= kw_fl(5);
            else
                kq_ovl <= '0';
            end if;
            kq_a    <= port_addr(0)(15 downto 0);
            kq_b    <= port_addr(1)(15 downto 0);
            kq_len  <= port_ofs(1) & port_ofs(0);
            kq_fl   <= kw_ops(0);
            kq_bank <= vic_bank;
            kq_m    <= kw_m1(7 downto 5);
        end procedure;
        variable off     : natural range 0 to 255;
        variable p       : natural range 0 to 1;
        variable vq      : natural range 0 to 3;   -- block copy a port read uses
        variable a       : unsigned(17 downto 0);
        variable rgn     : region_t;
        variable pi      : natural range 0 to PAL_LO_SZ - 1;
        variable pend_v  : std_logic;
        variable pw_v    : boolean;                -- this clock's palette store
        variable kiw     : std_logic_vector(1 downto 0);  -- (Kawari) IDX A/B written this clock
        variable pw_a    : unsigned(5 downto 0);
        variable pw_d    : std_logic_vector(7 downto 0);
        variable pc_go   : boolean;                -- the stock copy starts
        variable v       : std_logic_vector(7 downto 0);
        variable bd      : blk_data_t;
        variable bv      : std_logic_vector(3 downto 0);
        variable ba      : blk_addr_t;
        variable stale_v : std_logic;
        variable wqc     : natural range 0 to 16;
        variable wqw     : unsigned(3 downto 0);
        variable bi      : natural range 0 to 7;
        variable bdv     : natural range 0 to 41;
        variable issued  : boolean;
        variable yi      : integer range -512 to 511;
        variable row     : unsigned(18 downto 0);
        variable nb      : natural range 0 to 320;
        variable bb      : std_logic_vector(63 downto 0);
        variable dmok    : boolean;                -- the engine finished the DMA's request
        variable dval    : std_logic_vector(7 downto 0);
        variable dput    : boolean;
        variable dsrcv   : boolean;                -- dval is a source byte
        variable dskip   : boolean;                -- masked: not stored
        variable pixop   : boolean;                -- PIXCOPY or PIXFILL (X5)
        variable pv, pdv, pb, pmk : std_logic_vector(7 downto 0);   -- a pixel's value, the
                                                   -- destination's, its byte, the value bits
        variable ta      : unsigned(24 downto 0);  -- remap table byte's SDRAM address
        variable sr, tr2 : unsigned(23 downto 0);  -- row starts
        variable prod    : signed(32 downto 0);
        variable ra, ri  : unsigned(15 downto 0);   -- row, source row
        variable yp      : unsigned(31 downto 0);
        variable sdst    : unsigned(24 downto 0);  -- SDRAM address of the destination
        variable ssrc    : unsigned(24 downto 0);
        variable dkind   : natural range 0 to 3;   -- 0 nothing, 1 SDRAM, 2 regs, 3 low palette
        variable skind   : natural range 0 to 3;
        variable lane    : natural range 0 to 1;
        variable wb      : std_logic_vector(15 downto 0);
        variable wbe     : std_logic_vector(1 downto 0);
        variable wbv     : std_logic_vector(7 downto 0);
        variable dn      : natural range 0 to 4;
        variable ra12    : unsigned(11 downto 0);
        variable nx      : std_logic_vector(7 downto 0);
        variable rbusy   : boolean;                -- the register-space write port is taken
        variable sn_v    : boolean;                -- this clock's register-space store
        variable sn_a    : unsigned(11 downto 0);
        variable sn_d    : std_logic_vector(7 downto 0);
        variable rqn     : natural range 0 to 2;
        variable k0, k1  : rqk_t;
        variable u0, u1  : natural range 0 to 2;
        variable needp   : boolean;
        -- v3 Kawari front-end
        variable kwd     : boolean;                -- a port data access, through Px_ODATA
        variable kf      : std_logic_vector(1 downto 0);   -- the port's function
        variable kla     : unsigned(7 downto 0);   -- an overlay byte
        variable kpb     : std_logic_vector(7 downto 0);
        variable kdep    : std_logic_vector(1 downto 0);   -- the blit's depth
        variable ksx, kdx : unsigned(15 downto 0);
        variable kdp     : unsigned(15 downto 0);

        -- a store to the register space (CPU port or DMA): what the display
        -- and the DMA engine keep copies of
        -- descriptor q's field at byte off
        procedure dsc_put(off : natural range 0 to 31; d : std_logic_vector(7 downto 0)) is
        begin
            case off is
                when 0  => dsc_op <= d;
                when 1  => dsc_sp <= d;
                when 2  => dsc_src(7 downto 0)   <= unsigned(d);
                when 3  => dsc_src(15 downto 8)  <= unsigned(d);
                when 4  => dsc_src(23 downto 16) <= unsigned(d);
                when 6  => dsc_dst(7 downto 0)   <= unsigned(d);
                when 7  => dsc_dst(15 downto 8)  <= unsigned(d);
                when 8  => dsc_dst(23 downto 16) <= unsigned(d);
                when 10 => dsc_w(7 downto 0)   <= unsigned(d);
                when 11 => dsc_w(15 downto 8)  <= unsigned(d);
                when 12 => dsc_h(7 downto 0)   <= unsigned(d);
                when 13 => dsc_h(15 downto 8)  <= unsigned(d);
                when 14 => dsc_ss(7 downto 0)  <= unsigned(d);
                when 15 => dsc_ss(15 downto 8) <= unsigned(d);
                when 16 => dsc_ds(7 downto 0)  <= unsigned(d);
                when 17 => dsc_ds(15 downto 8) <= unsigned(d);
                when 18 => dsc_fill <= d;
                when 19 => dsc_tr   <= d;
                when 21 => dsc_tbl(7 downto 0)   <= unsigned(d);
                when 22 => dsc_tbl(15 downto 8)  <= unsigned(d);
                when 23 => dsc_tbl(23 downto 16) <= unsigned(d);
                when 24 => dsc_xs(7 downto 0)  <= unsigned(d);
                when 25 => dsc_xs(15 downto 8) <= unsigned(d);
                when 26 => dsc_ys(7 downto 0)  <= unsigned(d);
                when 27 => dsc_ys(15 downto 8) <= unsigned(d);
                -- +28-+30 are per operation: the pixel blitter's fields, or
                -- the scaled copy's fractions (+28 Y, +29 X)
                when 28 => dsc_pm  <= d; dsc_yf <= unsigned(d);
                when 29 => dsc_spx <= d; dsc_xf <= unsigned(d);
                when 30 => dsc_dpx <= d;
                when others => null;
            end case;
        end procedure;

        procedure regs_snoop(ra : unsigned(11 downto 0); d : std_logic_vector(7 downto 0)) is
            variable q : natural range 0 to 3;
        begin
            if ra(11 downto 6) = "100000" then          -- layer setups
                q := to_integer(ra(5 downto 5));
                for b in 0 to 14 + 8 * boolean'pos(HAS_TEXT) loop
                    if to_integer(ra(4 downto 0)) = b then
                        l_set(q)(8 * b + 7 downto 8 * b) <= d;
                    end if;
                end loop;
            end if;
            if ra = x"840" then                          -- layer order
                s_order <= d;
            end if;
            case to_integer(ra) is                       -- wide window edges
                when 16#842# => s_wide(0) <= unsigned(d);
                when 16#843# => s_wide(1) <= unsigned(d);
                when 16#844# => s_wide(2) <= unsigned(d);
                when 16#845# => s_wide(3) <= unsigned(d);
                when others  => null;
            end case;
            case to_integer(ra) is                       -- the DMA list's address
                when 16#85C# => dm_lreg(7 downto 0)   <= unsigned(d);
                when 16#85D# => dm_lreg(15 downto 8)  <= unsigned(d);
                when 16#85E# => dm_lreg(23 downto 16) <= unsigned(d);
                when others  => null;
            end case;
        end procedure;

        -- where a DMA address in a space goes: kind and SDRAM address
        procedure dm_map(sp : std_logic_vector(1 downto 0); da : unsigned(23 downto 0);
                         kind : out natural; sa : out unsigned(24 downto 0)) is
        begin
            sa := (others => '0');
            kind := 0;
            case sp is
                when "00" =>                            -- C64 RAM
                    kind := 1;
                    sa := to_unsigned(C64_BASE, 25) + resize(da(15 downto 0), 25);
                when "01" =>                            -- VRAM and the register space
                    if da(17) = '0' then
                        if to_integer(da(16 downto 0)) < VRAM_SIZE then
                            kind := 1;
                            sa := to_unsigned(VRAM_BASE, 25) + resize(da(16 downto 0), 25);
                        end if;
                    elsif to_integer(da(16 downto 0)) < PAL_LO_SZ then
                        kind := 3;
                    elsif to_integer(da(16 downto 0)) < REGSPACE_SZ then
                        kind := 2;
                    end if;
                when "10" =>                            -- XRAM
                    if unsigned(xram_mb) /= 0 then
                        kind := 1;
                        sa := to_unsigned(XRAM_BASE, 25) + resize(da and xmask, 25);
                    end if;
                when others => null;
            end case;
        end procedure;

        -- source pixel x of the rows starting at sr and tr: dm_s, dm_t
        -- (expand: a source byte per 8 pixels; mirror: x goes to w - 1 - x)
        -- and where they go, dm_sk / dm_sa and dm_dk / dm_da (the byte
        -- step takes them ready-made)
        procedure dm_pos(sr, tr : unsigned(23 downto 0); x : unsigned(15 downto 0);
                         xp : unsigned(31 downto 0)) is   -- xp: X fraction + x * X step
            variable so, dof : unsigned(15 downto 0);
            variable sn, tn  : unsigned(23 downto 0);
            variable k       : natural range 0 to 3;
            variable sa      : unsigned(24 downto 0);
            variable dx      : unsigned(15 downto 0);
            variable ps, pd  : unsigned(16 downto 0);   -- pixel blitter: pixel in the row
            variable pso, pdo : unsigned(16 downto 0);  -- its byte
        begin
            if HAS_PIX and dm_px = '1' then
                -- pixel x of the row: source pixel +29 + x, destination
                -- +30 + x (mirror: + w - 1 - x); VRAM, wrapping at 128 KB
                if dm_mir = '1' then dx := dm_w - 1 - x; else dx := x; end if;
                ps := resize(x, 17) + resize(dm_sp0, 17);
                pd := resize(dx, 17) + resize(dm_dp0, 17);
                case dm_dep is
                    when "00"   => pso := shift_right(ps, 3); pdo := shift_right(pd, 3);
                    when "01"   => pso := shift_right(ps, 2); pdo := shift_right(pd, 2);
                    when "10"   => pso := shift_right(ps, 1); pdo := shift_right(pd, 1);
                    when others => pso := ps; pdo := pd;
                end case;
                dm_spi <= ps(2 downto 0);
                dm_dpi <= pd(2 downto 0);
                sn := sr + resize(pso, 24);
                tn := tr + resize(pdo, 24);
                sn(23 downto 17) := (others => '0');
                tn(23 downto 17) := (others => '0');
                dm_s <= sn;
                dm_t <= tn;
                dm_map("01", sn, k, sa);
                dm_sk <= k;
                dm_sa <= sa;
                dm_map("01", tn, k, sa);
                dm_dk <= k;
                dm_da <= sa;
                dm_x <= x;
                dm_xacc <= xp;
                return;
            end if;
            if dm_ex = '1' then
                so := shift_right(x, 3);
            elsif HAS_SCALED and dm_sc = '1' then
                so := xp(23 downto 8);              -- scaled: (X fraction + x * X step) >> 8
            else
                so := x;
            end if;
            if dm_mir = '1' then dof := dm_w - 1 - x; else dof := x; end if;
            sn := sr + resize(so, 24);
            tn := tr + resize(dof, 24);
            dm_s <= sn;
            dm_t <= tn;
            dm_map(dm_ss, sn, k, sa);
            dm_sk <= k;
            dm_sa <= sa;
            dm_map(dm_ds, tn, k, sa);
            dm_dk <= k;
            -- (Kawari) a copy into the overlay: only bytes landing in its
            -- palette part, $40-$7F of the low byte, as palette bytes 0-63
            if HAS_KAWARI and dm_ovl = '1' then
                if tn(7 downto 6) = "01" then dm_dk <= 3; else dm_dk <= 0; end if;
            end if;
            dm_da <= sa;
            dm_x <= x;
            dm_xacc <= xp;
        end procedure;

    begin
        if rising_edge(clk) then
            vram_we <= '0';
            regs_we <= '0';
            rd_kind <= RD_NONE;
            miss_r  <= '0';
            u_gnt   <= "000";
            u_valid <= "000";
            sp_pack <= '0';
            rbusy   := vic_cs = '1' and cpu_wr = '1';
            sn_v    := false;
            wq_we   <= '0';
            math_go <= '0';
            dmok    := false;
            ov_we   <= '0';
            kwd     := false;
            kf      := "00";

            bd := blk_data;
            bv := blk_valid;
            ba := blk_addr;
            stale_v := f_stale;
            wqc := wq_count;
            wqw := wq_wr;

            -- external VRAM engine: finish what is in hand first, so the CPU
            -- access below sees a block that arrives in this clock
            rqn := rq_n;
            k0 := rq_k0; k1 := rq_k1;
            u0 := rq_u0; u1 := rq_u1;
            if EXT_VRAM then
                -- the oldest read's data
                if vx_rvalid = '1' and rqn > 0 then
                    case k0 is
                        when K_DMA =>
                            dmok := true;
                        when K_LINE =>
                            u_valid(u0) <= '1';
                            u_data <= vx_rdata;
                        when K_PORT =>
                            if stale_v = '0' then
                                for q in 0 to NVIEW - 1 loop
                                    if region_of(view_addr(port_addr, port_ofs, kw_unl, q)) = REG_VRAM and
                                       view_addr(port_addr, port_ofs, kw_unl, q)(16 downto 3) = f_blk then
                                        bd(q) := vx_rdata;
                                        bv(q) := '1';
                                        ba(q) := f_blk;
                                    end if;
                                end loop;
                            end if;
                            pf_busy <= '0';
                    end case;
                    k0 := k1; u0 := u1;
                    rqn := rqn - 1;
                end if;
                case eng is
                    when E_WREQ =>
                        if vx_ack = '1' then
                            req_r <= '0';
                            wq_rd <= wq_rd + 1;
                            wqc := wqc - 1;
                            eng <= E_IDLE;
                        end if;
                    when E_DWREQ =>
                        if vx_ack = '1' then
                            req_r <= '0';
                            dmok := true;
                            eng <= E_IDLE;
                        end if;
                    when E_RREQ =>
                        -- taken: it joins the reads in flight
                        if vx_ack = '1' then
                            req_r <= '0';
                            if rqn = 0 then
                                k0 := cur_k; u0 := f_lu;
                            else
                                k1 := cur_k; u1 := f_lu;
                            end if;
                            rqn := rqn + 1;
                            eng <= E_IDLE;
                        end if;
                    when E_IDLE =>
                        null;
                end case;
            end if;

            -- block RAM VRAM: a layer's block, a byte at a time, on clocks the
            -- CPU leaves the read port free (see vram_ra)
            if not EXT_VRAM then
                if br_iss = '1' then
                    bb := br_buf;
                    bb(8 * to_integer(br_ib) + 7 downto 8 * to_integer(br_ib)) := vram_q;
                    br_buf <= bb;
                    if br_ib = "111" then
                        u_valid(br_u) <= '1';
                        u_data  <= bb;
                        br_busy <= '0';
                    end if;
                end if;
                br_iss <= '0';
                if br_busy = '1' then
                    if br_n < 8 and rd_kind /= RD_PORT then
                        br_iss <= '1';
                        br_ib  <= br_i;
                        br_i   <= br_i + 1;
                        br_n   <= br_n + 1;
                    end if;
                elsif line_start = '0' and u_req /= "000" and u_gnt = "000" then
                    -- layers first (taking turns), then the sprites
                    if u_req(0) = '1' and (u_req(1) = '0' or u_pref = '0') then
                        dn := 0;
                    elsif u_req(1) = '1' then
                        dn := 1;
                    else
                        dn := 2;
                    end if;
                    if dn < 2 then
                        u_pref <= not u_pref;
                    end if;
                    u_gnt(dn)  <= '1';
                    br_u       <= dn;
                    br_blk     <= u_addr(dn);
                    br_busy    <= '1';
                    br_n       <= 0;
                    br_i       <= (others => '0');
                end if;
            end if;

            -- register-space sweep
            if sweeping = '1' then
                if to_integer(sweep_ptr) = REGSPACE_SZ - 1 then
                    sweeping <= '0';
                end if;
                sweep_ptr <= sweep_ptr + 1;
                -- (Kawari) the overlay file too, as the sweep passes $100-$1FF:
                -- "VIC2" at 0-3, the rest 0
                if HAS_KAWARI and sweep_ptr(11 downto 8) = "0001" then
                    ov_we <= '1';
                    ov_wa <= sweep_ptr(7 downto 0);
                    case to_integer(sweep_ptr(7 downto 0)) is
                        when 0      => ov_wd <= x"56";
                        when 1      => ov_wd <= x"49";
                        when 2      => ov_wd <= x"43";
                        when 3      => ov_wd <= x"32";
                        when others => ov_wd <= x"00";
                    end case;
                end if;
            end if;

            -- frame and line events
            if frame_start = '1' then
                frame <= frame + 1;
                irq_stat(2) <= '1';
            end if;

            pend_v := pal_pend;
            pw_v   := false;
            kiw    := "00";
            pc_go  := false;

            -- (Kawari) what it hears of the VIC-II's registers: $D019/$D01A
            -- bit 4 while unlocked, $D018 bit 1 and $D021 at every mirror
            -- VIC-X leaves to the VIC-II
            if HAS_KAWARI and vic_cs = '1' and cpu_wr = '1' then
                if kw_unl = '1' and cpu_addr(7 downto 0) = x"19" and cpu_din(4) = '1' then
                    kw_irqf <= '0';
                end if;
                if kw_unl = '1' and cpu_addr(7 downto 0) = x"1A" then
                    kw_irqe <= cpu_din(4);
                end if;
                if claim_i = '0' and cpu_addr(5 downto 0) = "011000" then
                    kw_d018 <= cpu_din(1);
                end if;
                if claim_i = '0' and cpu_addr(5 downto 0) = "100001" then
                    kw_d021 <= cpu_din(3 downto 0);
                end if;
            end if;

            if vic_cs = '1' and cpu_wr = '1' then
                if cpu_addr(9 downto 8) /= "00" then
                    seq <= 0;                           -- a mirror: cancels a partial unlock
                else
                    off := to_integer(unsigned(cpu_addr(7 downto 0)));
                    if off = UNLOCK_REG then
                        if HAS_KAWARI and kw_unl = '1' then
                            null;                       -- refused while Kawari is unlocked
                        elsif cpu_din = x"00" then
                            unlocked <= '0';
                            seq <= 0;
                        elsif (seq = 0 and cpu_din = x"56") or
                              (seq = 1 and cpu_din = x"58") then
                            seq <= seq + 1;
                        elsif seq = 2 and cpu_din = x"21" then
                            unlocked <= '1';
                            seq <= 0;
                            if HAS_KAWARI and unlocked = '0' then
                                kw_act <= '0';          -- Kawari mode ends (VICE kw_end)
                                kw_m1  <= x"00";
                            end if;
                        elsif cpu_din = x"56" then
                            seq <= 1;                   -- a repeated $56 restarts
                        else
                            seq <= 0;
                        end if;
                    else
                        seq <= 0;
                        if HAS_KAWARI and kw_unl = '1' and in_kw(off) then
                            -- the Kawari front-end's registers
                            if off >= 16#3C# then p := 1; else p := 0; end if;
                            if p = 0 then kf := kw_fl(1 downto 0); else kf := kw_fl(3 downto 2); end if;
                            case off is
                                when 16#2F# to 16#32# =>
                                    kw_ops(off - 16#2F#) <= cpu_din;
                                when 16#33# =>
                                    -- 0 UMULT, 1 UDIV, 2 SMULT, 3 SDIV: X6 codes 0, 2, 1, 3
                                    if HAS_MATH and cpu_din(7 downto 2) = "000000" then
                                        math_a  <= kw_ops(0) & kw_ops(1);
                                        math_b  <= kw_ops(2) & kw_ops(3);
                                        math_go <= '1';
                                        math_op <= cpu_din(0) & cpu_din(1);
                                    end if;
                                when 16#35# | 16#36# =>         -- IDX A/B: the port offsets
                                    port_ofs(off - 16#35#) <= unsigned(cpu_din);
                                    kw_iw(off - 16#35#) <= '1';
                                    kiw(off - 16#35#) := '1';
                                when 16#37# => kw_m1 <= cpu_din;
                                when 16#38# => kw_m2 <= cpu_din;
                                when 16#39# | 16#3C# =>
                                    port_addr(p)(7 downto 0)   <= unsigned(cpu_din);
                                    port_addr(p)(17 downto 16) <= "00";
                                when 16#3A# | 16#3D# =>
                                    port_addr(p)(15 downto 8)  <= unsigned(cpu_din);
                                    port_addr(p)(17 downto 16) <= "00";
                                when 16#3B# | 16#3E# =>
                                    if off = 16#3B# and kw_fl(3 downto 0) = "1111" then
                                        -- both functions 3: an operation for the DMA engine
                                        case cpu_din is
                                            when x"20" =>       -- 32: keep the blit source
                                                kb_w  <= unsigned(kw_ops(0)(1 downto 0)) & unsigned(kw_ops(1));
                                                kb_h  <= unsigned(kw_ops(2)(1 downto 0)) & unsigned(kw_ops(3));
                                                kb_sp <= port_ofs(0) & port_ofs(1);
                                                kb_sx <= port_addr(0)(15 downto 0);
                                                kb_y  <= port_addr(1)(7 downto 0);
                                                kb_st <= port_addr(1)(15 downto 8);
                                            when x"01" | x"02" | x"04" | x"08" | x"10" | x"40" =>
                                                if cpu_din = x"40" and dm_busy = '1' and
                                                   kw_m1(7 downto 5) /= "010" and kw_m1(7 downto 5) /= "011" and
                                                   kw_m1(7 downto 5) /= "100" then
                                                    null;       -- a blit in no blit mode, while busy: dropped
                                                elsif HAS_DMA then
                                                    if kq_v = '1' then
                                                        -- one waits already: the CPU is held
                                                        -- (at its next read, so nothing it
                                                        -- writes changes) until that one goes
                                                        -- to the engine, then this one waits
                                                        kw_hold <= '1';
                                                        kh_op   <= cpu_din;
                                                    else
                                                        kq_load(cpu_din);  -- it waits for the engine
                                                    end if;
                                                else
                                                    -- no DMA engine: done at once
                                                    kw_irqf <= '1';
                                                    if cpu_din = x"40" then
                                                        port_addr(1)(15 downto 8) <= (others => '0');
                                                    else
                                                        port_ofs <= (others => (others => '0'));
                                                    end if;
                                                end if;
                                            when others =>
                                                null;
                                        end case;
                                    elsif kf = "11" and off = 16#3E# then
                                        null;                   -- port B in function 3: no write
                                    elsif kw_fl(5) = '1' then
                                        -- the overlay file, at the address's low byte
                                        kla := port_addr(p)(7 downto 0);
                                        if kla(7 downto 6) = "01" then
                                            -- palette entries 0-15: 6 bits scaled to 8; the
                                            -- spare byte as written
                                            if pend_v = '1' then
                                                pend_v := '0';
                                                pc_go  := true;
                                            end if;
                                            pw_v := true;
                                            pw_a := kla(5 downto 0);
                                            if kla(1 downto 0) = "11" then
                                                pw_d := cpu_din;
                                            else
                                                pw_d := cpu_din(5 downto 0) & cpu_din(5 downto 4);
                                            end if;
                                        elsif kla = x"1F" or kla = x"83" or kla = x"84" or kla = x"87" or
                                              kla = x"88" or kla(7 downto 4) = "1001" then
                                            null;               -- read-only
                                        elsif not (sweeping = '1' and sweep_ptr(11 downto 9) = "000") then
                                            ov_we <= '1';
                                            ov_wa <= kla;
                                            ov_wd <= cpu_din;
                                            if kla = x"85" then kw_cur(7 downto 0)  <= unsigned(cpu_din); end if;
                                            if kla = x"86" then kw_cur(15 downto 8) <= unsigned(cpu_din); end if;
                                        end if;
                                        port_addr(p) <= kw_nxt(p);
                                    else
                                        -- VRAM at address + IDX, as Px_ODATA does; then the step
                                        off := 16#5E# + 2 * p;
                                        kwd := true;
                                    end if;
                                when 16#3F# =>                  -- VIDEO_MEM_FLAGS
                                    if cpu_din(7) = '1' then
                                        kw_unl  <= '0';         -- relock
                                        kw_seq  <= "00";
                                        kw_irqe <= '0';
                                        kw_irqf <= '0';
                                    else
                                        kw_fl <= cpu_din(6 downto 5) & '0' & cpu_din(3 downto 0);
                                    end if;
                                when others =>
                                    null;                       -- $D034: SPI, nothing
                            end case;
                        elsif HAS_KAWARI and off = 16#3F# then
                            -- locked: the "VIC2" key, refused while VIC-X is unlocked
                            if unlocked = '1' then
                                kw_seq <= "00";
                            elsif (kw_seq = 0 and cpu_din = x"56") or (kw_seq = 1 and cpu_din = x"49") or
                                  (kw_seq = 2 and cpu_din = x"43") then
                                kw_seq <= kw_seq + 1;
                            elsif kw_seq = 3 and cpu_din = x"32" then
                                kw_unl <= '1';
                                kw_act <= '1';
                                kw_seq <= "00";
                            elsif cpu_din = x"56" then
                                kw_seq <= "01";
                            else
                                kw_seq <= "00";
                            end if;
                        end if;
                        if (unlocked = '1' or kwd) and in_regs(off) then
                            case off is
                                when 16#48# =>
                                    ctrl(4 downto 0) <= cpu_din(4 downto 0);
                                    if HAS_NOBADL then
                                        ctrl(5) <= cpu_din(5);
                                    end if;
                                    if HAS_FLAT then
                                        flat <= cpu_din(6);
                                    end if;
                                when 16#49# =>
                                    irq_en(2 downto 0) <= cpu_din(2 downto 0);
                                    if HAS_FAULT then
                                        irq_en(3) <= cpu_din(3);
                                    end if;
                                when 16#4A# => irq_stat <= irq_stat and not cpu_din(3 downto 0);
                                when 16#4C# | 16#4D# | 16#4E# | 16#50# | 16#51# | 16#52# =>
                                    if off < 16#50# then p := 0; else p := 1; end if;
                                    case off mod 4 is
                                        when 0 => port_addr(p)(7 downto 0)  <= unsigned(cpu_din);
                                        when 1 => port_addr(p)(15 downto 8) <= unsigned(cpu_din);
                                        when others =>
                                            port_addr(p)(17 downto 16) <= unsigned(cpu_din(1 downto 0));
                                            port_step(p) <= cpu_din(7 downto 3) & "000";
                                    end case;
                                when 16#4F# | 16#53# | 16#5E# | 16#60# =>
                                    -- Px_DATA, and (v3) Px_ODATA at address + offset
                                    if off = 16#4F# or off = 16#5E# then p := 0; else p := 1; end if;
                                    a := port_addr(p);
                                    if off >= 16#5E# then
                                        a := view_addr(port_addr, port_ofs, kw_unl, p + 2);
                                    end if;
                                    rgn := region_of(a);
                                    if off >= 16#5E# and not HAS_OFS then
                                        rgn := REG_UNMAPPED;    -- not in this build: reserved
                                    end if;
                                    case rgn is
                                        when REG_VRAM =>
                                            if EXT_VRAM then
                                                -- queue it, and update the copies
                                                if wqc < 16 then
                                                    wq_we <= '1';
                                                    wq_wa <= wqw;
                                                    if a(0) = '1' then
                                                        wq_wd <= "10" & cpu_din & cpu_din & std_logic_vector(a(16 downto 0));
                                                    else
                                                        wq_wd <= "01" & cpu_din & cpu_din & std_logic_vector(a(16 downto 0));
                                                    end if;
                                                    wqw := wqw + 1;
                                                    wqc := wqc + 1;
                                                end if;
                                                bi := to_integer(a(2 downto 0));
                                                for q in 0 to NVIEW - 1 loop
                                                    if has_blk(bv, ba, q, a) then
                                                        bd(q)(8 * bi + 7 downto 8 * bi) := cpu_din;
                                                    end if;
                                                end loop;
                                                if pf_busy = '1' and f_blk = a(16 downto 3) then
                                                    stale_v := '1';
                                                end if;
                                            else
                                                vram_we <= '1';
                                            end if;
                                        when REG_PALLO =>
                                            if pend_v = '1' then
                                                pend_v := '0';
                                                pc_go  := true;
                                            end if;
                                            pw_v := true;
                                            pw_a := a(5 downto 0);
                                            pw_d := cpu_din;
                                        when REG_REGS =>
                                            -- during the sweep, a write the sweep has not reached
                                            -- yet would be cleared again: drop it
                                            if sweeping = '0' or a(11 downto 0) < sweep_ptr then
                                                regs_we <= '1';
                                                sn_v := true; sn_a := a(11 downto 0); sn_d := cpu_din;
                                            end if;
                                        when others =>
                                            null;               -- unmapped: ignored
                                    end case;
                                    mem_waddr <= a;
                                    mem_wdata <= cpu_din;
                                    if off < 16#5E# then
                                        port_addr(p) <= stepped(a, port_step(p));
                                    elsif HAS_KAWARI and kwd then
                                        port_addr(p) <= kw_nxt(p);
                                    end if;
                                when 16#5D# | 16#5F# =>
                                    if HAS_OFS then
                                        if off = 16#5D# then p := 0; else p := 1; end if;
                                        port_ofs(p) <= unsigned(cpu_din);
                                    end if;
                                when 16#61# => if HAS_MATH then math_a(7 downto 0)  <= cpu_din; end if;
                                when 16#62# => if HAS_MATH then math_a(15 downto 8) <= cpu_din; end if;
                                when 16#63# => if HAS_MATH then math_b(7 downto 0)  <= cpu_din; end if;
                                when 16#64# => if HAS_MATH then math_b(15 downto 8) <= cpu_din; end if;
                                when 16#65# =>
                                    -- codes 4-255 are reserved: no effect
                                    if HAS_MATH and cpu_din(7 downto 2) = "000000" then
                                        math_go <= '1';
                                        math_op <= cpu_din(1 downto 0);
                                    end if;
                                when 16#54# | 16#57# => win(off - 16#54#) <= cpu_din;
                                when 16#55# | 16#58# => win(off - 16#54#) <= "00000" & cpu_din(2 downto 0);
                                when 16#56# | 16#59# => win(off - 16#54#) <= cpu_din(7) & "0000" & cpu_din(2 downto 0);
                                when 16#5A# =>
                                    -- DMA_CMD: start a chain, or with bit 2 a list
                                    -- in VRAM (where built), protected with bit 3;
                                    -- ignored while busy, which is a fault
                                    if HAS_DMA and dm_busy = '0' and cpu_din(2) = '0' then
                                        dm_busy <= '1';
                                        dm_list <= '0';
                                        dm_n    <= to_integer(unsigned(cpu_din(1 downto 0)));
                                        dm_ran  <= (others => '0');
                                        dm_irqp <= '0';
                                        dl_k    <= (others => '0');
                                        dl_v1   <= '0';
                                        dm_st   <= DM_DLOAD;
                                    elsif HAS_LIST and dm_busy = '0' then
                                        dm_busy <= '1';
                                        dm_list <= '1';
                                        dm_la   <= dm_lreg;
                                        dm_lc   <= (others => '0');
                                        dm_lk   <= (others => '0');
                                        dm_irqp <= '0';
                                        dm_cvalid <= '0';
                                        dm_st   <= DM_LFETCH;
                                        if HAS_FAULT then
                                            dm_prot <= cpu_din(3);
                                        end if;
                                    elsif HAS_FAULT and dm_busy = '1' then
                                        irq_stat(3) <= '1';
                                    end if;
                                when others => null;    -- read-only, reserved
                            end case;
                        end if;
                    end if;
                end if;
            end if;

            -- reads: decode now, data out two clocks later
            if vic_cs = '1' and cpu_rd = '1' and claim_i = '1' then
                off := to_integer(unsigned(cpu_addr(7 downto 0)));
                rd_kind <= RD_DIRECT;
                v := x"FF";
                kwd := false;
                if HAS_KAWARI and kw_unl = '1' then
                    -- the Kawari front-end's registers
                    if off >= 16#3C# then p := 1; else p := 0; end if;
                    if p = 0 then kf := kw_fl(1 downto 0); else kf := kw_fl(3 downto 2); end if;
                    case off is
                        when 16#2F# => v := math_r(31 downto 24);   -- the result, highest byte first
                        when 16#30# => v := math_r(23 downto 16);
                        when 16#31# => v := math_r(15 downto 8);
                        when 16#32# => v := math_r(7 downto 0);
                        when 16#33# => v := "0000000" & math_dz;
                        when 16#34# => v := x"20";                  -- SPI: flash and saves locked
                        when 16#35# | 16#36# => v := std_logic_vector(port_ofs(off - 16#35#));
                        when 16#37# => v := kw_m1;
                        when 16#38# => v := kw_m2;
                        when 16#39# | 16#3C# => v := std_logic_vector(port_addr(p)(7 downto 0));
                        when 16#3A# | 16#3D# => v := std_logic_vector(port_addr(p)(15 downto 8));
                        when 16#3B# | 16#3E# =>
                            if kw_fl(5) = '1' then
                                -- the overlay file, at the address's low byte
                                kla := port_addr(p)(7 downto 0);
                                rd_kind   <= RD_PORT;
                                rd_region <= REG_PALLO;     -- rd_pal, unless in the RAM
                                if kla(7 downto 6) = "01" then
                                    -- palette entries 0-15: 8 bits >> 2; the spare byte
                                    if pend_v = '1' then
                                        pend_v := '0';
                                        pc_go  := true;
                                        kpb := pl_stk;
                                    else
                                        kpb := pl_cpu;
                                    end if;
                                    if kla(1 downto 0) /= "11" then
                                        kpb := "00" & kpb(7 downto 2);
                                    end if;
                                    rd_pal <= kpb;
                                else
                                    case to_integer(kla) is
                                        when 16#1F# => rd_pal <= "000000" & kw_chip;
                                        when 16#83# => rd_pal <= x"01";     -- version 1.16
                                        when 16#84# => rd_pal <= x"10";
                                        when 16#87# => rd_pal <= x"8A";     -- CAP_LO
                                        when 16#88# => rd_pal <= x"00";
                                        when 16#90# => rd_pal <= x"56";     -- "VICX2": five letters,
                                        when 16#91# => rd_pal <= x"49";     -- so Kawari's tools see
                                        when 16#92# => rd_pal <= x"43";     -- an unknown board (four
                                        when 16#93# => rd_pal <= x"58";     -- would be rev 3T)
                                        when 16#94# => rd_pal <= x"32";
                                        when 16#95# to 16#9F# => rd_pal <= x"00";
                                        when others =>
                                            rd_region <= REG_OVL;
                                            ov_ra     <= kla;
                                    end case;
                                end if;
                                port_addr(p) <= kw_nxt(p);
                            else
                                -- VRAM at address + IDX, as Px_ODATA does; then the step
                                off := 16#5E# + 2 * p;
                                kwd := true;
                            end if;
                        when others =>                      -- VIDEO_MEM_FLAGS
                            v := '0' & kw_fl(6 downto 5) & '0' & kw_fl(3 downto 0);
                    end case;
                end if;
                if unlocked = '1' or kwd then
                case off is
                    when 16#40# => v := x"56";
                    when 16#41# => v := x"58";
                    when 16#42# => v := VERSION;
                    when 16#43# => v := std_logic_vector(to_unsigned(VRAM_SIZE / 8192, 8));
                    when 16#44# => v := xram_mb;
                    when 16#45# => v := std_logic_vector(to_unsigned(CAP_SPR, 8));
                    when 16#46# => v := std_logic_vector(to_unsigned(CAP_SPRLINE, 8));
                    when 16#47# => v := '1' & CAP_FEAT(6 downto 0);   -- bit 7: CAP_FEAT2 valid
                    when 16#48# => v := '0' & flat & ctrl;
                    when 16#49# => v := "0000" & irq_en;
                    when 16#4A# => v := "0000" & irq_stat;
                    when 16#4B# => v := std_logic_vector(frame);
                    when 16#4C# | 16#4D# | 16#4E# | 16#50# | 16#51# | 16#52# =>
                        if off < 16#50# then p := 0; else p := 1; end if;
                        case off mod 4 is
                            when 0 => v := std_logic_vector(port_addr(p)(7 downto 0));
                            when 1 => v := std_logic_vector(port_addr(p)(15 downto 8));
                            when others =>
                                v := port_step(p)(7 downto 3) & "0" &
                                     std_logic_vector(port_addr(p)(17 downto 16));
                        end case;
                    when 16#4F# | 16#53# | 16#5E# | 16#60# =>
                        -- Px_DATA, and (v3) Px_ODATA at address + offset
                        if off = 16#4F# or off = 16#5E# then p := 0; else p := 1; end if;
                        a := port_addr(p);
                        if off >= 16#5E# then
                            a := view_addr(port_addr, port_ofs, kw_unl, p + 2);
                        end if;
                        rgn := region_of(a);
                        if off >= 16#5E# and not HAS_OFS then
                            rgn := REG_UNMAPPED;        -- not in this build: reads $FF
                        end if;
                        if rgn = REG_PALLO and pend_v = '1' then
                            pend_v := '0';
                            pc_go  := true;
                            rd_pal <= pl_stk;     -- (pl_cpa is a's bits 5-0 here)
                        elsif pend_v = '1' then
                            rd_pal <= pl_stk;     -- (pl_cpa is a's bits 5-0 here)
                        else
                            rd_pal <= pl_cpu;
                        end if;
                        if rgn = REG_REGS and sweeping = '1' and a(11 downto 0) >= sweep_ptr then
                            rgn := REG_ZERO;            -- not swept yet: reads as cleared
                        end if;
                        rd_kind   <= RD_PORT;
                        rd_region <= rgn;
                        if off >= 16#5E# then
                            vq := p + 2;
                        else
                            vq := p;
                        end if;
                        if EXT_VRAM and rgn = REG_VRAM then
                            bi := to_integer(a(2 downto 0));
                            if has_blk(bv, ba, vq, a) then
                                rd_ext <= bd(vq)(8 * bi + 7 downto 8 * bi);
                            else
                                rd_ext <= x"FF";
                                miss_r <= '1';
                            end if;
                        end if;
                        mem_raddr <= a;
                        if off < 16#5E# then
                            port_addr(p) <= stepped(a, port_step(p));
                        elsif HAS_KAWARI and kwd then
                            port_addr(p) <= kw_nxt(p);
                        end if;
                    when 16#54# to 16#59# => v := win(off - 16#54#);
                    when 16#5A# => v := dm_busy & "0000000";   -- DMA_CMD: bit 7 busy
                    when 16#5B# => v := blit_caps;              -- CAP_BLIT
                    -- v2 and v3
                    when 16#5C# => v := FEAT2_CAPS;
                    when 16#5D# | 16#5F# =>
                        if HAS_OFS then
                            if off = 16#5D# then p := 0; else p := 1; end if;
                            v := std_logic_vector(port_ofs(p));
                        end if;
                    when 16#61# => if HAS_MATH then v := math_a(7 downto 0);  end if;
                    when 16#62# => if HAS_MATH then v := math_a(15 downto 8); end if;
                    when 16#63# => if HAS_MATH then v := math_b(7 downto 0);  end if;
                    when 16#64# => if HAS_MATH then v := math_b(15 downto 8); end if;
                    when 16#65# => if HAS_MATH then v := (math_busy or math_go) & "000000" & math_dz; end if;
                    when 16#66# => if HAS_MATH then v := math_r(7 downto 0);   end if;
                    when 16#67# => if HAS_MATH then v := math_r(15 downto 8);  end if;
                    when 16#68# => if HAS_MATH then v := math_r(23 downto 16); end if;
                    when 16#69# => if HAS_MATH then v := math_r(31 downto 24); end if;
                    when 16#6A# => v := x"00";          -- STATUS2: no bits defined yet
                    when others => v := x"FF";          -- reserved, and $D06F
                end case;
                end if;
                rd_val <= v;
            end if;

            -- DMA engine: one step per clock
            if HAS_DMA then
                dput := false;
                lut_we <= '0';
                dsrcv := false;
                dskip := false;
                dval := x"FF";
                -- (Kawari) a held start waits once the one before it has gone
                if HAS_KAWARI and kw_hold = '1' and kq_v = '0' then
                    kq_load(kh_op);
                    kw_hold <= '0';
                end if;
                case dm_st is
                    when DM_IDLE =>
                        -- (Kawari) the operation waiting, as a descriptor in
                        -- slot 4 (VICE's kw_dma), straight into the fields
                        if HAS_KAWARI and kq_v = '1' and dm_busy = '0' then
                            kq_v     <= '0';
                            dm_busy  <= '1';
                            dm_kw    <= '1';
                            dm_list  <= '0';
                            dm_n     <= 4;
                            dm_ran   <= (others => '0');
                            dm_irqp  <= '0';
                            if kq_op = "110" then dm_kblit <= '1'; else dm_kblit <= '0'; end if;
                            dm_ovl   <= kq_ovl;
                            dsc_op   <= x"00";                  -- copy
                            dsc_sp   <= x"05";                  -- VRAM to VRAM
                            dsc_src  <= resize(kq_b, 24);       -- port B's address
                            dsc_dst  <= resize(kq_a, 24);       -- to port A's
                            dsc_w    <= kq_len;                 -- IDX B:A
                            dsc_h    <= (others => '0');
                            dsc_ss   <= (others => '0');
                            dsc_ds   <= (others => '0');
                            dsc_fill <= std_logic_vector(kq_b(7 downto 0));
                            dsc_tr   <= (others => '0');
                            dsc_pm   <= (others => '0');
                            dsc_spx  <= (others => '0');
                            dsc_dpx  <= (others => '0');
                            dsc_yf   <= (others => '0');
                            dsc_xf   <= (others => '0');
                            case kq_op is
                                when "010" =>                   -- backwards
                                    dsc_sp <= x"85";
                                when "011" =>                   -- fill at port A's address
                                    dsc_op <= x"01";
                                    dsc_sp <= x"04";
                                when "100" =>                   -- C64 RAM (VIC bank) to VRAM
                                    dsc_sp  <= x"04";
                                    dsc_src <= resize(unsigned(kq_bank) & kq_b(13 downto 0), 24);
                                when "101" =>                   -- VRAM to C64 RAM (VIC bank)
                                    dsc_sp  <= x"01";
                                    dsc_dst <= resize(unsigned(kq_bank) & kq_a(13 downto 0), 24);
                                when "110" =>
                                    -- blit: PIXCOPY at the mode's depth, 4-bit for 010
                                    -- and 100, 2-bit for 011, else nothing
                                    if kq_m = "011" then kdep := "01"; else kdep := "10"; end if;
                                    ksx := kb_sx;
                                    kdx := kq_a;
                                    kdp := kq_len(7 downto 0) & kq_len(15 downto 8);   -- IDX A:B
                                    if kdep = "01" then
                                        ksx := shift_right(ksx, 2);
                                        kdx := shift_right(kdx, 2);
                                    else
                                        ksx := shift_right(ksx, 1);
                                        kdx := shift_right(kdx, 1);
                                    end if;
                                    dsc_op  <= x"07";
                                    dsc_sp  <= x"15";           -- VRAM to VRAM, 2D
                                    dsc_src <= resize(kb_sp + kb_y * kb_st + ksx, 24);
                                    dsc_dst <= resize(kdp + kq_b(7 downto 0) * kq_b(15 downto 8) + kdx, 24);
                                    dsc_w   <= resize(kb_w, 16);
                                    dsc_h   <= resize(kb_h, 16);
                                    dsc_ss  <= resize(kb_st, 16);
                                    dsc_ds  <= resize(kq_b(15 downto 8), 16);
                                    if kq_fl(3) = '1' then      -- transparency: copy, skip index
                                        dsc_pm <= "000100" & kdep;
                                        dsc_tr <= "0000" & kq_fl(7 downto 4);
                                    else
                                        dsc_pm <= "0000" & kq_fl(1 downto 0) & kdep;
                                    end if;
                                    if kdep = "01" then
                                        dsc_spx <= "000000" & std_logic_vector(kb_sx(1 downto 0));
                                        dsc_dpx <= "000000" & std_logic_vector(kq_a(1 downto 0));
                                    else
                                        dsc_spx <= "0000000" & kb_sx(0);
                                        dsc_dpx <= "0000000" & kq_a(0);
                                    end if;
                                    if kq_m /= "010" and kq_m /= "011" and kq_m /= "100" then
                                        dsc_w <= (others => '0');   -- no blit mode: nothing
                                    end if;
                                when others =>
                                    null;
                            end case;
                            dm_st <= DM_START;
                        end if;

                    when DM_START =>
                        pixop := HAS_PIX and (dsc_op = x"07" or dsc_op = x"08");
                        dn := dm_n;
                        dm_ran(dn) <= '1';
                        if dsc_sp(5) = '1' then
                            dm_irqp <= '1';
                        end if;
                        dm_op   <= dsc_op(2 downto 0);
                        -- the pixel blitter: its fields (+28-+30), the first
                        -- pixels masked to the depth
                        dm_c2valid <= '0';
                        if pixop then
                            dm_px <= '1';
                            dm_op <= "111";
                        else
                            dm_px <= '0';
                        end if;
                        if dsc_op = x"08" then dm_pf <= '1'; else dm_pf <= '0'; end if;
                        dm_dep   <= dsc_pm(1 downto 0);
                        dm_rop   <= dsc_pm(3 downto 2);
                        if dsc_op = x"07" then dm_pskip <= dsc_pm(4); else dm_pskip <= '0'; end if;
                        case dsc_pm(1 downto 0) is
                            when "00"   => dm_sp0 <= unsigned(dsc_spx(2 downto 0));
                                           dm_dp0 <= unsigned(dsc_dpx(2 downto 0));
                            when "01"   => dm_sp0 <= "0" & unsigned(dsc_spx(1 downto 0));
                                           dm_dp0 <= "0" & unsigned(dsc_dpx(1 downto 0));
                            when "10"   => dm_sp0 <= "00" & dsc_spx(0);
                                           dm_dp0 <= "00" & dsc_dpx(0);
                            when others => dm_sp0 <= "000";
                                           dm_dp0 <= "000";
                        end case;
                        if dsc_op = x"06" then dm_sc <= '1'; else dm_sc <= '0'; end if;
                        dm_xs   <= dsc_xs;
                        dm_ys   <= dsc_ys;
                        if HAS_FRAC then
                            dm_xf <= dsc_xf;
                            dm_yf <= dsc_yf;
                        else
                            dm_xf <= (others => '0');
                            dm_yf <= (others => '0');
                        end if;
                        dm_s0   <= dsc_src;
                        dm_t0   <= dsc_dst;
                        if dsc_op = x"03" or dsc_op = x"04" then
                            dm_ex <= '1';
                        else
                            dm_ex <= '0';
                        end if;
                        if HAS_DIR then
                            dm_mir <= dsc_sp(6);
                            dm_bwd <= dsc_sp(7);
                        else
                            dm_mir <= '0';
                            dm_bwd <= '0';
                        end if;
                        dm_ss   <= dsc_sp(1 downto 0);
                        dm_ds   <= dsc_sp(3 downto 2);
                        dm_fill <= dsc_fill;
                        dm_tr   <= dsc_tr;
                        dm_s    <= dsc_src;
                        dm_srow <= dsc_src;
                        dm_t    <= dsc_dst;
                        dm_trow <= dsc_dst;
                        dm_w    <= dsc_w;
                        dm_sst  <= dsc_ss;
                        dm_dst  <= dsc_ds;
                        dm_i    <= (others => '0');
                        dm_r    <= (others => '0');
                        if dsc_sp(4) = '1' then
                            dm_h <= dsc_h;
                        else
                            dm_h <= to_unsigned(1, 16);
                        end if;
                        dm_cvalid <= '0';
                        -- reserved operations and spaces, and empty transfers, do nothing
                        -- (and optional ones this build lacks: expand without
                        -- CAP_BLIT bit 0, the direction bits 6-7)
                        if (unsigned(dsc_op) > 6 and not pixop) or
                           -- the pixel blitter: VRAM only
                           (pixop and (dsc_sp(3 downto 2) /= "01" or
                                       (dsc_op = x"07" and dsc_sp(1 downto 0) /= "01"))) or
                           (dsc_op = x"06" and not HAS_SCALED) or
                           (unsigned(dsc_op) > 2 and unsigned(dsc_op) < 5 and not HAS_EXPAND) or
                           (dsc_op = x"05" and not HAS_REMAP) or
                           (dsc_sp(7 downto 6) /= "00" and not HAS_DIR) or dsc_sp(3 downto 2) = "11" or
                           (dsc_op /= x"01" and dsc_op /= x"08" and dsc_sp(1 downto 0) = "11") or
                           dsc_w = 0 or (dsc_sp(4) = '1' and dsc_h = 0) then
                            dm_st <= DM_NEXT;
                        else
                            if not pixop and (dsc_sp(3 downto 2) = "00" or
                               (dsc_op /= x"01" and dsc_sp(1 downto 0) = "00")) then
                                dm_c64 <= '1';
                            end if;
                            dm_tbl <= dsc_tbl;
                            dm_ti  <= (others => '0');
                            dm_st  <= DM_SEEK;
                        end if;

                    -- each row's start, from its number: row ra (backwards: from
                    -- the last); scaled: source row (Y fraction + ra * Y step)
                    -- >> 8; then the row's first byte (backwards: its last
                    -- pixel); the fractions are 0 without CAP_BLIT bit 6
                    when DM_SEEK =>
                        if dm_bwd = '1' then ra := dm_h - 1 - dm_r; else ra := dm_r; end if;
                        dm_ra <= ra;
                        dm_yp <= ra * dm_ys + dm_yf;
                        prod := signed('0' & ra) * signed(dm_dst);
                        dm_tprod <= unsigned(prod(23 downto 0));
                        dm_xw <= (dm_w - 1) * dm_xs + dm_xf;
                        dm_st <= DM_SEEK2;
                    when DM_SEEK2 =>
                        if HAS_SCALED and dm_sc = '1' then ri := dm_yp(23 downto 8); else ri := dm_ra; end if;
                        prod := signed('0' & ri) * signed(dm_sst);
                        dm_sprod <= unsigned(prod(23 downto 0));
                        dm_st <= DM_SEEK3;
                    when DM_SEEK3 =>
                        sr  := dm_s0 + dm_sprod;
                        tr2 := dm_t0 + dm_tprod;
                        dm_srow <= sr;
                        dm_trow <= tr2;
                        if dm_bwd = '1' then
                            dm_pos(sr, tr2, dm_w - 1, dm_xw);
                        else
                            dm_pos(sr, tr2, (others => '0'), resize(dm_xf, 32));
                        end if;
                        if HAS_REMAP and dm_op = "101" and dm_r = 0 then
                            dm_st <= DM_TLOAD;          -- the table, once
                        else
                            dm_st <= DM_BYTE;
                        end if;

                    -- a list entry: bytes 0-27 (0-29 with the fractions, 0-30
                    -- with the pixel blitter) from VRAM through the read cache
                    -- into descriptor 4, then run it; an operation of $FF ends
                    -- the list
                    when DM_LFETCH =>
                        if HAS_LIST then
                            ta := to_unsigned(VRAM_BASE, 25) +
                                  resize((dm_la + resize(dm_lk, 24)) mod VRAM_SIZE, 25);
                            if dm_cvalid = '1' and dm_ckey = ta(24 downto 3) then
                                if dm_lk = 0 and byte_of(dm_cdata, ta(2 downto 0)) = x"FF" then
                                    dm_busy <= '0';
                                    dm_list <= '0';
                                    if dm_irqp = '1' then
                                        irq_stat(1) <= '1';
                                    end if;
                                    dm_st <= DM_IDLE;
                                else
                                    dsc_put(to_integer(dm_lk), byte_of(dm_cdata, ta(2 downto 0)));
                                    if dm_lk = DSC_LAST and HAS_FAULT and dm_prot = '1' and
                                       dsc_sp(3 downto 2) /= "01" then
                                        -- a protected list may write space 1 only (the
                                        -- flags came with byte 1): it ends here, this
                                        -- entry not run
                                        dm_busy <= '0';
                                        dm_list <= '0';
                                        irq_stat(3) <= '1';
                                        if dm_irqp = '1' then
                                            irq_stat(1) <= '1';
                                        end if;
                                        dm_st <= DM_IDLE;
                                    elsif dm_lk = DSC_LAST then
                                        dm_n   <= 4;
                                        dm_ran <= (others => '0');
                                        dm_st  <= DM_START;
                                    else
                                        dm_lk <= dm_lk + 1;
                                    end if;
                                end if;
                            else
                                dmr_addr <= ta(24 downto 3) & "000";
                                dmr_we   <= '0';
                                dmr_req  <= '1';
                                dm_ckey  <= ta(24 downto 3);
                                dm_st    <= DM_LWAIT;
                            end if;
                        end if;
                    when DM_LWAIT =>
                        if dmok then
                            dm_cdata  <= vx_rdata;
                            dm_cvalid <= '1';
                            dm_st     <= DM_LFETCH;
                        end if;

                    when DM_BYTE =>
                        if dm_i = dm_w then
                            -- end of a row
                            if dm_r + 1 >= dm_h then
                                if dm_wbe /= "00" then
                                    dm_ret <= DM_NEXT;
                                    dm_st  <= DM_FLUSH;
                                else
                                    dm_st  <= DM_NEXT;
                                end if;
                            else
                                dm_r    <= dm_r + 1;
                                dm_i    <= (others => '0');
                                dm_st   <= DM_SEEK;         -- the next row's start
                            end if;
                        else
                            dkind := dm_dk; sdst := dm_da;
                            skind := dm_sk; ssrc := dm_sa;
                            if dm_wbe /= "00" and
                               (dkind /= 1 or dm_wa(24 downto 1) /= sdst(24 downto 1)) then
                                -- the buffered word first
                                dm_ret <= DM_BYTE;
                                dm_st  <= DM_FLUSH;
                            elsif HAS_PIX and dm_px = '1' then
                                -- the pixel blitter: the source byte (PIXCOPY) in
                                -- the read cache, the destination byte in the
                                -- second; a read waits for the buffered word
                                if dkind /= 1 then
                                    dput  := true;          -- outside this build's VRAM
                                    dskip := true;
                                elsif dm_pf = '0' and skind = 1 and
                                      not (dm_cvalid = '1' and dm_ckey = ssrc(24 downto 3)) then
                                    if dm_wbe /= "00" then
                                        dm_ret <= DM_BYTE;
                                        dm_st  <= DM_FLUSH;
                                    else
                                        dmr_addr <= ssrc(24 downto 3) & "000";
                                        dmr_we   <= '0';
                                        dmr_req  <= '1';
                                        dm_ckey  <= ssrc(24 downto 3);
                                        dm_st    <= DM_RWAIT;
                                    end if;
                                elsif not (dm_c2valid = '1' and dm_c2key = sdst(24 downto 3)) then
                                    if dm_wbe /= "00" then
                                        dm_ret <= DM_BYTE;
                                        dm_st  <= DM_FLUSH;
                                    else
                                        dmr_addr <= sdst(24 downto 3) & "000";
                                        dmr_we   <= '0';
                                        dmr_req  <= '1';
                                        dm_c2key <= sdst(24 downto 3);
                                        dm_st    <= DM_RWAIT2;
                                    end if;
                                else
                                    pmk := pix_mask(dm_dep);
                                    if dm_pf = '1' then
                                        pv := dm_fill and pmk;
                                    elsif skind = 1 then
                                        pv := pix_get(byte_of(dm_cdata, ssrc(2 downto 0)), dm_dep, dm_spi);
                                    else
                                        pv := pmk;          -- unmapped source reads $FF
                                    end if;
                                    pb := byte_of(dm_c2data, sdst(2 downto 0));
                                    pdv := pix_get(pb, dm_dep, dm_dpi);
                                    if dm_pskip = '1' and pv = (dm_tr and pmk) then
                                        dskip := true;
                                    end if;
                                    case dm_rop is
                                        when "01"   => pv := pv or pdv;
                                        when "10"   => pv := pv and pdv;
                                        when "11"   => pv := pv xor pdv;
                                        when others => null;
                                    end case;
                                    dval := pix_put(pb, dm_dep, dm_dpi, pv);
                                    dput := true;
                                end if;
                            elsif dm_op = "001" then
                                dval := dm_fill;
                                dput := true;
                            else
                                case skind is
                                    when 1 =>
                                        if dm_cvalid = '1' and dm_ckey = ssrc(24 downto 3) then
                                            dval  := byte_of(dm_cdata, ssrc(2 downto 0));
                                            dput  := true;
                                            dsrcv := true;
                                        elsif dm_wbe /= "00" then
                                            dm_ret <= DM_BYTE;
                                            dm_st  <= DM_FLUSH;
                                        else
                                            dmr_addr <= ssrc(24 downto 3) & "000";
                                            dmr_we   <= '0';
                                            dmr_req  <= '1';
                                            dm_ckey  <= ssrc(24 downto 3);
                                            dm_st    <= DM_RWAIT;
                                        end if;
                                    when 2 =>
                                        dm_st <= DM_RRD;
                                    when 3 =>
                                        -- not in a clock the CPU accesses VIC-X (it
                                        -- may store to the palette, or start the
                                        -- copy): the byte a clock later instead
                                        -- read here, used next clock (DM_PR1)
                                        if vic_cs = '1' and (cpu_wr = '1' or cpu_rd = '1') then
                                            null;
                                        else
                                            if pal_pend = '1' then
                                                dm_pv <= stock_byte(stock_rgb, to_integer(dm_s(5 downto 0)));
                                            else
                                                dm_pv <= pl_dma;
                                            end if;
                                            dm_st <= DM_PR1;
                                        end if;
                                    when others =>
                                        dval  := x"FF";     -- unmapped, or no XRAM
                                        dput  := true;
                                        dsrcv := true;
                                end case;
                            end if;
                        end if;

                    when DM_RWAIT =>
                        if dmok then
                            dm_cdata  <= vx_rdata;
                            dm_cvalid <= '1';
                            dm_st     <= DM_BYTE;
                        end if;
                    when DM_RWAIT2 =>               -- the pixel blitter's destination block
                        if dmok then
                            dm_c2data  <= vx_rdata;
                            dm_c2valid <= '1';
                            dm_st      <= DM_BYTE;
                        end if;

                    when DM_RRD =>
                        -- the register space's read port, in a clock the CPU leaves it
                        if not (vic_cs = '1' and cpu_rd = '1') then
                            mem_raddr <= "10" & dm_s(15 downto 0);
                            dm_st <= DM_RR1;
                        end if;
                    when DM_PR1 =>
                        dkind := dm_dk; sdst := dm_da;
                        dval  := dm_pv;
                        dput  := true;
                        dsrcv := true;
                    when DM_RR1 =>
                        dm_st <= DM_RR2;
                    when DM_RR2 =>
                        dkind := dm_dk; sdst := dm_da;
                        dval  := regs_q;
                        dput  := true;
                        dsrcv := true;
                    when DM_PUT =>
                        dkind := dm_dk; sdst := dm_da;
                        dval := dm_val;
                        dput := true;

                    -- remap: the table, a byte a clock through the read cache
                    when DM_TLOAD =>
                        if dm_ti(8) = '1' then
                            dm_st <= DM_BYTE;
                        else
                            ta := to_unsigned(VRAM_BASE, 25) +
                                  resize((dm_tbl + resize(dm_ti, 24)) mod VRAM_SIZE, 25);
                            if dm_cvalid = '1' and dm_ckey = ta(24 downto 3) then
                                lut_we <= '1';
                                lut_wa <= dm_ti(7 downto 0);
                                lut_wd <= byte_of(dm_cdata, ta(2 downto 0));
                                dm_ti  <= dm_ti + 1;
                            else
                                dmr_addr <= ta(24 downto 3) & "000";
                                dmr_we   <= '0';
                                dmr_req  <= '1';
                                dm_ckey  <= ta(24 downto 3);
                                dm_st    <= DM_TWAIT;
                            end if;
                        end if;
                    when DM_TWAIT =>
                        if dmok then
                            dm_cdata  <= vx_rdata;
                            dm_cvalid <= '1';
                            dm_st     <= DM_TLOAD;
                        end if;
                    -- remap: the looked-up byte, a clock after its address
                    when DM_LUT1 =>
                        dm_st <= DM_LUT2;
                    when DM_LUT2 =>
                        dkind := dm_dk; sdst := dm_da;
                        dval := lut_q;
                        dput := true;

                    when DM_FLUSH =>
                        if dm_wvram = '1' then
                            -- VRAM: into the port write queue, updating the copies
                            -- (not while a layer or the sprites fetch: queued
                            -- writes go before their reads)
                            -- (and not in a clock the CPU writes: the queue
                            -- takes one entry a clock)
                            -- (and only up to WQ_DMA entries: the rest are the
                            -- CPU's, whose port writes cannot wait and are lost
                            -- when the queue is full; a fill would keep it so)
                            -- (and not while a port waits for its block: its
                            -- fetch goes only with the queue empty, which a
                            -- fill would never let it be)
                            if wqc < WQ_DMA and u_busy = "000" and port_rdy_r = "11" and
                               not (vic_cs = '1' and cpu_wr = '1') then
                                wq_we <= '1';
                                wq_wa <= wqw;
                                wq_wd <= dm_wbe & dm_wd & std_logic_vector(dm_wa(16 downto 1)) & '0';
                                wqw := wqw + 1;
                                wqc := wqc + 1;
                                a := resize(dm_wa(16 downto 0) - to_unsigned(VRAM_BASE mod 131072, 17), 18);
                                for ln in 0 to 1 loop
                                    if dm_wbe(ln) = '1' then
                                        bi := to_integer(a(2 downto 1) & to_unsigned(ln, 1));
                                        for q in 0 to NVIEW - 1 loop
                                            if has_blk(bv, ba, q, a) then
                                                bd(q)(8 * bi + 7 downto 8 * bi) := dm_wd(8 * ln + 7 downto 8 * ln);
                                            end if;
                                        end loop;
                                    end if;
                                end loop;
                                if pf_busy = '1' and f_blk = a(16 downto 3) then
                                    stale_v := '1';
                                end if;
                                dm_wbe <= "00";
                                dm_st  <= dm_ret;
                            end if;
                        else
                            dmr_addr <= dm_wa;
                            dmr_we   <= '1';
                            dmr_req  <= '1';
                            dm_st    <= DM_WWAIT;
                        end if;
                    when DM_WWAIT =>
                        if dmok then
                            dm_wbe <= "00";
                            dm_st  <= dm_ret;
                        end if;

                    when DM_NEXT =>
                        dm_c64 <= '0';
                        dn := dm_n;
                        if HAS_KAWARI and dm_kw = '1' then
                            -- a Kawari operation ends: $D019 bit 4; unless another
                            -- waits, IDX A/B read 0 (a blit: port B's high byte)
                            dm_busy <= '0';
                            dm_kw   <= '0';
                            dm_ovl  <= '0';
                            kw_irqf <= '1';
                            if kq_v = '0' then
                                -- (not a byte the CPU has written since the
                                -- operation started: the 80-column driver
                                -- sets the next fill's length before a
                                -- Kawari would have finished this one)
                                if dm_kblit = '1' then
                                    port_addr(1)(15 downto 8) <= (others => '0');
                                else
                                    for i in 0 to 1 loop
                                        if kw_iw(i) = '0' and kiw(i) = '0' then
                                            port_ofs(i) <= (others => '0');
                                        end if;
                                    end loop;
                                end if;
                            end if;
                            dm_st <= DM_IDLE;
                        elsif HAS_LIST and dm_list = '1' then
                            -- the next entry, unless 4096 have run
                            dm_la <= dm_la + 32;
                            dm_lc <= dm_lc + 1;
                            dm_lk <= (others => '0');
                            if dm_lc = 4095 then
                                dm_busy <= '0';
                                dm_list <= '0';
                                if dm_irqp = '1' then
                                    irq_stat(1) <= '1';
                                end if;
                                if HAS_FAULT then
                                    irq_stat(3) <= '1';     -- no entry ended the list
                                end if;
                                dm_st <= DM_IDLE;
                            else
                                dm_st <= DM_LFETCH;
                            end if;
                        else
                            dm_st <= DM_NRD;
                        end if;

                    -- the finished descriptor's next field (+20), as it is now
                    when DM_NRD =>
                        if not (vic_cs = '1' and cpu_rd = '1') then
                            ra12 := "10001" & to_unsigned(dm_n mod 4, 2) & "10100";
                            mem_raddr <= "10" & "0000" & ra12;
                            if sweeping = '1' and ra12 >= sweep_ptr then
                                dl_z1 <= '1';
                            else
                                dl_z1 <= '0';
                            end if;
                            dm_st <= DM_NR1;
                        end if;
                    when DM_NR1 =>
                        dm_st <= DM_NR2;
                    when DM_NR2 =>
                        if dl_z1 = '1' then nx := x"00"; else nx := regs_q; end if;
                        if unsigned(nx) < 4 and
                           dm_ran(to_integer(unsigned(nx(1 downto 0)))) = '0' then
                            dm_n  <= to_integer(unsigned(nx(1 downto 0)));
                            dl_k  <= (others => '0');
                            dl_v1 <= '0';
                            dm_st <= DM_DLOAD;
                        else
                            dm_busy <= '0';
                            if dm_irqp = '1' then
                                irq_stat(1) <= '1';
                            end if;
                            dm_st <= DM_IDLE;
                        end if;

                    -- descriptor dm_n's bytes 0-27 (0-29 with the fractions,
                    -- 0-30 with the pixel blitter) from the register space:
                    -- a read each clock the CPU leaves the port, its byte
                    -- taken two clocks later
                    when DM_DLOAD =>
                        if dl_v2 = '1' then
                            if dl_z2 = '1' then
                                dsc_put(to_integer(dl_o2), x"00");
                            else
                                dsc_put(to_integer(dl_o2), regs_q);
                            end if;
                        end if;
                        dl_v2 <= dl_v1;
                        dl_o2 <= dl_o1;
                        dl_z2 <= dl_z1;
                        dl_v1 <= '0';
                        if dl_k <= DSC_LAST then
                            if not (vic_cs = '1' and cpu_rd = '1') then
                                ra12 := "10001" & to_unsigned(dm_n mod 4, 2) & dl_k;
                                mem_raddr <= "10" & "0000" & ra12;
                                dl_v1 <= '1';
                                dl_o1 <= dl_k;
                                if sweeping = '1' and ra12 >= sweep_ptr then
                                    dl_z1 <= '1';
                                else
                                    dl_z1 <= '0';
                                end if;
                                dl_k <= dl_k + 1;
                            end if;
                        elsif dl_v1 = '0' and dl_v2 = '0' then
                            dm_st <= DM_START;
                        end if;
                end case;

                -- expand: the source byte's bit for this pixel (most
                -- significant first) picks the fill or the transparent value
                if HAS_EXPAND and dput and dsrcv and dm_ex = '1' then
                    if dval(7 - to_integer(dm_x(2 downto 0))) = '1' then
                        dval := dm_fill;
                    else
                        dval := dm_tr;
                        if dm_op = "100" then
                            dskip := true;          -- masked expand: 0 leaves it
                        end if;
                    end if;
                end if;
                if (dm_op = "010" or ((dm_op = "101" or dm_op = "110") and dsrcv)) and dval = dm_tr then
                    dskip := true;                  -- masked copy, remap, scaled copy
                end if;
                -- remap: look the source byte up first (DM_LUT1, DM_LUT2)
                if HAS_REMAP and dput and dsrcv and dm_op = "101" and not dskip then
                    lut_ra <= unsigned(dval);
                    dput   := false;
                    dm_st  <= DM_LUT1;
                end if;

                -- a register-space store waits for a clock without a CPU write
                if dput and not dskip and
                   ((dkind = 2 and vic_cs = '1' and cpu_wr = '1') or
                    (dkind = 3 and ((vic_cs = '1' and cpu_wr = '1') or pl_cp = '1'))) then
                    dput   := false;
                    dm_val <= dval;
                    dm_st  <= DM_PUT;
                end if;

                -- a byte to store
                if dput then
                    if not dskip then
                        case dkind is
                            when 1 =>
                                lane := to_integer(sdst(0 downto 0));
                                wb  := dm_wd;
                                wbe := dm_wbe;
                                wb(8 * lane + 7 downto 8 * lane) := dval;
                                wbe(lane) := '1';
                                dm_wd  <= wb;
                                dm_wbe <= wbe;
                                dm_wa  <= sdst;
                                if dm_ds = "01" then
                                    dm_wvram <= '1';
                                else
                                    dm_wvram <= '0';
                                end if;
                                -- the read cache sees the DMA's own writes
                                if dm_cvalid = '1' and dm_ckey = sdst(24 downto 3) then
                                    bb := dm_cdata;
                                    bb(8 * to_integer(sdst(2 downto 0)) + 7 downto 8 * to_integer(sdst(2 downto 0))) := dval;
                                    dm_cdata <= bb;
                                end if;
                                -- and the pixel blitter's destination cache
                                if HAS_PIX and dm_c2valid = '1' and dm_c2key = sdst(24 downto 3) then
                                    bb := dm_c2data;
                                    bb(8 * to_integer(sdst(2 downto 0)) + 7 downto 8 * to_integer(sdst(2 downto 0))) := dval;
                                    dm_c2data <= bb;
                                end if;
                            when 2 =>
                                -- one register-space store per clock the CPU leaves free
                                rbusy     := true;
                                regs_we   <= '1';
                                mem_waddr <= "10" & dm_t(15 downto 0);
                                mem_wdata <= dval;
                                sn_v := true; sn_a := dm_t(11 downto 0); sn_d := dval;
                            when 3 =>
                                if pend_v = '1' then
                                    pend_v := '0';
                                    pc_go  := true;
                                end if;
                                pw_v := true;
                                pw_a := dm_t(5 downto 0);
                                pw_d := dval;
                                if HAS_KAWARI and dm_ovl = '1' and dm_t(1 downto 0) /= "11" then
                                    pw_d := dval(5 downto 0) & dval(5 downto 4);    -- 6 bits to 8
                                end if;
                            when others =>
                                null;
                        end case;
                    end if;
                    dm_i  <= dm_i + 1;
                    if dm_bwd = '1' then
                        dm_pos(dm_srow, dm_trow, dm_x - 1, dm_xacc - resize(dm_xs, 32));
                    else
                        dm_pos(dm_srow, dm_trow, dm_x + 1, dm_xacc + resize(dm_xs, 32));
                    end if;
                    dm_st <= DM_BYTE;
                end if;
            end if;

            pal_pend <= pend_v;
            pl_we    <= "0000";
            if pw_v then
                pl_wa <= pw_a(5 downto 2);
                pl_we(to_integer(pw_a(1 downto 0))) <= '1';
                pl_wd <= (others => pw_d);
            elsif pl_cp = '1' then
                pl_wa <= pl_k;
                for l in 0 to 3 loop
                    pl_we(l) <= not pl_wm(4 * to_integer(pl_k) + l);
                    pl_wd(l) <= stock_byte(stock_rgb, 4 * to_integer(pl_k) + l);
                end loop;
                pl_k <= pl_k + 1;
                if pl_k = 15 then
                    pl_cp <= '0';
                end if;
            end if;
            if pc_go then
                pl_cp <= '1';
                pl_k  <= (others => '0');
                pl_wm <= (others => '0');
                if pw_v then
                    pl_wm(to_integer(pw_a)) <= '1';
                end if;
            elsif pw_v and pl_cp = '1' then
                pl_wm(to_integer(pw_a)) <= '1';
            end if;

            -- start of a raster line: latch CTRL and the layer order (the
            -- layers take their own setups)
            -- (with the Kawari front-end's overrides: ctrl_eff, ord_eff, and no
            -- wide window in Kawari mode)
            if line_start = '1' then
                line_ctrl <= ctrl_eff;
                line_hide <= kw_lay;
                line_pos  <= order_pos(ord_eff);
                l_left    <= c_left;
                l_right   <= c_right;
                line_in   <= in_win;
            end if;
            if frame_start = '1' then
                if s_wide(2) > 35 then f_top <= to_unsigned(35, 6); else f_top <= s_wide(2)(5 downto 0); end if;
                if s_wide(3) > 37 then f_bot <= to_unsigned(37, 6); else f_bot <= s_wide(3)(5 downto 0); end if;
                if HAS_KAWARI and kw_act = '1' then
                    f_top <= (others => '0');
                    f_bot <= (others => '0');
                end if;
            end if;

            -- the sprite engine's results into the register space, in clocks
            -- the CPU and the DMA leave the write port free
            if HAS_SPR then
                if sp_preq = '1' and sp_pack = '0' and not rbusy then
                    regs_we   <= '1';
                    mem_waddr <= "10" & "0000" & sp_paddr;
                    mem_wdata <= sp_pdata;
                    sn_v := true; sn_a := sp_paddr; sn_d := sp_pdata;
                    sp_pack   <= '1';
                end if;
                if sp_irq = '1' then
                    irq_stat(0) <= '1';
                end if;
            end if;

            -- what the display and the DMA keep from the register space:
            -- one store a clock at most (the CPU's, the DMA's or the
            -- sprites', which take turns), so one decoder serves all three
            -- (a clock after the store: keeps the decoder off the stores' paths)
            if snq_v = '1' then
                regs_snoop(snq_a, snq_d);
            end if;
            snq_v <= '0';
            if sn_v then
                snq_v <= '1';
                snq_a <= sn_a;
                snq_d <= sn_d;
            end if;

            -- external VRAM engine: start the next request.  Queued writes
            -- go first, so a fetch always sees every write queued before it.
            -- Writes, port fetches and DMA reads wait until no read is in
            -- flight; layer and sprite reads may follow one another (two in
            -- flight), unless a write or a port fetch is waiting.
            needp := false;
            -- (a port's bit covers both its copies: the one at its address
            -- and, with offsets, the one at address + offset)
            port_rdy_r <= "11";
            for q in 0 to NVIEW - 1 loop
                if region_of(view_addr(port_addr, port_ofs, kw_unl, q)) = REG_VRAM and
                   not has_blk(bv, ba, q, view_addr(port_addr, port_ofs, kw_unl, q)) then
                    needp := true;
                    if EXT_VRAM and (unlocked = '1' or (HAS_KAWARI and kw_unl = '1')) then
                        port_rdy_r(q mod 2) <= '0'; -- a read now would miss
                    end if;
                end if;
            end loop;
            if EXT_VRAM and eng = E_IDLE then
                if (wqc > 0 and wq_count = 0) or (wq_we = '1' and wq_wa = wq_rd) then
                    null;               -- the oldest write is not in the queue's RAM yet
                elsif wq_count > 0 and rqn > 0 then
                    null;               -- the write waits for the reads in flight
                elsif wq_count > 0 then
                    addr_r <= std_logic_vector(to_unsigned(VRAM_BASE, 25) +
                                               resize(unsigned(wq_q(16 downto 0)), 25));
                    din_r  <= wq_q(32 downto 17);
                    be_r   <= wq_q(34 downto 33);
                    we_r  <= '1';
                    req_r <= '1';
                    eng   <= E_WREQ;
                else
                    issued := needp and rqn > 0;    -- a port fetch waits: nothing else goes
                    for q in 0 to NVIEW - 1 loop
                        if rqn = 0 and region_of(view_addr(port_addr, port_ofs, kw_unl, q)) = REG_VRAM and
                           not has_blk(bv, ba, q, view_addr(port_addr, port_ofs, kw_unl, q)) then
                            f_blk   <= view_addr(port_addr, port_ofs, kw_unl, q)(16 downto 3);
                            cur_k   <= K_PORT;
                            pf_busy <= '1';
                            stale_v := '0';
                            addr_r  <= std_logic_vector(to_unsigned(VRAM_BASE, 25) +
                                       resize(view_addr(port_addr, port_ofs, kw_unl, q)(16 downto 3) & "000", 25));
                            we_r    <= '0';
                            req_r   <= '1';
                            eng     <= E_RREQ;
                            issued  := true;
                            exit;
                        end if;
                    end loop;
                    -- then the layers, taking turns
                    if not issued and line_start = '0' and u_req /= "000" and u_gnt = "000" and
                       (rqn = 0 or (rqn = 1 and k0 = K_LINE)) then
                        if u_req(0) = '1' and (u_req(1) = '0' or u_pref = '0') then
                            dn := 0;
                        elsif u_req(1) = '1' then
                            dn := 1;
                        else
                            dn := 2;
                        end if;
                        if dn < 2 then
                            u_pref <= not u_pref;
                        end if;
                        u_gnt(dn) <= '1';
                        f_lu      <= dn;
                        cur_k     <= K_LINE;
                        addr_r    <= std_logic_vector(to_unsigned(VRAM_BASE, 25) +
                                     resize(u_addr(dn) & "000", 25));
                        we_r      <= '0';
                        req_r     <= '1';
                        eng       <= E_RREQ;
                        issued    := true;
                    end if;
                    -- then the DMA engine, only while no layer and not the
                    -- sprites are fetching: between two of their blocks a
                    -- DMA read and the writes it brings would take the slots
                    -- they need to keep ahead of the display
                    if not issued and dmr_req = '1' and rqn = 0 and u_busy = "000" then
                        addr_r  <= std_logic_vector(dmr_addr);
                        din_r   <= dm_wd;
                        be_r    <= dm_wbe;
                        we_r    <= dmr_we;
                        req_r   <= '1';
                        dmr_req <= '0';
                        if dmr_we = '1' then
                            eng <= E_DWREQ;
                        else
                            cur_k <= K_DMA;
                            eng   <= E_RREQ;
                        end if;
                    end if;
                end if;
            end if;

            rq_n  <= rqn;
            rq_k0 <= k0; rq_k1 <= k1;
            rq_u0 <= u0; rq_u1 <= u1;

            blk_data  <= bd;
            blk_valid <= bv;
            blk_addr  <= ba;
            f_stale   <= stale_v;
            wq_count  <= wqc;
            wq_wr     <= wqw;

            -- read pipeline: stage 2 (memory data valid), stage 3 (output)
            rd_kind2   <= rd_kind;
            rd_val2 <= rd_val;
            rd_region2 <= rd_region;
            rd_pal2    <= rd_pal;
            rd_ext2    <= rd_ext;
            case rd_kind2 is
                when RD_DIRECT => dout <= rd_val2;
                when RD_PORT =>
                    case rd_region2 is
                        when REG_VRAM  =>
                            if EXT_VRAM then
                                dout <= rd_ext2;
                            else
                                dout <= vram_q;
                            end if;
                        when REG_REGS  => dout <= regs_q;
                        when REG_PALLO => dout <= rd_pal2;
                        when REG_ZERO  => dout <= x"00";
                        when REG_OVL   => dout <= ov_q;
                        when others    => dout <= x"FF";
                    end case;
                when RD_NONE => null;
            end case;

            -- reset: lock, clear, stock palette, sweep the register space
            if reset = '1' then
                unlocked  <= '0';
                seq       <= 0;
                ctrl      <= (others => '0');
                flat      <= '0';
                irq_en    <= (others => '0');
                irq_stat  <= (others => '0');
                frame     <= (others => '0');
                win       <= (others => (others => '0'));
                port_addr <= (others => (others => '0'));
                port_step <= (others => (others => '0'));
                port_ofs  <= (others => (others => '0'));
                math_a    <= (others => '0');
                math_b    <= (others => '0');
                math_go   <= '0';
                pal_pend  <= '1';
                pl_cp     <= '0';
                sweeping  <= '1';
                snq_v     <= '0';
                sweep_ptr <= to_unsigned(PAL_LO_SZ, 12);
                vram_we   <= '0';
                regs_we   <= '0';
                rd_kind   <= RD_NONE;
                line_ctrl <= (others => '0');
                line_hide <= '0';
                -- the Kawari front-end: locked, Kawari mode off, its registers 0
                kw_unl    <= '0';
                kw_seq    <= "00";
                kw_act    <= '0';
                kw_ops    <= (others => (others => '0'));
                kw_m1     <= (others => '0');
                kw_m2     <= (others => '0');
                kw_fl     <= (others => '0');
                kw_irqf   <= '0';
                kw_irqe   <= '0';
                kw_d018   <= '0';
                kw_d021   <= (others => '0');
                kw_cur    <= (others => '0');
                kb_w      <= (others => '0');
                kb_h      <= (others => '0');
                kb_sp     <= (others => '0');
                kb_sx     <= (others => '0');
                kb_y      <= (others => '0');
                kb_st     <= (others => '0');
                kq_v      <= '0';
                kw_hold   <= '0';
                kw_iw     <= "00";
                dm_kw     <= '0';
                dm_ovl    <= '0';
                l_set     <= (others => (others => '0'));
                s_order   <= (others => '0');
                s_wide    <= (others => (others => '0'));
                f_top     <= (others => '0');
                f_bot     <= (others => '0');
                line_pos  <= order_pos(x"00");
                dm_st     <= DM_IDLE;
                dm_prot   <= '0';
                dm_busy   <= '0';
                dm_c64    <= '0';
                dm_wbe    <= "00";
                dmr_req   <= '0';
                dsc_op    <= (others => '0');
                dsc_sp    <= (others => '0');
                dsc_fill  <= (others => '0');
                dsc_tr    <= (others => '0');
                dsc_tbl   <= (others => '0');
                dsc_xs    <= (others => '0');
                dsc_ys    <= (others => '0');
                dsc_src   <= (others => '0');
                dsc_dst   <= (others => '0');
                dsc_w     <= (others => '0');
                dsc_h     <= (others => '0');
                dsc_ss    <= (others => '0');
                dsc_ds    <= (others => '0');
                -- the copies go; a fetch in flight is thrown away when it
                -- lands; queued writes still go out
                blk_valid <= "0000";
                if pf_busy = '1' then
                    f_stale <= '1';
                end if;
            end if;
        end if;
    end process;

    ---------------------------------------------------------------------------
    -- video.  With CTRL bit 3 set, VIC-II colour n shows palette entry n.
    -- In the window, the frontmost opaque layer shows unless the VIC-II is
    -- in front of it with an opaque pixel (background pixels are transparent
    -- with CTRL bit 4); the VIC-II's border stays on top of everything.
    -- Palette writes are immediate.

    video : process (clk)
        variable i       : natural range 0 to 15;
        variable li      : natural range 0 to 255;
        variable lay_rgb : std_logic_vector(23 downto 0);
        variable sh_ok   : std_logic;
        variable sh_vf   : std_logic;
        variable sh_rgb  : std_logic_vector(23 downto 0);
        variable vc      : std_logic_vector(23 downto 0);
        variable lc      : std_logic_vector(5 downto 0);
    begin
        if rising_edge(clk) then
            -- A: the frontmost layer pixel for vx_x; B: the same a clock
            -- later, with its palette entry (pal_q)
            w_idx_r  <= w_idx;
            w_ok_r   <= w_ok;
            w_vf_r   <= w_vf;
            w_late_r <= q_late(0) or q_late(1);
            b_idx  <= w_idx_r;
            b_ok   <= w_ok_r;
            b_vf   <= w_vf_r;
            b_late <= w_late_r;

            li := to_integer(unsigned(b_idx));
            if li >= 16 then
                lay_rgb := pal_q;
            elsif pal_pend = '1' then
                lay_rgb := stock_rgb(li);
            else
                lay_rgb := pl_lay;
            end if;

            -- where the 320x200 area starts in the line (learned from the
            -- VIC-II), and the pixel count
            if pix_ce = '1' then
                vic_win_d <= vic_win;
                if vic_win = '1' and vic_win_d = '0' then
                    wx0 <= hx;
                end if;
                hx <= hx + 1;
            end if;

            -- v3 hires (X1): the second half of the pixel, two clocks on
            pix_d1 <= pix_ce;
            pix_h  <= pix_d1 and not pix_ce;
            if pix_ce = '1' then
                half  <= '0';
                win_h <= in_wwin;
            elsif pix_h = '1' then
                half <= '1';
            end if;

            -- the layer pixel for the VIC-II pixel now coming in
            late_r <= '0';
            if pix_ce = '1' then
                if in_wwin = '1' then
                    sh_ok  := b_ok;
                    late_r <= b_late;
                    vx_x   <= vx_x + 1;
                else
                    sh_ok  := '0';
                end if;
                sh_vf   := b_vf;
                sh_rgb  := lay_rgb;
                cur_ok  <= sh_ok;
                cur_vf  <= sh_vf;
                cur_rgb <= sh_rgb;
            elsif HAS_HIRES and pix_h = '1' and pix_d1 = '0' then
                -- the layer pixel for the second half (x * 2 + 1)
                if win_h = '1' then
                    sh_ok  := b_ok;
                    late_r <= b_late;
                else
                    sh_ok  := '0';
                end if;
                sh_vf   := b_vf;
                sh_rgb  := lay_rgb;
                cur_ok  <= sh_ok;
                cur_vf  <= sh_vf;
                cur_rgb <= sh_rgb;
            else
                sh_ok  := cur_ok;
                sh_vf  := cur_vf;
                sh_rgb := cur_rgb;
            end if;

            -- CTRL for this line: the first pixel comes with the latch
            if line_start = '1' then
                lc := ctrl_eff;
            else
                lc := line_ctrl;
            end if;
            i := to_integer(unsigned(vic_idx));
            if lc(3) = '1' and pal_pend = '0' then
                vc := pl_vic;
            else
                vc := vic_rgb;
            end if;
            -- over the 320x200 area the border stays on top; in the widened
            -- part border pixels are background (transparent with bit 4)
            if sh_ok = '1' and not (vic_win = '1' and vic_border = '1') and
               (sh_vf = '0' or (lc(4) = '1' and (vic_bg = '1' or (vic_win = '0' and vic_border = '1')))) then
                rgb_q <= sh_rgb;
            else
                rgb_q <= vc;
            end if;

            if line_start = '1' then
                vx_x <= (others => '0');
                hx   <= (others => '0');
            end if;
        end if;
    end process;

end architecture;
