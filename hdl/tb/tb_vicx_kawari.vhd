-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Michael Hartman
--
-- Testbench for VIC-X v2 step 10: the Kawari front-end (CAP_FEAT bit 6,
-- notes/v2-plan.md section 8), with external VRAM and C64 RAM behind a
-- model of the SDRAM controller's VIC-X port and PAL video lines as in
-- tb_vicx_step2.  Follows the VICE fork (kw_* in src/vicx/vicx.c) and the
-- conformance tests k01-k07, whose values it reuses:
--   k01 the "VIC2" key, a wrong byte, the relock, decode only at $D02F-$D03F,
--       the two unlocks excluding each other, flags read back;
--   k02 ports A/B with IDX and the steps, the wrap at 64 KB, the overlay
--       (magic, version, CAP, variant, chip, read-only bytes, the palette
--       scaled both ways, the low-byte decode), seen again through VIC-X;
--   k03 the maths layout;
--   k04/k05 a split frame of bitmap modes 010, 100 and 011, and 80x25 text
--       with the cursor and the case bit both ways (pixels captured off
--       rgb_out), the palette mapping of VIC-II colours, vic_hidegfx and
--       vic_nobadl;
--   k06 fill, copy, backwards, C64 RAM both ways in the VIC bank, IDX
--       reading 0 when done, an operation queued behind a running one with
--       the registers of its $D03B write, copies into the overlay's palette
--       (clipped), the IRQ flag, enable and output;
--   k07 the blit (XOR, transparent) and a blit in no blit mode.
-- With KW false the block is built without the front-end: CAP_FEAT bit 6
-- reads 0, the key does nothing, the kw_* outputs stay low and vic_hidegfx
-- follows vic_nobadl.
-- Run with hdl/run_sim.sh; prints PASS or the failures and exits 1.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use std.env.all;
use work.vicx_pkg.all;

entity tb_vicx_kawari is
    generic (
        KW  : boolean := true;      -- build the Kawari front-end (CAP_FEAT bit 6)
        LSHARED : boolean := false; -- both layers from the shared engine (vicx_layers)
        GAP : natural := 64         -- clocks per CPU access (two C64 cycles)
    );
end entity;

architecture sim of tb_vicx_kawari is

    constant LINE_CLK : natural := 63 * 32;
    constant LINE_PIX : natural := LINE_CLK / 4;
    constant LINES    : natural := 312;
    constant WX       : natural := 120;     -- first window pixel in the line

    function feat_of(k : boolean) return std_logic_vector is
    begin
        if k then return x"4A"; end if;    -- bitmaps, DMA (+ Kawari)
        return x"0A";
    end function;
    constant FEAT : std_logic_vector(7 downto 0) := feat_of(KW);

    -- C64 RAM ($0000-$FFFF) and VRAM ($100000-$11FFFF) as the port sees them
    type mem_pt is protected
        impure function get(a : natural) return natural;
        procedure put(a : natural; v : natural);
    end protected;

    type mem_pt is protected body
        type c64_t  is array (0 to 65535) of natural range 0 to 255;
        type vram_t is array (0 to 131071) of natural range 0 to 255;
        variable c64  : c64_t := (others => 0);
        variable vram : vram_t := (others => 0);
        impure function get(a : natural) return natural is
        begin
            if a < 65536 then
                return c64(a);
            elsif a >= 16#100000# and a < 16#120000# then
                return vram(a - 16#100000#);
            end if;
            return 16#EE#;
        end function;
        procedure put(a : natural; v : natural) is
        begin
            if a < 65536 then
                c64(a) := v;
            elsif a >= 16#100000# and a < 16#120000# then
                vram(a - 16#100000#) := v;
            end if;
        end procedure;
    end protected body;

    -- the window as shown: 200 lines of 640 half pixels
    type scr_pt is protected
        procedure set(y, hx : natural; v : natural);
        impure function get(y, hx : natural) return natural;
    end protected;

    type scr_pt is protected body
        type scr_t is array (0 to 200 * 640 - 1) of natural;
        variable s : scr_t := (others => 0);
        procedure set(y, hx : natural; v : natural) is
        begin
            s(y * 640 + hx) := v;
        end procedure;
        impure function get(y, hx : natural) return natural is
        begin
            return s(y * 640 + hx);
        end function;
    end protected body;

    shared variable mem : mem_pt;
    shared variable scr : scr_pt;

    signal clk       : std_logic := '0';
    signal reset     : std_logic := '0';
    signal vic_cs    : std_logic := '0';
    signal cpu_addr  : std_logic_vector(9 downto 0) := (others => '0');
    signal cpu_din   : std_logic_vector(7 downto 0) := (others => '0');
    signal cpu_wr    : std_logic := '0';
    signal cpu_rd    : std_logic := '0';
    signal claim     : std_logic;
    signal cpu_dout  : std_logic_vector(7 downto 0);
    signal irq       : std_logic;
    signal stock     : rgb_array;
    signal frame_st  : std_logic := '0';
    signal line_st   : std_logic := '0';
    signal pix_ce    : std_logic := '0';
    signal raster_y  : std_logic_vector(8 downto 0) := (others => '0');
    signal vic_idx   : std_logic_vector(3 downto 0) := (others => '0');
    signal vic_rgb   : std_logic_vector(23 downto 0) := (others => '0');
    signal vic_bg    : std_logic := '0';
    signal vic_win   : std_logic := '0';
    signal rgb_out   : std_logic_vector(23 downto 0);
    signal lay_late  : std_logic;
    signal nobadl_o  : std_logic;
    signal hidegfx_o : std_logic;
    signal kw_unl_o  : std_logic;
    signal kw_irqf_o : std_logic;
    signal kw_irqe_o : std_logic;
    signal vic_bank  : std_logic_vector(1 downto 0) := "00";
    signal cpu_halt  : std_logic;
    signal halted    : boolean := false;    -- cpu_halt seen since cleared
    signal halt_clr  : boolean := false;

    signal vx_req, vx_we, vx_ack, vx_rvalid, vx_miss : std_logic := '0';
    signal vx_addr   : std_logic_vector(24 downto 0);
    signal vx_din    : std_logic_vector(15 downto 0);
    signal vx_be     : std_logic_vector(1 downto 0);
    signal vx_rdata  : std_logic_vector(63 downto 0) := (others => '0');
    signal misses    : natural := 0;
    signal lates     : natural := 0;

    signal cap       : boolean := false;    -- capture the window's pixels
    signal done      : boolean := false;

    function hex(v : std_logic_vector) return string is
        constant digits : string(1 to 16) := "0123456789ABCDEF";
        variable r : string(1 to v'length / 4);
        variable x : std_logic_vector(v'length - 1 downto 0) := v;
    begin
        for i in r'range loop
            r(i) := digits(to_integer(unsigned(x(x'left - (i - 1) * 4 downto x'left - (i - 1) * 4 - 3))) + 1);
        end loop;
        return r;
    end function;

    function h(n : natural; d : natural) return string is
    begin
        return hex(std_logic_vector(to_unsigned(n, 4 * d)));
    end function;

    -- a stock palette that is easy to recognise: entry i = $i0, $i1, $i2
    function stock_of(i : natural) return std_logic_vector is
    begin
        return std_logic_vector(to_unsigned(i * 16, 8)) &
               std_logic_vector(to_unsigned(i * 16 + 1, 8)) &
               std_logic_vector(to_unsigned(i * 16 + 2, 8));
    end function;

begin

    clk <= not clk after 5 ns when not done;

    stock_init : for i in 0 to 15 generate
        stock(i) <= stock_of(i);
    end generate;

    dut : entity work.vicx
        generic map (VRAM_BITS => 17, CAP_SPR => 0, CAP_SPRLINE => 0, CAP_FEAT => FEAT,
                     CAP_BLIT => x"3F", CAP_FEAT2 => x"FF", EXT_VRAM => true,
                     LAYER_SHARED => LSHARED)
        port map (
            clk => clk, reset => reset,
            vic_cs => vic_cs, cpu_addr => cpu_addr, cpu_din => cpu_din,
            cpu_wr => cpu_wr, cpu_rd => cpu_rd, claim => claim,
            cpu_dout => cpu_dout, irq => irq,
            xram_mb => x"00", stock_rgb => stock,
            frame_start => frame_st, line_start => line_st,
            vic_idx => vic_idx, vic_rgb => vic_rgb,
            pix_ce => pix_ce, raster_y => raster_y, vic_bg => vic_bg, vic_win => vic_win,
            rgb_out => rgb_out, lay_late => lay_late, vic_nobadl => nobadl_o,
            vic_hidegfx => hidegfx_o, kw_unlocked => kw_unl_o,
            kw_irq_flag => kw_irqf_o, kw_irq_en => kw_irqe_o, vic_bank => vic_bank,
            vx_req => vx_req, vx_we => vx_we, vx_addr => vx_addr, vx_din => vx_din,
            vx_be => vx_be, vx_ack => vx_ack, vx_rdata => vx_rdata,
            vx_rvalid => vx_rvalid, vx_miss => vx_miss, cpu_halt => cpu_halt);

    -- the SDRAM controller's VIC-X port (see tb_vicx_step2)
    mem_model : process (clk)
        variable cnt   : natural := 0;
        type tq_t is array (0 to 3) of integer;
        type bq_t is array (0 to 3) of std_logic_vector(63 downto 0);
        variable tq    : tq_t := (others => -1);
        variable bq    : bq_t;
        variable a     : natural;
        variable slot  : natural;
        variable blk   : std_logic_vector(63 downto 0);
    begin
        if rising_edge(clk) then
            vx_ack    <= '0';
            vx_rvalid <= '0';
            for k in 0 to 3 loop
                if tq(k) >= 0 then
                    tq(k) := tq(k) + 1;
                    if tq(k) = 5 then
                        vx_rdata  <= bq(k);
                        vx_rvalid <= '1';
                        tq(k) := -1;
                    end if;
                end if;
            end loop;
            slot := (cnt / 4) mod 8;
            if cnt mod 4 = 0 and vx_req = '1' and
               (slot = 1 or slot = 4 or slot = 5 or slot = 6) then
                a := to_integer(unsigned(vx_addr));
                vx_ack <= '1';
                if vx_we = '1' then
                    for ln in 0 to 1 loop
                        if vx_be(ln) = '1' then
                            mem.put((a / 2) * 2 + ln, to_integer(unsigned(vx_din(8 * ln + 7 downto 8 * ln))));
                        end if;
                    end loop;
                else
                    for n in 0 to 7 loop
                        blk(8 * n + 7 downto 8 * n) := std_logic_vector(to_unsigned(mem.get((a / 8) * 8 + n), 8));
                    end loop;
                    for k in 0 to 3 loop
                        if tq(k) < 0 then
                            tq(k) := 0;
                            bq(k) := blk;
                            exit;
                        end if;
                    end loop;
                end if;
            end if;
            cnt := cnt + 1;
        end if;
    end process;

    -- video: PAL lines, a pixel every 4 clocks; VIC-II colour 6 (all
    -- background) in the window, 1 outside; the window's pixels captured,
    -- both halves (the second two clocks after the first), while cap is set
    video : process
        variable px, ln, ph : natural := 0;
        variable c1, c2     : natural := 0;
        variable cy, cx     : natural := 0;
        variable idx        : natural;
        variable in_win     : boolean;
    begin
        wait until rising_edge(clk);
        if lay_late = '1' then
            lates <= lates + 1;
        end if;
        if c1 > 0 then
            c1 := c1 - 1;
            if c1 = 0 and cap then
                scr.set(cy, 2 * cx, to_integer(unsigned(rgb_out)));
            end if;
        end if;
        if c2 > 0 then
            c2 := c2 - 1;
            if c2 = 0 and cap then
                scr.set(cy, 2 * cx + 1, to_integer(unsigned(rgb_out)));
            end if;
        end if;
        if pix_ce = '1' and vic_win = '1' then
            cy := to_integer(unsigned(raster_y)) - 51;
            cx := px - WX;
            c1 := 1;
            c2 := 3;
        end if;

        line_st  <= '0';
        frame_st <= '0';
        pix_ce   <= '0';
        ph := ph + 1;
        if ph = 4 then
            ph := 0;
            px := px + 1;
            if px = LINE_PIX then
                px := 0;
                ln := (ln + 1) mod LINES;
            end if;
        end if;
        if ph = 0 then
            pix_ce <= '1';
            if px = 0 then
                line_st  <= '1';
                raster_y <= std_logic_vector(to_unsigned(ln, 9));
                if ln = 0 then
                    frame_st <= '1';
                end if;
            end if;
            in_win := ln >= 51 and ln < 251 and px >= WX and px < WX + 320;
            if in_win then
                idx := 6;
                vic_win <= '1';
                vic_bg  <= '1';
            else
                idx := 1;
                vic_win <= '0';
                vic_bg  <= '0';
            end if;
            vic_idx <= std_logic_vector(to_unsigned(idx, 4));
            vic_rgb <= stock_of(idx);
        end if;
    end process;

    count : process (clk)
    begin
        if rising_edge(clk) then
            if vx_miss = '1' then
                misses <= misses + 1;
            end if;
            if halt_clr then
                halted <= false;
            elsif cpu_halt = '1' then
                halted <= true;
            end if;
        end if;
    end process;

    stim : process
        variable errors : natural := 0;
        variable v      : std_logic_vector(7 downto 0);
        variable o      : std_logic;

        procedure idle(n : natural) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
        end procedure;

        procedure fail(msg : string) is
        begin
            report "FAIL: " & msg severity error;
            errors := errors + 1;
        end procedure;

        procedure wr(addr : natural; val : natural; g : natural := 0) is
        begin
            cpu_addr <= std_logic_vector(to_unsigned(addr mod 1024, 10));
            cpu_din  <= std_logic_vector(to_unsigned(val mod 256, 8));
            vic_cs   <= '1';
            cpu_wr   <= '1';
            wait until rising_edge(clk);
            cpu_wr   <= '0';
            vic_cs   <= '0';
            if g = 0 then idle(GAP - 1); else idle(g - 1); end if;
        end procedure;

        procedure rd(addr : natural; val : out std_logic_vector(7 downto 0); owned : out std_logic) is
        begin
            cpu_addr <= std_logic_vector(to_unsigned(addr mod 1024, 10));
            vic_cs   <= '1';
            cpu_rd   <= '1';
            wait for 1 ns;
            owned    := claim;
            wait until rising_edge(clk);
            cpu_rd   <= '0';
            vic_cs   <= '0';
            idle(3);
            val      := cpu_dout;
            idle(GAP - 4);
        end procedure;

        procedure expect(addr : natural; want : natural; what : string) is
            variable rv : std_logic_vector(7 downto 0);
            variable ro : std_logic;
        begin
            rd(addr, rv, ro);
            if ro /= '1' then
                fail(what & ": $" & h(addr, 4) & " not claimed");
            elsif is_x(rv) then
                fail(what & ": read undefined bits");
            elsif to_integer(unsigned(rv)) /= want then
                fail(what & ": $" & h(addr, 4) & " read $" & hex(rv) & ", want $" & h(want, 2));
            end if;
        end procedure;

        procedure expect_free(addr : natural; what : string) is
            variable rv : std_logic_vector(7 downto 0);
            variable ro : std_logic;
        begin
            rd(addr, rv, ro);
            if ro /= '0' then
                fail(what & ": $" & h(addr, 4) & " claimed");
            end if;
        end procedure;

        procedure check(c : boolean; what : string) is
        begin
            if not c then
                fail(what);
            end if;
        end procedure;

        procedure vicx_unlock is
        begin
            wr(16#D06F#, 16#56#); wr(16#D06F#, 16#58#); wr(16#D06F#, 16#21#);
        end procedure;

        procedure vicx_lock is
        begin
            wr(16#D06F#, 0);
        end procedure;

        procedure kw_key is
        begin
            wr(16#D03F#, 86); wr(16#D03F#, 73); wr(16#D03F#, 67); wr(16#D03F#, 50);
        end procedure;

        -- Kawari registers
        constant OP1_HI : natural := 16#D02F#;
        constant OP1_LO : natural := 16#D030#;
        constant OP2_HI : natural := 16#D031#;
        constant OP2_LO : natural := 16#D032#;
        constant OPER   : natural := 16#D033#;
        constant SPI    : natural := 16#D034#;
        constant IDX_A  : natural := 16#D035#;
        constant IDX_B  : natural := 16#D036#;
        constant VMODE1 : natural := 16#D037#;
        constant VMODE2 : natural := 16#D038#;
        constant A_LO   : natural := 16#D039#;
        constant A_HI   : natural := 16#D03A#;
        constant A_VAL  : natural := 16#D03B#;
        constant B_LO   : natural := 16#D03C#;
        constant B_HI   : natural := 16#D03D#;
        constant B_VAL  : natural := 16#D03E#;
        constant FLAGS  : natural := 16#D03F#;
        constant F_INC_A : natural := 1;
        constant F_INC_B : natural := 4;
        constant F_DEC_B : natural := 8;
        constant F_DMA   : natural := 15;
        constant F_OVL   : natural := 16#20#;

        procedure seta(a : natural) is
        begin
            wr(A_LO, a mod 256);
            wr(A_HI, a / 256);
        end procedure;

        procedure setb(a : natural) is
        begin
            wr(B_LO, a mod 256);
            wr(B_HI, a / 256);
        end procedure;

        procedure len(n : natural) is
        begin
            wr(IDX_A, n mod 256);
            wr(IDX_B, n / 256);
        end procedure;

        -- a DMA operation's end: IDX A and B read 0
        procedure waitdone(what : string) is
            variable ra, rb : std_logic_vector(7 downto 0);
            variable k : natural := 0;
        begin
            loop
                rd(IDX_A, ra, o);
                rd(IDX_B, rb, o);
                exit when (ra or rb) = x"00" or k = 2000;
                k := k + 1;
            end loop;
            check(k < 2000, what & ": never done");
        end procedure;

        -- a VRAM byte through port A, then the flags back to DMA
        procedure peekv(a : natural; want : natural; what : string) is
        begin
            wr(FLAGS, 0);
            seta(a);
            expect(A_VAL, want, what);
            wr(FLAGS, F_DMA);
        end procedure;

        procedure vpoke(a : natural; val : natural) is
        begin
            seta(a);
            wr(A_VAL, val);
        end procedure;

        -- the maths: operands, operator, the result highest byte first
        procedure ops(a, b : natural) is
        begin
            wr(OP1_HI, a / 256); wr(OP1_LO, a mod 256);
            wr(OP2_HI, b / 256); wr(OP2_LO, b mod 256);
        end procedure;

        procedure result(r : std_logic_vector(31 downto 0); what : string) is
        begin
            expect(OP1_HI, to_integer(unsigned(r(31 downto 24))), what & " byte 3");
            expect(OP1_LO, to_integer(unsigned(r(23 downto 16))), what & " byte 2");
            expect(OP2_HI, to_integer(unsigned(r(15 downto 8))), what & " byte 1");
            expect(OP2_LO, to_integer(unsigned(r(7 downto 0))), what & " byte 0");
        end procedure;

        procedure wait_frame is
        begin
            wait until rising_edge(clk) and frame_st = '1';
        end procedure;

        procedure wait_line(l : natural) is
        begin
            wait until rising_edge(clk) and line_st = '1' and to_integer(unsigned(raster_y)) = l;
        end procedure;

        -- a captured half pixel (hx 0-639, window line y)
        procedure chk_px(hx, y : natural; want : natural; what : string) is
            variable g : natural;
        begin
            g := scr.get(y, hx);
            if g /= want then
                fail(what & ": half pixel " & integer'image(hx) & ", line " & integer'image(y) &
                     " is $" & h(g, 6) & ", want $" & h(want, 6));
            end if;
        end procedure;

        -- a border pixel (VIC-II colour 1) on line 30
        procedure chk_border(want : natural; what : string) is
        begin
            wait_line(30);
            idle(40);
            if to_integer(unsigned(rgb_out)) /= want then
                fail(what & ": border $" & hex(rgb_out) & ", want $" & h(want, 6));
            end if;
        end procedure;

        -- vic_hidegfx and vic_nobadl on a window line
        procedure chk_lines(hide, nobadl : std_logic; what : string) is
        begin
            wait_line(100);
            idle(4);
            if hidegfx_o /= hide or nobadl_o /= nobadl then
                fail(what & ": vic_hidegfx " & std_logic'image(hidegfx_o) & ", vic_nobadl " &
                     std_logic'image(nobadl_o));
            end if;
        end procedure;

        procedure pal_byte(val : natural) is
        begin
            wr(A_VAL, val);
        end procedure;

        constant RED    : natural := 16#FF0000#;
        constant GREEN  : natural := 16#00FF00#;
        constant BLUE   : natural := 16#0000FF#;
        constant YELLOW : natural := 16#FFFF00#;
        constant BLACK  : natural := 16#000000#;
        type pal8_t is array (0 to 31) of natural;
        constant PAL8 : pal8_t := (0, 0, 0, 0,   63, 0, 0, 0,   0, 63, 0, 0,   0, 0, 63, 0,
                                   63, 63, 0, 0, 0, 0, 63, 0,   0, 63, 0, 0,   63, 63, 0, 0);
    begin
        reset <= '1';
        idle(4);
        reset <= '0';
        idle(2700);                             -- the register-space (and overlay) sweep

        if not KW then
            -- without the front-end: CAP_FEAT bit 6 clear, the key does nothing
            vicx_unlock;
            expect(16#D047#, 16#8A#, "CAP_FEAT without the front-end");
            vicx_lock;
            kw_key;
            expect_free(VMODE1, "no front-end: $D037");
            expect_free(FLAGS, "no front-end: $D03F");
            check(kw_unl_o = '0' and kw_irqf_o = '0' and kw_irqe_o = '0', "no front-end: kw_* outputs low");
            wr(16#D01A#, 16#10#);
            check(kw_irqe_o = '0' and irq = '0', "no front-end: $D01A bit 4 not taken");
            -- vic_hidegfx is vic_nobadl
            vicx_unlock;
            chk_lines('0', '0', "no front-end, CTRL 0");
            wr(16#D048#, 16#20#);
            chk_lines('1', '1', "no front-end, CTRL bit 5");
            wr(16#D048#, 0);
            chk_lines('0', '0', "no front-end, CTRL bit 5 cleared");
            vicx_lock;
        else
            -------------------------------------------------------------------
            -- k01: unlock, lock, decode, exclusivity
            vicx_unlock;
            expect(16#D047#, 16#CA#, "k01 CAP_FEAT bit 6");
            -- X8 alone: vic_hidegfx follows vic_nobadl outside Kawari mode
            wr(16#D048#, 16#20#);
            chk_lines('1', '1', "k01 CTRL bit 5 with the front-end");
            wr(16#D048#, 0);
            chk_lines('0', '0', "k01 CTRL 0 with the front-end");
            vicx_lock;
            expect_free(VMODE1, "k01 locked $D037");
            expect_free(OP1_HI, "k01 locked $D02F");
            wr(FLAGS, 86); wr(FLAGS, 73); wr(FLAGS, 99); wr(FLAGS, 67); wr(FLAGS, 50);
            expect_free(VMODE1, "k01 a wrong byte restarts the key");
            check(kw_unl_o = '0', "k01 kw_unlocked after a wrong key");
            wr(FLAGS, 86); wr(FLAGS, 86); wr(FLAGS, 73); wr(FLAGS, 67); wr(FLAGS, 50);
            check(kw_unl_o = '1', "k01 kw_unlocked after the key");
            wr(FLAGS, 0);
            expect(FLAGS, 0, "k01 detection: $D03F reads 0");
            expect(VMODE1, 0, "k01 VIDEO_MODE1 after reset");
            wr(FLAGS, 16#7F#);
            expect(FLAGS, 16#6F#, "k01 flags without bits 4 and 7");
            wr(FLAGS, 0);
            wr(VMODE2, 16#5A#);
            expect(VMODE2, 16#5A#, "k01 VIDEO_MODE2 reads back");
            wr(VMODE2, 0);
            expect(SPI, 16#20#, "k01 SPI status");
            wr(16#D077#, 16#A5#);                   -- a mirror of $D037: stock
            expect_free(16#D077#, "k01 mirror $D077");
            expect_free(16#D12F#, "k01 mirror $D12F");
            expect(VMODE1, 0, "k01 no decode at the mirror");
            wr(16#D000#, 16#12#);
            vicx_unlock;                            -- refused while Kawari is unlocked
            expect_free(16#D040#, "k01 VIC-X key refused");
            wr(FLAGS, 16#80#);                      -- relock
            expect_free(VMODE1, "k01 relocked");
            check(kw_unl_o = '0', "k01 kw_unlocked after the relock");
            vicx_unlock;
            expect(16#D040#, 16#56#, "k01 VIC-X unlocks after the relock");
            kw_key;                                 -- refused while VIC-X is unlocked
            check(kw_unl_o = '0', "k01 Kawari key refused while VIC-X is unlocked");
            vicx_lock;
            expect_free(VMODE1, "k01 still locked");
            kw_key;
            expect(VMODE1, 0, "k01 unlocks once VIC-X is locked");

            -------------------------------------------------------------------
            -- k02: ports and the overlay
            seta(16#1234#);
            wr(FLAGS, F_INC_A);
            wr(A_VAL, 16#11#); wr(A_VAL, 16#22#); wr(A_VAL, 16#33#);
            expect(A_LO, 16#37#, "k02 port A increments");
            expect(A_HI, 16#12#, "k02 port A high byte");
            setb(16#1236#);
            wr(FLAGS, F_DEC_B);
            expect(B_VAL, 16#33#, "k02 port B down 1");
            expect(B_VAL, 16#22#, "k02 port B down 2");
            expect(B_VAL, 16#11#, "k02 port B down 3");
            expect(B_LO, 16#33#, "k02 port B decrements");
            wr(FLAGS, 0);
            wr(A_LO, 16#35#);
            expect(A_VAL, 16#22#, "k02 function 0");
            expect(A_VAL, 16#22#, "k02 function 0 again");
            expect(A_LO, 16#35#, "k02 function 0: no step");
            wr(A_LO, 16#34#);
            wr(IDX_A, 2);
            expect(A_VAL, 16#33#, "k02 IDX: address + 2");
            expect(A_LO, 16#34#, "k02 IDX: address kept");
            wr(FLAGS, F_INC_A);
            expect(A_VAL, 16#33#, "k02 IDX with a step");
            expect(A_LO, 16#35#, "k02 IDX with a step: address + 1");
            expect(IDX_A, 2, "k02 IDX kept");
            wr(IDX_A, 0);
            wr(A_LO, 16#FF#); wr(A_HI, 16#FF#);
            wr(A_VAL, 16#5A#);
            expect(A_LO, 0, "k02 wrap at 64 KB, low");
            expect(A_HI, 0, "k02 wrap at 64 KB, high");
            -- address + IDX wraps at 64 KB too
            wr(FLAGS, 0);
            seta(16#FFFF#);
            wr(IDX_A, 3);
            wr(A_VAL, 16#77#);                      -- at $0002
            wr(IDX_A, 0);
            seta(2);
            expect(A_VAL, 16#77#, "k02 address + IDX wraps at 64 KB");
            -- port B in function 3: no write, no step
            setb(16#1234#);
            wr(FLAGS, 16#0C#);
            wr(B_VAL, 16#99#);
            expect(B_VAL, 16#11#, "k02 port B function 3: no write");
            expect(B_LO, 16#34#, "k02 port B function 3: no step");
            -- the overlay
            wr(FLAGS, F_OVL);
            seta(0);
            expect(A_VAL, 86, "k02 overlay magic 0");
            wr(A_LO, 3);
            expect(A_VAL, 50, "k02 overlay magic 3");
            wr(A_LO, 16#83#);
            expect(A_VAL, 1, "k02 version major");
            wr(A_LO, 16#84#);
            expect(A_VAL, 16, "k02 version minor");
            wr(A_LO, 16#87#);
            expect(A_VAL, 16#8A#, "k02 CAP_LO");
            wr(A_LO, 16#88#);
            expect(A_VAL, 0, "k02 CAP_HI");
            wr(A_LO, 16#90#);
            expect(A_VAL, 16#56#, "k02 variant V");
            wr(A_LO, 16#93#);
            expect(A_VAL, 16#58#, "k02 variant X");
            wr(A_LO, 16#94#);
            expect(A_VAL, 16#32#, "k02 variant 2");
            wr(A_LO, 16#95#);
            expect(A_VAL, 0, "k02 variant NUL");
            wr(A_VAL, 16#41#);
            expect(A_VAL, 0, "k02 variant read-only");
            wr(A_LO, 16#1F#);
            expect(A_VAL, 1, "k02 chip: PAL");
            wr(A_VAL, 0);
            expect(A_VAL, 1, "k02 chip read-only");
            wr(A_LO, 16#A0#);
            wr(A_VAL, 16#2B#);
            expect(A_VAL, 16#2B#, "k02 a stored byte");
            wr(A_LO, 16#44#);                       -- palette entry 1
            wr(FLAGS, F_OVL + F_INC_A);
            wr(A_VAL, 16#FF#); wr(A_VAL, 32); wr(A_VAL, 1); wr(A_VAL, 16#77#);
            wr(FLAGS, F_OVL);
            wr(A_LO, 16#44#);
            expect(A_VAL, 63, "k02 palette R (6 bits)");
            wr(A_HI, 16#80#);                       -- the low byte decodes
            wr(A_LO, 16#45#);
            expect(A_VAL, 32, "k02 palette G, high byte $80");
            wr(A_LO, 16#46#);
            expect(A_VAL, 1, "k02 palette B");
            wr(A_LO, 16#47#);
            expect(A_VAL, 16#77#, "k02 palette spare");
            setb(16#9945#);                         -- port B reaches it too
            expect(B_VAL, 32, "k02 overlay through port B");
            wr(FLAGS, 0);
            seta(16#8000#);
            wr(A_VAL, 16#C3#);                      -- VMEM $8000 untouched
            -- through VIC-X: the same VRAM, and the palette in 8 bits
            wr(FLAGS, 16#80#);
            vicx_unlock;
            wr(16#D04C#, 16#34#); wr(16#D04D#, 16#12#); wr(16#D04E#, 8);
            expect(16#D04F#, 16#11#, "k02 VIC-X sees $1234");
            expect(16#D04F#, 16#22#, "k02 VIC-X sees $1235");
            expect(16#D04F#, 16#33#, "k02 VIC-X sees $1236");
            wr(16#D04C#, 16#FF#); wr(16#D04D#, 16#FF#); wr(16#D04E#, 0);
            expect(16#D04F#, 16#5A#, "k02 VIC-X sees $FFFF");
            wr(16#D04C#, 16#00#); wr(16#D04D#, 16#80#); wr(16#D04E#, 0);
            expect(16#D04F#, 16#C3#, "k02 VIC-X sees $8000");
            wr(16#D04C#, 16#04#); wr(16#D04D#, 16#00#); wr(16#D04E#, 8 + 2);
            expect(16#D04F#, 16#FF#, "k02 palette 63 -> 255");
            expect(16#D04F#, 16#82#, "k02 palette 32 -> 130");
            expect(16#D04F#, 16#04#, "k02 palette 1 -> 4");
            vicx_lock;
            kw_key;

            -------------------------------------------------------------------
            -- k03: maths
            ops(16#FFFF#, 16#FFFF#); wr(OPER, 0);
            result(x"FFFE0001", "k03 UMULT");
            expect(OPER, 0, "k03 UMULT flags");
            ops(16#8001#, 16#7FFF#); wr(OPER, 2);
            result(x"C000FFFF", "k03 SMULT");
            ops(1000, 7); wr(OPER, 1);
            result(x"0006008E", "k03 UDIV");
            ops(16#FC18#, 7); wr(OPER, 3);
            result(x"FFFAFF72", "k03 SDIV");
            ops(1234, 0); wr(OPER, 1);
            expect(OPER, 1, "k03 divide by zero");
            ops(3, 4); wr(OPER, 4);
            expect(OPER, 1, "k03 reserved operator");
            wr(OPER, 0);
            result(x"0000000C", "k03 3 x 4");
            expect(OPER, 0, "k03 flag cleared");

            -------------------------------------------------------------------
            -- k04: bitmap modes, split mid-frame
            -- VIC-II colours through palette entries 0-15 in Kawari mode
            chk_border(16#FF8204#, "k04 border: entry 1 as k02 wrote it");
            wr(FLAGS, F_DMA);
            seta(0); setb(16#12#); len(160);        -- 320x200x16 row 0: pixels 1, 2
            wr(A_VAL, 4);
            waitdone("k04 fill row 0");
            seta(160); setb(0); len(160);           -- row 1: zeros
            wr(A_VAL, 4);
            waitdone("k04 fill row 1");
            seta(16#9D60#); setb(16#34#); len(80);  -- 160x200x16, window line 94
            wr(A_VAL, 4);
            waitdone("k04 fill 160-wide row");
            seta(16#DD20#); setb(16#34#); len(160); -- 640x200x4, window line 149
            wr(A_VAL, 4);
            waitdone("k04 fill 640-wide row");
            wr(FLAGS, F_OVL + F_INC_A);
            seta(16#40#);
            for i in 0 to 31 loop
                wr(A_VAL, PAL8(i));
            end loop;
            wr(FLAGS, 0);
            wait_frame;
            cap <= true;
            wr(VMODE1, 16#50#);                     -- hires, 320x200x16
            wr(VMODE2, 0);
            wait_line(141);
            wr(VMODE1, 16#90#);                     -- 160x200x16, base 2 x 16 KB
            wr(VMODE2, 2);
            wait_line(191);
            wr(VMODE1, 16#70#);                     -- 640x200x4, base $8000, group 1
            wr(VMODE2, 16#11#);
            wait_frame;
            cap <= false;
            chk_px(0, 0, RED, "k04 010 pixel 0");
            chk_px(1, 0, RED, "k04 010 pixel 0, second half");
            chk_px(2, 0, GREEN, "k04 010 pixel 1");
            chk_px(4, 0, RED, "k04 010 pixel 2");
            chk_px(0, 1, BLACK, "k04 010 colour 0 opaque");
            chk_px(0, 94, BLUE, "k04 100 pixel 0");
            chk_px(3, 94, BLUE, "k04 100 pixel 1 (double width)");
            chk_px(4, 94, YELLOW, "k04 100 pixel 2");
            chk_px(7, 94, YELLOW, "k04 100 pixel 3");
            chk_px(0, 149, YELLOW, "k04 011 half pixel 0");
            chk_px(1, 149, YELLOW, "k04 011 half pixel 1");
            chk_px(2, 149, BLUE, "k04 011 half pixel 2");
            chk_px(3, 149, YELLOW, "k04 011 half pixel 3");
            chk_lines('1', '1', "k04 hires line");
            wr(VMODE1, 16#78#);                     -- bit 3: badlines allowed
            chk_lines('1', '0', "k04 hires line with badlines");
            wr(VMODE1, 16#30#);                     -- 001: undocumented, no layer
            chk_lines('1', '1', "k04 mode 001");
            wr(VMODE1, 0);
            chk_lines('0', '0', "k04 hires off");

            -------------------------------------------------------------------
            -- k05: 80x25 text, characters $0000, matrix $1000, attributes $1800
            wr(FLAGS, F_DMA);
            seta(0); setb(0); len(16#2000#);        -- clear 8 KB
            wr(A_VAL, 4);
            waitdone("k05 clear");
            wr(FLAGS, 0);
            vpoke(16#0008#, 16#80#);                -- character 1, line 0, first set
            vpoke(16#0808#, 16#FF#);                -- second set
            vpoke(16#1000#, 1); vpoke(16#1001#, 1); vpoke(16#1003#, 1);
            vpoke(16#1800#, 16#01#);                -- red
            vpoke(16#1801#, 16#81#);                -- red, second set
            vpoke(16#1802#, 16#01#);
            vpoke(16#1803#, 16#41#);                -- reversed
            wr(FLAGS, F_OVL + F_INC_A);
            seta(16#44#);
            wr(A_VAL, 63); wr(A_VAL, 0); wr(A_VAL, 0);  -- 1 red
            seta(16#54#);
            wr(A_VAL, 0); wr(A_VAL, 63); wr(A_VAL, 0);  -- 5 green
            seta(16#85#);
            wr(A_VAL, 16#02#); wr(A_VAL, 16#10#);   -- the cursor at $1002: cell 2
            wr(FLAGS, 0);
            wr(16#D021#, 5);
            wr(16#D018#, 16#02#);                   -- lower case: the sets swap
            wr(VMODE1, 16);
            wr(VMODE2, 16#32#);
            wait_frame;                             -- the font loads here
            cap <= true;
            wait_frame;
            cap <= false;
            chk_px(0, 0, RED, "k05 cell 0 (swapped: $FF)");
            chk_px(1, 0, RED, "k05 cell 0 pixel 1");
            chk_px(7, 0, RED, "k05 cell 0 pixel 7");
            chk_px(8, 0, RED, "k05 cell 1 (swapped: $80)");
            chk_px(9, 0, GREEN, "k05 cell 1 pixel 1");
            chk_px(16, 0, RED, "k05 cursor line 0");
            chk_px(16, 1, RED, "k05 cursor line 1");
            chk_px(23, 6, RED, "k05 cursor line 6");
            chk_px(24, 1, RED, "k05 cell 3 reversed");
            chk_px(0, 1, GREEN, "k05 background $D021");
            chk_px(0, 10, GREEN, "k05 row 1");
            chk_px(639, 0, GREEN, "k05 column 79");
            wr(16#D018#, 0);                        -- upper case: as stored
            wait_frame;
            cap <= true;
            wait_frame;
            cap <= false;
            chk_px(0, 0, RED, "k05 unswapped cell 0 pixel 0 ($80)");
            chk_px(1, 0, GREEN, "k05 unswapped cell 0 pixel 1");
            chk_px(9, 0, RED, "k05 unswapped cell 1 ($FF)");
            chk_lines('1', '1', "k05 text line");
            wr(VMODE1, 0);

            -------------------------------------------------------------------
            -- k06: DMA
            wr(16#D01A#, 16#10#);
            check(kw_irqe_o = '1', "k06 $D01A bit 4");
            wr(16#D019#, 16#FF#);
            check(kw_irqf_o = '0' and irq = '0', "k06 nothing pending");
            wr(FLAGS, F_DMA);
            seta(16#2000#); setb(16#00AA#); len(16#100#);
            wr(A_VAL, 4);
            waitdone("k06 fill");
            peekv(16#2000#, 16#AA#, "k06 fill first");
            peekv(16#20FF#, 16#AA#, "k06 fill last");
            peekv(16#2100#, 0, "k06 fill end");
            check(kw_irqf_o = '1', "k06 $D019 bit 4 at the end");
            check(irq = '1', "k06 the IRQ with $D01A bit 4");
            wr(16#D019#, 16#10#);
            check(kw_irqf_o = '0' and irq = '0', "k06 $D019 bit 4 cleared by writing 1");
            -- two back to back: the second waits, with its own registers
            seta(16#2100#); setb(16#0011#); len(16#400#);
            wr(A_VAL, 4);
            seta(16#2150#); setb(16#0022#); len(80);
            wr(A_VAL, 4);
            expect(IDX_A, 80, "k06 IDX kept while queued");
            seta(16#5000#); setb(16#0033#);          -- after the $D03B write: not taken
            waitdone("k06 two fills");
            peekv(16#2100#, 16#11#, "k06 first fill");
            peekv(16#214F#, 16#11#, "k06 first fill before the second");
            peekv(16#2150#, 16#22#, "k06 second fill, first byte");
            peekv(16#219F#, 16#22#, "k06 second fill, last byte");
            peekv(16#21A0#, 16#11#, "k06 first fill after the second");
            peekv(16#24FF#, 16#11#, "k06 first fill, last byte");
            peekv(16#5000#, 0, "k06 later registers unused");
            check(kw_irqf_o = '1', "k06 $D019 bit 4 after two");
            wr(16#D019#, 16#10#);
            -- three back to back (the 80-column driver clearing rows): the
            -- third finds one waiting, so the CPU is held until that one goes
            if KW then
                seta(16#8000#); setb(16#0044#); len(16#8000#);
                wr(A_VAL, 4);
                seta(16#8000#); setb(16#0055#); len(16#40#);
                wr(A_VAL, 4);
                seta(16#8040#); setb(16#0066#); len(16#40#);
                wr(A_VAL, 4, 1);
                wait for 1 ns;
                check(cpu_halt = '1', "k06 third start: the CPU held");
                wait until cpu_halt = '0';
                wait until rising_edge(clk);
                waitdone("k06 three fills");
                peekv(16#8000#, 16#55#, "k06 second of three, first byte");
                peekv(16#803F#, 16#55#, "k06 second of three, last byte");
                peekv(16#8040#, 16#66#, "k06 third of three, first byte");
                peekv(16#807F#, 16#66#, "k06 third of three, last byte");
                peekv(16#8080#, 16#44#, "k06 first of three after them");
                peekv(16#FFFF#, 16#44#, "k06 first of three, last byte");
                wr(16#D019#, 16#10#);
                -- the next fill's length written while one runs: its end
                -- clears only IDX B, which was not written
                seta(16#8000#); setb(16#0077#); len(16#8000#);
                wr(A_VAL, 4);
                wr(IDX_A, 80);
                check(kw_irqf_o = '0', "k06 IDX written while the fill runs");
                wait until kw_irqf_o = '1';
                wait until rising_edge(clk);
                expect(IDX_A, 80, "k06 IDX A written during the fill, kept");
                expect(IDX_B, 0, "k06 IDX B cleared at its end");
                wr(16#D019#, 16#10#);
            end if;
            -- copy forwards, then backwards overlapping
            seta(16#2101#); setb(16#2000#); len(4);
            wr(A_VAL, 1);
            waitdone("k06 copy");
            peekv(16#2104#, 16#AA#, "k06 copy last");
            peekv(16#2105#, 16#11#, "k06 copy end");
            seta(16#2101#); setb(16#2100#); len(5);
            wr(A_VAL, 2);
            waitdone("k06 copy backwards");
            peekv(16#2101#, 16#11#, "k06 backwards first");
            peekv(16#2105#, 16#AA#, "k06 backwards last");
            -- C64 RAM in VIC bank 1 to VMEM, the address's bits 14-15 ignored
            for i in 0 to 7 loop
                mem.put(16#4123# + i, i);
            end loop;
            vic_bank <= "01";
            halt_clr <= true;
            idle(2);
            halt_clr <= false;
            seta(16#3000#); setb(16#C123#); len(8);
            wr(A_VAL, 8);
            waitdone("k06 C64 RAM to VMEM");
            check(halted, "k06 cpu_halt while C64 RAM is copied");
            peekv(16#3000#, 0, "k06 C64 to VMEM first");
            peekv(16#3007#, 7, "k06 C64 to VMEM last");
            seta(16#0200#); setb(16#3000#); len(8);
            wr(A_VAL, 16);
            waitdone("k06 VMEM to C64 RAM");
            check(mem.get(16#4207#) = 7, "k06 VMEM to C64 $4207");
            check(mem.get(16#4200#) = 0 and mem.get(16#4201#) = 1, "k06 VMEM to C64 $4200");
            vic_bank <= "00";
            -- into the overlay: VMEM $3000 (0-3) to $40-$43, palette entry 0
            wr(FLAGS, F_DMA + F_OVL);
            seta(16#40#); setb(16#3000#); len(4);
            wr(A_VAL, 1);
            waitdone("k06 copy to the overlay");
            wr(FLAGS, F_OVL);
            seta(16#41#);
            expect(A_VAL, 1, "k06 overlay $41");
            seta(16#42#);
            expect(A_VAL, 2, "k06 overlay $42");
            seta(16#43#);
            expect(A_VAL, 3, "k06 overlay $43 (spare)");
            -- clipped: $3E-$41 from $3004 (4-7): only $40/$41 taken
            wr(FLAGS, F_DMA + F_OVL);
            seta(16#3E#); setb(16#3004#); len(4);
            wr(A_VAL, 1);
            waitdone("k06 clipped copy to the overlay");
            wr(FLAGS, F_OVL);
            seta(16#3F#);
            expect(A_VAL, 0, "k06 overlay $3F untouched");
            seta(16#40#);
            expect(A_VAL, 6, "k06 overlay $40");
            seta(16#41#);
            expect(A_VAL, 7, "k06 overlay $41");
            wr(FLAGS, 0);

            -------------------------------------------------------------------
            -- k07: the blit, at mode 010's 4-bit depth (hires off)
            wr(VMODE1, 16#40#);
            vpoke(16#0004#, 16#12#); vpoke(16#0005#, 16#34#); vpoke(16#0006#, 16#56#); vpoke(16#0007#, 16#78#);
            vpoke(16#0008#, 16#9A#); vpoke(16#0009#, 16#BC#); vpoke(16#000A#, 16#DE#); vpoke(16#000B#, 16#F0#);
            for i in 0 to 7 loop
                vpoke(16#1000# + i, 16#F0#);
            end loop;
            vpoke(16#1100#, 0); vpoke(16#1101#, 0); vpoke(16#1104#, 0); vpoke(16#1105#, 0);
            for pass in 0 to 1 loop
                -- the source: 3 x 2 at (1, 1), pointer 0, stride 4
                wr(FLAGS, F_DMA);
                ops(3, 2);
                wr(IDX_A, 0); wr(IDX_B, 0);
                seta(1);
                setb(16#0401#);                     -- y 1, stride 4
                wr(A_VAL, 32);
                -- the destination
                if pass = 0 then
                    wr(OP1_HI, 3);                  -- XOR
                    wr(IDX_A, 16#10#); wr(IDX_B, 0);
                    seta(2);
                else
                    wr(OP1_HI, 16#38#);             -- colour 3 transparent
                    wr(IDX_A, 16#11#); wr(IDX_B, 0);
                    seta(0);
                end if;
                setb(16#0400#);                     -- y 0, stride 4
                wr(A_VAL, 64);
                for k in 0 to 200 loop
                    rd(B_HI, v, o);
                    exit when v = x"00";
                end loop;
                check(v = x"00", "k07 $D03D reads 0 when done");
                wr(FLAGS, 0);
                wr(IDX_A, 0);
            end loop;
            peekv(16#1000#, 16#F0#, "k07 XOR $1000");
            peekv(16#1001#, 16#D3#, "k07 XOR $1001");
            peekv(16#1002#, 16#B0#, "k07 XOR $1002");
            peekv(16#1004#, 16#F0#, "k07 XOR $1004");
            peekv(16#1005#, 16#5B#, "k07 XOR $1005");
            peekv(16#1006#, 16#30#, "k07 XOR $1006");
            peekv(16#1100#, 16#20#, "k07 transparent $1100");
            peekv(16#1101#, 16#40#, "k07 transparent $1101");
            peekv(16#1104#, 16#AB#, "k07 transparent $1104");
            peekv(16#1105#, 16#C0#, "k07 transparent $1105");
            -- in no blit mode (text): nothing, but done
            wr(VMODE1, 0);
            wr(FLAGS, F_DMA);
            setb(16#0400#);
            wr(A_VAL, 64);
            idle(200);
            expect(B_HI, 0, "k07 blit in no blit mode: done");
            peekv(16#1001#, 16#D3#, "k07 blit in no blit mode: nothing");
            wr(FLAGS, 0);

            -------------------------------------------------------------------
            -- the relock clears $D01A/$D019 bit 4; a VIC-X unlock then ends
            -- Kawari mode: palette mapping off, VIDEO_MODE1 cleared
            wr(VMODE1, 16#50#);
            chk_lines('1', '1', "end: hires before the relock");
            wr(FLAGS, 16#80#);
            check(kw_irqe_o = '0' and kw_irqf_o = '0', "end: relock clears bit 4");
            chk_lines('1', '1', "end: Kawari mode survives the relock");
            chk_border(RED, "end: palette mapping survives the relock");
            vicx_unlock;
            chk_lines('0', '0', "end: VIC-X unlock ends Kawari mode");
            chk_border(16#101112#, "end: palette mapping off");
            -- palette entry 0 from the overlay copies: R 6, G 7, B 2 in 6 bits
            wr(16#D04C#, 16#00#); wr(16#D04D#, 16#00#); wr(16#D04E#, 8 + 2);
            expect(16#D04F#, 16#18#, "end: palette 0 R");
            expect(16#D04F#, 16#1C#, "end: palette 0 G");
            expect(16#D04F#, 16#08#, "end: palette 0 B");
            vicx_lock;
            kw_key;
            expect(VMODE1, 0, "end: VIDEO_MODE1 cleared");
            -- reset: the overlay back to its first state
            reset <= '1';
            idle(4);
            reset <= '0';
            check(kw_unl_o = '0', "reset locks");
            idle(2700);
            kw_key;
            wr(FLAGS, F_OVL);
            seta(16#A0#);
            expect(A_VAL, 0, "reset clears the overlay");
            seta(1);
            expect(A_VAL, 73, "reset: magic again");
            seta(16#85#);
            expect(A_VAL, 0, "reset: cursor 0");
        end if;

        if misses /= 0 then
            fail(integer'image(misses) & " port reads found no data ready");
        end if;
        if lates /= 0 then
            fail(integer'image(lates) & " layer pixels late");
        end if;
        if errors = 0 then
            report "PASS: VIC-X v2 Kawari front-end" severity note;
        else
            report integer'image(errors) & " failure(s)" severity note;
        end if;
        done <= true;
        if errors = 0 then
            finish;
        else
            stop(1);
        end if;
        wait;
    end process;

end architecture;
