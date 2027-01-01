"""Check the two generated Diamond projects without running synthesis."""

from pathlib import Path
import sys
import xml.etree.ElementTree as ET


def check_project(board, device):
    out = Path("build", board + "-test").resolve()
    project = ET.parse(out / "md.ldf")
    assert project.getroot().get("device") == device, board
    options = project.find("Implementation/Options")
    expected = ["LATTICE", "LATTICE_TMDS_REGISTER_STAGE", *sys.argv[1:]]
    assert options.get("VERILOG_DIRECTIVES") == ";".join(expected), board
    strategy = out / project.find("Strategy").attrib["file"]
    assert strategy.read_bytes() == Path("boards", board, "md.sty").read_bytes(), board
    sources = [Path(src.attrib["name"]) for src in project.findall("Implementation/Source")]
    assert [p.resolve() for p in sources if p.name == "T80.vhd"] == [Path("rtl/T80.vhd").resolve()], board
    assert Path("rtl/md_audio.sv").resolve() in [p.resolve() for p in sources], board
    for ext in (".sdc", ".lpf"):
        assert [p for p in sources if p.suffix == ext] == [out / ("md" + ext)], board
    return out


zero = check_project("icepi-zero", "LFE5U-25F-6BG256C")
xl = check_project("icepi-xl", "LFE5U-45F-6BG256C")
assert (zero / "md.sdc").read_bytes() == (xl / "md.sdc").read_bytes()
shared = (xl / "md.lpf").read_text()
placement = Path("boards/icepi-zero/hdmi-25f.lpf").read_text()
assert 'REGION "tmds_' not in shared
assert (zero / "md.lpf").read_text() == shared + placement
print("IcePi devices, strategies and shared constraints passed")
