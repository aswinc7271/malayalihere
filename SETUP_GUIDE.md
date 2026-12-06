# BTC Flip Engine v4 — ഉപയോഗിക്കേണ്ട സ്റ്റെപ്പുകൾ

> ⚠️ ഇതൊരു martingale grid ആണ് — ലാഭം ഗ്യാരന്റി ഇല്ല. ആദ്യം **Strategy Tester**, പിന്നെ **demo account**, അതിനു ശേഷം മാത്രം real money.

## നിങ്ങൾക്ക് വേണ്ട ഫയലുകൾ

| ഫയൽ | എന്ത് | നിർബന്ധം? |
|---|---|---|
| `BTC_Flip_HedgeGrid_ProbAI_HUD.mq5` | MT5 EA — trading, dashboard, Telegram bot, net-profit engine | ✅ |
| `btc_flip_agents.py` | Python agents — ചാർട്ട് മൊത്തം വിശകലനം ചെയ്ത് EA-ക്ക് തീരുമാനം കൊടുക്കും | optional (ശുപാർശ) |
| `BTC_HedgeGrid_1000USC.set` | Balanced settings | optional (EA default ഇതുതന്നെ) |
| `BTC_HedgeGrid_1000USC_HighFlip.set` | High Flip settings (aggressive) | optional |

EA-യും Python-ഉം **ഒരേ Windows RDP-ൽ** ആണ് ഓടേണ്ടത്.

---

## STEP 1 — EA ഇൻസ്റ്റാൾ ചെയ്യുക

1. RDP-ൽ MT5 തുറന്ന് നിങ്ങളുടെ **cent account** login ചെയ്യുക.
2. **File → Open Data Folder** → `MQL5` → `Experts` ഫോൾഡറിലേക്ക് `BTC_Flip_HedgeGrid_ProbAI_HUD.mq5` കോപ്പി ചെയ്യുക.
3. അതേ `MQL5` → `Presets` ഫോൾഡറിലേക്ക് രണ്ട് `.set` ഫയലും കോപ്പി ചെയ്യുക.
4. `.mq5` ഫയലിൽ ഡബിൾ-ക്ലിക്ക് → MetaEditor തുറക്കും → **F7 (Compile)** അമർത്തുക.
   താഴെ `0 errors` എന്ന് കാണണം. Error വന്നാൽ അതിന്റെ screenshot അയക്കുക.
5. MT5-ൽ **Navigator → Expert Advisors**-ൽ EA വരും (വന്നില്ലെങ്കിൽ right-click → Refresh).

## STEP 2 — MT5 സെറ്റിംഗ്സ് (ഒറ്റത്തവണ)

**Tools → Options → Expert Advisors**:
- ✅ Allow algorithmic trading
- ✅ Allow WebRequest for listed URL → `+` അമർത്തി `https://api.telegram.org` ചേർക്കുക → OK

## STEP 3 — Telegram ബോട്ട് ഉണ്ടാക്കുക

1. Telegram-ൽ **@BotFather** തുറക്കുക → `/newbot` അയക്കുക.
2. Bot-ന് ഒരു പേരും (ഉദാ: `My BTC Flip`) username-ഉം (ഉദാ: `mybtcflip_bot`, `_bot`-ൽ അവസാനിക്കണം) കൊടുക്കുക.
3. BotFather ഒരു **token** തരും (`123456789:AAH...` പോലെ). ഇത് കോപ്പി ചെയ്ത് വെക്കുക — **ആർക്കും ഷെയർ ചെയ്യരുത്**.

## STEP 4 — EA ചാർട്ടിൽ ഇടുക

1. BTC cent symbol chart തുറക്കുക (ഉദാ: `BTCUSDc`) — timeframe ഏതായാലും മതി (M5 നല്ലത്).
2. Navigator-ൽ നിന്ന് EA ചാർട്ടിലേക്ക് ഡ്രാഗ് ചെയ്യുക.
3. **Common tab**: ✅ Allow Algo Trading.
4. **Inputs tab** → താഴെ **Load** → `BTC_HedgeGrid_1000USC.set` (അല്ലെങ്കിൽ HighFlip) തിരഞ്ഞെടുക്കുക.
5. Inputs-ൽ ഇവ മാറ്റുക:
   - `EnableTelegram` = **true**
   - `TelegramBotToken` = STEP 3-ലെ token
   - `TelegramChatID` = **ശൂന്യമായി വിടുക** (ഇപ്പോൾ)
6. **OK** അമർത്തുക. ചാർട്ടിൽ dashboard വരും, മുകളിൽ വലത് "Algo Trading" ഐക്കൺ പച്ച ആയിരിക്കണം.

## STEP 5 — Broker ചെക്ക് (വളരെ പ്രധാനം)

MT5 താഴെ **Toolbox → Experts** tab-ൽ ഈ ലൈൻ നോക്കുക:

```
1 lot x $1 BTC move = N USC
```

- **N = 1** → ശരി, തുടരാം.
- **N = 100** → ഈ settings-ൽ ഓടിക്കരുത് (BTC $330–520 നീങ്ങിയാൽ account പോകും). EA ചാർട്ടിൽ നിന്ന് മാറ്റി എന്നോട് പറയുക.

## STEP 6 — Telegram കണക്ട് ചെയ്യുക

1. Telegram-ൽ നിങ്ങളുടെ പുതിയ bot തുറന്ന് **`/start`** അയക്കുക.
2. Bot മറുപടി തരും: `Your chat ID is 123456789`.
3. MT5-ൽ ചാർട്ടിൽ right-click → **Expert list** → EA → **Properties** → Inputs → `TelegramChatID` = ആ നമ്പർ → OK.
4. Bot-ൽ "**EA online**" മെസ്സേജ് വരും. `/help` അയച്ചാൽ ബട്ടൺ മെനു കിട്ടും.

Dashboard-ൽ "Telegram" എന്നതിന് നേരെ **ONLINE** (പച്ച) കാണണം. **ALLOW URL** കാണിച്ചാൽ STEP 2 വീണ്ടും ചെയ്യുക.

| Command | എന്ത് കിട്ടും |
|---|---|
| `/status` | Balance, equity, floating, today P/L, drawdown, flip % |
| `/positions` | ഓരോ layer-ന്റെയും lot, price, P/L, next layer, TP |
| `/stats` | Net booked, profit factor, unrecovered loss |
| `/risk` | Lot, TP/SL, ladder loss, wipe-out move |
| `/agents` | Python agents-ന്റെ തീരുമാനം |
| `/pause` / `/resume` | പുതിയ trades നിർത്തുക / തുടങ്ങുക |
| `/closeall` → `/confirm` | എല്ലാം ക്ലോസ് (60 സെക്കൻഡിനുള്ളിൽ confirm) |

## STEP 7 — Python agents തുടങ്ങുക

1. **Python 3.11+ (64-bit)** ഇൻസ്റ്റാൾ ചെയ്യുക: python.org → Download → install ചെയ്യുമ്പോൾ ✅ **Add python.exe to PATH**.
2. `btc_flip_agents.py` ഒരു ഫോൾഡറിൽ ഇടുക, ഉദാ: `C:\BTCFlip\`.
3. Notepad-ൽ ഫയൽ തുറന്ന് മുകളിലെ `CONFIG`-ൽ `"symbol": "BTCUSDc"` നിങ്ങളുടെ MT5 symbol പേര് ആക്കി save ചെയ്യുക.
4. **Command Prompt** തുറന്ന്:
   ```
   pip install MetaTrader5 pandas numpy
   cd C:\BTCFlip
   python btc_flip_agents.py --source demo --once
   ```
   (ഇത് MT5 ഇല്ലാതെയുള്ള ടെസ്റ്റ് — agents-ന്റെ output കാണും.)
5. ഇനി ലൈവ് (MT5 തുറന്നിരിക്കണം):
   ```
   python btc_flip_agents.py
   ```
   ഓരോ 30 സെക്കൻഡിലും `BUY 82% MULTI` / `NEUTRAL 60% LAYER` / `BLOCK` പോലെ കാണിക്കും. ഈ window **ക്ലോസ് ചെയ്യരുത്**.
6. Dashboard-ൽ "AI Agents" എന്നതിന് നേരെ നീല നിറത്തിൽ തീരുമാനം കാണണം (`STALE`/`NO FILE` ആണെങ്കിൽ Python ഓടുന്നില്ല). Telegram-ൽ `/agents`.

| Mode | EA എന്ത് ചെയ്യും |
|---|---|
| **MULTI** | ചാൻസ് ഹൈ + എല്ലാ agents-ഉം ഒരേ ദിശ → ഒരേ സമയം 2–3 entry |
| **LAYER** | ഒരു entry, പിന്നെ സാധാരണ grid layers |
| **BLOCK** | പുതിയ trade ഇല്ല (crash / extreme volatility / low margin) |

Python നിന്നാലും EA ഓടും — സ്വന്തം win-score മാത്രം ഉപയോഗിക്കും.

## STEP 8 — 24/7 സെറ്റപ്പ് (RDP)

1. **Auto-start**: `Win + R` → `shell:startup` → തുറക്കുന്ന ഫോൾഡറിൽ:
   - MT5-ന്റെ shortcut ഇടുക.
   - `btc_flip_agents.py`-ന്റെ shortcut ഇടുക (MT5 തുടങ്ങുന്നതുവരെ script തനിയെ കാത്തിരിക്കും).
2. **Settings → Windows Update** → Advanced → active hours സെറ്റ് ചെയ്യുക / auto-restart ഒഴിവാക്കുക.
3. **Power options** → Sleep = **Never**.
4. RDP വിടുമ്പോൾ window-ന്റെ **X (disconnect)** അമർത്തുക — **Sign out ചെയ്യരുത്**.
5. ഇനി ഫോണിൽ Telegram `/status` വഴി എപ്പോഴും നോക്കാം.

## STEP 9 — ആദ്യം ടെസ്റ്റ്, പിന്നെ real

1. **Strategy Tester** (`Ctrl+R`): EA + preset, symbol `BTCUSDc`, deposit **1000 USC**, model "Every tick based on real ticks", 3–6 മാസം. (Tester-ൽ Telegram/Python പ്രവർത്തിക്കില്ല — അത് സാധാരണം.)
2. **Demo cent account**-ൽ STEP 1–8 ചെയ്ത് 1–2 ആഴ്ച ഓടിക്കുക.
3. നോക്കേണ്ടത്: **Net Booked** (+ ആയിരിക്കണം), **Profit Factor** (1.3-ന് മുകളിൽ നല്ലത്), **Unrecovered** കുറയുന്നുണ്ടോ, max drawdown.
4. തൃപ്തികരമാണെങ്കിൽ മാത്രം real 1000 USC account-ൽ.

## Dashboard വായിക്കാൻ

- **FLIP bar**: 1000 → 20000 USC ലക്ഷ്യത്തിലേക്കുള്ള പുരോഗതി.
- **WIN SCORE cards**: BUY/SELL സ്കോർ; വെളുത്ത വര = entry-ക്ക് വേണ്ട മിനിമം.
- **GRID BASKETS**: layers, lots, P/L, avg price, next layer price, TP price. ചാർട്ടിൽ break-even (dotted), next layer (dashed), TP (solid) വരകൾ.
- **NET PROFIT ENGINE**: Net Booked, Profit Factor, Unrecovered (അടുത്ത TP-കളിലൂടെ തിരിച്ചുപിടിക്കേണ്ട loss).
- **`-` ബട്ടൺ**: dashboard ചെറുതാക്കാൻ.

## പ്രശ്നങ്ങൾ

| കാണുന്നത് | പരിഹാരം |
|---|---|
| Telegram: `ALLOW URL` | STEP 2 — `https://api.telegram.org` ചേർക്കുക |
| Telegram: `HTTP 401` | Token തെറ്റ് — BotFather-ൽ നിന്ന് വീണ്ടും കോപ്പി ചെയ്യുക |
| Telegram: `NO TOKEN` | `TelegramBotToken` ശൂന്യമാണ് |
| AI Agents: `NO FILE` / `STALE` | Python ഓടുന്നില്ല / symbol തെറ്റ് (STEP 7) |
| Python: `MT5 not ready` | MT5 തുറന്ന് login ചെയ്യുക |
| Python: `MetaTrader5 package missing` | `pip install MetaTrader5 pandas numpy` |
| Trades വരുന്നില്ല | Algo Trading പച്ചയാണോ, status `PAUSED`/`DD LOCK`/`DAY LOCK` ആണോ, agents `BLOCK` ആണോ |
