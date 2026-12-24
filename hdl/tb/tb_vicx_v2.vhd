-- SPDX-License-Identifier: GPL-3.0-or-later
-- Copyright (C) 2026 Michael Hartman
--
-- Testbench for VIC-X v2 steps 1-3: VERSION, CAP_FEAT bit 7, CAP_FEAT2 and
-- STATUS2; port offsets (X7) into VRAM and the register space; the maths
-- unit (X6); CTRL bit 5 and vic_nobadl (X8, with NOBADL; without, the bit
-- reads 0 and the output stays low).  Expected values follow the VICE fork
-- and conformance tests t36-t38 and t44 (the maths table is the one t38
-- uses).
-- Run with hdl/run_sim.sh; prints PASS or the first failures and exits 1.

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;
use ieee.math_real.all;
use std.env.all;
use work.vicx_pkg.all;

entity tb_vicx_v2 is
    generic (
        EXT    : boolean := false;  -- VRAM through the vx_* port, with a memory model
        LSHARED : boolean := false; -- both layers from the shared engine (vicx_layers)
        GAP    : natural := 8;      -- clocks per CPU access (128 = four C64 cycles)
        MAXLAT : natural := 16;     -- the model's longest wait for a slot, in clocks
        SEED   : positive := 1;
        NOBADL : boolean := true;   -- build X8 (CAP_FEAT2 bit 7)
        KW     : boolean := false;  -- build the Kawari front-end too (CAP_FEAT bit 6), locked
        FLAT   : boolean := false;  -- build v2.1's frame latch (CAP_FEAT bit 5, CTRL bit 6)
        PWAIT  : boolean := false   -- the CPU holds a read of a data port while port_rdy is low (a turbo CPU's core)
    );
end entity;

architecture sim of tb_vicx_v2 is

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
    signal xram_mb   : std_logic_vector(7 downto 0) := x"02";
    signal stock     : rgb_array;
    signal frame_st  : std_logic := '0';
    signal line_st   : std_logic := '0';
    signal vic_idx   : std_logic_vector(3 downto 0) := (others => '0');
    signal vic_rgb   : std_logic_vector(23 downto 0) := (others => '0');
    signal rgb_out   : std_logic_vector(23 downto 0);
    signal nobadl_o  : std_logic;

    -- CAP_FEAT2 as given and as read: every bit asked for, but only the maths
    -- unit, the offsets and (with NOBADL) X8 are built without layers or DMA
    function feat2_of(nb : boolean) return std_logic_vector is
    begin
        if nb then return x"FF"; else return x"7F"; end if;
    end function;
    constant FEAT2_RD : natural := 16#60# + 16#80# * boolean'pos(NOBADL);
    constant CTRL_RD  : natural := 16#1F# + 16#20# * boolean'pos(NOBADL) + 16#40# * boolean'pos(FLAT);
    constant FEAT_KW  : natural := 16#40# * boolean'pos(KW) + 16#20# * boolean'pos(FLAT);

    signal done      : boolean := false;

    -- external VRAM port and its model
    signal vx_req, vx_we, vx_ack, vx_rvalid, vx_miss : std_logic := '0';
    signal vx_addr   : std_logic_vector(24 downto 0);
    signal vx_din    : std_logic_vector(15 downto 0);
    signal vx_be     : std_logic_vector(1 downto 0);
    signal vx_rdata  : std_logic_vector(63 downto 0) := (others => '0');
    signal misses    : natural := 0;
    signal port_rdy  : std_logic_vector(1 downto 0);
    signal requests  : natural := 0;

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

begin

    clk <= not clk after 5 ns when not done;

    -- a stock palette that is easy to recognise: entry i = $i0, $i1, $i2
    stock_init : for i in 0 to 15 generate
        stock(i) <= std_logic_vector(to_unsigned(i * 16, 8)) &
                    std_logic_vector(to_unsigned(i * 16 + 1, 8)) &
                    std_logic_vector(to_unsigned(i * 16 + 2, 8));
    end generate;

    dut : entity work.vicx
        generic map (VRAM_BITS => 17, CAP_SPR => 0, CAP_SPRLINE => 0,
                     CAP_FEAT => std_logic_vector(to_unsigned(FEAT_KW, 8)),
                     CAP_FEAT2 => feat2_of(NOBADL), EXT_VRAM => EXT,
                     LAYER_SHARED => LSHARED)
        port map (
            clk => clk, reset => reset,
            vic_cs => vic_cs, cpu_addr => cpu_addr, cpu_din => cpu_din,
            cpu_wr => cpu_wr, cpu_rd => cpu_rd, claim => claim,
            cpu_dout => cpu_dout, irq => irq,
            xram_mb => xram_mb, stock_rgb => stock,
            frame_start => frame_st, line_start => line_st,
            vic_idx => vic_idx, vic_rgb => vic_rgb, rgb_out => rgb_out,
            vic_nobadl => nobadl_o,
            vx_req => vx_req, vx_we => vx_we, vx_addr => vx_addr, vx_din => vx_din,
            vx_be => vx_be, vx_ack => vx_ack, vx_rdata => vx_rdata,
            vx_rvalid => vx_rvalid, vx_miss => vx_miss, port_rdy => port_rdy);

    -- external memory: answers like the SDRAM controller's VIC-X port, after
    -- a random wait for a free slot; a read's data come 4 clocks after ack
    mem_model : process
        type mem_t is array (0 to 131071) of std_logic_vector(7 downto 0);
        variable mem : mem_t := (others => x"00");
        variable s1, s2 : positive := SEED;
        variable r : real;
        variable a : natural;
        variable blk : std_logic_vector(63 downto 0);
    begin
        wait until rising_edge(clk) and vx_req = '1';
        uniform(s1, s2, r);
        for i in 1 to 1 + integer(trunc(r * real(MAXLAT))) loop
            wait until rising_edge(clk);
        end loop;
        a := to_integer(unsigned(vx_addr)) - 16#100000#;
        if vx_we = '1' then
            if vx_be(0) = '1' then mem((a / 2) * 2) := vx_din(7 downto 0); end if;
            if vx_be(1) = '1' then mem((a / 2) * 2 + 1) := vx_din(15 downto 8); end if;
        else
            for n in 0 to 7 loop
                blk(8 * n + 7 downto 8 * n) := mem((a / 8) * 8 + n);
            end loop;
        end if;
        requests <= requests + 1;
        vx_ack <= '1';
        wait until rising_edge(clk);
        vx_ack <= '0';
        if vx_we = '0' then
            for i in 1 to 3 loop
                wait until rising_edge(clk);
            end loop;
            vx_rdata <= blk;
            vx_rvalid <= '1';
            wait until rising_edge(clk);
            vx_rvalid <= '0';
        end if;
    end process;

    count_miss : process (clk)
    begin
        if rising_edge(clk) and vx_miss = '1' then
            misses <= misses + 1;
        end if;
    end process;

    stim : process

        variable errors : natural := 0;

        procedure idle(n : natural) is
        begin
            for i in 1 to n loop
                wait until rising_edge(clk);
            end loop;
        end procedure;

        -- one CPU write; addr is the full C64 address, cs says whether it
        -- falls in $D000-$D3FF with I/O mapped in
        -- g: clocks this access takes (0 = GAP)
        procedure wr(addr : natural; val : natural; cs : std_logic := '1'; g : natural := 0) is
        begin
            cpu_addr <= std_logic_vector(to_unsigned(addr mod 1024, 10));
            cpu_din  <= std_logic_vector(to_unsigned(val, 8));
            vic_cs   <= cs;
            cpu_wr   <= '1';
            wait until rising_edge(clk);
            cpu_wr   <= '0';
            vic_cs   <= '0';
            if g = 0 then idle(GAP - 1); else idle(g - 1); end if;
        end procedure;

        procedure rd(addr : natural; val : out std_logic_vector(7 downto 0);
                     owned : out std_logic; g : natural := 0) is
            variable p, held : natural := 0;
        begin
            -- a data port's read is held, a clock at a time, until its byte
            -- is there; the address stands meanwhile, as on a held CPU's bus.
            -- A port's bit covers its offset copy too (Px_ODATA)
            if PWAIT and (addr = 16#D04F# or addr = 16#D053# or
                          addr = 16#D05E# or addr = 16#D060#) then
                if addr = 16#D053# or addr = 16#D060# then p := 1; end if;
                cpu_addr <= std_logic_vector(to_unsigned(addr mod 1024, 10));
                while port_rdy(p) = '0' loop
                    wait until rising_edge(clk);
                    held := held + 1;
                    assert held < 5000 report "port_rdy stays low" severity failure;
                end loop;
            end if;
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
            if g = 0 then idle(GAP - 4); else idle(g - 4); end if;
        end procedure;

        procedure fail(msg : string) is
        begin
            report "FAIL: " & msg severity error;
            errors := errors + 1;
        end procedure;

        procedure expect(addr : natural; want : natural; what : string) is
            variable v : std_logic_vector(7 downto 0);
            variable o : std_logic;
        begin
            rd(addr, v, o);
            if o /= '1' then
                fail(what & ": $" & hex(std_logic_vector(to_unsigned(addr, 16))) & " not claimed");
            elsif is_x(v) then
                fail(what & ": read undefined bits");
            elsif to_integer(unsigned(v)) /= want then
                fail(what & ": read $" & hex(v) & ", want $" &
                     hex(std_logic_vector(to_unsigned(want, 8))));
            end if;
        end procedure;

        procedure expect_locked(addr : natural; what : string) is
            variable v : std_logic_vector(7 downto 0);
            variable o : std_logic;
        begin
            rd(addr, v, o);
            if o /= '0' then
                fail(what & ": $" & hex(std_logic_vector(to_unsigned(addr, 16))) & " claimed while locked");
            end if;
        end procedure;

        procedure unlock is
        begin
            wr(16#D06F#, 16#56#);
            wr(16#D06F#, 16#58#);
            wr(16#D06F#, 16#21#);
        end procedure;

        procedure port0(addr : natural; step : natural) is
        begin
            wr(16#D04C#, addr mod 256);
            wr(16#D04D#, (addr / 256) mod 256);
            wr(16#D04E#, (addr / 65536) mod 4 + step);
        end procedure;

        procedure port1(addr : natural; step : natural) is
        begin
            wr(16#D050#, addr mod 256);
            wr(16#D051#, (addr / 256) mod 256);
            wr(16#D052#, (addr / 65536) mod 4 + step);
        end procedure;

        procedure pulse(signal s : out std_logic) is
        begin
            s <= '1';
            wait until rising_edge(clk);
            s <= '0';
            idle(2);
        end procedure;

        procedure expect_rgb(idx : natural; core : natural; want : natural; what : string) is
        begin
            vic_idx <= std_logic_vector(to_unsigned(idx, 4));
            vic_rgb <= std_logic_vector(to_unsigned(core, 24));
            idle(3);
            if to_integer(unsigned(rgb_out)) /= want then
                fail(what & ": rgb $" & hex(rgb_out) & ", want $" &
                     hex(std_logic_vector(to_unsigned(want, 24))));
            end if;
        end procedure;

        constant STEP1  : natural := 1 * 8;     -- step code 1 = +1
        variable v : std_logic_vector(7 downto 0);
        variable o : std_logic;
        variable n : natural;

        -- one maths operation, waiting while MATH_OP bit 7 (busy) is set
        procedure mop(op : natural; a, b : natural; r : std_logic_vector(31 downto 0); dz : natural; what : string) is
            variable w : std_logic_vector(7 downto 0);
            variable ow : std_logic;
            variable k : natural := 0;
            variable ru : unsigned(31 downto 0);
        begin
            ru := unsigned(r);
            wr(16#D061#, a mod 256);
            wr(16#D062#, a / 256);
            wr(16#D063#, b mod 256);
            wr(16#D064#, b / 256);
            wr(16#D065#, op);
            loop
                rd(16#D065#, w, ow);
                exit when w(7) = '0' or k = 100;
                k := k + 1;
            end loop;
            if k = 100 then
                fail("maths " & what & ": still busy");
            end if;
            expect(16#D066#, to_integer(ru(7 downto 0)),   "maths " & what & " R0");
            expect(16#D067#, to_integer(ru(15 downto 8)),  "maths " & what & " R1");
            expect(16#D068#, to_integer(ru(23 downto 16)), "maths " & what & " R2");
            expect(16#D069#, to_integer(ru(31 downto 24)), "maths " & what & " R3");
            expect(16#D065#, dz, "maths " & what & " flags");
        end procedure;

        function x5a(i : natural) return natural is
        begin
            return to_integer(unsigned(std_logic_vector(to_unsigned(i, 8)) xor x"5A"));
        end function;

    begin
        reset <= '1';
        idle(4);
        reset <= '0';
        idle(2700);                             -- let the register-space sweep finish

        -- t36: capabilities and reset values
        unlock;
        expect(16#D042#, 16#02#, "t36 VERSION");
        expect(16#D047#, 16#80# + FEAT_KW, "t36 CAP_FEAT bit 7");
        expect(16#D05C#, FEAT2_RD, "t36 CAP_FEAT2 (X4 needs layers, bits 0-2, 4 unbuilt)");
        wr(16#D05C#, 0);
        expect(16#D05C#, FEAT2_RD, "t36 CAP_FEAT2 read-only");
        expect(16#D06A#, 16#00#, "t36 STATUS2");

        -- t44: CTRL bit 5 (X8) reads back where built, and comes out on
        -- vic_nobadl from the next line start, for that whole line
        if nobadl_o /= '0' then
            fail("t44 vic_nobadl after reset");
        end if;
        wr(16#D048#, 16#FF#);
        expect(16#D048#, CTRL_RD, "t44 CTRL bits 0-5, and bit 6 with FLAT (t48)");
        idle(20);
        if nobadl_o /= '0' then
            fail("t44 vic_nobadl before the line start");
        end if;
        pulse(line_st);
        if nobadl_o /= std_logic'val(2 + boolean'pos(NOBADL)) then
            fail("t44 vic_nobadl on the line after the write");
        end if;
        wr(16#D048#, 16#1F#);
        idle(20);
        if nobadl_o /= std_logic'val(2 + boolean'pos(NOBADL)) then
            fail("t44 vic_nobadl held for the rest of the line");
        end if;
        pulse(line_st);
        if nobadl_o /= '0' then
            fail("t44 vic_nobadl after clearing bit 5");
        end if;
        wr(16#D048#, 16#20#);
        pulse(line_st);
        wr(16#D06F#, 16#00#);                   -- relock: CTRL keeps bit 5
        pulse(line_st);
        if nobadl_o /= std_logic'val(2 + boolean'pos(NOBADL)) then
            fail("t44 vic_nobadl while locked");
        end if;
        unlock;
        wr(16#D048#, 0);
        pulse(line_st);
        if nobadl_o /= '0' then
            fail("t44 vic_nobadl cleared");
        end if;
        for a in 16#D06B# to 16#D06E# loop
            expect(a, 16#FF#, "t36 reserved");
        end loop;
        for a in 16#D05D# to 16#D069# loop
            if a /= 16#D05E# and a /= 16#D060# then
                expect(a, 0, "t36 reset value");
            end if;
        end loop;

        -- t37: port offsets
        port0(16#01000#, STEP1);
        for i in 0 to 255 loop
            wr(16#D04F#, x5a(i));
        end loop;
        port0(16#01000#, STEP1);
        for i in 0 to 255 loop
            wr(16#D05D#, i);
            expect(16#D05E#, x5a(i), "t37 offset " & integer'image(i));
        end loop;
        expect(16#D04C#, 16#00#, "t37 address kept");
        expect(16#D04D#, 16#10#, "t37 address kept");
        expect(16#D04E#, STEP1, "t37 step kept");
        expect(16#D05D#, 16#FF#, "t37 offset reads back");
        wr(16#D05D#, 5);
        wr(16#D05E#, 16#AA#);
        expect(16#D04C#, 16#00#, "t37 write keeps the address");
        expect(16#D05E#, 16#AA#, "t37 write at address + offset");
        expect(16#D04F#, x5a(0), "t37 DATA ignores the offset");
        expect(16#D04C#, 16#01#, "t37 DATA steps");
        expect(16#D05E#, x5a(6), "t37 ODATA follows the address");
        port1(16#01005#, 0);
        expect(16#D053#, 16#AA#, "t37 port 1 sees the write");
        wr(16#D05F#, 3);
        expect(16#D060#, x5a(8), "t37 port 1 offset");
        expect(16#D05D#, 5, "t37 port 0 offset unchanged");
        expect(16#D05E#, x5a(6), "t37 port 0 unchanged");
        port0(16#3FFFF#, 0);
        wr(16#D05D#, 2);
        wr(16#D05E#, 16#77#);
        expect(16#D04C#, 16#FF#, "t37 wrap keeps the address");
        wr(16#D05F#, 0);
        port1(16#00001#, 0);
        expect(16#D053#, 16#77#, "t37 18-bit wrap");
        -- a write right after a read of the same block (copies kept right)
        port1(16#01109#, 0);
        wr(16#D053#, 0);                        -- a known 0 (block RAM starts undefined)
        port0(16#01100#, 0);
        wr(16#D05D#, 9);
        expect(16#D05E#, 0, "t37 fresh VRAM");
        wr(16#D04F#, 16#3C#);                   -- at $01100, through DATA
        wr(16#D05E#, 16#C3#);                   -- at $01109, through ODATA
        wr(16#D05D#, 0);
        expect(16#D05E#, 16#3C#, "t37 DATA write seen through ODATA");
        wr(16#D05D#, 9);
        expect(16#D05E#, 16#C3#, "t37 ODATA write seen");
        -- the register space and the low palette
        port0(16#20800#, 0);
        wr(16#D05D#, 1);
        wr(16#D05E#, 16#5B#);
        port1(16#20801#, 0);
        expect(16#D053#, 16#5B#, "t37 register space");
        port0(16#20000#, 0);
        wr(16#D05D#, 4);
        wr(16#D05E#, 16#12#);
        expect(16#D05E#, 16#12#, "t37 palette through ODATA");
        port1(16#20004#, 0);
        expect(16#D053#, 16#12#, "t37 palette");
        wr(16#D05D#, 8);
        expect(16#D05E#, 16#20#, "t37 stock palette entry 2 R");

        -- t38: maths
        mop(0, 16#0000#, 16#0000#, x"00000000", 0, "0 x 0");
        mop(0, 16#FFFF#, 16#FFFF#, x"FFFE0001", 0, "$FFFF x $FFFF");
        mop(0, 16#1234#, 16#5678#, x"06260060", 0, "$1234 x $5678");
        mop(0, 16#8000#, 16#0002#, x"00010000", 0, "$8000 x 2");
        mop(1, 16#FFFF#, 16#FFFF#, x"00000001", 0, "-1 x -1");
        mop(1, 16#8000#, 16#8000#, x"40000000", 0, "-32768 x -32768");
        mop(1, 16#8000#, 16#7FFF#, x"C0008000", 0, "-32768 x 32767");
        mop(1, 16#FFFD#, 16#0007#, x"FFFFFFEB", 0, "-3 x 7");
        mop(2, 16#FFFF#, 16#0001#, x"0000FFFF", 0, "$FFFF / 1");
        mop(2, 16#03E8#, 16#0007#, x"0006008E", 0, "1000 / 7");
        mop(2, 16#1234#, 16#0000#, x"1234FFFF", 1, "$1234 / 0");
        mop(2, 16#0000#, 16#FFFF#, x"00000000", 0, "0 / $FFFF (clears the flag)");
        mop(3, 16#FFF9#, 16#0002#, x"FFFFFFFD", 0, "-7 / 2");
        mop(3, 16#0007#, 16#FFFE#, x"0001FFFD", 0, "7 / -2");
        mop(3, 16#8000#, 16#FFFF#, x"00008000", 0, "-32768 / -1 (wraps)");
        mop(3, 16#FF9C#, 16#0000#, x"FF9CFFFF", 1, "-100 / 0");
        mop(3, 16#8000#, 16#8000#, x"00000001", 0, "-32768 / -32768");
        mop(0, 16#0003#, 16#0003#, x"00000009", 0, "3 x 3 (clears the flag)");
        expect(16#D061#, 3, "t38 A kept");
        expect(16#D063#, 3, "t38 B kept");
        wr(16#D063#, 5);
        wr(16#D065#, 0);
        idle(8);
        expect(16#D066#, 15, "t38 new B alone");
        wr(16#D065#, 4);
        wr(16#D065#, 16#FF#);
        expect(16#D066#, 15, "t38 reserved codes");
        expect(16#D065#, 0, "t38 reserved codes: not busy");
        wr(16#D066#, 16#55#);
        expect(16#D066#, 15, "t38 R read-only");
        -- a reserved code keeps a set divide-by-zero flag; all of it survives a relock
        wr(16#D063#, 0);
        wr(16#D064#, 0);
        wr(16#D065#, 2);
        idle(8);
        expect(16#D065#, 1, "t38 3 / 0 flag");
        wr(16#D065#, 4);
        wr(16#D065#, 16#FF#);
        expect(16#D065#, 1, "t38 reserved codes keep the flag");
        wr(16#D06F#, 0);                        -- relock
        unlock;
        expect(16#D065#, 1, "t38 flag survives a relock");
        expect(16#D061#, 3, "t38 A survives a relock");
        expect(16#D068#, 3, "t38 R survives a relock");
        -- a divide shows busy for a while
        wr(16#D061#, 16#FF#); wr(16#D062#, 16#FF#);
        wr(16#D063#, 16#03#); wr(16#D064#, 16#00#);
        wr(16#D065#, 2, g => 2);
        rd(16#D065#, v, o, g => 4);
        if v(7) /= '1' then
            fail("t38 divide not busy right after the start");
        end if;
        idle(40);
        expect(16#D065#, 0, "t38 divide done");
        expect(16#D066#, 16#55#, "t38 $FFFF / 3");

        -- reset clears offsets and maths
        wr(16#D05D#, 7);
        reset <= '1';
        idle(4);
        reset <= '0';
        idle(2700);
        unlock;
        expect(16#D05D#, 0, "reset clears P0_OFS");
        expect(16#D061#, 0, "reset clears MATH_A");
        expect(16#D066#, 0, "reset clears MATH_R");

        if misses /= 0 then
            fail(integer'image(misses) & " port reads found no data ready");
        end if;
        if EXT then
            report "external VRAM: " & integer'image(requests) & " requests, GAP "
                   & integer'image(GAP) & ", MAXLAT " & integer'image(MAXLAT);
        end if;

        if errors = 0 then
            report "PASS: VIC-X v2 (caps, port offsets, maths)" severity note;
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
