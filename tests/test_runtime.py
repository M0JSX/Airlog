"""Running time and stall detection: the status says when the recorder started and how long no new audio
has arrived, and Settings → Clock display chooses what the big display shows.

    python tests/test_runtime.py      (needs flask + ffmpeg, ~25 s)
"""
import socket
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from airlog.config import Config  # noqa: E402
from airlog.server import Holder, create_app  # noqa: E402

tmp = Path(tempfile.mkdtemp(prefix="airlog_runtime_"))
with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as so:
    so.bind(("127.0.0.1", 0))
    port = so.getsockname()[1]
# The source receives a stream over UDP from a sender this test starts and then stops, as a dead STL link.
sender = subprocess.Popen(["ffmpeg", "-hide_banner", "-loglevel", "error", "-re", "-f", "lavfi", "-i",
                           "sine=frequency=440:sample_rate=48000", "-c:a", "mp2", "-b:a", "256k", "-f", "mpegts",
                           f"udp://127.0.0.1:{port}?pkt_size=1316"], stdin=subprocess.DEVNULL)
cfg = Config(station_name="T", source_type="receive", receive_protocol="udp", receive_port=port,
             archive_dir=str(tmp / "a"), grabs_dir=str(tmp / "g"), spool_dir=str(tmp / "s"),
             identify_songs=False, announce=False, autostart=False)
cfg.save(tmp / "config.json")
holder = Holder(Config.load(tmp / "config.json"), tmp / "config.json")
c = create_app(holder).test_client()
c.environ_base["REMOTE_ADDR"] = "127.0.0.1"


def status():
    return c.get("/api/status").get_json()


def wait(pred, secs):
    end = time.time() + secs
    while time.time() < end and not pred():
        time.sleep(0.2)
    return pred()


print("-- stopped: no running time, not stalled")
s = status()
assert s["running_since"] is None and s["stalled_s"] == 0 and s["clock_display"] == "clock", s

print("-- running with audio flowing: running time counts, not stalled")
t = time.time()
holder.engine.start()
assert wait(lambda: status()["status"] == "recording", 15)
time.sleep(2)
s = status()
assert abs(s["running_since"] - t) < 2, (s["running_since"], t)
assert s["stalled_s"] < 1, s["stalled_s"]
print(f"   running {s['server_time'] - s['running_since']:.1f}s, stalled {s['stalled_s']}s")

print("-- the sender stops: stalled grows")
sender.kill()
sender.wait()
assert wait(lambda: status()["stalled_s"] >= 5, 20), status()["stalled_s"]
s = status()
print(f"   stalled {s['stalled_s']}s (status {s['status']})")

print("-- stopped again: cleared")
holder.engine.stop()
s = status()
assert s["running_since"] is None and s["stalled_s"] == 0, s

print("-- setting")
for v in ("running", "both", "clock"):
    r = c.post("/api/config", json={"clock_display": v})
    assert r.status_code == 200, r.get_json()
    assert Config.load(tmp / "config.json").clock_display == v
r = c.post("/api/config", json={"clock_display": "sundial"})
assert r.status_code == 400 and "clock display" in r.get_json()["error"], r.get_json()

from _finish import finish  # noqa: E402
finish(holder, "runtime OK")
