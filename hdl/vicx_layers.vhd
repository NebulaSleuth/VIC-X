-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Michael Hartman
--
-- VIC-X layers, shared engine: both tile or bitmap layers, for one raster
-- line at a time, with one fetch and decode engine between them.  It draws
-- what two vicx_layer do (see that file for the modes and the setup bytes)
-- and has the same ports, once for each layer; the block uses it in their
-- place when its LAYER_SHARED generic is set.
--
-- Each layer keeps what is its own: the line's setup, how far the line has
-- got, its block caches, the tile row in hand, its line buffer, its font
-- cache and its display.  The engine, of which there is one, works for one
-- layer in a clock: it takes that layer's state, does the step vicx_layer
-- would do, and puts the result back.  Whose turn it is:
--
--   1. a layer whose line has just started: its setup (layer 0 the clock
--      after line_start, layer 1 the clock after that, both from the
--      setup, window line and width as they were at line_start);
--   2. a layer in the middle of writing a block's words or of a text cell:
--      these run to their end (up to 8 clocks);
--   3. a block that came while the engine was busy, kept in `hold';
--   4. a block that comes now;
--   5. a layer with a request to make or a cache to read, taking turns.
--
-- A layer has one request out at a time, so while the engine works on a
-- layer no block can come for it, and `hold' never needs more than one
-- block.  Each layer makes its own requests, so both can have a read in
-- flight as before; the engine itself is needed for some 300 clocks a
-- layer in a line of 2,000.  A layer's line starts a clock or two later
-- than in vicx_layer, and it waits out the other's step when both want the
-- engine; the pixels are the same (tb/tb_vicx_layers.vhd runs both side by
-- side).

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity vicx_layers is
    generic (
        HAS_TILES : boolean := true;
        HAS_BMP   : boolean := true;
        HAS_OPQ   : boolean := false;     -- v2 (X4): opaque colour 0
        HAS_HIRES : boolean := false;     -- v2 (X1): hires layers
        HAS_BMP2  : boolean := false;     -- v2 (X2): 2-bit bitmaps
        HAS_TEXT  : boolean := false      -- v2 (X3): text layers, 1-bit bitmaps
    );
    port (
        clk         : in  std_logic;
        reset       : in  std_logic;

        frame_start : in  std_logic;                        -- raster line 0
        line_start  : in  std_logic;
        enable      : in  std_logic_vector(1 downto 0);     -- CTRL bits, this line
        win_y       : in  unsigned(8 downto 0);             -- window line
        in_win      : in  std_logic;                        -- the line is in the window
        width       : in  unsigned(8 downto 0);             -- window width (320-384)
        setup0      : in  std_logic_vector(183 downto 0);   -- bytes 0-22, byte n at 8n
        setup1      : in  std_logic_vector(183 downto 0);

        f_req       : out std_logic_vector(1 downto 0);
        f_addr0     : out unsigned(13 downto 0);            -- VRAM block (address / 8)
        f_addr1     : out unsigned(13 downto 0);
        f_gnt       : in  std_logic_vector(1 downto 0);
        f_valid     : in  std_logic_vector(1 downto 0);
        f_data      : in  std_logic_vector(63 downto 0);
        f_busy      : out std_logic_vector(1 downto 0);     -- fetching this line's blocks

        x           : in  unsigned(9 downto 0);             -- window pixel * 2 + half
        q_idx0      : out std_logic_vector(7 downto 0);
        q_idx1      : out std_logic_vector(7 downto 0);
        q_ok        : out std_logic_vector(1 downto 0);
        q_late      : out std_logic_vector(1 downto 0)
    );
end entity;

architecture rtl of vicx_layers is

    type st_t is (S_IDLE, S_BMP, S_ENTRY, S_ROW, S_WRITE, S_TCELL, S_TFONT, S_TGLYPH, S_DONE);
    type fc_t is array (0 to 511) of std_logic_vector(63 downto 0);
    type row_t is array (0 to 15) of std_logic_vector(7 downto 0);
    -- line buffer words: 768 hires pixels need 96 (+1 for the offset)
    constant NW      : natural := 64 + 64 * boolean'pos(HAS_HIRES);
    type pbuf_t is array (0 to NW - 1) of std_logic_vector(63 downto 0);

    -- one of each for a layer
    subtype bit2 is std_logic_vector(1 downto 0);
    type st_a    is array (0 to 1) of st_t;
    type cnt_a   is array (0 to 1) of natural range 0 to 128;
    type len_a   is array (0 to 1) of natural range 0 to 16;
    type row_a   is array (0 to 1) of row_t;
    type su_a    is array (0 to 1) of std_logic_vector(183 downto 0);
    type v2_a    is array (0 to 1) of std_logic_vector(1 downto 0);
    type v4_a    is array (0 to 1) of std_logic_vector(3 downto 0);
    type v8_a    is array (0 to 1) of std_logic_vector(7 downto 0);
    type v16_a   is array (0 to 1) of std_logic_vector(15 downto 0);
    type v64_a   is array (0 to 1) of std_logic_vector(63 downto 0);
    type u4_a    is array (0 to 1) of unsigned(3 downto 0);
    type u6_a    is array (0 to 1) of unsigned(5 downto 0);
    type u8_a    is array (0 to 1) of unsigned(7 downto 0);
    type u9_a    is array (0 to 1) of unsigned(8 downto 0);
    type u10_a   is array (0 to 1) of unsigned(9 downto 0);
    type u14_a   is array (0 to 1) of unsigned(13 downto 0);
    type u17_a   is array (0 to 1) of unsigned(16 downto 0);

    function sbyte(s : std_logic_vector(183 downto 0); n : natural) return std_logic_vector is
        variable r : std_logic_vector(7 downto 0);
    begin
        r := s(8 * n + 7 downto 8 * n);
        return r;
    end function;

    signal sin       : su_a;                           -- the setups, as they come

    -- what was there at line_start, for the two setup steps
    signal pend      : bit2 := "00";                   -- the layer's setup is still to do
    signal su        : su_a := (others => (others => '0'));
    signal en        : bit2 := "00";
    signal blh       : bit2 := "11";                   -- the blink phase
    signal wy        : unsigned(8 downto 0) := (others => '0');
    signal inw       : std_logic := '0';
    signal wid       : unsigned(8 downto 0) := (others => '0');

    -- a block that came while the engine was busy with the other layer
    signal hold_v    : std_logic := '0';
    signal hold_l    : natural range 0 to 1 := 0;
    signal hold_d    : std_logic_vector(63 downto 0) := (others => '0');
    signal pref      : std_logic := '0';               -- whose turn, when both could go

    signal st        : st_a := (others => S_IDLE);
    signal waiting   : bit2 := "00";       -- a granted block is on its way
    signal drop      : bit2 := "00";       -- ... for a line that has ended
    signal req_r     : bit2 := "00";
    signal addr_r    : u14_a := (others => (others => '0'));

    -- this line's setup
    signal l_on      : bit2 := "00";
    signal l_bmp     : bit2 := "00";
    signal l_m8      : bit2 := "00";
    signal l_big     : bit2 := "00";       -- 16x16 tiles
    signal l_dw      : bit2 := "00";
    signal l_hr      : bit2 := "00";       -- v2 (X1): hires
    signal l_bank    : v4_a := (others => (others => '0'));
    signal l_b2      : bit2 := "00";       -- v2 (X2): 2-bit bitmap
    signal l_grp     : v2_a := (others => (others => '0'));   -- its group
    signal l_opq     : bit2 := "00";       -- v2 (X4): colour 0 is opaque
    signal l_b1      : bit2 := "00";       -- v2 (X3): 1-bit bitmap
    signal l_fg      : v8_a := (others => (others => '0'));   -- its colours,
    signal l_bg      : v8_a := (others => (others => '0'));   -- and text's background
    signal l_off     : u6_a := (others => (others => '0'));   -- display offset
    signal l_n       : cnt_a := (others => 0);     -- blocks (bitmap) or tiles
    signal l_blk0    : u14_a := (others => (others => '0'));
    signal l_mrow    : u17_a := (others => (others => '0'));  -- map row start
    signal l_tx0     : u8_a := (others => (others => '0'));
    signal l_mapw    : u9_a := (others => (others => '0'));   -- tiles, 32-256
    signal l_tbase   : u17_a := (others => (others => '0'));
    signal l_py      : u4_a := (others => (others => '0'));   -- row in the tile

    signal k         : cnt_a := (others => 0);     -- block or tile in hand
    signal words     : cnt_a := (others => 0);     -- words in the buffer
    signal words_d   : cnt_a := (others => 0);
    signal words_dd  : cnt_a := (others => 0);

    -- tiles
    signal mc_valid  : bit2 := "00";               -- map cache
    signal mc_blk    : u14_a := (others => (others => '0'));
    signal mc_data   : v64_a := (others => (others => '0'));
    signal ent_half  : bit2 := "00";               -- next entry byte: 0 low, 1 high
    signal entry     : v16_a := (others => (others => '0'));
    signal trow      : u17_a := (others => (others => '0'));
    signal rlen      : len_a := (others => 0);
    signal rblk      : u14_a := (others => (others => '0'));
    signal rbuf      : row_a := (others => (others => (others => '0')));

    -- the words on their way into a line buffer: the engine's, since a
    -- block's words go in without a break
    signal pb_wdx    : std_logic_vector(63 downto 0);  -- the word written
    signal pb_we     : bit2 := "00";
    signal pb_wa     : unsigned(6 downto 0) := (others => '0');
    signal pb_wd     : std_logic_vector(63 downto 0) := (others => '0');
    signal pb_we2    : bit2 := "00";                   -- second word of a 16-wide row
    signal pb_wd2    : std_logic_vector(63 downto 0) := (others => '0');
    -- a 2-bit block's bytes 4-7 (words 3, 4), a 1-bit block's bytes 2-7
    constant BDW     : natural := 32 + 16 * boolean'pos(HAS_TEXT);
    signal bdat      : std_logic_vector(BDW - 1 downto 0) := (others => '0');
    signal wrem      : natural range 0 to 7 := 0;      -- words still to write after this one

    -- text (X3): this line's cells, the two one-block caches, the glyph
    signal l_astart  : u17_a := (others => (others => '0'));   -- attribute row start
    signal l_c0      : u10_a := (others => (others => '0'));   -- first cell's column
    signal l_cur     : bit2 := "00";                           -- the cursor is on this line
    signal l_curx    : u8_a := (others => (others => '0'));
    signal l_shown   : bit2 := "11";                           -- blink phase, this line
    signal tc_ch     : std_logic_vector(7 downto 0) := (others => '0');   -- the engine's:
    signal tc_at     : std_logic_vector(7 downto 0) := (others => '0');   -- a cell is one go
    signal ta_valid  : bit2 := "00";
    signal ta_blk    : u14_a := (others => (others => '0'));
    signal ta_data   : v64_a := (others => (others => '0'));
    signal t_wanta   : bit2 := "00";                           -- the block asked for is attributes
    signal l_swap    : bit2 := "00";                           -- mode bit 0: the sets swapped

    -- the font caches and their load, and the blink
    signal fc_we     : bit2 := "00";
    signal fc_wa     : unsigned(8 downto 0) := (others => '0');
    signal fc_wd     : std_logic_vector(63 downto 0) := (others => '0');
    signal fc_ra     : unsigned(8 downto 0) := (others => '0');
    signal fc_q      : v64_a := (others => (others => '0'));
    signal ld_on     : bit2 := "00";
    signal ld_k      : u9_a := (others => (others => '0'));
    signal ld_blk0   : u14_a := (others => (others => '0'));
    signal bl_p      : u8_a := (others => (others => '0'));
    signal bl_cnt    : u8_a := (others => (others => '0'));
    signal bl_on     : bit2 := "11";

    signal qi        : v8_a;

    -- a 4-bit pixel: bank * 16 + n, or 0 (transparent) for colour 0 unless
    -- the layer has opaque colour 0
    function nib(bank : std_logic_vector(3 downto 0); n : std_logic_vector(3 downto 0);
                 opq : std_logic) return std_logic_vector is
    begin
        if n = "0000" and opq = '0' then
            return x"00";
        end if;
        return bank & n;
    end function;

    -- a 2-bit pixel (X2): bank * 16 + group * 4 + p, or 0 for colour 0
    -- unless the layer has opaque colour 0
    function crumb(bank : std_logic_vector(3 downto 0); grp : std_logic_vector(1 downto 0);
                   p : std_logic_vector(1 downto 0); opq : std_logic) return std_logic_vector is
    begin
        if p = "00" and opq = '0' then
            return x"00";
        end if;
        return bank & grp & p;
    end function;

    -- two bytes of a 2-bit bitmap (X2) as a word of 8 pixels, bits 7-6 of
    -- the first byte the first pixel
    function dec2(d : std_logic_vector(15 downto 0); bank : std_logic_vector(3 downto 0);
                  grp : std_logic_vector(1 downto 0); opq : std_logic) return std_logic_vector is
        variable r : std_logic_vector(63 downto 0);
    begin
        for i in 0 to 1 loop
            for j in 0 to 3 loop
                r(32 * i + 8 * j + 7 downto 32 * i + 8 * j) :=
                    crumb(bank, grp, d(8 * i + 7 - 2 * j downto 8 * i + 6 - 2 * j), opq);
            end loop;
        end loop;
        return r;
    end function;

    -- eight 1-bit pixels (X3) as a word, bit 7 the first: set fg, clear bg
    function dec1(d : std_logic_vector(7 downto 0); fg, bg : std_logic_vector(7 downto 0))
        return std_logic_vector is
        variable r : std_logic_vector(63 downto 0);
    begin
        for i in 0 to 7 loop
            if d(7 - i) = '1' then
                r(8 * i + 7 downto 8 * i) := fg;
            else
                r(8 * i + 7 downto 8 * i) := bg;
            end if;
        end loop;
        return r;
    end function;

begin

    sin(0)  <= setup0;
    sin(1)  <= setup1;
    f_req   <= req_r;
    f_addr0 <= addr_r(0);
    f_addr1 <= addr_r(1);
    q_idx0  <= qi(0);
    q_idx1  <= qi(1);

    gen_busy : for n in 0 to 1 generate
        f_busy(n) <= '0' when pend(n) = '0' and (st(n) = S_IDLE or st(n) = S_DONE) else '1';
    end generate;

    -- the word on its way in: the first of a block or row, or a later one
    pb_wdx <= pb_wd when pb_we /= "00" else pb_wd2;

    -- each layer's line buffer, font cache and display
    gen_lay : for n in 0 to 1 generate
        signal pbuf   : pbuf_t := (others => (others => '0'));
        signal pb_ra  : unsigned(6 downto 0);
        signal pb_q   : std_logic_vector(63 downto 0) := (others => '0');
        signal pos    : unsigned(10 downto 0);
        signal a_sel  : unsigned(2 downto 0) := (others => '0');
        signal a_ok   : std_logic := '0';
        signal a_late : std_logic := '0';
        signal idx_c  : std_logic_vector(7 downto 0);
    begin

        -- line buffer: one write port, one read port.  A single write
        -- enable, which GHDL's synthesis needs to infer RAM.
        pb_mem : process (clk)
        begin
            if rising_edge(clk) then
                if pb_we(n) = '1' or pb_we2(n) = '1' then
                    pbuf(to_integer(pb_wa) mod NW) <= pb_wdx;
                end if;
                pb_q <= pbuf(to_integer(pb_ra) mod NW);
            end if;
        end process;

        -- the font cache (X3): written as the load's blocks come, read a
        -- word (a character) a clock later
        gen_fc : if HAS_TEXT generate
            signal fc : fc_t := (others => (others => '0'));
        begin
            fc_mem : process (clk)
            begin
                if rising_edge(clk) then
                    if fc_we(n) = '1' then
                        fc(to_integer(fc_wa)) <= fc_wd;
                    end if;
                    fc_q(n) <= fc(to_integer(fc_ra));
                end if;
            end process;
        end generate;

        -- display: word and byte of the layer pixel at x (half C64 pixels):
        -- x / 2 for a lores layer, x for a hires one, halved again with
        -- double width
        disp_pos : process (x, l_dw, l_hr, l_off)
            variable lx : unsigned(9 downto 0);
        begin
            lx := x;
            if l_hr(n) = '0' then
                lx := '0' & lx(9 downto 1);
            end if;
            if l_dw(n) = '1' then
                lx := '0' & lx(9 downto 1);
            end if;
            pos <= resize(lx, 11) + resize(l_off(n), 11);
        end process;
        pb_ra <= pos(9 downto 3);

        disp : process (clk)
        begin
            if rising_edge(clk) then
                a_sel  <= pos(2 downto 0);
                a_ok   <= '0';
                a_late <= '0';
                if l_on(n) = '1' then
                    if to_integer(pos(10 downto 3)) < words_dd(n) then
                        a_ok <= '1';
                    else
                        a_late <= '1';
                    end if;
                end if;
            end if;
        end process;

        idx_c     <= pb_q(8 * to_integer(a_sel) + 7 downto 8 * to_integer(a_sel));
        qi(n)     <= idx_c;
        q_ok(n)   <= '1' when a_ok = '1' and (idx_c /= x"00" or l_opq(n) = '1') else '0';
        q_late(n) <= a_late;
    end generate;

    fetch : process (clk)
        variable c       : natural range 0 to 1;       -- the layer the engine works for
        variable step    : boolean;                    -- ... on its line or its font load
        variable do_su   : boolean;                    -- ... on its line's setup
        variable av      : bit2;                       -- a block came for the layer
        variable busy    : bit2;                       -- in a run of steps that is not broken
        variable runn    : bit2;                       -- has a request to make or a cache to read
        variable hv      : std_logic;
        variable hl      : natural range 0 to 1;
        variable s       : std_logic_vector(183 downto 0);
        variable ea      : unsigned(16 downto 0);
        variable eb      : std_logic_vector(7 downto 0);
        variable ent     : std_logic_vector(15 downto 0);
        variable rb      : row_t;
        variable px      : row_t;
        variable o       : integer range -32 to 32;
        variable nb, w   : natural range 0 to 1023;
        variable wpx     : natural range 0 to 1023;
        variable ly      : unsigned(11 downto 0);
        variable lx0     : unsigned(11 downto 0);
        variable tsz     : natural range 8 to 16;
        variable mw, mh  : natural range 32 to 256;
        variable row     : unsigned(18 downto 0);
        variable num     : unsigned(9 downto 0);
        variable prow    : unsigned(3 downto 0);
        variable rl      : natural range 0 to 16;
        variable wv, wv2 : std_logic_vector(63 downto 0);
        variable mode    : std_logic_vector(7 downto 0);
        variable sx, sy  : unsigned(11 downto 0);
        variable got     : boolean;
        variable dat     : std_logic_vector(63 downto 0);
        variable yy      : unsigned(9 downto 0);
        variable prod    : unsigned(20 downto 0);
        variable lyt     : unsigned(12 downto 0);
        variable rr      : unsigned(9 downto 0);
        variable ma      : unsigned(16 downto 0);
        variable g       : std_logic_vector(7 downto 0);
        variable p       : unsigned(7 downto 0);
        variable md, td  : std_logic_vector(63 downto 0);    -- the layer's block caches
        variable fq      : std_logic_vector(63 downto 0);    -- and its glyph
        variable py      : unsigned(3 downto 0);
    begin
        if rising_edge(clk) then
            pb_we  <= "00";
            pb_we2 <= "00";
            fc_we  <= "00";
            got    := false;
            step   := false;
            do_su  := false;
            c      := 0;
            dat    := f_data;
            hv     := hold_v;
            hl     := hold_l;

            -- each layer's request, and what it could do this clock
            for n in 0 to 1 loop
                av(n) := '0';
                if f_gnt(n) = '1' then
                    req_r(n)   <= '0';
                    waiting(n) <= '1';
                end if;
                if f_valid(n) = '1' then
                    waiting(n) <= '0';
                    if drop(n) = '1' then
                        drop(n) <= '0';
                    else
                        av(n) := '1';
                    end if;
                end if;
                busy(n) := '0';
                runn(n) := '0';
                case st(n) is
                    when S_WRITE | S_TFONT | S_TGLYPH =>
                        busy(n) := '1';
                    when S_BMP | S_ENTRY | S_ROW | S_TCELL =>
                        if waiting(n) = '0' and req_r(n) = '0' then
                            runn(n) := '1';
                        end if;
                    when S_IDLE | S_DONE =>
                        -- no line to fetch: the font cache's load
                        if HAS_TEXT and ld_on(n) = '1' and waiting(n) = '0' and req_r(n) = '0' then
                            runn(n) := '1';
                        end if;
                end case;
            end loop;

            -- whose turn
            if line_start = '1' then
                null;
            elsif pend(0) = '1' then
                c := 0; do_su := true;
            elsif pend(1) = '1' then
                c := 1; do_su := true;
            elsif busy(0) = '1' then
                c := 0; step := true;
            elsif busy(1) = '1' then
                c := 1; step := true;
            elsif hold_v = '1' then
                c := hold_l; step := true;
                got := true;
                dat := hold_d;
                hv  := '0';
            elsif av(0) = '1' then
                c := 0; step := true;
                got := true;
                av(0) := '0';
            elsif av(1) = '1' then
                c := 1; step := true;
                got := true;
                av(1) := '0';
            elsif runn(0) = '1' and (runn(1) = '0' or pref = '0') then
                c := 0; step := true;
                pref <= '1';
            elsif runn(1) = '1' then
                c := 1; step := true;
                pref <= '0';
            end if;
            -- a block that came and was not taken waits for the engine
            for n in 0 to 1 loop
                if av(n) = '1' and line_start = '0' then
                    -- pragma translate_off
                    assert hv = '0' report "vicx_layers: a second block came while one waits"
                        severity failure;
                    -- pragma translate_on
                    hv := '1';
                    hl := n;
                    hold_d <= f_data;
                end if;
            end loop;

            -- the second word of a 16-wide tile row or a 4-bit block goes in
            -- the clock after the first; a 2-bit block's words 2-4 one a clock
            if step and st(c) = S_WRITE then
                pb_we2(c) <= '1';
                pb_wa     <= pb_wa + 1;
                words(c)  <= words(c) + 1;
                if HAS_TEXT and l_b1(c) = '1' and pb_we2(c) = '1' then
                    -- 1-bit: word 2 (or later) is being written; the next
                    pb_wd2 <= dec1(bdat(7 downto 0), l_fg(c), l_bg(c));
                    bdat   <= x"00" & bdat(BDW - 1 downto 8);
                elsif HAS_BMP2 and pb_we2(c) = '1' then
                    -- 2-bit: word 2 (or 3) is being written; decode the next
                    pb_wd2 <= dec2(bdat(15 downto 0), l_bank(c), l_grp(c), l_opq(c));
                    bdat   <= x"0000" & bdat(BDW - 1 downto 16);
                end if;
                if (HAS_BMP2 or HAS_TEXT) and wrem > 1 then
                    wrem <= wrem - 1;
                elsif k(c) + 1 = l_n(c) then
                    st(c) <= S_DONE;
                elsif l_bmp(c) = '1' then
                    k(c)  <= k(c) + 1;
                    st(c) <= S_BMP;
                else
                    k(c)  <= k(c) + 1;
                    st(c) <= S_ENTRY;
                end if;
            end if;

            if step then
                -- (the layer's words first, then the byte in them: GHDL's
                -- synthesis does not take both selections in one name)
                md := mc_data(c);
                td := ta_data(c);
                fq := fc_q(c);
                py := l_py(c);
                case st(c) is
                    when S_BMP =>
                        if got then
                            if l_m8(c) = '1' then
                                pb_we(c) <= '1';
                                pb_wa    <= to_unsigned(k(c), 7);
                                pb_wd    <= dat;
                                words(c) <= words(c) + 1;
                            elsif HAS_TEXT and l_b1(c) = '1' then
                                -- 1-bit: 64 pixels, eight words of a byte each;
                                -- words 1 and 2 now, the others as they go in
                                pb_we(c) <= '1';
                                pb_wa    <= to_unsigned(8 * k(c), 7);
                                pb_wd    <= dec1(dat(7 downto 0), l_fg(c), l_bg(c));
                                pb_wd2   <= dec1(dat(15 downto 8), l_fg(c), l_bg(c));
                                bdat     <= dat(BDW + 15 downto 16);
                                wrem     <= 7;
                                words(c) <= words(c) + 1;
                            elsif HAS_BMP2 and l_b2(c) = '1' then
                                -- 2-bit: 32 pixels, four words of two bytes each;
                                -- words 1 and 2 now, 3 and 4 decoded as they go in
                                pb_we(c) <= '1';
                                pb_wa    <= to_unsigned(4 * k(c), 7);
                                pb_wd    <= dec2(dat(15 downto 0), l_bank(c), l_grp(c), l_opq(c));
                                pb_wd2   <= dec2(dat(31 downto 16), l_bank(c), l_grp(c), l_opq(c));
                                bdat     <= std_logic_vector(resize(unsigned(dat(63 downto 32)), BDW));
                                wrem     <= 3;
                                words(c) <= words(c) + 1;
                            else
                                -- 4-bit: 16 pixels, two words, high nibble first
                                for i in 0 to 7 loop
                                    eb := dat(8 * i + 7 downto 8 * i);
                                    if i < 4 then
                                        wv(16 * i + 7 downto 16 * i)     := nib(l_bank(c), eb(7 downto 4), l_opq(c));
                                        wv(16 * i + 15 downto 16 * i + 8) := nib(l_bank(c), eb(3 downto 0), l_opq(c));
                                    else
                                        wv2(16 * (i - 4) + 7 downto 16 * (i - 4))     := nib(l_bank(c), eb(7 downto 4), l_opq(c));
                                        wv2(16 * (i - 4) + 15 downto 16 * (i - 4) + 8) := nib(l_bank(c), eb(3 downto 0), l_opq(c));
                                    end if;
                                end loop;
                                pb_we(c) <= '1';
                                pb_wa    <= to_unsigned(2 * k(c), 7);
                                pb_wd    <= wv;
                                pb_wd2   <= wv2;
                                wrem     <= 1;
                                words(c) <= words(c) + 1;
                            end if;
                            if l_m8(c) = '0' then
                                -- the other words from next clock, then on
                                st(c) <= S_WRITE;
                            elsif k(c) + 1 = l_n(c) then
                                st(c) <= S_DONE;
                            else
                                k(c) <= k(c) + 1;
                            end if;
                        else
                            addr_r(c) <= l_blk0(c) + to_unsigned(k(c), 14);
                            req_r(c)  <= '1';
                        end if;

                    when S_ENTRY =>
                        -- map entry for tile k: low byte, then high byte, from the cache
                        if got then
                            mc_blk(c)   <= addr_r(c);
                            mc_data(c)  <= dat;
                            mc_valid(c) <= '1';
                        else
                            ea := l_mrow(c) + resize(((l_tx0(c) + to_unsigned(k(c), 8)) and
                                                      resize(l_mapw(c) - 1, 8)) & '0', 17);
                            if ent_half(c) = '1' then
                                ea := ea + 1;
                            end if;
                            if mc_valid(c) = '1' and mc_blk(c) = ea(16 downto 3) then
                                eb := md(8 * to_integer(ea(2 downto 0)) + 7 downto 8 * to_integer(ea(2 downto 0)));
                                if ent_half(c) = '0' then
                                    entry(c)(7 downto 0) <= eb;
                                    ent_half(c) <= '1';
                                else
                                    ent := eb & entry(c)(7 downto 0);
                                    entry(c)    <= ent;
                                    ent_half(c) <= '0';
                                    -- the tile's row: where it starts and how long it is
                                    if l_big(c) = '1' then tsz := 16; else tsz := 8; end if;
                                    prow := l_py(c);
                                    if ent(11) = '1' then
                                        prow := to_unsigned(tsz - 1, 4) - l_py(c);
                                    end if;
                                    num := unsigned(ent(9 downto 0));
                                    if l_m8(c) = '1' then
                                        rl := tsz;
                                        if l_big(c) = '1' then
                                            row := resize(l_tbase(c), 19) + shift_left(resize(num, 19), 8)
                                                   + shift_left(resize(prow, 19), 4);
                                        else
                                            row := resize(l_tbase(c), 19) + shift_left(resize(num, 19), 6)
                                                   + shift_left(resize(prow, 19), 3);
                                        end if;
                                    else
                                        rl := tsz / 2;
                                        if l_big(c) = '1' then
                                            row := resize(l_tbase(c), 19) + shift_left(resize(num, 19), 7)
                                                   + shift_left(resize(prow, 19), 3);
                                        else
                                            row := resize(l_tbase(c), 19) + shift_left(resize(num, 19), 5)
                                                   + shift_left(resize(prow, 19), 2);
                                        end if;
                                    end if;
                                    trow(c) <= row(16 downto 0);
                                    rlen(c) <= rl;
                                    rblk(c) <= row(16 downto 3);
                                    st(c)   <= S_ROW;
                                end if;
                            else
                                addr_r(c) <= ea(16 downto 3);
                                req_r(c)  <= '1';
                            end if;
                        end if;

                    when S_ROW =>
                        -- the row's blocks, gathered into rbuf
                        if got then
                            rb := rbuf(c);
                            for n in 0 to 7 loop
                                o := to_integer(addr_r(c) & to_unsigned(n, 3)) - to_integer(trow(c));
                                if o >= 0 and o < rlen(c) then
                                    rb(o) := dat(8 * n + 7 downto 8 * n);
                                end if;
                            end loop;
                            rbuf(c) <= rb;
                            ea := trow(c) + to_unsigned(rlen(c) - 1, 17);     -- the row's last byte
                            if addr_r(c) = ea(16 downto 3) then
                                -- the whole row: decode it
                                if l_big(c) = '1' then tsz := 16; else tsz := 8; end if;
                                for i in 0 to 15 loop
                                    if l_m8(c) = '1' then
                                        px(i) := rb(i);
                                    elsif i mod 2 = 0 then
                                        px(i) := nib(entry(c)(15 downto 12), rb(i / 2)(7 downto 4), l_opq(c));
                                    else
                                        px(i) := nib(entry(c)(15 downto 12), rb(i / 2)(3 downto 0), l_opq(c));
                                    end if;
                                end loop;
                                if entry(c)(10) = '1' then         -- flip X
                                    rb := px;
                                    for i in 0 to 15 loop
                                        if i < tsz then
                                            px(i) := rb(tsz - 1 - i);
                                        end if;
                                    end loop;
                                end if;
                                for i in 0 to 7 loop
                                    wv(8 * i + 7 downto 8 * i)  := px(i);
                                    wv2(8 * i + 7 downto 8 * i) := px(i + 8);
                                end loop;
                                pb_we(c) <= '1';
                                pb_wd    <= wv;
                                pb_wd2   <= wv2;
                                words(c) <= words(c) + 1;
                                if l_big(c) = '1' then
                                    pb_wa <= to_unsigned(2 * k(c), 7);
                                    wrem  <= 0;
                                    st(c) <= S_WRITE;
                                else
                                    pb_wa <= to_unsigned(k(c), 7);
                                    if k(c) + 1 = l_n(c) then
                                        st(c) <= S_DONE;
                                    else
                                        k(c)  <= k(c) + 1;
                                        st(c) <= S_ENTRY;
                                    end if;
                                end if;
                            else
                                rblk(c) <= addr_r(c) + 1;
                            end if;
                        else
                            addr_r(c) <= rblk(c);
                            req_r(c)  <= '1';
                        end if;

                    when S_TCELL =>
                        -- text (X3): cell k's character and attribute, from the
                        -- two block caches; then its glyph from the font cache
                        if not HAS_TEXT then
                            null;
                        elsif got then
                            if t_wanta(c) = '1' then
                                ta_blk(c)   <= addr_r(c);
                                ta_data(c)  <= dat;
                                ta_valid(c) <= '1';
                            else
                                mc_blk(c)   <= addr_r(c);
                                mc_data(c)  <= dat;
                                mc_valid(c) <= '1';
                            end if;
                        else
                            ma := l_mrow(c) + to_unsigned(k(c), 17);
                            ea := l_astart(c) + to_unsigned(k(c), 17);
                            if mc_valid(c) = '0' or mc_blk(c) /= ma(16 downto 3) then
                                addr_r(c)  <= ma(16 downto 3);
                                t_wanta(c) <= '0';
                                req_r(c)   <= '1';
                            elsif ta_valid(c) = '0' or ta_blk(c) /= ea(16 downto 3) then
                                addr_r(c)  <= ea(16 downto 3);
                                t_wanta(c) <= '1';
                                req_r(c)   <= '1';
                            else
                                g  := md(8 * to_integer(ma(2 downto 0)) + 7 downto 8 * to_integer(ma(2 downto 0)));
                                eb := td(8 * to_integer(ea(2 downto 0)) + 7 downto 8 * to_integer(ea(2 downto 0)));
                                tc_ch <= g;
                                tc_at <= eb;
                                fc_ra <= unsigned(std_logic_vector'((eb(7) xor l_swap(c)) & g));
                                st(c) <= S_TFONT;
                            end if;
                        end if;

                    when S_TFONT =>
                        -- the font cache reads the address set last clock
                        st(c) <= S_TGLYPH;

                    when S_TGLYPH =>
                        -- the glyph's row, then underline, blink, reverse, cursor
                        if HAS_TEXT then
                            g := fq(8 * to_integer(py(2 downto 0)) + 7 downto 8 * to_integer(py(2 downto 0)));
                            if tc_at(5) = '1' and py(2 downto 0) = "111" then
                                g := x"FF";
                            end if;
                            if tc_at(4) = '1' and l_shown(c) = '0' then
                                g := x"00";
                            end if;
                            if tc_at(6) = '1' then
                                g := not g;
                            end if;
                            if l_cur(c) = '1' and l_c0(c) + to_unsigned(k(c), 10) = resize(l_curx(c), 10) then
                                g := not g;
                            end if;
                            pb_we(c) <= '1';
                            pb_wa    <= to_unsigned(k(c), 7);
                            pb_wd    <= dec1(g, l_bank(c) & tc_at(3 downto 0), l_bg(c));
                            words(c) <= words(c) + 1;
                            if k(c) + 1 = l_n(c) then
                                st(c) <= S_DONE;
                            else
                                k(c)  <= k(c) + 1;
                                st(c) <= S_TCELL;
                            end if;
                        end if;

                    when S_IDLE | S_DONE =>
                        -- no line to fetch: the font cache's load
                        if HAS_TEXT and ld_on(c) = '1' then
                            if got then
                                fc_we(c) <= '1';
                                fc_wa    <= ld_k(c);
                                fc_wd    <= dat;
                                ld_k(c)  <= ld_k(c) + 1;
                                if ld_k(c) = 511 then
                                    ld_on(c) <= '0';
                                end if;
                            else
                                addr_r(c) <= ld_blk0(c) + resize(ld_k(c), 14);
                                req_r(c)  <= '1';
                            end if;
                        end if;

                    when others =>
                        null;
                end case;
            end if;

            -- a line's setup: what this line shows, and from where
            if do_su then
                pend(c) <= '0';
                s    := su(c);
                mode := sbyte(s, 0);
                sx := unsigned(sbyte(s, 9)(3 downto 0)) & unsigned(sbyte(s, 8));
                sy := unsigned(sbyte(s, 11)(3 downto 0)) & unsigned(sbyte(s, 10));
                l_m8(c)   <= mode(0);
                l_dw(c)   <= mode(3);
                if HAS_HIRES then
                    l_hr(c) <= mode(7);
                end if;
                l_big(c)  <= mode(2);
                l_bank(c) <= sbyte(s, 14)(3 downto 0);
                l_grp(c)  <= sbyte(s, 14)(5 downto 4);
                l_b2(c)   <= '0';
                l_b1(c)   <= '0';
                if HAS_TEXT then
                    l_bg(c)    <= sbyte(s, 15);
                    l_fg(c)    <= sbyte(s, 14);
                    l_shown(c) <= blh(c);
                    l_swap(c)  <= mode(0);                -- (text only)
                end if;
                if HAS_OPQ then
                    l_opq(c) <= mode(4);
                end if;
                -- the row: window line (bitmaps) or cell row (text, X3), times
                -- the stride
                lyt := resize(wy, 13) + resize(sy, 13);
                yy  := resize(wy, 10);
                if HAS_TEXT and mode(6 downto 5) = "10" then
                    yy := lyt(12 downto 3);
                end if;
                prod := yy * (unsigned(sbyte(s, 13)(2 downto 0)) & unsigned(sbyte(s, 12)));
                wpx := to_integer(wid);
                if HAS_HIRES and mode(7) = '1' then wpx := 2 * wpx; end if;   -- hires (X1)
                if mode(3) = '1' then wpx := (wpx + 1) / 2; end if;   -- layer pixels
                if mode(6 downto 5) = "11" then
                    w := (wpx + 7) / 8;                                -- 1-bit (X3)
                elsif mode(6 downto 5) = "01" then
                    w := (wpx + 3) / 4;                                -- 2-bit (X2)
                elsif mode(0) = '1' then w := wpx; else w := (wpx + 1) / 2; end if;   -- bitmap bytes
                if HAS_HIRES and mode(7) = '1' and mode(6 downto 5) = "00" and
                   (mode(0) = '1' or (mode(1) = '0' and mode(2) = '0')) then
                    -- hires with an 8-bit mode or 8x8 tiles: reserved, nothing shown
                    l_on(c) <= '0';
                    st(c)   <= S_IDLE;
                elsif mode(6 downto 5) = "01" and HAS_BMP2 and HAS_BMP then
                    -- 2-bit bitmap (X2): as a bitmap, four pixels a byte
                    if en(c) = '1' and inw = '1' then
                        row := resize(unsigned(sbyte(s, 4)(0 downto 0)) & unsigned(sbyte(s, 3)) &
                                      unsigned(sbyte(s, 2)), 19) + resize(prod, 19);
                        l_on(c)   <= '1';
                        l_bmp(c)  <= '1';
                        l_m8(c)   <= '0';
                        l_b2(c)   <= '1';
                        l_blk0(c) <= row(16 downto 3);
                        l_n(c)    <= (to_integer(row(2 downto 0)) + w + 7) / 8;
                        l_off(c)  <= '0' & row(2 downto 0) & "00";
                        st(c) <= S_BMP;
                    else
                        l_on(c) <= '0';
                        st(c)   <= S_IDLE;
                    end if;
                elsif mode(6 downto 5) = "11" and HAS_TEXT then
                    -- 1-bit bitmap (X3): as a bitmap, eight pixels a byte
                    if en(c) = '1' and inw = '1' then
                        row := resize(unsigned(sbyte(s, 4)(0 downto 0)) & unsigned(sbyte(s, 3)) &
                                      unsigned(sbyte(s, 2)), 19) + resize(prod, 19);
                        l_on(c)   <= '1';
                        l_bmp(c)  <= '1';
                        l_m8(c)   <= '0';
                        l_b1(c)   <= '1';
                        l_blk0(c) <= row(16 downto 3);
                        l_n(c)    <= (to_integer(row(2 downto 0)) + w + 7) / 8;
                        l_off(c)  <= row(2 downto 0) & "000";
                        st(c) <= S_BMP;
                    else
                        l_on(c) <= '0';
                        st(c)   <= S_IDLE;
                    end if;
                elsif mode(6 downto 5) = "10" and HAS_TEXT then
                    -- text (X3): cells of 8 layer pixels; character at base +
                    -- row * stride + column, attribute at the attribute base +
                    -- the same; scroll in layer pixels
                    if en(c) = '1' and inw = '1' then
                        rr := lyt(12 downto 3);
                        ma := resize(unsigned(sbyte(s, 4)(0 downto 0)) & unsigned(sbyte(s, 3)) &
                                     unsigned(sbyte(s, 2)), 17) + prod(16 downto 0) + resize(sx(11 downto 3), 17);
                        ea := resize(unsigned(sbyte(s, 18)(0 downto 0)) & unsigned(sbyte(s, 17)) &
                                     unsigned(sbyte(s, 16)), 17) + prod(16 downto 0) + resize(sx(11 downto 3), 17);
                        l_on(c)     <= '1';
                        l_bmp(c)    <= '0';
                        l_mrow(c)   <= ma;
                        l_astart(c) <= ea;
                        l_c0(c)     <= resize(sx(11 downto 3), 10);
                        l_py(c)     <= '0' & lyt(2 downto 0);
                        l_off(c)    <= resize(sx(2 downto 0), 6);
                        l_n(c)      <= (to_integer(sx(2 downto 0)) + wpx + 7) / 8;
                        l_curx(c)   <= unsigned(sbyte(s, 19));
                        p := unsigned(sbyte(s, 21));
                        if sbyte(s, 20) /= x"FF" and resize(unsigned(sbyte(s, 20)), 10) = rr and
                           p(2 downto 0) <= lyt(2 downto 0) and lyt(2 downto 0) <= p(5 downto 3) and
                           (blh(c) = '1' or p(6) = '0') then
                            l_cur(c) <= '1';
                        else
                            l_cur(c) <= '0';
                        end if;
                        st(c) <= S_TCELL;
                    else
                        l_on(c) <= '0';
                        st(c)   <= S_IDLE;
                    end if;
                elsif mode(6 downto 5) /= "00" then
                    -- an extended mode this build does not have (X2 without
                    -- HAS_BMP2, X3 without HAS_TEXT): nothing shown
                    l_on(c) <= '0';
                    st(c)   <= S_IDLE;
                elsif en(c) = '1' and inw = '1' and mode(1) = '1' and HAS_BMP then
                    -- bitmap: base + y * stride
                    row := resize(unsigned(sbyte(s, 4)(0 downto 0)) & unsigned(sbyte(s, 3)) &
                                  unsigned(sbyte(s, 2)), 19) + resize(prod, 19);
                    l_on(c)   <= '1';
                    l_bmp(c)  <= '1';
                    l_blk0(c) <= row(16 downto 3);
                    l_n(c)    <= (to_integer(row(2 downto 0)) + w + 7) / 8;
                    if mode(0) = '1' then
                        l_off(c) <= resize(row(2 downto 0), 6);
                    else
                        l_off(c) <= resize(row(2 downto 0) & '0', 6);
                    end if;
                    st(c) <= S_BMP;
                elsif en(c) = '1' and inw = '1' and mode(1) = '0' and HAS_TILES then
                    if mode(2) = '1' then tsz := 16; else tsz := 8; end if;
                    mw := 32 * 2 ** to_integer(unsigned(sbyte(s, 1)(1 downto 0)));
                    mh := 32 * 2 ** to_integer(unsigned(sbyte(s, 1)(3 downto 2)));
                    nb := wpx;                                  -- layer pixels
                    ly  := (resize(wy, 12) + sy) and to_unsigned(mh * tsz - 1, 12);
                    lx0 := sx and to_unsigned(mw * tsz - 1, 12);
                    l_on(c)   <= '1';
                    l_bmp(c)  <= '0';
                    l_mapw(c) <= to_unsigned(mw, 9);
                    l_tbase(c) <= unsigned(sbyte(s, 7)(0 downto 0)) & unsigned(sbyte(s, 6)) &
                                  unsigned(sbyte(s, 5));
                    if tsz = 16 then
                        l_py(c)  <= ly(3 downto 0);
                        l_tx0(c) <= lx0(11 downto 4);
                        l_off(c) <= resize(lx0(3 downto 0), 6);
                        l_n(c)   <= (to_integer(lx0(3 downto 0)) + nb + 15) / 16;
                        row := resize(unsigned(sbyte(s, 4)(0 downto 0)) & unsigned(sbyte(s, 3)) &
                                      unsigned(sbyte(s, 2)), 19) +
                               resize(ly(11 downto 4) * to_unsigned(mw * 2, 10), 19);
                    else
                        l_py(c)  <= '0' & ly(2 downto 0);
                        l_tx0(c) <= lx0(10 downto 3);
                        l_off(c) <= resize(lx0(2 downto 0), 6);
                        l_n(c)   <= (to_integer(lx0(2 downto 0)) + nb + 7) / 8;
                        row := resize(unsigned(sbyte(s, 4)(0 downto 0)) & unsigned(sbyte(s, 3)) &
                                      unsigned(sbyte(s, 2)), 19) +
                               resize(ly(10 downto 3) * to_unsigned(mw * 2, 10), 19);
                    end if;
                    l_mrow(c) <= row(16 downto 0);
                    st(c) <= S_ENTRY;
                else
                    l_on(c) <= '0';
                    st(c)   <= S_IDLE;
                end if;
            end if;

            -- start of a line: both layers stop what they were at and keep
            -- what the line starts from; the engine does their setups in the
            -- next two clocks
            if line_start = '1' then
                hv   := '0';
                wy   <= win_y;
                inw  <= in_win;
                wid  <= width;
                wrem <= 0;
                for n in 0 to 1 loop
                    pend(n)     <= '1';
                    su(n)       <= sin(n);
                    en(n)       <= enable(n);
                    blh(n)      <= bl_on(n);
                    st(n)       <= S_IDLE;
                    k(n)        <= 0;
                    words(n)    <= 0;
                    mc_valid(n) <= '0';
                    ta_valid(n) <= '0';
                    ent_half(n) <= '0';
                    req_r(n)    <= '0';
                    -- a block still to come belongs to the line that ended
                    if (waiting(n) = '1' and f_valid(n) = '0') or f_gnt(n) = '1' then
                        drop(n) <= '1';
                    else
                        drop(n) <= '0';
                    end if;
                    waiting(n) <= waiting(n) and not f_valid(n);
                    if f_gnt(n) = '1' then
                        waiting(n) <= '1';
                    end if;
                end loop;
            end if;

            -- start of a frame (X3): load the font cache if the layer is in
            -- text mode, and move the blink on
            if HAS_TEXT and frame_start = '1' then
                for n in 0 to 1 loop
                    mode := sbyte(sin(n), 0);
                    -- a load block still to come is from the last frame's load
                    if line_start = '0' and (st(n) = S_IDLE or st(n) = S_DONE) then
                        req_r(n) <= '0';
                        if (waiting(n) = '1' and f_valid(n) = '0') or f_gnt(n) = '1' then
                            drop(n) <= '1';
                        end if;
                        waiting(n) <= waiting(n) and not f_valid(n);
                        if f_gnt(n) = '1' then
                            waiting(n) <= '1';
                        end if;
                        -- and so is one that waits for the engine
                        if hv = '1' and hl = n then
                            hv := '0';
                        end if;
                    end if;
                    if mode(6 downto 5) = "10" then
                        ld_on(n)   <= '1';
                        ld_k(n)    <= (others => '0');
                        ld_blk0(n) <= unsigned(sbyte(sin(n), 7)(0 downto 0)) & unsigned(sbyte(sin(n), 6)) &
                                      unsigned(sbyte(sin(n), 5)(7 downto 3));
                    else
                        ld_on(n) <= '0';
                    end if;
                    p := unsigned(sbyte(sin(n), 22));
                    if p /= 0 and p /= bl_p(n) then
                        bl_cnt(n) <= (others => '0');
                        bl_on(n)  <= '1';
                    elsif p /= 0 then
                        if bl_cnt(n) + 1 >= p then
                            bl_cnt(n) <= (others => '0');
                            bl_on(n)  <= not bl_on(n);
                        else
                            bl_cnt(n) <= bl_cnt(n) + 1;
                        end if;
                    end if;
                    bl_p(n) <= p;
                end loop;
            end if;

            if reset = '1' then
                hv   := '0';
                pend <= "00";
                for n in 0 to 1 loop
                    st(n)     <= S_IDLE;
                    l_on(n)   <= '0';
                    req_r(n)  <= '0';
                    words(n)  <= 0;
                    ld_on(n)  <= '0';
                    bl_p(n)   <= (others => '0');
                    bl_cnt(n) <= (others => '0');
                    bl_on(n)  <= '1';
                end loop;
            end if;

            hold_v   <= hv;
            hold_l   <= hl;
            words_d  <= words;
            words_dd <= words_d;
        end if;
    end process;

end architecture;
