# BTC Flip Engine v4 — MT5 + Python Agents + Telegram സെറ്റപ്പ് ഗൈഡ്

> ⚠️ ഇതൊരു martingale grid ആണ്. ലാഭം ഗ്യാരന്റി ഇല്ല. ആദ്യം **Strategy Tester**-ലും, പിന്നെ **demo account**-ലും ടെസ്റ്റ് ചെയ്ത ശേഷം മാത്രം real money ഇടുക.

## ഫയലുകൾ

| ഫയൽ | എന്താണ് |
|---|---|
| `MQL5/Experts/BTC_Flip_HedgeGrid_ProbAI_HUD.mq5` | EA (trading + HUD + Telegram bot + net-profit engine) |
| `MQL5/Presets/BTC_HedgeGrid_1000USC.set` | Balanced preset (1000 USC) |
| `MQL5/Presets/BTC_HedgeGrid_1000USC_HighFlip.set` | High Flip preset (1000 USC, aggressive) |
| `python/` | Multi-agent analyst (ഓരോ agent-നും ഓരോ ജോലി) |

## 1. EA ഇൻസ്റ്റാൾ ചെയ്യുക (Windows RDP-ൽ)

1. MT5 → **File → Open Data Folder** → `MQL5\Experts`-ലേക്ക് `.mq5` ഫയൽ കോപ്പി ചെയ്യുക.
2. `MQL5\Presets`-ലേക്ക് രണ്ട് `.set` ഫയലും കോപ്പി ചെയ്യുക.
3. MetaEditor-ൽ `.mq5` തുറന്ന് **Compile (F7)** ചെയ്യുക — errors 0 ആണെന്ന് ഉറപ്പാക്കുക.
4. BTC cent symbol chart (ഉദാ: `BTCUSDc`) തുറന്ന് EA ഡ്രാഗ് ചെയ്യുക → **Inputs → Load** → preset തിരഞ്ഞെടുക്കുക.
5. **Experts tab**-ൽ ഈ ലൈൻ നോക്കുക:
   `1 lot x $1 BTC move = N USC`
   - **N = 1** → preset ശരിയാണ്.
   - **N = 100** → ഈ presets വളരെ അപകടകരമാണ് (BTC $330–$520 നീങ്ങിയാൽ account പോകും). ഓടിക്കരുത്.

## 2. Net-Profit Engine (win rate അല്ല — ടോട്ടൽ പ്രോഫിറ്റ്)

- **Recovery bank**: ഒരു basket loss-ൽ ക്ലോസ് ആയാൽ ആ loss "Unrecovered" ആയി ഓർത്തുവെക്കും. അടുത്ത basket-കളുടെ TP-യിൽ അതിന്റെ ഒരു ഭാഗം (`RecoveryShare`, default 50%) ചേർക്കും — loss തിരിച്ചുപിടിച്ച ശേഷമേ "ലാഭം" എണ്ണൂ.
- **Pair reducer**: basket ആഴത്തിൽ പോയാൽ (L4+), ഏറ്റവും ലാഭമുള്ള layer + ഏറ്റവും loss ഉള്ള layer ഒരുമിച്ച് net profit ആകുമ്പോൾ രണ്ടും ക്ലോസ് ചെയ്യും → exposure കുറയും, ലാഭം bank ചെയ്യും.
- HUD / Telegram-ൽ കാണാം: **Net Booked**, **Profit Factor**, **Unrecovered**.

## 3. Telegram ബോട്ട്

1. Telegram-ൽ **@BotFather** → `/newbot` → പേര് കൊടുക്കുക → **token** കിട്ടും.
2. MT5 → **Tools → Options → Expert Advisors** → ✅ *Allow WebRequest for listed URL* → `https://api.telegram.org` ചേർക്കുക.
3. EA inputs: `EnableTelegram=true`, `TelegramBotToken=<token>`, `TelegramChatID` ശൂന്യമായി വിടുക → EA attach ചെയ്യുക.
4. നിങ്ങളുടെ bot-ന് `/start` അയക്കുക → bot നിങ്ങളുടെ **chat ID** മറുപടി തരും.
5. ആ ID `TelegramChatID`-ൽ ഇട്ട് EA വീണ്ടും attach ചെയ്യുക. ഇനി നിങ്ങളുടെ chat-ന് മാത്രമേ account വിവരം കിട്ടൂ.

| Command | എന്ത് കിട്ടും |
|---|---|
| `/status` | Balance, equity, floating, today P/L, DD, margin, flip %, baskets |
| `/positions` | ഓരോ layer-ന്റെയും lot, open price, P/L, avg, next layer, TP |
| `/stats` | Realized today/total, net booked, profit factor, unrecovered loss |
| `/risk` | Base lot, TP/SL, ladder loss, wipe-out move, daily limit |
| `/agents` | Python agents-ന്റെ തീരുമാനം (bias, confidence, MULTI/LAYER/BLOCK) |
| `/pause`, `/resume` | പുതിയ trades നിർത്തുക / തുടങ്ങുക |
| `/closeall`, `/closebuy`, `/closesell` | ക്ലോസ് ചെയ്യാൻ — 60 സെക്കൻഡിനുള്ളിൽ `/confirm` വേണം |

ഓട്ടോമാറ്റിക് മെസ്സേജുകൾ: പുതിയ layer, basket TP/SL, pair reduce, DD lock, daily limit, flip milestone (ഓരോ 10%), ഓരോ മണിക്കൂറിലും status report.

> 🔒 Bot token ആരുമായും ഷെയർ ചെയ്യരുത്.

## 4. Python Multi-Agent സിസ്റ്റം

ഓരോ agent-നും ഓരോ ജോലി:

| Agent | ജോലി |
|---|---|
| **Trend** | H4 / H1 / M15 EMA 50/200 + slope + ADX → ട്രെൻഡ് ദിശ |
| **Momentum** | M15 MACD, RSI, rate of change → ശക്തി |
| **Structure** | H1 swing highs/lows (HH/HL, LH/LL), breakout, support/resistance |
| **Volatility** | ATR, Bollinger width → SQUEEZE / NORMAL / EXPANSION / EXTREME |
| **Regime** | TREND / RANGE / MIXED (efficiency ratio + ADX) |
| **Risk** | Margin level, spread → BLOCK / no-MULTI |
| **Coordinator** | എല്ലാം ചേർത്ത് തീരുമാനം: **MULTI** (ചാൻസ് ഹൈ → ഒരേ സമയം 2–3 entry), **LAYER** (സാധാരണ grid), **BLOCK** |

ട്രെൻഡ് ഉള്ളപ്പോൾ എതിർ ദിശയിലെ grid ബ്ലോക്ക് ചെയ്യും. RANGE ആണെങ്കിൽ രണ്ട് സൈഡും അനുവദിക്കും.

### ഇൻസ്റ്റാൾ (RDP-ൽ, MT5 ഉള്ള അതേ PC-യിൽ)

1. Python 3.11+ (64-bit) ഇൻസ്റ്റാൾ ചെയ്യുക — "Add to PATH" ടിക് ചെയ്യുക.
2. Command Prompt:
   ```
   cd path\to\python
   pip install -r requirements.txt
   copy config.example.json config.json
   ```
3. `config.json`-ൽ `"symbol"` നിങ്ങളുടെ broker-ന്റെ symbol ആക്കുക (ഉദാ: `BTCUSDc`).
4. MT5 തുറന്ന് login ചെയ്ത് വെക്കുക. എന്നിട്ട് `run_agents.bat` ഡബിൾ-ക്ലിക്ക് ചെയ്യുക.
5. ഓരോ 30 സെക്കൻഡിലും decision `Common\Files\BTCFLIP_signal.txt`-ൽ എഴുതും. EA ഇത് വായിക്കും (`EnableAgentBridge=true`).
6. ടെസ്റ്റ്: `python -m flip_agents --source demo --once` (MT5 ഇല്ലാതെ).

Python നിന്നുപോയാൽ: signal "STALE" ആകും, EA സ്വന്തം win-score മാത്രം ഉപയോഗിക്കും (`AgentRequired=true` ആക്കിയാൽ പുതിയ trades നിർത്തും).

## 5. RDP-ൽ 24/7

- MT5-ൽ **Algo Trading** ബട്ടൺ പച്ച ആയിരിക്കണം.
- RDP വിടുമ്പോൾ **window ക്ലോസ് (disconnect)** ചെയ്യുക — **Sign out ചെയ്യരുത്** (MT5 നിൽക്കും).
- Windows Update auto-restart ഓഫ് ചെയ്യുക; Power options → Sleep = Never.
- MT5-ന്റെയും `run_agents.bat`-ന്റെയും shortcut `shell:startup` ഫോൾഡറിൽ ഇടുക → restart ആയാലും തനിയെ തുടങ്ങും.
- Telegram `/status` വഴി എവിടെനിന്നും നോക്കാം.

## 6. ആദ്യം ടെസ്റ്റ് ചെയ്യുക

1. Strategy Tester: EA + preset, symbol `BTCUSDc`, deposit **1000 USC**, "Every tick based on real ticks", 3–6 മാസം. (Tester-ൽ Telegram, Python bridge പ്രവർത്തിക്കില്ല.)
2. Demo cent account-ൽ 1–2 ആഴ്ച Python + EA + Telegram ഒരുമിച്ച് ഓടിക്കുക.
3. Net Booked, Profit Factor (> 1.3 നല്ലത്), max drawdown നോക്കിയ ശേഷം മാത്രം real.
