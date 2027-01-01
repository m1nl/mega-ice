"""Create an IcePi Diamond project from the local checkout."""

import argparse
import os
from pathlib import Path
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

LATTICE = Path(__file__).resolve().parent
ROOT = LATTICE.parents[1]
RTL = ROOT / "rtl"
MD = ROOT / "Nuked-MD-FPGA"
SERV = ROOT / "serv"
USB = ROOT / "usb_hid_host"
DEVICES = {
    "icepi-zero": "LFE5U-25F-6BG256C",
    "icepi-xl": "LFE5U-45F-6BG256C",
}


def sources(out):
    yield MD / "md_fm_delay.sv"
    yield from sorted(MD.glob("ym3438*.v"))
    yield MD / "ym_lib.v"
    for name in ("T80_Pack", "T80_ALU", "T80_Reg", "T80_MCode"):
        yield ROOT / "T80" / (name + ".vhd")
    yield RTL / "T80.vhd"
    yield ROOT / "T80/T80pa.vhd"
    yield RTL / "md_regfile.sv"
    yield RTL / "fx68k.sv"
    yield ROOT / "fx68k/fx68kAlu.sv"
    yield ROOT / "fx68k/uaddrPla.sv"
    yield MD / "ym7101.v"
    yield RTL / "pad_io.sv"
    for name in ("fc1004", "ym6045", "ym6046", "tmss", "md_board"):
        yield MD / (name + ".v")
    for name in ("vram", "md_chip", "md_pll", "rst_sync", "md_host", "md_sdram",
                 "md_audio", "md_video", "top"):
        yield RTL / (name + ".sv")
    for name in ("usb_hid_host.sv", "ukp.sv", "hid.sv", "usb_hid_host_rom.v"):
        yield USB / "rtl" / name
    yield LATTICE / "ecp5_pll.v"
    yield from sorted((RTL / "hdmi").glob("*.sv"))
    for name in ("simpleuart", "simplespimaster", "spiflash", "textdisp",
                 "textdisp_ram", "spi_master", "iosys_serv"):
        yield RTL / "iosys" / (name + ".v")
    yield from sorted((SERV / "rtl").glob("serv_*.v"))
    for name in ("servile", "servile_arbiter", "servile_mux"):
        yield SERV / "servile" / (name + ".v")
    yield out / "md.sdc"
    yield out / "md.lpf"


def project(out, device, directives):
    prj = ET.Element("BaliProject", version="3.2", title="md",
                     device=device, default_implementation="impl")
    ET.SubElement(prj, "Options")
    impl = ET.SubElement(prj, "Implementation", title="impl", dir="impl",
                         description="", synthesis="synplify", default_strategy="Strategy1")
    options = ET.SubElement(impl, "Options", VerilogStandard="System Verilog", top="top")
    # Diamond quotes space-separated names as a single Synplify directive.
    options.set("VERILOG_DIRECTIVES", ";".join(directives))
    types = {
        ".sdc": ("Synplify Design Constraints File", "SDC"),
        ".lpf": ("Logic Preference", "LPF"),
        ".vhd": ("VHDL", "VHDL"),
    }
    for path in sources(out):
        if not path.is_file():
            raise SystemExit(f"Missing {path}. Initialize the Git submodules first.")
        kind, short = types.get(path.suffix, ("Verilog", "Verilog"))
        src = ET.SubElement(impl, "Source", name=str(path), type=kind, type_short=short)
        ET.SubElement(src, "Options")
    ET.SubElement(prj, "Strategy", name="Strategy1", file="md.sty")
    ET.indent(prj)
    ET.ElementTree(prj).write(out / "md.ldf", encoding="UTF-8", xml_declaration=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("board", choices=DEVICES)
    board = parser.parse_args().board
    ym_dac = os.environ.get("YM_DAC", "2612")
    if ym_dac not in ("2612", "3438"):
        parser.error("YM_DAC must be 2612 or 3438")
    # Translate the simulators' +define+ flags into Diamond directives.
    directives = [flag.removeprefix("+define+")
                  for flag in (LATTICE / "defines.f").read_text().split()]
    if ym_dac == "3438":
        directives.append("MD_YM3438")
    for option in ("AUDIO_FILTER", "AUDIO_RESAMPLER"):
        value = os.environ.get(option, "1")
        if value not in ("0", "1"):
            parser.error(f"{option} must be 0 or 1")
        if value == "0":
            directives.append(f"MD_NO_{option}")
    config = ROOT / "boards" / board
    out = ROOT / "build" / (board + os.environ.get("MD_SUFFIX", ""))
    impl = out / "impl"
    impl.mkdir(parents=True, exist_ok=True)
    subprocess.run([sys.executable, ROOT / "tools/patch_fx68k.py"], check=True)
    subprocess.run([sys.executable, ROOT / "tools/patch_t80.py"], check=True)
    for path in (ROOT / "fx68k/microrom.mem", RTL / "nanorom.mem",
                 USB / "rom/usb_hid_host_rom.mem", RTL / "iosys/font.hex"):
        shutil.copyfile(path, impl / path.name)
    subprocess.run([sys.executable, ROOT / "tools/logo_bin_to_hex.py",
                    LATTICE / "megaice.txt", impl / "megaice.hex"], check=True)
    shutil.copyfile(config / "md.sty", out / "md.sty")
    for ext in ("sdc", "lpf"):
        parts = (["pins"] if ext == "lpf" else []) + ["clocks", "cpu", "regfile", "fm"]
        files = [LATTICE / "constraints" / f"{name}.{ext}" for name in parts]
        # Diamond accepts one active LPF. Only the 25F has HDMI placement regions.
        if ext == "lpf" and board == "icepi-zero":
            files.append(config / "hdmi-25f.lpf")
        (out / f"md.{ext}").write_text("".join(path.read_text() for path in files))
    project(out, DEVICES[board], directives)
    print(f"FM DAC: YM{ym_dac}")
    print(f"Audio filter: {'off' if 'MD_NO_AUDIO_FILTER' in directives else 'on'}")
    print(f"Audio resampler: {'off' if 'MD_NO_AUDIO_RESAMPLER' in directives else 'on'}")
    print(out / "md.ldf")


if __name__ == "__main__":
    main()
