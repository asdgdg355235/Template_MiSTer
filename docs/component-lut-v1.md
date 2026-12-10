# MCL3 component LUT version 1

The native analog path takes eight bits each of red, green and blue after scanlines and the VGA OSD. The table returns unsigned full-range Y, Pb and Pr. The neutral chroma byte is 128. The analog connector carries **Pr on R, Y on G and Pb on B**. Black blanking uses bytes 128, 0 and 128 on those pins. The output driver retains its original sync polarity, sync-on-green switching and DAC wiring.

## File

An `.mcl` file contains exactly 29,494 bytes. All multibyte integers are little-endian. Reject a different version, dimensions, precision, channel count, byte count, trailing data, reserved bits or checksum.

| Byte offset | Size | Value |
| --- | ---: | --- |
| 0 | 4 | ASCII `MCL3` |
| 4 | 1 | Version 1 |
| 5 | 1 | Edge length 17 |
| 6 | 1 | Component precision 12 |
| 7 | 1 | Channels 3 |
| 8 | 4 | Payload size 29,478 |
| 12 | 4 | CRC-32/ISO-HDLC over payload bytes, identical to Python `zlib.crc32` |
| 16 | 29,478 | 4,913 triples of unsigned 16-bit Y, Pb, Pr with bits 15–12 zero |

Entry index is `(r * 17 + g) * 17 + b`. Blue varies fastest. Each axis has byte coordinates 0, 16, 32, …, 240, 255. Each output lane has four fractional bits below the DAC byte. The v1 interface discards those four bits after interpolation. A 12-bit vertex value of 2048 therefore emits byte 128. The intended DAC depth, PWM setting and decoder belong to the offline fit and report. A board cannot infer those choices from the header.

## Interpolation

For each input axis, select cell `x >> 4` and residual `n = x & 15`. The fraction in units of 1/256 is `16*n` for cells 0 through 14. In cell 15 it is `17*n + (n >= 8)`, the nearest integer to `256*n/15`. At input 255 it reaches 256 and selects the endpoint exactly.

Sort the three fractions in descending order. Equal fractions use red before green before blue. Start at the lower vertex V0 and increment one axis per step in that order to obtain V1, V2 and V3. For each channel independently the output is

```text
A = 256*V0 + high*(V1-V0) + middle*(V2-V1) + low*(V3-V2)
Q = clamp((A + 128) >> 8, 0, 4095)
```

The fractions yield nonnegative barycentric weights whose sum is 256. Differences are signed 13-bit values, fractions are zero-extended before signed multiplication, and products and sums have 23 signed bits. The largest positive rounded accumulator is 1,048,448. The same value is approached from both sides of a shared simplex face before fraction and output quantization.

The [native-core integration guide](component-native-cores.md) describes the optional status extension and independent-clock RAM implementation.

## System UIO

Select system UIO, transfer one zero-extended 16-bit command, transfer the listed words, then deassert chip select. Each chunk is a distinct transaction. Command replies occupy the 16-bit system reply bus. The audited shared decoders are `sys/sys_top.v` and `sys/hps_io.sv` in both trees. Groovy also decodes 0xf0 through 0xf8 in `rtl/hps_ext.v`.

| Command | Payload words | Reply or effect |
| --- | --- | --- |
| 0x6d CAP | None | Require exactly 0xc301. Return to legacy operation for any other reply. |
| 0x6e STATUS | None | Bit 0 acknowledges the committed enable request in the video domain. Bit 1 permits a new upload after bypass. Bit 2 indicates loading, bit 3 a valid complete table and bit 4 a transfer error. |
| 0x72 DISABLE | None | Invalidate the table, cancel loading and request bypass. Poll status bit 1 before BEGIN. |
| 0x6f BEGIN | None | Reset the entry counter, write coordinates and CRC. Enter loading only after bypass acknowledgement. |
| 0x70 DATA | Entry index, then 1 to 32 Y/Pb/Pr triples | Index must equal the next expected entry. Reject a short triple, a gap, a repeat, a reserved bit, an empty chunk or overflow. |
| 0x71 COMMIT | CRC low word, CRC high word | At deselect, check both words, CRC and count 4,913. Request activation on success. Poll bits 0 and 3. |

The command interface lives in the framework. The core keeps its original `hps_io` instantiation. The optional high HPS_BUS bit carries the native video LUT gate to the shared gamma bus. The original gamma enable and curve survive bypass and uploads. A future core adopting this option needs the matching bus width through `emu` and a gamma stage that honors that bus. Native YPbPr mode qualifies the correction. Scaled output and YC keep their own routes.

The controller writes one complete RAM word on receipt of Pr. It advances B, G, then R and updates the reflected CRC over the received low and high bytes. The single RAM copy remains bypassed throughout loading. Request and acknowledgement cross through two registers per direction. The video side applies a mode change at the rising VGA VSync in vertical blank. When disabling an in-flight activation, the controller completes the outstanding handshake before authorizing RAM writes. The reset synchronizer releases the video side after two edges. Reprogramming or resetting the FPGA invalidates RAM contents until a new upload commits.

## Storage and latency

`sys/component_lut.sv` partitions vertices by the three low coordinate bits. A cube has one corner per parity bank. Every video edge reads one candidate from each of eight banks in parallel, then the interpolation stage selects the four vertices of the active tetrahedron. The dense bank index uses strides of 8 or 9. Each stride uses a shift and addition.

| Bank dimensions | Banks | Entries per bank | 256×40 M10Ks per bank |
| --- | ---: | ---: | ---: |
| 9×9×9 | 1 | 729 | 3 |
| Permutations of 9×9×8 | 3 | 648 | 3 |
| Permutations of 9×8×8 | 3 | 576 | 3 |
| 8×8×8 | 1 | 512 | 2 |

The banks store 176,868 payload bits. A 256×40 mapping consumes 23 M10Ks, versus 80 for four independent full copies at 20 blocks per copy. A dual-read replicated scheme could trade two complete copies and true-dual-port width restrictions for fewer read multiplexers. Time-multiplexed serial reads would need a faster internal clock to sustain an input every cycle. A four-bank scheme based on coordinate sum modulo four gives each chain four different banks but needs chain-dependent addresses and different packing. Parity banks use fixed neighbor addresses irrespective of the fraction sorting.

| Sampling edge | Operation |
| ---: | --- |
| 1 | Register bank addresses, bank order and fractions |
| 2 | Synchronous RAM reads |
| 3 | Select four vertices |
| 4 | Register signed differences and origin |
| 5 | Nine registered products |
| 6 | Add product pairs and shifted origin |
| 7 | Round and clamp. Emit pixel with HSync, VSync, CSync and DE. |

Edge 1 samples the input. Edge 7 produces the result six full periods later. The original `vga_out` has three register stages. A compiled-in table adds four stages to the native path in both modes so switching the LUT preserves raster phase. There is no clock-enable throttle, line buffer or frame store. Repeated RGB samples from a core with a slower pixel enable pass through on consecutive video clocks. Omitting the feature macro restores the original three-stage path.

Yosys 0.52 `synth_intel_alm` on `tests/component_resource.sv` mapped 23 M10Ks, zero MLABs, nine 18×18 multipliers, 1,486 flip-flops and 2,431 ALUT/arithmetic cells. Both target cores drive CLK_VIDEO and the HPS bus clock from their core PLL clock, as modeled by the harness. The legacy `vga_out` mapped 280 flip-flops and 406 ALUTs. The difference is 1,206 flip-flops and 2,025 ALUT/arithmetic cells before placement and register packing. A rough planning range of 1,013 to 2,025 ALMs assumes one or two of those cells per ALM. Register packing, memory routing and surrounding logic can move the fitted count outside that range. Nine 18×18 operations can occupy five to nine variable-precision DSP blocks depending on packing. Groovy adds ten alignment registers for its PWM output.

The reusable RAM code also permits independent write and read clocks. Icarus tests that configuration. Yosys 0.52's Cyclone V M10K mapping rule requires matching port clocks and mapped an independently clocked harness to distributed RAM. Review the physical RAM report when adopting the module on a different core. Intel lists 256×40 as a supported Cyclone V M10K configuration. [Cyclone V Device Handbook, volume 1, chapter 2](https://www.intel.com/programmable/technical-pdfs/683375.pdf)

## Verification and local build

From the framework checkout, the resource experiment uses

```sh
yosys -p 'read_verilog -sv sys/component_video.sv sys/component_lut.sv sys/vga_out.sv sys/component_upload.sv tests/component_resource.sv; synth_intel_alm -top component_resource -noiopad -noclkbuf'
```

The target QSF defines `MISTER_COMPONENT_LUT=1` and `MISTER_DEBUG_NOHDMI=1`. To build a resource-constrained core with the original color path, remove the `MISTER_COMPONENT_LUT` definition. A zero value still defines a Verilog macro. From a local Quartus shell in the checkout, use the command for the chosen project.

```sh
quartus_sh --flow compile Template
# In the Groovy checkout
quartus_sh --flow compile Groovy
```

Check the inferred bank depths, M10K/DSP use, setup and hold slack at all enabled corners, TNS and unconstrained paths. Inspect both directions of the request/acknowledgement synchronizers in a design with independent clocks. The shell has pre-existing I/O exceptions in `sys/sys_top.sdc`. Check the raster pins against the DAC interface and verify no new datapath has an exception. The acceptance target is nonnegative setup and hold slack and zero TNS. The Yosys counts describe a module mapping. Quartus fitting and physical timing remain local validation steps.
