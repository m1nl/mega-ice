"""Create the non-XL IcePi Zero Diamond project from the local checkout."""

import os
from pathlib import Path
import shutil
import subprocess
import sys
import xml.etree.ElementTree as ET

BOARD = Path(__file__).resolve().parent
ROOT = BOARD.parents[1]
RTL = ROOT / "rtl"
MD = ROOT / "Nuked-MD-FPGA"
SERV = ROOT / "serv"
USB = ROOT / "usb_hid_host"
OUT = ROOT / "build" / ("icepi-zero" + os.environ.get("MD_SUFFIX", ""))
IMPL = OUT / "impl"


def sources():
    yield MD / "md_fm_delay.sv"
    yield from sorted(MD.glob("ym3438*.v"))
    yield MD / "ym_lib.v"
    for name in ("T80_Pack", "T80_ALU", "T80_Reg", "T80_MCode", "T80", "T80pa"):
        yield ROOT / "T80" / (name + ".vhd")
    yield RTL / "md_regfile.sv"
    yield RTL / "fx68k.sv"
    yield ROOT / "fx68k/fx68kAlu.sv"
    yield ROOT / "fx68k/uaddrPla.sv"
    yield MD / "ym7101.v"
    yield RTL / "pad_io.sv"
    for name in ("fc1004", "ym6045", "ym6046", "tmss", "md_board"):
        yield MD / (name + ".v")
    for name in ("vram", "md_chip", "md_pll", "rst_sync", "md_host", "md_sdram",
                 "md_video", "top"):
        yield RTL / (name + ".sv")
    for name in ("usb_hid_host.sv", "ukp.sv", "hid.sv", "usb_hid_host_rom.v"):
        yield USB / "rtl" / name
    yield BOARD / "ecp5_pll.v"
    yield from sorted((RTL / "hdmi").glob("*.sv"))
    for name in ("simpleuart", "simplespimaster", "spiflash", "textdisp",
                 "textdisp_ram", "spi_master", "iosys_serv"):
        yield RTL / "iosys" / (name + ".v")
    yield from sorted((SERV / "rtl").glob("serv_*.v"))
    for name in ("servile", "servile_arbiter", "servile_mux"):
        yield SERV / "servile" / (name + ".v")
    yield OUT / "md.sdc"
    yield OUT / "md.lpf"


def project():
    prj = ET.Element("BaliProject", version="3.2", title="md",
                     device="LFE5U-25F-6BG256C", default_implementation="impl")
    ET.SubElement(prj, "Options")
    impl = ET.SubElement(prj, "Implementation", title="impl", dir="impl",
                         description="", synthesis="synplify", default_strategy="Strategy1")
    ET.SubElement(impl, "Options", VerilogStandard="System Verilog", top="top")
    types = {
        ".sdc": ("Synplify Design Constraints File", "SDC"),
        ".lpf": ("Logic Preference", "LPF"),
        ".vhd": ("VHDL", "VHDL"),
    }
    for path in sources():
        if not path.is_file():
            raise SystemExit(f"Missing {path}. Initialize the Git submodules first.")
        kind, short = types.get(path.suffix, ("Verilog", "Verilog"))
        src = ET.SubElement(impl, "Source", name=str(path), type=kind, type_short=short)
        ET.SubElement(src, "Options")
    ET.SubElement(prj, "Strategy", name="Strategy1", file="md.sty")
    ET.indent(prj)
    ET.ElementTree(prj).write(OUT / "md.ldf", encoding="UTF-8", xml_declaration=True)


def main():
    IMPL.mkdir(parents=True, exist_ok=True)
    subprocess.run([sys.executable, ROOT / "tools/patch_fx68k.py"], check=True)
    for path in (ROOT / "fx68k/microrom.mem", ROOT / "fx68k/nanorom.mem",
                 USB / "rom/usb_hid_host_rom.mem", RTL / "iosys/font.hex"):
        shutil.copyfile(path, IMPL / path.name)
    subprocess.run([sys.executable, ROOT / "tools/logo_bin_to_hex.py",
                    BOARD / "megaice.txt", IMPL / "megaice.hex"], check=True)
    shutil.copyfile(BOARD / "md.sty", OUT / "md.sty")
    for ext in ("sdc", "lpf"):
        parts = (["pins"] if ext == "lpf" else []) + ["clocks", "cpu", "regfile", "fm"]
        files = [BOARD / "constraints" / f"{name}.{ext}" for name in parts]
        (OUT / f"md.{ext}").write_text("".join(path.read_text() for path in files))
    project()
    print(OUT / "md.ldf")


if __name__ == "__main__":
    main()
