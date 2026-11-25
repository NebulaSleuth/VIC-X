# VIC-X on TRX64U MultiCore: port assessment

Date: 2026-11-23. Read-only research; nothing was built, run or changed in any repository.

Sources read:

- `Jondalar/TRX64U-MultiCore` at `d67fdf9f` (2026-11-23), cloned to `../TRX64U-MultiCore`. Below this is **[MC]**.
- `Jondalar/TRX64-Ultimate` `main` at `2b545a82` (2026-11-22), cloned to `../TRX64-Ultimate`. Below this is **[TU]**.
  The `trx64u`/`trx64g` bitstream is built there, not in MultiCore (see §2.1), so it had to be read too. Their docs
  name a branch `integ-m1`, which no longer exists on GitHub. Only `main` is public, and it carries `designs/c64_basic`.
- VIC-X `hdl/` at `98b9eeb`, and `../C64X_MiSTer` on branch `vicx` (`687d152`).

Tags: **[V]** = read in source or in their measured reports, with a file:line reference. **[I]** = my inference or estimate.
Nothing was synthesised.

---

## 1. Verdict

**It can be done, but not as a simple "drop in a core", and realistically not on the XC7A50T with full VIC-X.**

1. **There is no "C64 core" to add VIC-X to inside MultiCore.** `trx64u.cor` and `trx64g.cor` wrap a monolithic
   full bitstream (`c64_basic.bit`) that is built in TRX64-Ultimate and imported by hash [V]. A VIC-X C64 has to be a
   **large core**: a full bitstream with the host and the machine flat. The DFX partition (`pb_l2`, about 16.8 k LUT)
   cannot hold a C64 plus VIC-X [V/I].
2. **On the XC7A50T (C64 Ultimate) it does not fit.** The shipped TRX64 bitstream already uses 26,744 LUT (82 %),
   8,146 of 8,150 slices (99.9 %) and 60.5 of 75 BRAM tiles [V]. Full VIC-X adds about 9,550 LUT and 15 BRAM [V, our
   README]. Even after stripping TRX64's monitor, Timewarp, JTAG and streams, the total lands at roughly 94 % LUT [I].
   Their routing ceiling is about 85-87 % (the C128 large core routed at 87.3 %) [V]. Only a cut-down VIC-X (layers
   only, or layers plus 64/16 sprites without DMA) on a stripped C64 is even worth trying, and it is marginal.
3. **On an XC7A100T it fits comfortably.** Their 100T build of the same design is 26,574 / 63,400 LUT (41.9 %) and
   60 / 135 BRAM [V]. Full VIC-X brings it to about 57 % LUT. The BRAM headroom also lets the **128 KB VRAM sit in
   block RAM** (32 tiles), so only XRAM (shared with the REU) lives in DDR2. That removes the main technical risk below.
   This supports your idea of forking and adding 100T support (§6). Their host already has a 100T build path, but it
   has never been tried on a board, and the installer and flash tooling refuse the 100T today [V].
4. **DDR2 has plenty of bandwidth but too much latency for VIC-X's one-request-at-a-time `vx_*` port** [I, from
   their figures]. If VRAM is in DDR2 (the 50T case), the layer and sprite fetch needs pipelining or 16-byte requests.
5. **The video path is 4 bits wide** (`pix_color[3:0]` into a 4-bit line ring) [V]. VIC-X produces 24-bit RGB. A
   large core can widen its own copy of `vic_scaler` without a contract change [V/I].
6. **Licences are compatible** (GPL-2.0-or-later VIC-X combined into a GPL-3.0 bitstream) [V/I]. See §5.

Rough effort for a 100T fork with full VIC-X: **6-10 weeks** of focused work, plus board time we do not have (no 100T
Ultimate here). For a 50T attempt: similar effort, with a real chance it never routes.

7. **Porting our C64X MiSTer core as a new large core instead (§9)** does not change the fit. Measured, the MiSTer C64
   plus a drive and cartridge logic comes out about the same size as their icepi C64. It saves the risky VIC-II flag
   work, but it costs a new memory system, new loaders, a new app descriptor and the board's real expansion port, SID
   sockets and IEC. It is the better choice only if we want one VIC-X C64 codebase for MiSTer and Ultimate.

---

## 2. Facts found

### 2.1 What trx64u / trx64g are

- MultiCore supports "only TRX64 (`trx64u.cor`, `trx64g.cor`)". Every other core is provided as is (`[MC] CORES.md:7-9`) [V].
- The bitstream is imported, not built: `release/imports/trx64u.pin` and `trx64g.pin` pin `c64_basic.bit`, SHA-256
  `c950aa55…`, from the TRX64-Ultimate package `main-d94aa68e` (release 0.3.1). `tools/pack_import_cor.sh:2` packs it
  as a large `.cor` [V]. `trx64u` runs MultiCore's generic core app; `trx64g` runs Gideon's `ultimate.app` [V].
- The old DFX `cores/trx64` was deleted on 2026-11-08 (`[MC] CLAUDE.md:19`, `docs/layering-map.md:36`) [V]. `cores/c64ref`
  is a slim C64U copy kept only to route the host against, and is never shipped (`[MC] cores/c64ref/core.toml:1-3`) [V].
  `cores/c64u` is a source tree with no descriptor, which the C128 large core reads (`[MC] cores/c128/mono/core.toml`, `sources`) [V].

### 2.2 The C64 inside, and where the VIC-II lives

- `[TU] designs/c64_basic/top.v:1-3`: "the icepi-zero-c64 C64 core (6502n, vicii-kawari, reDIP SID and CIA)". The C64
  glue is `[TU] cores/icepi/` (MultiCore keeps a copy in `vendor/icepi`) [V].
- **Not MiSTer-derived.** Provenance: icepi-zero-c64 (Mateusz Nalewajski) at `a50750d`. The VIC-II is **vicii-kawari**
  (Randy Rossi, `ca8c43dc`), modified in `vicii.v`, `sprites.v` and `registers_scaled.v` (`[MC] PROVENANCE.md:76,84`) [V].
  The CPU is Gideon's 6502N; the SID and CIA are Dag Lem's reDIP (`PROVENANCE.md:82,85,87`) [V].
- The kawari instance is at `[TU] cores/icepi/c64_top.v:425-480`. It outputs `pix_color[3:0]`, `pix_x[9:0]` and
  `pix_y[8:0]` (`vicii.v:134-151`: `pix_color = pixel_color3`, `pix_x = raster_x`, `pix_y = raster_line`) [V].
- The colour mux is `vicii-kawari/hdl/pixel_sequencer.v:276-306` (`main_border_stage0` -> `ec`, otherwise
  `b0c_d2`/`b1c_d2`/…/char/bitmap colours) [V]. Kawari has `is_background_pixel0` (`pixel_sequencer.v:52,244-256`),
  but that is the collision sense of "background", not "drawn from $D021" [V].
- CPU bus: `[TU] cores/icepi/c64_bus_arbiter.v` decodes I/O with `vic_cen = io_dev != IO_VIC` (`:623`) and muxes
  `bus = vic_dbo` (`:410-411`). RDY is `cpu_rdy = vic_ba && !cpu_paused && !reu_dma_active && …` (`c64_top.v:592`) [V].
- C64 RAM is **block RAM**, not DDR2 (`[TU] designs/c64_basic/c64_mem.v:1-20`). Port A serves the machine. Port B runs on
  the falling edge of `clk2x` (63 MHz) and is shared by JTAG/DMA-window debug access and the turbo CPU [V].
- Turbo registers `$D030/$D031/$D07A/$D0BC` (`c64_turbo.v`) do not overlap VIC-X's `$D040-$D06F` (`vicx.vhd:650-653`) [V].
  The turbo CPU posts VIC register writes on its own path (`fw_we`, `c64_top.v:404-406`), which VIC-X would not see [V].

### 2.3 Clocks

- `sys_clk` is **dot4x = 31.5278 MHz PAL** (MMCM: 50 MHz × 56.75 / 3 / 30), with `sid2x_clk` = 63.06 MHz edge-aligned.
  The C64 gets its own gated copy, `c64_gclk`, through a BUFGCE for the machine pause (`[TU] top.v:157-186`;
  the same in `[MC] host/top.v`) [V]. NTSC, PAL-60 and NTSC-50 reprogram the MMCM through DRP (`mode_ctl.v`) [V].
- This is the same clock VIC-X uses on the MiSTer (`clk_sys` 31.53 MHz, `pix_ce` every 4 clocks). VIC-X closes at 77 MHz
  out of context, so timing is not the issue [V, our README].
- Other clocks: `cpu_clk` 100 MHz (RISC-V), `mclk` 12.29 MHz (audio), `clk200`, and DDR2 `ui_clk` 75 MHz. HDMI `pix_clk`
  runs 122-149 MHz from the CDCE synthesiser (`[TU] top.v:211-231,1490-1505`) [V]. In MultiCore every clock comes from
  the host; "the core owns none" (`[MC] docs/dev/core-guide.md:101`) [V].

### 2.4 How video reaches HDMI

- C64 family: the **VIC path**. `pix_color[3:0]` plus raster x/y go into `vic_scaler.v`, frame-locked to the VIC, using a
  ring of 64 raster lines × 512 × **4 bits** (32K×4 BRAM) (`[MC] host/vic_scaler.v:1-12,44`;
  `docs/dev/core-guide.md:151-152`) [V]. The palette is `pal_ram.v` (16 × 24 bit in distributed RAM, written by the app;
  `pal_ram.v:21`) [V].
- Other cores use a **frame buffer**: RGB565 lines written to DDR2 through the `e_*` port and read by `pix_layer.v`
  (up to 960 × 1080) (`core-guide.md:148-151`) [V].
- In the contract, `pix_color` is `[3:0]` (`[MC] contract/layer2_ports.txt:234`). Widening it is a contract bump that
  invalidates every core (`contract/README.md:18-19`) [V]. A large core builds from its own copy of the host
  (`cores/<id>/mono/host/`, `core-guide.md:176-179`), so it can change `vic_scaler` without a bump [V].

### 2.5 DDR2

- One **MT47H64M16, x16 DDR2-300** (150 MHz), behind their own controller `ddr2_lean`: `ui_clk` 75 MHz, one **128-bit
  word (16 bytes) per command**, BL8, closed page with auto-precharge, CL3 AL1 (`[MC] host/ddr2_lean.v:1-6`) [V].
  128 MB in total (`top.v` notes a 1 Gbit part) [V].
- Scheduler (`ddr2_lean.v:154-267`) [V]:
  - bank = word-address bits 5:3, so sequential 16-byte words rotate through all 8 banks;
  - read-to-read spacing 2 `ui_clk` (`:161`), read/write turnaround 6;
  - per-bank busy 4-6 cycles (`:267`);
  - refresh `tRFC` 10 cycles (`:261`), interval set by software;
  - a two-entry command queue.
  
  Peak streaming reads: **one 16-byte word per 2 `ui_clk` = 37.5 M words/s ≈ 600 MB/s** [I from V].
- Idle read latency: "ddr2_lean's is about 110 ns + queue". The single-access `ddr2_port` "read takes about 0.4 us"
  (`[MC] host/ddr2_port.v:5-8`) [V, their comment].
- Arbiter `mig_arb` (`[MC] host/ddr2_port.v:44-160`) [V]:
  - Three toggle-handshake clients, one access open each: 0 = RISC-V bridge, 1 = REU/JTAG `ddr2_port`, 2 = the
    drive. Plus three MIG-native 128-bit command ports: `c_` (cart_fill), `v_` (host `pix_layer`) and `e_` (engine).
  - Fixed priority: `c_` first (`:148`), then the drive, then urgent video, then `e_` (`:151`), then video and the
    {RISC-V, REU} pair in turn (`:153`). Video is limited to 8 reads in flight (`V_READS`, `:70`). The read queue holds 32.
  - Measured worst case with full video load: "drive read max 670 -> 730 ns, cart line max 546 -> 706 ns" (`:61-65`) [V].
  - There is **no bandwidth reservation or QoS**: nothing guarantees a core a share per raster line. Any guarantee
    comes from the priority order and from the higher clients being bursty [V].
- What a core sees (contract): `c_*` and `e_*` (128-bit, 27-bit address), `drv_*`, `reu_*` (16-bit,
  `reu_cmd_addr[23:0]`), `smp_*` and `snp_*` (`contract/layer2_ports.txt:31-227`; `core-guide.md:161-162`) [V]. In
  the C64 cores `c_` belongs to the cartridge and `e_` to `trx_engine` (Timewarp ring and mover) (`ddr2_port.v:56-58`) [V].
  **A VIC-X client would have to share `e_` behind a local mux, or (large core only) get a 4th native port in its host copy** [I].
- Address map: the REU is at DDR2 byte `0x01000000-0x01FFFFFF` (`REU_BASE` word `0x0800000`,
  `[TU] designs/c64_basic/top.v:299`, `reu_ddr_map.v`) [V]. The RISC-V sees the bottom 64 MB (`top.v:28-29`) [V].
  `0x02000000-0x07FFFFFF` looks unused in a C64 build; whether the hand-over page or app windows sit there was not
  checked [I].

**Budget per PAL raster line (63 cycles, about 64 µs)** [I]: about 2,400 read slots of 16 bytes (about 38 KB) at peak,
minus about 8 refreshes. VIC-X's worst-case MiSTer demand is about 254 eight-byte blocks per line
(`hdl/sdram-vram-plan.md:92-106`). That is about 11 % of the DDR2 slots, even if every 8-byte block costs a whole
16-byte word. **Bandwidth is not the problem.**

**Latency is** [I]. `vicx.vhd` issues one `vx_*` request at a time (`vicx.vhd:56-59`). A DDR2 round trip from the
31.5 MHz domain is about 110 ns in the controller, plus two toggle synchronisers, plus the arbiter and queue. That is
roughly 0.25 µs idle and up to about 0.75 µs behind cartridge and video bursts. At 0.25 µs, 254 serial requests take
about 64 µs, a whole line with no margin; under load they miss (`lay_late`). The port read-ahead also needs a byte
within about one C64 cycle (`sdram-vram-plan.md:153-160`). That holds at 0.75 µs, but only just.

### 2.6 Area (measured)

| Build | LUT | Slices | BRAM tiles | Source |
|---|---|---|---|---|
| TRX64 monolith, 50T (2026-10-22) | 26,744 / 32,600 (82.0 %) | 8,146 / 8,150 (99.9 %) | 60.5 / 75 | `[TU] docs/wiki/Resources.md:7-11` [V] |
| Same design, 100T (run 362) | 26,574 / 63,400 (41.9 %) | | 60 / 135 | `[TU] docs/specs/T53-ue2-build.md:91-94` [V] |
| MultiCore host `pb_l1` | 11,013 used (+ about 1,076 from T164) | | 24.5 / 25 | `[MC] docs/adr/0063…:9-10` [V] |
| `pb_l2` (DFX core area) | 16,800; densest routed 14,298 (85.1 %) | | | same [V] |
| C128 large core, 50T | 28,451 (87.3 %) | | 73 / 75 | `[MC] cores/c128/mono/reports/b_r6/utilization.rpt` [V] |
| VIC-X full (MiSTer build) | 9,550 | | 15 | our `hdl/README.md` [V] |
| VIC-X layers + sprites 64/16, no DMA | 6,801 | | 8.5 | same [V] |
| VIC-X layers only | 5,311 | | 4.5 | same [V] |

TRX64 blocks that a VIC-X build could drop (`Resources.md:21-31`) [V]:

- monitor, Freeze and Timewarp: 3,547 (ring engine 1,362);
- JTAG debug: 700;
- network streams: 690;
- sampler: 643;
- turbo: 323.

The 8-SID path is 1,861; going to 2 SIDs saves some of that [I].

---

## 3. Mapping VIC-X onto their C64

VIC-X's hooks and what the MiSTer port does (`C64X_MiSTer rtl/fpga64_sid_iec.vhd:674-760`) [V], against where they
would go in icepi/kawari [V for the location, I for the change]:

| VIC-X needs | C64X_MiSTer | TRX64 (icepi/kawari) |
|---|---|---|
| `clk`, `pix_ce` every 4 clocks | `clk32`, `enablePixel` | dot4x `clk`; a `dot_rising` phase inside kawari. Expose it as a strobe aligned with `pixel_color3` |
| `vic_idx`, `vic_rgb` | `vicColorIndex`, palette lookup | `pix_color` (`vicii.v:149`); RGB from a dot4x-domain mirror of `pal_ram` (the host's copy is in another domain) |
| `vic_bg`, `vic_win`, `vic_border` | added to `video_vicii_656x.vhd:1404-1409` | **new outputs in kawari `pixel_sequencer.v`** at the mux `:276-306` (bg = the `b0c_d2` cases and no sprite pixel; border = `main_border_stage0`), carried through the stage-3 pipeline in `vicii.v` to line up with `pixel_color3` |
| `line_start`, `frame_start`, `raster_y` | from `vicRasterY` | from `pix_y` changes, as on the MiSTer |
| `cpu_wr`/`cpu_rd` one-clock strobes, `vic_cs`, `cpu_addr[9:0]` | `sysCycle = CYCLE_CPUC` | `c64_bus_arbiter.v`: `io_dev == IO_VIC` (`:623`) with a strobe early in phi2-high (`vic_phi2_p`). VIC-X needs ≥ 3 clocks before the CPU samples, and phi2-high is 16 dot4x clocks long [I] |
| `claim` -> mute VIC-II, data mux | `cs_vic_ii <= cs_vic and not claim` | gate `vic_cen` and add a `bus` mux case before `vic_dbo` (`c64_bus_arbiter.v:408-411`) |
| `irq` | OR into the VIC IRQ | OR with `vic_irq` (`c64_top.v:407`) |
| `cpu_halt` (DMA on C64 RAM) | `cpu_ba <= baLoc and not halt` | add `&& !vicx_halt` to `cpu_rdy` (`c64_top.v:592`) |
| `vx_*` memory port | `sdram_vicx.vhd` idle slots | **new adapter**: C64 space -> `c64_mem` port B; VRAM -> BRAM (100T) or DDR2 (50T); XRAM -> DDR2 REU region |
| `bus_addr`, `win_hit`, `win_addr` (XRAM windows) | CPU access redirected to an SDRAM slot | CPU reads are synchronous BRAM here; an XRAM-window read would have to stretch through RDY (writes posted) [I]. That costs a cycle per access, a visible timing difference from VICE |
| `rgb_out` 24-bit | to the MiSTer scaler | **widen `vic_scaler`**: a 9-bit index (VIC-X palette index plus a "stock colour" bit, because entries 0-15 can differ, `vicx.vhd:2235-2290`) with a palette copy on the HDMI side: 32K×9 = 8 BRAM tiles (+4); or RGB444/565 at 12-14 tiles. 24-bit is about 24 tiles [I] |
| `stock_rgb` | `fpga64_rgbcolor` | the app's `C64_PALETTE` writes, mirrored into the dot4x domain |

Other integration points [I]:

- **Timewarp/ring engine:** DMA writes into C64 RAM through port B bypass `trx_engine`'s write log (`wl_we` logs port A
  only, `c64_mem.v:55-60`). Either drop Timewarp in the VIC-X build or log port B as well.
- **Turbo:** leave it off in a VIC-X build, as on the MiSTer.
- **REU sharing:** XRAM is the REU's 16 MB at `0x01000000`, so VIC-X DMA and the REU use the same DDR2 range, as on the
  MiSTer. The REU path (`reu_*`, 16-bit, one access at a time) would sit next to a VIC-X 128-bit client.

### VRAM placement

- **100T: VRAM in block RAM** (32 RAMB36 for 128 KB) behind the `vx_*` adapter. The latency then matches what VIC-X
  already copes with on the MiSTer. Only DMA to and from XRAM sees DDR2 latency, which costs blitter throughput, not
  correctness. BRAM: 60 + 15 + 32 + about 4 (scaler) ≈ **111 of 135** [I]. `EXT_VRAM => false` cannot be used as is,
  because the DMA engine and XRAM windows require `EXT_VRAM` (`hdl/README.md`, step 5). Keep `EXT_VRAM => true` and
  let the adapter serve the VRAM range from BRAM.
- **50T: VRAM must be in DDR2** (only about 14.5 tiles are free, and full VIC-X needs 15 by itself). That needs one of:
  - (a) an adapter in `ui_clk` that fetches 16-byte words and serves the second 8-byte half from a one-word cache, which
    halves the requests for sequential fetches;
  - (b) changing `vicx_layer`/`vicx_sprites` to keep 2-4 reads in flight (tagged);
  - (c) both. Plus top priority for VIC-X in `mig_arb`, just behind cart_fill.
  
  This is VIC-X work, and every testbench would need rerunning against a 0.25-0.75 µs memory model [I].

---

## 4. Integration plan and rough effort

**Route A (recommended): fork TRX64-Ultimate `designs/c64_basic`, build `c64_basic + VIC-X` as a monolith, and pack it
as a large `.cor`** the way `trx64u` is packed (`tools/pack_import_cor.sh`, a `release/imports/<id>.pin`). This keeps
their whole C64 (REU, cartridges, drive) and their CI recipe.

| Step | Work | Effort [I] |
|---|---|---|
| 1 | Fork, build their monolith unchanged for 50T and 100T in our Vivado 2024.1 (theirs is a Docker image, `vivado/`); reproduce their numbers | 2-4 days |
| 2 | Kawari flag outputs (bg/border/window) and the `pix_ce` strobe, aligned with `pixel_color3`; testbench against `video_vicii_656x`'s flags on the same frames | 1 week |
| 3 | Bus glue: strobes, `claim`, data mux, IRQ, RDY halt; turbo off | 3-5 days |
| 4 | `vx_*` adapter: C64 -> `c64_mem` port B, VRAM -> BRAM (100T), XRAM -> DDR2 through a 4th `mig_arb` port; the XRAM-window RDY stretch; GHDL/Verilator bench with `tb_vicx_dma` | 2 weeks |
| 5 | Video: a 9-bit (or 12-bit) `vic_scaler` ring, palette mirror, overlay/menu kept on top | 1 week |
| 6 | Strip for area (Timewarp/monitor, JTAG, streams; check the SID count); build, close timing at 30.5 ns, read utilisation | 1 week (100T), open-ended (50T) |
| 7 | App side: a core ID/descriptor, or reuse `trx64u`'s with a capability bit; `.cor` pack with the 100T IDCODE | 3-5 days |
| 8 | Board bring-up: run t01-t28 and the six demos through `tests/hw/` | needs a board; 1-2 weeks |

**Route B: a large core inside MultiCore** (`cores/vicx64/mono/`, the host copy plus a layer-2 module built from
`cores/c64u` + VIC-X, as `cores/c128/mono` does). This fits their CI (lane `large-<id>`), but it starts from the slimmer
C64U tree. That tree has no REU today; the C128 core shows that REU and RAM in DDR2 can be done (`mono_env`, `TRX_REU=1`,
`RAM_DDR2`). The steps and effort are about the same as Route A, plus learning their lint rules (`check_large_copies.py`,
`layers.txt`, the D24 "no per-core code in coreapp" rule, `[MC] CLAUDE.md:150-155`).

**Route C (DFX partial): not possible.** `pb_l2` is about 16.8 k LUT and a C64 alone measured about 14 k LUT in their
DFX trial (`[TU] docs/specs/T82-vic-check-and-slim.md:22`) [V].

---

## 5. Licences

- VIC-X: GPL-2.0-or-later. Host, icepi glue, kawari, Gideon's blocks and their own code: GPL-3 / GPL-3.0-or-later
  (`[MC] PROVENANCE.md:41,76,84,93-111`) [V]. "Or later" lets the VIC-X files be distributed under GPL-3 as part of
  the combined bitstream, while they stay GPL-2.0-or-later in our repository. **Compatible** [I; standard reading, not
  legal advice].
- reDIP SID/CIA: CERN-OHL-S-2.0. MultiCore treats them as "Available Components" under GPL-3 top levels, with Dag Lem's
  email permission of 2026-10-06 (`PROVENANCE.md:41-44`) [V]. Adding VIC-X does not change that arrangement. We would
  not modify the reDIP files [I].
- Our `C64X_MiSTer` code is not needed for this port (the MiSTer SDRAM controller and glue do not carry over) [I].
- Watch for these: kawari's own licence is GPL-3 (`vicii-kawari/LICENSE`), so the kawari edits stay GPL-3.
  `trx64g` runs Gideon's `ultimate.app` (GPL-3). A VIC-X build should ship with the generic app (the `trx64u` way)
  unless Gideon's app learns about VIC-X [I].

---

## 6. 100T support (fork)

What exists [V]:

- `[MC] ci/bitstream.sh:4-5,38-39`: target `ue2` builds the host for `xc7a100tfgg484-1` (same FGG484 package), on manual
  dispatch only, and publishes nothing (`:24`).
- `host/build.tcl:2-12` and `[TU] designs/c64_basic/build.tcl:3-14` select the part with `TRX_PART` and set
  `FPGA_TYPE = 3`. TRX64-Ultimate T53 built it green (WNS +0.133 ns, `T53-ue2-build.md:91-94`).
- `pb_l2`/`pb_l1` ranges are 50T coordinates. They are valid on the 100T but leave its extra area unused. That does not
  matter for a large core, which has no pblocks (`core-guide.md:171-173`).

What blocks it [V]:

- The installer "accepts only the XC7A50T FPGA and the W25Q128 flash chip" (`[MC] README.md:44-48`). A 100T board runs
  an **S25FL128L** flash (`[MC] ci/emu_kit.sh:7`), which their updaters refuse, so the flash driver, `flash_gate`'s
  checked commands and the boot ROM need work.
- `.cor` packing knows only `IDCODE_XC7A50T = 0x0362C093` (`[MC] tools/cor_pack.py:87`, matching `host-app` `cfw.h`); the
  host refuses another IDCODE at start (`core-guide.md:186`).
- Flash layout: the 100T bitstream is 3.16 MB (`T53-ue2-build.md:98`) against the 50T's 0x220000 bitstream slot (`Resources.md`,
  flash table). T53 found the flash gate covers only below 0x400000 while the 100T app slot runs 0x3C0000-0x580000.
  The large-core flash lock covers "the first 4 MiB" (`core-guide.md:29`).
- Nobody has tested it on a board. Both READMEs list 100T boards as not supported.

**Which boards have a 100T is unclear in their own text.**

- `[MC] README.md:41-44`: "Ultimate 64 Elite II: the same mainboard and the same FPGA as the C64U", "C64C Ultimate: can
  contain the newer XC7A100T", "C77 (XC7A100T)… not supported".
- Their `top.v` comment and T53 instead call the 100T build "UE2 / Ultimate 64 Elite II" (`[MC] host/top.v:38`,
  `ci/bitstream.sh:5`).
- Our own README lists the Commodore 77 as XC7A100T.

**The 100T pinout of the C64C Ultimate and the C77 was not checked.** T53 assumed the UE2 shares the C64U board and
Gideon's one pin file (`T53-ue2-build.md:80-81`).

A fork for 100T would, in order [I]:

1. Build their monolith and the host for 100T as they are (already scripted).
2. Add the 100T IDCODE to `cor_pack.py` and the host app.
3. Make the host's large-core start and flash lock follow the 100T flash layout.
4. Add an S25FL128L driver (installer, boot ROM, `flash_gate`).
5. Board bring-up on a C64C Ultimate or C77, which we do not have.

Steps 2-4 touch their installer and flash code, which can brick a board. Do them with them, not as a silent fork.
Effort: 2-3 weeks of software and gateware, plus board time. With VIC-X on top, §4's plan for the 100T applies.

---

## 7. Risks and open questions

Risks [I]:

1. **50T fit.** Slices are at 99.9 % before VIC-X; a stripped build may still not route.
2. **DDR2 latency** if VRAM lives there (50T): VIC-X fetch needs pipelining, which changes a tested block.
3. **XRAM windows** become a cycle slower than VICE, because the CPU's synchronous BRAM path has to be stretched for DDR2.
4. **Kawari flags.** Kawari's pipeline (stage 3, `main_border_d5`, sprite priority) differs from FPGA64's. `vic_bg`
   being exact on every pixel needs a bench against VICE, as our step 2-4 tests do.
5. **Moving target.** TRX64-Ultimate `main` changes daily, and the public branch differs from what their docs cite
   (`integ-m1` is gone). The pinned release is `main-d94aa68e`.
6. **No 100T board** to test on, and their 100T path is untested by them too.
7. **App rule D24** (no per-core C in `coreapp`) means a VIC-X descriptor needs the maintainer's agreement (`[MC] CLAUDE.md:150-155`).

Open questions (to the author, Alex / Jondalar):

1. Would you take a **VIC-X variant of the TRX64 monolith** as an imported large `.cor` (a new `release/imports/*.pin`),
   or should it be a `cores/<id>/mono` large core in MultiCore?
2. **Which boards really have the XC7A100T** (C64C Ultimate, C77, UE2?), do they share the C64U pinout, and is 100T
   support planned in TRX64-Ultimate ("we are working on it")? Would you accept S25FL128L flash support from us?
3. Is a **4th native `mig_arb` port** acceptable in a large core's host copy, and where in the priority order? Or must we
   share `e_` with `trx_engine`?
4. Is **`0x02000000+` in DDR2** free in a C64 build (hand-over page, app windows, frame ring)?
5. Can the **`vic_scaler` ring widen** to 9-12 bits in a large core's host copy, and can the menu overlay stay on top
   of it as it does now?
6. Can a VIC-X build drop **Timewarp/monitor** (they conflict with DMA writes into C64 RAM through port B), or would
   you want port-B writes logged?
7. **Core ID and app:** reuse the `trx64u` descriptor with a capability bit, or a new descriptor (D24 ledger entry)?

---

## 8. What was not done

- No synthesis or routing of any combination. Every fit figure in §1/§3 is arithmetic on measured parts.
- `hdmi_out.v`, `pix_layer.v` and the hand-over page layout were not read in detail. The contract was read from
  `layer2_ports.txt` and the guides, not port by port.
- DDR2 latency under load was not simulated. The figures are their comments (`ddr2_port.v:5-8,61-65`) plus my estimate.
- The board pinouts of the C64C Ultimate and the C77 were not checked.

---

## 9. Alternative: port the C64X MiSTer core as a new large core

The question: rather than adding VIC-X to their icepi/kawari C64, port `C64X_MiSTer` (branch `vicx`: FPGA64 with the
MiSTer additions and VIC-X already wired in) as a new large core, `cores/<id>/mono` in MultiCore.

### 9.1 Size, measured on both sides

Quartus fit of our current MiSTer build (`C64X_MiSTer/output_files/C64.fit.rpt`, 2026-11-20, Cyclone V: 35,564 of
41,910 ALMs) [V]. Only the parts a port would keep (combinational ALUTs):

| Block | ALUT | M10K | Port needs it? |
|---|---|---|---|
| `fpga64_sid_iec` without VIC-X (6510, VIC-II, CIAs, keyboard, bus logic, 2 SIDs `sid_top` 3,960) | 7,721 | 7 | yes |
| `vicx` | 11,249 | 47 | yes |
| `cartridge` | 1,778 | 0 | yes |
| `reu` | 317 | 0 | yes |
| `iec_drive` (`c1541_multi` 7,562 for two drives, `c1581_multi` 4,530) | 12,119 | 10 | no: use their Gideon 1541 (`cores/common`, about 1,820 LUT, `[TU] docs/wiki/Resources.md:21-31`), which their app already drives |
| `tape_subsystem`, `opl3`, `rtcF83`, `drv_overlay`, `hps_io`, `sdram_vicx` | about 6,000 | | no (MiSTer-only, or optional) |
| `sys/` framework (ascal, OSD, audio, HDMI PLL) | about 7,000 | | no: the host does this |

For the conversion: VIC-X measured 11,378 ALUT in Quartus against 9,550 LUT in Vivado (our `hdl/README.md`), a ratio of
about 0.84 [V]. Applied to the rest [I]:

| | LUT |
|---|---|
| MultiCore host as a large core carries it: C128 total 28,451 minus its layer 2 17,034 (`[MC] cores/c128/mono/reports/b_r6/utilization_hier.rpt`) [V] | 11,417 (about 10,700 without JTAG) |
| MiSTer C64 (6,500) + cartridge (1,500) + REU (270) + Gideon 1541 (1,820) + new glue: register block, BRAM RAM, DDR2 adapters, cart line cache (about 1,500) [I] | about 11,600 |
| For comparison: their icepi "C64 machine" (8-SID path, cartridge, REU, sampler, turbo; no drive, no monitor) [V] | 10,944 |
| VIC-X full / layers + 64/16 sprites, no DMA / layers only [V] | 9,550 / 6,801 / 5,311 |

**50T total: about 31,900 LUT (98 %) with full VIC-X, 29,100 (89 %) without DMA, 27,600 (85 %) with layers only** [I].
That is the same picture as the icepi route. The MiSTer C64 is not smaller once a drive and cartridges are in. Its SID
(two full SIDs) costs about what their 8-SID reDIP does. **On a 100T both routes fit with room to spare.**

### 9.2 What the MiSTer base gains

- **The VIC-X hooks exist and are tested.** The `video_vicii_656x` flags (`colorBg`/`colorWin`/`colorBorder`,
  `rtl/video_vicII_656x.vhd:1404-1409`) and the bus glue (`rtl/fpga64_sid_iec.vhd:674-760`) pass t01-t28 and the six
  demos on the MiSTer [V]. This removes §7 risk 4 (re-creating exact `vic_bg` on kawari's different pipeline), the
  riskiest piece of the icepi route.
- **One VIC-X C64 for both platforms.** Fixes and tests carry over. `tests/hw` behaviour is the same.
- **The same clock.** FPGA64 runs at `clk32` = 31.53 MHz with a 32-state `sysCycle`; their `sys_clk` is the same
  dot4x frequency [V].

### 9.3 What it costs

1. **The memory system has to be rebuilt.** FPGA64 is built around one SDRAM with fixed slots per C64 cycle
   (`hdl/sdram-vram-plan.md:16-35`): C64 RAM, cartridge ROM/RAM (EasyFlash up to 1 MB), GeoRAM, REU and tape all
   answer inside their slot. On the Ultimate:
   - C64 RAM goes to BRAM (16 tiles). That is easy, because BRAM can mimic the slot timing.
   - Cartridge ROM, REU and GeoRAM go to DDR2, at 0.25-0.75 µs per access [I, §2.5]. That is too slow for a
     same-cycle slot. Cartridge reads need a bank line cache like their `cart_fill` (lines of four 128-bit reads,
     `[MC] host/ddr2_port.v:46-50`). REU DMA needs its byte requested a cycle ahead.
   
   This is the largest new piece of work, and it changes `cartridge.v`/`reu.v` behaviour that MiSTer users have tested
   for years [I].
2. **The loaders have to be redone.** On the MiSTer, Main_MiSTer feeds the core: `ioctl` downloads for PRG/CRT/ROMs,
   `sd_*` block access for D64 tracks, OSD status bits (`c64.sv`) [V]. On TRX64 every file comes from the core app
   through the ROM aperture and the RAM/DDR2/drive windows (`[MC] docs/dev/core-guide.md:158-160`) [V]. So we would
   write:
   - a register block;
   - a new core app descriptor: menus, settings, ROM search, PRG inject, CRT load, D64 through the Gideon drive.
   
   All of it falls under their D24 rule (TOML plus generic modules, no per-core C, `[MC] CLAUDE.md:150-155`) [V].
   `trx64u` gets all of this for free today.
3. **The board's real hardware is lost unless we add it back.** The C64 Ultimate has a physical expansion port, SID
   sockets, an IEC port, tape and joystick pins. TRX64 drives them through `SLOT_*`, `sid_sock*`, `IEC_*` and `c2n_*`
   (`[MC] contract/layer2_ports.txt`; `cart_slot`/`slot_port` in their C64) [V]. FPGA64 has no physical cartridge port.
   Reusing their `slot_port`/`cart_slot` (GPL-3) is possible, but it was written against the icepi bus [I].
4. **Their features would not carry over:** Freeze menu, Timewarp, the monitor, Gideon's Ultimate app (`trx64g`), UCI,
   turbo. Users would see a plainer C64 than `trx64u`, next to it in the same menu [I].
5. **ROM images are in our tree.** `C64X_MiSTer/rtl/roms/std_C64.mif`, `chargen.mif`, `jap_C64.mif`, `dol_C64.mif` and
   `rtl/iec_drive/c1541_rom.mif`, `c1581_rom.mif`, `c1541_dolphin.mif` are Commodore/DolphinDOS images [V]. MultiCore
   ships no ROM, and its lint checks for them (`[MC] PROVENANCE.md:221-229`). The port would load ROMs from the user's
   files instead [V/I].
6. **Licence clarity is weaker.** The FPGA64 files (Peter Wendrich: `video_vicII_656x.vhd`, `cpu_6510.vhd`,
   `fpga64_*.vhd`) carry a copyright line and no licence text. `c64.sv` states GPL-2.0-or-later for the whole core
   ("FPGA64 is Copyrighted 2005-2008 by Peter Wendrich … GNU General Public License … version 2 or later") [V]. Several
   `sid/` and `iec_drive/` files carry no licence text either [V]. MultiCore accepts such MiSTer files as recorded,
   "We use them, as all MiSTer and daughter projects do too" (`[MC] cores/c128/PROVENANCE.md:3-5`) [V]. Still, this is
   murkier than icepi (GPL-3.0-or-later headers) plus kawari (GPL-3 licence file). GPL-2.0-or-later combines with the
   GPL-3 host [I].
7. **Their vendoring convention.** MiSTer machines go in pristine, by script, with `SHA256SUMS`, and only a generated
   `gen/` tree is built (`[MC] docs/dev/core-guide.md:200-205`) [V]. Our fork is already modified, so it would be
   vendored as "C64X_MiSTer at commit X" with a NOTICE listing the VIC-X changes [I].

### 9.4 Comparison

| | icepi/TRX64 base (§4 Route A) | C64X MiSTer base |
|---|---|---|
| 50T fit | no for full VIC-X; maybe for layers only | the same |
| 100T fit | yes | yes |
| VIC-II flags for VIC-X | new in kawari: the main correctness risk | done and tested |
| Memory (RAM, cartridge, REU) | already on BRAM/DDR2 with their caches | rebuild from SDRAM slots: the main effort |
| Loaders, app descriptor | `trx64u`'s existing ones, plus VIC-X bits | new, under D24 |
| Real cartridge port, SID sockets, IEC, tape | work | lost, or re-port their `slot_port` |
| Freeze/Timewarp/monitor, Gideon app | can keep (100T) | lost |
| Same code as our MiSTer core | no (a second integration to maintain) | yes |
| Licence clarity | GPL-3 headers throughout (reDIP CERN-OHL-S) | FPGA64 files without licence text |
| Effort [I] | 6-10 weeks + board | about 10-14 weeks + board (memory 3-4 wk, loaders/app 3-4 wk, cart port 1-2 wk, VIC-X glue and video 1-2 wk, area/timing 1 wk) |

**Recommendation** [I]: use their icepi/TRX64 base on a 100T, unless one shared codebase with the MiSTer core matters
more to us than the extra 4-6 weeks and losing the board's real cartridge port and SID sockets. The flag risk of the icepi
route has a direct test available: compare kawari's new flags against `video_vicii_656x`'s flags frame by frame in
simulation. That is cheaper than rebuilding FPGA64's memory system.

A hybrid is also possible: keep icepi's bus and memory, and swap kawari for `video_vicii_656x`. I would not do it.
Kawari generates the phi2 phases, BA/AEC and bus timing the icepi glue runs on (`[TU] cores/icepi/c64_top.v:425-480`,
`c64_bus_arbiter.v`), so it would mean re-deriving all of that [I].
