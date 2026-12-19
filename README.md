# uartrecieverclasstestbench
# UART RX Receiver and Baud Tolerance Testbench

![SystemVerilog](https://img.shields.io/badge/language-SystemVerilog-blue)
![Vivado](https://img.shields.io/badge/simulator-AMD%20Vivado%202025.2-red)
![Testbench](https://img.shields.io/badge/testbench-class--based-green)

A UART receiver with an RX FIFO, plus a class-based SystemVerilog testbench that measures baud-rate tolerance and checks the receiver's behavior under error conditions (too fast, too slow, glitches, bad stop bit). Simulated in AMD Vivado 2025.2.

> **Headline result:** 100% clean reception from about **-5.5% to +4.1%** of nominal bit time. First failures appear at -5.56% and +4.98%.

## Contents

- [Design Under Test](#design-under-test)
- [Testbench Architecture](#testbench-architecture)
- [Results](#results)
- [Bugs Found and Design Upgrades](#bugs-found-and-design-upgrades)
- [Test Execution](#test-execution)
- [Known Gaps / Future Work](#known-gaps--future-work)

## Design Under Test

Based on the Pong P. Chu UART RX, with a FIFO added to prevent overwriting and data corruption, and custom error detection added in the RTL.

| Parameter | Value |
|---|---|
| Frame | 8 data bits (`DBIT=8`), LSB first, no parity, 1 stop bit (`SB_TICK=16`) |
| Oversampling | 16x, one `s_tick` every `DVSR=163` clocks |
| Clock | 100 MHz |
| Clocks per bit | 16 x 163 = 2608 |
| Baud | 100 MHz / 2608 = ~38,344 (about 0.15% below the standard 38,400) |
| FIFOs | 8 deep x 8 bits wide (RX and TX), 4-bit pointers with an extra bit to tell full from empty |

`DVSR=163` is the divisor that 100 MHz / (16 x 38,400) = 162.76 rounds to. Results are measured in clock cycles per bit, so the tolerance percentages do not depend on the clock frequency.

- **Top (`top_module`):** baud generator, UART RX, RX FIFO, TX FIFO, UART TX. Ports include `rx`, `rd_uart`, `r_data`, `rx_empty`, `wr_uart`, `w_data`, `tx_full`.
- **FIFO:** flags are combinational and `r_data` is read asynchronously. The RX FIFO `full` is unconnected, so bytes arriving while full are dropped.

### Receiver FSM and error detection

FSM states: idle, start, data, stop.

- **Start bit:** `rx` is re-checked at tick 7 (mid-bit). If high, the FSM returns to idle (glitch rejection).
- **Data bits (multi-vote):** `rx` is sampled at ticks 13, 14 and 15. The bit is accepted only if all three agree (unanimous vote). On disagreement the byte is forced to `0xFF`. This catches the **fast / very fast** cases and glitches.
- **Stop bit:** `rx` is sampled at tick 13. If low, the byte becomes `0xFE`. This catches the **slow / very slow** cases and bad stop bits. `rx_done_tick` fires at tick 15.

| Error code | Meaning | Detected by |
|---|---|---|
| `0xFF` | Vote disagreement / glitch / too fast | Multi-vote sampling |
| `0xFE` | Bad stop bit / too slow | Stop-bit check |

## Testbench Architecture

Class-based: `packet`, `generator`, `driver`, `monitor`, `scoreboard`, `env`, with a `uart` interface and mailboxes between components.

```mermaid
flowchart LR
    gen[generator] --> mbxd[(mailbox)]
    mbxd --> drv[driver]
    drv --> dut["DUT: UART RX"]
    dut --> fifo[RX FIFO]
    fifo --> mon[monitor]
    mon --> mbxm[(mailbox)]
    mbxm --> sb[scoreboard]
    gen --> mbxs[(mailbox: expected)]
    mbxs --> sb
```

- **Packet:** random 8-bit data, an error type, and a per-packet `bit_clk` (clocks per bit; nominal 2608 = 16 x 163).
- **Driver:** bit-bangs `rx` at the packet's `bit_clk`, driving at the negedge. Each frame starts on a multiple of 26080 clocks (frames longer than one slot are padded to the next multiple).
- **Monitor:** reads the RX FIFO whenever `rx_empty` is low.
- **Scoreboard:** classifies each byte as CLEAN (exact match), FLAGGED (`0xFF` or `0xFE`) or GARBAGE, and prints clean counts per `bit_clk`.

> [!NOTE]
> A flag code that happens to equal the data byte sent counts as clean. For example, data `0xFE` that the receiver flags as `0xFE` is counted as clean.

### Error types

| Type | `bit_clk` | Meaning |
|---|---|---|
| FAST | 2342-2607 | Sender up to ~10% fast |
| VERY_FAST | 1304 | 2x speed |
| SLOW | 2609-2869 | Sender up to ~10% slow |
| VERY_SLOW | 5216 | 0.5x speed |
| GLITCHED | 2608 | One data bit flipped for 163 clocks (one tick), random bit 0-7 |
| BAD_STOP | 2608 | Stop bit held low, raised only for the last 163 clocks |
| NONE | 2608 | Clean frame (control) |

## Results

1000 packets per run. FAST, SLOW, GLITCHED and BAD_STOP runs reported `sent=1000 monitor_got=1000`. VERY_SLOW reported `monitor_got=1639` and VERY_FAST did not complete (770 received), both discussed below.

### Baud tolerance

| Side | Last 100% clean | First failure seen |
|---|---|---|
| Fast | `bit_clk` 2464 (-5.52%) | 2463 (-5.56%): 4/5 clean; 2429 (-6.86%): 4/6 clean |
| Slow | `bit_clk` 2716 (+4.14%) | 2738 (+4.98%): 4/5 clean |

- Everything from 2577 to 2607 (fast side) is 100% clean.
- Slow side: 0 clean from 2841 (+8.9%) through 2869 (+10%).
- The window is asymmetric: about -5.5% to +4.1%.

### Other error types

- **GLITCHED:** all 1000 frames were received (`monitor_got=1000`), and every frame visible in the screenshot returned `0xFF`, so the multi-vote check flags the glitches. The report shows 3 of 1000 clean. That is most likely packets whose data byte was `0xFF` (the scoreboard counts an equal byte as clean), not glitches that slipped through, but the full log was not checked.
- **BAD_STOP:** all 1000 frames were received (`monitor_got=1000`). Every frame visible in the screenshot returned `0xFE` except the last, which was sent as `0xFF` and came back as `0xFF`. The report shows 9 of 1000 clean. Because the scoreboard counts a byte as clean when it equals the data sent, packets whose data byte is `0xFE` (the flag equals the data) or `0xFF` (the stop check is skipped, see Known Gaps) count as clean even though the receiver behaved as designed. With random 8-bit data, about 8 of 1000 packets are expected to be one of those two values, so the 9 may be mostly or entirely chance. The full log was not checked for bad stop bits that slipped through on other data values.
- **VERY_FAST (2x):** only 770 of 1000 frames reached the scoreboard (about 23% lost). Of those, nearly all returned `0xFF` as intended. A small fraction came back as other values close to `0xFF` (`0xFE` down to `0xF8`, plus `0x7E`, `0x3F` and `0xBF`), so they were not flagged correctly. The run does not complete (see Known Gaps).
- **VERY_SLOW (0.5x):** data is garbled, which is the expected conclusion. 5 of 1000 came back clean. The visible frames are a mix of `0xFE`/`0xFF` flags and garbage values (e.g. 248, 158, 224, 152, 230), so the error codes catch many frames but a large share pass through as garbage. `monitor_got=1639` for 1000 sent, so the receiver outputs more bytes than were sent. This is probably because a half-speed frame is long enough to be decoded as more than one short frame. In that case the in-order pairing of sent and received bytes is misaligned, so the per-line pairs and the clean count are unreliable for this case.

> [!NOTE]
> **VERY_FAST and VERY_SLOW are extreme cases.** Double speed and half speed are far outside the baud tolerance window measured above. The VERY_FAST frame loss and the VERY_SLOW garbled data are expected, since this UART is not equipped to handle such extremes. These cases are included to see how the error codes behave when the receiver is pushed well past its limits, not as supported operating conditions. The practical limit is the tolerance window above.

## Bugs Found and Design Upgrades

**Baseline.** The design started as the basic Pong P. Chu UART RX, with no error reporting.

**Hypothesis.** The testbench can only tell good frames from bad ones if the receiver signals bad frames, so error detection had to be added to the RTL.

**Coverage.** I listed the error conditions a UART receiver can run into and made each one a testbench error type: FAST, VERY_FAST, SLOW, VERY_SLOW, GLITCHED and BAD_STOP, plus NONE as a clean control case.

### Bug 1: premature transition to the stop state (fast side)

With a fast sender, the receiver returned garbage values even close to the boundary conditions.

- **Root cause:** the FSM terminated prematurely into the stop state when the data bit count was not `DBIT-1`, so the frame was cut short and the byte was wrong.
- **Fix:** the FSM now moves from data to stop only when `n == DBIT-1`, in every branch of the data state.
- **Result:** after the fix, the receiver gave correct results.

### Bug 2: false start bits accepted (slow side)

Slow senders malfunctioned, and extra frames flooded the scoreboard.

- **Root cause:** a wrong start bit was not being rejected. The start state's `rx == 0` check did not work, so false starts were accepted as real frames and produced extra bytes.
- **Fix:** the start state now re-samples `rx` at tick 7 (mid-bit) and returns to idle if it is high.
- **Result:** the extra frames stopped and the slow-side results became correct.

### Design choices made in response

- **Multi-vote sampling** (ticks 13, 14, 15, unanimous): any disagreement forces the byte to `0xFF`. Detects fast and very fast senders, and glitches.
- **Stop-bit check** (`rx` low at tick 13): forces the byte to `0xFE`. Detects slow and very slow senders, and bad stop bits.
- **RX FIFO:** added to prevent overwriting and data corruption.

The limits of these choices are listed under [Known Gaps](#known-gaps--future-work).

### Before and after the fixes

Runs of the original RTL, 1000 packets each, one error type per run. Every error-type run returned more bytes than were sent (`monitor_got` above 1000), and the clean counts were very low (see the table). The clean control (NONE) passed even before the fixes.

| Error type | `bit_clk` | Clean (pre-fix) | `monitor_got` (pre-fix) | Screenshot |
|---|---|---|---|---|
| NONE (control) | 2608 | 1000 of 1000 | 1000 | [noerror](images/noerror1000datapoints.png) |
| FAST | 2577-2607 | 2 clean values in the range shown (1 of 4 at 2590, 1 of 2 at 2599) | 1102 | [fast](images/fast1000datapoints.png) |
| SLOW | 2841-2869 | 0 in the range shown | 1322 | [slow](images/slow1000datapoints.png) |
| GLITCHED | 2608 | 3 of 1000 | 1474 | [glitched](images/glitched1000datapoints.png) |
| BAD_STOP | 2608 | 4 of 1000 | 1283 | [badstop](images/badstopbit1000datapoints.png) |
| VERY_FAST | 1304 | 3 of 1000 | 1398 | [veryfast](images/veryfast1000datapoints.png) |
| VERY_SLOW | 5216 | 7 of 1000 | 2077 | [veryslow](images/veryslow1000datapoints.png) |

After the fixes, VERY_FAST drops to 770 received frames (see Known Gaps). The extra frames had been inflating the pre-fix count (1398), so the fixes likely exposed the real frame loss that was hidden behind them. This is my reading, not confirmed.

<details>
<summary><b>Before / after screenshots</b> (FAST, SLOW, GLITCHED, BAD_STOP, VERY_SLOW)</summary>

#### FAST side

Before: nearly every `bit_clk` from 2577 to 2607 had 0 clean frames, and 1102 bytes arrived for 1000 sent. After: every `bit_clk` from 2577 to 2607 is 100% clean, and `monitor_got=1000`.

| Before | After |
|:---:|:---:|
| <img src="images/fast1000datapoints.png" width="440" alt="FAST side before the fix"> | <img src="images/fast_after_fix.png" width="440" alt="FAST side after the fix"> |

#### SLOW side

Before: the range shown is beyond the tolerance window, so 0 clean is expected, but 1322 bytes arrived for 1000 sent. These are the extra frames from false starts. After: still 0 clean in this range, as expected, but `monitor_got=1000`, so the extra frames are gone.

| Before | After |
|:---:|:---:|
| <img src="images/slow1000datapoints.png" width="440" alt="SLOW side before the fix"> | <img src="images/slow_after_fix.png" width="440" alt="SLOW side after the fix"> |

#### GLITCHED

Before: 1474 bytes arrived for 1000 sent, and the values were a mix of `0xFE`, `0xFF` and garbage. After: 1000 received, and the visible frames all return `0xFF`.

| Before | After |
|:---:|:---:|
| <img src="images/glitched1000datapoints.png" width="440" alt="GLITCHED before the fix"> | <img src="images/glitched_after_fix.png" width="440" alt="GLITCHED after the fix"> |

#### BAD_STOP

Before: 1283 bytes arrived for 1000 sent, with 4 of 1000 clean and a mix of `0xFE`, `0xFF` and garbage values. After: 1000 received, with 9 of 1000 counted clean (see the Results section for what clean means here).

| Before | After |
|:---:|:---:|
| <img src="images/badstopbit1000datapoints.png" width="440" alt="BAD_STOP before the fix"> | <img src="images/badstop_after_fix.png" width="440" alt="BAD_STOP after the fix"> |

#### VERY_SLOW

Before: 2077 bytes arrived for 1000 sent, with 7 of 1000 clean. After: 1639 bytes arrived for 1000 sent, with 5 of 1000 clean. The count dropped but is still above 1000, which is expected at half speed (see the Results note), unlike FAST and SLOW where the extra frames are gone.

| Before | After |
|:---:|:---:|
| <img src="images/veryslow1000datapoints.png" width="440" alt="VERY_SLOW before the fix"> | <img src="images/veryslow_after_fix.png" width="440" alt="VERY_SLOW after the fix"> |

</details>

## Test Execution

- Simulated in AMD Vivado 2025.2. Sim top: `tb_top` (`always #5`, a 10 ns clock period, i.e. 100 MHz).
- Use `run all`. A full 1000-packet run takes roughly 1-2 minutes of wall time.
- The generator constrains the error type in `generator.run()`. Edit the `errortypes inside {...}` constraint to choose which type(s) to run.

### Files

```text
UART_Reciever_Transmitter.sv   RTL: top_module, baud generator, UART RX, UART TX, FIFO
UARTTestbench.sv               Testbench: uart interface, packet, generator, driver,
                               monitor, scoreboard, env, tb_top
images/                        Screenshots used in this README
```

### Run steps

1. Create a Vivado 2025.2 project and add both files (the RTL as a design source, the testbench as a simulation source).
2. Set `tb_top` as the simulation top.
3. Choose the error type to test by editing the `errortypes inside {...}` constraint in `generator.run()`.
4. Run Simulation, then type `run all` in the Tcl console.
5. Read the per-`bit_clk` clean counts printed at the end of the run.

## Known Gaps / Future Work

### Accepted limitations

- **VERY_SLOW stop-bit weakness:** the `0xFE` check only fires if `rx` is low at the stop sample. At half speed, frames where the line is high there pass as normal frames even though the data is garbled. Left as is, since the main conclusion is that half-speed data is garbled.
- **VERY_FAST (2x speed) is outside the design's range:** only 770 of 1000 frames were received, and the scoreboard blocks waiting for the rest, so `$finish` is never reached. A few received bytes are also unflagged near-`0xFF` values. This is expected, since double speed is far beyond the tolerance window and the UART is not built to handle it. After the first lost frame, the scoreboard's in-order pairing of sent and received bytes is misaligned, so per-line fed/received pairs are unreliable.
  - **Optional improvement (untested), testbench side:** add a timeout to the scoreboard so a lost frame is counted as dropped instead of blocking the run, and report `dropped=` and `monitor_got=` at the end.
  - **Optional improvement (untested), RTL side:** a resync hold-off, where after a rejected start or a finished frame the receiver waits for the line to stay high for a full bit time (16 ticks) before accepting a new start bit. This may help if the frame loss comes from the receiver losing sync mid-frame, which is a hypothesis and not confirmed.
- **In-band error codes:** `0xFF` and `0xFE` are ordinary data values, so a legitimate `0xFE` or `0xFF` byte is indistinguishable from an error.
- **BAD_STOP on `0xFF` data is not flagged:** the stop check only runs when the byte is not already `0xFF`, so a bad stop bit on a `0xFF` byte comes out as `0xFF`, indistinguishable from a good byte. Slip-throughs on other data values were not confirmed. By my reading of the code, the stop sample lands roughly 6 ticks into the 16-tick stop bit, well before the restored high level in the last tick, so the check should be reliable for other values, but this was not checked against the full log. The report's 9 clean count is consistent with chance (see Results).

### Not done yet

- **Coarse statistics:** each `bit_clk` value gets only about 1-8 random samples out of 1000 packets, so percentages near the edges are rough. The sweep is not a deterministic step sweep.
- **No `rx` synchronizer** on the input.
- **RX FIFO overflow** is silent (`full` unconnected).
- No functional coverage or assertions yet.
- TX path is part of the top level but not verified here.
