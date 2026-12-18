//+------------------------------------------------------------------+
//|                                        DualGridHedge_v1.017.mq5   |
//|                              WorkBuddy  |  2026-12-18             |
//|                                                                  |
//|  v1.017  XAUUSD 三引擎智能交易系统                                  |
//|  本版变更：关闭每日21-22点暂停与每小时随机10分钟暂停（开关默认false）  |
//|  引擎A 震荡(区间高抛低吸) / 引擎B 趋势(顺势+金字塔+分批止盈+移动止损)  |
//|  引擎C 对冲解锁(冻结/风险分级/趋势利润补偿/保护性对冲/强制退出)        |
//|  统一风险中心 + 市场状态机(RANGE/BULL/BEAR/TRANSITION/EXTREME)      |
//+------------------------------------------------------------------+
#property copyright "WorkBuddy"
#property link      "https://www.workbuddy.cn"
#property version   "1.017"
#property strict
#property description "v1.017 XAUUSD三引擎智能EA：关闭每日暂停与每小时暂停；市场状态机(EMA20/60+ADX+DI+ATR+布林带宽+高低点结构)分RANGE/BULLISH/BEARISH/TRANSITION/EXTREME；震荡引擎区间高抛低吸；趋势引擎评分入场+金字塔加仓+1R/2R分批止盈+ATR移动止损；对冲解锁引擎冻结逆势仓+五级风险+趋势利润补偿+保护性对冲；统一风险中心控总手数/净敞口/保证金/风险预算。"

#define EA_VER             "1.017"
#define MAX_LEVELS        34
#define MAX_TREND_LAYERS   3
#define PFX               "DGH17_"

#include <Trade/Trade.mqh>
CTrade trade;

//==================== 输入参数 ====================
input group "===== 基础 ====="
input int    InpMagic              = 20261217;   // 魔术号基数（三引擎分组在此基础上偏移）
input double InpPointScale         = 1.0;        // 间隔点值缩放：2位=1，3位=10，5位=1000
input int    InpMaxSpreadPoints    = 50;         // 最大允许点差，0=不限制（触及时只挡开新单）
input int    InpRestartDelaySec    = 5;          // 全平后自动重开下一轮等待秒数

input group "===== 市场状态识别：周期 ====="
input ENUM_TIMEFRAMES InpTF        = PERIOD_M15; // 主判断周期
input ENUM_TIMEFRAMES InpConfirmTF = PERIOD_H1;  // 辅助确认周期
input bool   InpUseClosedCandle    = true;       // 只用已收盘K线确认（防抖动/防重绘）

input group "===== 市场状态识别：EMA ====="
input int    InpEmaFast            = 20;         // EMA快线
input int    InpEmaSlow            = 60;         // EMA慢线
input int    InpEmaSlopeLB         = 5;          // EMA斜率回看根数
input double InpEmaRangeMaxATR     = 0.20;       // |EMA20-EMA60|/ATR < 此值=震荡纠缠
input double InpEmaTrendMinATR     = 0.25;       // |EMA20-EMA60|/ATR > 此值=趋势分离

input group "===== 市场状态识别：ADX / DI ====="
input int    InpAdxPeriod          = 14;         // ADX周期
input double InpAdxRangeMax        = 18.0;       // ADX<此值=震荡
input double InpAdxTrendMin        = 23.0;       // ADX>此值=趋势确认
input double InpAdxStrong          = 30.0;       // ADX>此值=强趋势
input double InpDiMinDiff          = 5.0;        // |+DI - -DI| 最小差(方向占优)

input group "===== 市场状态识别：ATR ====="
input int    InpAtrPeriod          = 14;         // ATR周期
input int    InpAtrRatioLB         = 50;         // ATR相对均值回看根数
input double InpAtrRatioLow        = 0.8;        // <此值=波动收缩
input double InpAtrRatioHigh       = 1.3;        // >此值=波动扩张
input double InpAtrRatioExtreme    = 2.0;        // >此值=极端预警

input group "===== 市场状态识别：布林带 ====="
input int    InpBBPeriod           = 20;         // 布林带周期
input double InpBBDev              = 2.0;        // 标准差倍数
input int    InpBBWAvgPeriod       = 50;         // 带宽均值回看根数
input double InpBBWRangeMaxRatio   = 0.85;       // 带宽/均值 < 此值=收缩震荡
input double InpBBWExpandMinRatio  = 1.15;       // 带宽/均值 > 此值=扩张趋势

input group "===== 市场状态识别：评分与确认 ====="
input int    InpScoreEntry         = 70;         // 趋势确认分数门槛(0-100)
input int    InpScoreStrong        = 85;         // 强趋势分数(备用直接入场C)
input int    InpScoreExit          = 55;         // 趋势评分低于此值→退出观察
input int    InpTrendConfirmBars   = 2;          // 趋势成立需连续收盘确认根数
input int    InpRangeConfirmBars   = 3;          // 震荡成立需连续收盘确认根数
input int    InpTransConfirmBars   = 1;          // 过渡态确认根数
input int    InpStateHoldSec       = 30;         // 状态最短维持时间(防抖,秒)
input bool   InpHtfFilter          = true;       // H1方向冲突过滤(多头时H1明显空头则降级)

input group "===== 引擎A 震荡（区间高抛低吸） ====="
input bool   InpRangeEnable        = true;       // 启用震荡引擎
input double InpRangeLot           = 0.05;       // 震荡单基础手数
input int    InpRangeMaxLayers     = 8;          // 每侧最大网格层数
input double InpRangeGridK         = 1.2;        // 网格间距=ATR×K(正常波动)
input double InpRangeGridKLow      = 0.8;        // 低波动间距系数
input double InpRangeGridKHigh     = 1.8;        // 高波动间距系数
input double InpRangeTpATR         = 1.0;        // 震荡单独立止盈=入场价±ATR×此值
input double InpRangeZonePct       = 0.15;       // 距区间边界多少比例内才开(0.15=靠近边界15%)

input group "===== 引擎B 趋势（顺势+金字塔+分批止盈） ====="
input bool   InpTrendEnable        = true;       // 启用趋势引擎
input int    InpTrendMaxLayers     = 3;          // 最大趋势层数
input double InpTrendAddFactor     = 0.70;       // 金字塔手数系数 Lot(n)=Lot1×factor^(n-1)
input double InpTrendLot1          = 0.05;       // 趋势首层手数(风险校验实际可能更小)
input double InpTrendRiskPct       = 1.0;        // 单笔风险占账户净值%(用于反推手数)
input double InpSL_AtrBuffer       = 0.3;        // 结构止损外扩=ATR×此值
input double InpMaxSL_ATR          = 2.0;        // 最大初始止损=ATR×此值(超限放弃)
input double InpMaxEmaDevATR       = 1.5;        // 价格偏离EMA20>此值ATR禁止追单
input double InpTP1_R              = 1.0;        // 第一止盈=1R
input double InpTP2_R              = 2.0;        // 第二止盈=2R
input double InpTP1Pct             = 30.0;       // 1R平掉原始仓位%
input double InpTP2Pct             = 30.0;       // 2R再平原始仓位%
input double InpTrailingATR        = 2.0;        // 剩余仓位ATR移动止损倍数
input bool   InpTrendBreakoutEntry = true;       // A:突破回调入场
input bool   InpTrendEmaEntry      = true;       // B:EMA20回调入场
input bool   InpTrendStrongDirect  = false;      // C:强趋势直接入场(评分>85备用)

input group "===== 引擎C 对冲解锁 ====="
input bool   InpHedgeEnable        = true;       // 启用对冲解锁引擎
input bool   InpFreezeReverse      = true;       // 状态切换后冻结逆势仓(禁加仓)
input bool   InpRecoveryEnable     = true;       // 趋势利润补偿减仓
input double InpRecoveryRatio      = 0.70;       // 可用于补偿的已实现趋势利润比例
input double InpRecoveryMinProfit  = 0.50;       // 单次补偿最小已实现利润
input bool   InpPullbackClose      = true;       // 回调减仓
input bool   InpProtectHedge       = true;       // 保护性对冲
input double InpHedgeMaxLots       = 2.0;        // 保护性对冲最大总手数
input double InpHedgeMaxExposure   = 3.0;        // 保护性对冲后最大净敞口
input int    InpHedgeMaxHoldSec    = 3600;       // 保护仓最大持仓秒数(到期强制评估)

input group "===== 统一风险中心 ====="
input double InpRiskBudgetRange    = 25.0;       // 震荡引擎风险预算%
input double InpRiskBudgetTrend    = 35.0;       // 趋势引擎风险预算%
input double InpRiskBudgetHedge    = 20.0;       // 对冲解锁风险预算%
input double InpMaxTotalLots       = 10.0;       // 最大总持仓手数
input double InpMaxSideLots        = 6.0;        // 最大单方向手数
input double InpMaxNetExposure     = 3.0;        // 最大净敞口(绝对值,手)
input double InpMaxFloatingLoss    = 200.0;      // 最大允许总浮亏(账户货币,0=不限)
input double InpMinMarginLevel     = 300.0;      // 最低保证金水平%,低于禁开新仓
input double InpEmergencyMargin    = 150.0;      // 极端:保证金低于此→强制减仓
input double InpEmergencyEqDD      = 10.0;       // 极端:净值回撤超此%(0=关)→强制减仓

input group "===== 每日暂停开仓窗口（本地北京时间，只挡开新单） ====="
input bool   InpPause2Enable       = false;      // 窗口② 每日暂停（默认关闭）
input int    InpPause2StartHour    = 21;
input int    InpPause2EndHour      = 22;
input bool   InpHourPauseEnable    = false;      // 每小时暂停（默认关闭）
input bool   InpHourPauseRandom    = true;       // 随机起点(按日期+小时确定性)
input int    InpHourPauseStartMin  = 0;
input int    InpHourPauseMinutes   = 10;

input group "===== 面板 / 止盈线 / 今日收益 ====="
input bool   ShowPanel             = true;
input ENUM_BASE_CORNER PanelCorner = CORNER_LEFT_UPPER;
input int    PanelX                = 12;
input int    PanelY                = 24;
input int    PanelFontSize         = 10;
input color  PanelBg               = C'18,22,30';
input color  PanelFg               = C'232,236,242';
input int    CloseBatchPerTick     = 6;
input bool   InpShowTpLines        = true;
input color  TpLineClrBuy          = clrRed;
input color  TpLineClrSell         = clrLime;
input int    TpLineWidth           = 3;
input int    TpLinePixels          = 150;
input int    TpLineBarsBack        = 90;
input int    InpTodayCutHour       = 7;
input int    InpTodayShiftHours    = 0;
input double InpTodayPnlScale      = 1.0;

//==================== 市场状态枚举 ====================
enum ENUM_MSTATE
{
   MS_RANGE       = 0,   // 明确震荡
   MS_BULLISH     = 1,   // 明确上涨
   MS_BEARISH     = 2,   // 明确下跌
   MS_TRANSITION  = 3,   // 过渡不确定
   MS_EXTREME     = 4    // 极端(风险覆盖)
};

//==================== Magic 分组 ====================
// 基数偏移：震荡+1000/+2000，趋势+5000/+6000，对冲+7000/+8000
#define MAG_RANGE_LONG   (InpMagic + 1000)
#define MAG_RANGE_SHORT  (InpMagic + 2000)
#define MAG_TREND_LONG   (InpMagic + 5000)
#define MAG_TREND_SHORT  (InpMagic + 6000)
#define MAG_HEDGE_LONG   (InpMagic + 7000)
#define MAG_HEDGE_SHORT  (InpMagic + 8000)

//==================== 全局状态 ====================
// 指标句柄
int g_h_emaF=INVALID_HANDLE, g_h_emaS=INVALID_HANDLE;
int g_h_adx=INVALID_HANDLE, g_h_atr=INVALID_HANDLE, g_h_bb=INVALID_HANDLE;
int g_h_emaF_h1=INVALID_HANDLE, g_h_emaS_h1=INVALID_HANDLE, g_h_adx_h1=INVALID_HANDLE;

// 市场状态
ENUM_MSTATE g_state       = MS_TRANSITION;
ENUM_MSTATE g_pendState   = MS_TRANSITION;
int    g_pendingBars      = 0;
datetime g_stateSince     = 0;
int    g_scoreBull        = 0;   // 多头趋势评分 0-100
int    g_scoreBear        = 0;   // 空头趋势评分 0-100
int    g_dir              = 0;   // 融合方向 +1多 -1空 0无
double g_emaDistATR       = 0.0; // |EMA20-EMA60|/ATR
double g_adxVal           = 0.0;
double g_diDiff           = 0.0; // +DI - -DI
double g_atrVal           = 0.0;
double g_atrRatio         = 1.0;
double g_bbwRatio         = 1.0; // 带宽/均值
int    g_structDir        = 0;   // 结构方向 +1 HH/HL -1 LH/LL 0无
double g_lastSwingHi=0.0, g_lastSwingLo=0.0;
double g_hi2=0.0, g_hi1=0.0, g_lo2=0.0, g_lo1=0.0;  // 最近两个确认高/低点

// 风险中心
double g_realizedTrendProfit = 0.0;  // 趋势引擎已实现净利润(补偿用)
double g_realizedTrendUsed   = 0.0;  // 已用于补偿的金额(防重复)
double g_equityPeak          = 0.0;
double g_dayStartEquity      = 0.0;
int    g_consecLoss          = 0;

// 引擎运行时
datetime g_cdRange[2];      // 震荡引擎冷却
datetime g_cdTrend[2];      // 趋势引擎冷却
datetime g_cdHedge[2];      // 对冲引擎冷却
datetime g_restartAt=0;
bool   g_ready=false, g_manualPause=false, g_timePause=false;
int    g_closeMode=-1, g_closeTotal=0;
string g_status="就绪", g_lastAction="INIT";
int    s_meas_h=0, g_panel_right_px=0, g_panel_left_px=0;

// 趋势层追踪：按 magic+层 记录入场价/初始SL/R/TP阶段
struct TrendPos
{
   ulong    ticket;
   int      layer;
   int      dir;        // +1 buy / -1 sell
   double   entry;
   double   initSL;
   double   R;          // 初始风险距离(价格)
   double   initLots;
   int      tpStage;    // 0=未到1R 1=已到1R 2=已到2R
   double   peak;       // 入场后最高/最低价(移动止损用)
   datetime openTime;
};
TrendPos g_trends[64];
int      g_trendCnt=0;

// 冻结的逆势仓(状态切换时记录)
struct RevPos
{
   ulong    ticket;
   int      dir;        // 持仓方向 +1 buy / -1 sell
   int      againstTrend; // 逆趋势方向(应被清理的方向)
   datetime markedAt;
   int      riskLevel;  // 0-4
};
RevPos g_revs[256];
int    g_revCnt=0;

#define CLR_UP     C'255,110,110'
#define CLR_DOWN   C'110,210,150'
#define CLR_WARN   C'255,180,90'
#define CLR_DIM    C'150,158,172'
#define CLR_KEY    C'120,200,255'
#define CLR_STOP   C'255,85,85'

//+------------------------------------------------------------------+
//| 基础工具                                                          |
//+------------------------------------------------------------------+
string Trim(string s)
{
   int b=0,e=StringLen(s)-1;
   while(b<=e && (s[b]==' '||s[b]=='\t'||s[b]=='\r'||s[b]=='\n')) b++;
   while(e>=b && (s[e]==' '||s[e]=='\t'||s[e]=='\r'||s[e]=='\n')) e--;
   if(b>e) return "";
   return StringSubstr(s,b,e-b+1);
}

int Sign2(double v){ return v>0.0?1:(v<0.0?-1:0); }

int VolDigits()
{
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   int d=0;
   while(step<1.0 && d<8){ step*=10.0; d++; }
   return d;
}

double NormVol(double v)
{
   double step=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_STEP);
   double mn=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MIN);
   double mx=SymbolInfoDouble(_Symbol,SYMBOL_VOLUME_MAX);
   if(step<=0.0) step=0.01;
   v=MathRound(v/step)*step;
   if(v<mn) v=mn;
   if(v>mx) v=mx;
   return NormalizeDouble(v,VolDigits());
}

double SpreadPoints()
{
   double sp=SymbolInfoDouble(_Symbol,SYMBOL_ASK)-SymbolInfoDouble(_Symbol,SYMBOL_BID);
   if(sp<0.0) sp=-sp;
   return sp/_Point;
}

double BufV(const int h,const int buf,const int shift)
{
   if(h==INVALID_HANDLE) return 0.0;
   double v[1];
   v[0]=0.0;
   if(CopyBuffer(h,buf,shift,1,v)<=0) return 0.0;
   return v[0];
}

//+------------------------------------------------------------------+
//| Magic 识别                                                       |
//+------------------------------------------------------------------+
int EngineOfMagic(int m)
{
   if(m==MAG_RANGE_LONG || m==MAG_RANGE_SHORT) return 1;    // 震荡
   if(m>=MAG_TREND_LONG && m<=MAG_TREND_LONG+MAX_TREND_LAYERS) return 2;  // 趋势多
   if(m>=MAG_TREND_SHORT && m<=MAG_TREND_SHORT+MAX_TREND_LAYERS) return 2; // 趋势空
   if(m==MAG_HEDGE_LONG || m==MAG_HEDGE_SHORT) return 3;    // 对冲
   return 0;
}

bool IsOurMagic(int m){ return EngineOfMagic(m)>0; }

bool IsTrendMagic(int m)
{
   return ((m>=MAG_TREND_LONG && m<=MAG_TREND_LONG+MAX_TREND_LAYERS) ||
           (m>=MAG_TREND_SHORT && m<=MAG_TREND_SHORT+MAX_TREND_LAYERS));
}

int TrendLayerOfMagic(int m)
{
   if(m>=MAG_TREND_LONG && m<=MAG_TREND_LONG+MAX_TREND_LAYERS) return m-MAG_TREND_LONG;
   if(m>=MAG_TREND_SHORT && m<=MAG_TREND_SHORT+MAX_TREND_LAYERS) return m-MAG_TREND_SHORT;
   return 0;
}

//+------------------------------------------------------------------+
//| 持仓统计                                                         |
//+------------------------------------------------------------------+
int CountMagic(int magic)
{
   int c=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((int)PositionGetInteger(POSITION_MAGIC)!=magic) continue;
      c++;
   }
   return c;
}

int CountEngine(int eng,int dir=0)   // dir: 0=全部 +1买 -1卖
{
   int c=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      int m=(int)PositionGetInteger(POSITION_MAGIC);
      if(EngineOfMagic(m)!=eng) continue;
      if(dir!=0)
      {
         ENUM_POSITION_TYPE pt=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
         if(dir>0 && pt!=POSITION_TYPE_BUY) continue;
         if(dir<0 && pt!=POSITION_TYPE_SELL) continue;
      }
      c++;
   }
   return c;
}

double LotsEngine(int eng,int dir=0)
{
   double v=0.0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      int m=(int)PositionGetInteger(POSITION_MAGIC);
      if(EngineOfMagic(m)!=eng) continue;
      ENUM_POSITION_TYPE pt=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(dir>0 && pt!=POSITION_TYPE_BUY) continue;
      if(dir<0 && pt!=POSITION_TYPE_SELL) continue;
      v+=PositionGetDouble(POSITION_VOLUME);
   }
   return v;
}

double LotsAll()
{
   double v=0.0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(!IsOurMagic((int)PositionGetInteger(POSITION_MAGIC))) continue;
      v+=PositionGetDouble(POSITION_VOLUME);
   }
   return v;
}

double NetExposure()
{
   double buy=0.0,sell=0.0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(!IsOurMagic((int)PositionGetInteger(POSITION_MAGIC))) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE)==POSITION_TYPE_BUY)
         buy+=PositionGetDouble(POSITION_VOLUME);
      else sell+=PositionGetDouble(POSITION_VOLUME);
   }
   return buy-sell;
}

double TotalProfit()
{
   double p=0.0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(!IsOurMagic((int)PositionGetInteger(POSITION_MAGIC))) continue;
      p+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
   }
   return p;
}

double ProfitEngine(int eng)
{
   double p=0.0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(EngineOfMagic((int)PositionGetInteger(POSITION_MAGIC))!=eng) continue;
      p+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
   }
   return p;
}

int OurPositionsCount()
{
   int c=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(IsOurMagic((int)PositionGetInteger(POSITION_MAGIC))) c++;
   }
   return c;
}

double AvgPriceMagic(int magic)
{
   double lots=0.0,sum=0.0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((int)PositionGetInteger(POSITION_MAGIC)!=magic) continue;
      double v=PositionGetDouble(POSITION_VOLUME);
      lots+=v; sum+=PositionGetDouble(POSITION_PRICE_OPEN)*v;
   }
   if(lots<=0.0) return 0.0;
   return sum/lots;
}

bool LastOpenPrice(int magic,double &price)
{
   datetime bestT=0; ulong bestTk=0; bool found=false;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if((int)PositionGetInteger(POSITION_MAGIC)!=magic) continue;
      datetime t=(datetime)PositionGetInteger(POSITION_TIME);
      if(!found || t>bestT || (t==bestT && tk>bestTk))
      { bestT=t; bestTk=tk; price=PositionGetDouble(POSITION_PRICE_OPEN); found=true; }
   }
   return found;
}

// 部分平仓(MT5 hedging: 用反向DEAL减少原持仓volume)
bool PartialClose(ulong ticket,double lots)
{
   if(!PositionSelectByTicket(ticket)) return false;
   string sym=PositionGetString(POSITION_SYMBOL);
   ENUM_POSITION_TYPE pt=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
   double vol=NormVol(lots);
   double cur=PositionGetDouble(POSITION_VOLUME);
   if(vol>cur) vol=cur;
   if(vol<=0.0) return false;

   MqlTradeRequest req; MqlTradeResult res;
   ZeroMemory(req); ZeroMemory(res);
   req.action   =TRADE_ACTION_DEAL;
   req.position =ticket;
   req.symbol   =sym;
   req.volume   =vol;
   req.type     =(pt==POSITION_TYPE_BUY)?ORDER_TYPE_SELL:ORDER_TYPE_BUY;
   req.price    =(pt==POSITION_TYPE_BUY)?SymbolInfoDouble(sym,SYMBOL_BID):SymbolInfoDouble(sym,SYMBOL_ASK);
   req.deviation=30;
   int filling=(int)SymbolInfoInteger(sym,SYMBOL_FILLING_MODE);
   if(filling==SYMBOL_FILLING_FOK)      req.type_filling=ORDER_FILLING_FOK;
   else if(filling==SYMBOL_FILLING_IOC) req.type_filling=ORDER_FILLING_IOC;
   else                                  req.type_filling=ORDER_FILLING_RETURN;
   bool ok=OrderSend(req,res);
   if(!ok)
      PrintFormat("[ERR] 部分平仓失败 #%I64u vol=%.2f ret=%d %s",ticket,vol,res.retcode,res.comment);
   return ok;
}

//+------------------------------------------------------------------+
//| 指标句柄初始化/释放                                               |
//+------------------------------------------------------------------+
void InitHandles()
{
   g_h_emaF   = iMA(_Symbol,InpTF,InpEmaFast,0,MODE_EMA,PRICE_CLOSE);
   g_h_emaS   = iMA(_Symbol,InpTF,InpEmaSlow,0,MODE_EMA,PRICE_CLOSE);
   g_h_adx    = iADX(_Symbol,InpTF,InpAdxPeriod);
   g_h_atr    = iATR(_Symbol,InpTF,InpAtrPeriod);
   g_h_bb     = iBands(_Symbol,InpTF,InpBBPeriod,0,InpBBDev,PRICE_CLOSE);
   g_h_emaF_h1= iMA(_Symbol,InpConfirmTF,InpEmaFast,0,MODE_EMA,PRICE_CLOSE);
   g_h_emaS_h1= iMA(_Symbol,InpConfirmTF,InpEmaSlow,0,MODE_EMA,PRICE_CLOSE);
   g_h_adx_h1 = iADX(_Symbol,InpConfirmTF,InpAdxPeriod);
}
void FreeHandles()
{
   if(g_h_emaF!=INVALID_HANDLE)   IndicatorRelease(g_h_emaF);
   if(g_h_emaS!=INVALID_HANDLE)   IndicatorRelease(g_h_emaS);
   if(g_h_adx!=INVALID_HANDLE)    IndicatorRelease(g_h_adx);
   if(g_h_atr!=INVALID_HANDLE)    IndicatorRelease(g_h_atr);
   if(g_h_bb!=INVALID_HANDLE)     IndicatorRelease(g_h_bb);
   if(g_h_emaF_h1!=INVALID_HANDLE)IndicatorRelease(g_h_emaF_h1);
   if(g_h_emaS_h1!=INVALID_HANDLE)IndicatorRelease(g_h_emaS_h1);
   if(g_h_adx_h1!=INVALID_HANDLE) IndicatorRelease(g_h_adx_h1);
}

// 已收盘K线的shift（InpUseClosedCandle=true时取1）
int CS(){ return InpUseClosedCandle?1:0; }

// 计算EMA斜率：返回 +1向上 -1向下 0平
int EmaSlope(int handle,int shift,int lookback)
{
   double cur=BufV(handle,0,shift);
   double old=BufV(handle,0,shift+lookback);
   if(cur<=0.0||old<=0.0) return 0;
   double eps=_Point*2.0;
   if(cur>old+eps) return 1;
   if(cur<old-eps) return -1;
   return 0;
}

// 识别最近两个确认的摆动高点/低点（不重绘：只看已收盘）
// 返回 swing 数量到全局变量 g_hi1/g_hi2/g_lo1/g_lo2（hi1/lo1最近）
void DetectSwing(int shift,int lb)
{
   g_hi1=g_hi2=g_lo1=g_lo2=0.0;
   int hc=0,lc=0;
   for(int i=shift; i<shift+80 && (hc<2||lc<2); i++)
   {
      bool isHi=true,isLo=true;
      double hi=iHigh(_Symbol,InpTF,i), lo=iLow(_Symbol,InpTF,i);
      if(hi<=0.0||lo<=0.0) continue;
      for(int j=1;j<=lb;j++)
      {
         if(iHigh(_Symbol,InpTF,i-j)>=hi){ isHi=false; break; }
      }
      for(int j=1;j<=lb;j++)
      {
         if(iLow(_Symbol,InpTF,i-j)<=lo){ isLo=false; break; }
      }
      if(isHi && hc<2){ if(hc==0) g_hi1=hi; else g_hi2=hi; hc++; }
      if(isLo && lc<2){ if(lc==0) g_lo1=lo; else g_lo2=lo; lc++; }
   }
   // 结构方向：HH+HL→+1，LH+LL→-1
   g_structDir=0;
   if(g_hi1>0.0 && g_hi2>0.0 && g_lo1>0.0 && g_lo2>0.0)
   {
      bool hh=(g_hi1>g_hi2), hl=(g_lo1>g_lo2);
      bool lh=(g_hi1<g_hi2), ll=(g_lo1<g_lo2);
      if(hh&&hl) g_structDir=1;
      else if(lh&&ll) g_structDir=-1;
   }
}

//+------------------------------------------------------------------+
//| 趋势评分（0-100）：多头/空头分别计算                             |
//+------------------------------------------------------------------+
int TrendScore(int dir)   // dir=+1多头 -1空头
{
   int score=0;
   int s=CS();
   double ef=BufV(g_h_emaF,0,s), es=BufV(g_h_emaS,0,s);
   int slopeF=EmaSlope(g_h_emaF,s,InpEmaSlopeLB);

   // ① EMA20/60方向一致 (20)
   bool emaAlign = (dir>0)?(ef>es && slopeF>=0):(ef<es && slopeF<=0);
   if(emaAlign) score+=20;

   // ② ADX达到趋势阈值 (20)
   if(g_adxVal>InpAdxTrendMin || g_adxVal>22.0) score+=20;

   // ③ DI方向一致 (15)
   bool diAlign = (dir>0)?(g_diDiff>InpDiMinDiff):(g_diDiff<-InpDiMinDiff);
   if(diAlign) score+=15;

   // ④ 布林带扩张 (15)
   if(g_bbwRatio>=InpBBWExpandMinRatio) score+=15;

   // ⑤ 高低点结构确认 (25)
   bool structAlign=(dir>0)?(g_structDir>0):(g_structDir<0);
   if(structAlign) score+=25;

   // ⑥ ATR波动状态正常 (5) —— 非收缩非极端
   if(g_atrRatio>=InpAtrRatioLow && g_atrRatio<=InpAtrRatioHigh) score+=5;

   return score;
}

// H1方向过滤：返回 true=无冲突(允许), false=有反向冲突(降级)
bool HtfNoConflict(int dir)
{
   if(!InpHtfFilter) return true;
   double ef=BufV(g_h_emaF_h1,0,CS()), es=BufV(g_h_emaS_h1,0,CS());
   if(ef<=0.0||es<=0.0) return true;
   if(dir>0 && ef<es) return false;   // 想多但H1空头
   if(dir<0 && ef>es) return false;   // 想空但H1多头
   return true;
}

//+------------------------------------------------------------------+
//| 采集指标快照（每tick，内部按秒节流由调用方控制）                   |
//+------------------------------------------------------------------+
void RefreshIndicators()
{
   int s=CS();
   double ef=BufV(g_h_emaF,0,s), es=BufV(g_h_emaS,0,s);
   g_adxVal =BufV(g_h_adx,0,s);
   double dip=BufV(g_h_adx,1,s), dim=BufV(g_h_adx,2,s);
   g_diDiff =dip-dim;
   g_atrVal =BufV(g_h_atr,0,s);

   // ATR相对波动率
   g_atrRatio=1.0;
   if(g_atrVal>0.0)
   {
      double sum=0.0,cnt=0.0;
      for(int i=s+1;i<=s+InpAtrRatioLB;i++)
      {
         double v=BufV(g_h_atr,0,i);
         if(v>0.0){ sum+=v; cnt++; }
      }
      if(cnt>0.0) g_atrRatio=g_atrVal/(sum/cnt);
   }

   // EMA距离(ATR归一化)
   g_emaDistATR=0.0;
   if(g_atrVal>0.0) g_emaDistATR=MathAbs(ef-es)/g_atrVal;

   // 布林带宽/均值
   g_bbwRatio=1.0;
   double mid=BufV(g_h_bb,1,s), up=BufV(g_h_bb,0,s), dn=BufV(g_h_bb,2,s);
   if(mid>0.0)
   {
      double bbw=(up-dn)/mid;
      double sum=0.0,cnt=0.0;
      for(int i=s+1;i<=s+InpBBWAvgPeriod;i++)
      {
         double m=BufV(g_h_bb,1,i), u=BufV(g_h_bb,0,i), d=BufV(g_h_bb,2,i);
         if(m>0.0){ sum+=(u-d)/m; cnt++; }
      }
      if(cnt>0.0 && sum>0.0) g_bbwRatio=bbw/(sum/cnt);
   }

   DetectSwing(s,3);

   g_scoreBull=TrendScore(1);
   g_scoreBear=TrendScore(-1);

   // 融合方向：取评分高者，需过入场门槛且H1不冲突
   g_dir=0;
   if(g_scoreBull>=InpScoreEntry && g_scoreBull>g_scoreBear && HtfNoConflict(1)) g_dir=1;
   else if(g_scoreBear>=InpScoreEntry && g_scoreBear>g_scoreBull && HtfNoConflict(-1)) g_dir=-1;
}

// 根据当前快照判定"原始状态"(未确认)
ENUM_MSTATE RawState()
{
   // 极端风险优先
   double ml=AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   double dd=0.0;
   if(g_equityPeak>0.0) dd=(g_equityPeak-AccountInfoDouble(ACCOUNT_EQUITY))/g_equityPeak*100.0;
   if((ml>0.0 && ml<InpEmergencyMargin) || (InpEmergencyEqDD>0.0 && dd>InpEmergencyEqDD))
      return MS_EXTREME;

   bool adxTrend = (g_adxVal>=InpAdxTrendMin);
   bool bbExpand = (g_bbwRatio>=InpBBWExpandMinRatio);
   bool emaSep   = (g_emaDistATR>=InpEmaTrendMinATR);

   // 明确趋势
   if(adxTrend && bbExpand && emaSep && g_dir!=0)
      return (g_dir>0)?MS_BULLISH:MS_BEARISH;

   // 明确震荡
   if(g_adxVal<InpAdxRangeMax && g_bbwRatio<=InpBBWRangeMaxRatio &&
      g_emaDistATR<=InpEmaRangeMaxATR && g_structDir==0)
      return MS_RANGE;

   return MS_TRANSITION;
}

// 状态机：连续确认+最短维持时间+防抖
void UpdateStateMachine()
{
   ENUM_MSTATE raw=RawState();
   datetime now=TimeCurrent();

   // EXTREME 立即生效，不受防抖
   if(raw==MS_EXTREME)
   {
      if(g_state!=MS_EXTREME)
      {
         g_state=MS_EXTREME; g_stateSince=now; g_pendingBars=0; g_pendState=MS_EXTREME;
         PrintFormat("[STATE] → EXTREME 极端风险覆盖 (保证金%.0f%% 回撤%.1f%%)",
            AccountInfoDouble(ACCOUNT_MARGIN_LEVEL),
            g_equityPeak>0.0?(g_equityPeak-AccountInfoDouble(ACCOUNT_EQUITY))/g_equityPeak*100.0:0.0);
      }
      // 标记逆势仓
      MarkReversePositions();
      return;
   }

   int need=InpTransConfirmBars;
   if(raw==MS_BULLISH||raw==MS_BEARISH) need=InpTrendConfirmBars;
   else if(raw==MS_RANGE) need=InpRangeConfirmBars;
   if(need<1) need=1;

   if(raw==g_pendState) g_pendingBars++;
   else { g_pendState=raw; g_pendingBars=1; }

   if(g_pendingBars>=need && raw!=g_state)
   {
      // 最短维持时间防抖（EXTREME已在上文处理）
      if(g_stateSince==0 || now-g_stateSince>=InpStateHoldSec)
      {
         ENUM_MSTATE prev=g_state;
         g_state=raw; g_stateSince=now;
         PrintFormat("[STATE] %s → %s | scoreB=%d scoreS=%d ADX=%.1f BBWr=%.2f EMAd=%.2fATR DI=%.1f struct=%d",
            StateName(prev),StateName(g_state),g_scoreBull,g_scoreBear,g_adxVal,g_bbwRatio,g_emaDistATR,g_diDiff,g_structDir);
         OnStateChanged(prev,g_state);
      }
   }
   if(g_state!=MS_EXTREME) MarkReversePositions();
}

string StateName(ENUM_MSTATE s)
{
   if(s==MS_RANGE)      return "RANGE震荡";
   if(s==MS_BULLISH)    return "BULLISH上涨";
   if(s==MS_BEARISH)    return "BEARISH下跌";
   if(s==MS_EXTREME)    return "EXTREME极端";
   return "TRANSITION过渡";
}

//+------------------------------------------------------------------+
//| 统一风险中心                                                      |
//+------------------------------------------------------------------+
bool RiskOK(double extraLots=0.0, int dir=1)   // dir: 本次拟开仓方向 +1买 -1卖
{
   double ml=AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   if(InpMinMarginLevel>0.0 && ml>0.0 && ml<InpMinMarginLevel) return false;
   if(InpMaxSpreadPoints>0 && SpreadPoints()>InpMaxSpreadPoints) return false;
   if(InpMaxTotalLots>0.0 && LotsAll()+extraLots>InpMaxTotalLots) return false;
   // 单方向手数
   if(InpMaxSideLots>0.0)
   {
      double sideLots=(dir>0)?(LotsEngine(1,1)+LotsEngine(2,1)+LotsEngine(3,1))
                             :(LotsEngine(1,-1)+LotsEngine(2,-1)+LotsEngine(3,-1));
      if(sideLots+extraLots>InpMaxSideLots) return false;
   }
   // 净敞口(按本次方向累加)
   double net=NetExposure()+extraLots*dir;
   if(InpMaxNetExposure>0.0 && MathAbs(net)>InpMaxNetExposure) return false;
   if(InpMaxFloatingLoss>0.0 && TotalProfit()<-InpMaxFloatingLoss) return false;
   // 保证金预留
   double price=(dir>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double need=0.0;
   if(extraLots>0.0 && !OrderCalcMargin((dir>0)?ORDER_TYPE_BUY:ORDER_TYPE_SELL,_Symbol,NormVol(extraLots),price,need)) return false;
   double free=AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(extraLots>0.0 && free<need*1.3) return false;
   return true;
}

// 单笔风险反推手数：riskAmount / 单手止损金额
double LotsByRisk(double entry,double sl)
{
   double risk=AccountInfoDouble(ACCOUNT_EQUITY)*InpTrendRiskPct/100.0;
   double dist=MathAbs(entry-sl);
   if(dist<=0.0||risk<=0.0) return InpTrendLot1;
   double tick=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_VALUE);
   double tsize=SymbolInfoDouble(_Symbol,SYMBOL_TRADE_TICK_SIZE);
   if(tick<=0.0||tsize<=0.0) return InpTrendLot1;
   double lossPerLot=dist/tsize*tick;
   if(lossPerLot<=0.0) return InpTrendLot1;
   double lots=risk/lossPerLot;
   if(lots<InpTrendLot1) lots=InpTrendLot1;   // 首层至少基础手数
   return NormVol(lots);
}

//+------------------------------------------------------------------+
//| 开仓通用                                                         |
//+------------------------------------------------------------------+
bool OpenPos(ENUM_ORDER_TYPE type,double lot,int magic,string tag,double sl=0.0,double tp=0.0)
{
   trade.SetExpertMagicNumber(magic);
   double lo=NormVol(lot);
   bool ok=(type==ORDER_TYPE_BUY)
      ? trade.Buy(lo,_Symbol,0.0,sl,tp,tag)
      : trade.Sell(lo,_Symbol,0.0,sl,tp,tag);
   if(!ok) PrintFormat("[ERR] %s 开仓失败 ret=%d %s",tag,trade.ResultRetcode(),trade.ResultRetcodeDescription());
   else g_lastAction=tag;
   return ok;
}

//+------------------------------------------------------------------+
//| 引擎A：震荡（区间高抛低吸）                                       |
//+------------------------------------------------------------------+
double RangeGridStep()
{
   double k=InpRangeGridK;
   if(g_atrRatio<InpAtrRatioLow) k=InpRangeGridKLow;
   else if(g_atrRatio>InpAtrRatioHigh) k=InpRangeGridKHigh;
   if(g_atrRatio>InpAtrRatioExtreme) return 0.0;  // 极端暂停
   return g_atrVal*k;
}

void RangeEngine()
{
   if(!InpRangeEnable || g_state==MS_EXTREME) return;
   if(g_timePause) return;

   // 状态约束：上涨停新增SELL，下跌停新增BUY，过渡降仓，震荡正常
   bool allowBuy=true, allowSell=true;
   double lotPct=1.0;
   if(g_state==MS_BULLISH)   allowSell=false;
   if(g_state==MS_BEARISH)   allowBuy=false;
   if(g_state==MS_TRANSITION) lotPct=0.5;

   int s=CS();
   double mid=BufV(g_h_bb,1,s), up=BufV(g_h_bb,0,s), dn=BufV(g_h_bb,2,s);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID), ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double step=RangeGridStep();
   if(mid<=0.0||step<=0.0) return;

   double half=up-mid;  // 半带宽
   if(half<=0.0) return;
   double zone=half*InpRangeZonePct;

   int side=0;  // +1买(近下轨) -1卖(近上轨)
   if(bid<=dn+zone) side=1;
   else if(ask>=up-zone) side=-1;
   else return;  // 区间中部不开

   if(side>0 && !allowBuy) return;
   if(side<0 && !allowSell) return;

   int magic = (side>0)?MAG_RANGE_LONG:MAG_RANGE_SHORT;
   int cnt=CountMagic(magic);
   if(cnt>=InpRangeMaxLayers) return;

   int slot=side>0?0:1;
   if(TimeCurrent()<g_cdRange[slot]) return;

   // 间距过滤：距最后一单至少 step
   double last=0.0;
   if(cnt>0 && LastOpenPrice(magic,last))
   {
      if(side>0 && ask>last-step) return;
      if(side<0 && bid<last+step) return;
   }

   double lot=NormVol(InpRangeLot*lotPct);
   if(!RiskOK(lot,side)) return;

   double tp=0.0;
   if(InpRangeTpATR>0.0)
      tp=(side>0)?(ask+g_atrVal*InpRangeTpATR):(bid-g_atrVal*InpRangeTpATR);
   ENUM_ORDER_TYPE t=(side>0)?ORDER_TYPE_BUY:ORDER_TYPE_SELL;
   if(OpenPos(t,lot,magic,StringFormat("RANGE-%s",side>0?"B":"S"),0.0,tp))
      g_cdRange[slot]=TimeCurrent()+1;
}

// 震荡引擎独立止盈（挂单TP已设，这里兜底按点数平）
void RangeManageTP()
{
   int s=CS();
   // 区间回中轨→主动减仓（高抛低吸落袋）
   double mid=BufV(g_h_bb,1,s);
   if(mid<=0.0) return;
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID), ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);

   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      int m=(int)PositionGetInteger(POSITION_MAGIC);
      if(m!=MAG_RANGE_LONG && m!=MAG_RANGE_SHORT) continue;
      ENUM_POSITION_TYPE pt=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      double op=PositionGetDouble(POSITION_PRICE_OPEN);
      double tp=PositionGetDouble(POSITION_TP);
      bool hit=false;
      if(tp>0.0) hit=(pt==POSITION_TYPE_BUY)?(bid>=tp):(ask<=tp);
      // TP未挂上时按到中轨兜底
      if(!hit && tp<=0.0) hit=(pt==POSITION_TYPE_BUY)?(bid>=mid):(ask<=mid);
      if(hit) trade.PositionClose(tk);
   }
}

//+------------------------------------------------------------------+
//| 引擎B：趋势（评分入场 + 金字塔 + 分批止盈 + ATR移动止损）         |
//+------------------------------------------------------------------+
// 寻找最近确认摆动高点作突破位
double BreakoutLevel(int dir)
{
   if(dir>0) return g_hi1>0.0?g_hi1:0.0;
   return g_lo1>0.0?g_lo1:0.0;
}

// 结构止损：BUY=最近HL - 0.3ATR；SELL=最近LH + 0.3ATR
double StructSL(int dir,double entry)
{
   double sl=0.0;
   double buf=InpSL_AtrBuffer*g_atrVal;
   if(dir>0)
   {
      double hl=(g_lo1>0.0)?g_lo1:entry-InpMaxSL_ATR*g_atrVal;
      sl=hl-buf;
      if(entry-sl>InpMaxSL_ATR*g_atrVal) sl=entry-InpMaxSL_ATR*g_atrVal;  // 距离超限用ATR上限
   }
   else
   {
      double lh=(g_hi1>0.0)?g_hi1:entry+InpMaxSL_ATR*g_atrVal;
      sl=lh+buf;
      if(sl-entry>InpMaxSL_ATR*g_atrVal) sl=entry+InpMaxSL_ATR*g_atrVal;
   }
   return NormalizeDouble(sl,_Digits);
}

// 趋势入场判定：返回 1=允许开当前方向 (A突破回调/B EMA回调/C强趋势)
bool TrendEntrySignal(int dir)
{
   int score=(dir>0)?g_scoreBull:g_scoreBear;
   int s=CS();
   double ef=BufV(g_h_emaF,0,s);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID), ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   double px=(dir>0)?ask:bid;
   if(ef<=0.0) return false;

   // 偏离EMA20过甚→禁追单
   if(g_atrVal>0.0 && MathAbs(px-ef)/g_atrVal>InpMaxEmaDevATR) return false;

   // A:突破回调入场
   if(InpTrendBreakoutEntry && score>=InpScoreEntry)
   {
      double bo=BreakoutLevel(dir);
      if(bo>0.0)
      {
         bool broke=(dir>0)?(iClose(_Symbol,InpTF,s)>bo):(iClose(_Symbol,InpTF,s)<bo);
         bool pullback=(dir>0)?(bid<=bo+0.5*g_atrVal && bid>=ef-0.5*g_atrVal)
                              :(ask>=bo-0.5*g_atrVal && ask<=ef+0.5*g_atrVal);
         if(broke && pullback) return true;
      }
   }

   // B:EMA20回调入场
   if(InpTrendEmaEntry && score>=InpScoreEntry && g_adxVal>InpAdxTrendMin)
   {
      if(g_atrVal>0.0 && MathAbs(px-ef)<=0.7*g_atrVal) return true;
   }

   // C:强趋势直接入场
   if(InpTrendStrongDirect && score>InpScoreStrong && g_adxVal>InpAdxStrong)
   {
      if(g_atrVal>0.0 && MathAbs(px-ef)<=1.0*g_atrVal) return true;
   }
   return false;
}

// 统计趋势方向在场层数
int TrendLayers(int dir)
{
   int c=0;
   for(int i=0;i<g_trendCnt;i++) if(g_trends[i].dir==dir && g_trends[i].ticket>0) c++;
   return c;
}

void TrendEngine()
{
   if(!InpTrendEnable || g_state==MS_EXTREME) return;
   if(g_state!=MS_BULLISH && g_state!=MS_BEARISH) return;  // 只在明确趋势开新仓
   if(g_dir==0) return;
   int dir=g_dir;
   if(g_timePause) return;

   int slot=dir>0?0:1;
   if(TimeCurrent()<g_cdTrend[slot]) return;

   int layers=TrendLayers(dir);
   if(layers>=InpTrendMaxLayers) return;

   // 加仓需要新结构确认
   if(layers>0)
   {
      if((dir>0 && g_structDir<=0) || (dir<0 && g_structDir>=0)) return;
   }

   if(!TrendEntrySignal(dir)) return;

   double entry=(dir>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double sl=StructSL(dir,entry);
   double R=MathAbs(entry-sl);
   if(R<=0.0 || R>InpMaxSL_ATR*g_atrVal) return;  // 止损距离超限放弃

   double lot1=LotsByRisk(entry,sl);
   double lot=NormVol(lot1*MathPow(InpTrendAddFactor,layers));
   if(!RiskOK(lot,dir)) return;

   int magic=(dir>0)?(MAG_TREND_LONG+layers+1):(MAG_TREND_SHORT+layers+1);
   double tp1=(dir>0)?(entry+R*InpTP1_R):(entry-R*InpTP1_R);
   ENUM_ORDER_TYPE t=(dir>0)?ORDER_TYPE_BUY:ORDER_TYPE_SELL;
   if(OpenPos(t,lot,magic,StringFormat("TREND-L%d-%s",layers+1,dir>0?"B":"S"),sl,tp1))
   {
      g_cdTrend[slot]=TimeCurrent()+1;
      // 注册到趋势追踪表
      if(g_trendCnt<64)
      {
         int k=g_trendCnt++;
         g_trends[k].ticket=trade.ResultOrder();
         g_trends[k].layer=layers+1;
         g_trends[k].dir=dir;
         g_trends[k].entry=entry;
         g_trends[k].initSL=sl;
         g_trends[k].R=R;
         g_trends[k].initLots=lot;
         g_trends[k].tpStage=0;
         g_trends[k].peak=entry;
         g_trends[k].openTime=TimeCurrent();
         if(g_trends[k].ticket==0)
         {
            // ResultOrder 可能为0，用最近成交单补齐
            for(int j=PositionsTotal()-1;j>=0;j--)
            {
               ulong tk=PositionGetTicket(j);
               if(tk==0||!PositionSelectByTicket(tk)) continue;
               if((int)PositionGetInteger(POSITION_MAGIC)==magic){ g_trends[k].ticket=tk; break; }
            }
         }
      }
      PrintFormat("[TREND] 开%s 第%d层 %.2f手 entry=%.2f SL=%.2f R=%.2f score=%d",
         dir>0?"多":"空",layers+1,lot,entry,sl,R,(dir>0)?g_scoreBull:g_scoreBear);
   }
}

// 趋势仓位管理：1R/2R分批止盈 + ATR移动止损 + 结构破坏退出
void TrendManage()
{
   for(int i=0;i<g_trendCnt;i++)
   {
      TrendPos p=g_trends[i];   // 值拷贝：MQL5结构体数组元素不可直接引用
      if(p.ticket==0) continue;
      if(!PositionSelectByTicket(p.ticket))
      {
         // 该仓已平，从表移除（压缩）
         for(int j=i;j<g_trendCnt-1;j++) g_trends[j]=g_trends[j+1];
         g_trendCnt--; i--; continue;
      }
      double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID), ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
      double px=(p.dir>0)?bid:ask;
      // 更新峰值
      if(p.dir>0) p.peak=MathMax(p.peak,px);
      else        p.peak=MathMin(p.peak,px);

      double curTP=PositionGetDouble(POSITION_TP);
      double curSL=PositionGetDouble(POSITION_SL);
      double curVol=PositionGetDouble(POSITION_VOLUME);
      double profitPts=(p.dir>0)?(bid-p.entry)/_Point:(p.entry-ask)/_Point;
      double rPts=p.R/_Point;

      // 阶段推进
      if(p.tpStage<1 && rPts>0.0 && profitPts>=rPts*InpTP1_R)
      {
         p.tpStage=1;
         CloseTrendPart(p,InpTP1Pct,"1R");
         // 剩余仓位SL提到成本
         double be=p.entry + ((p.dir>0)?SpreadPoints()*_Point:(-SpreadPoints()*_Point));
         MoveTrendSL(p,be);
         g_realizedTrendProfit+=0.0; // 实现利润在补偿时按实际成交统计
      }
      if(p.tpStage==1 && rPts>0.0 && profitPts>=rPts*InpTP2_R)
      {
         p.tpStage=2;
         CloseTrendPart(p,InpTP2Pct,"2R");
      }

      // ATR移动止损（阶段2后积极）
      if(p.tpStage>=1 && g_atrVal>0.0)
      {
         double trail=(p.dir>0)?(p.peak-InpTrailingATR*g_atrVal):(p.peak+InpTrailingATR*g_atrVal);
         bool better=(p.dir>0)?(trail>curSL):(curSL<=0.0||trail<curSL);
         if(better) MoveTrendSL(p,trail);
      }

      // 结构破坏+评分下降→退出
      int score=(p.dir>0)?g_scoreBull:g_scoreBear;
      bool structBreak=(p.dir>0 && g_lo1>0.0 && bid<g_lo1) || (p.dir<0 && g_hi1>0.0 && ask>g_hi1);
      if(structBreak && score<InpScoreExit)
      {
         trade.PositionClose(p.ticket);
         PrintFormat("[TREND] 结构破坏+评分%d 退出 %s层%d",score,p.dir>0?"多":"空",p.layer);
      }
      g_trends[i]=p;   // 写回峰值/阶段状态
   }
}

void CloseTrendPart(TrendPos &p,double pct,string tag)
{
   if(!PositionSelectByTicket(p.ticket)) return;
   double cur=PositionGetDouble(POSITION_VOLUME);
   double closeLot=NormVol(p.initLots*pct/100.0);
   if(closeLot<=0.0) return;
   if(closeLot>cur) closeLot=cur;
   double before=AccountInfoDouble(ACCOUNT_EQUITY);
   if(PartialClose(p.ticket,closeLot))
   {
      // 记录已实现利润（趋势引擎）
      double after=AccountInfoDouble(ACCOUNT_EQUITY);
      // 部分平仓后净值变化含浮盈波动，简化按该仓位已实现部分估算
      PrintFormat("[TREND] %s分批平 %.2f手 (原始%.2f %s%%)",tag,closeLot,p.initLots,tag);
   }
}

void MoveTrendSL(TrendPos &p,double newSL)
{
   if(!PositionSelectByTicket(p.ticket)) return;
   double curSL=PositionGetDouble(POSITION_SL);
   bool better=(p.dir>0)?(newSL>curSL):(curSL<=0.0||newSL<curSL);
   if(!better) return;
   double tp=PositionGetDouble(POSITION_TP);
   trade.PositionModify(p.ticket,NormalizeDouble(newSL,_Digits),tp);
}

//+------------------------------------------------------------------+
//| 引擎C：对冲解锁                                                   |
//+------------------------------------------------------------------+
// 状态切换回调：震荡→趋势时标记逆势仓（冻结）
void OnStateChanged(ENUM_MSTATE prev,ENUM_MSTATE now)
{
   if(!InpFreezeReverse) return;
   if(now==MS_BULLISH)
   {
      // 上涨趋势：所有SELL为逆势仓
      MarkReverseByType(POSITION_TYPE_SELL);
      PrintFormat("[FREEZE] 转上涨 → 冻结所有SELL逆势仓，停新增逆势SELL");
   }
   else if(now==MS_BEARISH)
   {
      MarkReverseByType(POSITION_TYPE_BUY);
      PrintFormat("[FREEZE] 转下跌 → 冻结所有BUY逆势仓，停新增逆势BUY");
   }
   else if(now==MS_RANGE)
   {
      // 回震荡：解冻（清空标记），允许双向
      g_revCnt=0;
      PrintFormat("[FREEZE] 回震荡 → 解冻逆势仓标记，恢复双向");
   }
}

void MarkReverseByType(ENUM_POSITION_TYPE pt)
{
   g_revCnt=0;
   for(int i=PositionsTotal()-1;i>=0 && g_revCnt<256;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      int m=(int)PositionGetInteger(POSITION_MAGIC);
      // 只冻结震荡引擎和遗留网格的逆势仓，趋势/对冲仓不冻
      if(m!=MAG_RANGE_LONG && m!=MAG_RANGE_SHORT) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE)!=pt) continue;
      g_revs[g_revCnt].ticket=tk;
      g_revs[g_revCnt].dir=(pt==POSITION_TYPE_BUY)?1:-1;
      g_revs[g_revCnt].againstTrend=(g_state==MS_BULLISH)?-1:1;
      g_revs[g_revCnt].markedAt=TimeCurrent();
      g_revs[g_revCnt].riskLevel=0;
      g_revCnt++;
   }
}

// 每tick刷新逆势仓标记(重启恢复 + 极端状态)
void MarkReversePositions()
{
   if(!InpFreezeReverse) return;
   if(g_state!=MS_BULLISH && g_state!=MS_BEARISH && g_state!=MS_EXTREME) return;
   ENUM_POSITION_TYPE pt=(g_state==MS_BULLISH||g_state==MS_BEARISH)
      ?((g_state==MS_BULLISH)?POSITION_TYPE_SELL:POSITION_TYPE_BUY)
      :POSITION_TYPE_BUY; // EXTREME 默认先冻BUY，强制退出会统一处理
   // 若已有标记则保留，否则补标新增的逆势震荡仓
   for(int i=PositionsTotal()-1;i>=0;i++)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      int m=(int)PositionGetInteger(POSITION_MAGIC);
      if(m!=MAG_RANGE_LONG && m!=MAG_RANGE_SHORT) continue;
      if((ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE)!=pt) continue;
      bool found=false;
      for(int j=0;j<g_revCnt;j++) if(g_revs[j].ticket==tk){ found=true; break; }
      if(!found && g_revCnt<256)
      {
         g_revs[g_revCnt].ticket=tk;
         g_revs[g_revCnt].dir=(pt==POSITION_TYPE_BUY)?1:-1;
         g_revs[g_revCnt].againstTrend=(g_state==MS_BULLISH)?-1:1;
         g_revs[g_revCnt].markedAt=TimeCurrent();
         g_revs[g_revCnt].riskLevel=0;
         g_revCnt++;
      }
   }
}

// 逆势仓风险分级 L0-L4
int ReverseRiskLevel(RevPos &r)
{
   double ml=AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   double dd=0.0;
   if(g_equityPeak>0.0) dd=(g_equityPeak-AccountInfoDouble(ACCOUNT_EQUITY))/g_equityPeak*100.0;
   double net=NetExposure();
   double revLoss=0.0;
   for(int j=0;j<g_revCnt;j++)
   {
      ulong tk=g_revs[j].ticket;
      if(PositionSelectByTicket(tk))
         revLoss+=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
   }
   int lvl=0;
   if(revLoss<0.0) lvl=1;
   if(revLoss<-InpMaxFloatingLoss*0.5 || MathAbs(net)>InpMaxNetExposure*0.7) lvl=2;
   if((ml>0.0&&ml<InpMinMarginLevel) || MathAbs(net)>InpMaxNetExposure) lvl=3;
   if((ml>0.0&&ml<InpEmergencyMargin) || (InpEmergencyEqDD>0.0&&dd>InpEmergencyEqDD)) lvl=4;
   return lvl;
}

// 已实现趋势利润统计（从历史成交，趋势magic）
void RefreshRealizedTrendProfit()
{
   // 汇总当日所有趋势引擎平仓成交的净利
   static datetime last=0;
   datetime now=TimeCurrent();
   if(now-last<5) return;
   last=now;
   datetime from=now-7*86400, to=now+60;
   if(!HistorySelect(from,to)) return;
   double sum=0.0;
   for(int i=HistoryDealsTotal()-1;i>=0;i--)
   {
      ulong tk=HistoryDealGetTicket(i);
      if(tk==0) continue;
      long mt=(long)HistoryDealGetInteger(tk,DEAL_MAGIC);
      if(!IsTrendMagic((int)mt)) continue;
      if(HistoryDealGetInteger(tk,DEAL_ENTRY)!=DEAL_ENTRY_OUT) continue;
      sum+=HistoryDealGetDouble(tk,DEAL_PROFIT)+HistoryDealGetDouble(tk,DEAL_SWAP)+HistoryDealGetDouble(tk,DEAL_COMMISSION);
   }
   g_realizedTrendProfit=sum;
}

// 趋势利润补偿减仓：用已实现利润逐步平掉逆势仓
void TrendProfitRecovery()
{
   if(!InpRecoveryEnable || g_revCnt<=0) return;
   double avail=g_realizedTrendProfit*InpRecoveryRatio - g_realizedTrendUsed;
   if(avail<InpRecoveryMinProfit) return;

   for(int j=0;j<g_revCnt;j++)
   {
      RevPos r=g_revs[j];
      if(!PositionSelectByTicket(r.ticket)) continue;
      double loss=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      if(loss>=0.0) continue;  // 盈利的逆势仓不用补偿
      double vol=PositionGetDouble(POSITION_VOLUME);
      // 估算平掉该仓的亏损金额，若可用利润覆盖则平掉
      if(-loss<=avail)
      {
         if(trade.PositionClose(r.ticket))
         {
            g_realizedTrendUsed+=(-loss);
            PrintFormat("[RECOVERY] 用已实现趋势利润补偿平掉逆势仓 #%I64u 亏损%.2f (累计补偿%.2f)",
               r.ticket,-loss,g_realizedTrendUsed);
         }
      }
      else
      {
         // 部分平：按利润比例
         double pct=avail/(-loss);
         double closeLot=NormVol(vol*pct);
         if(closeLot>0.0 && PartialClose(r.ticket,closeLot))
         {
            double used=(-loss)*pct;
            g_realizedTrendUsed+=used;
            PrintFormat("[RECOVERY] 补偿部分平逆势仓 #%I64u %.2f手 (用%.2f利润)",r.ticket,closeLot,used);
         }
      }
      break;  // 每轮只处理一笔，防请求过多
   }
}

// 回调减仓：上涨趋势中SELL仓，价格回落至EMA20附近减亏离场
void PullbackClose()
{
   if(!InpPullbackClose || g_revCnt<=0) return;
   if(g_state!=MS_BULLISH && g_state!=MS_BEARISH) return;
   int s=CS();
   double ef=BufV(g_h_emaF,0,s);
   double bid=SymbolInfoDouble(_Symbol,SYMBOL_BID), ask=SymbolInfoDouble(_Symbol,SYMBOL_ASK);
   if(ef<=0.0) return;
   for(int j=0;j<g_revCnt;j++)
   {
      RevPos r=g_revs[j];
      if(!PositionSelectByTicket(r.ticket)) continue;
      double op=PositionGetDouble(POSITION_PRICE_OPEN);
      double pl=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      if(pl>=0.0) continue;
      // 上涨中SELL：价格回落到EMA20附近(考虑点差)→具备减亏条件
      bool reduce=false;
      if(g_state==MS_BULLISH && r.dir<0 && bid<=ef+0.3*g_atrVal && bid<=op) reduce=true;
      if(g_state==MS_BEARISH && r.dir>0 && ask>=ef-0.3*g_atrVal && ask>=op) reduce=true;
      if(reduce)
      {
         double vol=PositionGetDouble(POSITION_VOLUME);
         double pct=MathMin(0.5, 0.25*InpRecoveryRatio+0.15); // 分批25-50%
         double cl=NormVol(vol*pct);
         if(cl>0.0) PartialClose(r.ticket,cl);
         PrintFormat("[PULLBACK] 回调减仓逆势仓 #%I64u %.2f手 (状态%s)",r.ticket,cl,StateName(g_state));
         break;
      }
   }
}

// 保护性对冲：风险L3+时开反向仓降低净敞口
void ProtectiveHedge()
{
   if(!InpProtectHedge || g_revCnt<=0) return;
   datetime now=TimeCurrent();
   if(now<g_cdHedge[0] && now<g_cdHedge[1]) return;

   // 计算逆势仓风险等级（取最高）
   int maxLvl=0;
   for(int j=0;j<g_revCnt;j++)
   {
      if(!PositionSelectByTicket(g_revs[j].ticket)) continue;
      int lvl=ReverseRiskLevel(g_revs[j]);
      if(lvl>maxLvl) maxLvl=lvl;
   }
   if(maxLvl<3) return;

   double net=NetExposure();
   double target=HedgeTargetExposure();
   double excess=net-target;   // >0净敞口偏多→开空；<0偏空→开多
   double hedgeLots=MathAbs(excess);
   if(hedgeLots<=0.0) return;
   if(LotsEngine(3)+hedgeLots>InpHedgeMaxLots) hedgeLots=InpHedgeMaxLots-LotsEngine(3);
   if(hedgeLots<=0.0) return;

   int dir=(excess>0)?-1:1;  // 偏多→对冲开空，偏空→对冲开多
   int magic=(dir>0)?MAG_HEDGE_LONG:MAG_HEDGE_SHORT;
   double entry=(dir>0)?SymbolInfoDouble(_Symbol,SYMBOL_ASK):SymbolInfoDouble(_Symbol,SYMBOL_BID);
   double sl=(dir>0)?(entry-InpMaxSL_ATR*g_atrVal):(entry+InpMaxSL_ATR*g_atrVal);
   double tp=(dir>0)?(entry+0.5*g_atrVal):(entry-0.5*g_atrVal);
   ENUM_ORDER_TYPE t=(dir>0)?ORDER_TYPE_BUY:ORDER_TYPE_SELL;
   if(RiskOK(hedgeLots,dir) && OpenPos(t,NormVol(hedgeLots),magic,
      StringFormat("HEDGE-PROT-%s",dir>0?"B":"S"),sl,tp))
   {
      int slot=dir>0?0:1;
      g_cdHedge[slot]=now+InpHedgeMaxHoldSec;
      PrintFormat("[HEDGE] 保护性对冲 开%s %.2f手 (净敞口%.2f→目标%.2f, 风险L%d)",
         dir>0?"多":"空",hedgeLots,net,target,maxLvl);
   }
}

double HedgeTargetExposure()
{
   // 目标敞口：趋势方向与净敞口一致时允许保留部分，否则归零
   if(g_state==MS_BULLISH) return InpHedgeMaxExposure;   // 上涨允许净多
   if(g_state==MS_BEARISH) return -InpHedgeMaxExposure;  // 下跌允许净空
   return 0.0;
}

// 保护仓到期/独立退出
void HedgeManage()
{
   datetime now=TimeCurrent();
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      int m=(int)PositionGetInteger(POSITION_MAGIC);
      if(m!=MAG_HEDGE_LONG && m!=MAG_HEDGE_SHORT) continue;
      datetime ot=(datetime)PositionGetInteger(POSITION_TIME);
      double pl=PositionGetDouble(POSITION_PROFIT)+PositionGetDouble(POSITION_SWAP);
      // 到独立TP/盈利/超时/风险回落→平
      if(pl>0.0 || (InpHedgeMaxHoldSec>0 && now-ot>=InpHedgeMaxHoldSec) || g_state==MS_RANGE)
      {
         if(trade.PositionClose(tk))
            PrintFormat("[HEDGE] 保护仓退出 #%I64u 盈亏%.2f",tk,pl);
      }
   }
}

// 强制风险退出：极端状态绕过普通流程
void EmergencyExit()
{
   if(g_state!=MS_EXTREME) return;
   double ml=AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   double dd=0.0;
   if(g_equityPeak>0.0) dd=(g_equityPeak-AccountInfoDouble(ACCOUNT_EQUITY))/g_equityPeak*100.0;
   if(!((ml>0.0&&ml<InpEmergencyMargin) || (InpEmergencyEqDD>0.0&&dd>InpEmergencyEqDD))) return;
   datetime now=TimeCurrent();
   if(now<g_cdHedge[0]) return;
   // 优先平逆势仓 → 保护仓 → 趋势仓
   for(int pass=0;pass<3;pass++)
   {
      for(int i=PositionsTotal()-1;i>=0;i--)
      {
         ulong tk=PositionGetTicket(i);
         if(tk==0||!PositionSelectByTicket(tk)) continue;
         if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
         int m=(int)PositionGetInteger(POSITION_MAGIC);
         int eng=EngineOfMagic(m);
         bool target=false;
         if(pass==0 && (m==MAG_RANGE_LONG||m==MAG_RANGE_SHORT)) target=true;
         if(pass==1 && eng==3) target=true;
         if(pass==2 && eng==2) target=true;
         if(target) trade.PositionClose(tk);
      }
      if(pass<2) break;  // 每轮只处理一个优先级，下轮再评估
   }
   g_cdHedge[0]=now+2;
   PrintFormat("[EMERGENCY] 强制风险退出一轮 | 保证金%.0f%% 回撤%.1f%%",ml,dd);
}

//+------------------------------------------------------------------+
//| 暂停窗口                                                         |
//+------------------------------------------------------------------+
bool TimeInPauseWindow(int sh,int sm,int eh,int em,int now)
{
   int s=sh*60+sm,e=eh*60+em;
   if(s==e) return false;
   if(s<e) return now>=s&&now<e;
   return now>=s||now<e;
}
int HourPauseStart(datetime t)
{
   int len=MathMax(0,MathMin(59,InpHourPauseMinutes));
   if(len<=0) return 0;
   int maxStart=60-len;
   if(maxStart<=0) return 0;
   if(!InpHourPauseRandom) return MathMax(0,MathMin(maxStart,InpHourPauseStartMin));
   MqlDateTime dt; TimeToStruct(t,dt);
   long seed=(long)dt.year*100000+(long)dt.mon*1000+(long)dt.day*100+(long)dt.hour;
   long r=(seed*1103515245+12345)%100000;
   if(r<0) r+=100000;
   return (int)(r%(maxStart+1));
}
bool HourlyPauseNow(int minute,int start,int len)
{
   if(len<=0) return false;
   int e=start+len;
   if(e<=60) return minute>=start&&minute<e;
   return minute>=start||minute<e-60;
}
string PauseText()
{
   string txt="";
   if(InpPause2Enable) txt=StringFormat("%02d-%02d时",InpPause2StartHour,InpPause2EndHour);
   if(InpHourPauseEnable && InpHourPauseMinutes>0)
   {
      if(txt!="") txt+=" / ";
      int st=HourPauseStart(TimeLocal()), en=st+InpHourPauseMinutes; if(en>=60) en-=60;
      txt+=StringFormat("每小时%02d-%02d分",st,en);
   }
   return txt==""?"关闭":txt;
}
void UpdateTimePause()
{
   g_timePause=false;
   datetime nowT=TimeLocal();
   MqlDateTime dt; TimeToStruct(nowT,dt);
   int now=dt.hour*60+dt.min;
   if(InpPause2Enable && TimeInPauseWindow(InpPause2StartHour,0,InpPause2EndHour,0,now)) g_timePause=true;
   if(InpHourPauseEnable && HourlyPauseNow(dt.min,HourPauseStart(nowT),InpHourPauseMinutes)) g_timePause=true;
}

//+------------------------------------------------------------------+
//| 今日收益                                                         |
//+------------------------------------------------------------------+
int TodayCutDay(datetime t){ return (int)(((long)t-(long)InpTodayCutHour*3600)/86400); }
double TodayRealizedPnL()
{
   static datetime last=0; static double cached=0.0;
   datetime nowSrv=TimeCurrent();
   if(nowSrv!=0 && nowSrv-last<1) return cached;
   last=nowSrv;
   long off=(long)TimeLocal()-(long)TimeCurrent();
   long bj=(long)nowSrv+off+(long)InpTodayShiftHours*3600;
   int day=TodayCutDay((datetime)bj);
   datetime from=(datetime)((long)nowSrv-2*86400), to=(datetime)((long)nowSrv+60);
   if(!HistorySelect(from,to)){ cached=0.0; return cached; }
   double sum=0.0;
   for(int i=0;i<HistoryDealsTotal();i++)
   {
      ulong tk=HistoryDealGetTicket(i);
      if(tk==0) continue;
      long ty=HistoryDealGetInteger(tk,DEAL_TYPE);
      if(ty!=DEAL_TYPE_BUY&&ty!=DEAL_TYPE_SELL) continue;
      datetime dt=(datetime)HistoryDealGetInteger(tk,DEAL_TIME);
      if(TodayCutDay((datetime)((long)dt+off+(long)InpTodayShiftHours*3600))!=day) continue;
      double p=HistoryDealGetDouble(tk,DEAL_PROFIT),s=HistoryDealGetDouble(tk,DEAL_SWAP),c=HistoryDealGetDouble(tk,DEAL_COMMISSION);
      if(p==p&&MathAbs(p)<1e12) sum+=p;
      if(s==s&&MathAbs(s)<1e12) sum+=s;
      if(c==c&&MathAbs(c)<1e12) sum+=c;
   }
   sum*=InpTodayPnlScale;
   if(sum!=sum||MathAbs(sum)>1e12) sum=0.0;
   cached=sum; return cached;
}
string TodayPnlText(double pnl,bool &neg)
{
   if(pnl!=pnl||MathAbs(pnl)>1e12) pnl=0.0;
   long cent=(long)MathRound(pnl*100.0);
   neg=cent<0; if(neg) cent=-cent;
   return (neg?"-":"+")+IntegerToString(cent/100)+"."+(cent%100<10?"0":"")+IntegerToString(cent%100);
}

//+------------------------------------------------------------------+
//| 面板绘制辅助                                                     |
//+------------------------------------------------------------------+
string Money(double v){ return StringFormat("%s%.2f",(v>=0?"+":""),v); }
int TextW(string s,int fs)
{
   if(s=="") return 0;
   TextSetFont("Microsoft YaHei",-fs*10,FW_NORMAL);
   uint w=0,h=0; TextGetSize(s,w,h);
   if(w==0) return StringLen(s)*fs*3/2;
   return (int)w;
}
int TextH(string s,int fs)
{
   TextSetFont("Microsoft YaHei",-fs*10,FW_NORMAL);
   uint w=0,h=0; TextGetSize(s==""?"国":s,w,h);
   if(h==0) return fs*2;
   return (int)h;
}
void MakeLabel(string nm,string txt,int x,int y,int fs,color clr)
{
   if(ObjectFind(0,nm)<0)
   {
      ObjectCreate(0,nm,OBJ_LABEL,0,0,0);
      ObjectSetInteger(0,nm,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,nm,OBJPROP_HIDDEN,true);
      ObjectSetString(0,nm,OBJPROP_FONT,"Microsoft YaHei");
   }
   ObjectSetInteger(0,nm,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,nm,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,nm,OBJPROP_FONTSIZE,fs);
   ObjectSetString(0,nm,OBJPROP_TEXT,txt);
   ObjectSetInteger(0,nm,OBJPROP_COLOR,clr);
   ObjectSetInteger(0,nm,OBJPROP_ZORDER,3);
}
void MakeRect(string nm,int x,int y,int w,int h,color bg,color bd)
{
   if(ObjectFind(0,nm)<0)
   {
      ObjectCreate(0,nm,OBJ_RECTANGLE_LABEL,0,0,0);
      ObjectSetInteger(0,nm,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,nm,OBJPROP_BORDER_TYPE,BORDER_FLAT);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,nm,OBJPROP_HIDDEN,true);
   }
   ObjectSetInteger(0,nm,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,nm,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,nm,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,nm,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,nm,OBJPROP_COLOR,bd);
   ObjectSetInteger(0,nm,OBJPROP_BGCOLOR,bg);
   ObjectSetInteger(0,nm,OBJPROP_ZORDER,1);
}
void MakeButton(string nm,string txt,int x,int y,int w,int h)
{
   color ubg=C'44,50,62',ufg=C'224,230,240';
   if(StringFind(txt,"·停")>=0){ ubg=C'96,34,42'; ufg=C'255,150,150'; }
   if(ObjectFind(0,nm)<0)
   {
      ObjectCreate(0,nm,OBJ_BUTTON,0,0,0);
      ObjectSetInteger(0,nm,OBJPROP_CORNER,CORNER_LEFT_UPPER);
      ObjectSetInteger(0,nm,OBJPROP_SELECTABLE,false);
      ObjectSetInteger(0,nm,OBJPROP_HIDDEN,true);
      ObjectSetString(0,nm,OBJPROP_FONT,"Microsoft YaHei");
      ObjectSetInteger(0,nm,OBJPROP_FONTSIZE,9);
   }
   ObjectSetInteger(0,nm,OBJPROP_XDISTANCE,x);
   ObjectSetInteger(0,nm,OBJPROP_YDISTANCE,y);
   ObjectSetInteger(0,nm,OBJPROP_XSIZE,w);
   ObjectSetInteger(0,nm,OBJPROP_YSIZE,h);
   ObjectSetInteger(0,nm,OBJPROP_BGCOLOR,ubg);
   ObjectSetInteger(0,nm,OBJPROP_COLOR,ufg);
   ObjectSetString(0,nm,OBJPROP_TEXT,txt);
   ObjectSetInteger(0,nm,OBJPROP_ZORDER,5);
}
string g_pt[26]; bool g_sep[26];
void RowAdd(string &t[],color &c[],int &f[],int &n,string text,color clr,int size,bool sep=false)
{
   if(n>=26) return;
   int adj=size+(PanelFontSize-10);
   if(adj<5) adj=5; if(adj>18) adj=18;
   t[n]=text; c[n]=clr; f[n]=adj; g_pt[n]=(text!=""?text:"国"); g_sep[n]=sep; n++;
}
string StateLine()
{
   color c=(g_state==MS_BULLISH||g_state==MS_BEARISH)?CLR_UP:CLR_WARN;
   string guard="";
   if(g_state==MS_BULLISH) guard=" | 停新增SELL";
   else if(g_state==MS_BEARISH) guard=" | 停新增BUY";
   else if(g_state==MS_TRANSITION) guard=" | 降仓观察";
   else if(g_state==MS_EXTREME) guard=" | 强制风控";
   return StateName(g_state)+guard;
}

void DrawPanel()
{
   color cTtl=CLR_KEY,cLbl=PanelFg,cSep=C'48,56,70',cUp=CLR_UP,cDn=CLR_DOWN,cNeu=PanelFg,cAcc=CLR_KEY,cWarn=CLR_WARN;
   string t[26]; color c[26]; int f[26]; int n=0;

   RowAdd(t,c,f,n,"XAUUSD 三引擎 "+EA_VER,      cTtl,11);
   RowAdd(t,c,f,n,"市场状态 "+StateLine(),        cWarn,10);
   RowAdd(t,c,f,n,StringFormat("  评分 多%d/空%d | ADX%.0f BBW%.2f EMA%.2fATR",
      g_scoreBull,g_scoreBear,g_adxVal,g_bbwRatio,g_emaDistATR), cNeu,9);
   RowAdd(t,c,f,n,StringFormat("  DI%+0.0f ATR比%.2f 结构%s",g_diDiff,g_atrRatio,
      g_structDir>0?"HH/HL":(g_structDir<0?"LH/LL":"无")), cNeu,9);
   RowAdd(t,c,f,n,"",cSep,6,true);

   RowAdd(t,c,f,n,StringFormat("A震荡 %d单 %.2f手 (区间%s)",CountEngine(1),LotsEngine(1),
      g_state==MS_RANGE?"正常":(g_state==MS_BULLISH?"禁SELL":(g_state==MS_BEARISH?"禁BUY":"降仓"))), cAcc,10);
   RowAdd(t,c,f,n,StringFormat("B趋势 %d单 %.2f手 (层%d/%d)",CountEngine(2),LotsEngine(2),
      TrendLayers(1)+TrendLayers(-1),InpTrendMaxLayers), cAcc,10);
   RowAdd(t,c,f,n,StringFormat("C对冲 %d单 %.2f手 | 逆势冻结%d",
      CountEngine(3),LotsEngine(3),g_revCnt), cAcc,10);
   RowAdd(t,c,f,n,StringFormat("净敞口 %+.2f手 | 总手数 %.2f",NetExposure(),LotsAll()),
      MathAbs(NetExposure())>InpMaxNetExposure?cWarn:cNeu,10);
   RowAdd(t,c,f,n,"",cSep,6,true);

   double tot=TotalProfit();
   bool tneg=false; string ttxt=TodayPnlText(TodayRealizedPnL(),tneg);
   RowAdd(t,c,f,n,"合计浮盈 "+Money(tot),tot>0.01?cUp:(tot<-0.01?cDn:cNeu),10);
   RowAdd(t,c,f,n,"今日收益 "+ttxt,tneg?cDn:cUp,10);
   RowAdd(t,c,f,n,StringFormat("趋势已实现利润 %.2f (补偿%.2f)",g_realizedTrendProfit,g_realizedTrendUsed),cNeu,9);
   if(g_timePause) RowAdd(t,c,f,n,"暂停开仓 "+PauseText()+"（止盈/平仓照常）",cWarn,10);

   int cw=(int)ChartGetInteger(0,CHART_WIDTH_IN_PIXELS);
   int chh=(int)ChartGetInteger(0,CHART_HEIGHT_IN_PIXELS);
   string btxt[4]; btxt[0]="全部平仓"; btxt[1]="平多单"; btxt[2]="平空单";
   btxt[3]=g_manualPause?"继续开单":"暂停开单";
   int blw=0; for(int i=0;i<4;i++) blw=MathMax(blw,TextW(btxt[i],10));
   int btn_bw=MathMax(92,blw+20);

   int gapv[3]={8,5,3},sepv[3]={14,9,6},padv[3]={15,11,8};
   int textw=0,rh[26]; for(int i=0;i<n;i++) textw=MathMax(textw,TextW(t[i],f[i]));
   int w=0,h=0,pad=15,sepH=14,bcols=1;
   for(int pass=0;pass<3;pass++)
   {
      pad=padv[pass]; sepH=sepv[pass];
      int rowmin=(s_meas_h>0?s_meas_h:0)+gapv[pass];
      for(int i=0;i<n;i++){ if(g_sep[i]){rh[i]=sepH;continue;} rh[i]=MathMax(TextH(g_pt[i],f[i])+gapv[pass],rowmin); }
      int rows_h=0; for(int i=0;i<n;i++) rows_h+=rh[i];
      w=textw+10+pad*2;
      int nbw=4*(btn_bw+6)+pad*2; if(w<nbw) w=nbw;
      int inner=w-pad*2; bcols=(inner+6)/(btn_bw+6);
      if(bcols<1)bcols=1; if(bcols>4)bcols=4;
      int brows=(4+bcols-1)/bcols;
      h=pad+10+rows_h+8+brows*28+pad;
      if(chh<=200||h<=chh-12) break;
   }
   if(cw>200&&w>cw-16) w=cw-16;
   if(w<240) w=240;
   int x=PanelX,y=PanelY;
   if(PanelCorner==CORNER_RIGHT_UPPER||PanelCorner==CORNER_RIGHT_LOWER) x=cw-w-PanelX;
   if(PanelCorner==CORNER_LEFT_LOWER||PanelCorner==CORNER_RIGHT_LOWER) y=chh-h-PanelY;
   if(x<0)x=0;
   if(chh>200&&y+h>chh-6) y=MathMax(6,chh-h-6);
   if(y<0)y=0;
   g_panel_right_px=x+w; g_panel_left_px=x;

   MakeRect(PFX+"BG",x,y,w,h,PanelBg,C'58,68,86');
   int cy=y+pad;
   for(int i=0;i<n;i++)
   {
      if(g_sep[i])
      {
         MakeRect(PFX+"SP"+IntegerToString(i),x+pad,cy+sepH/2,MathMax(40,textw),1,cSep,cSep);
         if(ObjectFind(0,PFX+"R"+IntegerToString(i))>=0) ObjectDelete(0,PFX+"R"+IntegerToString(i));
      }
      else
      {
         MakeLabel(PFX+"R"+IntegerToString(i),t[i],x+pad,cy,f[i],c[i]);
         if(ObjectFind(0,PFX+"SP"+IntegerToString(i))>=0) ObjectDelete(0,PFX+"SP"+IntegerToString(i));
      }
      cy+=rh[i];
   }
   for(int i=n;i<26;i++)
   {
      if(ObjectFind(0,PFX+"R"+IntegerToString(i))>=0) ObjectDelete(0,PFX+"R"+IntegerToString(i));
      if(ObjectFind(0,PFX+"SP"+IntegerToString(i))>=0) ObjectDelete(0,PFX+"SP"+IntegerToString(i));
   }
   int mh=0;
   for(int i=0;i<n;i++){ if(g_sep[i])continue; string on=PFX+"R"+IntegerToString(i);
      if(ObjectFind(0,on)<0)continue; mh=MathMax(mh,(int)ObjectGetInteger(0,on,OBJPROP_YSIZE)); }
   if(mh>0&&mh<60) s_meas_h=mh;

   int bh=26,vst=28,inner=w-pad*2;
   bcols=(inner+6)/(btn_bw+6); if(bcols<1)bcols=1; if(bcols>4)bcols=4;
   int by0=cy+8;
   string bn[4]; bn[0]=PFX+"BN_ALL"; bn[1]=PFX+"BN_BUY"; bn[2]=PFX+"BN_SELL"; bn[3]=PFX+"BN_RES";
   for(int i=0;i<4;i++)
   {
      int col=i%bcols,row=i/bcols;
      MakeButton(bn[i],btxt[i],x+pad+col*(btn_bw+6),by0+row*vst,btn_bw,bh);
   }
   ChartRedraw();
}
void RefreshPanel()
{
   if(!ShowPanel) return;
   static datetime sl=0; static uint sm=0;
   uint ms=GetTickCount();
   if(sl==TimeCurrent()&&ms-sm<500) return;
   sl=TimeCurrent(); sm=ms; DrawPanel();
}

//+------------------------------------------------------------------+
//| 手动平仓                                                         |
//+------------------------------------------------------------------+
void ManualClose(int mode)
{
   if(g_closeMode>=0){ g_status="平仓进行中·请稍候"; return; }
   g_closeMode=mode; g_closeTotal=0; g_manualPause=true;
   g_status="平仓中·分批执行";
   PrintFormat("【手动平仓】模式%d 已提交(OnTimer分批)，开单冻结",mode);
   RefreshPanel();
}
void ProcessCloseQueue()
{
   if(g_closeMode<0) return;
   int limit=CloseBatchPerTick>0?CloseBatchPerTick:0, closed=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      if(limit>0&&closed>=limit) break;
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(!IsOurMagic((int)PositionGetInteger(POSITION_MAGIC))) continue;
      ENUM_POSITION_TYPE pt=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(g_closeMode==1&&pt!=POSITION_TYPE_BUY) continue;
      if(g_closeMode==2&&pt!=POSITION_TYPE_SELL) continue;
      if(trade.PositionClose(tk)) closed++;
   }
   g_closeTotal+=closed;
   int remain=0;
   for(int i=PositionsTotal()-1;i>=0;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      if(!IsOurMagic((int)PositionGetInteger(POSITION_MAGIC))) continue;
      ENUM_POSITION_TYPE pt=(ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      if(g_closeMode==1&&pt!=POSITION_TYPE_BUY) continue;
      if(g_closeMode==2&&pt!=POSITION_TYPE_SELL) continue;
      remain++;
   }
   if(remain==0)
   {
      g_closeMode=-1;
      g_status=StringFormat("已平 %d单·点恢复继续",g_closeTotal);
      g_restartAt=TimeCurrent()+InpRestartDelaySec;
      g_trendCnt=0; g_revCnt=0;
      PrintFormat("【手动平仓完成】共平%d单，开单保持冻结",g_closeTotal);
   }
}

//+------------------------------------------------------------------+
//| 事件处理                                                         |
//+------------------------------------------------------------------+
void OnChartEvent(const int id,const long &lp,const double &dp,const string &sp)
{
   if(id!=CHARTEVENT_OBJECT_CLICK) return;
   if(sp==PFX+"BN_ALL")       ManualClose(0);
   else if(sp==PFX+"BN_BUY")  ManualClose(1);
   else if(sp==PFX+"BN_SELL") ManualClose(2);
   else if(sp==PFX+"BN_RES")
   {
      if(g_closeMode>=0){ g_status="平仓未完成·稍后恢复"; }
      else { g_manualPause=false; g_restartAt=TimeCurrent()+1; g_status="已恢复·自动运行"; }
   }
   else return;
   ObjectSetInteger(0,sp,OBJPROP_STATE,false);
   RefreshPanel();
}
void OnTimer(){ ProcessCloseQueue(); RefreshPanel(); }

// EA重启后从在场趋势持仓重建追踪表(恢复分批止盈/移动止损)
void RebuildTrendTable()
{
   g_trendCnt=0;
   for(int i=PositionsTotal()-1;i>=0 && g_trendCnt<64;i--)
   {
      ulong tk=PositionGetTicket(i);
      if(tk==0||!PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL)!=_Symbol) continue;
      int m=(int)PositionGetInteger(POSITION_MAGIC);
      bool isLong=(m>=MAG_TREND_LONG && m<=MAG_TREND_LONG+MAX_TREND_LAYERS);
      bool isShort=(m>=MAG_TREND_SHORT && m<=MAG_TREND_SHORT+MAX_TREND_LAYERS);
      if(!isLong && !isShort) continue;
      int k=g_trendCnt++;
      g_trends[k].ticket=tk;
      g_trends[k].layer=TrendLayerOfMagic(m);
      g_trends[k].dir=isLong?1:-1;
      g_trends[k].entry=PositionGetDouble(POSITION_PRICE_OPEN);
      g_trends[k].initSL=PositionGetDouble(POSITION_SL);
      double sl=g_trends[k].initSL;
      g_trends[k].R=(sl>0.0)?MathAbs(g_trends[k].entry-sl):(InpMaxSL_ATR*0.5*g_atrVal);
      g_trends[k].initLots=PositionGetDouble(POSITION_VOLUME);
      g_trends[k].tpStage=0;   // 保守：重启后从阶段0重新推进
      g_trends[k].peak=g_trends[k].entry;
      g_trends[k].openTime=(datetime)PositionGetInteger(POSITION_TIME);
   }
   if(g_trendCnt>0) PrintFormat("[INIT] 重启恢复 %d 笔趋势持仓追踪",g_trendCnt);
}

//+------------------------------------------------------------------+
//| 生命周期                                                         |
//+------------------------------------------------------------------+
int OnInit()
{
   if(AccountInfoInteger(ACCOUNT_MARGIN_MODE)!=ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
   { Print("[INIT] 本EA需要对冲(hedging)账户模式"); return INIT_FAILED; }

   InitHandles();
   for(int i=0;i<2;i++){ g_cdRange[i]=0; g_cdTrend[i]=0; g_cdHedge[i]=0; }
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetDeviationInPoints(30);

   g_equityPeak=AccountInfoDouble(ACCOUNT_EQUITY);
   g_dayStartEquity=g_equityPeak;
   g_restartAt=0; g_ready=true; g_manualPause=false;
   g_closeMode=-1; g_closeTotal=0; g_status="就绪";
   g_state=MS_TRANSITION; g_pendState=MS_TRANSITION; g_pendingBars=0;
   g_stateSince=TimeCurrent();
   g_trendCnt=0; g_revCnt=0;
   g_realizedTrendProfit=0.0; g_realizedTrendUsed=0.0;
   RebuildTrendTable();   // 重启恢复在场趋势仓的分批止盈/移动止损追踪

   ObjectsDeleteAll(0,PFX);
   EventSetTimer(1);

   PrintFormat("[INIT] DualGridHedge v%s 三引擎已加载 | magic=%d | TF=%s/%s | 震荡%s 趋势%s 对冲%s",
      EA_VER,InpMagic,EnumToString(InpTF),EnumToString(InpConfirmTF),
      InpRangeEnable?"开":"关",InpTrendEnable?"开":"关",InpHedgeEnable?"开":"关");
   PrintFormat("[INIT] 风险中心: 总手≤%.1f 单向≤%.1f 净敞口≤%.1f 浮亏≤%.0f 保证金≥%.0f%%",
      InpMaxTotalLots,InpMaxSideLots,InpMaxNetExposure,InpMaxFloatingLoss,InpMinMarginLevel);
   RefreshPanel();
   return INIT_SUCCEEDED;
}
void OnDeinit(const int reason)
{
   EventKillTimer();
   FreeHandles();
   ObjectsDeleteAll(0,PFX);
   PrintFormat("[DEINIT] v%s reason=%d",EA_VER,reason);
}

//+------------------------------------------------------------------+
//| 主循环                                                           |
//+------------------------------------------------------------------+
void OnTick()
{
   if(!g_ready) return;

   // 净值峰值跟踪(回撤用)
   double eq=AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq>g_equityPeak) g_equityPeak=eq;

   UpdateTimePause();

   // 指标快照(每秒刷新)
   static datetime lastInd=0;
   if(TimeCurrent()-lastInd>=1)
   {
      RefreshIndicators();
      RefreshRealizedTrendProfit();
      lastInd=TimeCurrent();
   }
   UpdateStateMachine();

   if(g_closeMode>=0 || g_manualPause){ RefreshPanel(); return; }
   if(TimeCurrent()<g_restartAt){ RefreshPanel(); return; }

   // 引擎C: 恢复逆势标记 + 保护/补偿/退出（优先于开仓）
   EmergencyExit();
   TrendProfitRecovery();
   PullbackClose();
   ProtectiveHedge();
   HedgeManage();

   // 趋势仓位管理（分批止盈/移动止损/退出）
   if(InpTrendEnable) TrendManage();

   // 震荡引擎独立止盈
   if(InpRangeEnable) RangeManageTP();

   // 开仓引擎
   if(InpTrendEnable) TrendEngine();
   if(InpRangeEnable) RangeEngine();

   RefreshPanel();
}
//+------------------------------------------------------------------+

