"""Multi-agent market analyst for the BTC Flip HedgeGrid MT5 EA.

Agents (one job each): trend, momentum, structure, volatility, regime, risk.
The coordinator turns their votes into BUY / SELL / NEUTRAL + MULTI / LAYER / BLOCK
and the bridge writes it to MT5's Common\\Files folder for the EA to read.
"""

__version__ = "1.0.0"
