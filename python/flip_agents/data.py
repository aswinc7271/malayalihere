"""Market data sources.

MT5Source      - live data from a running, logged-in MetaTrader 5 terminal (Windows).
CSVSource      - an exported M5 CSV, resampled to M15/H1/H4 (offline testing).
SyntheticSource- random-walk demo data (no terminal needed).
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

from .agents import MarketData

TIMEFRAMES = ("M5", "M15", "H1", "H4")
_RESAMPLE = {"M15": "15min", "H1": "1h", "H4": "4h"}
_OHLC = {"open": "first", "high": "max", "low": "min", "close": "last", "tick_volume": "sum"}


def resample_from_m5(m5: pd.DataFrame) -> dict[str, pd.DataFrame]:
    m5 = m5.sort_values("time").reset_index(drop=True)
    frames = {"M5": m5}
    indexed = m5.set_index("time")
    for tf, rule in _RESAMPLE.items():
        frames[tf] = indexed.resample(rule).agg(_OHLC).dropna().reset_index()
    return frames


class MT5Source:
    def __init__(self, symbol: str, terminal_path: str = "", bars: int = 400):
        import MetaTrader5 as mt5  # Windows-only package; imported lazily

        self.mt5 = mt5
        self.symbol = symbol
        self.terminal_path = terminal_path
        self.bars = bars
        self._tf = {"M5": mt5.TIMEFRAME_M5, "M15": mt5.TIMEFRAME_M15,
                    "H1": mt5.TIMEFRAME_H1, "H4": mt5.TIMEFRAME_H4}
        self.connected = False

    def connect(self) -> None:
        ok = self.mt5.initialize(path=self.terminal_path) if self.terminal_path else self.mt5.initialize()
        if not ok:
            raise RuntimeError(f"MT5 initialize failed: {self.mt5.last_error()}")
        if not self.mt5.symbol_select(self.symbol, True):
            raise RuntimeError(f"symbol {self.symbol!r} not available: {self.mt5.last_error()}")
        self.connected = True

    def shutdown(self) -> None:
        if self.connected:
            self.mt5.shutdown()
            self.connected = False

    def common_files_dir(self) -> Path:
        info = self.mt5.terminal_info()
        return Path(info.commondata_path) / "Files"

    def snapshot(self) -> MarketData:
        if not self.connected:
            self.connect()
        frames = {}
        for tf in TIMEFRAMES:
            rates = self.mt5.copy_rates_from_pos(self.symbol, self._tf[tf], 0, self.bars)
            if rates is None or len(rates) < 210:
                raise RuntimeError(f"not enough {tf} bars for {self.symbol}: {self.mt5.last_error()}")
            df = pd.DataFrame(rates)
            df["time"] = pd.to_datetime(df["time"], unit="s")
            frames[tf] = df[["time", "open", "high", "low", "close", "tick_volume"]]
        tick = self.mt5.symbol_info_tick(self.symbol)
        acct = self.mt5.account_info()
        account = None
        if acct is not None:
            account = {"balance": acct.balance, "equity": acct.equity, "margin_level": acct.margin_level}
        return MarketData(self.symbol, frames, spread=(tick.ask - tick.bid) if tick else 0.0, account=account)


class CSVSource:
    """CSV with columns time,open,high,low,close[,tick_volume] on M5 (MT5 export works)."""

    def __init__(self, path: str, symbol: str = "BTCUSD", spread: float = 15.0, end: int | None = None):
        df = pd.read_csv(path)
        df.columns = [c.strip().lower().lstrip("<").rstrip(">") for c in df.columns]
        if "tick_volume" not in df.columns:
            df["tick_volume"] = df.get("tickvol", 0)
        df["time"] = pd.to_datetime(df["time"] if "date" not in df.columns else df["date"] + " " + df["time"])
        self.m5 = df[["time", "open", "high", "low", "close", "tick_volume"]]
        self.symbol, self.spread, self.end = symbol, spread, end

    def snapshot(self) -> MarketData:
        m5 = self.m5 if self.end is None else self.m5.iloc[: self.end]
        return MarketData(self.symbol, resample_from_m5(m5), spread=self.spread)


class SyntheticSource:
    """Random walk with optional drift: drift > 0 uptrend, < 0 downtrend, 0 range."""

    def __init__(self, symbol: str = "BTCUSD", drift: float = 0.0, bars: int = 12000,
                 start: float = 95000.0, vol: float = 0.0015, seed: int = 7, spread: float = 15.0):
        rng = np.random.default_rng(seed)
        rets = rng.normal(drift, vol, bars)
        close = start * np.exp(np.cumsum(rets))
        open_ = np.concatenate([[start], close[:-1]])
        wick = np.abs(rng.normal(0, vol / 2, bars)) * close
        self.m5 = pd.DataFrame({
            "time": pd.date_range("2026-01-01", periods=bars, freq="5min"),
            "open": open_,
            "high": np.maximum(open_, close) + wick,
            "low": np.minimum(open_, close) - wick,
            "close": close,
            "tick_volume": rng.integers(50, 500, bars),
        })
        self.symbol, self.spread = symbol, spread

    def snapshot(self) -> MarketData:
        return MarketData(self.symbol, resample_from_m5(self.m5), spread=self.spread)
