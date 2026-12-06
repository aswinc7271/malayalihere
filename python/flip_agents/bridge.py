"""Writes the coordinator decision where the MT5 EA can read it.

Format: ASCII ``key=value`` lines with CRLF endings, read by ReadAgentSignal()
in the EA from ``<Terminal Common>\\Files\\<signal_file>``.
"""
from __future__ import annotations

import os
import time
from pathlib import Path

from .coordinator import Decision


def _ascii(text: str) -> str:
    clean = text.replace("\r", " ").replace("\n", " ").replace("=", ":")
    return clean.encode("ascii", "replace").decode("ascii")


def render_signal(decision: Decision, symbol: str, now: float | None = None) -> str:
    fields = {
        "version": "1",
        "time": str(int(now if now is not None else time.time())),   # unix UTC, compared with TimeGMT()
        "symbol": symbol,
        "bias": decision.bias,
        "confidence": f"{decision.confidence:.1f}",
        "mode": decision.mode,
        "multi_count": str(decision.multi_count),
        "allow_buy": "1" if decision.allow_buy else "0",
        "allow_sell": "1" if decision.allow_sell else "0",
        "regime": decision.regime,
        "score": f"{decision.score:.3f}",
        "reason": _ascii(decision.reason)[:900],
    }
    return "".join(f"{k}={_ascii(v)}\r\n" for k, v in fields.items())


def write_signal(path: str | os.PathLike, content: str, retries: int = 10) -> None:
    """Atomic replace; retries because Windows refuses while MT5 has the file open."""
    path = Path(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    with open(tmp, "w", encoding="ascii", newline="") as fh:
        fh.write(content)
    for attempt in range(retries):
        try:
            os.replace(tmp, path)
            return
        except PermissionError:
            time.sleep(0.1 * (attempt + 1))
    raise PermissionError(f"could not replace {path} (file locked)")


def read_signal(path: str | os.PathLike) -> dict[str, str]:
    out: dict[str, str] = {}
    for line in Path(path).read_text(encoding="ascii").splitlines():
        if "=" in line:
            key, value = line.split("=", 1)
            out[key.strip()] = value.strip()
    return out
