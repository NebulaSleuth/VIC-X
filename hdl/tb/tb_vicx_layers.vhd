-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Michael Hartman
--
-- The shared layer engine (vicx_layers) beside two vicx_layer, on the same
-- lines: random setups, window lines and widths, each side fetching from
-- its own copy of the same VRAM through a model of the block's line fetch
-- (one request at a time, two reads in flight, the layers taking turns).
-- Every clock of each line's display the two sides' pixels are compared.
-- Where either side has a pixel late (q_late) the other may not, since the
-- two do not fetch in the same clocks; late pixels are counted for each.
--
-- The setups, the CTRL bits and the width change in the clock after
-- line_start, so a side that did not take them at line_start shows it.
--
--   SLOTS     which of the 8 memory slots of a C64 cycle (4 clocks each)
--             take a read, a bit each: 114 is the MiSTer's SDRAM port
--             (slots 1, 4, 5, 6), 112 the same with the REU holding slot
--             1; 0 for a memory without slots, which takes a read SP
--             clocks after the last at the soonest
--   LAT, JIT  clocks from a grant to its block, and up to JIT more
--   IDLE      lines without display at the start of each frame (the font
--             caches load in them; both sides must be done before the
--             first text line, or they show different glyphs)
--   LINES     display lines a frame
--   MAXLATE   late pixels allowed on either side
--   ODD       tile bases at any address: a tile's row then lies across two
--             or three blocks, more than the memory's slots bring in time
--             with both layers on, so pixels come late (set MAXLATE).  A
--             row that then runs past the end of VRAM stops the simulation
--             with a range error (`o' in S_ROW), in vicx_layer as in
--             vicx_layers: SEED 3 meets one

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity tbl_mem is
    generic (
        SLOTS : natural := 114;
        LAT   : natural := 7;
        JIT   : natural := 0;
        SP    : natural := 3
    );
    port (
        clk        : in  std_logic;
        line_start : in  std_logic;
        req        : in  std_logic_vector(1 downto 0);
        addr0      : in  unsigned(13 downto 0);
        addr1      : in  unsigned(13 downto 0);
        gnt        : out std_logic_vector(1 downto 0);
        valid      : out std_logic_vector(1 downto 0);
        data       : out std_logic_vector(63 downto 0);
        nreq       : out natural
    );
end entity;

architecture sim of tbl_mem is
    signal gnt_r : std_logic_vector(1 downto 0) := "00";
    signal cnt   : natural := 0;

    -- VRAM: every byte a hash of its address
    function vbyte(a : unsigned(16 downto 0)) return std_logic_vector is
        variable t : unsigned(31 downto 0);
    begin
        t := resize(a, 32) + 12345;
        t := resize(t * to_unsigned(40503, 16), 32);
        t := t xor shift_right(t, 7);
        t := resize(t * to_unsigned(60493, 16), 32);
        t := t xor shift_right(t, 11);
        return std_logic_vector(t(15 downto 8));
    end function;
begin
    gnt  <= gnt_r;
    nreq <= cnt;

    process (clk)
        type slot_t is record
            lay : natural range 0 to 1;
            blk : unsigned(13 downto 0);
            due : natural;
        end record;
        type slots_t is array (0 to 1) of slot_t;
        variable q     : slots_t;
        variable n     : natural range 0 to 2 := 0;
        variable now   : natural := 0;
        variable last  : natural := 0;       -- the last grant
        variable ldue  : natural := 0;       -- the last block's clock
        variable pref  : natural range 0 to 1 := 0;
        variable dn    : natural range 0 to 1;
        variable lfsr  : unsigned(15 downto 0) := x"ACE1";
        variable d     : natural;
        variable a     : unsigned(13 downto 0);
        variable open_now : boolean;
    begin
        if rising_edge(clk) then
            now := now + 1;
            gnt_r <= "00";
            valid <= "00";
            -- the oldest read's block
            if n > 0 and q(0).due <= now then
                valid(q(0).lay) <= '1';
                for i in 0 to 7 loop
                    data(8 * i + 7 downto 8 * i) <= vbyte(q(0).blk & to_unsigned(i, 3));
                end loop;
                q(0) := q(1);
                n := n - 1;
            end if;
            -- a new read: the layers take turns
            if SLOTS = 0 then
                open_now := now >= last + SP;
            else
                open_now := now mod 4 = 0 and (SLOTS / 2 ** ((now / 4) mod 8)) mod 2 = 1;
            end if;
            if line_start = '0' and req /= "00" and gnt_r = "00" and n < 2 and open_now then
                if req(0) = '1' and (req(1) = '0' or pref = 0) then
                    dn := 0;
                else
                    dn := 1;
                end if;
                pref := 1 - pref;
                if dn = 0 then a := addr0; else a := addr1; end if;
                lfsr := lfsr(14 downto 0) & (lfsr(15) xor lfsr(13) xor lfsr(12) xor lfsr(10));
                d := now + LAT + (to_integer(lfsr(7 downto 0)) mod (JIT + 1));
                if d <= ldue then
                    d := ldue + 1;           -- in order, one a clock
                end if;
                ldue := d;
                q(n) := (lay => dn, blk => a, due => d);
                n := n + 1;
                last := now;
                gnt_r(dn) <= '1';
                cnt <= cnt + 1;
            end if;
        end if;
    end process;
end architecture;

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use std.env.all;

entity tb_vicx_layers is
    generic (
        SLOTS   : natural := 114;
        LAT     : natural := 7;
        JIT     : natural := 0;
        SP      : natural := 3;
        FRAMES  : natural := 24;
        IDLE    : natural := 12;
        LINES   : natural := 20;
        MAXLATE : natural := 0;
        ODD     : boolean := false;
        SEED    : positive := 1
    );
end entity;

architecture sim of tb_vicx_layers is
    constant HEAD : natural := 480;          -- clocks from line_start to the window

    signal clk         : std_logic := '0';
    signal reset       : std_logic := '1';
    signal frame_start : std_logic := '0';
    signal line_start  : std_logic := '0';
    signal enable      : std_logic_vector(1 downto 0) := "00";
    signal win_y       : unsigned(8 downto 0) := (others => '0');
    signal in_win      : std_logic := '0';
    signal width       : unsigned(8 downto 0) := to_unsigned(320, 9);
    type su_a is array (0 to 1) of std_logic_vector(183 downto 0);
    signal setup       : su_a := (others => (others => '0'));
    signal x           : unsigned(9 downto 0) := (others => '0');
    signal chk         : std_logic := '0';   -- the display: compare

    type u14_a is array (0 to 1) of unsigned(13 downto 0);
    type v8_a is array (0 to 1) of std_logic_vector(7 downto 0);

    -- two vicx_layer
    signal r_req, r_gnt, r_valid, r_busy, r_ok, r_late : std_logic_vector(1 downto 0);
    signal r_addr      : u14_a;
    signal r_data      : std_logic_vector(63 downto 0);
    signal r_idx       : v8_a;
    signal r_nreq      : natural;
    -- vicx_layers
    signal d_req, d_gnt, d_valid, d_busy, d_ok, d_late : std_logic_vector(1 downto 0);
    signal d_addr      : u14_a;
    signal d_data      : std_logic_vector(63 downto 0);
    signal d_idx       : v8_a;
    signal d_nreq      : natural;

    -- where the comparison is, for its reports
    signal at_frame, at_line : natural := 0;
    type mode_a is array (0 to 1) of std_logic_vector(7 downto 0);
    signal at_mode     : mode_a := (others => x"00");
    signal done        : boolean := false;

    signal errors      : natural := 0;
    signal shown       : natural := 0;       -- opaque pixels compared
    type n2_a is array (0 to 1) of natural;
    signal r_lates, d_lates : n2_a := (0, 0);
    signal r_busyc, d_busyc : natural := 0;  -- clocks with a layer fetching
    type bymode_t is array (0 to 255) of natural;
    signal r_bym, d_bym : bymode_t := (others => 0);     -- late pixels by mode byte
begin

    clk <= not clk after 5 ns when not done else '0';

    gen_ref : for n in 0 to 1 generate
        lay : entity work.vicx_layer
            generic map (HAS_TILES => true, HAS_BMP => true, HAS_OPQ => true,
                         HAS_HIRES => true, HAS_BMP2 => true, HAS_TEXT => true)
            port map (
                clk => clk, reset => reset,
                frame_start => frame_start, line_start => line_start, enable => enable(n),
                win_y => win_y, in_win => in_win, width => width, setup => setup(n),
                f_req => r_req(n), f_addr => r_addr(n), f_gnt => r_gnt(n),
                f_valid => r_valid(n), f_data => r_data, f_busy => r_busy(n),
                x => x, q_idx => r_idx(n), q_ok => r_ok(n), q_late => r_late(n));
    end generate;

    r_mem : entity work.tbl_mem
        generic map (SLOTS => SLOTS, LAT => LAT, JIT => JIT, SP => SP)
        port map (clk => clk, line_start => line_start, req => r_req,
                  addr0 => r_addr(0), addr1 => r_addr(1),
                  gnt => r_gnt, valid => r_valid, data => r_data, nreq => r_nreq);

    dut : entity work.vicx_layers
        generic map (HAS_TILES => true, HAS_BMP => true, HAS_OPQ => true,
                     HAS_HIRES => true, HAS_BMP2 => true, HAS_TEXT => true)
        port map (
            clk => clk, reset => reset,
            frame_start => frame_start, line_start => line_start, enable => enable,
            win_y => win_y, in_win => in_win, width => width,
            setup0 => setup(0), setup1 => setup(1),
            f_req => d_req, f_addr0 => d_addr(0), f_addr1 => d_addr(1),
            f_gnt => d_gnt, f_valid => d_valid, f_data => d_data, f_busy => d_busy,
            x => x, q_idx0 => d_idx(0), q_idx1 => d_idx(1), q_ok => d_ok, q_late => d_late);

    d_mem : entity work.tbl_mem
        generic map (SLOTS => SLOTS, LAT => LAT, JIT => JIT, SP => SP)
        port map (clk => clk, line_start => line_start, req => d_req,
                  addr0 => d_addr(0), addr1 => d_addr(1),
                  gnt => d_gnt, valid => d_valid, data => d_data, nreq => d_nreq);

    stim : process
        variable s1 : positive := SEED;
        variable s2 : positive := 7919;
        variable r  : real;
        type modes_t is array (natural range <>) of std_logic_vector(7 downto 0);
        -- bitmaps 8-bit, 4-bit, 4-bit hires; tiles 8x8 and 16x16, 4- and
        -- 8-bit, 16x16 4-bit hires; 2-bit and 1-bit bitmaps, text, each
        -- lores and hires
        constant MODES : modes_t := (x"03", x"02", x"82", x"00", x"01", x"04", x"05", x"84",
                                     x"20", x"A0", x"60", x"E0", x"40", x"41", x"C0", x"C1");
        variable fm : mode_a;
        variable wl : natural;                  -- this line's width

        impure function rnd(n : natural) return natural is     -- 0 .. n - 1
        begin
            uniform(s1, s2, r);
            return integer(floor(r * real(n))) mod n;
        end function;

        impure function a_mode return std_logic_vector is
            variable m : std_logic_vector(7 downto 0);
        begin
            if rnd(8) = 0 then
                return std_logic_vector(to_unsigned(rnd(256), 8));
            end if;
            m := MODES(rnd(MODES'length));
            if rnd(4) = 0 then m(3) := '1'; end if;    -- double width
            if rnd(2) = 0 then m(4) := '1'; end if;    -- opaque colour 0
            return m;
        end function;

        -- new setups, CTRL bits and width, for the next line
        procedure next_inputs is
            variable s : std_logic_vector(183 downto 0);
        begin
            for n in 0 to 1 loop
                for b in 0 to 22 loop
                    s(8 * b + 7 downto 8 * b) := std_logic_vector(to_unsigned(rnd(256), 8));
                end loop;
                if rnd(5) = 0 then
                    s(7 downto 0) := a_mode;
                else
                    s(7 downto 0) := fm(n);
                end if;
                s(8 * 22 + 7 downto 8 * 22) := std_logic_vector(to_unsigned(rnd(4), 8));    -- blink
                if not ODD then
                    s(8 * 5 + 3 downto 8 * 5) := "0000";       -- tile base on a row's edge
                end if;
                if rnd(3) /= 0 then
                    s(8 * 20 + 7 downto 8 * 20) := std_logic_vector(to_unsigned(rnd(48), 8));   -- cursor row
                end if;
                setup(n) <= s;
                if rnd(10) = 0 then enable(n) <= '0'; else enable(n) <= '1'; end if;
            end loop;
            width <= to_unsigned(320 + rnd(65), 9);
        end procedure;
    begin
        wait until rising_edge(clk);
        fm := (x"02", x"00");
        next_inputs;
        for i in 1 to 4 loop
            wait until rising_edge(clk);
        end loop;
        reset <= '0';
        wait until rising_edge(clk);

        for f in 1 to FRAMES loop
            at_frame <= f;
            fm(0) := a_mode;
            fm(1) := a_mode;
            for l in 0 to IDLE + LINES - 1 loop
                at_line <= l;
                if l = 0 then
                    -- the frame's first line has the frame's modes, for the font load
                    setup(0)(7 downto 0) <= fm(0);
                    setup(1)(7 downto 0) <= fm(1);
                    frame_start <= '1';
                end if;
                if l >= IDLE then
                    in_win <= '1';
                    win_y  <= to_unsigned(rnd(271), 9);
                else
                    in_win <= '0';
                end if;
                line_start <= '1';
                wait until rising_edge(clk);
                at_mode(0) <= setup(0)(7 downto 0);
                at_mode(1) <= setup(1)(7 downto 0);
                line_start  <= '0';
                frame_start <= '0';
                wl := to_integer(width);
                next_inputs;
                x <= (others => '0');
                for i in 1 to HEAD loop
                    wait until rising_edge(clk);
                end loop;
                -- the window's pixels, two clocks a half pixel; then the
                -- rest of the line
                for i in 0 to 767 loop
                    if i < 2 * wl then
                        x <= to_unsigned(i, 10);
                    end if;
                    wait until rising_edge(clk);
                    if i = 2 then chk <= '1'; end if;
                    wait until rising_edge(clk);
                    if i = 2 * wl - 1 then chk <= '0'; end if;
                end loop;
                chk <= '0';
            end loop;
        end loop;

        wait until rising_edge(clk);
        report "frames " & integer'image(FRAMES) & ", opaque pixels compared " & integer'image(shown) &
               ", requests " & integer'image(r_nreq) & " (two layers) " & integer'image(d_nreq) & " (shared)";
        report "late pixels: two layers " & integer'image(r_lates(0)) & " + " & integer'image(r_lates(1)) &
               ", shared " & integer'image(d_lates(0)) & " + " & integer'image(d_lates(1));
        report "clocks with a layer fetching: two layers " & integer'image(r_busyc) &
               ", shared " & integer'image(d_busyc);
        for m in 0 to 255 loop
            if r_bym(m) /= 0 or d_bym(m) /= 0 then
                report "  mode " & integer'image(m) & ": late two layers " & integer'image(r_bym(m)) &
                       ", shared " & integer'image(d_bym(m));
            end if;
        end loop;
        if r_nreq /= d_nreq and r_lates(0) + r_lates(1) + d_lates(0) + d_lates(1) = 0 then
            report "note: the two sides made different numbers of requests";
        end if;
        if shown < 100000 then
            report "FAIL: too few pixels shown" severity error;
            done <= true;
            wait for 1 ns;
            finish(1);
        end if;
        if r_lates(0) + r_lates(1) > MAXLATE or d_lates(0) + d_lates(1) > MAXLATE then
            report "FAIL: late pixels" severity error;
            done <= true;
            wait for 1 ns;
            finish(1);
        end if;
        if errors = 0 then
            report "PASS: VIC-X shared layer engine";
            done <= true;
            wait for 1 ns;
            finish(0);
        else
            report "FAILED: VIC-X shared layer engine, " & integer'image(errors) & " pixels differ" severity error;
            done <= true;
            wait for 1 ns;
            finish(1);
        end if;
    end process;

    check : process (clk)
        variable e : natural;
        variable sh : natural;
        variable m  : natural;
        variable rb, db : bymode_t;
    begin
        if rising_edge(clk) then
            rb := r_bym;
            db := d_bym;
            if r_busy /= "00" then r_busyc <= r_busyc + 1; end if;
            if d_busy /= "00" then d_busyc <= d_busyc + 1; end if;
            if chk = '1' then
                e  := errors;
                sh := shown;
                for n in 0 to 1 loop
                    if r_late(n) = '1' then r_lates(n) <= r_lates(n) + 1; end if;
                    if d_late(n) = '1' then d_lates(n) <= d_lates(n) + 1; end if;
                    m := to_integer(unsigned(at_mode(n)));
                    if r_late(n) = '1' then rb(m) := rb(m) + 1; end if;
                    if d_late(n) = '1' then db(m) := db(m) + 1; end if;
                    if r_late(n) = '0' and d_late(n) = '0' then
                        if r_ok(n) /= d_ok(n) or (r_ok(n) = '1' and r_idx(n) /= d_idx(n)) then
                            if e < 20 then
                                report "layer " & integer'image(n) & " frame " & integer'image(at_frame) &
                                       " line " & integer'image(at_line) & " x " & integer'image(to_integer(x)) &
                                       " mode " & integer'image(to_integer(unsigned(at_mode(n)))) &
                                       ": two layers ok " & std_logic'image(r_ok(n)) &
                                       " index " & integer'image(to_integer(unsigned(r_idx(n)))) &
                                       ", shared ok " & std_logic'image(d_ok(n)) &
                                       " index " & integer'image(to_integer(unsigned(d_idx(n))))
                                       severity warning;
                            end if;
                            e := e + 1;
                        elsif r_ok(n) = '1' then
                            sh := sh + 1;
                        end if;
                    end if;
                end loop;
                errors <= e;
                shown  <= sh;
                r_bym  <= rb;
                d_bym  <= db;
            end if;
        end if;
    end process;

end architecture;
