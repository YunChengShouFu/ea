//+------------------------------------------------------------------+
//|                                       GoldTrend_Follow_v1.00.mq5  |
//|  顺势追击 EA：涨了继续买涨 / 跌了继续买跌，篮子盈利10美分即平     |
//|  独立于 GoldGrid_Pro_v1.11（逆势网格），不共用持仓、不共用魔术号  |
//+------------------------------------------------------------------+
#property copyright "GGR"
#property version   "1.00"
#property description "顺势追击:价格顺行加点加仓(涨了买涨/跌了买跌),多空独立各自追,手数阶梯(0.01×7/0.02×4/0.05×2...)递加,加仓间隔主线100/200/500点;篮子浮盈达固定$0.10(10美分,与手数无关)整方向全平;可选单边止损与总手数上限"

#include <Trade/Trade.mqh>
CTrade trade;

#define SIDE_BUY   0
#define SIDE_SELL  1

//==================================================================
// 参数
//==================================================================
input group "===== 顺势追击 · 下单 ====="
// 加仓间隔沿用主线单数阶梯：第1~15笔100点 / 16~20笔200点 / 21笔起500点（按该侧已持笔数分档）
input double Gap1Pts            = 100.0;  // 第1~15笔加仓间隔(点)
input double Gap2Pts            = 200.0;  // 第16~20笔加仓间隔(点)
input double Gap3Pts            = 500.0;  // 第21笔起加仓间隔(点)
input string LotsList           = "0.01,0.01,0.01,0.01,0.01,0.01,0.01,0.02,0.02,0.02,0.02,0.05,0.05,0.06,0.06,0.07,0.07,0.08,0.08,0.09,0.1,0.15,0.19,0.23,0.26,0.29,0.3,0.35,0.4,0.5,0.6,0.7,0.8,0.9,1.0,1.0,1.0,1.0"; // 手数递加阶梯（主线序列：0.01×7 / 0.02×4 / 0.05×2...，第N笔取第N档）
input int    MaxOrdersPerSide   = 38;     // 单边最大笔数（38=阶梯铺满；0=不限）
input long   MagicNumber        = 998;    // 魔术号（独立于主线999，防两EA互相管理持仓）
input bool   ManageAllMagics    = false;  // false=只管本魔术号(推荐,与主线隔离)；true=本品种所有单都管
input int    SlippagePoints     = 30;     // 允许滑点（点）

input group "===== 止盈（篮子合计 · 固定10美分） ====="
input double TargetProfitUSD    = 0.10;   // 篮子止盈金额(美元,固定)：0.10=10美分。某方向持仓合计浮盈≥此值即整方向全平，与手数无关
                                          // 依据：XAUUSD.c 1手=1盎司、100点=$1；0.01手顺行1000点=$0.10，故100点加仓间隔下能连加数笔才到止盈
input bool   IncludeSwapInTP    = true;   // 止盈浮盈是否计入库存费（true=含，口径同主线）

input group "===== 保护（可选） ====="
input double StopLossUSDPerSide = 0.0;    // 单边篮子浮亏达此金额(美元)→全平该方向并重置锚点；0=关
input double MaxTotalLots       = 0.0;    // 两方向合计手数上限；0=不限（交给保证金）
input bool   ResetAnchorOnFlat  = true;   // 篮子平完后锚点重置到当前价（true=重新累计顺行才开；false=保留旧锚点）

//==================================================================
// 全局状态
//==================================================================
double g_anchor[2];      // [SIDE_BUY/SIDE_SELL] 各方向加仓锚点价
double g_lots[];         // 解析后的手数阶梯
datetime g_last_bar[2];  // 各方向最近一次动作时间（日志/防同tick重复）

double BidP() { return SymbolInfoDouble(_Symbol, SYMBOL_BID); }
double AskP() { return SymbolInfoDouble(_Symbol, SYMBOL_ASK); }
int    DirOf(const int side) { return (side == SIDE_BUY ? 1 : -1); }
bool   ParseLots();   // 前置声明（定义在 OnInit 之后）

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

// 顺行点数：多单 bid-锚点、空单 锚点-ask（正=对持仓有利）
double FavorablePoints(const int side)
{
   double ref = (side == SIDE_BUY ? BidP() : AskP());
   return (ref - g_anchor[side]) * DirOf(side) / _Point;
}

// 加仓间隔（主线单数阶梯）：入参 cnt=该侧已持笔数，返回「下一笔」该顺行多少点才加
double GapForCount(const int cnt)
{
   int next = cnt + 1;                     // 下一笔的序号
   if(next <= 15) return Gap1Pts;          // 第1~15笔 100点
   if(next <= 20) return Gap2Pts;          // 第16~20笔 200点
   return Gap3Pts;                         // 第21笔起 500点
}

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
   if(ResetAnchorOnFlat) g_anchor[side] = ref;
   g_last_bar[side] = TimeCurrent();
   PrintFormat("【顺势·%s】%s：全平 %d 笔，兑现 %.2f 美元%s",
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
      g_anchor[side] = ref;                       // 锚点推进到本次开仓价
      g_last_bar[side] = TimeCurrent();
      PrintFormat("【顺势·%s】顺行加仓 %.2f 手 @ %.*f（锚点推进，篮 %d 笔 %.2f 手）",
                  (side == SIDE_BUY ? "多" : "空"), lots, _Digits, ref,
                  SideCount(side), SideLots(side));
   }
   return ok;
}

void ProcessSide(const int side)
{
   int cnt  = SideCount(side);
   double lots = SideLots(side);
   double pl = SideProfitMoney(side);

   // 已有仓：先判止盈 / 止损（任一触发全平该方向）
   if(cnt > 0)
   {
      if(pl >= TargetProfitUSD)
      {
         CloseSideAll(side, StringFormat("篮子止盈 浮盈%.2f≥固定目标$%.2f(10美分)", pl, TargetProfitUSD));
         return;
      }
      if(StopLossUSDPerSide > 0.0 && pl <= -StopLossUSDPerSide)
      {
         CloseSideAll(side, StringFormat("篮子止损 浮亏%.2f≤-%.2f", pl, StopLossUSDPerSide));
         return;
      }
   }

   // 总手数上限（两方向合计）
   if(MaxTotalLots > 0.0)
   {
      double total = SideLots(SIDE_BUY) + SideLots(SIDE_SELL);
      if(total >= MaxTotalLots) return;
   }

   // 顺行加仓 / 首单（间隔按主线单数阶梯分档）
   double gap = GapForCount(cnt);
   if(FavorablePoints(side) < gap) return;

   // 笔数上限
   if(MaxOrdersPerSide > 0 && cnt >= MaxOrdersPerSide) return;

   // 取阶梯手数：第 cnt 笔（0-based）→ g_lots[cnt]，铺满则取最后一档
   int n = ArraySize(g_lots);
   if(n <= 0) return;
   int idx = cnt;
   if(idx >= n) idx = n - 1;
   double nextLots = NormalizeLot(g_lots[idx]);
   if(nextLots <= 0.0) return;

   // 总上限收口：剩余空间不足则按剩余空间开（向下取整到手数步长）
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

void UpdatePanel()
{
   string txt = "=== 顺势追击 v1.00 ===\n";
   for(int s = 0; s < 2; s++)
   {
      int side = (s == 0 ? SIDE_BUY : SIDE_SELL);
      int cnt = SideCount(side);
      double lots = SideLots(side);
      double pl = SideProfitMoney(side);
      double fav = FavorablePoints(side);
      double gap = GapForCount(cnt);
      txt += StringFormat("%s：%d笔 %.2f手  浮盈%+.2f/$%.2f  锚点%.*f  顺行%.0f/%.0f点\n",
                          (side == SIDE_BUY ? "多" : "空"), cnt, lots, pl, TargetProfitUSD,
                          _Digits, g_anchor[side], fav, gap);
   }
   txt += StringFormat("止盈 固定$%.2f(10美分) · 间隔 %.0f/%.0f/%.0f点(1-15/16-20/21+) · 阶梯%d档 · 止损%s · 总上限%s",
                       TargetProfitUSD, Gap1Pts, Gap2Pts, Gap3Pts, ArraySize(g_lots),
                       (StopLossUSDPerSide > 0.0 ? StringFormat("$%.2f", StopLossUSDPerSide) : "关"),
                       (MaxTotalLots > 0.0 ? StringFormat("%.2f手", MaxTotalLots) : "不限"));
   Comment(txt);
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

   // 若重挂时已有持仓，把锚点接到该方向最近一单的开仓价，避免重挂后立刻乱加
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

   PrintFormat("顺势追击v1.00 初始化：魔术号%d(与主线999隔离) 加仓间隔%.0f/%.0f/%.0f点(1-15/16-20/21+) 篮子止盈固定$%.2f(10美分,与手数无关) 阶梯%d档 单边上限%d笔",
               MagicNumber, Gap1Pts, Gap2Pts, Gap3Pts, TargetProfitUSD, ArraySize(g_lots), MaxOrdersPerSide);
   return INIT_SUCCEEDED;
}

bool ParseLots()
{
   string arr[];
   int n = StringSplit(LotsList, ',', arr);
   if(n <= 0) return false;
   ArrayResize(g_lots, n);
   for(int i = 0; i < n; i++)
      g_lots[i] = NormalizeLot(StringToDouble(arr[i]));   // StringToDouble 自动跳过前后空格
   return true;
}

void OnTick()
{
   ProcessSide(SIDE_BUY);
   ProcessSide(SIDE_SELL);
   UpdatePanel();
}

void OnDeinit(const int reason)
{
   Comment("");
}
