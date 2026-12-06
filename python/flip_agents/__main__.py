"""Run the multi-agent analyst loop.

    python -m flip_agents --config config.json            # live, MT5 terminal on this PC
    python -m flip_agents --source demo --once             # demo data, one decision
    python -m flip_agents --source csv --csv BTCUSD_M5.csv --once
"""
from __future__ import annotations

import argparse
import json
import logging
import sys
import time
from pathlib import Path

from .agents import default_agents
from .bridge import render_signal, write_signal
from .coordinator import decide
from .data import CSVSource, MT5Source, SyntheticSource

log = logging.getLogger("flip_agents")

DEFAULT_CONFIG = {
    "symbol": "BTCUSDc",
    "interval_sec": 30,
    "signal_file": "BTCFLIP_signal.txt",
    "output_dir": "",
    "mt5_terminal_path": "",
    "bars": 400,
}


def load_config(path: str | None) -> dict:
    cfg = dict(DEFAULT_CONFIG)
    if path:
        cfg.update(json.loads(Path(path).read_text(encoding="utf-8")))
    return cfg


def run_once(source, agents, cfg: dict, out_path: Path) -> None:
    mkt = source.snapshot()
    votes = [agent.analyze(mkt) for agent in agents]
    decision = decide(votes, cfg)
    write_signal(out_path, render_signal(decision, mkt.symbol))

    log.info("%s %.1f | %s %.1f%% %s | buy=%d sell=%d x%d", mkt.symbol, mkt.price, decision.bias,
             decision.confidence, decision.mode, decision.allow_buy, decision.allow_sell, decision.multi_count)
    for v in votes:
        log.info("   %-10s dir %+.2f str %.2f  %s", v.agent, v.direction, v.strength, v.note)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(prog="flip_agents", description="Multi-agent BTC analyst for the MT5 Flip EA")
    ap.add_argument("--config", help="JSON config file (see config.example.json)")
    ap.add_argument("--source", choices=("mt5", "csv", "demo"), default="mt5")
    ap.add_argument("--csv", help="M5 CSV file for --source csv")
    ap.add_argument("--out", help="signal file path (default: MT5 Common\\Files\\<signal_file>)")
    ap.add_argument("--once", action="store_true", help="run one cycle and exit")
    ap.add_argument("--interval", type=int, help="seconds between cycles")
    args = ap.parse_args(argv)

    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(message)s", datefmt="%H:%M:%S")
    cfg = load_config(args.config)
    interval = args.interval or int(cfg["interval_sec"])

    if args.source == "mt5":
        source = MT5Source(cfg["symbol"], cfg.get("mt5_terminal_path", ""), int(cfg.get("bars", 400)))
        source.connect()
        default_dir = Path(cfg["output_dir"]) if cfg.get("output_dir") else source.common_files_dir()
    elif args.source == "csv":
        if not args.csv:
            ap.error("--source csv needs --csv FILE")
        source = CSVSource(args.csv, cfg["symbol"])
        default_dir = Path(cfg.get("output_dir") or ".")
    else:
        source = SyntheticSource(cfg["symbol"], drift=0.00003)
        default_dir = Path(cfg.get("output_dir") or ".")

    out_path = Path(args.out) if args.out else default_dir / cfg["signal_file"]
    agents = default_agents(cfg)
    log.info("writing signals to %s every %ss", out_path, interval)

    while True:
        try:
            run_once(source, agents, cfg, out_path)
        except KeyboardInterrupt:
            break
        except Exception as exc:  # keep the 24/7 loop alive; the EA treats a stale file as "no signal"
            log.error("cycle failed: %s", exc)
            if isinstance(source, MT5Source):
                source.shutdown()   # reconnect on the next cycle
        if args.once:
            break
        try:
            time.sleep(interval)
        except KeyboardInterrupt:
            break

    if isinstance(source, MT5Source):
        source.shutdown()
    return 0


if __name__ == "__main__":
    sys.exit(main())
