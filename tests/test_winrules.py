"""The Windows firewall rules cover every program that listens (runs anywhere: it only builds the commands).

    python tests/test_winrules.py
"""
import sys
from pathlib import Path, PureWindowsPath

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from airlog import winservice  # noqa: E402

cmds = winservice.firewall_commands(PureWindowsPath(r"C:\Program Files\Airlog"))
assert cmds[0] == 'netsh advfirewall firewall delete rule name="Airlog Recorder"', cmds[0]
adds = cmds[1:]
assert len(adds) == 4, cmds
for prog in ("Airlog.exe", "ffmpeg.exe"):               # ffmpeg.exe listens for SRT / UDP / RTP
    for proto in ("TCP", "UDP"):
        want = (f'netsh advfirewall firewall add rule name="Airlog Recorder" dir=in action=allow '
                f'program="C:\\Program Files\\Airlog\\{prog}" protocol={proto} profile=private,domain enable=yes')
        assert want in adds, (want, adds)
assert not any("public" in c.lower() or "powershell" in c.lower() for c in cmds)
print("winrules OK")
