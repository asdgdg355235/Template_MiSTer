# Adopting MCL3 on a native core

The pinned [MCL3 v1 specification](https://github.com/asdgdg355235/Template_MiSTer/blob/12d966dd0dd081ef5b4052246a165313835a5a30/docs/component-lut-v1.md) defines the file and arithmetic. NES uses the same coefficients, vertex order, endpoint handling, rounding and Pr/Y/Pb pin order. The NES and Template copies of `sys/component_lut.sv`, `component_video.sv` and `component_upload.sv` are identical in this revision.

Enable `MISTER_COMPONENT_LUT` in the target QSF and instantiate the three modules on the native analog path. The independent `MISTER_COMPONENT_M10K` definition selects the Cyclone V simple dual-port primitive inside each instantiated parity bank. Omitting the feature removes the instances. NES keeps HDMI enabled. Template retains its previous no-HDMI build default.

The B address register samples on clock1 with an unregistered B output. The earlier RTL address register is separate. Keep both for the seven-edge pipeline. Clock0 writes one 36-bit word at a time. The eight depths are 729, three at 648, three at 576 and 512. Check whether the fitter packs the explicit depths into the expected 23 physical M10Ks. Yosys' standard inferred M10K mapping has only one clock signal, so its shared-clock resource result cannot validate this configuration.

## Gamma and output selection

Trace the core's gamma, scan doubling, blanking, stock RGB and HDMI connections before enabling the wrapper. The example Template core leaves gamma disconnected. The NES integration exports the original pixel at the gamma output register, carries it alongside ordinary RGB through the mixer, and shares the VGA OSD bitmap. Use `SEPARATE_RGB=1` to index the LUT with this aligned `uncorrected_rgb`; the legacy encoder always takes `din`. Original palette and display transfer functions are distinct. The lookup input is a code value, without linearization in the FPGA.

Drive `eligible` from the physical analog route. For NES this excludes disconnected/disabled analog, framebuffer or scaled output, RGB, YC and mixer scan doubling. Decoded NES composite palette RGB remains a native input when sent to YPbPr. Qualify the pixel with its delayed mixer selection. Feed the wrapper's final `selected` signal back to the uploader. Separate enable and eligibility tracking lets the ARM display the actual selected correction. Keep shared HDMI, direct-video and composite inputs on ordinary RGB. A common gamma inhibit before this fan-out would change those outputs.

## Optional system status extension

CAP remains 0xc301. Existing loaders can still use the v1 sequence. A STATUS high byte of 0xc3 identifies the extended interface. Low bits 0–4 retain their meanings. Bit 5 is the system enable request, bit 6 reports synchronized route eligibility, and bit 7 returns the synchronized video output selection qualified by eligibility. A transition can be observed in progress; the bits cross independently. Enable acknowledgement alone does not identify the active output.

Extended loaders may send one payload word in a CAP transaction. 0x4f46 requests frame-boundary bypass while retaining a validated table. 0x4f4e re-enables it after bypass is ready. Check bit 3 before either operation. Wait for bit 1 on bypass or bits 0 and 5 on enable. File changes still use destructive DISABLE, wait for bit 1, BEGIN, sequential DATA and checked COMMIT. A failed or interrupted write cannot qualify a table. Disabling a pending enable completes the outstanding handshake first. The video domain drains six clocks of selected samples before releasing the write grant. Async reset assertion clears stale pixel selects even when the video PLL stops. Release uses two edges in each clock domain.

The deployed Groovy FPGA returns only v1 status. ARM uses its original framed uploader on that core and labels an acknowledged enable as unconfirmed. The extra CAP payload requires explicit extension detection.

See the [NES integration and reproduction guide](https://github.com/asdgdg355235/NES_MiSTer/tree/feature/component-3d-lut/docs) for test coverage and local fitting instructions.
