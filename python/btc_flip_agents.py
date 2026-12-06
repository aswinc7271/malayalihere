#!/usr/bin/env python3
"""BTC Flip Engine - multi-agent analyst for the MT5 EA (single-file edition).

One file, no config needed. Edit CONFIG below (at least "symbol"), then on the
Windows PC where MT5 is running and logged in:

    pip install MetaTrader5 pandas numpy
    python btc_flip_agents.py                  # live: writes Common\\Files\\BTCFLIP_signal.txt every 30 s
    python btc_flip_agents.py --source demo --once   # test without MT5

Agents (one job each): trend, momentum, structure, volatility, regime, risk.
The coordinator decides BUY / SELL / NEUTRAL and MULTI / LAYER / BLOCK; the EA
reads that file when EnableAgentBridge=true.
"""
from __future__ import annotations

import argparse
import json
import logging
import os
import sys
import time
from dataclasses import dataclass, field
from pathlib import Path
from types import SimpleNamespace
from typing import Any

import numpy as np
import pandas as pd

__version__ = "1.0.0"

# =============================================================================
# CONFIG - edit here (or pass --config file.json to override any key)
# =============================================================================
CONFIG: dict[str, Any] = {
    "symbol": "BTCUSDc",              # your broker's BTC symbol in MT5
    "interval_sec": 30,               # seconds between decisions
    "signal_file": "BTCFLIP_signal.txt",
    "output_dir": "",                 # "" = MT5 Common\\Files (what the EA reads)
    "mt5_terminal_path": "",          # "" = the running terminal
    "bars": 400,
    "weights": {"trend": 0.45, "momentum": 0.25, "structure": 0.30},
    "bias_threshold": 0.25,
    "range_override": 0.45,
    "layer_confidence": 55.0,
    "multi_confidence": 80.0,
    "risk": {"min_margin_level_block": 300, "min_margin_level_multi": 800, "max_spread_atr_ratio": 0.35},
}


# =============================================================================
# INDICATORS
# =============================================================================
def ema(series: pd.Series, period: int) -> pd.Series:
    return series.ewm(span=period, adjust=False).mean()


def _wilder(series: pd.Series, period: int) -> pd.Series:
    return series.ewm(alpha=1.0 / period, adjust=False).mean()


def rsi(close: pd.Series, period: int = 14) -> pd.Series:
    delta = close.diff()
    gain = _wilder(delta.clip(lower=0.0), period)
    loss = _wilder((-delta).clip(lower=0.0), period)
    rs = gain / loss.replace(0.0, np.nan)
    out = 100.0 - 100.0 / (1.0 + rs)
    # No losses at all -> RSI 100 (or 50 when price did not move)
    out = out.where(loss != 0.0, np.where(gain > 0.0, 100.0, 50.0))
    return out.fillna(50.0)


def true_range(df: pd.DataFrame) -> pd.Series:
    prev_close = df["close"].shift(1)
    ranges = pd.concat(
        [df["high"] - df["low"], (df["high"] - prev_close).abs(), (df["low"] - prev_close).abs()],
        axis=1,
    )
    return ranges.max(axis=1)


def atr(df: pd.DataFrame, period: int = 14) -> pd.Series:
    return _wilder(true_range(df), period)


def adx(df: pd.DataFrame, period: int = 14) -> tuple[pd.Series, pd.Series, pd.Series]:
    """Returns (ADX, +DI, -DI)."""
    up = df["high"].diff()
    down = -df["low"].diff()
    plus_dm = pd.Series(np.where((up > down) & (up > 0), up, 0.0), index=df.index)
    minus_dm = pd.Series(np.where((down > up) & (down > 0), down, 0.0), index=df.index)
    tr = _wilder(true_range(df), period).replace(0.0, np.nan)
    plus_di = 100.0 * _wilder(plus_dm, period) / tr
    minus_di = 100.0 * _wilder(minus_dm, period) / tr
    dx = 100.0 * (plus_di - minus_di).abs() / (plus_di + minus_di).replace(0.0, np.nan)
    return _wilder(dx.fillna(0.0), period), plus_di.fillna(0.0), minus_di.fillna(0.0)


def bollinger(close: pd.Series, period: int = 20, k: float = 2.0) -> tuple[pd.Series, pd.Series, pd.Series, pd.Series]:
    """Returns (mid, upper, lower, width) where width = (upper - lower) / mid."""
    mid = close.rolling(period).mean()
    sd = close.rolling(period).std(ddof=0)
    upper, lower = mid + k * sd, mid - k * sd
    width = (upper - lower) / mid
    return mid, upper, lower, width


def macd(close: pd.Series, fast: int = 12, slow: int = 26, signal: int = 9) -> tuple[pd.Series, pd.Series, pd.Series]:
    line = ema(close, fast) - ema(close, slow)
    sig = ema(line, signal)
    return line, sig, line - sig


def efficiency_ratio(close: pd.Series, period: int = 20) -> pd.Series:
    """Kaufman efficiency ratio: 1 = straight-line trend, 0 = pure noise."""
    change = (close - close.shift(period)).abs()
    noise = close.diff().abs().rolling(period).sum()
    return (change / noise.replace(0.0, np.nan)).fillna(0.0)


def percentile_rank(series: pd.Series, window: int) -> float:
    """Fraction (0..1) of the last ``window`` values that are <= the latest value."""
    tail = series.dropna().iloc[-window:]
    if tail.empty:
        return 0.5
    return float((tail <= tail.iloc[-1]).mean())


def swing_points(df: pd.DataFrame, left: int = 3, right: int = 3) -> tuple[list[float], list[float]]:
    """Confirmed fractal swing highs and lows (oldest first)."""
    highs, lows = df["high"].to_numpy(), df["low"].to_numpy()
    swing_highs, swing_lows = [], []
    for i in range(left, len(df) - right):
        window_h = highs[i - left : i + right + 1]
        window_l = lows[i - left : i + right + 1]
        if highs[i] == window_h.max() and (window_h == highs[i]).sum() == 1:
            swing_highs.append(float(highs[i]))
        if lows[i] == window_l.min() and (window_l == lows[i]).sum() == 1:
            swing_lows.append(float(lows[i]))
    return swing_highs, swing_lows


# Namespace so agents can call ind.atr(...) while using local variables named atr
ind = SimpleNamespace(ema=ema, _wilder=_wilder, rsi=rsi, true_range=true_range, atr=atr, adx=adx, bollinger=bollinger, macd=macd, efficiency_ratio=efficiency_ratio, percentile_rank=percentile_rank, swing_points=swing_points)


# =============================================================================
# AGENTS - one job each
# =============================================================================
@dataclass
class MarketData:
    symbol: str
    frames: dict[str, pd.DataFrame]          # "M5", "M15", "H1", "H4" -> OHLC frames, oldest first
    spread: float = 0.0                      # ask - bid, in price units
    account: dict[str, float] | None = None  # balance, equity, margin_level (optional)

    def frame(self, tf: str) -> pd.DataFrame:
        return self.frames[tf]

    @property
    def price(self) -> float:
        return float(self.frames["M5"]["close"].iloc[-1])


@dataclass
class Vote:
    agent: str
    direction: float = 0.0   # -1 .. +1
    strength: float = 0.0    # 0 .. 1, how sure the agent is
    note: str = ""
    data: dict[str, Any] = field(default_factory=dict)


def _clip(x: float, lo: float = -1.0, hi: float = 1.0) -> float:
    return float(max(lo, min(hi, x)))


class TrendAgent:
    """Job: multi-timeframe trend direction (EMA 50/200 stack + slope, ADX strength)."""

    name = "trend"

    def __init__(self, tf_weights: dict[str, float] | None = None):
        self.tf_weights = tf_weights or {"H4": 0.40, "H1": 0.35, "M15": 0.25}

    def analyze(self, mkt: MarketData) -> Vote:
        total, parts = 0.0, []
        for tf, w in self.tf_weights.items():
            df = mkt.frame(tf)
            close = df["close"]
            e50, e200 = ind.ema(close, 50), ind.ema(close, 200)
            atr = float(ind.atr(df).iloc[-1]) or 1e-9
            slope = (e50.iloc[-1] - e50.iloc[-6]) / atr          # EMA50 slope in ATRs over 5 bars
            c, f, s = close.iloc[-1], e50.iloc[-1], e200.iloc[-1]
            if c > f > s:
                stack = 1.0
            elif c < f < s:
                stack = -1.0
            else:
                stack = 0.5 * np.sign(f - s)
            tf_dir = _clip(0.7 * stack + 0.3 * _clip(slope))
            total += w * tf_dir
            parts.append(f"{tf} {'up' if tf_dir > 0.2 else 'down' if tf_dir < -0.2 else 'flat'}")

        direction = _clip(total / sum(self.tf_weights.values()))
        adx_h1, _, _ = ind.adx(mkt.frame("H1"))
        adx_val = float(adx_h1.iloc[-1])
        adx_factor = _clip((adx_val - 15.0) / 20.0, 0.2, 1.0)
        return Vote(self.name, direction, abs(direction) * adx_factor,
                    f"{', '.join(parts)}; ADX {adx_val:.0f}", {"adx_h1": adx_val})


class MomentumAgent:
    """Job: short-term momentum (MACD histogram, RSI, rate of change on M15/M5)."""

    name = "momentum"

    def analyze(self, mkt: MarketData) -> Vote:
        m15, m5 = mkt.frame("M15"), mkt.frame("M5")
        _, _, hist = ind.macd(m15["close"])
        h_now, h_prev = float(hist.iloc[-1]), float(hist.iloc[-2])
        macd_score = (1.0 if h_now > 0 else -1.0) * (1.0 if abs(h_now) >= abs(h_prev) else 0.5)

        rsi15 = float(ind.rsi(m15["close"]).iloc[-1])
        rsi5 = float(ind.rsi(m5["close"]).iloc[-1])
        rsi_score = _clip((rsi15 - 50.0) / 25.0)

        atr15 = float(ind.atr(m15).iloc[-1]) or 1e-9
        roc_score = _clip((m15["close"].iloc[-1] - m15["close"].iloc[-13]) / (3.0 * atr15))

        comps = [macd_score, rsi_score, roc_score]
        direction = _clip(float(np.mean(comps)))
        same_sign = sum(1 for c in comps if np.sign(c) == np.sign(direction) and abs(c) > 0.1)
        strength = abs(direction) * same_sign / len(comps)
        return Vote(self.name, direction, strength,
                    f"MACD {'+' if h_now > 0 else '-'}{'rising' if abs(h_now) >= abs(h_prev) else 'fading'}, "
                    f"RSI15 {rsi15:.0f}, RSI5 {rsi5:.0f}",
                    {"rsi_m15": rsi15, "rsi_m5": rsi5})


class StructureAgent:
    """Job: market structure on H1 (higher highs/lows, breakouts, support/resistance)."""

    name = "structure"

    def analyze(self, mkt: MarketData) -> Vote:
        h1 = mkt.frame("H1")
        highs, lows = ind.swing_points(h1.iloc[-150:])
        price = mkt.price
        atr = float(ind.atr(h1).iloc[-1]) or 1e-9

        pattern, label = 0.0, "no clear swings"
        if len(highs) >= 2 and len(lows) >= 2:
            hh, hl = highs[-1] > highs[-2], lows[-1] > lows[-2]
            lh, ll = highs[-1] < highs[-2], lows[-1] < lows[-2]
            if hh and hl:
                pattern, label = 1.0, "HH/HL"
            elif lh and ll:
                pattern, label = -1.0, "LH/LL"
            else:
                pattern, label = 0.0, "mixed swings"

        resistance = min((h for h in highs if h > price), default=None)
        support = max((l for l in lows if l < price), default=None)
        location = 0.0
        if highs and price > highs[-1]:
            location, label = 0.7, label + ", breakout up"
        elif lows and price < lows[-1]:
            location, label = -0.7, label + ", breakdown"
        else:
            if support is not None and (price - support) / atr < 0.75:
                location += 0.5
                label += ", at support"
            if resistance is not None and (resistance - price) / atr < 0.75:
                location -= 0.5
                label += ", at resistance"

        if abs(location) >= 0.7:
            # A break of the last swing makes the older swing pattern stale: the breakout leads
            direction = _clip(location + 0.3 * max(0.0, pattern * np.sign(location)) * np.sign(location))
        else:
            direction = _clip(0.6 * pattern + 0.4 * location)
        return Vote(self.name, direction, abs(direction), label,
                    {"support": support, "resistance": resistance})


class VolatilityAgent:
    """Job: volatility regime (ATR and Bollinger width percentiles on M15)."""

    name = "volatility"
    RISK_FACTOR = {"SQUEEZE": 0.9, "NORMAL": 1.0, "EXPANSION": 0.75, "EXTREME": 0.4}

    def analyze(self, mkt: MarketData) -> Vote:
        m15 = mkt.frame("M15")
        atr_pct = ind.percentile_rank(ind.atr(m15), 200)
        _, _, _, width = ind.bollinger(m15["close"])
        bbw_pct = ind.percentile_rank(width, 200)
        level = max(atr_pct, bbw_pct)
        if level >= 0.97:
            regime = "EXTREME"
        elif level >= 0.80:
            regime = "EXPANSION"
        elif level <= 0.20:
            regime = "SQUEEZE"
        else:
            regime = "NORMAL"
        return Vote(self.name, 0.0, 1.0 - level, f"{regime} (ATR pct {atr_pct:.0%}, BB width pct {bbw_pct:.0%})",
                    {"regime": regime, "risk_factor": self.RISK_FACTOR[regime]})


class RegimeAgent:
    """Job: classify the market as TREND, RANGE or MIXED (efficiency ratio + ADX on H1)."""

    name = "regime"

    def analyze(self, mkt: MarketData) -> Vote:
        h1 = mkt.frame("H1")
        er = float(ind.efficiency_ratio(h1["close"], 20).iloc[-1])
        adx_val = float(ind.adx(h1)[0].iloc[-1])
        if er > 0.35 and adx_val > 22:
            regime = "TREND"
        elif er < 0.25 and adx_val < 20:
            regime = "RANGE"
        else:
            regime = "MIXED"
        range_quality = _clip(1.0 - er / 0.35, 0.0, 1.0)
        return Vote(self.name, 0.0, 0.0, f"{regime} (ER {er:.2f}, ADX {adx_val:.0f})",
                    {"regime": regime, "range_quality": range_quality, "er": er})


class RiskAgent:
    """Job: account and execution safety (margin level, spread vs volatility)."""

    name = "risk"

    def __init__(self, min_margin_block: float = 300.0, min_margin_multi: float = 800.0,
                 max_spread_atr_ratio: float = 0.35):
        self.min_margin_block = min_margin_block
        self.min_margin_multi = min_margin_multi
        self.max_spread_atr_ratio = max_spread_atr_ratio

    def analyze(self, mkt: MarketData) -> Vote:
        notes, block, ok_multi = [], False, True
        atr5 = float(ind.atr(mkt.frame("M5")).iloc[-1]) or 1e-9
        if mkt.spread > self.max_spread_atr_ratio * atr5:
            block, ok_multi = True, False
            notes.append(f"spread {mkt.spread:.1f} > {self.max_spread_atr_ratio:.0%} of M5 ATR")

        acct = mkt.account or {}
        ml = acct.get("margin_level") or 0.0   # 0 = no open positions
        if ml and ml < self.min_margin_block:
            block, ok_multi = True, False
            notes.append(f"margin level {ml:.0f}% < {self.min_margin_block:.0f}%")
        elif ml and ml < self.min_margin_multi:
            ok_multi = False
            notes.append(f"margin level {ml:.0f}% (no multi)")

        return Vote(self.name, 0.0, 0.0, "; ".join(notes) or "ok",
                    {"block": block, "ok_multi": ok_multi})


def default_agents(cfg: dict[str, Any] | None = None) -> list:
    risk_cfg = (cfg or {}).get("risk", {})
    return [
        TrendAgent(),
        MomentumAgent(),
        StructureAgent(),
        VolatilityAgent(),
        RegimeAgent(),
        RiskAgent(
            min_margin_block=risk_cfg.get("min_margin_level_block", 300.0),
            min_margin_multi=risk_cfg.get("min_margin_level_multi", 800.0),
            max_spread_atr_ratio=risk_cfg.get("max_spread_atr_ratio", 0.35),
        ),
    ]


# =============================================================================
# COORDINATOR - combines the votes into one decision
# =============================================================================
DEFAULTS: dict[str, Any] = CONFIG


@dataclass
class Decision:
    bias: str                 # BUY / SELL / NEUTRAL
    confidence: float         # 0 .. 100, confidence in the bias (or in the range for NEUTRAL)
    mode: str                 # MULTI / LAYER / BLOCK
    multi_count: int
    allow_buy: bool
    allow_sell: bool
    regime: str
    score: float              # weighted direction, -1 .. +1
    reason: str
    votes: list[Vote] = field(default_factory=list)


def _by_name(votes: list[Vote]) -> dict[str, Vote]:
    return {v.agent: v for v in votes}


def decide(votes: list[Vote], cfg: dict[str, Any] | None = None) -> Decision:
    c = {**DEFAULTS, **(cfg or {})}
    weights = {**DEFAULTS["weights"], **c.get("weights", {})}
    v = _by_name(votes)

    directional = [v[name] for name in weights if name in v]
    wsum = sum(weights[d.agent] for d in directional) or 1.0
    score = sum(weights[d.agent] * d.direction for d in directional) / wsum
    sign = 1 if score > 0 else -1 if score < 0 else 0
    voting = [d for d in directional if abs(d.direction) > 0.1]
    agreement = (sum(1 for d in voting if (d.direction > 0) == (sign > 0)) / len(voting)) if voting and sign else 0.0

    vol = v.get("volatility")
    vol_regime = vol.data.get("regime", "NORMAL") if vol else "NORMAL"
    vol_factor = vol.data.get("risk_factor", 1.0) if vol else 1.0
    reg = v.get("regime")
    regime = reg.data.get("regime", "MIXED") if reg else "MIXED"
    range_quality = reg.data.get("range_quality", 0.5) if reg else 0.5
    risk = v.get("risk")
    risk_block = bool(risk and risk.data.get("block"))
    risk_ok_multi = bool(risk.data.get("ok_multi", True)) if risk else True

    # A RANGE regime only neutralizes weak scores; a strong combined vote still sets the bias
    if abs(score) < c["bias_threshold"] or (regime == "RANGE" and abs(score) < c["range_override"]):
        bias = "NEUTRAL"
        confidence = (40.0 + 50.0 * range_quality) * vol_factor
    else:
        bias = "BUY" if score > 0 else "SELL"
        base = 40.0 + 60.0 * min(1.0, abs(score) / 0.6)
        confidence = base * (0.5 + 0.5 * agreement) * vol_factor
        if regime == "TREND":
            confidence *= 1.1
    confidence = round(max(0.0, min(99.0, confidence)), 1)

    if risk_block or vol_regime == "EXTREME":
        mode, allow_buy, allow_sell = "BLOCK", False, False
    elif bias == "NEUTRAL":
        if confidence >= c["layer_confidence"]:
            mode, allow_buy, allow_sell = "LAYER", True, True
        else:
            mode, allow_buy, allow_sell = "BLOCK", False, False
    else:
        if (confidence >= c["multi_confidence"] and risk_ok_multi and agreement == 1.0
                and vol_regime in ("NORMAL", "SQUEEZE")):
            mode = "MULTI"
        elif confidence >= c["layer_confidence"]:
            mode = "LAYER"
        else:
            mode = "BLOCK"
        # Counter-trend grids only when the market is clearly ranging
        allow_opposite = regime == "RANGE"
        allow_buy = mode != "BLOCK" and (bias == "BUY" or allow_opposite)
        allow_sell = mode != "BLOCK" and (bias == "SELL" or allow_opposite)

    multi_count = 3 if confidence >= 90 else 2 if mode == "MULTI" else 1

    parts = [f"{d.agent.upper()} {d.direction:+.2f} ({d.note})" for d in directional]
    for name in ("volatility", "regime", "risk"):
        if name in v:
            parts.append(f"{name.upper()} {v[name].note}")
    reason = " | ".join(parts)

    return Decision(bias, confidence, mode, multi_count, allow_buy, allow_sell, regime,
                    round(score, 3), reason, votes)


# =============================================================================
# BRIDGE - writes the decision for the MT5 EA
# =============================================================================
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


# =============================================================================
# DATA SOURCES - MT5 live, CSV, synthetic demo
# =============================================================================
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
        try:
            import MetaTrader5 as mt5  # Windows-only package; imported lazily
        except ImportError:
            raise SystemExit("MetaTrader5 package missing. Run:  pip install MetaTrader5 pandas numpy  "
                             "(Windows, same PC as the MT5 terminal). To test without MT5: --source demo")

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


# =============================================================================
# MAIN LOOP
# =============================================================================
log = logging.getLogger("flip_agents")



def load_config(path: str | None) -> dict:
    cfg = json.loads(json.dumps(CONFIG))  # deep copy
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
    ap = argparse.ArgumentParser(prog="btc_flip_agents", description="Multi-agent BTC analyst for the MT5 Flip EA")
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
        while True:   # wait for the terminal (e.g. right after a Windows restart)
            try:
                source.connect()
                break
            except Exception as exc:
                log.error("MT5 not ready (%s) - is MetaTrader 5 open and logged in? retrying in 15 s", exc)
                time.sleep(15)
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
