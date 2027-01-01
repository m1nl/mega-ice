# Source provenance

The initial MegaIce port comes from the IcePi work in Nuked-MD-FPGA at
`a9d3b47`. Git submodules pin the CPU, chipset, USB host and firmware
revisions.
This checkout includes the integration sources, memory images and board
support needed to build without additional HDL checkouts.

| Component | Origin and changes |
| --- | --- |
| [Nuked-MD-FPGA](Nuked-MD-FPGA) | [MegaIce fork](https://github.com/m1nl/Nuked-MD-FPGA) of [nukeykt's core](https://github.com/nukeykt/Nuked-MD-FPGA) at `62d6e48` with MiSTer clock lookahead, bus integration, VDP timing work and YM3438 LUTRAM |
| [pad_io.sv](rtl/pad_io.sv) | [MegaDrive_MiSTer](https://github.com/MiSTer-devel/MegaDrive_MiSTer/tree/c6efd166c6fb960d82eafba8de8451b73ecaab40) six-button logic adapted to the IcePi clock and reset |
| [fx68k](fx68k) | [Jorge Cwik's fx68k](https://github.com/ijor/fx68k). The generated copy carries MegaIce bus-enable and register-file changes, plus the nano-ROM decoder and image from [Frédéric Requin’s 512-row layout](https://github.com/fredrequin/fx68k/commit/00dee30edd4120328b47539510add821000be2a9). See [license](fx68k/LICENSE). |
| [T80](T80) | [T80pa](https://github.com/mist-devel/T80) with a [MegaIce patch](patches/T80.vhd.patch) that registers the block I/O operand in [rtl/T80.vhd](rtl/T80.vhd). |
| [SERV](serv) | [m1nl's SERV fork](https://github.com/m1nl/serv) |
| HDMI, menu, SPI, font, logo tool, IcePi PLL and Diamond configuration | [SNESTang](https://github.com/m1nl/snestang/tree/fea32c19569d596312a678daec443351f0c351c7), including Sameer Puri's HDMI implementation. MegaIce integrates the reset, streaming, color, timing and serializer changes. The [license text](LICENSE) is from SNESTang. |
| [USB host and ROM](usb_hid_host) | [m1nl/usb_hid_host](https://github.com/m1nl/usb_hid_host/tree/cca6895501b6a4f80bcfc1173d365e2916ed0cbb). See [license](usb_hid_host/LICENSE). |
| [SERV firmware](firmware) | [m1nl/tangcore-firmware](https://github.com/m1nl/tangcore-firmware) provides the shared menu, core-specific ROM loaders and SD driver. FatFs carries its notices in the source files. |

Keep upstream notices and the licenses supplied with individual components.
