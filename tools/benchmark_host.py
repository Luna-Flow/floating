"""Host data shared by benchmark summaries and performance history.

An unavailable observation stays empty. In particular, a virtual machine with
no power sensor does not establish the power state of the host.
"""

from __future__ import annotations

import os
from pathlib import Path


def physical_memory_bytes() -> str:
    """Best effort on systems without hw.memsize. Never turn a sysconf error into a size."""
    if os.name == "nt":
        import ctypes

        kib = ctypes.c_ulonglong()
        if ctypes.windll.kernel32.GetPhysicallyInstalledSystemMemory(ctypes.byref(kib)) and kib.value > 0:
            return str(kib.value * 1024)
        return ""
    try:
        size = os.sysconf("SC_PAGE_SIZE")
        count = os.sysconf("SC_PHYS_PAGES")
    except (AttributeError, ValueError, OSError):
        return ""
    return str(size * count) if size > 0 and count > 0 else ""


def load_average() -> tuple[float, ...]:
    try:
        return os.getloadavg()
    except (AttributeError, OSError):
        return ()


def mains_status(root: Path = Path("/sys/class/power_supply")) -> str:
    """Report the AC observation, without inferring battery use or AC from a missing sensor."""
    try:
        states = [p.joinpath("online").read_text().strip() for p in root.iterdir()
                  if p.joinpath("type").read_text().strip() == "Mains"]
    except OSError:
        return ""
    if "1" in states:
        return "Mains online"
    return "Mains offline" if states and set(states) == {"0"} else ""
