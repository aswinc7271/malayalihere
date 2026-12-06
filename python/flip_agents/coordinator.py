"""Coordinator: combines the agents' votes into one trading decision for the EA.

Decision modes
  MULTI  - high conviction with the trend: EA may open several L1 orders at once
  LAYER  - normal: one L1, then grid layers
  BLOCK  - no new baskets (and no new layers when the EA has AgentBlocksLayers on)
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Any

from .agents import Vote

DEFAULTS: dict[str, Any] = {
    "weights": {"trend": 0.45, "momentum": 0.25, "structure": 0.30},
    "bias_threshold": 0.25,
    "range_override": 0.45,
    "layer_confidence": 55.0,
    "multi_confidence": 80.0,
}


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
