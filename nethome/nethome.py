"""NetHome AC device I/O over msmart-ng (LAN only).

  nethome.py status          discover if uncached, then print one status JSON line
  nethome.py set k=v[,k=v]   apply running / mode / target_temperature; exit 1 if not applied

Run with msmart-ng's own interpreter. A reading counts only when the device
answered with a state frame: msmart's refresh() also "succeeds" on a dead
connection or a stray reply (the wifi module sometimes repeats its
capabilities answer), leaving defaults (power off, target 17, auto) that look
like a real frame.
"""

import asyncio
import json
import os
import socket
import sys

from msmart.device import AirConditioner as AC
from msmart.device.AC.command import StateResponse
from msmart.discover import Discover

CACHE_DIR = os.path.expanduser("~/.cache/noctalia-nethome")
CACHE = os.path.join(CACHE_DIR, "device.env")
PORT = 6444


def load_cache():
    try:
        with open(CACHE) as f:
            kv = dict(line.rstrip("\n").split("=", 1) for line in f if "=" in line)
    except OSError:
        return None
    if not kv.get("IP") or not kv.get("ID", "").isdigit():
        return None
    return kv


async def discover():
    for d in await Discover.discover(discovery_packets=2):
        if isinstance(d, AC):
            os.makedirs(CACHE_DIR, mode=0o700, exist_ok=True)
            tmp = CACHE + ".tmp"
            with open(tmp, "w") as f:
                f.write(f"IP={d.ip}\nID={d.id}\nNAME={d.name or 'AC'}\n")
            os.replace(tmp, CACHE)
            return load_cache()
    return None


def device(c):
    return AC(ip=c["IP"], port=PORT, device_id=int(c["ID"]))


async def read_state(d):
    """Refresh d; True only if a state frame was parsed into it."""
    got = False
    update = d._update_state

    def hook(res):
        nonlocal got
        got = got or isinstance(res, StateResponse)
        update(res)

    d._update_state = hook
    try:
        await d.refresh()
    finally:
        d._update_state = update
    return got


def tcp_open(ip):
    try:
        socket.create_connection((ip, PORT), timeout=1).close()
        return True
    except OSError:
        return False


async def status():
    c = load_cache() or await discover()
    if c is None:
        return {"error": "discover"}
    d = device(c)
    if not await read_state(d):
        # answers TCP but gave no state: busy with another session, still present
        return {"error": "busy" if tcp_open(c["IP"]) else "absent"}
    return {
        "name": c.get("NAME") or "AC",
        "running": bool(d.power_state),
        "indoor": d.indoor_temperature,
        "target": d.target_temperature,
        "mode": int(d.operational_mode),
    }


async def apply_set(spec):
    c = load_cache()
    if c is None:
        return 1
    d = device(c)
    # mandatory: without the capabilities handshake the device ignores set frames
    await d.get_capabilities()
    # apply() sends the FULL state, so it must start from a real frame
    for _ in range(3):
        if await read_state(d):
            break
        await asyncio.sleep(1)
    else:
        return 1
    for kv in spec.split(","):
        k, v = kv.split("=")
        if k == "running":
            d.power_state = v == "1"
        elif k == "target_temperature":
            d.target_temperature = float(v)
        elif k == "mode":
            d.operational_mode = AC.OperationalMode(int(v))
    await d.apply()
    return 0


def main():
    os.umask(0o077)
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "status":
        print(json.dumps(asyncio.run(status())), flush=True)
        return 0
    if cmd == "set" and len(sys.argv) > 2:
        return asyncio.run(apply_set(sys.argv[2]))
    print(__doc__, file=sys.stderr)
    return 2


if __name__ == "__main__":
    sys.exit(main())
