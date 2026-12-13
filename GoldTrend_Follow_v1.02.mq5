//+------------------------------------------------------------------+
//|                                       GoldTrend_Follow_v1.02.mq5  |
//|  顺势追击 EA v1.02                                                 |
//|  纯顺势单边持仓(有多不开空/有空不开多) / 篮子浮盈30美分全平         |
//|  反向止损300点 / 平仓双锚点重置 / 今日落袋随主线 / 深色自适应面板    |
//|  独立于 GoldGrid_Pro(逆势网格), 魔术号998 与主线999隔离             |
//+------------------------------------------------------------------+
#property copyright "GGR"
#property version   "1.02"
#property description "顺势追击v1.02：纯顺势单边持仓(有多不开空/有空不开多)；平仓后双方向锚点重置到现价；涨只加多跌只加空，间隔100/200/500点；篮子浮盈30美分整方向全平；均价逆向300点反向止损；面板显示多空与今日已落袋(随主线口径,自适应防溢出)；止盈指引线。魔术号998，与主线999隔离"

#include <Trade/Trade.mqh>
CTrade trade;

#define SIDE_BUY   0
#define SIDE_SELL  1

//==================================================================
// 参数
//==================================================================
input group "===== 顺势追击 · 下单 ====="
input double Gap1Pts            = 100.0;  // 第1~15笔加仓间隔(点)
input double Gap2Pts            = 200.0;  // 第16~20笔加仓间隔(点)
input double Gap3Pts            = 500.0;  // 第21笔起加仓间隔(点)
input string LotsList           = "0.01,0.02,0.03,0.04,0.05,0.06,0.07,0.08,0.09,0.10,0.11,0.12,0.13,0.14,0.15,0.16,0.17,0.18,0.19,0.20,0.21,0.22,0.23,0.24,0.25,0.26,0.27,0.28,0.29,0.30,0.31,0.32,0.33,0.34,0.35,0.36,0.37,0.38"; // 手数阶梯(38档,逐笔递增0.01:0.01~0.38)
input int    MaxOrdersPerSide   = 38;     // 单边最大笔数(0=不限)
input long   MagicNumber        = 998;    // 魔术号(与主线999隔离)
input bool   ManageAllMagics    = false;  // false=只管本魔术号(推荐)
input int    SlippagePoints     = 30;     // 允许滑点(点)
input bool   SeedBothSides      = false;  // [已废弃·纯顺势不用] 挂上多空各开一笔(锁仓起步)
input bool   EnsureMinOne        = false;  // [已废弃·纯顺势不用] 双向保底：清仓后补回首单

input group "===== 止盈（篮子合计 · 固定30美分） ====="
input double TargetProfitCentsV4 = 30.0;   // 篮子止盈金额(美分,固定30美分)：某方向浮盈≥此值即整方向全平
input bool   IncludeSwapInTP    = true;   // 止盈浮盈是否计入库存费
input bool   ShowTpGuideLine    = true;   // 图表画多/空止盈指引线(仅显示,不改金额止盈逻辑)

input group "===== 单边平逆势（复用主线8分口径） ====="
input bool   EnableOneSideStop  = false;  // [已废弃·纯顺势不用] 单边分数达标只平逆势侧
input double OneSideStopScore   = 8.0;    // 触发分数(主线大行情止损线=8)
input int    OneSideStopHoldSec = 0;      // 分数需持续的秒数(0=立即平)
input int    OneSideCoolSec     = 7200;   // 平后逆势侧停开秒数(2小时)
input double OneSideResumeScore = 5.0;    // 分数降到该值以下才允许恢复逆势侧
input int    OneSideResumeHoldSec = 30;   // 分数低于阈值需持续的秒数

input group "===== 保护（可选） ====="
input double StopLossCentsPerSide = 0.0;  // 单边篮子浮亏达此美分数→全平该侧；0=关
input int    ReverseStopPts     = 300;   // 反向止损：持仓均价逆向走满此点数→整方向全平；0=关
input double MaxTotalLots       = 0.0;    // 两方向合计手数上限；0=不限
input bool   ResetAnchorOnFlat  = true;   // 篮子平完后锚点重置到当前价

input group "===== 今日盈利（与主线同口径） ====="
input int    TodayCutHour      = 7;     // 切日时刻(北京时间,主线默认7=美区0点冬令时;夏令时改6)
input int    RushDayShiftHours = 0;     // 北京时间日相对本机日平移(本机已北京时间填0;UTC机器填8)
input double TodayPnlScaleV2  = 1.0;    // 今日倍率(成交单原始值已是美分,固定1)

input group "===== 面板 ====="
input bool   ShowPanel          = true;
input int    PanelX             = 10;
input int    PanelY             = 30;

//==================================================================
// 评分引擎常量（主线 v1.314 默认值写死，口径一致）
//==================================================================
const double TF_ADX_STRONG   = 30.0;   // 判据1 H1 ADX
const double TF_DI_SEP       = 6.0;    // 判据1 DI间距
const double TF_DEV_ATR      = 2.5;    // 判据2 偏离H1 EMA55
const double TF_IMP_ATR      = 1.5;    // 判据3 M15累计推进
const int    TF_IMP_BARS     = 3;      // 判据3 根数
const double TF_ADX_M15      = 25.0;   // 判据4 M15 ADX
const double TF_H4_SLOPE     = 0.30;   // 判据5 H4 EMA50斜率
const int    TF_CONSEC       = 4;      // 判据6 M15连续同向收盘
const int    TF_DONCHIAN     = 20;     // 判据8 突破H1极值
const double TF_ATR_EXPAND   = 1.50;   // 判据7 ATR扩张
const int    TF_GRIND_BARS   = 8;      // 判据11 低回撤推进H1根数
const double TF_GRIND_STEP   = 1.5;    // 判据11 每档ATR
const double TF_FAST_NOW     = 1.2;    // 实时直冲/方向直判门槛
const double TF_M5_FRONT     = 2.0;    // M5前兆门槛
const double TF_RT_ADD       = 2.0;    // 实时≥该×ATR→5分
const double TF_RT_FIRST     = 3.0;    // 实时≥该×ATR→6分
const double TF_RT_STOP      = 4.0;    // 实时≥该×ATR→8分

//==================================================================
// 全局状态
//==================================================================
double g_anchor[2];          // 各方向加仓锚点价
double g_lots[];             // 手数阶梯
datetime g_last_bar[2];
bool   g_seeded = false;     // 锁仓起步是否已执行

// 单边平逆势状态
datetime g_oss_since      = 0;      // 分数持续计时
datetime g_stopped_side[2] = {0,0}; // 各侧被平逆势停开的起点(0=未停)
datetime g_resume_since[2] = {0,0}; // 恢复确认计时

// 评分引擎状态
int      g_h_adx_h1=INVALID_HANDLE, g_h_adx_m15=INVALID_HANDLE;
int      g_h_ema55=INVALID_HANDLE, g_h_ema21_h1=INVALID_HANDLE, g_h_ema200_h1=INVALID_HANDLE;
int      g_h_ema21_m=INVALID_HANDLE, g_h_ema55_m=INVALID_HANDLE, g_h_ema50_h4=INVALID_HANDLE;
int      g_h_atr=INVALID_HANDLE, g_h_atr_fast=INVALID_HANDLE, g_h_atr_slow=INVALID_HANDLE;
int      g_h_atr_h4=INVALID_HANDLE, g_h_atr_m15=INVALID_HANDLE;
int      g_h_atr_m5=INVALID_HANDLE, g_h_ema21_m5=INVALID_HANDLE;
int      g_feat[13];
double   g_diag[14];
double   g_cat[4];
double   g_score100 = 0.0;
double   g_body_atr = 0.0;
datetime g_sc_t = 0;
int      g_sc_val = 0;
int      g_sc_dir = 0;

// 面板配色
color CLR_BG    = C'24,28,38';
color CLR_LINE  = C'48,56,70';
color CLR_TITLE = C'240,200,90';
color CLR_TEXT  = C'220,228,240';
color CLR_DIM   = C'140,150,168';
color CLR_UP    = C'255,110,110';   // 中式：涨/多=红
color CLR_DOWN  = C'90,220,130';    // 跌/空=绿

double BidP() { return SymbolInfoDouble(_Symbol, SYMBOL_BID); }
double AskP() { return SymbolInfoDouble(_Symbol, SYMBOL_ASK); }
int    DirOf(const int side) { return (side == SIDE_BUY ? 1 : -1); }
int    Sign(const double v) { return (v > 0.0 ? 1 : (v < 0.0 ? -1 : 0)); }
bool   ParseLots();

double NormalizeLot(const double in)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   double mn   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   if(step <= 0.0) step = 0.01;
   double l = MathFloor(in / step + 1e-8) * step;
   if(mn > 0.0 && l < mn) l = mn;
   if(mx > 0.0 && l > mx) l = mx;
   return NormalizeDouble(l, 2);
}

double BufValue(const int handle, const int index, const int shift = 0)
{
   if(handle == INVALID_HANDLE) return 0.0;
   double b[];
   if(CopyBuffer(handle, index, shift, 1, b) != 1) return 0.0;
   return b[0];
}

bool IsMineTicket(const ulong t)
{
   if(!PositionSelectByTicket(t)) return false;
   if(PositionGetString(POSITION_SYMBOL) != _Symbol) return false;
   if(!ManageAllMagics && (long)PositionGetInteger(POSITION_MAGIC) != MagicNumber) return false;
   return true;
}

int SideCount(const int side)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMineTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      n++;
   }
   return n;
}

double SideLots(const int side)
{
   double v = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMineTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      v += PositionGetDouble(POSITION_VOLUME);
   }
   return v;
}

double SideAvgPrice(const int side)
{
   double sum = 0.0, lots = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMineTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      sum += PositionGetDouble(POSITION_PRICE_OPEN) * v;
      lots += v;
   }
   return (lots > 0.0 ? sum / lots : 0.0);
}

double SideProfitMoney(const int side)
{
   double p = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMineTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      p += PositionGetDouble(POSITION_PROFIT);
      if(IncludeSwapInTP) p += PositionGetDouble(POSITION_SWAP);
   }
   return p;
}

// 今日已落袋：与主线 v1.318 完全同口径
//   北京时间 TodayCutHour 点切日；最近2天 BUY/SELL 成交 profit+swap+commission 之和 × 倍率
//   原始成交值已是美分；NaN/天文数字兜底归零；每秒最多重算一次
int TodayCutDayTF(const datetime bj_time)
{
   return (int)(((long)bj_time - (long)TodayCutHour * 3600) / 86400);
}

double TodayRealizedPnL()
{
   static datetime last_calc  = 0;
   static double   cached_pnl = 0.0;
   datetime now_srv = TimeCurrent();
   if(now_srv != 0 && now_srv - last_calc < 1) return cached_pnl;
   last_calc = (last_calc == 0 ? now_srv : now_srv);

   long   offset = (long)TimeLocal() - (long)TimeCurrent();
   long   bjnow  = (long)now_srv + offset + (long)RushDayShiftHours * 3600;
   int    day    = TodayCutDayTF((datetime)bjnow);

   datetime from = (datetime)((long)now_srv - 2 * 86400);
   datetime to   = (datetime)((long)now_srv + 60);
   if(!HistorySelect(from, to)) { cached_pnl = 0.0; return cached_pnl; }

   double sum = 0.0;
   int total  = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;
      long dtype = HistoryDealGetInteger(ticket, DEAL_TYPE);
      if(dtype != DEAL_TYPE_BUY && dtype != DEAL_TYPE_SELL) continue;
      datetime dt = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
      long   bjt  = (long)dt + offset + (long)RushDayShiftHours * 3600;
      if(TodayCutDayTF((datetime)bjt) != day) continue;
      double pv = HistoryDealGetDouble(ticket, DEAL_PROFIT);
      double sv = HistoryDealGetDouble(ticket, DEAL_SWAP);
      double cv = HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      if(pv == pv && MathAbs(pv) < 1.0e12) sum += pv;
      if(sv == sv && MathAbs(sv) < 1.0e12) sum += sv;
      if(cv == cv && MathAbs(cv) < 1.0e12) sum += cv;
   }
   sum *= TodayPnlScaleV2;
   if(sum != sum || MathAbs(sum) > 1.0e12) sum = 0.0;
   cached_pnl = sum;
   return cached_pnl;
}

double FavorablePoints(const int side)
{
   double ref = (side == SIDE_BUY ? BidP() : AskP());
   return (ref - g_anchor[side]) * DirOf(side) / _Point;
}

double GapForCount(const int cnt)
{
   int next = cnt + 1;
   if(next <= 15) return Gap1Pts;
   if(next <= 20) return Gap2Pts;
   return Gap3Pts;
}

//==================================================================
// 评分引擎（精简移植主线 ComputeFeatures + BigTrendScore 两路实时燃料）
//==================================================================
int ComputeFeatures(const int sh1, const int sh15, const int sh4,
                    const double price, int &dir)
{
   for(int i = 0; i < 13; i++) g_feat[i] = 0;
   for(int i = 0; i < 14; i++) g_diag[i] = 0.0;
   g_body_atr = 0.0;
   dir = 0;

   double atr   = BufValue(g_h_atr, 0, sh1);
   double c1    = iClose(_Symbol, PERIOD_H1, sh1);
   double ema55 = BufValue(g_h_ema55, 0, sh1);
   if(atr <= 0.0 || c1 <= 0.0) return 0;

   // 判据1：H1 ADX + DI 间距
   double adx = BufValue(g_h_adx_h1, 0, sh1);
   double dip = BufValue(g_h_adx_h1, 1, sh1);
   double dim = BufValue(g_h_adx_h1, 2, sh1);
   g_diag[0] = adx; g_diag[1] = atr;
   if(adx >= TF_ADX_STRONG && MathAbs(dip - dim) >= TF_DI_SEP)
      g_feat[0] = (dip > dim ? 1 : -1);

   // 判据2：H1 收盘偏离 EMA55
   if(ema55 > 0.0)
   {
      g_diag[2] = MathAbs(c1 - ema55) / atr;
      if(g_diag[2] >= TF_DEV_ATR)
         g_feat[1] = (c1 > ema55 ? 1 : -1);
   }

   // 判据3：M15 最近N根累计推进（用现价）
   double atrm15 = BufValue(g_h_atr_m15, 0, sh15);
   double m1     = (price > 0.0 ? price : iClose(_Symbol, PERIOD_M15, sh15));
   double mn     = iClose(_Symbol, PERIOD_M15, sh15 + TF_IMP_BARS);
   g_diag[8] = atrm15;
   if(atrm15 > 0.0 && m1 > 0.0 && mn > 0.0)
   {
      g_diag[3] = MathAbs(m1 - mn) / atrm15;
      if(g_diag[3] >= TF_IMP_ATR)
         g_feat[2] = (m1 > mn ? 1 : -1);
   }

   // 判据4：M15 ADX + EMA21/55
   double adxm = BufValue(g_h_adx_m15, 0, sh15);
   double e21m = BufValue(g_h_ema21_m, 0, sh15);
   double e55m = BufValue(g_h_ema55_m, 0, sh15);
   g_diag[4] = adxm;
   if(adxm >= TF_ADX_M15 && e21m > 0.0 && e55m > 0.0 && MathAbs(e21m - e55m) > _Point * 5.0)
      g_feat[3] = (e21m > e55m ? 1 : -1);

   // 判据5：H4 背景（EMA50 一侧+斜率）
   double eh4   = BufValue(g_h_ema50_h4, 0, sh4);
   double eh4_6 = BufValue(g_h_ema50_h4, 0, sh4 + 6);
   double atrh4 = BufValue(g_h_atr_h4, 0, sh4);
   double ch4   = iClose(_Symbol, PERIOD_H4, sh4);
   if(eh4 > 0.0 && eh4_6 > 0.0 && atrh4 > 0.0 && ch4 > 0.0)
   {
      double slope = (eh4 - eh4_6) / atrh4;
      g_diag[5] = slope;
      int sd = (slope > 0.0 ? 1 : (slope < 0.0 ? -1 : 0));
      if(MathAbs(slope) >= TF_H4_SLOPE && sd != 0 && Sign(ch4 - eh4) == sd)
         g_feat[4] = sd;
   }

   // 判据6：M15 连续同向收盘
   int run = 0, run_dir = 0;
   for(int i = sh15; i < sh15 + 8; i++)
   {
      double a = iClose(_Symbol, PERIOD_M15, i);
      double b = iClose(_Symbol, PERIOD_M15, i + 1);
      if(a <= 0.0 || b <= 0.0) break;
      int s = Sign(a - b);
      if(s == 0) break;
      if(run == 0) { run = 1; run_dir = s; continue; }
      if(s != run_dir) break;
      run++;
   }
   g_diag[7] = (double)run;
   {
      double body_sum = 0.0;
      int    body_n   = 0;
      int    nuse     = MathMax(run, 1);
      for(int i = sh15; i < sh15 + nuse; i++)
      {
         double o = iOpen(_Symbol, PERIOD_M15, i);
         double c = iClose(_Symbol, PERIOD_M15, i);
         if(o > 0.0 && c > 0.0) { body_sum += MathAbs(c - o); body_n++; }
      }
      g_body_atr = (body_n > 0 && atrm15 > 0.0) ? (body_sum / (double)body_n) / atrm15 : 0.0;
   }
   if(run >= TF_CONSEC && run_dir != 0)
      g_feat[5] = run_dir;

   // 判据7：波动扩张
   double af = BufValue(g_h_atr_fast, 0, sh1);
   double as = BufValue(g_h_atr_slow, 0, sh1);
   if(as > 0.0 && af > 0.0)
   {
      g_diag[6] = af / as;
      if(g_diag[6] >= TF_ATR_EXPAND)
      {
         int d0 = (g_feat[2] != 0 ? g_feat[2] : (g_feat[0] != 0 ? g_feat[0] : 0));
         if(d0 != 0) g_feat[6] = d0;
      }
   }

   // 判据8：突破最近N根H1极值
   int ih = iHighest(_Symbol, PERIOD_H1, MODE_HIGH, TF_DONCHIAN, sh1 + 1);
   int il = iLowest (_Symbol, PERIOD_H1, MODE_LOW,  TF_DONCHIAN, sh1 + 1);
   if(ih >= 0)
   {
      double hh = iHigh(_Symbol, PERIOD_H1, ih);
      if(hh > 0.0 && c1 > hh) g_feat[7] = 1;
   }
   if(il >= 0)
   {
      double ll = iLow(_Symbol, PERIOD_H1, il);
      if(ll > 0.0 && c1 < ll) g_feat[7] = -1;
   }

   // 判据9：H1 EMA21/55/200 排列
   double e21h  = BufValue(g_h_ema21_h1, 0, sh1);
   double e200h = BufValue(g_h_ema200_h1, 0, sh1);
   if(e21h > 0.0 && ema55 > 0.0 && e200h > 0.0)
   {
      if(e21h > ema55 && ema55 > e200h)      g_feat[8] = 1;
      else if(e21h < ema55 && ema55 < e200h) g_feat[8] = -1;
   }

   // 判据10：实时拉伸
   if(atrm15 > 0.0 && e21m > 0.0 && price > 0.0)
   {
      double stretch = (price - e21m) / atrm15;
      g_diag[9] = stretch;
      if(MathAbs(stretch) >= 2.0)
         g_feat[9] = (stretch > 0.0 ? 1 : -1);
   }

   // 判据11：持续低回撤推进
   {
      double c0g = iClose(_Symbol, PERIOD_H1, sh1 + TF_GRIND_BARS);
      double hhg = -1.0, llg = 0.0;
      bool   okg = (c0g > 0.0);
      for(int i = sh1; okg && i < sh1 + TF_GRIND_BARS; i++)
      {
         double h = iHigh(_Symbol, PERIOD_H1, i);
         double l = iLow (_Symbol, PERIOD_H1, i);
         if(h <= 0.0 || l <= 0.0) { okg = false; break; }
         if(hhg < 0.0 || h > hhg) hhg = h;
         if(llg <= 0.0 || l < llg) llg = l;
      }
      if(okg)
      {
         double netg  = c1 - c0g;
         double dispg = MathAbs(netg) / atr;
         double maeg  = (netg > 0.0 ? (c0g - llg) : (hhg - c0g)) / atr;
         g_diag[10] = dispg; g_diag[11] = maeg;
         int gv = 0;
         for(int k = 3; k >= 1; k--)
         {
            double dmin = TF_GRIND_STEP + (k - 1) * 1.0;
            double mmax = 0.7 + (k - 1) * 0.2;
            if(dispg >= dmin && maeg <= mmax) { gv = k; break; }
         }
         if(gv > 0) g_feat[10] = (netg > 0.0 ? gv : -gv);
      }
   }

   // 判据12：实时直冲（现价 vs 2根M15前开盘）
   if(atrm15 > 0.0 && price > 0.0)
   {
      double o2 = iOpen(_Symbol, PERIOD_M15, sh15 + 2);
      if(o2 > 0.0) g_diag[12] = (price - o2) / atrm15;
      if(MathAbs(g_diag[12]) >= TF_FAST_NOW)
         g_feat[11] = (g_diag[12] > 0.0 ? 1 : -1);
   }

   // 判据13：M5前兆（现价偏离已收盘M5 EMA21）
   {
      double atrm5 = BufValue(g_h_atr_m5, 0, 1);
      double e21m5 = BufValue(g_h_ema21_m5, 0, 1);
      if(atrm5 > 0.0 && e21m5 > 0.0 && price > 0.0)
      {
         g_diag[13] = (price - e21m5) / atrm5;
         if(MathAbs(g_diag[13]) >= TF_M5_FRONT)
            g_feat[12] = (g_diag[13] > 0.0 ? 1 : -1);
      }
   }

   // 四大类加权（主线 v1.314：25/25/40/10）
   g_cat[0] = (g_feat[0] + g_feat[1] + g_feat[4] + g_feat[8]) * (25.0 / 4.0);
   g_cat[1] = (g_feat[3] + g_feat[5]) * (25.0 / 2.0);
   g_cat[2] = (g_feat[2] + g_feat[7] + g_feat[9] + g_feat[11] + g_feat[12]) * (40.0 / 5.0);
   g_cat[3] = (g_feat[6] + g_feat[10]) * (10.0 / 4.0);
   double tot = g_cat[0] + g_cat[1] + g_cat[2] + g_cat[3];
   g_score100 = tot;
   dir = (tot > 0.0 ? 1 : (tot < 0.0 ? -1 : 0));
   int score = (int)MathRound(MathAbs(tot) / 10.0);
   if(score > 10) score = 10;

   // 方向直判：实时推进与净分反向且够强 → 方向以实时为准
   if(g_feat[11] != 0 && MathAbs(g_diag[12]) >= TF_FAST_NOW)
   {
      dir = (g_diag[12] > 0.0 ? 1 : -1);
      score = MathMax(score, 2);
   }
   return score;
}

int TrendScore(int &dir)
{
   datetime now = TimeCurrent();
   if(g_sc_t == now) { dir = g_sc_dir; return g_sc_val; }

   int sc = 0; dir = 0;
   if(Bars(_Symbol, PERIOD_H1) > 260 && Bars(_Symbol, PERIOD_M15) > 60 && Bars(_Symbol, PERIOD_H4) > 60)
      sc = ComputeFeatures(1, 1, 1, BidP(), dir);

   // 实时直冲方向优先
   if(MathAbs(g_diag[12]) >= TF_FAST_NOW)
   {
      dir = (g_diag[12] > 0.0 ? 1 : -1);
      sc  = MathMax(sc, 2);
   }

   // 两路实时燃料升分（实时直冲 + M5前兆），达4×ATR直达8分
   if(dir != 0)
   {
      double rt = 0.0;
      if((g_diag[12] > 0.0 ? 1 : -1) == dir) rt = MathMax(rt, MathAbs(g_diag[12]));
      if((g_diag[13] > 0.0 ? 1 : -1) == dir) rt = MathMax(rt, MathAbs(g_diag[13]));
      int boost = 0;
      if(rt >= TF_RT_STOP)       boost = 8;
      else if(rt >= TF_RT_FIRST) boost = 6;
      else if(rt >= TF_RT_ADD)   boost = 5;
      if(boost > 8) boost = 8;
      if(boost > sc) sc = boost;
   }

   g_sc_t = now; g_sc_val = sc; g_sc_dir = dir;
   return sc;
}

//==================================================================
// 下单 / 平仓
//==================================================================
void CloseSideAll(const int side, const string reason)
{
   int closed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMineTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(trade.PositionClose(t)) closed++;
   }
   double pl = SideProfitMoney(side);
   double ref = (side == SIDE_BUY ? BidP() : AskP());
   // 纯顺势单边：平仓后两个方向都空仓，双锚点一起刷到现价
   //   价格须从现价重新走满首档间隔才开下一轮首单（不能每tick刷，否则顺行恒0永不首单）
   if(ResetAnchorOnFlat)
   {
      g_anchor[SIDE_BUY]  = BidP();
      g_anchor[SIDE_SELL] = AskP();
   }
   g_last_bar[side] = TimeCurrent();
   PrintFormat("【顺势·%s】%s：全平 %d 笔，兑现 %.2f 美分%s",
               (side == SIDE_BUY ? "多" : "空"), reason, closed, pl,
               (ResetAnchorOnFlat ? "，锚点已重置到当前价" : ""));
}

bool OpenOne(const int side, const double lots)
{
   bool ok = false;
   if(side == SIDE_BUY) ok = trade.Buy(lots, _Symbol, 0.0, 0.0, 0.0, "TrendFollow");
   else                 ok = trade.Sell(lots, _Symbol, 0.0, 0.0, 0.0, "TrendFollow");
   if(ok)
   {
      double ref = (side == SIDE_BUY ? BidP() : AskP());
      g_anchor[side] = ref;
      g_last_bar[side] = TimeCurrent();
      PrintFormat("【顺势·%s】%s %.2f 手 @ %.*f（锚点推进，篮 %d 笔 %.2f 手）",
                  (side == SIDE_BUY ? "多" : "空"),
                  (SideCount(side) <= 1 ? "锁仓首单" : "顺行加仓"),
                  lots, _Digits, ref, SideCount(side), SideLots(side));
   }
   return ok;
}

double FirstLots()
{
   int n = ArraySize(g_lots);
   return (n > 0 ? NormalizeLot(g_lots[0]) : NormalizeLot(0.01));
}

// 锁仓起步：挂上多空各开一笔（已有仓的那侧跳过）
void DoSeedBothSides()
{
   if(g_seeded) return;
   g_seeded = true;
   double first = FirstLots();
   if(SideCount(SIDE_BUY) == 0)  OpenOne(SIDE_BUY, first);
   if(SideCount(SIDE_SELL) == 0) OpenOne(SIDE_SELL, first);
}

// v1.02 双向保底：任何清仓(止盈/止损/平逆势)导致某方向0笔时，立刻补一笔首单(锚点=当前价)
void EnsureBothSidesMinOne()
{
   if(!EnsureMinOne) return;
   double first = FirstLots();
   if(SideCount(SIDE_BUY)  == 0) OpenOne(SIDE_BUY,  first);
   if(SideCount(SIDE_SELL) == 0) OpenOne(SIDE_SELL, first);
}

// 单边分数达标 → 只平逆势侧；平后该侧停开，分数回落并确认后恢复
void CheckOneSideStop()
{
   if(!EnableOneSideStop) return;
   int sc = 0, dir = 0;
   sc = TrendScore(dir);
   if(dir == 0 || sc < OneSideStopScore)
   {
      g_oss_since = 0;
      return;
   }
   if(OneSideStopHoldSec > 0)
   {
      if(g_oss_since == 0) { g_oss_since = TimeCurrent(); return; }
      if(TimeCurrent() - g_oss_since < OneSideStopHoldSec) return;
   }
   int adverse = (dir > 0 ? SIDE_SELL : SIDE_BUY);   // 逆势侧
   // v1.02 保底单豁免：逆势侧仅剩保底1笔时不平(防"平了补、补了平"死循环)；有多笔加仓单才全平
   if(SideCount(adverse) <= 1) return;
   if(SideCount(adverse) > 0)
   {
      CloseSideAll(adverse, StringFormat("单边平逆势 分数%d≥%d 方向%s",
                   sc, (int)OneSideStopScore, (dir > 0 ? "上涨" : "下跌")));
      g_stopped_side[adverse] = TimeCurrent();
      g_resume_since[adverse] = 0;
   }
}

// 逆势侧停开检查：被平后须满足「分数回落+持续确认」或「冷却时间到」才放行
bool SideStopped(const int side)
{
   if(g_stopped_side[side] == 0) return false;
   int sc = 0, dir = 0;
   sc = TrendScore(dir);
   bool resumed = false;
   if(sc < OneSideResumeScore)
   {
      if(g_resume_since[side] == 0) g_resume_since[side] = TimeCurrent();
      if(TimeCurrent() - g_resume_since[side] >= OneSideResumeHoldSec) resumed = true;
   }
   else g_resume_since[side] = 0;
   if(OneSideCoolSec > 0 && TimeCurrent() - g_stopped_side[side] >= OneSideCoolSec) resumed = true;
   if(resumed)
   {
      g_stopped_side[side] = 0;
      g_resume_since[side] = 0;
      PrintFormat("【顺势·%s】单边停开解除：分数%d<%g 已持续确认 / 冷却到，恢复可开",
                  (side == SIDE_BUY ? "多" : "空"), sc, OneSideResumeScore);
      return false;
   }
   return true;
}

void ProcessSide(const int side)
{
   if(SideStopped(side)) return;

   // 纯顺势单边持仓：反向有仓时不开本方向（有多不开空 / 有空不开多）
   int other = (side == SIDE_BUY ? SIDE_SELL : SIDE_BUY);
   if(SideCount(other) > 0) return;

   int cnt  = SideCount(side);
   double pl = SideProfitMoney(side);

   if(cnt > 0)
   {
      // 反向止损：行情反转，价格从持仓均价逆向走满 ReverseStopPts 点 → 整方向全平
      //   用均价而非锚点：加仓后均价随顺势抬高，能真实反映整篮子的反转幅度
      if(ReverseStopPts > 0)
      {
         double avg = SideAvgPrice(side);
         if(avg > 0.0)
         {
            double adverse = (side == SIDE_BUY ? (avg - BidP()) : (AskP() - avg)) / _Point;
            if(adverse >= ReverseStopPts)
            {
               CloseSideAll(side, StringFormat("反向止损 均价逆向%.0f点≥%d点", adverse, ReverseStopPts));
               return;
            }
         }
      }
      if(pl >= TargetProfitCentsV4)
      {
         CloseSideAll(side, StringFormat("篮子止盈 浮盈%.2f美分≥固定目标%.0f美分", pl, TargetProfitCentsV4));
         return;
      }
      if(StopLossCentsPerSide > 0.0 && pl <= -StopLossCentsPerSide)
      {
         CloseSideAll(side, StringFormat("篮子止损 浮亏%.2f≤-%.2f美分", pl, StopLossCentsPerSide));
         return;
      }
   }

   if(MaxTotalLots > 0.0)
   {
      double total = SideLots(SIDE_BUY) + SideLots(SIDE_SELL);
      if(total >= MaxTotalLots) return;
   }

   double gap = GapForCount(cnt);
   if(FavorablePoints(side) < gap) return;

   if(MaxOrdersPerSide > 0 && cnt >= MaxOrdersPerSide) return;

   int n = ArraySize(g_lots);
   if(n <= 0) return;
   int idx = cnt;
   if(idx >= n) idx = n - 1;
   double nextLots = NormalizeLot(g_lots[idx]);
   if(nextLots <= 0.0) return;

   if(MaxTotalLots > 0.0)
   {
      double room = MaxTotalLots - (SideLots(SIDE_BUY) + SideLots(SIDE_SELL));
      double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
      if(step <= 0.0) step = 0.01;
      if(room <= 0.0) return;
      if(nextLots > room) nextLots = MathFloor(room / step + 1e-8) * step;
      if(nextLots < SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN)) return;
   }

   OpenOne(side, nextLots);
}

//==================================================================
// 图表止盈指引线（仅显示，不改金额止盈逻辑）
//==================================================================
void DrawTpGuide(const int side, const string name, const color clr, const string label)
{
   int cnt = SideCount(side);
   double lots = SideLots(side);
   if(cnt <= 0 || lots <= 0.0)
   {
      if(ObjectFind(0, name) >= 0) ObjectDelete(0, name);
      return;
   }
   double avg = SideAvgPrice(side);
   // 1手=1盎司：价格变动 $1 × 手数 = 盈亏 $1；赚 target 需变动 target/lots 美元
   double tp = (side == SIDE_BUY) ? (avg + TargetProfitCentsV4 / 100.0 / lots)
                                  : (avg - TargetProfitCentsV4 / 100.0 / lots);
   tp = NormalizeDouble(tp, _Digits);

   int    secs = PeriodSeconds(PERIOD_CURRENT);
   if(secs <= 0) secs = 60;
   // 与主线同法：用屏幕可见区域坐标换算时间，确保线一定画在当前可见图表上
   int      sub = 0;
   double   ppx = 0.0;
   int      lx  = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int      rx  = lx;
   datetime t_left = 0, t_right = 0;
   if(lx <= 0) lx = 800;
   if(!ChartXYToTimePrice(0, (int)(lx * 0.15), 6, sub, t_left, ppx) || t_left <= 0)
   {
      datetime b0 = iTime(_Symbol, PERIOD_CURRENT, 0);
      if(b0 <= 0) b0 = TimeCurrent();
      t_left = b0 - (datetime)((long)40 * secs);
   }
   if(!ChartXYToTimePrice(0, (int)(lx * 0.92), 6, sub, t_right, ppx) || t_right <= 0)
      t_right = t_left + (datetime)((long)3 * secs);
   if(t_right <= t_left) t_right = t_left + (datetime)((long)3 * secs);

   if(ObjectFind(0, name) >= 0 && ObjectGetInteger(0, name, OBJPROP_TYPE) != OBJ_TREND)
      ObjectDelete(0, name);
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_TREND, 0, t_left, tp, t_right, tp);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetString(0, name, OBJPROP_TEXT, label);
   }
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DASH);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, true);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, name, OBJPROP_TIME, 0, t_left);
   ObjectSetInteger(0, name, OBJPROP_TIME, 1, t_right);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, tp);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 1, tp);
}

void UpdateTpGuideLines()
{
   if(!ShowTpGuideLine)
   {
      ObjectDelete(0, "TF_TP_BUY");
      ObjectDelete(0, "TF_TP_SELL");
      return;
   }
   DrawTpGuide(SIDE_BUY,  "TF_TP_BUY",  CLR_UP,   "多单止盈指引");
   DrawTpGuide(SIDE_SELL, "TF_TP_SELL", CLR_DOWN, "空单止盈指引");
}

//==================================================================
// 仿主线深色面板（含分隔指引线）
//==================================================================
void UI_Rect(const string name, const int x, const int y, const int w, const int h, const color bg)
{
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_COLOR, CLR_LINE);
}

void UI_Label(const string name, const int x, const int y, const string text,
              const color clr, const int size)
{
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetString(0, name, OBJPROP_FONT, "Microsoft YaHei");
   }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
}

void PanelUpdate()
{
   if(!ShowPanel)
   {
      for(int i = 0; i < 20; i++)
      {
         ObjectDelete(0, "TF_R" + IntegerToString(i));
         ObjectDelete(0, "TF_SP" + IntegerToString(i));
      }
      ObjectDelete(0, "TF_BG");
      return;
   }

   string t[3];
   color  c[3];
   int    f[3];
   bool   sp[3];

   int cb = SideCount(SIDE_BUY), cs = SideCount(SIDE_SELL);
   double lb = SideLots(SIDE_BUY), ls = SideLots(SIDE_SELL);
   double pb = SideProfitMoney(SIDE_BUY), ps = SideProfitMoney(SIDE_SELL);
   double fb = FavorablePoints(SIDE_BUY), fs = FavorablePoints(SIDE_SELL);
   string stopB = (g_stopped_side[SIDE_BUY]  > 0 ? " [停开中]" : "");
   string stopS = (g_stopped_side[SIDE_SELL] > 0 ? " [停开中]" : "");

   t[0] = StringFormat("多  %d笔 %.2f手  浮盈%+.2f美分  锚%.*f  顺行%.0f/%.0f点%s",
                       cb, lb, pb, _Digits, g_anchor[SIDE_BUY], fb, GapForCount(cb), stopB);
   c[0] = CLR_UP; f[0] = 14; sp[0] = false;
   t[1] = StringFormat("空  %d笔 %.2f手  浮盈%+.2f美分  锚%.*f  顺行%.0f/%.0f点%s",
                       cs, ls, ps, _Digits, g_anchor[SIDE_SELL], fs, GapForCount(cs), stopS);
   c[1] = CLR_DOWN; f[1] = 14; sp[1] = false;

   double todayPnl = TodayRealizedPnL();
   int    ti = (int)MathFloor(MathAbs(todayPnl) + 0.5);
   string todayTxt = (todayPnl < 0 ? "-" : "+") + IntegerToString(ti) + " 美分";
   t[2] = "今日已落袋 " + todayTxt + "  (北京" + IntegerToString(TodayCutHour) + "点切日)";
   c[2] = (todayPnl < 0 ? CLR_UP : CLR_TEXT); f[2] = 12; sp[2] = false;

   // 自适应：宽度按实际文字像素测量，高度按行数求和，整体约束在图表可视区
   // OBJ_LABEL 字号按磅值且经系统DPI缩放，TextGetSize 按像素测，直接用会少算近一倍 → 文字越出背景
   int W = 0;
   for(int i = 0; i < 3; i++)
   {
      if(sp[i]) continue;
      TextSetFont("Microsoft YaHei", f[i], 0);
      uint tw = 0, th = 0;
      if(TextGetSize(t[i], tw, th) > 0 && (int)tw > W) W = (int)tw;
   }
   W = (int)MathCeil(W * 2.0) + 48;
   if(W < 320) W = 320;
   int chartW = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int chartH = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   if(chartW <= 0) chartW = 800;
   if(chartH <= 0) chartH = 600;
   if(W > chartW - 16) W = chartW - 16;
   if(W < 160) W = 160;

   // 窄图表/超高DPI兜底：仍可能超宽时逐字截断加省略号，保证文字不越出背景
   int maxText = W - 32;
   for(int i = 0; i < 3; i++)
   {
      if(sp[i]) continue;
      TextSetFont("Microsoft YaHei", f[i], 0);
      uint twx = 0, thx = 0;
      TextGetSize(t[i], twx, thx);
      while((int)twx * 2 > maxText && StringLen(t[i]) > 3)
      {
         t[i] = StringSubstr(t[i], 0, StringLen(t[i]) - 2) + "…";
         twx = 0; thx = 0;
         TextGetSize(t[i], twx, thx);
      }
   }

   int H = 16;
   for(int i = 0; i < 3; i++) H += (sp[i] ? 10 : 34);
   if(H > chartH - 16) H = chartH - 16;

   int px = PanelX, py = PanelY;
   if(px < 0) px = 0;
   if(py < 0) py = 0;
   if(px + W > chartW) px = chartW - W;
   if(py + H > chartH) py = chartH - H;
   if(px < 0) px = 0;
   if(py < 0) py = 0;

   UI_Rect("TF_BG", px, py, W, H, CLR_BG);

   int cy = py + 8;
   for(int i = 0; i < 3; i++)
   {
      if(sp[i])
      {
         UI_Rect("TF_SP" + IntegerToString(i), px + 8, cy + 4, W - 16, 1, CLR_LINE);
         ObjectDelete(0, "TF_R" + IntegerToString(i));
         cy += 10;
      }
      else
      {
         UI_Label("TF_R" + IntegerToString(i), px + 10, cy, t[i], c[i], f[i]);
         ObjectDelete(0, "TF_SP" + IntegerToString(i));
         cy += 34;
      }
   }
}

//==================================================================
// 事件
//==================================================================
int OnInit()
{
   if(!ParseLots()) return INIT_FAILED;
   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(SlippagePoints);

   double ref = BidP();
   g_anchor[SIDE_BUY]  = ref;
   g_anchor[SIDE_SELL] = ref;
   g_last_bar[0] = 0; g_last_bar[1] = 0;
   g_seeded = false;
   g_oss_since = 0;
   g_stopped_side[0] = 0; g_stopped_side[1] = 0;
   g_resume_since[0] = 0; g_resume_since[1] = 0;

   // 重挂时已有持仓：锚点接到该方向最近一单开仓价
   for(int s = 0; s < 2; s++)
   {
      int side = (s == 0 ? SIDE_BUY : SIDE_SELL);
      datetime best = 0;
      double px = ref;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !IsMineTicket(t)) continue;
         if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
         datetime tm = (datetime)PositionGetInteger(POSITION_TIME);
         if(tm >= best) { best = tm; px = PositionGetDouble(POSITION_PRICE_OPEN); }
      }
      if(best > 0) g_anchor[side] = px;
   }
   if(SideCount(SIDE_BUY) > 0 || SideCount(SIDE_SELL) > 0) g_seeded = true;

   // 评分引擎句柄
   g_h_adx_h1    = iADX(_Symbol, PERIOD_H1, 14);
   g_h_adx_m15   = iADX(_Symbol, PERIOD_M15, 14);
   g_h_ema55     = iMA(_Symbol, PERIOD_H1, 55, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema21_h1  = iMA(_Symbol, PERIOD_H1, 21, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema200_h1 = iMA(_Symbol, PERIOD_H1, 200, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema21_m   = iMA(_Symbol, PERIOD_M15, 21, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema55_m   = iMA(_Symbol, PERIOD_M15, 55, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema50_h4  = iMA(_Symbol, PERIOD_H4, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_h_atr       = iATR(_Symbol, PERIOD_H1, 14);
   g_h_atr_fast  = iATR(_Symbol, PERIOD_H1, 5);
   g_h_atr_slow  = iATR(_Symbol, PERIOD_H1, 20);
   g_h_atr_h4    = iATR(_Symbol, PERIOD_H4, 14);
   g_h_atr_m15   = iATR(_Symbol, PERIOD_M15, 14);
   g_h_atr_m5    = iATR(_Symbol, PERIOD_M5, 14);
   g_h_ema21_m5  = iMA(_Symbol, PERIOD_M5, 21, 0, MODE_EMA, PRICE_CLOSE);
   if(g_h_adx_h1 == INVALID_HANDLE || g_h_atr == INVALID_HANDLE ||
      g_h_adx_m15 == INVALID_HANDLE || g_h_atr_m15 == INVALID_HANDLE)
   {
      Print("顺势追击v1.02 初始化失败：指标句柄创建失败");
      return INIT_FAILED;
   }

   PrintFormat("顺势追击v1.02 初始化：魔术号%d 纯顺势单边持仓(有多不开空/有空不开多) 平仓双锚点重置 间隔%.0f/%.0f/%.0f点 止盈固定%.0f美分 反向止损均价%d点 今日已落袋随主线 阶梯%d档",
               MagicNumber, Gap1Pts, Gap2Pts, Gap3Pts,
               TargetProfitCentsV4, ReverseStopPts, ArraySize(g_lots));
   return INIT_SUCCEEDED;
}

bool ParseLots()
{
   string arr[];
   int n = StringSplit(LotsList, ',', arr);
   if(n <= 0) return false;
   ArrayResize(g_lots, n);
   for(int i = 0; i < n; i++)
      g_lots[i] = NormalizeLot(StringToDouble(arr[i]));
   return true;
}

void OnTick()
{
   ProcessSide(SIDE_BUY);
   ProcessSide(SIDE_SELL);

   // 每60秒打印一次空仓诊断，便于确认锚点与顺行点数是否正常推进
   static datetime last_diag = 0;
   if(TimeCurrent() - last_diag >= 60)
   {
      last_diag = TimeCurrent();
      if(SideCount(SIDE_BUY) == 0 && SideCount(SIDE_SELL) == 0)
         PrintFormat("【顺势·诊断】空仓 多顺行%.0f/%.0f点(锚%.2f) 空顺行%.0f/%.0f点(锚%.2f)",
                     FavorablePoints(SIDE_BUY), Gap1Pts, g_anchor[SIDE_BUY],
                     FavorablePoints(SIDE_SELL), Gap1Pts, g_anchor[SIDE_SELL]);
   }
   UpdateTpGuideLines();
   PanelUpdate();
}

// 图表缩放/窗口尺寸变化时立即重算面板宽高与位置
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_CHART_CHANGE) PanelUpdate();
}

void OnDeinit(const int reason)
{
   ObjectsDeleteAll(0, "TF_");
}
