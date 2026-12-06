//+------------------------------------------------------------------+
//|                                 BTC_Flip_HedgeGrid_ProbAI_HUD.mq5|
//|   BTC Hedge Grid + Win-Score Engine + Pro HUD + Telegram Bot     |
//|   Money inputs are in ACCOUNT currency (USC on cent accounts).   |
//|   Price inputs (grid step, spread, TP move) are BTC price in $.  |
//+------------------------------------------------------------------+
#property copyright "Algo Desk Pro"
#property version   "4.00"
#property strict
#property description "BTC hedge grid with win-score gate, net-profit recovery engine, basket stop,"
#property description "daily loss limit, Python multi-agent bridge, pro HUD and a Telegram bot."
#property description "Telegram: add https://api.telegram.org to Tools > Options > Expert Advisors > WebRequest."

#include <Trade\Trade.mqh>
#include <Trade\PositionInfo.mqh>

CTrade         trade;
CPositionInfo  posInfo;

enum ENUM_BASKET_TP_MODE
{
   TP_ACCOUNT_MONEY = 0,   // Fixed money target (scaled with balance)
   TP_PRICE_MOVE    = 1    // Average BTC price move x basket lots (broker-independent)
};

//--- INPUT PARAMETERS
input group "=== 1. Flip & Risk Settings (money = ACCOUNT currency, e.g. USC) ==="
input double   StartCapitalUSD       = 1000.0;    // Starting Balance Reference (account ccy)
input double   FlipTargetUSD         = 20000.0;   // Account Flip Goal (account ccy)
input bool     EnableFlipCompounding = true;      // Auto-Scale Base Lot & TP with Balance
input double   CompoundingStepUSD    = 2000.0;    // Add +1x Base Lot per X Balance Gain (account ccy)
input double   MaxBaseLot            = 0.10;      // Max Compounded Base Lot
input double   MaxDrawdownPct        = 40.0;      // Equity Circuit Breaker (%) - 0 to Disable
input bool     CloseAllOnDD          = true;      // Liquidate All on Max DD (False = Freeze Layers)
input double   BasketStopLossPct     = 30.0;      // Per-Basket Stop Loss (% of Balance) - 0 to Disable
input int      StopLossCooldownMin   = 60;        // Minutes Before a Stopped Side May Re-Enter
input double   DailyLossLimitPct     = 20.0;      // Stop New Trades for the Day at -X% (0 = Off)

input group "=== 2. Win-Score Gates ==="
input bool     EnableProbFilter      = true;      // Enforce Win-Score Check on Every Trade
input double   MinEntryWinProbPct    = 68.0;      // Min Score for Initial Layer 1 Entry
input double   MinLayerWinProbPct    = 72.0;      // Min Score for Martingale Layers (L2+)
input double   MaxCounterTrendADX    = 36.0;      // Block Counter-Trend Layers Above M5 ADX Level
input int      RSI_Period            = 14;        // M5 RSI Period
input int      BB_Period             = 20;        // M5 Bollinger Bands Period
input double   BB_Deviation          = 2.0;       // M5 Bollinger Bands Deviation

input group "=== 3. Grid & Martingale Layering ==="
input double   InitialLot            = 0.01;      // Initial Base Lot Size
input double   LotMultiplier         = 1.32;      // Martingale Layer Multiplier (1.0 = Flat Grid)
input double   MaxSingleLot          = 0.50;      // Hard Cap per Individual Order
input int      MaxLayersPerSide      = 12;        // Max Open Layers per Side (Buy / Sell)
input double   GridStepUSD           = 180.0;     // Min BTC Price Distance Between Layers ($ price)
input double   StepMultiplier        = 1.12;      // Grid Step Expansion Factor (1.0 = Fixed)

input group "=== 4. Basket Take-Profit & Hedging ==="
input bool     EnableBuySide         = true;      // Trade Long (BUY) Grid
input bool     EnableSellSide        = true;      // Trade Short (SELL) Grid
input ENUM_BASKET_TP_MODE BasketTPMode = TP_PRICE_MOVE; // Basket Take-Profit Mode
input double   BaseBasketTP_USD      = 50.0;      // [Money mode] Basket TP (account ccy) at Start Capital
input double   BasketTPMoveUSD       = 200.0;     // [Price-move mode] Avg BTC Move ($) x Basket Lots
input bool     UseHedgeLock          = true;      // Pause New Opposite Cycle if Side >= Trigger
input int      HedgeTriggerLayer     = 8;         // Layer Depth to Activate Hedge Margin Lock
input double   MaxSpreadUSD          = 45.0;      // Max Allowed BTC Spread ($ price)

input group "=== 5. Execution, HUD & Chart ==="
input ulong    MagicNumber           = 50100099;  // Unique EA Magic Number
input string   TradeComment          = "BTC_PROB_GRID";
input bool     ShowDashboard         = true;      // Render Interactive On-Chart HUD
input bool     ShowChartLevels       = true;      // Draw Break-Even / Next Layer / TP Lines
input int      DashboardX            = 12;        // HUD X Position (px)
input int      DashboardY            = 20;        // HUD Y Position (px)

input group "=== 6. Telegram Bot ==="
input bool     EnableTelegram        = false;     // Enable Telegram Bot
input string   TelegramBotToken      = "";        // Bot Token from @BotFather (keep secret)
input string   TelegramChatID        = "";        // Your Chat ID (send /start to the bot to get it)
input bool     TgAllowControl        = true;      // Allow /pause /resume /close Commands
input bool     TgNotifyTrades        = true;      // Notify Every New Layer
input bool     TgNotifyCloses        = true;      // Notify Basket TP / SL / Manual Closes
input int      TgReportEveryMin      = 60;        // Auto Status Report Every N Minutes (0 = Off)
input int      TgPollSeconds         = 3;         // Command Polling Interval (sec)

input group "=== 7. Net-Profit Recovery Engine ==="
input bool     EnableRecovery        = true;      // Add Unrecovered Losses to the Next Basket TP
input double   RecoveryShare         = 0.50;      // Share of Unrecovered Loss Added per Basket (0-1)
input double   RecoveryMaxTPMult     = 3.0;       // Cap: Basket TP <= Base TP x This
input bool     EnablePairReducer     = true;      // Close Best-Profit + Worst-Loss Layer Pair at Net Gain
input int      ReducerMinLayers      = 4;         // Min Layers in a Basket Before Pair Reduction
input double   ReducerMinNetPct      = 0.20;      // Min Net Gain of a Pair (% of Balance)

input group "=== 8. Python Multi-Agent Bridge ==="
input bool     EnableAgentBridge     = false;     // Use Python Agent Signal (python/ folder)
input string   AgentSignalFile       = "BTCFLIP_signal.txt"; // File in Terminal\Common\Files
input int      AgentMaxAgeSec        = 180;       // Ignore Signal Older Than (sec)
input bool     AgentRequired         = false;     // Block New Baskets When Signal Missing/Stale
input double   AgentWeight           = 0.50;      // Agent Weight in Final Win Score (0-1)
input double   AgentMinConfidence    = 60.0;      // Min Agent Confidence (%) to Open a Basket
input int      MultiEntryCount       = 3;         // Max Orders Opened at Once in MULTI Mode (1 = off)
input bool     AgentBlocksLayers     = true;      // Stop Adding Layers When Agents Disallow That Side

//--- HUD GEOMETRY & PALETTE
#define PANEL_W        380
#define PANEL_H        586
#define HDR_H          34
#define METER_W        156
#define CLR_BG         C'13,17,23'
#define CLR_HDR        C'22,27,34'
#define CLR_BORDER     C'48,54,61'
#define CLR_CARD       C'22,27,34'
#define CLR_TEXT       C'230,237,243'
#define CLR_MUTED      C'139,148,158'
#define CLR_GOLD       C'227,179,65'
#define CLR_GREEN      C'63,185,80'
#define CLR_RED        C'248,81,73'
#define CLR_AMBER      C'210,153,34'
#define CLR_BLUE       C'88,166,255'
#define FONT_UI        "Segoe UI"
#define FONT_UI_B      "Segoe UI Semibold"
#define FONT_NUM       "Consolas"

//--- INDICATOR HANDLES
int      h_rsi_m5      = INVALID_HANDLE;
int      h_bands_m5    = INVALID_HANDLE;
int      h_atr_m5      = INVALID_HANDLE;
int      h_adx_m5      = INVALID_HANDLE;
int      h_emaFast_m15 = INVALID_HANDLE;
int      h_emaSlow_m15 = INVALID_HANDLE;

//--- BASKET SNAPSHOT
struct SideInfo
{
   int      count;       // open positions
   int      layers;      // grid depth (highest _L<n> tag; multi-entry orders share L1)
   double   lots;
   double   profit;      // profit + swap + commission (account ccy)
   double   extremePx;   // lowest BUY / highest SELL open price = last layer
   double   sumPxLots;   // for volume-weighted average price
   datetime oldest;
};

//--- GLOBAL STATE
bool     g_IsPaused        = false;
bool     g_DDTriggered     = false;
bool     g_DayLocked       = false;
bool     g_Minimized       = false;
double   g_PeakEquity      = 0.0;

double   g_BuyWinProb      = 0.0;
double   g_SellWinProb     = 0.0;
string   g_BuyStatusNote   = "SCANNING";
string   g_SellStatusNote  = "SCANNING";

string   g_Cur             = "USD";
double   g_LadderMaxLoss   = 0.0;    // loss when the last layer opens (account ccy)
double   g_WipeOutMove     = -1.0;   // BTC $ move from L1 that loses the whole balance
datetime g_BuyCooldownUntil  = 0;
datetime g_SellCooldownUntil = 0;

double   g_RealizedTotal   = 0.0;    // all closed EA deals (account ccy)
double   g_RealizedToday   = 0.0;
double   g_GrossWin        = 0.0;    // booked basket/pair profits (persistent)
double   g_GrossLoss       = 0.0;    // booked basket losses (persistent, positive number)
double   g_RecoveryDebt    = 0.0;    // realized loss not yet earned back (persistent)
double   g_DayStartBalance = 0.0;
int      g_DayKey          = 0;
int      g_LastMilestone   = -1;
uint     g_LastHistoryScan = 0;

// Telegram
bool     g_TgActive        = false;
bool     g_TgNeedSync      = false;
bool     g_TgWarned        = false;
string   g_TgStatus        = "OFF";
long     g_TgOffset        = 0;
uint     g_TgLastPoll      = 0;
uint     g_TgBackoffUntil  = 0;
int      g_TgLastCode      = 0;
datetime g_TgLastReport    = 0;
string   g_TgQueue[];
string   g_TgPendingCmd    = "";
datetime g_TgPendingTime   = 0;

// Python agent signal
bool     g_AgFresh         = false;
datetime g_AgTime          = 0;
long     g_AgAge           = 0;
string   g_AgBias          = "NONE";
double   g_AgConf          = 0.0;
string   g_AgMode          = "NONE";
int      g_AgMulti         = 0;
bool     g_AgAllowBuy      = true;
bool     g_AgAllowSell     = true;
string   g_AgRegime        = "";
string   g_AgReason        = "";
string   g_AgStatus        = "OFF";
uint     g_AgLastRead      = 0;

const string PFX = "BTCPROB_";

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(50);
   trade.SetTypeFillingBySymbol(_Symbol);

   h_rsi_m5      = iRSI(_Symbol, PERIOD_M5, RSI_Period, PRICE_CLOSE);
   h_bands_m5    = iBands(_Symbol, PERIOD_M5, BB_Period, 0, BB_Deviation, PRICE_CLOSE);
   h_atr_m5      = iATR(_Symbol, PERIOD_M5, 14);
   h_adx_m5      = iADX(_Symbol, PERIOD_M5, 14);
   h_emaFast_m15 = iMA(_Symbol, PERIOD_M15, 50, 0, MODE_EMA, PRICE_CLOSE);
   h_emaSlow_m15 = iMA(_Symbol, PERIOD_M15, 200, 0, MODE_EMA, PRICE_CLOSE);

   if(h_rsi_m5 == INVALID_HANDLE || h_bands_m5 == INVALID_HANDLE ||
      h_atr_m5 == INVALID_HANDLE || h_adx_m5 == INVALID_HANDLE ||
      h_emaFast_m15 == INVALID_HANDLE || h_emaSlow_m15 == INVALID_HANDLE)
   {
      Print("Failed to initialize indicator handles for the Win-Score Engine.");
      return(INIT_FAILED);
   }

   g_Cur        = AccountInfoString(ACCOUNT_CURRENCY);
   g_PeakEquity = MathMax(AccountInfoDouble(ACCOUNT_EQUITY), StartCapitalUSD);

   LoadPersistentStats();
   RollTradingDay();
   UpdateHistoryStats();

   double bal0 = AccountInfoDouble(ACCOUNT_BALANCE);
   UpdateLadderRisk(ActiveBaseLot(bal0), bal0);
   PrintFormat("Account ccy=%s | 1 lot x $1 BTC move = %.4f %s | full %d-layer ladder loss = %.2f %s | wipe-out move = %s",
               g_Cur, ValuePerPriceUnit(), g_Cur, MaxLayersPerSide, g_LadderMaxLoss, g_Cur,
               (g_WipeOutMove < 0 ? "none" : "$" + DoubleToString(g_WipeOutMove, 0)));
   if(g_LadderMaxLoss > bal0)
      Print("WARNING: a full grid ladder loses more than the account balance. Lower InitialLot/LotMultiplier/MaxLayersPerSide or keep BasketStopLossPct enabled.");

   g_LastMilestone = FlipMilestone(bal0);
   ReadAgentSignal();
   InitTelegram();

   if(ShowDashboard)
      CreateDashboard();

   EventSetMillisecondTimer(250);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   IndicatorRelease(h_rsi_m5);
   IndicatorRelease(h_bands_m5);
   IndicatorRelease(h_atr_m5);
   IndicatorRelease(h_adx_m5);
   IndicatorRelease(h_emaFast_m15);
   IndicatorRelease(h_emaSlow_m15);

   ObjectsDeleteAll(0, PFX);
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Timer: HUD refresh, history stats, Telegram service              |
//+------------------------------------------------------------------+
void OnTimer()
{
   if(ShowDashboard || ShowChartLevels)
      RefreshVisuals();

   uint now = GetTickCount();
   if(now - g_LastHistoryScan >= 60000)
   {
      g_LastHistoryScan = now;
      UpdateHistoryStats();
   }

   if(EnableAgentBridge && now - g_AgLastRead >= 2000)
   {
      g_AgLastRead = now;
      ReadAgentSignal();
   }

   if(g_TgActive)
      TelegramService();
}

//+------------------------------------------------------------------+
//| Main tick                                                        |
//+------------------------------------------------------------------+
void OnTick()
{
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   if(equity > g_PeakEquity)
      g_PeakEquity = equity;

   RollTradingDay();
   CheckFlipMilestone(balance);

   // --- Equity drawdown circuit breaker
   bool   wasDD = g_DDTriggered;
   double ddPct = (g_PeakEquity > 0.0) ? ((g_PeakEquity - equity) / g_PeakEquity) * 100.0 : 0.0;
   if(MaxDrawdownPct > 0.0 && ddPct >= MaxDrawdownPct)
   {
      g_DDTriggered = true;
      if(CloseAllOnDD)
      {
         SideInfo b0, s0;
         ScanPositions(b0, s0);
         if(b0.count + s0.count > 0 && ClosePositionsByType(-1))
         {
            if(b0.count > 0) RecordBasket("BUY",  b0.profit, "DD LIQUIDATION");
            if(s0.count > 0) RecordBasket("SELL", s0.profit, "DD LIQUIDATION");
            UpdateHistoryStats();
         }
         g_IsPaused = true;
      }
   }
   else
   {
      g_DDTriggered = false;
   }
   if(g_DDTriggered && !wasDD)
      QueueTelegram(E(0x1F6A8) + StringFormat(" <b>DRAWDOWN LOCK</b>\nDD %.1f%% >= %.1f%%\nEquity: <code>%s</code>\n%s",
                    ddPct, MaxDrawdownPct, Money(equity),
                    (CloseAllOnDD ? "All positions closed, EA paused. Send /resume to restart." : "New layers frozen until equity recovers.")));

   // --- Daily loss limit
   double dayPnL = equity - g_DayStartBalance;
   if(DailyLossLimitPct > 0.0 && !g_DayLocked && g_DayStartBalance > 0.0 &&
      dayPnL <= -g_DayStartBalance * DailyLossLimitPct / 100.0)
   {
      g_DayLocked = true;
      QueueTelegram(E(0x26D4) + StringFormat(" <b>DAILY LOSS LIMIT</b>\nToday: <code>%s</code> (limit -%.0f%%)\nNo new trades until the next server day. Open baskets keep their TP/SL.",
                    Signed(dayPnL), DailyLossLimitPct));
   }

   // --- Snapshot baskets
   SideInfo B, S;
   ScanPositions(B, S);

   double rawBuy  = CalculateTradeWinProbability(ORDER_TYPE_BUY,  B.layers, g_BuyStatusNote);
   double rawSell = CalculateTradeWinProbability(ORDER_TYPE_SELL, S.layers, g_SellStatusNote);
   g_BuyWinProb  = BlendWithAgent(true,  rawBuy,  B.layers, g_BuyStatusNote);
   g_SellWinProb = BlendWithAgent(false, rawSell, S.layers, g_SellStatusNote);

   double activeBaseLot = ActiveBaseLot(balance);
   double buyTP  = BasketTargetFinal(balance, B.lots);
   double sellTP = BasketTargetFinal(balance, S.lots);

   bool closedAny   = false;
   bool closeFailed = false;

   // 0. Per-basket stop loss (works even while paused / locked)
   if(BasketStopLossPct > 0.0)
   {
      double slMoney = balance * BasketStopLossPct / 100.0;
      if(B.count > 0 && -B.profit >= slMoney)
      {
         if(ClosePositionsByType(POSITION_TYPE_BUY))
         {
            RecordBasket("BUY", B.profit, "STOP LOSS");
            ResetSide(B);
            g_BuyCooldownUntil = TimeCurrent() + StopLossCooldownMin * 60;
         }
         else closeFailed = true;
         closedAny = true;
      }
      if(S.count > 0 && -S.profit >= slMoney)
      {
         if(ClosePositionsByType(POSITION_TYPE_SELL))
         {
            RecordBasket("SELL", S.profit, "STOP LOSS");
            ResetSide(S);
            g_SellCooldownUntil = TimeCurrent() + StopLossCooldownMin * 60;
         }
         else closeFailed = true;
         closedAny = true;
      }
   }

   // 1. Basket take-profit
   if(B.count > 0 && B.profit >= buyTP)
   {
      if(ClosePositionsByType(POSITION_TYPE_BUY)) { RecordBasket("BUY", B.profit, "TAKE PROFIT"); ResetSide(B); }
      else closeFailed = true;
      closedAny = true;
   }
   if(S.count > 0 && S.profit >= sellTP)
   {
      if(ClosePositionsByType(POSITION_TYPE_SELL)) { RecordBasket("SELL", S.profit, "TAKE PROFIT"); ResetSide(S); }
      else closeFailed = true;
      closedAny = true;
   }

   // Combined hedge relief close (only baskets still open)
   if((B.count + S.count) >= 6 && (B.profit + S.profit) >= MathMax(buyTP, sellTP) * 1.5)
   {
      if(ClosePositionsByType(-1)) { RecordBasket("HEDGE", B.profit + S.profit, "HEDGE RELIEF"); ResetSide(B); ResetSide(S); }
      else closeFailed = true;
      closedAny = true;
   }

   if(closedAny)
      UpdateHistoryStats();

   // 1b. Pair reducer: bank net-positive layer pairs to shrink deep baskets
   if(!closedAny && !closeFailed && EnablePairReducer)
   {
      if(PairReduce(true, B, balance) || PairReduce(false, S, balance))
      {
         UpdateHistoryStats();
         return;   // re-scan baskets on the next tick
      }
   }

   // Never stack a fresh cycle on top of a basket that failed to close
   if(closeFailed)
      return;

   if(g_IsPaused || g_DDTriggered || g_DayLocked)
      return;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if((ask - bid) > MaxSpreadUSD)
      return;

   // 2. BUY grid
   if(EnableBuySide && B.layers < MaxLayersPerSide)
   {
      bool   allowNew = !(UseHedgeLock && S.layers >= HedgeTriggerLayer);
      double req      = (B.count == 0) ? MinEntryWinProbPct : MinLayerWinProbPct;
      bool   approved = (!EnableProbFilter || g_BuyWinProb >= req);
      bool   multi    = false;

      if(B.count == 0 && allowNew && approved && TimeCurrent() >= g_BuyCooldownUntil && AgentAllowsNew(true, multi))
      {
         int n = multi ? AgentMultiCount() : 1;
         for(int k = 0; k < n; k++)
            if(!OpenOrder(ORDER_TYPE_BUY, activeBaseLot, 1, g_BuyWinProb, multi)) break;
      }
      else if(B.count > 0 && approved && AgentAllowsLayer(true))
      {
         double reqStep = GridStepUSD * MathPow(StepMultiplier, B.layers - 1);
         if((B.extremePx - ask) >= reqStep)
            OpenOrder(ORDER_TYPE_BUY, NormalizeLot(activeBaseLot * MathPow(LotMultiplier, B.layers)), B.layers + 1, g_BuyWinProb, false);
      }
   }

   // 3. SELL grid
   if(EnableSellSide && S.layers < MaxLayersPerSide)
   {
      bool   allowNew = !(UseHedgeLock && B.layers >= HedgeTriggerLayer);
      double req      = (S.count == 0) ? MinEntryWinProbPct : MinLayerWinProbPct;
      bool   approved = (!EnableProbFilter || g_SellWinProb >= req);
      bool   multi    = false;

      if(S.count == 0 && allowNew && approved && TimeCurrent() >= g_SellCooldownUntil && AgentAllowsNew(false, multi))
      {
         int n = multi ? AgentMultiCount() : 1;
         for(int k = 0; k < n; k++)
            if(!OpenOrder(ORDER_TYPE_SELL, activeBaseLot, 1, g_SellWinProb, multi)) break;
      }
      else if(S.count > 0 && approved && AgentAllowsLayer(false))
      {
         double reqStep = GridStepUSD * MathPow(StepMultiplier, S.layers - 1);
         if((bid - S.extremePx) >= reqStep)
            OpenOrder(ORDER_TYPE_SELL, NormalizeLot(activeBaseLot * MathPow(LotMultiplier, S.layers)), S.layers + 1, g_SellWinProb, false);
      }
   }
}

//+------------------------------------------------------------------+
//| 5-Factor Quantitative Trade Winning Probability Engine (0-100%)  |
//+------------------------------------------------------------------+
double CalculateTradeWinProbability(ENUM_ORDER_TYPE side, int currentLayers, string &statusOut)
{
   // Dynamic arrays set as series so that [0] = current bar, [1] = last closed bar.
   // (Fixed-size arrays are filled oldest-first, which made [0] the PREVIOUS bar.)
   double rsi[], bbMid[], bbUpper[], bbLower[], atr[], adxMain[], plusDI[], minusDI[];
   double ema50[], ema200[];
   ArraySetAsSeries(rsi, true);     ArraySetAsSeries(bbMid, true);
   ArraySetAsSeries(bbUpper, true); ArraySetAsSeries(bbLower, true);
   ArraySetAsSeries(atr, true);     ArraySetAsSeries(adxMain, true);
   ArraySetAsSeries(plusDI, true);  ArraySetAsSeries(minusDI, true);
   ArraySetAsSeries(ema50, true);   ArraySetAsSeries(ema200, true);

   if(CopyBuffer(h_rsi_m5,      0, 0, 2, rsi)     < 2) return 0.0;
   if(CopyBuffer(h_bands_m5,    0, 0, 2, bbMid)   < 2) return 0.0;
   if(CopyBuffer(h_bands_m5,    1, 0, 2, bbUpper) < 2) return 0.0;
   if(CopyBuffer(h_bands_m5,    2, 0, 2, bbLower) < 2) return 0.0;
   if(CopyBuffer(h_atr_m5,      0, 0, 2, atr)     < 2) return 0.0;
   if(CopyBuffer(h_adx_m5,      0, 0, 2, adxMain) < 2) return 0.0;
   if(CopyBuffer(h_adx_m5,      1, 0, 2, plusDI)  < 2) return 0.0;
   if(CopyBuffer(h_adx_m5,      2, 0, 2, minusDI) < 2) return 0.0;
   if(CopyBuffer(h_emaFast_m15, 0, 0, 2, ema50)   < 2) return 0.0;
   if(CopyBuffer(h_emaSlow_m15, 0, 0, 2, ema200)  < 2) return 0.0;

   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spread = ask - bid;

   double open1  = iOpen(_Symbol,  PERIOD_M5, 1);
   double close1 = iClose(_Symbol, PERIOD_M5, 1);
   double high1  = iHigh(_Symbol,  PERIOD_M5, 1);
   double low1   = iLow(_Symbol,   PERIOD_M5, 1);
   double open0  = iOpen(_Symbol,  PERIOD_M5, 0);
   double close0 = iClose(_Symbol, PERIOD_M5, 0);

   double score = 0.0;
   statusOut = "READY";

   // --- FACTOR 1: Mean-Reversion RSI + Bollinger Exhaustion (Max 35 pts) ---
   if(side == ORDER_TYPE_BUY)
   {
      if(rsi[0] <= 25.0)      score += 20.0;
      else if(rsi[0] <= 35.0) score += 16.0;
      else if(rsi[0] <= 45.0) score += 11.0;
      else if(rsi[0] <= 55.0) score += 6.0;
      else                    statusOut = "RSI HIGH";

      if(ask <= bbLower[0])      score += 15.0;
      else if(ask <= bbMid[0])   score += 10.0;
      else if(ask < bbUpper[0])  score += 4.0;
   }
   else // SELL
   {
      if(rsi[0] >= 75.0)      score += 20.0;
      else if(rsi[0] >= 65.0) score += 16.0;
      else if(rsi[0] >= 55.0) score += 11.0;
      else if(rsi[0] >= 45.0) score += 6.0;
      else                    statusOut = "RSI LOW";

      if(bid >= bbUpper[0])      score += 15.0;
      else if(bid >= bbMid[0])   score += 10.0;
      else if(bid > bbLower[0])  score += 4.0;
   }

   // --- FACTOR 2: MTF Trend & ADX Parabolic Shield (Max 25 pts) ---
   bool mtfBull = (ema50[0] > ema200[0]);
   bool diBull  = (plusDI[0] > minusDI[0]);
   bool strongTrend = (adxMain[0] > MaxCounterTrendADX);

   if(side == ORDER_TYPE_BUY)
   {
      if(strongTrend && !diBull && !mtfBull)
      {
         score -= 10.0; // Heavy penalty: crashing market
         statusOut = "ADX CRASH";
      }
      else if(mtfBull && diBull) score += 25.0;
      else if(mtfBull || adxMain[0] < 25.0) score += 18.0;
      else score += 9.0;
   }
   else // SELL
   {
      if(strongTrend && diBull && mtfBull)
      {
         score -= 10.0; // Heavy penalty: parabolic pump
         statusOut = "ADX PUMP";
      }
      else if(!mtfBull && !diBull) score += 25.0;
      else if(!mtfBull || adxMain[0] < 25.0) score += 18.0;
      else score += 9.0;
   }

   // --- FACTOR 3: ATR Volatility vs Spread Efficiency (Max 20 pts) ---
   double atrVal = MathMax(atr[0], 1.0);
   if(spread <= atrVal * 0.15 && atrVal >= GridStepUSD * 0.20)
      score += 20.0;
   else if(spread <= atrVal * 0.30)
      score += 13.0;
   else
   {
      score += 5.0;
      if(spread > MaxSpreadUSD) statusOut = "HIGH SPRD";
   }

   // --- FACTOR 4: Candle Rejection Wick & Micro-Momentum (Max 20 pts) ---
   double range1 = MathMax(high1 - low1, _Point);
   if(side == ORDER_TYPE_BUY)
   {
      double lowerWick = MathMin(open1, close1) - low1;
      if(close1 > open1 || (lowerWick / range1) >= 0.42)
         score += 14.0;
      if(close0 > open0)
         score += 6.0;
   }
   else // SELL
   {
      double upperWick = high1 - MathMax(open1, close1);
      if(close1 < open1 || (upperWick / range1) >= 0.42)
         score += 14.0;
      if(close0 < open0)
         score += 6.0;
   }

   // Clamp between 5% and 96%
   double finalProb = MathMax(5.0, MathMin(96.0, score));
   double reqThreshold = (currentLayers == 0) ? MinEntryWinProbPct : MinLayerWinProbPct;

   if(finalProb >= reqThreshold)
      statusOut = "PASS";
   else if(statusOut == "READY")
      statusOut = "WAIT";

   return finalProb;
}

//+------------------------------------------------------------------+
//| Basket snapshot helpers                                          |
//+------------------------------------------------------------------+
void ResetSide(SideInfo &s)
{
   s.count = 0; s.layers = 0; s.lots = 0.0; s.profit = 0.0;
   s.extremePx = 0.0; s.sumPxLots = 0.0; s.oldest = 0;
}

// "BTC_PROB_GRID_BUY_L3_P72" -> 3 ; 0 if no layer tag
int LayerFromComment(const string c)
{
   int n = StringLen(c);
   int p = StringFind(c, "_L");
   while(p >= 0)
   {
      int i = p + 2;
      string digits = "";
      while(i < n)
      {
         ushort ch = StringGetCharacter(c, i);
         if(ch < '0' || ch > '9') break;
         digits += ShortToString(ch);
         i++;
      }
      if(digits != "") return (int)StringToInteger(digits);
      p = StringFind(c, "_L", p + 2);
   }
   return 0;
}

void ScanPositions(SideInfo &b, SideInfo &s)
{
   ResetSide(b);
   ResetSide(s);
   int bUntagged = 0, sUntagged = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != (long)MagicNumber) continue;

      double   vol = posInfo.Volume();
      double   pnl = posInfo.Profit() + posInfo.Swap() + posInfo.Commission();
      double   px  = posInfo.PriceOpen();
      datetime t   = posInfo.Time();
      int      lay = LayerFromComment(posInfo.Comment());

      if(posInfo.PositionType() == POSITION_TYPE_BUY)
      {
         if(lay > b.layers) b.layers = lay;
         if(lay == 0) bUntagged++;
         b.count++; b.lots += vol; b.profit += pnl; b.sumPxLots += px * vol;
         if(b.extremePx == 0.0 || px < b.extremePx) b.extremePx = px;
         if(b.oldest == 0 || t < b.oldest) b.oldest = t;
      }
      else
      {
         if(lay > s.layers) s.layers = lay;
         if(lay == 0) sUntagged++;
         s.count++; s.lots += vol; s.profit += pnl; s.sumPxLots += px * vol;
         if(s.extremePx == 0.0 || px > s.extremePx) s.extremePx = px;
         if(s.oldest == 0 || t < s.oldest) s.oldest = t;
      }
   }
   // Positions without a layer tag (e.g. broker rewrote comments) count as one layer each
   b.layers = MathMax(b.layers, bUntagged);
   s.layers = MathMax(s.layers, sUntagged);
}

double AvgPx(const SideInfo &s)
{
   return (s.lots > 0.0) ? s.sumPxLots / s.lots : 0.0;
}

double NextLayerPx(bool isBuy, const SideInfo &s)
{
   if(s.count <= 0 || s.layers >= MaxLayersPerSide) return 0.0;
   double step = GridStepUSD * MathPow(StepMultiplier, MathMax(s.layers, 1) - 1);
   return isBuy ? s.extremePx - step : s.extremePx + step;
}

// Approximate price at which the basket reaches its take-profit
double TPPrice(bool isBuy, const SideInfo &s, double balance)
{
   double v = ValuePerPriceUnit();
   if(s.lots <= 0.0 || v <= 0.0) return 0.0;
   double move = BasketTargetFinal(balance, s.lots) / (s.lots * v);
   return isBuy ? AvgPx(s) + move : AvgPx(s) - move;
}

//+------------------------------------------------------------------+
//| Account money per 1.0 BTC price move for 1.00 lot                |
//| (from broker tick value, so it is correct on USC cent accounts)  |
//+------------------------------------------------------------------+
double ValuePerPriceUnit()
{
   double tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tv <= 0.0) tv = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   double ts = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   return (ts > 0.0) ? tv / ts : 0.0;
}

double ActiveBaseLot(double balance)
{
   double scaleFactor = 1.0;
   if(EnableFlipCompounding && balance > StartCapitalUSD && CompoundingStepUSD > 0.0)
      scaleFactor = 1.0 + MathFloor((balance - StartCapitalUSD) / CompoundingStepUSD);
   return NormalizeLot(MathMin(InitialLot * scaleFactor, MaxBaseLot));
}

double BasketTarget(double balance, double basketLots)
{
   if(BasketTPMode == TP_PRICE_MOVE)
      return MathMax(BasketTPMoveUSD * basketLots * ValuePerPriceUnit(), 0.0);
   return BaseBasketTP_USD * (EnableFlipCompounding ? MathMax(1.0, balance / MathMax(StartCapitalUSD, 0.01)) : 1.0);
}

// Recovery add-on: part of the unrecovered loss rides on every basket TP
double RecoveryAddOn(double baseTarget)
{
   if(!EnableRecovery || g_RecoveryDebt <= 0.0 || baseTarget <= 0.0) return 0.0;
   double share = MathMax(0.0, MathMin(1.0, RecoveryShare));
   double cap   = baseTarget * MathMax(0.0, RecoveryMaxTPMult - 1.0);
   return MathMin(g_RecoveryDebt * share, cap);
}

double BasketTargetFinal(double balance, double basketLots)
{
   double base = BasketTarget(balance, basketLots);
   return base + RecoveryAddOn(base);
}

//+------------------------------------------------------------------+
//| Pair reducer: close best-profit + worst-loss layer of one side   |
//| when together they bank at least ReducerMinNetPct of balance.    |
//+------------------------------------------------------------------+
bool PairReduce(bool isBuy, const SideInfo &side, double balance)
{
   if(side.layers < ReducerMinLayers || side.count < 2) return false;

   ulong  bestT = 0, worstT = 0;
   double bestP = -DBL_MAX, worstP = DBL_MAX;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != (long)MagicNumber) continue;
      if((posInfo.PositionType() == POSITION_TYPE_BUY) != isBuy) continue;
      double pnl = posInfo.Profit() + posInfo.Swap() + posInfo.Commission();
      if(pnl > bestP)  { bestP = pnl;  bestT = posInfo.Ticket(); }
      if(pnl < worstP) { worstP = pnl; worstT = posInfo.Ticket(); }
   }
   if(bestT == 0 || worstT == 0 || bestT == worstT) return false;
   if(bestP <= 0.0 || worstP >= 0.0) return false;

   double net = bestP + worstP;
   if(net < balance * ReducerMinNetPct / 100.0) return false;

   double booked = 0.0;
   if(trade.PositionClose(bestT))  booked += bestP;
   if(trade.PositionClose(worstT)) booked += worstP;
   if(booked == 0.0) return false;

   BookPnL(booked);
   string sideName = isBuy ? "BUY" : "SELL";
   PrintFormat("%s pair reduced: +%.2f / %.2f -> net %s", sideName, bestP, worstP, Signed(booked));
   if(TgNotifyCloses)
      QueueTelegram(E(0x2702) + StringFormat(" <b>%s pair reduced</b>
Best layer <code>%s</code> + worst layer <code>%s</code>
Net banked: <code>%s</code>
Unrecovered loss: <code>%s</code>",
                    sideName, SNum(bestP), SNum(worstP), Signed(booked), Money(g_RecoveryDebt)));
   return true;
}

//+------------------------------------------------------------------+
//| Worst-case ladder risk from a fresh L1 (ignores margin refusals) |
//+------------------------------------------------------------------+
void UpdateLadderRisk(double baseLot, double capital)
{
   double v = ValuePerPriceUnit();
   int n = MathMax(1, MaxLayersPerSide);
   double opens[], lots[];
   ArrayResize(opens, n);
   ArrayResize(lots, n);

   opens[0] = 0.0;
   lots[0]  = NormalizeLot(baseLot);
   for(int k = 1; k < n; k++)
   {
      opens[k] = opens[k - 1] + GridStepUSD * MathPow(StepMultiplier, k - 1);
      lots[k]  = NormalizeLot(baseLot * MathPow(LotMultiplier, k));
   }

   double sumL = 0.0, sumLO = 0.0;
   g_WipeOutMove = -1.0;
   for(int k = 0; k < n; k++)
   {
      sumL  += lots[k];
      sumLO += lots[k] * opens[k];
      double segEnd = (k < n - 1) ? opens[k + 1] : DBL_MAX;
      // loss(x) = v * (sumL * x - sumLO) while layers 0..k are open
      if(g_WipeOutMove < 0.0 && v > 0.0 && sumL > 0.0)
      {
         double x = (capital / v + sumLO) / sumL;
         if(x <= segEnd) g_WipeOutMove = MathMax(x, opens[k]);
      }
   }
   g_LadderMaxLoss = v * (sumL * opens[n - 1] - sumLO);
}

//+------------------------------------------------------------------+
//| Stats: persistent basket W/L, day roll, realized history         |
//+------------------------------------------------------------------+
string GVName(const string key)
{
   return "BTCPROB_" + IntegerToString((long)MagicNumber) + "_" + key;
}

void LoadPersistentStats()
{
   if(GlobalVariableCheck(GVName("GW")))     g_GrossWin        = GlobalVariableGet(GVName("GW"));
   if(GlobalVariableCheck(GVName("GL")))     g_GrossLoss       = GlobalVariableGet(GVName("GL"));
   if(GlobalVariableCheck(GVName("DEBT")))   g_RecoveryDebt    = GlobalVariableGet(GVName("DEBT"));
   if(GlobalVariableCheck(GVName("DAY")))    g_DayKey          = (int)GlobalVariableGet(GVName("DAY"));
   if(GlobalVariableCheck(GVName("DAYBAL"))) g_DayStartBalance = GlobalVariableGet(GVName("DAYBAL"));
}

void RollTradingDay()
{
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   int key = dt.year * 10000 + dt.mon * 100 + dt.day;
   if(key == g_DayKey && g_DayStartBalance > 0.0)
      return;

   bool isRollover = (g_DayKey != 0 && key != g_DayKey);
   if(isRollover)
      QueueTelegram(BuildStatsText(E(0x1F4C5) + " Daily close"));

   g_DayKey          = key;
   g_DayStartBalance = AccountInfoDouble(ACCOUNT_BALANCE);
   g_DayLocked       = false;
   GlobalVariableSet(GVName("DAY"), key);
   GlobalVariableSet(GVName("DAYBAL"), g_DayStartBalance);
}

// Books a realized result into the net-profit ledger.
// Losses raise the recovery debt; any profit pays it down first.
void BookPnL(double pnl)
{
   if(pnl >= 0.0)
   {
      g_GrossWin    += pnl;
      g_RecoveryDebt = MathMax(0.0, g_RecoveryDebt - pnl);
   }
   else
   {
      g_GrossLoss    += -pnl;
      g_RecoveryDebt += -pnl;
   }
   GlobalVariableSet(GVName("GW"), g_GrossWin);
   GlobalVariableSet(GVName("GL"), g_GrossLoss);
   GlobalVariableSet(GVName("DEBT"), g_RecoveryDebt);
}

double NetBooked()     { return g_GrossWin - g_GrossLoss; }
string ProfitFactorText()
{
   if(g_GrossLoss <= 0.0) return (g_GrossWin > 0.0) ? "inf" : "-";
   return DoubleToString(g_GrossWin / g_GrossLoss, 2);
}

void RecordBasket(const string side, double pnl, const string reason)
{
   BookPnL(pnl);
   PrintFormat("%s basket closed (%s): %s | net booked %s | unrecovered %s",
               side, reason, Money(pnl), Signed(NetBooked()), Money(g_RecoveryDebt));
   if(TgNotifyCloses)
      QueueTelegram(E(pnl >= 0.0 ? 0x2705 : 0x1F6D1) +
                    StringFormat(" <b>%s %s</b>\nResult: <code>%s</code>\nNet booked: <code>%s</code>\nUnrecovered loss: <code>%s</code>\nBalance: <code>%s</code>",
                                 side, reason, Signed(pnl), Signed(NetBooked()), Money(g_RecoveryDebt),
                                 Money(AccountInfoDouble(ACCOUNT_BALANCE))));
}

void UpdateHistoryStats()
{
   if(!HistorySelect(0, TimeCurrent() + 86400))
      return;

   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   dt.hour = 0; dt.min = 0; dt.sec = 0;
   datetime dayStart = StructToTime(dt);

   double total = 0.0, today = 0.0;
   int deals = HistoryDealsTotal();
   for(int i = 0; i < deals; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol) continue;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != (long)MagicNumber) continue;

      double net = HistoryDealGetDouble(ticket, DEAL_PROFIT)
                 + HistoryDealGetDouble(ticket, DEAL_SWAP)
                 + HistoryDealGetDouble(ticket, DEAL_COMMISSION)
                 + HistoryDealGetDouble(ticket, DEAL_FEE);
      total += net;
      if((datetime)HistoryDealGetInteger(ticket, DEAL_TIME) >= dayStart)
         today += net;
   }
   g_RealizedTotal = total;
   g_RealizedToday = today;
}

double FlipPct(double value)
{
   double pct = ((value - StartCapitalUSD) / MathMax(1.0, FlipTargetUSD - StartCapitalUSD)) * 100.0;
   return MathMax(0.0, MathMin(100.0, pct));
}

int FlipMilestone(double balance)
{
   return (int)MathFloor(FlipPct(balance) / 10.0);
}

void CheckFlipMilestone(double balance)
{
   int m = FlipMilestone(balance);
   if(g_LastMilestone < 0) { g_LastMilestone = m; return; }
   if(m > g_LastMilestone)
   {
      g_LastMilestone = m;
      QueueTelegram(E(0x1F3AF) + StringFormat(" <b>Flip milestone %d%%</b>\nBalance: <code>%s</code>\nGoal: %.0f %s",
                    m * 10, Money(balance), FlipTargetUSD, g_Cur));
   }
}

//+------------------------------------------------------------------+
//| Trading helpers                                                  |
//+------------------------------------------------------------------+
bool OpenOrder(ENUM_ORDER_TYPE orderType, double lot, int layer, double score, bool multi)
{
   double price = (orderType == ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                                : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double marginReq = 0.0;
   if(!OrderCalcMargin(orderType, _Symbol, lot, price, marginReq))
      return false;
   if(AccountInfoDouble(ACCOUNT_MARGIN_FREE) < marginReq * 1.15)
      return false;

   string side = (orderType == ORDER_TYPE_BUY) ? "BUY" : "SELL";
   string tag  = StringFormat("%s_L%d%s_P%.0f", side, layer, (multi ? "M" : ""), score);
   if(!trade.PositionOpen(_Symbol, orderType, lot, price, 0.0, 0.0, TradeComment + "_" + tag))
      return false;

   if(TgNotifyTrades)
      QueueTelegram(E(orderType == ORDER_TYPE_BUY ? 0x1F7E2 : 0x1F534) +
                    StringFormat(" <b>%s L%d%s</b> %s\nLot: <code>%.2f</code> @ <code>%s</code>\nWin score: <code>%.0f%%</code>%s",
                                 side, layer, (multi ? " MULTI" : ""), _Symbol, lot, DoubleToString(trade.ResultPrice(), _Digits), score,
                                 (EnableAgentBridge && g_AgFresh ? "\nAgents: " + AgentShortText() : "")));
   return true;
}

//| Returns true only if every targeted position was closed.         |
bool ClosePositionsByType(int targetType)
{
   bool allClosed = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != (long)MagicNumber) continue;

      if(targetType == -1 || posInfo.PositionType() == targetType)
      {
         if(!trade.PositionClose(posInfo.Ticket()))
         {
            allClosed = false;
            PrintFormat("Close failed for #%I64u: %u %s", posInfo.Ticket(),
                        trade.ResultRetcode(), trade.ResultRetcodeDescription());
         }
      }
   }
   return allClosed;
}

// Manual close from HUD button or Telegram; records the basket result
string ManualClose(int targetType, const string reason)
{
   SideInfo B, S;
   ScanPositions(B, S);
   bool doBuy  = (targetType == -1 || targetType == POSITION_TYPE_BUY)  && B.count > 0;
   bool doSell = (targetType == -1 || targetType == POSITION_TYPE_SELL) && S.count > 0;
   if(!doBuy && !doSell)
      return "Nothing to close.";

   if(!ClosePositionsByType(targetType))
      return "Close FAILED for some positions - check the Experts log.";

   if(doBuy)  RecordBasket("BUY",  B.profit, reason);
   if(doSell) RecordBasket("SELL", S.profit, reason);
   UpdateHistoryStats();
   return StringFormat("Closed. Balance: %s", Money(AccountInfoDouble(ACCOUNT_BALANCE)));
}

void ResumeAlgo()
{
   g_IsPaused = false;
   if(g_DDTriggered)
   {
      // Manual resume acknowledges the drawdown: measure DD from current equity again.
      g_PeakEquity  = AccountInfoDouble(ACCOUNT_EQUITY);
      g_DDTriggered = false;
      Print("Resumed after drawdown lock - peak equity reset to ", DoubleToString(g_PeakEquity, 2));
   }
}

double NormalizeLot(double lot)
{
   double minLot  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxLot  = MathMin(SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX), MaxSingleLot);
   double lotStep = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);

   if(lotStep <= 0.0) lotStep = 0.01;
   if(maxLot < minLot) maxLot = minLot;

   lot = MathMax(minLot, MathMin(maxLot, lot));
   // +1e-7 guards against e.g. 0.03/0.01 = 2.9999999 flooring down to 0.02
   lot = MathFloor(lot / lotStep + 1e-7) * lotStep;
   int digits = (int)MathMax(0, MathCeil(-MathLog10(lotStep) - 1e-9));
   return NormalizeDouble(MathMax(minLot, lot), digits);
}

//+------------------------------------------------------------------+
//| Python multi-agent bridge                                        |
//| Reads key=value lines written by python/flip_agents into         |
//| Terminal\Common\Files\<AgentSignalFile>.                          |
//+------------------------------------------------------------------+
void ReadAgentSignal()
{
   g_AgFresh = false;
   if(!EnableAgentBridge) { g_AgStatus = "OFF"; return; }

   int h = FileOpen(AgentSignalFile, FILE_READ | FILE_TXT | FILE_ANSI | FILE_COMMON | FILE_SHARE_READ | FILE_SHARE_WRITE);
   if(h == INVALID_HANDLE) { g_AgStatus = "NO FILE"; return; }

   datetime t = 0;
   string bias = "NONE", mode = "NONE", reason = "", regime = "", sym = "";
   double conf = 0.0;
   int    multi = 0;
   bool   allowBuy = false, allowSell = false;

   while(!FileIsEnding(h))
   {
      string line = FileReadString(h);
      int eq = StringFind(line, "=");
      if(eq <= 0) continue;
      string k = StringSubstr(line, 0, eq);
      string v = StringSubstr(line, eq + 1);
      StringTrimLeft(k); StringTrimRight(k);
      StringTrimLeft(v); StringTrimRight(v);

      if(k == "time")            t = (datetime)StringToInteger(v);
      else if(k == "symbol")     sym = v;
      else if(k == "bias")       bias = v;
      else if(k == "confidence") conf = StringToDouble(v);
      else if(k == "mode")       mode = v;
      else if(k == "multi_count") multi = (int)StringToInteger(v);
      else if(k == "allow_buy")  allowBuy  = (v == "1");
      else if(k == "allow_sell") allowSell = (v == "1");
      else if(k == "regime")     regime = v;
      else if(k == "reason")     reason = v;
   }
   FileClose(h);

   g_AgTime      = t;
   g_AgAge       = (long)(TimeGMT() - t);
   g_AgBias      = bias;
   g_AgConf      = conf;
   g_AgMode      = mode;
   g_AgMulti     = multi;
   g_AgAllowBuy  = allowBuy;
   g_AgAllowSell = allowSell;
   g_AgRegime    = regime;
   g_AgReason    = reason;
   g_AgFresh     = (t > 0 && g_AgAge <= AgentMaxAgeSec && g_AgAge > -300);
   g_AgStatus    = g_AgFresh ? AgentShortText() : (t > 0 ? "STALE " + IntegerToString(g_AgAge) + "s" : "BAD FILE");
}

string AgentShortText()
{
   return StringFormat("%s %.0f%% %s", g_AgBias, g_AgConf, g_AgMode);
}

// Final win score = internal indicator score blended with the agents' view of that side
double BlendWithAgent(bool isBuy, double raw, int layers, string &note)
{
   if(!EnableAgentBridge || !g_AgFresh || raw <= 0.0) return raw;

   string side = isBuy ? "BUY" : "SELL";
   double sideConf;
   if(g_AgBias == side)            sideConf = g_AgConf;
   else if(g_AgBias == "NEUTRAL")  sideConf = g_AgConf * 0.8;
   else                            sideConf = 100.0 - g_AgConf;

   double w = MathMax(0.0, MathMin(1.0, AgentWeight));
   double score = (1.0 - w) * raw + w * sideConf;
   double req = (layers == 0) ? MinEntryWinProbPct : MinLayerWinProbPct;
   bool allowed = isBuy ? g_AgAllowBuy : g_AgAllowSell;

   if(!allowed)          note = "AI BLOCK";
   else if(score >= req) note = "PASS";
   else if(note == "PASS") note = "WAIT";
   return score;
}

// New basket on this side? multi=true when agents call a high-conviction MULTI entry
bool AgentAllowsNew(bool isBuy, bool &multi)
{
   multi = false;
   if(!EnableAgentBridge) return true;
   if(!g_AgFresh) return !AgentRequired;
   if(g_AgMode == "BLOCK") return false;
   if(!(isBuy ? g_AgAllowBuy : g_AgAllowSell)) return false;
   if(g_AgConf < AgentMinConfidence) return false;
   multi = (g_AgMode == "MULTI" && g_AgBias == (isBuy ? "BUY" : "SELL") && MultiEntryCount > 1);
   return true;
}

bool AgentAllowsLayer(bool isBuy)
{
   if(!EnableAgentBridge || !AgentBlocksLayers || !g_AgFresh) return true;
   return isBuy ? g_AgAllowBuy : g_AgAllowSell;
}

int AgentMultiCount()
{
   int n = MathMax(1, MultiEntryCount);
   if(g_AgMulti > 0) n = MathMin(n, g_AgMulti);
   return n;
}

//+------------------------------------------------------------------+
//| Text helpers                                                     |
//+------------------------------------------------------------------+
string Money(double v)  { return DoubleToString(v, 2) + " " + g_Cur; }
string Signed(double v) { return (v >= 0.0 ? "+" : "") + DoubleToString(v, 2) + " " + g_Cur; }
string Num(double v)    { return DoubleToString(v, 2); }
string SNum(double v)   { return (v >= 0.0 ? "+" : "") + DoubleToString(v, 2); }
color  PnLColor(double v) { return (v >= 0.0) ? CLR_GREEN : CLR_RED; }

// Unicode code point -> MQL (UTF-16) string; keeps this source file pure ASCII
string E(uint cp)
{
   if(cp < 0x10000) return ShortToString((ushort)cp);
   uint v = cp - 0x10000;
   return ShortToString((ushort)(0xD800 + (v >> 10))) + ShortToString((ushort)(0xDC00 + (v & 0x3FF)));
}

string StateText()
{
   if(g_DDTriggered) return "DD LOCK";
   if(g_DayLocked)   return "DAY LOCK";
   if(g_IsPaused)    return "PAUSED";
   return "RUNNING";
}

color StateColor()
{
   if(g_DDTriggered) return CLR_RED;
   if(g_DayLocked)   return CLR_RED;
   if(g_IsPaused)    return CLR_AMBER;
   return CLR_GREEN;
}

string CooldownText()
{
   datetime now = TimeCurrent();
   string t = "";
   if(g_BuyCooldownUntil > now)  t += StringFormat("B %dm ", (int)((g_BuyCooldownUntil - now) / 60) + 1);
   if(g_SellCooldownUntil > now) t += StringFormat("S %dm", (int)((g_SellCooldownUntil - now) / 60) + 1);
   return (t == "") ? "none" : t;
}

string WipeOutText()
{
   double px = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(g_WipeOutMove < 0.0) return "beyond ladder";
   return StringFormat("$%.0f (%.1f%%)", g_WipeOutMove, (px > 0.0 ? g_WipeOutMove / px * 100.0 : 0.0));
}

//+------------------------------------------------------------------+
//| Telegram report builders (HTML parse mode)                       |
//+------------------------------------------------------------------+
string BuildStatusText(const string title)
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double dd  = (g_PeakEquity > 0.0) ? ((g_PeakEquity - eq) / g_PeakEquity) * 100.0 : 0.0;
   double ml  = AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   SideInfo B, S;
   ScanPositions(B, S);

   string t = E(0x1F4CA) + " <b>" + title + "</b>  |  " + _Symbol + "\n";
   t += "State: <b>" + StateText() + "</b>\n\n";
   t += "Balance:  <code>" + Money(bal) + "</code>\n";
   t += "Equity:   <code>" + Money(eq) + "</code>\n";
   t += "Floating: <code>" + Signed(eq - bal) + "</code>\n";
   t += "Today:    <code>" + Signed(eq - g_DayStartBalance) + "</code>\n";
   t += StringFormat("Drawdown: <code>%.1f%%</code>  Margin: <code>%s</code>\n", dd, (ml > 0.0 ? DoubleToString(ml, 0) + "%" : "-"));
   t += StringFormat("Flip: <code>%.1f%%</code> of %.0f %s\n\n", FlipPct(eq), FlipTargetUSD, g_Cur);
   t += StringFormat("%s BUY:  L%d (%d pos)  %.2f lots  <code>%s</code>\n", E(0x1F7E2), B.layers, B.count, B.lots, SNum(B.profit));
   t += StringFormat("%s SELL: L%d (%d pos)  %.2f lots  <code>%s</code>\n", E(0x1F534), S.layers, S.count, S.lots, SNum(S.profit));
   t += "Net booked: <code>" + Signed(NetBooked()) + "</code>  Unrecovered: <code>" + Money(g_RecoveryDebt) + "</code>\n";
   t += StringFormat("Win score: BUY %.0f%% [%s] | SELL %.0f%% [%s]", g_BuyWinProb, g_BuyStatusNote, g_SellWinProb, g_SellStatusNote);
   if(EnableAgentBridge) t += "\nAgents: <code>" + g_AgStatus + "</code>";
   return t;
}

string SideBlock(const string name, bool isBuy, const SideInfo &s, double bal)
{
   if(s.count == 0)
      return "<b>" + name + "</b>: no open basket\n";

   string t = StringFormat("<b>%s</b>: L%d/%d (%d pos), %.2f lots, <code>%s</code>\n", name, s.layers, MaxLayersPerSide, s.count, s.lots, Signed(s.profit));
   t += StringFormat("  Avg <code>%s</code>  TP~ <code>%s</code>\n", DoubleToString(AvgPx(s), _Digits), DoubleToString(TPPrice(isBuy, s, bal), _Digits));
   double nxt = NextLayerPx(isBuy, s);
   t += "  Next layer <code>" + (nxt > 0.0 ? DoubleToString(nxt, _Digits) : "max depth") + "</code>";
   if(s.oldest > 0) t += StringFormat("  age %dm", (int)((TimeCurrent() - s.oldest) / 60));
   t += "\n";

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != (long)MagicNumber) continue;
      bool buy = (posInfo.PositionType() == POSITION_TYPE_BUY);
      if(buy != isBuy) continue;
      t += StringFormat("  <code>%.2f @ %s  %s</code>\n", posInfo.Volume(), DoubleToString(posInfo.PriceOpen(), _Digits),
                        SNum(posInfo.Profit() + posInfo.Swap() + posInfo.Commission()));
   }
   return t;
}

string BuildPositionsText()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   SideInfo B, S;
   ScanPositions(B, S);
   string t = E(0x1F4C8) + " <b>Grid baskets</b>  |  " + _Symbol + "\n\n";
   t += SideBlock(E(0x1F7E2) + " BUY", true, B, bal) + "\n";
   t += SideBlock(E(0x1F534) + " SELL", false, S, bal);
   return t;
}

string BuildStatsText(const string title)
{
   string t = E(0x1F4B0) + " <b>" + title + "</b>\n\n";
   t += "Realized today: <code>" + Signed(g_RealizedToday) + "</code>\n";
   t += "Realized total: <code>" + Signed(g_RealizedTotal) + "</code>\n";
   t += "Net booked (wins - losses): <code>" + Signed(NetBooked()) + "</code>\n";
   t += "Gross win / loss: <code>" + Num(g_GrossWin) + " / " + Num(g_GrossLoss) + "</code>\n";
   t += "Profit factor: <code>" + ProfitFactorText() + "</code>\n";
   t += "Unrecovered loss: <code>" + Money(g_RecoveryDebt) + "</code>" + (EnableRecovery ? " (riding on next TPs)" : "") + "\n";
   t += "Balance: <code>" + Money(AccountInfoDouble(ACCOUNT_BALANCE)) + "</code>\n";
   t += "Peak equity: <code>" + Money(g_PeakEquity) + "</code>\n";
   t += StringFormat("Flip: %.1f%% of %.0f %s", FlipPct(AccountInfoDouble(ACCOUNT_BALANCE)), FlipTargetUSD, g_Cur);
   return t;
}

string BuildRiskText()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double lot = ActiveBaseLot(bal);
   UpdateLadderRisk(lot, bal);
   string t = E(0x26A0) + " <b>Risk & engine</b>\n\n";
   t += StringFormat("Base lot: <code>%.2f</code> x%.2f, %d layers max\n", lot, LotMultiplier, MaxLayersPerSide);
   t += StringFormat("1 lot x $1 move = <code>%.4f %s</code>\n", ValuePerPriceUnit(), g_Cur);
   t += "Basket TP: <code>" + (BasketTPMode == TP_PRICE_MOVE ? StringFormat("+$%.0f avg move", BasketTPMoveUSD) : Money(BasketTarget(bal, 0.0))) + "</code>\n";
   if(EnableRecovery)
      t += StringFormat("Recovery: <code>%.0f%%</code> of unrecovered loss per basket (cap x%.1f)\n", RecoveryShare * 100.0, RecoveryMaxTPMult);
   if(EnablePairReducer)
      t += StringFormat("Pair reducer: from L%d, net >= <code>%.2f%%</code>\n", ReducerMinLayers, ReducerMinNetPct);
   t += "Basket SL: <code>" + (BasketStopLossPct > 0.0 ? StringFormat("%.0f%% = %s", BasketStopLossPct, Money(bal * BasketStopLossPct / 100.0)) : "OFF") + "</code>\n";
   t += "Daily limit: <code>" + (DailyLossLimitPct > 0.0 ? StringFormat("-%.0f%%", DailyLossLimitPct) : "OFF") + "</code>" + (g_DayLocked ? " (LOCKED)" : "") + "\n";
   t += StringFormat("Equity DD breaker: <code>%.0f%%</code> (%s)\n", MaxDrawdownPct, (CloseAllOnDD ? "close all" : "freeze"));
   t += "Full ladder loss: <code>-" + Money(g_LadderMaxLoss) + "</code>\n";
   t += "Wipe-out BTC move: <code>" + WipeOutText() + "</code>\n";
   t += StringFormat("Spread: <code>$%.1f</code> (max $%.0f)\n", SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID), MaxSpreadUSD);
   t += "Cooldown: <code>" + CooldownText() + "</code>";
   return t;
}

string BuildAgentsText()
{
   if(!EnableAgentBridge)
      return "Agent bridge is OFF (EnableAgentBridge=false).";
   string t = E(0x1F9E0) + " <b>Python agents</b>\n\n";
   t += "Status: <code>" + g_AgStatus + "</code>\n";
   t += "Bias: <b>" + g_AgBias + "</b>  Confidence: <code>" + DoubleToString(g_AgConf, 1) + "%</code>\n";
   t += "Mode: <b>" + g_AgMode + "</b>" + (g_AgMode == "MULTI" ? StringFormat(" (x%d)", AgentMultiCount()) : "") + "\n";
   t += "Regime: <code>" + g_AgRegime + "</code>\n";
   t += StringFormat("Allow BUY: %s  SELL: %s\n", (g_AgAllowBuy ? "yes" : "no"), (g_AgAllowSell ? "yes" : "no"));
   t += "Age: <code>" + IntegerToString(g_AgAge) + " s</code>\n";
   if(g_AgReason != "") t += "\n" + g_AgReason;
   return t;
}

string HelpText()
{
   string t = E(0x1F916) + " <b>BTC Flip Engine bot</b>\n\n";
   t += "/status - account status\n";
   t += "/positions - open grid layers\n";
   t += "/stats - P/L and basket results\n";
   t += "/risk - risk limits and ladder exposure\n";
   t += "/agents - Python agent decision\n";
   t += "/pause, /resume - stop / restart new trades\n";
   t += "/closeall, /closebuy, /closesell - close (needs /confirm)\n";
   t += "/help - this menu";
   if(!TgAllowControl) t += "\n\nControl commands are disabled (TgAllowControl=false).";
   return t;
}

//+------------------------------------------------------------------+
//| Telegram transport                                               |
//+------------------------------------------------------------------+
void InitTelegram()
{
   g_TgActive = false;
   if(!EnableTelegram) { g_TgStatus = "OFF"; return; }
   if(MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_OPTIMIZATION)) { g_TgStatus = "TESTER"; return; }
   if(StringLen(TelegramBotToken) < 20) { g_TgStatus = "NO TOKEN"; Print("Telegram: TelegramBotToken is empty or invalid."); return; }

   g_TgActive     = true;
   g_TgNeedSync   = true;            // first timer pass skips old messages
   g_TgStatus     = "CONNECTING";
   g_TgLastReport = TimeLocal();
   if(TelegramChatID == "")
      Print("Telegram: TelegramChatID is empty. Send /start to your bot - it will reply with your chat ID.");
}

string TgUrlEncode(const string s)
{
   uchar bytes[];
   int n = StringToCharArray(s, bytes, 0, WHOLE_ARRAY, CP_UTF8);
   string out = "";
   for(int i = 0; i < n; i++)
   {
      uchar c = bytes[i];
      if(c == 0) break;
      if((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') ||
         c == '-' || c == '_' || c == '.' || c == '~')
         out += CharToString(c);
      else
         out += StringFormat("%%%02X", c);
   }
   return out;
}

bool TgCall(const string method, const string params, string &resp)
{
   resp = "";
   string url = "https://api.telegram.org/bot" + TelegramBotToken + "/" + method;
   char   data[], result[];
   string resHeaders;
   int len = StringToCharArray(params, data, 0, WHOLE_ARRAY, CP_UTF8);
   if(len > 0) ArrayResize(data, len - 1);   // drop the terminating zero

   ResetLastError();
   int code = WebRequest("POST", url, "Content-Type: application/x-www-form-urlencoded\r\n", 5000, data, result, resHeaders);
   g_TgLastCode = code;
   if(code == -1)
   {
      int err = GetLastError();
      g_TgStatus = (err == 4014) ? "ALLOW URL" : "NET ERR " + IntegerToString(err);
      if(!g_TgWarned)
      {
         g_TgWarned = true;
         PrintFormat("Telegram: WebRequest failed (error %d). Add https://api.telegram.org in Tools > Options > Expert Advisors > 'Allow WebRequest for listed URL'.", err);
      }
      g_TgBackoffUntil = GetTickCount() + 15000;
      return false;
   }

   resp = CharArrayToString(result, 0, WHOLE_ARRAY, CP_UTF8);
   if(code != 200)
   {
      g_TgStatus = "HTTP " + IntegerToString(code);
      PrintFormat("Telegram %s HTTP %d: %s", method, code, StringSubstr(resp, 0, 200));
      g_TgBackoffUntil = GetTickCount() + 15000;
      return false;
   }
   g_TgStatus = "ONLINE";
   return true;
}

bool TgSend(const string chatId, const string text, bool withKeyboard)
{
   string params = "chat_id=" + TgUrlEncode(chatId) +
                   "&parse_mode=HTML&disable_web_page_preview=true&text=" + TgUrlEncode(text);
   if(withKeyboard)
      params += "&reply_markup=" + TgUrlEncode(
         "{\"keyboard\":[[\"/status\",\"/positions\"],[\"/stats\",\"/risk\"],"
         "[\"/agents\",\"/pause\"],[\"/resume\",\"/closeall\"],[\"/help\"]],\"resize_keyboard\":true}");
   string resp;
   return TgCall("sendMessage", params, resp);
}

void QueueTelegram(const string msg)
{
   if(!g_TgActive || TelegramChatID == "")
      return;
   int n = ArraySize(g_TgQueue);
   if(n >= 30) { ArrayRemove(g_TgQueue, 0, 1); n = ArraySize(g_TgQueue); }
   ArrayResize(g_TgQueue, n + 1);
   g_TgQueue[n] = msg;
}

string ReadJsonNumber(const string s, int start)
{
   int n = StringLen(s);
   int i = start;
   while(i < n && StringGetCharacter(s, i) == ' ') i++;
   int b = i;
   while(i < n)
   {
      ushort c = StringGetCharacter(s, i);
      if((c >= '0' && c <= '9') || c == '-') i++;
      else break;
   }
   return StringSubstr(s, b, i - b);
}

string JsonValueAfter(const string s, const string key, bool isString)
{
   int p = StringFind(s, key);
   if(p < 0) return "";
   p += StringLen(key);
   if(!isString) return ReadJsonNumber(s, p);

   string out = "";
   int n = StringLen(s);
   for(int i = p; i < n; i++)
   {
      ushort c = StringGetCharacter(s, i);
      if(c == '\\' && i + 1 < n)
      {
         ushort d = StringGetCharacter(s, i + 1);
         out += (d == 'n') ? "\n" : ShortToString(d);
         i++;
         continue;
      }
      if(c == '"') break;
      out += ShortToString(c);
   }
   return out;
}

// Parses getUpdates; executes commands only when execute=true
void ProcessUpdates(const string resp, bool execute)
{
   int pos = 0;
   while(true)
   {
      int p = StringFind(resp, "\"update_id\":", pos);
      if(p < 0) break;
      p += 12;
      long uid = StringToInteger(ReadJsonNumber(resp, p));
      int nxt = StringFind(resp, "\"update_id\":", p);
      int end = (nxt < 0) ? StringLen(resp) : nxt;
      string seg = StringSubstr(resp, p, end - p);

      if(uid >= g_TgOffset) g_TgOffset = uid + 1;

      if(execute)
      {
         string chatId = JsonValueAfter(seg, "\"chat\":{\"id\":", false);
         string text   = JsonValueAfter(seg, "\"text\":\"", true);
         if(chatId != "" && text != "")
            HandleTelegramCommand(chatId, text);
      }
      if(nxt < 0) break;
      pos = end;
   }
}

void TelegramService()
{
   uint now = GetTickCount();
   if((int)(g_TgBackoffUntil - now) > 0)
      return;

   // First pass: skip commands sent while the EA was offline (no stale /closeall)
   if(g_TgNeedSync)
   {
      string resp;
      if(!TgCall("getUpdates", "offset=-1&limit=1&timeout=0", resp))
         return;
      ProcessUpdates(resp, false);
      g_TgNeedSync = false;
      g_TgLastPoll = now;
      QueueTelegram(E(0x1F916) + " <b>EA online</b> on " + _Symbol + " (" + AccountInfoString(ACCOUNT_SERVER) + ")\nSend /help for commands.");
      return;
   }

   // Send queued notifications (max 3 per pass)
   for(int sent = 0; sent < 3 && ArraySize(g_TgQueue) > 0; sent++)
   {
      if(!TgSend(TelegramChatID, g_TgQueue[0], false))
      {
         // Permanent errors (bad chat id, bot blocked): drop the message instead of retrying forever
         if(g_TgLastCode == 400 || g_TgLastCode == 403)
            ArrayRemove(g_TgQueue, 0, 1);
         return;
      }
      ArrayRemove(g_TgQueue, 0, 1);
   }

   // Poll for commands
   if(now - g_TgLastPoll >= (uint)MathMax(1, TgPollSeconds) * 1000)
   {
      g_TgLastPoll = now;
      string resp;
      string params = "offset=" + IntegerToString(g_TgOffset) + "&limit=10&timeout=0&allowed_updates=" + TgUrlEncode("[\"message\"]");
      if(TgCall("getUpdates", params, resp))
         ProcessUpdates(resp, true);
   }

   // Scheduled status report
   if(TgReportEveryMin > 0 && TelegramChatID != "" && TimeLocal() - g_TgLastReport >= TgReportEveryMin * 60)
   {
      g_TgLastReport = TimeLocal();
      QueueTelegram(BuildStatusText("Scheduled report"));
   }
}

void HandleTelegramCommand(const string chatId, const string text)
{
   string cmd = text;
   StringTrimLeft(cmd);
   StringTrimRight(cmd);
   StringToLower(cmd);
   int sp = StringFind(cmd, " ");
   if(sp > 0) cmd = StringSubstr(cmd, 0, sp);
   int at = StringFind(cmd, "@");
   if(at > 0) cmd = StringSubstr(cmd, 0, at);

   // Setup helper: tell the user their chat ID; never reveal account data to unknown chats
   if(TelegramChatID == "" || chatId != TelegramChatID)
   {
      TgSend(chatId, "Your chat ID is <code>" + chatId + "</code>\nPut it in the EA input <b>TelegramChatID</b> and re-attach the EA.", false);
      return;
   }

   if(cmd == "/start" || cmd == "/help" || cmd == "/menu")
      TgSend(chatId, HelpText(), true);
   else if(cmd == "/status")
      TgSend(chatId, BuildStatusText("Status"), false);
   else if(cmd == "/positions" || cmd == "/grid")
      TgSend(chatId, BuildPositionsText(), false);
   else if(cmd == "/stats")
      TgSend(chatId, BuildStatsText("Performance"), false);
   else if(cmd == "/risk")
      TgSend(chatId, BuildRiskText(), false);
   else if(cmd == "/agents" || cmd == "/ai")
      TgSend(chatId, BuildAgentsText(), false);
   else if(cmd == "/pause" || cmd == "/resume" || cmd == "/closeall" || cmd == "/closebuy" ||
           cmd == "/closesell" || cmd == "/confirm")
   {
      if(!TgAllowControl)
      {
         TgSend(chatId, "Control commands are disabled (TgAllowControl=false).", false);
         return;
      }
      if(cmd == "/pause")
      {
         g_IsPaused = true;
         TgSend(chatId, E(0x23F8) + " <b>Paused.</b> No new trades. Open baskets keep their TP/SL.", false);
      }
      else if(cmd == "/resume")
      {
         ResumeAlgo();
         TgSend(chatId, E(0x25B6) + " <b>Resumed.</b> State: " + StateText() +
                (g_DayLocked ? "\nDaily loss limit still active until the next server day." : ""), false);
      }
      else if(cmd == "/confirm")
      {
         if(g_TgPendingCmd == "" || TimeLocal() - g_TgPendingTime > 60)
         {
            g_TgPendingCmd = "";
            TgSend(chatId, "Nothing to confirm (or the 60 s window expired).", false);
            return;
         }
         int type = -1;
         if(g_TgPendingCmd == "/closebuy")  type = (int)POSITION_TYPE_BUY;
         if(g_TgPendingCmd == "/closesell") type = (int)POSITION_TYPE_SELL;
         g_TgPendingCmd = "";
         TgSend(chatId, ManualClose(type, "MANUAL (Telegram)"), false);
      }
      else
      {
         g_TgPendingCmd  = cmd;
         g_TgPendingTime = TimeLocal();
         TgSend(chatId, E(0x26A0) + " Send /confirm within 60 s to execute <b>" + cmd + "</b>.", false);
      }
   }
   else
      TgSend(chatId, "Unknown command. Send /help", false);
}

//+------------------------------------------------------------------+
//| Chart event handler (HUD buttons)                                |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;
   if(StringFind(sparam, PFX + "BTN_") != 0) return;

   if(sparam == PFX + "BTN_PAUSE")
   {
      if(g_IsPaused) ResumeAlgo();
      else           g_IsPaused = true;
      QueueTelegram(g_IsPaused ? "HUD: EA paused." : "HUD: EA resumed. State: " + StateText());
   }
   else if(sparam == PFX + "BTN_CLOSE_ALL")
      Print(ManualClose(-1, "MANUAL (HUD)"));
   else if(sparam == PFX + "BTN_CLOSE_BUY")
      Print(ManualClose((int)POSITION_TYPE_BUY, "MANUAL (HUD)"));
   else if(sparam == PFX + "BTN_CLOSE_SELL")
      Print(ManualClose((int)POSITION_TYPE_SELL, "MANUAL (HUD)"));
   else if(sparam == PFX + "BTN_MIN")
   {
      g_Minimized = !g_Minimized;
      ApplyMinimize();
   }

   ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
   RefreshVisuals();
}

//+------------------------------------------------------------------+
//| HUD construction                                                 |
//+------------------------------------------------------------------+
void Section(const string key, int x, int y, int w, const string title)
{
   CreateLabel(PFX + "SEC_" + key, x, y, title, 8, CLR_GOLD, FONT_UI_B, false);
   CreateRect(PFX + "SECL_" + key, x, y + 15, w, 1, CLR_BORDER, CLR_BORDER);
}

// Key/value row: label left, value right-aligned at xRight
void KV(const string key, int xLabel, int xRight, int y, const string label)
{
   CreateLabel(PFX + key + "_L", xLabel, y, label, 8, CLR_MUTED, FONT_UI, false);
   CreateLabel(PFX + key + "_V", xRight, y, "--", 8, CLR_TEXT, FONT_NUM, true);
}

void ProbCard(const string side, int cx, int cy, const string title, color accent)
{
   CreateRect(PFX + side + "_CARD", cx, cy, 172, 60, CLR_CARD, accent);
   CreateLabel(PFX + side + "_PT", cx + 8, cy + 5, title, 8, accent, FONT_UI_B, false);
   CreateLabel(PFX + side + "_PV", cx + 8, cy + 19, "0.0%", 13, CLR_TEXT, FONT_UI_B, false);
   CreateLabel(PFX + side + "_PN", cx + 164, cy + 24, "SCANNING", 8, CLR_MUTED, FONT_UI_B, true);
   CreateRect(PFX + side + "_MB", cx + 8, cy + 46, METER_W, 6, C'48,54,61', C'48,54,61');
   CreateRect(PFX + side + "_MF", cx + 8, cy + 46, 2, 6, CLR_AMBER, CLR_AMBER);
   CreateRect(PFX + side + "_MT", cx + 8, cy + 43, 2, 12, CLR_TEXT, CLR_TEXT);
}

void CreateDashboard()
{
   int x = DashboardX, y = DashboardY, w = PANEL_W;
   int c1L = x + 12, c1R = x + 184, c2L = x + 196, c2R = x + w - 12;

   CreateRect(PFX + "BG",  x, y, w, PANEL_H, CLR_BG, CLR_BORDER);
   CreateRect(PFX + "HDR", x, y, w, HDR_H, CLR_HDR, CLR_BORDER);
   CreateLabel(PFX + "TITLE", x + 12, y + 9, "BTC FLIP ENGINE v4  |  " + _Symbol, 10, CLR_GOLD, FONT_UI_B, false);
   CreateLabel(PFX + "STATUS", x + w - 40, y + 10, "RUNNING", 9, CLR_GREEN, FONT_UI_B, true);
   CreateButton(PFX + "BTN_MIN", x + w - 32, y + 6, 22, 22, "-", CLR_BORDER, CLR_TEXT);

   // Flip progress
   CreateRect(PFX + "PROG_BG", x + 12, y + 42, w - 24, 18, C'30,36,46', CLR_BORDER);
   CreateRect(PFX + "PROG_FILL", x + 13, y + 43, 4, 16, C'35,134,54', C'35,134,54');
   CreateLabel(PFX + "PROG_TXT", x + 20, y + 44, "FLIP", 8, CLR_TEXT, FONT_UI_B, false);
   CreateLabel(PFX + "PROG_PCT", x + w - 18, y + 44, "0.0%", 8, CLR_TEXT, FONT_UI_B, true);

   // Account
   Section("ACC", x + 12, y + 68, w - 24, "ACCOUNT (" + g_Cur + ")");
   string accL[] = {"Balance", "Equity", "Floating", "Today", "EA Realized", "Drawdown", "Peak Equity", "Margin Lvl"};
   for(int i = 0; i < 4; i++)
   {
      KV("A" + IntegerToString(i),     c1L, c1R, y + 88 + i * 18, accL[i]);
      KV("A" + IntegerToString(i + 4), c2L, c2R, y + 88 + i * 18, accL[i + 4]);
   }

   // Signal engine
   Section("SIG", x + 12, y + 164, w - 24, "WIN-SCORE ENGINE");
   ProbCard("BUY",  x + 12,  y + 184, "BUY WIN SCORE",  CLR_GREEN);
   ProbCard("SELL", x + 196, y + 184, "SELL WIN SCORE", CLR_RED);

   // Grid table
   Section("GRID", x + 12, y + 252, w - 24, "GRID BASKETS");
   string hdr[] = {"SIDE", "LVL", "LOTS", "P/L", "AVG", "NEXT", "TP~"};
   int    cols[] = {12, 52, 88, 128, 186, 250, 314};
   for(int c = 0; c < 7; c++)
   {
      CreateLabel(PFX + "G_H_" + IntegerToString(c), x + cols[c], y + 272, hdr[c], 7, CLR_MUTED, FONT_UI_B, false);
      CreateLabel(PFX + "G_B_" + IntegerToString(c), x + cols[c], y + 290, (c == 0 ? "BUY" : "-"), 8, (c == 0 ? CLR_GREEN : CLR_TEXT), FONT_NUM, false);
      CreateLabel(PFX + "G_S_" + IntegerToString(c), x + cols[c], y + 308, (c == 0 ? "SELL" : "-"), 8, (c == 0 ? CLR_RED : CLR_TEXT), FONT_NUM, false);
   }

   // Risk
   Section("RISK", x + 12, y + 332, w - 24, "RISK & FLIP ENGINE");
   string riskL[] = {"Base Lot", "Basket TP", "Basket SL", "Spread", "Ladder Loss", "Wipe-out", "Day Limit", "Cooldown"};
   for(int i = 0; i < 4; i++)
   {
      KV("R" + IntegerToString(i),     c1L, c1R, y + 352 + i * 18, riskL[i]);
      KV("R" + IntegerToString(i + 4), c2L, c2R, y + 352 + i * 18, riskL[i + 4]);
   }

   // Performance
   Section("PERF", x + 12, y + 428, w - 24, "NET PROFIT ENGINE & LINKS");
   KV("P0", c1L, c1R, y + 448, "Net Booked");
   KV("P1", c1L, c1R, y + 466, "Profit Factor");
   KV("P2", c1L, c1R, y + 484, "Unrecovered");
   KV("P3", c2L, c2R, y + 448, "AI Agents");
   KV("P4", c2L, c2R, y + 466, "Telegram");
   KV("P5", c2L, c2R, y + 484, "Server");

   // Controls
   int btnY = y + 510;
   CreateButton(PFX + "BTN_PAUSE",      x + 12,  btnY,      172, 30, "PAUSE ALGO",  C'45,55,75',  CLR_TEXT);
   CreateButton(PFX + "BTN_CLOSE_ALL",  x + 196, btnY,      172, 30, "CLOSE ALL",   C'175,40,45', CLR_TEXT);
   CreateButton(PFX + "BTN_CLOSE_BUY",  x + 12,  btnY + 36, 172, 28, "CLOSE BUYS",  C'25,110,75', CLR_TEXT);
   CreateButton(PFX + "BTN_CLOSE_SELL", x + 196, btnY + 36, 172, 28, "CLOSE SELLS", C'140,65,30', CLR_TEXT);

   RefreshVisuals();
}

void ApplyMinimize()
{
   int total = ObjectsTotal(0, 0, -1);
   for(int i = total - 1; i >= 0; i--)
   {
      string n = ObjectName(0, i, 0, -1);
      if(StringFind(n, PFX) != 0) continue;
      if(StringFind(n, PFX + "LVL_") == 0) continue;   // chart lines stay
      if(n == PFX + "BG" || n == PFX + "HDR" || n == PFX + "TITLE" || n == PFX + "STATUS" || n == PFX + "BTN_MIN") continue;
      ObjectSetInteger(0, n, OBJPROP_TIMEFRAMES, g_Minimized ? OBJ_NO_PERIODS : OBJ_ALL_PERIODS);
   }
   ObjectSetInteger(0, PFX + "BG", OBJPROP_YSIZE, g_Minimized ? HDR_H : PANEL_H);
   ObjectSetString(0, PFX + "BTN_MIN", OBJPROP_TEXT, g_Minimized ? "+" : "-");
   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| HUD refresh                                                      |
//+------------------------------------------------------------------+
void RefreshVisuals()
{
   SideInfo B, S;
   ScanPositions(B, S);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(ShowDashboard)   UpdateDashboard(B, S, bal);
   if(ShowChartLevels) UpdateChartLevels(B, S, bal);
   ChartRedraw(0);
}

void SetText(const string name, const string text, color clr)
{
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
}

void UpdateCard(const string side, int cx, double score, const string note, double req)
{
   bool pass = (score >= req);
   color c = pass ? CLR_GREEN : CLR_AMBER;
   SetText(PFX + side + "_PV", StringFormat("%.1f%%", score), pass ? CLR_GREEN : CLR_TEXT);
   SetText(PFX + side + "_PN", "[" + note + "]", c);
   ObjectSetInteger(0, PFX + side + "_MF", OBJPROP_XSIZE, (int)MathMax(2.0, METER_W * MathMin(score, 100.0) / 100.0));
   ObjectSetInteger(0, PFX + side + "_MF", OBJPROP_BGCOLOR, c);
   ObjectSetInteger(0, PFX + side + "_MF", OBJPROP_BORDER_COLOR, c);
   ObjectSetInteger(0, PFX + side + "_MT", OBJPROP_XDISTANCE, cx + 8 + (int)(METER_W * MathMin(req, 100.0) / 100.0));
}

void UpdateGridRow(const string r, const SideInfo &s, bool isBuy, double bal)
{
   string p = PFX + "G_" + r + "_";
   bool on = (s.count > 0);
   double nxt = NextLayerPx(isBuy, s);
   SetText(p + "1", on ? StringFormat("%d/%d", s.layers, MaxLayersPerSide) : "-", CLR_TEXT);
   SetText(p + "2", on ? DoubleToString(s.lots, 2) : "-", CLR_TEXT);
   SetText(p + "3", on ? SNum(s.profit) : "-", on ? PnLColor(s.profit) : CLR_MUTED);
   SetText(p + "4", on ? DoubleToString(AvgPx(s), 0) : "-", CLR_TEXT);
   SetText(p + "5", (on && nxt > 0.0) ? DoubleToString(nxt, 0) : (on ? "MAX" : "-"), CLR_AMBER);
   SetText(p + "6", on ? DoubleToString(TPPrice(isBuy, s, bal), 0) : "-", CLR_GREEN);
}

void UpdateDashboard(const SideInfo &B, const SideInfo &S, double bal)
{
   int    x   = DashboardX;
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double flt = eq - bal;
   double dd  = (g_PeakEquity > 0.0) ? ((g_PeakEquity - eq) / g_PeakEquity) * 100.0 : 0.0;
   double ml  = AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   double spread = SymbolInfoDouble(_Symbol, SYMBOL_ASK) - SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double curLot = ActiveBaseLot(bal);
   UpdateLadderRisk(curLot, bal);

   // Header
   SetText(PFX + "STATUS", StateText(), StateColor());
   ObjectSetString(0, PFX + "BTN_PAUSE", OBJPROP_TEXT, g_IsPaused ? "RESUME ALGO" : "PAUSE ALGO");

   // Flip progress
   double pct = FlipPct(eq);
   ObjectSetInteger(0, PFX + "PROG_FILL", OBJPROP_XSIZE, (int)MathMax(4.0, (PANEL_W - 26) * pct / 100.0));
   SetText(PFX + "PROG_TXT", StringFormat("FLIP  %.0f  >  %.0f %s", StartCapitalUSD, FlipTargetUSD, g_Cur), CLR_TEXT);
   SetText(PFX + "PROG_PCT", StringFormat("%.1f%%", pct), CLR_TEXT);

   // Account
   SetText(PFX + "A0_V", Num(bal), CLR_TEXT);
   SetText(PFX + "A1_V", Num(eq), CLR_TEXT);
   SetText(PFX + "A2_V", SNum(flt), PnLColor(flt));
   SetText(PFX + "A3_V", SNum(eq - g_DayStartBalance), PnLColor(eq - g_DayStartBalance));
   SetText(PFX + "A4_V", SNum(g_RealizedTotal), PnLColor(g_RealizedTotal));
   SetText(PFX + "A5_V", StringFormat("%.1f%%", dd), dd >= MaxDrawdownPct * 0.6 ? CLR_RED : (dd > 10.0 ? CLR_AMBER : CLR_TEXT));
   SetText(PFX + "A6_V", Num(g_PeakEquity), CLR_TEXT);
   SetText(PFX + "A7_V", ml > 0.0 ? DoubleToString(ml, 0) + "%" : "-", (ml > 0.0 && ml < 300.0) ? CLR_RED : CLR_TEXT);

   // Win-score cards
   UpdateCard("BUY",  x + 12,  g_BuyWinProb,  g_BuyStatusNote,  B.count == 0 ? MinEntryWinProbPct : MinLayerWinProbPct);
   UpdateCard("SELL", x + 196, g_SellWinProb, g_SellStatusNote, S.count == 0 ? MinEntryWinProbPct : MinLayerWinProbPct);

   // Grid table
   UpdateGridRow("B", B, true, bal);
   UpdateGridRow("S", S, false, bal);

   // Risk
   SetText(PFX + "R0_V", StringFormat("%.2f x%.2f", curLot, LotMultiplier), CLR_TEXT);
   string tpTxt = (BasketTPMode == TP_PRICE_MOVE) ? StringFormat("+$%.0f mv", BasketTPMoveUSD) : Num(BasketTarget(bal, 0.0));
   if(EnableRecovery && g_RecoveryDebt > 0.0) tpTxt += "+REC";
   SetText(PFX + "R1_V", tpTxt, CLR_GREEN);
   SetText(PFX + "R2_V", BasketStopLossPct > 0.0 ? StringFormat("%.0f%% (%.0f)", BasketStopLossPct, bal * BasketStopLossPct / 100.0) : "OFF",
           BasketStopLossPct > 0.0 ? CLR_TEXT : CLR_RED);
   SetText(PFX + "R3_V", StringFormat("$%.1f", spread), spread > MaxSpreadUSD ? CLR_RED : CLR_TEXT);
   SetText(PFX + "R4_V", StringFormat("-%.0f (L%d)", g_LadderMaxLoss, MaxLayersPerSide), g_LadderMaxLoss > bal ? CLR_RED : CLR_TEXT);
   double px = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   SetText(PFX + "R5_V", WipeOutText(), (g_WipeOutMove >= 0.0 && px > 0.0 && g_WipeOutMove / px < 0.05) ? CLR_RED : CLR_TEXT);
   SetText(PFX + "R6_V", DailyLossLimitPct > 0.0 ? StringFormat("-%.0f%% %s", DailyLossLimitPct, g_DayLocked ? "LOCKED" : "ok") : "OFF",
           g_DayLocked ? CLR_RED : CLR_TEXT);
   SetText(PFX + "R7_V", CooldownText(), CLR_TEXT);

   // Performance
   SetText(PFX + "P0_V", SNum(NetBooked()), PnLColor(NetBooked()));
   SetText(PFX + "P1_V", ProfitFactorText(), (g_GrossLoss > 0.0 && g_GrossWin < g_GrossLoss) ? CLR_RED : CLR_TEXT);
   SetText(PFX + "P2_V", Num(g_RecoveryDebt), g_RecoveryDebt > 0.0 ? CLR_AMBER : CLR_GREEN);
   SetText(PFX + "P3_V", g_AgStatus, !EnableAgentBridge ? CLR_MUTED : (g_AgFresh ? (g_AgMode == "BLOCK" ? CLR_RED : CLR_BLUE) : CLR_AMBER));
   SetText(PFX + "P4_V", g_TgStatus, g_TgStatus == "ONLINE" ? CLR_GREEN : (g_TgStatus == "OFF" || g_TgStatus == "TESTER" ? CLR_MUTED : CLR_AMBER));
   SetText(PFX + "P5_V", TimeToString(TimeCurrent(), TIME_SECONDS), CLR_MUTED);
}

//+------------------------------------------------------------------+
//| Chart levels: break-even, next layer, take-profit                |
//+------------------------------------------------------------------+
void DrawLevel(const string key, double price, color clr, ENUM_LINE_STYLE style, const string text)
{
   string n = PFX + "LVL_" + key;
   if(price <= 0.0)
   {
      if(ObjectFind(0, n) >= 0) ObjectDelete(0, n);
      return;
   }
   if(ObjectFind(0, n) < 0)
   {
      ObjectCreate(0, n, OBJ_HLINE, 0, 0, price);
      ObjectSetInteger(0, n, OBJPROP_COLOR, clr);
      ObjectSetInteger(0, n, OBJPROP_STYLE, style);
      ObjectSetInteger(0, n, OBJPROP_WIDTH, 1);
      ObjectSetInteger(0, n, OBJPROP_BACK, true);
      ObjectSetInteger(0, n, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, n, OBJPROP_HIDDEN, true);
   }
   ObjectSetDouble(0, n, OBJPROP_PRICE, price);
   ObjectSetString(0, n, OBJPROP_TEXT, text);
   ObjectSetString(0, n, OBJPROP_TOOLTIP, text + " " + DoubleToString(price, _Digits));
}

void UpdateChartLevels(const SideInfo &B, const SideInfo &S, double bal)
{
   DrawLevel("BUY_BE",    B.count > 0 ? AvgPx(B) : 0.0,              CLR_GREEN, STYLE_DOT,   "BUY break-even");
   DrawLevel("BUY_NEXT",  NextLayerPx(true, B),                       CLR_AMBER, STYLE_DASH,  StringFormat("BUY L%d", B.layers + 1));
   DrawLevel("BUY_TP",    B.count > 0 ? TPPrice(true, B, bal) : 0.0,  CLR_GREEN, STYLE_SOLID, "BUY basket TP");
   DrawLevel("SELL_BE",   S.count > 0 ? AvgPx(S) : 0.0,              CLR_RED,   STYLE_DOT,   "SELL break-even");
   DrawLevel("SELL_NEXT", NextLayerPx(false, S),                      CLR_AMBER, STYLE_DASH,  StringFormat("SELL L%d", S.layers + 1));
   DrawLevel("SELL_TP",   S.count > 0 ? TPPrice(false, S, bal) : 0.0, CLR_RED,   STYLE_SOLID, "SELL basket TP");
}

//+------------------------------------------------------------------+
//| UI primitives                                                    |
//+------------------------------------------------------------------+
void CommonProps(const string name)
{
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
}

void CreateRect(const string name, int x, int y, int w, int h, color bg, color border)
{
   ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_COLOR, border);
   CommonProps(name);
}

void CreateLabel(const string name, int x, int y, const string text, int size, color clr, const string font, bool alignRight)
{
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetString(0, name, OBJPROP_FONT, font);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, alignRight ? ANCHOR_RIGHT_UPPER : ANCHOR_LEFT_UPPER);
   CommonProps(name);
}

void CreateButton(const string name, int x, int y, int w, int h, const string text, color bg, color txtClr)
{
   ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_COLOR, txtClr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8);
   ObjectSetString(0, name, OBJPROP_FONT, FONT_UI_B);
   CommonProps(name);
}
