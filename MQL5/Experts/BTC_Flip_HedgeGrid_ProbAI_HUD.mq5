//+------------------------------------------------------------------+
//|                                 BTC_Flip_HedgeGrid_ProbAI_HUD.mq5|
//|   BTC Hedge Grid + Win Probability Engine (USD or USC cent acct) |
//|   Money inputs are in ACCOUNT currency (USC on cent accounts).   |
//|   Price inputs (grid step, spread, TP move) are BTC price in $.  |
//+------------------------------------------------------------------+
#property copyright "Algo Desk Pro"
#property version   "3.10"
#property strict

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
input double   StartCapitalUSD       = 50.0;      // Starting Balance Reference (account ccy)
input double   FlipTargetUSD         = 1000.0;    // Account Flip Goal (account ccy)
input bool     EnableFlipCompounding = true;      // Auto-Scale Base Lot & TP with Equity
input double   CompoundingStepUSD    = 100.0;     // Add +1x Base Lot per X Balance Gain (account ccy)
input double   MaxBaseLot            = 0.10;      // Max Compounded Base Lot
input double   MaxDrawdownPct        = 45.0;      // Equity Circuit Breaker (%) - 0 to Disable
input bool     CloseAllOnDD          = false;     // Liquidate All on Max DD (False = Freeze Layers)
input double   BasketStopLossPct     = 30.0;      // Per-Basket Stop Loss (% of Balance) - 0 to Disable
input int      StopLossCooldownMin   = 60;        // Minutes Before a Stopped Side May Re-Enter

input group "=== 2. Win-Probability & High-Winrate Gates ==="
input bool     EnableProbFilter      = true;      // Enforce Win-Probability Check on Every Trade
input double   MinEntryWinProbPct    = 68.0;      // Min Win Chance (%) for Initial Layer 1 Entry
input double   MinLayerWinProbPct    = 72.0;      // Min Win Chance (%) for Martingale Layers (L2+)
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
input ENUM_BASKET_TP_MODE BasketTPMode = TP_ACCOUNT_MONEY; // Basket Take-Profit Mode
input double   BaseBasketTP_USD      = 2.50;      // [Money mode] Basket TP (account ccy) at Start Capital
input double   BasketTPMoveUSD       = 200.0;     // [Price-move mode] Avg BTC Move ($) x Basket Lots
input bool     UseHedgeLock          = true;      // Pause New Opposite Cycle if Side >= Trigger
input int      HedgeTriggerLayer     = 8;         // Layer Depth to Activate Hedge Margin Lock
input double   MaxSpreadUSD          = 45.0;      // Max Allowed BTC Spread ($ price)

input group "=== 5. Execution & HUD Dashboard ==="
input ulong    MagicNumber           = 50100099;  // Unique EA Magic Number
input string   TradeComment          = "BTC_PROB_GRID";
input bool     ShowDashboard         = true;      // Render Interactive On-Chart HUD

//--- INDICATOR HANDLES
int      h_rsi_m5      = INVALID_HANDLE;
int      h_bands_m5    = INVALID_HANDLE;
int      h_atr_m5      = INVALID_HANDLE;
int      h_adx_m5      = INVALID_HANDLE;
int      h_emaFast_m15 = INVALID_HANDLE;
int      h_emaSlow_m15 = INVALID_HANDLE;

//--- GLOBAL STATE VARIABLES
bool     g_IsPaused        = false;
bool     g_DDTriggered     = false;
double   g_PeakEquity      = 0.0;

// Live Probability & Stats Cache
double   g_BuyWinProb      = 0.0;
double   g_SellWinProb     = 0.0;
string   g_BuyStatusNote   = "SCANNING";
string   g_SellStatusNote  = "SCANNING";
double   g_RealizedWinRate = 0.0;
int      g_TotalClosed     = 0;

// Account currency & ladder risk (computed from broker tick value)
string   g_Cur             = "USD";
double   g_LadderMaxLoss   = 0.0;   // loss in account ccy when the last layer opens
double   g_WipeOutMove     = -1.0;  // BTC $ move from L1 that loses the whole balance (-1 = never)
datetime g_BuyCooldownUntil  = 0;
datetime g_SellCooldownUntil = 0;

// Dashboard Object Prefix
const string PFX = "BTCPROB_";

//+------------------------------------------------------------------+
//| Expert initialization function                                   |
//+------------------------------------------------------------------+
int OnInit()
{
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(50);
   trade.SetTypeFillingBySymbol(_Symbol);

   // Initialize Technical Indicator Handles for Probability Engine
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
      Print("Failed to initialize indicator handles for Win Probability Engine.");
      return(INIT_FAILED);
   }

   g_Cur = AccountInfoString(ACCOUNT_CURRENCY);
   g_PeakEquity = MathMax(AccountInfoDouble(ACCOUNT_EQUITY), StartCapitalUSD);
   UpdateHistoricalWinRate();

   double bal0 = AccountInfoDouble(ACCOUNT_BALANCE);
   UpdateLadderRisk(ActiveBaseLot(bal0), bal0);
   PrintFormat("Account ccy=%s | 1 lot x $1 BTC move = %.4f %s | full %d-layer ladder loss = %.2f %s | wipe-out move = %s",
               g_Cur, ValuePerPriceUnit(), g_Cur, MaxLayersPerSide, g_LadderMaxLoss, g_Cur,
               (g_WipeOutMove < 0 ? "none" : "$" + DoubleToString(g_WipeOutMove, 0)));
   if(g_LadderMaxLoss > bal0)
      Print("WARNING: a full grid ladder loses more than the account balance. Lower InitialLot/LotMultiplier/MaxLayersPerSide or keep BasketStopLossPct enabled.");

   if(ShowDashboard)
      CreateDashboard();

   EventSetMillisecondTimer(250);
   return(INIT_SUCCEEDED);
}

//+------------------------------------------------------------------+
//| Expert deinitialization function                                 |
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
//| Timer event for smooth UI refresh                                |
//+------------------------------------------------------------------+
void OnTimer()
{
   if(ShowDashboard)
      UpdateDashboard();
}

//+------------------------------------------------------------------+
//| Main Tick Execution                                              |
//+------------------------------------------------------------------+
void OnTick()
{
   double equity  = AccountInfoDouble(ACCOUNT_EQUITY);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   if(equity > g_PeakEquity)
      g_PeakEquity = equity;

   // Drawdown Protection Check
   double ddPct = (g_PeakEquity > 0.0) ? ((g_PeakEquity - equity) / g_PeakEquity) * 100.0 : 0.0;
   if(MaxDrawdownPct > 0.0 && ddPct >= MaxDrawdownPct)
   {
      g_DDTriggered = true;
      if(CloseAllOnDD)
      {
         ClosePositionsByType(-1);
         g_IsPaused = true;
      }
   }
   else
   {
      g_DDTriggered = false;
   }

   // Gather Live Basket Metrics
   int    buyCount = 0, sellCount = 0;
   double buyLots  = 0.0, sellLots = 0.0;
   double buyProfit = 0.0, sellProfit = 0.0;
   double lastBuyPrice = 0.0, lastSellPrice = 0.0;
   double lowestBuy = DBL_MAX, highestSell = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != MagicNumber) continue;

      long   type   = posInfo.PositionType();
      double vol    = posInfo.Volume();
      double profit = posInfo.Profit() + posInfo.Swap() + posInfo.Commission();
      double openPx = posInfo.PriceOpen();

      if(type == POSITION_TYPE_BUY)
      {
         buyCount++;
         buyLots   += vol;
         buyProfit += profit;
         if(openPx < lowestBuy) { lowestBuy = openPx; lastBuyPrice = openPx; }
      }
      else if(type == POSITION_TYPE_SELL)
      {
         sellCount++;
         sellLots   += vol;
         sellProfit += profit;
         if(openPx > highestSell) { highestSell = openPx; lastSellPrice = openPx; }
      }
   }

   // Evaluate Real-Time Winning Probability for Both Sides Every Tick
   g_BuyWinProb  = CalculateTradeWinProbability(ORDER_TYPE_BUY,  buyCount,  g_BuyStatusNote);
   g_SellWinProb = CalculateTradeWinProbability(ORDER_TYPE_SELL, sellCount, g_SellStatusNote);

   // Dynamic Flip Scaling Calculations
   double activeBaseLot = ActiveBaseLot(balance);
   double buyTP  = BasketTarget(balance, buyLots);
   double sellTP = BasketTarget(balance, sellLots);

   bool closedAny = false;
   bool closeFailed = false;

   // 0. Per-Basket Stop Loss (works even while paused / DD-frozen)
   if(BasketStopLossPct > 0.0)
   {
      double slMoney = balance * BasketStopLossPct / 100.0;
      if(buyCount > 0 && -buyProfit >= slMoney)
      {
         PrintFormat("BUY basket stop: %.2f %s (limit %.2f)", buyProfit, g_Cur, slMoney);
         if(ClosePositionsByType(POSITION_TYPE_BUY)) { buyCount = 0; buyLots = 0.0; buyProfit = 0.0; }
         else closeFailed = true;
         g_BuyCooldownUntil = TimeCurrent() + StopLossCooldownMin * 60;
         closedAny = true;
      }
      if(sellCount > 0 && -sellProfit >= slMoney)
      {
         PrintFormat("SELL basket stop: %.2f %s (limit %.2f)", sellProfit, g_Cur, slMoney);
         if(ClosePositionsByType(POSITION_TYPE_SELL)) { sellCount = 0; sellLots = 0.0; sellProfit = 0.0; }
         else closeFailed = true;
         g_SellCooldownUntil = TimeCurrent() + StopLossCooldownMin * 60;
         closedAny = true;
      }
   }

   // 1. Check Basket Take-Profit Closures
   if(buyCount > 0 && buyProfit >= buyTP)
   {
      if(ClosePositionsByType(POSITION_TYPE_BUY)) { buyCount = 0; buyLots = 0.0; buyProfit = 0.0; }
      else closeFailed = true;
      closedAny = true;
   }
   if(sellCount > 0 && sellProfit >= sellTP)
   {
      if(ClosePositionsByType(POSITION_TYPE_SELL)) { sellCount = 0; sellLots = 0.0; sellProfit = 0.0; }
      else closeFailed = true;
      closedAny = true;
   }
   // Combined Hedge Relief Close (uses only baskets that are still open)
   if((buyCount + sellCount) >= 6 && (buyProfit + sellProfit) >= (MathMax(buyTP, sellTP) * 1.5))
   {
      if(ClosePositionsByType(-1)) { buyCount = 0; sellCount = 0; buyProfit = 0.0; sellProfit = 0.0; }
      else closeFailed = true;
      closedAny = true;
   }

   if(closedAny)
      UpdateHistoricalWinRate();

   // Never stack a fresh cycle on top of a basket that failed to close; retry next tick
   if(closeFailed)
      return;

   if(g_IsPaused || g_DDTriggered)
      return;

   // Spread Filter ($)
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double spreadUSD = ask - bid;
   if(spreadUSD > MaxSpreadUSD)
      return;

   // 2. BUY Grid & Martingale Layering (With Win-Probability Gate)
   if(EnableBuySide && buyCount < MaxLayersPerSide)
   {
      bool allowNewBuyCycle = !(UseHedgeLock && sellCount >= HedgeTriggerLayer && buyCount == 0);
      double reqWinProb = (buyCount == 0) ? MinEntryWinProbPct : MinLayerWinProbPct;
      bool probApproved = (!EnableProbFilter || g_BuyWinProb >= reqWinProb);

      if(buyCount == 0 && allowNewBuyCycle && probApproved && TimeCurrent() >= g_BuyCooldownUntil)
      {
         OpenOrder(ORDER_TYPE_BUY, activeBaseLot, StringFormat("BUY_L1_P%.0f", g_BuyWinProb));
      }
      else if(buyCount > 0 && probApproved)
      {
         double reqStep = GridStepUSD * MathPow(StepMultiplier, buyCount - 1);
         if((lastBuyPrice - ask) >= reqStep)
         {
            double nextLot = NormalizeLot(activeBaseLot * MathPow(LotMultiplier, buyCount));
            OpenOrder(ORDER_TYPE_BUY, nextLot, StringFormat("BUY_L%d_P%.0f", buyCount + 1, g_BuyWinProb));
         }
      }
   }

   // 3. SELL Grid & Martingale Layering (With Win-Probability Gate)
   if(EnableSellSide && sellCount < MaxLayersPerSide)
   {
      bool allowNewSellCycle = !(UseHedgeLock && buyCount >= HedgeTriggerLayer && sellCount == 0);
      double reqWinProb = (sellCount == 0) ? MinEntryWinProbPct : MinLayerWinProbPct;
      bool probApproved = (!EnableProbFilter || g_SellWinProb >= reqWinProb);

      if(sellCount == 0 && allowNewSellCycle && probApproved && TimeCurrent() >= g_SellCooldownUntil)
      {
         OpenOrder(ORDER_TYPE_SELL, activeBaseLot, StringFormat("SELL_L1_P%.0f", g_SellWinProb));
      }
      else if(sellCount > 0 && probApproved)
      {
         double reqStep = GridStepUSD * MathPow(StepMultiplier, sellCount - 1);
         if((bid - lastSellPrice) >= reqStep)
         {
            double nextLot = NormalizeLot(activeBaseLot * MathPow(LotMultiplier, sellCount));
            OpenOrder(ORDER_TYPE_SELL, nextLot, StringFormat("SELL_L%d_P%.0f", sellCount + 1, g_SellWinProb));
         }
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

//+------------------------------------------------------------------+
//| Compounded base lot for the current balance                      |
//+------------------------------------------------------------------+
double ActiveBaseLot(double balance)
{
   double scaleFactor = 1.0;
   if(EnableFlipCompounding && balance > StartCapitalUSD && CompoundingStepUSD > 0.0)
      scaleFactor = 1.0 + MathFloor((balance - StartCapitalUSD) / CompoundingStepUSD);
   return NormalizeLot(MathMin(InitialLot * scaleFactor, MaxBaseLot));
}

//+------------------------------------------------------------------+
//| Basket take-profit in account currency                           |
//+------------------------------------------------------------------+
double BasketTarget(double balance, double basketLots)
{
   if(BasketTPMode == TP_PRICE_MOVE)
      return MathMax(BasketTPMoveUSD * basketLots * ValuePerPriceUnit(), 0.0);
   return BaseBasketTP_USD * (EnableFlipCompounding ? MathMax(1.0, balance / MathMax(StartCapitalUSD, 0.01)) : 1.0);
}

//+------------------------------------------------------------------+
//| Worst-case ladder risk from a fresh L1 (ignores margin refusals) |
//| g_LadderMaxLoss : loss when the last layer opens                 |
//| g_WipeOutMove   : adverse BTC move that loses `capital`          |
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
//| Calculate Historical Realized Win Rate (%) for This EA           |
//+------------------------------------------------------------------+
void UpdateHistoricalWinRate()
{
   if(!HistorySelect(0, TimeCurrent()))
      return;

   int wins = 0, total = 0;
   int deals = HistoryDealsTotal();

   for(int i = 0; i < deals; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;
      if(HistoryDealGetString(ticket, DEAL_SYMBOL) != _Symbol) continue;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != (long)MagicNumber) continue;
      if(HistoryDealGetInteger(ticket, DEAL_ENTRY) != DEAL_ENTRY_OUT) continue;

      double netPnl = HistoryDealGetDouble(ticket, DEAL_PROFIT)
                    + HistoryDealGetDouble(ticket, DEAL_SWAP)
                    + HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      total++;
      if(netPnl > 0.0)
         wins++;
   }

   g_TotalClosed = total;
   g_RealizedWinRate = (total > 0) ? ((double)wins / (double)total) * 100.0 : 0.0;
}

//+------------------------------------------------------------------+
//| Helper: Open Market Order with Margin Check                      |
//+------------------------------------------------------------------+
void OpenOrder(ENUM_ORDER_TYPE orderType, double lot, string tag)
{
   double price = (orderType == ORDER_TYPE_BUY) ? SymbolInfoDouble(_Symbol, SYMBOL_ASK)
                                                : SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double marginReq = 0.0;
   if(!OrderCalcMargin(orderType, _Symbol, lot, price, marginReq))
      return;

   if(AccountInfoDouble(ACCOUNT_MARGIN_FREE) < marginReq * 1.15)
      return;

   trade.PositionOpen(_Symbol, orderType, lot, price, 0.0, 0.0, TradeComment + "_" + tag);
}

//+------------------------------------------------------------------+
//| Helper: Close Positions (-1 = All, or BUY/SELL)                  |
//| Returns true only if every targeted position was closed.         |
//+------------------------------------------------------------------+
bool ClosePositionsByType(int targetType)
{
   bool allClosed = true;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != MagicNumber) continue;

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

//+------------------------------------------------------------------+
//| Helper: Normalize Lot Size to Broker Step & Cap                  |
//+------------------------------------------------------------------+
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
//| Chart Event Handler (Interactive HUD Buttons)                    |
//+------------------------------------------------------------------+
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK) return;

   if(sparam == PFX + "BTN_PAUSE")
   {
      g_IsPaused = !g_IsPaused;
      if(!g_IsPaused && g_DDTriggered)
      {
         // Manual resume acknowledges the drawdown: measure DD from current equity again.
         g_PeakEquity  = AccountInfoDouble(ACCOUNT_EQUITY);
         g_DDTriggered = false;
         Print("Resumed after drawdown lock - peak equity reset to ", DoubleToString(g_PeakEquity, 2));
      }
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      UpdateDashboard();
   }
   else if(sparam == PFX + "BTN_CLOSE_ALL")
   {
      ClosePositionsByType(-1);
      UpdateHistoricalWinRate();
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      UpdateDashboard();
   }
   else if(sparam == PFX + "BTN_CLOSE_BUY")
   {
      ClosePositionsByType(POSITION_TYPE_BUY);
      UpdateHistoricalWinRate();
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      UpdateDashboard();
   }
   else if(sparam == PFX + "BTN_CLOSE_SELL")
   {
      ClosePositionsByType(POSITION_TYPE_SELL);
      UpdateHistoricalWinRate();
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      UpdateDashboard();
   }
}

//+------------------------------------------------------------------+
//| Build Advanced Probability + Flip HUD Dashboard                  |
//+------------------------------------------------------------------+
void CreateDashboard()
{
   int x = 18, y = 24, w = 335, h = 455;

   CreateRect(PFX + "BG", x, y, w, h, C'15,19,26', C'55,70,95');
   CreateRect(PFX + "HDR", x, y, w, 34, C'25,33,48', C'55,70,95');
   CreateLabel(PFX + "TITLE", x + 12, y + 9, StringFormat("BTC %.0f -> %.0f %s HUD", StartCapitalUSD, FlipTargetUSD, g_Cur), 10, clrGold, "Arial Bold");
   CreateLabel(PFX + "STATUS", x + 258, y + 10, "ACTIVE", 9, clrLime, "Arial Bold");

   // Flip Progress Bar
   CreateRect(PFX + "PROG_BG", x + 12, y + 44, w - 24, 16, C'30,36,46', C'70,80,100');
   CreateRect(PFX + "PROG_FILL", x + 13, y + 45, 10, 14, C'0,185,115', clrNONE);
   CreateLabel(PFX + "PROG_TXT", x + 18, y + 45, "Flip Progress: 0.0%", 8, clrWhite, "Arial Bold");

   // Live Trade Win-Probability Cards (BUY vs SELL)
   int cardY = y + 68;
   CreateRect(PFX + "BUY_CARD",  x + 12,  cardY, 150, 44, C'20,38,32', C'40,120,85');
   CreateLabel(PFX + "BUY_PR_T", x + 20,  cardY + 5,  "BUY WIN CHANCE", 8, C'150,220,180', "Arial Bold");
   CreateLabel(PFX + "BUY_PR_V", x + 20,  cardY + 21, "0.0% [WAIT]", 10, clrWhite, "Arial Bold");

   CreateRect(PFX + "SELL_CARD",  x + 172, cardY, 151, 44, C'42,24,28', C'140,55,65');
   CreateLabel(PFX + "SELL_PR_T", x + 180, cardY + 5,  "SELL WIN CHANCE", 8, C'235,165,170', "Arial Bold");
   CreateLabel(PFX + "SELL_PR_V", x + 180, cardY + 21, "0.0% [WAIT]", 10, clrWhite, "Arial Bold");

   // Metrics Rows
   int rowY = y + 122;
   int stepY = 20;
   string labels[] = {
      "Balance / Equity:",
      "Floating P/L:",
      "Drawdown / Peak:",
      "Historical Win Rate:",
      "Probability Gates:",
      "Active Base / Multi:",
      "Dynamic Basket TP:",
      "BUY Grid (L / Lots / P&L):",
      "SELL Grid (L / Lots / P&L):",
      "Full Ladder Loss:",
      "Wipe-out BTC Move:"
   };

   for(int i = 0; i < ArraySize(labels); i++)
   {
      CreateLabel(PFX + "LBL_" + IntegerToString(i), x + 12, rowY + (i * stepY), labels[i], 9, C'175,185,205', "Arial");
      CreateLabel(PFX + "VAL_" + IntegerToString(i), x + 168, rowY + (i * stepY), "--", 9, clrWhite, "Arial Bold");
   }

   // Interactive Control Buttons
   int btnY = y + 355;
   CreateButton(PFX + "BTN_PAUSE",      x + 12,  btnY,      150, 34, "PAUSE ALGO",  C'45,55,75',  clrWhite);
   CreateButton(PFX + "BTN_CLOSE_ALL",  x + 172, btnY,      151, 34, "CLOSE ALL",   C'175,40,45', clrWhite);
   CreateButton(PFX + "BTN_CLOSE_BUY",  x + 12,  btnY + 42, 150, 32, "CLOSE BUYS",  C'25,110,75', clrWhite);
   CreateButton(PFX + "BTN_CLOSE_SELL", x + 172, btnY + 42, 151, 32, "CLOSE SELLS", C'140,65,30', clrWhite);

   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| Refresh Dashboard Values                                         |
//+------------------------------------------------------------------+
void UpdateDashboard()
{
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   double flt = eq - bal;
   double dd  = (g_PeakEquity > 0.0) ? ((g_PeakEquity - eq) / g_PeakEquity) * 100.0 : 0.0;

   int buyCnt = 0, sellCnt = 0;
   double buyLot = 0.0, sellLot = 0.0, buyPnl = 0.0, sellPnl = 0.0;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      if(!posInfo.SelectByIndex(i)) continue;
      if(posInfo.Symbol() != _Symbol || posInfo.Magic() != MagicNumber) continue;
      if(posInfo.PositionType() == POSITION_TYPE_BUY)
      {
         buyCnt++;
         buyLot += posInfo.Volume();
         buyPnl += posInfo.Profit() + posInfo.Swap() + posInfo.Commission();
      }
      else
      {
         sellCnt++;
         sellLot += posInfo.Volume();
         sellPnl += posInfo.Profit() + posInfo.Swap() + posInfo.Commission();
      }
   }

   double curLot = ActiveBaseLot(bal);
   UpdateLadderRisk(curLot, bal);

   // Progress Bar
   double pct = ((eq - StartCapitalUSD) / MathMax(1.0, FlipTargetUSD - StartCapitalUSD)) * 100.0;
   pct = MathMax(0.0, MathMin(100.0, pct));
   int fillW = (int)MathMax(4, ((335 - 26) * (pct / 100.0)));
   ObjectSetInteger(0, PFX + "PROG_FILL", OBJPROP_XSIZE, fillW);
   ObjectSetString(0, PFX + "PROG_TXT", OBJPROP_TEXT, StringFormat("Flip Goal (%.0f %s): %.1f%%", FlipTargetUSD, g_Cur, pct));

   // Probability Cards Update
   double buyReq  = (buyCnt == 0)  ? MinEntryWinProbPct : MinLayerWinProbPct;
   double sellReq = (sellCnt == 0) ? MinEntryWinProbPct : MinLayerWinProbPct;

   ObjectSetString(0, PFX + "BUY_PR_V", OBJPROP_TEXT, StringFormat("%.1f%% [%s]", g_BuyWinProb, g_BuyStatusNote));
   ObjectSetInteger(0, PFX + "BUY_PR_V", OBJPROP_COLOR, (g_BuyWinProb >= buyReq ? clrLime : clrGold));

   ObjectSetString(0, PFX + "SELL_PR_V", OBJPROP_TEXT, StringFormat("%.1f%% [%s]", g_SellWinProb, g_SellStatusNote));
   ObjectSetInteger(0, PFX + "SELL_PR_V", OBJPROP_COLOR, (g_SellWinProb >= sellReq ? clrLime : clrGold));

   // Status Badge
   string stTxt = g_DDTriggered ? "DD LOCK" : (g_IsPaused ? "PAUSED" : "RUNNING");
   color  stClr = g_DDTriggered ? clrRed    : (g_IsPaused ? clrOrange : clrLime);
   ObjectSetString(0, PFX + "STATUS", OBJPROP_TEXT, stTxt);
   ObjectSetInteger(0, PFX + "STATUS", OBJPROP_COLOR, stClr);
   ObjectSetString(0, PFX + "BTN_PAUSE", OBJPROP_TEXT, g_IsPaused ? "RESUME ALGO" : "PAUSE ALGO");

   // Metric Rows
   ObjectSetString(0, PFX + "VAL_0", OBJPROP_TEXT, StringFormat("%.2f / %.2f %s", bal, eq, g_Cur));
   ObjectSetString(0, PFX + "VAL_1", OBJPROP_TEXT, StringFormat("%s%.2f %s", (flt >= 0 ? "+" : ""), flt, g_Cur));
   ObjectSetInteger(0, PFX + "VAL_1", OBJPROP_COLOR, (flt >= 0 ? clrLime : clrTomato));

   ObjectSetString(0, PFX + "VAL_2", OBJPROP_TEXT, StringFormat("%.1f%% (pk %.0f)", dd, g_PeakEquity));
   ObjectSetInteger(0, PFX + "VAL_2", OBJPROP_COLOR, (dd > 25.0 ? clrOrange : clrWhite));

   string wrText = (g_TotalClosed > 0) ? StringFormat("%.1f%% (%d trades)", g_RealizedWinRate, g_TotalClosed) : "0.0% (Warmup)";
   ObjectSetString(0, PFX + "VAL_3", OBJPROP_TEXT, wrText);
   ObjectSetInteger(0, PFX + "VAL_3", OBJPROP_COLOR, (g_RealizedWinRate >= 70.0 ? clrLime : clrSilver));

   ObjectSetString(0, PFX + "VAL_4", OBJPROP_TEXT, StringFormat("L1 >=%.0f%% | L2+ >=%.0f%%", MinEntryWinProbPct, MinLayerWinProbPct));
   ObjectSetString(0, PFX + "VAL_5", OBJPROP_TEXT, StringFormat("%.2f lot (x%.2f)", curLot, LotMultiplier));
   string tpTxt = (BasketTPMode == TP_PRICE_MOVE) ? StringFormat("+$%.0f move", BasketTPMoveUSD)
                                                  : StringFormat("%.2f %s", BasketTarget(bal, 0.0), g_Cur);
   if(BasketStopLossPct > 0.0) tpTxt += StringFormat(" | SL %.0f%%", BasketStopLossPct);
   ObjectSetString(0, PFX + "VAL_6", OBJPROP_TEXT, tpTxt);

   ObjectSetString(0, PFX + "VAL_7", OBJPROP_TEXT, StringFormat("%dL | %.2f | %.2f", buyCnt, buyLot, buyPnl));
   ObjectSetInteger(0, PFX + "VAL_7", OBJPROP_COLOR, (buyPnl >= 0 ? clrLightGreen : clrSalmon));

   ObjectSetString(0, PFX + "VAL_8", OBJPROP_TEXT, StringFormat("%dL | %.2f | %.2f", sellCnt, sellLot, sellPnl));
   ObjectSetInteger(0, PFX + "VAL_8", OBJPROP_COLOR, (sellPnl >= 0 ? clrLightGreen : clrSalmon));

   ObjectSetString(0, PFX + "VAL_9", OBJPROP_TEXT, StringFormat("-%.0f %s (L%d)", g_LadderMaxLoss, g_Cur, MaxLayersPerSide));
   ObjectSetInteger(0, PFX + "VAL_9", OBJPROP_COLOR, (g_LadderMaxLoss > bal ? clrRed : clrWhite));

   double px = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   string wipeTxt = (g_WipeOutMove < 0.0) ? "beyond full ladder"
                  : StringFormat("$%.0f (%.1f%%)", g_WipeOutMove, (px > 0.0 ? g_WipeOutMove / px * 100.0 : 0.0));
   ObjectSetString(0, PFX + "VAL_10", OBJPROP_TEXT, wipeTxt);
   ObjectSetInteger(0, PFX + "VAL_10", OBJPROP_COLOR,
                    (g_WipeOutMove >= 0.0 && px > 0.0 && g_WipeOutMove / px < 0.05) ? clrRed : clrWhite);

   ChartRedraw(0);
}

//+------------------------------------------------------------------+
//| UI Primitive Helpers                                             |
//+------------------------------------------------------------------+
void CreateRect(string name, int x, int y, int w, int h, color bg, color border)
{
   ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, border);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
}

void CreateLabel(string name, int x, int y, string text, int size, color clr, string font)
{
   ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetString(0, name, OBJPROP_FONT, font);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
}

void CreateButton(string name, int x, int y, int w, int h, string text, color bg, color txtClr)
{
   ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_COLOR, txtClr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial Bold");
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
}
