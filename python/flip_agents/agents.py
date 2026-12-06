"""Specialist agents. Each one has a single job and returns a ``Vote``.

Direction agents (trend, momentum, structure) vote -1 (bearish) .. +1 (bullish).
Context agents (volatility, regime, risk) vote 0 and put their verdict in
``Vote.data`` for the coordinator.
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

import numpy as np
import pandas as pd

from . import indicators as ind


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
