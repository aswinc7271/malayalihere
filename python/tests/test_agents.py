import numpy as np
import pandas as pd
import pytest

from flip_agents import indicators as ind
from flip_agents.agents import (MarketData, MomentumAgent, RegimeAgent, RiskAgent, StructureAgent,
                                TrendAgent, VolatilityAgent, Vote, default_agents)
from flip_agents.bridge import read_signal, render_signal, write_signal
from flip_agents.coordinator import decide
from flip_agents.data import SyntheticSource, resample_from_m5


def market(drift: float, seed: int = 7, **kw) -> MarketData:
    return SyntheticSource(drift=drift, seed=seed, **kw).snapshot()


# --- indicators -------------------------------------------------------------

def test_rsi_bounds_and_extremes():
    up = pd.Series(np.arange(1.0, 101.0))
    down = up[::-1].reset_index(drop=True)
    assert ind.rsi(up).iloc[-1] == pytest.approx(100.0)
    assert ind.rsi(down).iloc[-1] == pytest.approx(0.0, abs=1e-9)
    noisy = ind.rsi(market(0.0).frame("M5")["close"])
    assert noisy.between(0, 100).all()


def test_adx_and_atr_positive():
    df = market(0.0002).frame("H1")
    adx, plus_di, minus_di = ind.adx(df)
    assert adx.iloc[-1] > 0
    assert ind.atr(df).iloc[-1] > 0
    assert plus_di.iloc[-1] > minus_di.iloc[-1]   # uptrend: +DI on top


def test_resample_shapes():
    m5 = SyntheticSource(bars=480).m5
    frames = resample_from_m5(m5)
    assert len(frames["M15"]) == 160
    assert len(frames["H1"]) == 40
    assert len(frames["H4"]) == 10


# --- agents -----------------------------------------------------------------

@pytest.mark.parametrize("drift,sign", [(0.00025, 1), (-0.00025, -1)])
def test_trend_agent_follows_drift(drift, sign):
    vote = TrendAgent().analyze(market(drift))
    assert np.sign(vote.direction) == sign
    assert abs(vote.direction) > 0.5


def test_all_agents_return_valid_votes():
    mkt = market(0.0001)
    for agent in default_agents():
        vote = agent.analyze(mkt)
        assert -1.0 <= vote.direction <= 1.0
        assert vote.agent == agent.name


def test_volatility_agent_flags_extreme_spike():
    src = SyntheticSource(drift=0.0, bars=12000)
    m5 = src.m5.copy()
    tail = m5.index[-60:]
    m5.loc[tail, "high"] = m5.loc[tail, "close"] * 1.03       # violent last 5 hours
    m5.loc[tail, "low"] = m5.loc[tail, "close"] * 0.97
    vote = VolatilityAgent().analyze(MarketData("BTC", resample_from_m5(m5)))
    assert vote.data["regime"] in ("EXPANSION", "EXTREME")


def test_risk_agent_blocks_on_low_margin_and_wide_spread():
    mkt = market(0.0)
    mkt.account = {"margin_level": 150.0}
    assert RiskAgent().analyze(mkt).data["block"] is True
    mkt.account = {"margin_level": 500.0}
    vote = RiskAgent().analyze(mkt)
    assert vote.data["block"] is False and vote.data["ok_multi"] is False
    mkt.account, mkt.spread = None, 10_000.0
    assert RiskAgent().analyze(mkt).data["block"] is True


# --- coordinator ------------------------------------------------------------

def ctx(regime="TREND", vol="NORMAL", block=False, ok_multi=True, range_quality=0.2):
    return [
        Vote("volatility", data={"regime": vol, "risk_factor": VolatilityAgent.RISK_FACTOR[vol]}),
        Vote("regime", data={"regime": regime, "range_quality": range_quality}),
        Vote("risk", data={"block": block, "ok_multi": ok_multi}),
    ]


def test_strong_aligned_trend_gives_multi_buy():
    votes = [Vote("trend", 0.9, 0.9), Vote("momentum", 0.7, 0.7), Vote("structure", 0.8, 0.8)] + ctx()
    d = decide(votes)
    assert d.bias == "BUY" and d.mode == "MULTI"
    assert d.allow_buy and not d.allow_sell          # no counter-trend grid in a trend
    assert d.multi_count >= 2


def test_disagreement_downgrades_to_layer_or_block():
    votes = [Vote("trend", 0.6, 0.6), Vote("momentum", -0.6, 0.6), Vote("structure", 0.5, 0.5)] + ctx("MIXED")
    d = decide(votes)
    assert d.mode != "MULTI"


def test_range_allows_both_sides():
    votes = [Vote("trend", 0.05), Vote("momentum", -0.1), Vote("structure", 0.0)] + ctx("RANGE", range_quality=0.9)
    d = decide(votes)
    assert d.bias == "NEUTRAL" and d.mode == "LAYER"
    assert d.allow_buy and d.allow_sell


@pytest.mark.parametrize("kw", [{"vol": "EXTREME"}, {"block": True}])
def test_risk_or_extreme_volatility_blocks_everything(kw):
    votes = [Vote("trend", 0.9), Vote("momentum", 0.9), Vote("structure", 0.9)] + ctx(**kw)
    d = decide(votes)
    assert d.mode == "BLOCK" and not d.allow_buy and not d.allow_sell


def test_strong_score_overrides_range_label():
    votes = [Vote("trend", 0.9), Vote("momentum", 0.8), Vote("structure", 0.6)] + ctx("RANGE", range_quality=0.9)
    assert decide(votes).bias == "BUY"


def test_structure_breakout_beats_stale_pattern():
    # Lower highs, then a close far above the last swing high
    n = 160
    base = np.concatenate([np.linspace(100, 90, n - 20), np.linspace(90, 130, 20)])
    wiggle = np.sin(np.arange(n) / 2.0) * 3
    close = base + wiggle
    h1 = pd.DataFrame({"time": pd.date_range("2026-01-01", periods=n, freq="1h"),
                       "open": close, "high": close + 1, "low": close - 1, "close": close, "tick_volume": 1})
    frames = {"M5": h1, "M15": h1, "H1": h1, "H4": h1}
    vote = StructureAgent().analyze(MarketData("BTC", frames))
    assert vote.direction > 0


def test_full_pipeline_on_demo_data():
    mkt = market(0.00025)
    d = decide([a.analyze(mkt) for a in default_agents()])
    assert d.bias in ("BUY", "NEUTRAL")
    assert 0 <= d.confidence <= 99


# --- bridge -----------------------------------------------------------------

def test_signal_file_roundtrip(tmp_path):
    votes = [Vote("trend", 0.9, note="H4 up=strong\nline"), Vote("momentum", 0.7), Vote("structure", 0.8)] + ctx()
    d = decide(votes)
    text = render_signal(d, "BTCUSDc", now=1_765_000_000)
    assert text.endswith("\r\n") and "\n" not in text.replace("\r\n", "")
    path = tmp_path / "BTCFLIP_signal.txt"
    write_signal(path, text)
    sig = read_signal(path)
    assert sig["time"] == "1765000000"
    assert sig["bias"] == "BUY" and sig["mode"] == "MULTI"
    assert sig["allow_buy"] == "1" and sig["allow_sell"] == "0"
    assert "=" not in sig["reason"]                 # '=' would break the EA's key=value parser
    text.encode("ascii")                            # EA reads the file as ANSI
