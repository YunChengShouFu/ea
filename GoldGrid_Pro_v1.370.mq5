//+------------------------------------------------------------------+
//|                                      GoldGrid_Pro_v1.370.mq5     |
//|  双向网格引擎（对齐参考 EA）：手数阶梯 / 统一止盈线 / 平完即重开   |
//|  v1.10：大单边预测器（10 判据多周期打分）→ 认出来就双向停单       |
//+------------------------------------------------------------------+
#property copyright "GGR"
#property version   "1.370"
#property description "v1.370 治本:★锁手数跟随被套网格实际手数,消除结构性亏本金。根因(GG_v1369_diag日志实锤):旧版每笔★锁固定0.2手×20=4手,而被套网格20笔累计仅约0.85手,反向敞口错配约5倍;行情回头时被套侧解套赚的远不够覆盖反向锁亏,trim平锁兑现实亏。现在每笔★锁手数=被套侧网格当前总手数(SideLots)/目标锁笔数,锁侧总手数≈网格总手数,方向相反金额对等,净额只剩点差库存费。新增LockLotFollowGrid()用于首次锁定+补开两处,均不再用固定0.2。保留v1.369全部:撤销连锁回退一笔一笔节奏/盈利闸(对冲整组严格>0才动手)/trim无条件对齐数量/40笔上限/面板★锁行网格对照。配对顺序(0.08→0.01,0.09最后)/账户快照唯一真相源/只锁被套侧/0.09线/三保护开关不动/无自动止损"

#include <Trade\Trade.mqh>

//==================================================================
// 输入参数
//==================================================================
input group "===== 基础设置 ====="
input double InitialLots        = 0.01;          // 首单手数
input long   MagicNumberV2       = 999;           // v1.260 魔术号默认改999（V2强制重置图表旧值20261202；仅用于标记新单）
input bool   ManageAllMagics    = true;          // 认所有单：true=本品种全部持仓都管（手动单/别的EA的单也算）
input string OrderComment       = "GoldGridPro"; // 订单注释
input int    SlippagePoints     = 30;            // 允许滑点（点）
input int    MaxPositionsPerSideV6 = 1000000;      // v1.313 取消笔数上限：1000000=实质无限(不能设0,否则CountPositions>=0恒真全拦死)；V6强制刷新图表旧值100
input int    L2MaxCount          = 0;            // 第二层：单边笔数上限（0=不限）
// v1.201：二层独立的 M5 动量预测(L2UseHaltDir/L2DirBars/L2DirDispAtr)已删除——二层改走一层全套趋势闸
input double L2GapPoints         = 100.0;        // 第二层：固定加仓间隔（点）
input int    FastStopMinScoreV2    = 30;           // M15直冲急停：最低总分 0-100（30=3/10；v1.244由50降30=快线早一档M15放行；0=不校验；加V2强制刷新图表旧值）
// --- 实时强信号升分：收盘判据滞后时，把回撤转向/慢趋势/秒级急冲/实时直冲/M5前兆的幅度折算进大单边评分 ---
// v1.314 第一刀：解实时封顶 6→8 + 新增强实时直达 8 分止损档。
//   关键：原来升分档位最高只有 6（RtBoostFirstAtr），封顶改 8 也够不到 8 分止损线，
//   故必须新增 RtBoostStopAtrV2 档直接给 8 分，才能秒级触发大行情全平、不再等收盘 K 线。
input bool   EnableRealtimeBoost  = true;         // 实时强信号升分（默认开）：强行情不再只判 2-3 分
input int    RealtimeBoostCapV2   = 8;            // v1.314 升分封顶6→8（换后缀V2强制刷新图表旧值6）；需配合RtBoostStopAtrV2才有8分档
input double RtBoostAddAtr        = 2.0;          // 实时强度≥该×ATR → 至少 5 分（停逆势加仓）
input double RtBoostFirstAtr      = 3.0;          // 实时强度≥该×ATR → 至少 6 分（停逆势首单+加仓）
input double RtBoostStopAtrV2     = 6.0;          // v1.319 快信号门槛：4.0→6.0（换后缀V2强制刷新图表旧值4）。秒级急冲/实时直冲/M5前兆≥该×ATR → 至少8分；调大治急拉误报
input double RtBoostSlowStopAtrV1 = 4.0;          // v1.320 慢信号门槛（快慢分档新增）：慢趋势位移/回撤转向≥该×ATR → 至少8分平逆势；保持4.0让慢单边判得出来，与快信号6.0分开
// v1.314 第三刀：M5 前兆判据——现价偏离已收盘 M5 EMA21 达阈值即预警，比 H4/H1/M15 收盘判据早
input bool   EnableM5FrontV1      = true;         // v1.314 M5前兆判据开关（默认开；关=退回旧评分结构）
input double M5FrontAtrMultV1     = 2.0;          // v1.314 M5前兆门槛：现价偏离M5 EMA21≥该×M5 ATR（越小越早、过小震荡误报）
// v1.316 稳健方向：上涨途中回调不再被现价瞬时判据翻成下跌、也不再因回调误触发8分全平
input bool   EnableStableDirV1        = true;     // v1.316 稳健方向总开关（关=退回v1.315：现价瞬时回撤即可翻方向）
input double StableDirRevConfirmAtrV1 = 2.5;      // v1.316 实时判据反向翻转已明确收盘方向所需幅度(×ATR；低于此值只升分拦逆势、不改方向，防回调误判全平)
// ===== v1.330 实时方向闸：绕过收盘判据，直接用实时直冲(g_diag[12])定方向，按单数放行/拦截 =====
input bool   EnableRtSideGateV1      = true;      // v1.330 实时方向闸总开关（开=实时趋势由直冲定；关=退回v1.329纯收盘判据）
input double RtSideGateAtrV1         = 1.2;       // v1.330 实时方向门槛：|实时直冲|≥该×ATR 才算单边（与FastNowAtrMultV2同口径；小=更灵敏、误报多）
input int    RtSideGateConfirmSecV1  = 5;         // v1.330 实时方向翻转确认秒数（连续同向满N秒才认，防边缘抖动误翻；0=立即）
input int    RtSideGateMaxCountV1    = 10;        // v1.330 实时顺势侧单数上限：<该值放行开仓、≥该值停开（用户"单数小于10就下、大于10不下"）
// ===== v1.332 手数封顶0.1 + 间隔按手数封顶切换（用户2026-12-16：单笔手数<0.1照原密集分档铺,到0.1封顶后才每笔隔固定点[v1.334起1000点];深套同样封顶0.1）=====
input bool   EnableFlatLotGapV1      = true;       // v1.332 总开关：开=单笔手数封顶MaxNormalLotV1+间隔按手数封顶切换(手数<0.1用原密集分档,到0.1才FixedGapPtsV2);关=退回v1.330原38档阶梯+递增间隔
input double MaxNormalLotV1          = 0.1;        // v1.332 单笔手数封顶(手)：正常网格/深套反推手数一律钳到该值;阶梯铺满后继续以该手数加,直到12手单边硬顶。间隔切换点=下一笔手数达此值
input double FixedGapPtsV2           = 1000.0;     // v1.334 封顶后固定加仓间隔(点):由v1.332的2500改1000(参数名V2强制图表加载新默认值,防旧值2500残留);仅当下一笔手数达MaxNormalLotV1封顶才用(1000点≈10美元);手数没到0.1照密集分档100/200/递增
// v1.315 用 v1.314 的预测分数调加仓节奏：分数越高→逆势侧加仓间隔越大（少铺单、慢摊平），顺势侧照常、不动手数结构。
input bool   EnablePredictGapV1      = true;      // v1.315 预测分数调加仓间隔总开关（默认开；关=加仓间隔退回纯笔数阶梯）
input double PredictGapStartScoreV1  = 4.0;       // v1.315 分数达到该值开始拉大间隔（<此值倍率1.0不变；越低越早介入）
input double PredictGapFullScoreV1   = 9.0;       // v1.315 分数到该值达到最大倍率（中间线性插值；须>起点）
input double PredictGapMaxMultV1     = 3.0;       // v1.315 最大间隔倍率（9分时间隔×3；越大越慢铺单、越不易被套但也更难摊平）
// v1.261 短周期方向翻转：修「H4背景把权威方向锁死在涨、但M15持续净跌→多单当顺势加到满仓」。
//   用已收盘 M15 的累计净推进+路径效率+确认秒数，直接翻权威方向（早、且不依赖 g_slow_dir 的30秒时序）。
input bool   EnableShortFlipV1    = true;         // v1.261 短周期方向翻转总开关（关=退回旧方向裁决；V1重置图表旧值）
input int    ShortFlipBarsV1      = 5;            // 回看已收盘 M15 根数（5根=1h15；越小越早）
input double ShortFlipDispAtrV1   = 0.8;          // 净推进门槛×ATR（0.8=有苗头就翻；过大会判晚，过小震荡误翻）
input double ShortFlipEffMinV1    = 0.5;          // 路径效率下限（净位移/总路程，过滤来回震荡）
input double ShortFlipRevAtrV1    = 0.5;          // 最近一根反向实体≥该×ATR 则不翻（防刚转向假翻转；0=关此保护）
input int    ShortFlipConfirmSecV1= 20;           // 新方向持续确认秒数（防边缘抖动来回翻；0=立即）
input int    ShortFlipMinScoreV1  = 4;            // 翻转时分数打底到该值（4=拦逆势加仓；0=只翻方向不打底）
input double ThEffFloor          = 0.15;         // 趋势健康度：路径效率低于此值按震荡处理，不判趋势

input group "===== 手数阶梯（对齐参考EA 38档） ====="
input string CustomLotsList     = "0.01,0.01,0.01,0.01,0.01,0.01,0.02,0.02,0.02,0.02,0.05,0.05,0.06,0.06,0.07,0.07,0.08,0.08,0.09,0.1,0.15,0.19,0.23,0.26,0.29,0.3,0.35,0.4,0.5,0.6,0.7,0.8,0.9,1.0,1.0,1.0,1.0,1.0"; // 逐笔手数列表（第1笔取第1个）
input double MaxLotsPerSideV4     = 100.0;         // v1.281 单边累计手数上限100手（V4强制重置图表旧值3.0；100=实质无限制，交给保证金约束+单笔0.5上限；原3.0为28笔封顶配套）
// ===== v1.328 防爆仓（只拦不加·不平仓·不强平）=====
input double MaxTotalLossPctV1   = 30.0;          // v1.328 双向总浮亏达本金该%→全侧停开新单(只拦不加,已有仓不动);0=关。$1000本金→30%=$300浮亏触发
input double SideHardCapLotsV1   = 12.0;          // v1.328 单边累计手数硬顶(38档铺满约11.5手,12手不误伤正常铺满);0=不启用仍用MaxLotsPerSideV4
input double MaxOrderLotsV4       = 0.0;            // v1.313取消单笔上限：0=不限（V4强制重置图表旧值0.5）；单笔完全按38档阶梯走，最大1.0手
// v1.290 手数-间隔联动：v1.292 默认关（盲目×5.8导致0.49手连开22笔,止盈线仍差4000点）→换V2后缀强制刷新图表旧值
bool   EnableLotGapLinkV2   = false;          // v1.292 关掉v1.291快收敛联动（V2重置图表旧值true；关=退回38档阶梯，改由深套专用网格接管）
int    LotGapLinkStartV2    = 15;             // 从第几笔起联动（保留备用）
double LotGapLinkFactorV3   = 1.2;            // v1.292 保留备用（V3重置旧值）
double DeepAddLotsV2        = 0.0;            // v1.292 关掉固定附加手数（V2重置图表旧值0.08）

// v1.308 固定手数模式已弃用（用户推翻"每笔固定0.05无限下"，改回38档阶梯 + 手数封顶0.05永久停单）。
//   换V2后缀强制刷新图表旧值true，参数保留仅作备用；补仓★补(0.02)/追势★追(0.1)/顺势链/深水单独立通道始终不受影响。
bool   EnableFixedLotV2      = false;         // v1.308 固定手数总开关（已弃用，默认关；开=回到v1.307固定手数行为；V2刷新图表旧值true）
double FixedLotValueV2       = 0.05;          // v1.308 固定手数值（备用，V2刷新图表旧值）
int    AnchorFrontMaxCountV2 = 20;            // v1.308 固定手数前段笔数封顶（备用，V2刷新图表旧值）
// v1.308 全局手数封顶（用户"下到0.05就不要下了、不是无限的、不分前后端"）：不分前后段，下一档手数>此值即彻底停单。
input double GridMaxLotCapV2       = 0.0;           // v1.313取消手数封顶：0=不封顶（V2强制刷新图表旧值0.05）；38档阶梯一路走到1.0手/笔、约38笔铺满

//==================================================================
// v1.292 单边深套专用网格：浮亏达阈值 → 间隔切密集 + 手数按目标均价反推
//   数学：要把 L 手均价 avg 拉到 target（与现价相差 dist），现价 price，
//         需补 X 手 = L×|target-avg|/dist；分 N 笔下、单笔封顶，过 MarginOK/总量硬顶。
//   合约：XAUUSD.c 实测 1手=1盎司（0.49手×价差80.34=浮亏39.37→系数1.0），
//         @1:500 每手保证金约7.5美元，$1000可开约130手——加仓空间远大于此前误算的1.25手。
//==================================================================
// v1.301：以该侧「首单开仓价」为锚点，按价格位移分前后两段。与浮亏无关（v1.294 浮亏分档让位）。
//   前段 = 现价离首单价未达 AnchorMoveUSD_V6：间隔走原38档阶梯，手数一路下到 AnchorFrontMaxLotV2（0.1）那一笔
//          → 下一档超过0.1即彻底停单（不再压到0.1继续下），空等到后段触发。
//   后段 = 现价顺单边离首单价达到 AnchorMoveUSD_V6（空单涨/多单跌）：切换为累加间隔 AnchorRearGapNow()
//          （起始 AnchorRearGapPtsV2=1000，每多开一笔后段单 +AnchorRearGapStepV1=500：1000→1500→2000…），
//          手数接阶梯从0.15往上爬（解除前段停单）。
//   v1.306：触发 100→200 美元（用户调整），前段封顶(约25美元处)到后段之间空窗约175美元。
bool   EnableAnchorGridV2     = false;       // v1.308 价格锚点两段网格总开关（用户"不分前后端"→默认关；V2刷新图表旧值true；关=退回单数阶梯间隔、无后段续加）
double AnchorMoveUSD_V6       = 200.0;       // v1.306 后段触发：100→200美元（用户调整）；换V6后缀刷新图表旧值100；现价顺单边离首单开仓价达此数切后段
double AnchorFrontMaxLotV2    = 0.1;         // v1.296 前段停单阈值（手）：阶梯下到0.1那笔即停，下一档>0.1不再下单（V2重置旧值语义）
double AnchorRearGapPtsV2     = 1000.0;      // v1.305 后段起始间隔（点）：后段第1单间隔；V2后缀刷新图表旧值500
double AnchorRearGapStepV1    = 500.0;       // v1.305 后段间隔累加步长（点）：每多开一笔后段单间隔+500（1000→1500→2000→2500…）；0=固定不累加；新参数V1无图表旧值

input group "===== v1.294 浮亏分档间隔（前稀后密·v1.295开启时让位） ====="
// v1.294：浮亏未达深套阈值时「稀松」少下单，越过阈值后「密集」+反推手数拉均价。
//   浅套区 = 该侧浮亏<0 但未达 TrapTriggerLossV2（100刀）且笔数≥StartCount → 用 ShallowSparseGapPts 稀松间隔。
//   深套区 = 浮亏≤-TrapTriggerLossV2 → 切 TrapGapPts 密集 + TrapLotForNext 反推手数（原v1.292/293逻辑不动）。
input bool   EnableShallowSparseV1   = true;        // v1.294 浅套稀松总开关（关=退回v1.293全程原阶梯间隔）
input double ShallowSparseGapPtsV1   = 300.0;       // v1.294 浅套稀松间隔（点）：浮亏0~-100刀且≥15笔时，间隔拉到300点少下单
input bool   EnableTrapModeV1        = true;        // 深套专用网格总开关（V1后缀新参数，防图表旧值）
input double TrapTriggerLossV2       = 100.0;       // v1.294 触发浮亏200→100刀（V2重置图表旧值200）；越过即切密集+反推手数；0=只用笔数触发
input int    TrapStartCountV1        = 15;          // 同时要求该侧持仓≥15笔（防首单就触发）
input double TrapGapPtsV1            = 100.0;       // 专用间隔（点）：切到100点密集区，新单贴着现价铺
input double TrapTargetDistPtsV1     = 1000.0;      // 目标均价距现价（点）：1000→止盈线约贴现价1000~1500点
input int    TrapStepsV1             = 10;          // 把所需手数分几笔下完（10=平滑，避免一次巨单）
input double TrapMaxLotPerOrderV2    = 2.0;         // v1.293 深套单笔上限2手（V2重置图表旧值3手）
input double TrapMaxSideLotsV2       = 50.0;        // v1.293 深套侧总量硬顶50手（V2重置图表旧值80手；0=不限）
input double TrapConvergeBufPtsV1    = 300.0;       // v1.293 收敛缓冲（点）：均价距目标≤该值视为已收敛→停止追价退回小阶梯
input double TrapConvergedCapLotV1   = 0.15;        // v1.293 收敛后单笔封顶0.15手（0=不封顶，退回原阶梯）；真正实现"手数更省"
input double TrapTpPtsV1             = 25.0;        // 深套止盈目标（点）：比v1.290的35点更贴均价，仍过点差+10保底

// v1.242：间隔改回「按笔数」分档：每侧前 IntervalSwitchCount 单用 FixedInterval1，之后一律 FixedInterval2。
// 原来的按手数分档作废，FixedInterval3(200 点) 已删除；手数阶梯照旧爬升，只是不再决定间隔。
int    IntervalSwitchCount = 15;           // 前多少单用 100 点档（默认15；从下一单起用 150 点档）
double FixedInterval1     = 100.0;         // 前 N 单的加仓间隔（点）
double FixedInterval2     = 150.0;         // 第 N+1 单起的加仓间隔（点）
// v1.262：单边顺势侧「0.02起逐笔拉大间隔」——没单边照旧(100/150)，单边时只让顺势侧从0.02那笔起拉大。
// 判据复用现有分数闸 BigTrendScore(dir) 的 dir≠0 且 sc≥AutoSideOffScoreV1(=3)：与自动停侧同一时刻、同一判据，最早触发。
// 手数阶梯 0.01×7 → 0.02×4 → …：前7笔0.01照旧(100/150)，第8笔(首笔0.02)起 = Base + (已铺0.02+笔数)×Step，不封顶。
// 用 V1 后缀重置图表旧值；改这些参数免重编译，重挂即生效。
bool   EnableWideGapTrendV1   = true;      // v1.262 单边顺势侧0.02起逐笔拉大间隔总开关
double WideGapTrendBaseV1     = 200.0;     // v1.262 首笔0.02的间隔（点）：200
double WideGapTrendStepV1     = 100.0;     // v1.262 之后每多一笔0.02+再加的点数：100（200→300→400…不封顶）
// --- 波动自适应：间隔与止盈同倍数放大。100 点间隔遇上 H1 ATR=$21 的行情，一根 K 线就走穿 20 层 ---
bool   EnableAtrAdaptive  = false;         // 间隔/止盈按 H1 ATR 自适应放大（默认关＝对齐参考EA固定间隔）
double AtrAdaptRef        = 8.0;           // 基准波动：H1 ATR=该值（价格）时用原始间隔/止盈
double AtrAdaptMinMult    = 1.0;           // 最小倍数（波动小时不缩小，避免变成日内高频）
double AtrAdaptMaxMult    = 3.5;           // 最大倍数（波动极端时封顶）
// --- 逆势越深、间隔越宽：防止一根单边行情里「涨一下就加一笔大手数」，越加越套 ---

input group "===== 止盈（默认整方向统一止盈线 / 可切逐单独立） ====="
input double InitialTpPoints    = 100.0;         // 第1笔止盈点数
input double DecreaseTpPoints   = 1.0;           // 每多一笔递减点数
input double MinTpPoints        = 0.0;           // 止盈点数下限
bool   TpUseAtrAdapt      = false;         // 止盈随ATR放大（false=参考EA原版：100点递减不放大）
input double TpMinProfitPoints  = 10.0;          // 保底：目标不低于「点差+该值」
// v1.290 深套止盈压缩：15单后止盈目标主动压向保底，让止盈线贴近均价/现价（配合手数联动的摊平）
input bool   EnableDeepTpCompressV1 = true;      // v1.290 深套止盈压缩总开关（关=退回v1.289的100-1×笔数递减）
input int    DeepTpCompressStartV1  = 15;        // 从第几笔起开始压缩（默认15）
input int    DeepTpCompressSpanV1   = 12;        // 压缩过渡笔数：第15笔85点→第27笔35点，平滑不跳变
input double DeepTpTargetPtsV1      = 35.0;      // 深套阶段压缩到的目标点数（35点，仍受"点差+10"保底约束，实际约28~35点）
input bool   UsePerOrderTPV3     = false;         // v1.282 改回篮子止盈(整方向统一止盈线)：false=均价一条线；true=逐单独立(浅单按自身开仓价落袋)。V3重置图表旧值true
input bool   EnableTpFirewall   = true;          // 已有均价盈利达标时市价落袋（防 TP 挂不上）

input group "===== 大单边预测（核心） ====="
input bool   EnableBigTrendGuard  = true;        // 启用大单边预测
input bool   StopAllOnBigTrendV2  = false;       // v1.277 认出大单边不再自动双向停单(只读分数不动作):关=HaltActive恒false→8道逆势闸也全放(裸奔),判据继续算分面板照显;V2重置图表旧值true
// v1.303 分数独立硬闸：用户要在裸奔框架下单独加一道「分数≥7就禁逆势」保护（阈值由6上调到7）。
//   不走 WideStallFree 震荡全放总闸——分数到线直接拦逆势侧首单+加仓；分数<7维持裸奔全放。
//   面板「停X单·放」强制放行期(UniForceActive)让行，尊重手动干预；顺势侧不受影响。
//   v1.303原设计：实时升分封顶6，7分只由收盘判据算出；v1.314解封顶到8+新增8分升分档后，
//                 强实时信号(≥4×ATR)也能升到7/8提前触发本闸与大行情止损，不再等H4/H1/M15收盘。参数V2后缀刷新图表旧值。
input bool   EnableScoreBlockV2    = true;        // v1.303 分数独立硬闸总开关（开=分数≥7拦逆势首单+加仓，绕过裸奔总闸；关=维持完全裸奔；V2刷新图表旧值）
input double ScoreBlockPtsV3       = 6.0;         // v1.322 禁逆势闸 7→6（换后缀V3刷新图表旧值7）：分数≥6即拦逆势首单+加仓，比平仓闸(7)早一档先禁开
// v1.310 大行情止损：用户"增加止损，遇到大行情平仓止损，暂停开单"（分数判据触发 + 只平逆势侧 + 停开）。
//   独立于裸奔总闸 WideStallFree——分数达线且持续确认即触发，不受震荡放行短路；方向未明确(横盘dir=0)不触发。
//   v1.318 用户改成：平仓只平逆势侧（顺势保留）；停开不再等第二天，最短冷却2小时且分数回落到≤5持续30秒即恢复开仓，切日仍作兜底。
//   「停X单·放」强制放行按钮不能解除本止损（硬风控，防一键绕过）。
input bool   EnableBigTrendStopV4   = false;       // v1.325 关闭7分平逆势（换后缀V4刷新图表旧值true）：用户要求不要任何强平保护，只靠评分拦截；开=旧行为(分数≥7持续60秒只平逆势+停开)
input double BigTrendStopScoreV2    = 7.0;         // v1.322 平逆势闸 8→7（换后缀V2刷新图表旧值8）：分数≥7持续60秒→只平逆势侧+停开；比禁开闸(6)高一档，先禁开再平仓
input int    BigTrendStopSecV1      = 60;          // v1.310 分数持续确认秒数（防抖，默认60秒；0=立即触发）
// v1.318 用户要「平仓后不用等第二天、行情平稳即可再开」→ 按行情恢复：冷却+分数双条件（切日仍作兜底）。关=退回v1.317纯切日恢复。
// --- v1.321 最后防线：三层资金风控的硬闸（含深水单），防50手深套遇单边亏穿本金 ---
input bool   EnableEmergencyStopV2   = false;       // v1.325 关闭最后防线（换后缀V2刷新图表旧值true）：用户要求熔断也关、不要任何保护；开=旧行为(单侧浮亏含深水达本金25%→整侧强平+冷却30分)
input double EmergencyStopEquityPctV1 = 25.0;      // v1.321 触发线（本金百分比，默认25=$250@本金$1000；含深水单浮亏）
input int    EmergencyCoolMinV1      = 30;         // v1.321 强平后该侧冷却分钟（默认30；用户选30分钟恢复双向）
// --- v1.318 按行情恢复（大行情止损关掉后这些参数闲置，保留不删） ---
input bool   EnableStopResumeByMarketV1 = true;    // v1.318 按行情提前恢复开关（开=冷却满且分数≤阈值持续确认即恢复开仓；关=只靠切日恢复=旧行为）
input int    StopResumeCoolSecV1    = 7200;        // v1.318 最短冷却秒数（默认7200=2小时；全平后至少停这么久才允许按行情恢复，防刚平就秒开）
input double StopResumeScoreV1      = 5.0;         // v1.318 恢复分数阈值（0-10，默认5；分数回落到≤此值才算「没行情了」；必须明显低于触发8分留缓冲，防反复割肉）
input int    StopResumeHoldSecV1    = 30;          // v1.318 恢复分数持续秒数（默认30；分数≤阈值需稳住这么久才恢复，避瞬时下探）
// v1.265：用户改口径「放宽趋势节奏、只用大单预测预判单边、其他趋势不拦逆势、为了正常双向网格」
//   → 恢复 v1.236「震荡全放」：只要大单预测(HaltActive)没触发，所有逆势闸一律放行，多空都按手数列表下。
//   防套只剩两道：大单预测急停(HaltActive) + 28笔硬顶(MaxPositionsPerSideV6)。
//   保险：改 StallFreeAllAdverseV4=false 可退回 v1.254 分级拦截（有单边意思就拦）。
input bool   StallFreeAllAdverseV4 = true;        // v1.265 震荡全放总闸：默认开=只认大单预测拦逆势、其余趋势闸全放行（正常双向网格）。V4重置图表旧值false。
input int    GuardBlockAddScoreV2   = 4;          // v1.254 ≥该分拦逆势加仓（5→4更早；V2重置旧值5）
input int    GuardBlockFirstScoreV2 = 5;          // v1.254 ≥该分连逆势首单也不开（6→5更早；V2重置旧值6）
// v1.265：首单分数闸也不吃「震荡全放」，用户要正常双向网格 → 加独立开关默认关（V1后缀重置）。需要恢复早拦首单时改回 true。
bool   EnableFirstScoreBlockV1 = false;     // v1.265 首单5分闸总开关：默认关=不因分数拦首单（配合震荡全放）；true=恢复有单边意思就拦首单
input int    GuardStopAllScoreV4    = 8;           // v1.276 ≥该分双向停单(7→8:误报58%,抬高门槛少误停,真单边仍保;V4重置图表旧值7)
// v1.265：用户要「只用大单预测拦逆势、正常双向网格」→ 关掉 3 分自动停侧（它会提前点亮按钮拦单，与全放冲突）。
//   V2 后缀重置图表旧值 true→false；如需恢复旧的3分自动停侧，改回 true 即可。
bool   EnableAutoSideOffV2   = false;       // v1.265 3分自动停逆势侧：默认关=不提前拦（只认大单预测）。V2重置旧值true。
int    AutoSideOffScoreV1    = 3;           // v1.255 自动停侧触发分数（需方向明确 dir≠0）
int    AutoSideOffReleaseSecV1= 20;         // v1.255 分数/方向不达标持续该秒数 → 自动解除停侧（防抖）
// v1.257 统一逆势停侧：把所有逆势闸（分数/急停/判据/新闻）收敛成一个可见可操作的「停多单/停空单」按钮状态。
//   按钮亮=该侧被逆势闸拦、灭=放行；点亮的按钮点击=强制解除并冷却 N 分钟。全部 V1 后缀重置图表旧值。
input bool   EnableUniSideV1       = true;        // v1.257 统一逆势停侧总开关（所有逆势闸汇总驱动按钮；关=退回v1.256各自为政）
input int    UniForceOpenMinV1     = 5;           // v1.257 点击「停X单」强制解除该侧逆势拦截的冷却分钟（期间该侧逆势闸全部让行）
input bool   GuardFastStop        = true;        // 急停：不看总分，命中任一形态即双向停单
input double GuardFastBodyAtr     = 0.35;        // 急停 B：连收平均实体 ≥ 该倍数×M15 ATR（过滤小碎步误报）
bool   GuardConflictStop    = false;       // 冲突急停：短周期一边倒但净分很低（多空打架）→ 双向停单；关=小单边不因此停单
int    GuardConflictMinFeat = 5;           // 冲突急停：单向判据数 ≥ 该值
int    GuardConflictMaxScore= 3;           // 冲突急停：净分 ≤ 该值
input int    GuardMaxRenew        = 18;          // 续期上限（每次 10 分钟），到顶强制解除，防止无限停
input int    GuardStopAllMinutes  = 30;          // 停单保持分钟（分数一直高就自动续期）
input double HaltRetraceAtr       = 1.0;         // 价格从停单期极值回撤该倍数 ATR → 视为单边结束，立即解除
input int    HaltExitConfirmSec    = 120;         // 预测已无涨跌后，还需连续平静该秒数才退回震荡（0=立即放行）
// --- 单边结束后的「补仓窗口」：停单期间逆势侧没加上，单边一结束就按当前手数继续补齐，不用等价格回到老间隔 ---
bool   EnableHaltCatchUp    = false;       // 单边解除后自动补仓（逆势侧）【已关闭：补仓功能暂时不用，改 true 即恢复】
int    CatchUpMinutes       = 30;          // 补仓窗口时长（分钟），过时不补
int    CatchUpMaxOrders     = 5;           // 每个窗口最多补几层（防止一口气打满）
double CatchUpLots           = 0.02;        // 补仓单固定手数（不跟阶梯爬升，避免顶部大手数）
int    CatchUpSpacingPoints = 60;          // 补仓间隔（点），远小于正常间隔；50 美分/手账户下 60 点≈0.6 美元
bool   CatchUpIgnoreScore   = false;       // 补仓窗口内忽略「分数停加仓」（默认关：补仓也守逆势禁令）
bool   CatchUpRespectGuard  = true;        // 补仓也遵守「逆势禁令」（推荐开；关掉回到老行为）
int    CatchUpCooldownMinutes = 60;        // 补仓窗口用完后冷却（分钟）：这段时间内不再补，回到正常间隔
// --- 手动补仓按钮：点一次补一笔，完全绕过行情拦截，只守硬上限（手数/笔数/保证金） ---
// --- 顺势链：逆势被套 → 顺势方向铺一条「手数递减」的单链（按钮手动 / 自动两种启动方式） ---
input int    TrendTpPoints         = 150;         // 顺势链每笔固定止盈点数（逐单独立挂TP；0=不挂）
input int    TrendTrailStopPoints  = 200;         // 顺势链回撤保护：价格从链内极值回撤该点数 → 全平剩余链单（0=关闭保护）
input int    TrendChainMaxOrders   = 8;           // 顺势链最多铺几笔（手数序列用完也提前结束；0=不限）
input int    TrendChainMinScore    = 6;           // 顺势链启动最低大单边分数（6=实时升分后只停逆势首单+加仓档；7=要等到双向停单才起链）
// --- v1.189 顺势链两项加固：方向确认 + 回撤保护只在浮盈时武装（解决假信号起链后亏损全平） ---
input int    TrendChainConfirmSec  = 60;          // 起链方向确认：评分≥门槛且方向连续稳定该秒数才起链（0=关闭确认；过滤几分钟内翻转5次的假信号；v1.191 由20秒延长到60秒）
input bool   TrailArmOnlyInProfit  = true;        // 回撤保护只在链整体浮盈时才武装（默认开：浮亏时冻结极值不触发回撤全平，让链有机会等TP）
input double ChainMaxLossMoney     = 100.0;       // 单链整体浮亏硬上限（账户货币单位：美分账户100=100美分=$1；0=关闭兜底）
// --- v1.183 大单边急停追势单：急停确认那一刻顺势下一笔轻仓长目标单（独立通道★追，不碰网格/顺势链/深水） ---
input bool   EnableRushOnHalt      = true;        // 追势单总开关（默认开；大单边急停触发且方向明确时下1笔）
input double RushLots              = 0.1;         // 追势单固定手数（美分账户 0.1 手=0.1 盎司）
input int    RushTpPoints          = 100;         // 追势单止盈点数（100点=$1 波动，0.1手盈利=$0.1=10美分；不加止损）
input int    RushMaxPerDay         = 3;           // 北京时间每天最多几笔（0=不限；按北京时间 00:00 重置，重挂不清零）
input int    RushDayShiftHours     = 0;           // 北京时间日相对本机日的平移小时（本机已是北京时间→填0；跑在UTC机器→填8）
input int    RushMinScore          = 6;           // v1.191 追势单评分底线：急停触发时实时评分须≥该值才追（6=只追强单边；0=关闭退回旧行为。注意会挡掉大部分M15快线急停）
// --- v1.206 今日已落袋（面板首行）口径 ---
input group "===== 今日已落袋（面板首行） ====="
input int    TodayCutHour          = 7;            // 切日时刻（北京时间几点，默认7=DPrime 美区0点冬令时口径；夏令时改6）
input double TodayPnlScaleV2       = 1.0;          // v1.210 今日倍率：实测成交单原始值已是美分，固定 1（改名强制刷新，旧 TodayPnlScale=100 作废，会把 468.41 放大成 46841）
// --- 补仓智能门控：单边结束后不再「一解除就无脑补」，必须三关全过才真补 ---
bool   EnableCatchUpSmart   = true;        // 补仓智能门控（推荐开：避免单边一结束就盲目补仓）
double CatchUpGapAtr        = 0.6;         // 关1 真缺口：停单极值偏离逆势最后一笔 ≥该倍数×ATR（没跳过档位就不补）
double CatchUpRetraceAtr    = 0.25;        // 关2 真回撤：价格从极值回落/反弹 ≥该倍数×ATR（确认转向，不是中途停顿）
double CatchUpMinLossAtr    = 0.3;         // 关3 仍浮亏：逆势侧整体浮亏 ≥该倍数×ATR（已回本/浮盈就不补）
// --- 逆势硬锁：大单边升分到6（只停逆势那档）时，给逆势侧上一段时间硬锁，防判据抖动漏单 ---
int    AdverseLockMinutesV2   = 0;           // v1.266 逆势硬锁：默认0=彻底关闭(v1.265全放后这道闸2分微弱方向就锁逆势5分钟,导致没单边也停单;拦逆势只留大单预测+20笔硬顶)。设>0重新启用,V2重置图表旧值5
double AdverseLockScore     = 6.0;         // 触发硬锁的最低大单边分数（默认6；设7=只在双向停单档锁）
double AdverseLockReleaseScore = 4.0;      // 硬锁提前解锁：分数跌回该值以下且平静够秒数 → 提前解锁（默认4；0=不提前解，干等满时长）
int    AdverseLockReleaseSec = 60;         // 硬锁提前解锁：分数低于解锁线需持续平静的秒数（默认60）
int    AdverseLockMinHoldSec = 180;        // 最短锁定期：上锁后至少锁满这些秒才允许提前解锁（默认180=3分钟；0=不设最短期）
bool   AdverseLockRequireScore = false;    // 硬锁是否要求评分门槛（默认false=不看分数，方向明确+超11笔就锁；true=回到旧的≥6分门槛）
int    AdverseLockManualReleaseMin = 5;      // v1.222 面板「解锁硬锁」手动解除后的不重锁冷却分钟（默认5；解后该时段内不自动重锁，其他风控闸照常）
input double AdxStrongLevel       = 30.0;        // 判据1：H1 ADX 强度
input double DiSeparationMin      = 6.0;         // 判据1：H1 DI+/- 最小间距
input double DeviationAtrMult     = 2.5;         // 判据2：偏离 H1 EMA55 的 ATR 倍数
input double ImpulseAtrMult       = 1.5;         // 判据3：连续N根 M15 累计推进的 ATR 倍数（代码实际用 M15，旧注释写 H1 已更正）
input int    ImpulseBars          = 3;           // 判据3：连续根数
input double AdxStrongM15         = 25.0;        // 判据4：M15 ADX 强度
input int    ConsecutiveCloses    = 4;           // 判据6：M15 连续同向收盘根数（代码实际用 M15，旧注释写 H1 已更正）
input double H4SlopeAtrMult       = 0.30;        // 判据5：H4 EMA50 斜率（ATR 倍数）
input int    DonchianBars         = 20;          // 判据8：突破最近N根 H1 极值
input double AtrExpandMult        = 1.50;        // 判据7：ATR(5) ≥ 该倍数 × ATR(20)
input int    GrindBars            = 8;           // 判据11：低回撤推进回看的 H1 根数
input double GrindDispStep        = 1.5;         // 判据11：每满该倍数 ATR 净推进计 1 分（上限3分）
input double FastNowAtrMultV2       = 1.2;         // 急停C/方向直判：现价相对 2 根 M15 前开盘价推进 ≥该倍数 ATR → 立即急停且方向以它为准（v1.244由1.5降1.2；加V2强制刷新图表旧值）
// --- 峰值回撤转向：专治判据12固定老基准导致的方向锁死（涨完转跌仍显示上涨）---
input bool   EnableReversal       = true;         // 峰值回撤转向：现价从近期高点回撤够多 → 立即翻方向并停逆势侧加仓
input int    ReversalLookBarsV2     = 5;            // 回看 M15 根数（高低点窗口；v1.218 由8改5=75分钟，缩短窗口让高低点更贴近现价、方向翻得更快）
input double ReversalAtrMultV2      = 0.9;          // 从近期高点回撤 ≥该倍数 M15ATR → 判转向（v1.218 由1.2改0.9，更快确认转向、更快拦逆势）
input int    CtBanRevConfirmSec   = 20;          // 逆势禁令回调解锁：转向方向需持续该秒数才确认放开（防瞬时抖动反复开关漏单；0=立即生效回到旧行为）
// --- 秒级急冲预判：纯 tick 采样，不等 K 线收盘、不等分数，抢在单边成型前拦逆势加仓 ---
input bool   EnableFastBurst       = true;        // 秒级急冲预判（提前拦逆势加仓+提前急停）
input int    FastBurstSec          = 10;          // 回看窗口秒数（近 N 秒净推进，越短越灵敏）
input double FastBurstAtrMult      = 0.35;        // 净推进≥该倍数×M15ATR → 拦逆势侧加仓（先别加，防挂树）
input double FastBurstStopMultV2     = 0.45;        // 净推进≥该倍数×M15ATR → 直接急停（kind=1，只停逆势侧；v1.244由0.55降0.45；加V2强制刷新图表旧值）
// 横盘快速放行：价格一平静就立刻清掉「急跌/转跌/单边方向」状态、恢复双向下单（秒级判定，不等K线收盘）
input bool   EnableStallClear      = true;        // 横盘快速放行（秒级判定，平静即放行，推荐开）
input int    StallSeconds          = 120;         // 秒级平静回看窗口：近 N 秒高低振幅收窄视为横盘（默认120秒）
input double StallRangeAtrV2       = 0.9;         // 近 StallSeconds 秒高低振幅 < 该倍数×M15ATR → 判横盘放行（v1.219 由0.4放宽到0.9：横盘振幅达不到0.4导致横盘放行形同虚设、转向闸在横盘里疯狂误拦多空加仓；加V2强制重置图表旧值0.4）
input int    StallLookBars         = 4;           // 缓冲不足(刚挂载)时回退用的 M15 根数（一般不用调）
input bool   StallNeedTrendOk      = true;        // 横盘放行需过「趋势三关」：急冲停/趋势不强化/未破极值
input double StallTrendMinAtr      = 1.5;         // 近12根M15净位移≥此倍数ATR视为有趋势，必须过三关
input int    StallEmaBars          = 4;           // 三关之二：M15 EMA21 斜率对比窗口（根）
input int    StallExtBars          = 24;          // 三关之三：趋势极值回看根数
input bool   EnableTrendExhaust   = true;        // 趋势衰竭评分（5信号分级，逐步解除旧趋势权限）
input double ExTrendMinAtr        = 1.2;         // 近12根M15净位移≥此倍数ATR才评估衰竭
input int    ExWarnMin            = 2;           // ≥2：衰竭预警（只提示不拦）
input int    ExDimAddMin          = 3;           // ≥3：原趋势方向禁加仓（含补仓）
input int    ExRevMin             = 4;           // ≥4：解除旧趋势（禁其首单）+反转门槛放宽
input double ExRevRelaxMult       = 0.6;         // 反转确认回撤门槛放宽倍数（×ReversalAtrMultV2）
input bool   EnableTrendState     = true;        // 五级趋势状态机 S0~S4（统一调度，不再一组分数定所有事）
input int    TsmDemoteSec         = 30;          // 降级需连续低于当前状态 N 秒（防来回抖）
// v1.243：扩距/间隔放大已整体删除——S1 逆势 ×TsmCtGapMult、S3 顺势 ×TsmAddGapMult 两个倍数作废。
// 加仓间隔严格按「前15单100点、之后150点」执行，不再被状态机放大。
input double TsmTrendMaxLotsV2    = 3.00;        // v1.268 S3顺势侧最大总手数3.0（V2重置图表旧值0.5；不抬会把顺势侧卡在0.5手，与单边上限3.0不匹配；0=不限）
input int    TsmTrendMaxCount     = 10;          // S3：顺势侧最大持仓笔数（0=不限）

input group "===== 逐单追踪止盈（动态止盈） ====="
bool   EnableDynTrailV1     = false;       // v1.284动态止盈总开关（默认关；false=彻底禁用，面板按钮点了也不生效；true=恢复旧行为需手动点按钮开）
double DynTpArmPercent      = 50.0;        // 浮盈达单笔止盈目标的该百分比后开始追踪（%）
double DynTpGiveBackPct     = 30.0;        // 从峰值回落该百分比即平掉这一笔（%）
int    DynTpStallSeconds    = 30;          // 峰值停滞该秒数未创新高即平掉这一笔
double DynTpMinMoney        = 0.0;         // 峰值浮盈金额不低于该值才落袋（美分，0=不限）
double GuardCloseLossPercent = 0.0;        // 逆势侧浮亏≥余额% 强平（0=只停不砍）
int    GuardLockMinutes     = 90;          // 强平后封锁该方向的分钟数
input bool   LogTrendCsv          = true;        // 大单边特征写入 CSV（复盘研究用）
input int    TrendCsvMinutes      = 5;           // CSV 采样间隔（分钟）
input bool   RunTrendSelfCheck    = true;        // 挂载时用终端历史自检判据（只打印，不下单）
input int    TrendCheckBars       = 2000;        // 自检回放的 M15 根数（2000≈21天）
input int    ForwardBars          = 8;           // 自检前瞻根数（8 根 M15＝2 小时）

input group "===== 慢趋势闸门（补「分数滞后」的洞） ====="
input bool   EnableSlowTrend      = true;        // 近 N 根 M15 累计位移够大 + 效率够高 → 禁该方向逆势开仓
input int    SlowTrendBars        = 12;          // 回看 M15 根数（12 根＝3 小时）
input double SlowTrendDispAtr     = 2.5;         // 净位移 ≥ 该倍数 × M15 ATR 才算慢趋势
input double SlowTrendEffMin      = 0.45;        // 路径效率下限（净位移/总路程，过滤来回震荡）
input bool   EnableTrendHealth    = true;        // 趋势健康度：结构健康时即使 ADX 低也拦逆势
input double ThNewHighMinAtr      = 0.15;        // 创新高最小幅度（低于此算「新高乏力」）
input double ThRetraceShallowAtr  = 0.6;         // 回撤浅于此算健康
input double ThRetraceDeepAtr     = 1.2;         // 回撤深于此直接算衰竭
input int    ThEmaSlopeBars       = 5;           // M15 EMA21 斜率对比窗口（根）
input int    ThHealthyMin         = 3;           // 健康判据命中数（共 4 项）
input int    ThExhaustMin         = 3;           // 衰竭判据命中数（共 4 项）

input group "===== 趋势启动预警器（M5 五信号抢跑） ====="
input bool   EnableTwWarn        = true;        // 启用趋势启动预警器（不等 ADX≥30）
input int    TwBarsM5            = 3;           // ① M5 连续同向实体根数
input int    TwDispBarsM5        = 6;           // ② M5 净位移回看根数（6 根＝30 分钟）
input double TwDispAtrMult       = 0.6;         // ② 净位移 ≥ 该倍数 × M15 ATR
input double TwAtrExpandMult     = 1.2;         // ③ M15 ATR(5)/ATR(20) ≥ 该倍数
input int    TwBreakBars         = 12;          // ⑤ 突破最近 N 根 M5 高低点
input int    TwLevel1Count       = 3;           // 一级预警：命中 ≥ 该数 → 禁逆势加仓
input int    TwLevel2Count       = 4;           // 二级预警：命中 ≥ 该数 → 禁逆势首单+准备对冲

bool   EnableTrimWorstV2     = false;       // v1.325 关闭只减不加：用户要求不要任何保护，纯靠评分拦截；开=旧行为(单侧浮亏≥余额12%→该侧只减不加)
double TrimLossBalancePct   = 12.0;        // v1.321 6→12（本金$1000=$120；原6%= $60太早锁死摊平空间，12%才留够等回调余地）
bool   TrimAutoClose        = false;       // v1.322 关闭：用户回测反馈资金风控"乱平仓"(每20分钟自动平一笔)，恢复8分平逆势为主力后关掉此层；只减不加(EnableTrimWorstV2)与最后防线仍保留
int    TrimEveryMinutes     = 20;          // 自动减仓间隔（分钟，仅 TrimAutoClose 生效）
int    TrimMaxPerDay        = 4;           // 每天最多自动减几笔
// v1.214 超线解锁：让回调时能补仓摊平解套（原「只减不加」只看浮亏，无解锁口子）
bool   TrimReleaseOnReversal = true;       // 转向确认自动解锁：行情确认朝该侧转向（该侧由逆势变顺势）→ 放开该侧补仓；复用回调确认秒数 CtBanRevConfirmSec
int    TrimManualReleaseMin  = 30;         // 手动解锁持续分钟（面板「超线解锁」按钮，点一次解除该侧，到点自动恢复只减不加；0=按30分）
// v1.215 A+C 解锁加固：堵「小回调骗过转向确认→补仓→继续单边→亏损放大」
double TrimReleaseScoreGate  = 4.0;        // A 分数关：大单边评分须跌破该值才允许转向解锁（≥该值=单边没熄火，判假回调不解锁）
bool   TrimReleaseOneShot    = true;       // C 一次性：每轮转向确认只放行 1 笔补仓，下完立即重锁（关=回到多笔放行）
int    TrimFlatReopenMin     = 30;         // v1.215 超线侧减到0笔后重开冷却分钟（防砍光后下一tick立刻重开首单又套；0=不设冷却）

bool   EnableLotBrakeV3      = false;        // v1.254 默认关：非单边严格按手数列表下，不再因"苗头"压0.02（改名V3重置旧值true；true=恢复旧刹车）
double BrakeTriggerLot       = 0.05;         // 触发刹车的手数门槛（欲开手数≥此值才检查）
double BrakeSmallLot         = 0.02;         // 刹车后压回的小档手数（用小档摊平，不爬大手数）
int    BrakeMinScore         = 4;            // 单边苗头分数门槛（0-10分；≥此分视为有单边苗头）
int    TrimReleaseQuotaV2    = 3;            // 超线解锁放行笔数（v1.215一次性1笔→3笔小档摊平后重锁；V2规避图表旧值）

bool   EnableGridDeepBrakeV2 = false;        // v1.254 默认关：非单边浮亏侧不再被封顶0.02，严格按列表爬（改名V2重置旧值true；true=恢复旧硬闸）
int    GridDeepBrakeCount    = 6;            // 第几笔起刹车（已有N笔持仓时，下一笔开始封顶）
double GridDeepBrakeMaxLot   = 0.02;         // 封顶手数（小档摊平，不爬0.05+大手数）
int    GridDeepMaxAddsV2     = 0;            // v1.252 暂停状态机：已撤销(0=不暂停)。改名V2强制重置图表旧值3
double GridDeepRecoveryPtsV2 = 200;          // v1.252 恢复距离（暂停已撤，此参数仅留档；改名V2重置）
int    GridDeepHardMaxV2     = 0;            // v1.252 笔数硬顶：已撤销(0=不启用)。改名V2强制重置图表旧值9

input group "===== v1.253 慢磨单边早判·提前提速（更早判出+保准；首单+加仓一起拦逆势侧） ====="
input bool   EnableGrindEarlyV2         = true;    // 慢磨早判总开关（V2改名重置旧值；关=回到v1.252前判据）
input int    GrindEarlyBarsV2           = 4;       // 回看已收盘 M15 根数（6→4根=1小时；窗口越短判得越早）
input double GrindEarlyDispAtrV2        = 0.6;     // 净推进门槛（×M15ATR；0.8→0.6，更早亮灯）
input double GrindEarlyRetraceRatioV2   = 0.6;     // 途中最大逆行/净推进比例（0.6=回撤不超净推进6成才判；比例口径更准，慢涨回调不再卡死，震荡来回仍被滤）
input int    GrindEarlyRunBarsV2        = 2;       // 连续同向收盘根数（3→2，更早；配合比例回撤保准）
input double GrindEarlyReverseAtrV2     = 0.5;     // 最近一根反向实体>X ATR 则不判（防刚转向的假单边；0=不启用此保护）

bool   AutoHedgeOnTrapV3      = false;         // v1.284被套自动对冲总开关（默认关；V3强制重置图表旧值true；关=不再自动开对冲解套）
double AutoHedgeTrapOnPct     = 3.0;           // v1.248 触发线：单侧浮亏≥余额该%→自动开对冲（由6%改3%；独立参数不复用逆势减仓线）
double AutoHedgeTrapOffPct    = 1.5;           // 关闭线：浮亏收窄到余额该%内→自动关该侧对冲（滞回，须小于触发线；由3%改1.5%）
int    AutoHedgeNoWinLogSec   = 60;            // 无盈利单可配对时的报警节流秒（防每tick刷屏；0=每次都报）
bool   AutoHedgeCrossSide      = true;          // v1.248 跨侧配对：同侧凑不成时用对侧盈利单配被套侧深套单（关=退回v1.247纯同侧）

// ===== v1.333 单笔手数达线自动对冲（用户2026-12-17：单笔爬到0.1手→自动开该侧解套对冲,手数回落自动关；不动任何止损/强平）=====
input bool   EnableHedgeOnLotV1 = true;         // v1.333 单笔手数达线自动对冲总开关（开=该侧出现单笔≥HedgeLotOnV1手→自动开该侧解套对冲,持续到该侧清仓；关=退回v1.284全禁用）
input double HedgeLotOnV1       = 0.09;         // v1.345 触发手数(手)：0.1→0.09对齐达线停开线——旧0.1永远够不到(单笔0.09就停开)→配对解套链从不启动。网格单笔≥0.09即开该侧对冲,只认网格池单排除★顺★追★锁
input double HedgeLotOffV1      = 0.09;         // v1.333 回落关闭手数(手)：v1.345起不再回落关闭,改为持续到清仓；此参数保留备用
int          HedgeLotCrossSecV1 = 3;            // v1.333 跨侧配对尝试节流秒（隔这几秒才试一次跨侧,防每tick刷日志；0=每tick）

// ===== v1.335 双向锁仓单（用户2026-12-17：某侧铺到0.1手封顶时反向开0.1手★锁单,多空都开,对冲时两侧0.1手都能配对）=====
input bool   EnableDualLockV1  = false;         // v1.335 双向锁仓总开关（v1.341默认关:它与v1.336单笔停开反向锁共用同一★锁出口+20笔上限,开=网格铺到封顶就反向开★锁但不停网格→锁仓堆积19笔占满上限→v1.336真正想要的反向锁反而开不出;关=只留v1.336单笔≥0.09停开+反向一笔0.1★锁。v1.336反向锁走OpenLockPosition(ignoreMaster=true)不受本开关影响,照常能开）
input double DualLockLotV1     = 0.1;           // v1.335 锁仓单手数(手)：反向开的手数（默认0.1,与MaxNormalLotV1封顶一致）
input int    DualLockMaxPerSideV1 = 20;         // v1.335 单侧锁仓单笔数上限（防锁仓单无限累积；0=不限）。达到上限后该侧不再新增★锁单

// ===== v1.336 单笔0.09手停开+反向锁仓（用户2026-12-17：单笔爬到0.09→该侧停开网格单到清仓,同时反向开0.1手★锁对冲）=====
input bool   EnableLotStopV1   = true;          // v1.336 总开关（开=某侧网格池出现单笔≥LotStopLotV1→该侧停开网格单[首单+加仓]到清仓+反向开★锁;关=退回v1.335行为）
input double LotStopLotV1      = 0.09;          // v1.336 停开触发手数(手)：网格池单笔≥此值→该侧停开（默认0.09,比0.1封顶早一档）
input double LotStopLockLotV1  = 0.2;           // [v1.370已停用】反向锁仓单笔手数：锁手数改为跟随被套网格实际手数(总手数对等);此参数仅保留兼容不再用于下单（旧值0.2）
input int    StopDiagSecV1     = 30;            // v1.338 达线诊断日志心跳秒(数值无变化时每隔这么久打一次;0=只在数值变化时打)。改前每秒一条刷屏

// ===== v1.336 ★锁单独立动态止盈（防锁仓单被套：只扫★锁单,不碰网格单动态止盈,不受EnableDynTrailV1影响）=====
input bool   EnableLockTrailV1     = false;     // v1.345 锁单动态止盈总开关：true→false。★锁单不再独立止盈提前落袋,专职留作对冲弹药——必须等配平逆势单时一起平,否则弹药被提前消耗→逆势单配不上=用户说的"没对冲"
input double LockTrailArmPtsV1     = 180.0;     // v1.336 武装点数：★锁单浮盈≥此点开始追踪（点数,XAUUSD美分账户点值酌调）
input double LockTrailGiveBackPctV1= 35.0;      // v1.336 回落百分比：从峰值回落该%即平掉该★锁单（%）
input int    LockTrailStallSecV1   = 45;        // v1.336 停滞秒数：峰值停滞该秒未创新高即平掉（秒；0=只认回落）
input double LockTrailMinMoneyV1   = 0.0;       // v1.336 最低浮盈金额：峰值浮盈≥该值才落袋（账户货币,0=不限）

double MaxSpreadPoints    = 0.0;           // 点差超过该值暂停开新单（0=不限；默认0＝对齐参考EA不设点差闸）
double MaxSpreadToTpRatio = 0.0;           // 点差 ≥ 止盈目标该比例 → 不开新单（0=不限；默认0＝对齐参考EA）
bool   EnableChaseGuard   = false;         // 追高保护：急冲末端不追同向首单（默认关＝对齐参考EA）
double ChaseBurstAtr      = 0.9;           // 近 FastBurstSec 秒同向推进 ≥ 该倍数 ATR → 不追
double MaxTotalLossMoney  = 0.0;           // 双向总浮亏达到该金额暂停开新单（0=关闭）
int    ReopenDelaySeconds = 0;             // 平仓后重开延迟秒数（0=立刻重开）
bool   EnableTimeFilter   = false;         // 启用交易时段
int    StartHour          = 0;             // 开始小时（服务器时间）
int    EndHour            = 23;            // 结束小时

bool   EnableComboGuardV2     = false;       // v1.285组合止损总开关（默认关；V2强制重置图表旧值true；关=5层止损栈全停,单侧回撤10%+日熔断18%均不砍仓不封锁）
// --- 第1层 ATR动态调节：波动大放宽回撤线、波动小收紧，钳制在倍率区间 ---
bool   ComboAtrAdaptV2        = false;       // v1.271关掉ATR动态止损：回撤线固定不再随ATR缩放（V2重置图表旧值true；想恢复设true）
double ComboAtrRefV1          = 8.0;         // 基准H1 ATR（价格）：当前ATR/基准=调节倍数
double ComboAtrMinMultV1      = 0.7;         // 调节倍数下限（波动小也别收太紧）
double ComboAtrMaxMultV1      = 2.0;         // 调节倍数上限（波动大最多放宽到2倍）
// --- 第2层 单侧回撤保护：某侧浮亏达净值该% → 平该侧+封锁 ---
bool   ComboSideGuardV1       = true;        // 单侧回撤保护开关
double ComboSidePctV2         = 10.0;        // v1.268 单侧浮亏回撤线（净值%）：3手满仓约金价逆向$33触发，单次认赔$100（V2重置图表旧值3%）
int    ComboSideLockMinV1     = 90;          // 平该侧后封锁分钟（防立刻重开又套）
// --- 第3层 趋势反转止损：权威方向明确+分数达标且持续确认 → 砍逆势侧 ---
bool   ComboRevGuardV2        = false;       // 趋势反转止损开关（v1.273 关闭：权威分数判据滞后、回测砍完就反弹，兜底交给单侧回撤10%+日熔断18%两条浮亏硬线）
int    ComboRevScoreV1        = 5;           // 触发最低大单边分数（5=只停逆势档；6=更强确认）
int    ComboRevConfirmSecV1   = 120;         // 方向+分数需持续确认秒数（防判据抖动误砍；0=立即）
int    ComboRevLockMinV1      = 90;          // 反转砍仓后封锁该侧分钟
// --- 第4层 波动率异常：短期ATR骤增 → 只禁开新仓，已有持仓不动 ---
bool   ComboVolGuardV2        = false;       // 波动率异常禁开仓开关（v1.272 关闭：极端波动照常开仓，兜底交给单侧回撤/趋势反转/日熔断）
double ComboVolRatioV1        = 2.5;         // M15 ATR(5)/ATR(20) ≥该倍数判异常（用户原提3倍，收紧到2.5早一步）
int    ComboVolPauseMinV1     = 30;          // 异常后禁开新仓分钟（只拦开仓，不砍仓）
// --- 第5层 日熔断：当日净亏损达净值该% → 全平+当日停开，次日切日自动重置 ---
bool   ComboDayGuardV1        = true;        // 日熔断开关
double ComboDayLossPctV2      = 18.0;        // v1.268 当日净亏损熔断线（净值%）：3手满仓约金价逆向$60触发，单次认赔$180（V2重置图表旧值6%）

bool   EnableDynCapV2         = false;       // v1.288取消动态手数上限：false=V2重置图表旧值true；两侧上限恒MaxLotsPerSideV4=100手，逆势侧不再被压0.5/1.5手
double DynCapMidLotsV1        = 1.50;        // 逆势侧：分数3~4时上限压到该手数
double DynCapStrongLotsV1     = 0.50;        // 逆势侧：分数≥5时上限压到该手数
int    DynCapScoreMidV1       = 3;           // 中档起始分数（与自动停侧同判据）
int    DynCapScoreStrongV1    = 5;           // 强档起始分数（与趋势反转止损同判据）
int    DynCapRelaxSecV1       = 30;          // 分数<中档持续该秒数才恢复基准上限（防抖）
bool   DynCapCalmReleaseV1    = true;        // 横盘放行期(权威方向=0)直接恢复基准上限

bool   EnableAdverseGapV1     = true;        // 逆势侧动态间隔总开关（V1重置图表旧值；关=退回固定100/150点）
double AdvGapMidMultV1        = 1.5;         // 逆势侧中档(分数3~4)间隔倍率：100/150→150/225点
double AdvGapStrongMultV1     = 2.0;         // 逆势侧强档(分数≥5)间隔倍率：100/150→200/300点

bool   EnableDynamicGridV1    = true;        // 动态网格总开关（V1重置；关=退回v1.269固定100/150+逆势倍率）
int    ATRPeriodV1            = 14;          // ATR周期（提案=14；复用H1 ATR句柄时以句柄周期为准）
double GridBaseMultiplierV1   = 0.8;         // 基础间隔系数K：GridBase=ATR×K（美元，再×100→点）
double GridMinV1              = 2.0;         // 网格最小间隔（美元，提案=2.0）
double GridMaxV1              = 15.0;        // 网格最大间隔（美元，提案=15.0）
double ADX_RangeV2            = 28.0;        // v1.280重标定:ADX<28=震荡(黄金H1 ADX普遍30~48,旧18档永远摸不到),间隔100点
double ADX_WeakV2             = 33.0;        // 28~33弱趋势:间隔150点
double ADX_MediumV2           = 40.0;        // 33~40中等:间隔350点
double ADX_StrongV2           = 52.0;        // 40~52强趋势:800点 / ≥52极强:1500点(黄金p75=47,p90=60)
double ConsecutiveFactor2V1   = 1.2;         // 10分钟内连加2次→下期间隔×1.2
double ConsecutiveFactor3V1   = 1.5;         // 10分钟内连加3次→下期间隔×1.5（≥4次暂停该侧）
int    ConsecutiveWindowSecV1 = 600;         // 连续加仓统计窗口（秒，提案=10分钟）
bool   EnableVolProtectionV1  = true;        // 波动率异常保护（ATR/ATR_MA分级）
bool   EnableTrendProtectV1   = true;        // 极端趋势暂停逆势加仓（复用v1.267封锁出口）
bool   EnableSmoothRecoveryV1 = true;        // 平滑恢复：GridNew=Old+α×(Target-Old)
double GridSmoothAlphaV1      = 0.2;         // 平滑系数α（提案建议0.1~0.3）
bool   UseRsiAndEmaV1         = true;        // RSI14动能辅助+EMA20/60方向确认（提案开发要求3/4）

bool   EnableAdxGapV1         = true;        // v1.278 ADX分档直给点数间隔总开关（关=退回v1.270 ATR绝对基准旧公式）
double AdxGapRangePtsV1       = 100.0;       // ADX<18 震荡：间隔点数（密铺多落袋）
double AdxGapWeakPtsV1        = 150.0;       // ADX 18~23：间隔点数
double AdxGapMidPtsV1         = 350.0;       // ADX 23~30：间隔点数
double AdxGapStrongPtsV1      = 800.0;       // ADX 30~40：间隔点数
double AdxGapExtremePtsV1     = 1500.0;      // ADX>=40 极强趋势：间隔点数（封顶保护）
double AdxGapAdverseMultV1    = 1.3;         // 逆势侧间隔倍率（逆势更保守）
bool   AdxGapWidenInstantV1   = true;        // 放宽立即生效（安全配套；关=退回旧平滑滞后，裸奔模式危险）

input group "===== v1.281 单数阶梯间隔（纯按持仓笔数，完全不读行情） ====="
input bool   EnableCountGapV1       = true;        // v1.281总开关（V1重置图表旧值；true=间隔纯按笔数分档；false=退回v1.280 ADX五档动态）
input double CntGap1PtsV5           = 100.0;       // v1.289单数阶梯：第1~5笔 100（V5重置图表旧值）
input double CntGap2PtsV5           = 100.0;       // v1.289：第6~10笔 100
input double CntGap3PtsV5           = 100.0;       // v1.289：第11~15笔 100
input double CntGap4PtsV5           = 200.0;       // v1.289：第16~20笔 200（原150）
// v1.324 第21笔起改递增：原固定500的4档(CntGap5~8PtsV5)作废，换3个新参数(V1无图表旧值)
input double CountGapIncStartV1     = 500.0;       // v1.324 第21笔起始间隔（点）：第21笔=此值
input double CountGapIncStepV1      = 250.0;       // v1.324 每多一笔的递增步长（点）：500→750→1000→1250…
input double CountGapIncCapV1       = 0.0;         // v1.324 递增封顶（点）：0=不封顶；>0=到顶后不再加大

input group "===== 滑点检测 + 超阈暂停 ====="
input bool   EnableSlipDiag     = true;          // 滑点记录诊断：成交后读真实成交价与请求价对比，写日志（默认开）
input int    SlipPausePoints    = 25;            // 实际滑点超过该点数→暂停开仓N秒（0=只记录不暂停）；黄金建议20-30
input int    SlipPauseSec       = 30;            // 滑点超阈后的暂停秒数（暂停期只停开新仓，止盈/平仓照常）
input bool   SlipIgnorePositive = true;          // 有利滑点（抢到更好价格）不计入暂停判断（默认开）

input group "===== 重要经济新闻过滤 ====="
input bool   EnableNewsFilter   = true;          // 新闻过滤总开关（默认自动开；取不到日历数据自动不拦，无需手动开启）
input int    NewsImportance     = 3;             // 只拦重要性≥该级别的事件（3=高，2=中高，1=低；默认3只拦高）
input string NewsCurrencies     = "USD";         // 关注货币（逗号分隔，如 USD,EUR；空串=所有货币都拦）
input int    NewsBeforeMin      = 15;            // 数据公布前 N 分钟停开新仓
input int    NewsAfterMin       = 15;            // 数据公布后 N 分钟停开新仓
// v1.256：新闻窗口只拦逆势侧，顺势侧照常开（贴合"停空单时多单照常下"）。V1后缀重置图表旧值。
input bool   NewsBlockAdverseOnlyV1= true;        // v1.256 新闻窗口只拦逆势侧、顺势照常（true）；false=旧行为双向停
input int    NewsLookAheadHours = 24;            // 预读未来多少小时内的日历（默认24）
input int    NewsWarnMin        = 60;            // 提前预警：事件前N分钟在面板/日志提示（0=不预警；不影响前后拦截窗口）

input group "===== 面板（自适应） ====="
input bool  ShowPanel = true;                        // 显示面板
input ENUM_BASE_CORNER PanelCorner = CORNER_LEFT_UPPER; // 面板位置：左上/右上/左下/右下
input int   PanelX    = 12;                          // 距边缘横向像素
input int   PanelY    = 24;                          // 距边缘纵向像素
input int   PanelFontSize = 10;                      // 正文字号（面板宽高自动跟随）
input color PanelBg   = C'18,22,30';                 // 面板底色
input color PanelFg   = C'232,236,242';              // 文字颜色

input group "===== 图表止盈线 ====="
input bool  ShowTpLines   = true;                   // 图表上画多/空止盈线（实线加粗）
input color TpLineClrBuy  = clrRed;                 // 多单止盈线颜色（中式：多=红）
input color TpLineClrSell = clrLime;                // 空单止盈线颜色（中式：空=绿）
input int   TpLineWidth   = 3;                      // 止盈线粗细（像素）
input int   TpLineBarsBack = 90;                    // 止盈线兜底长度（像素换算失败时才用）
input int   TpLinePixels   = 150;                   // 止盈线长度（像素，从图表右边缘往左画这么长）

//==================================================================
// 常量 / 全局
//==================================================================
#define SIDE_BUY   0
#define SIDE_SELL  1

#define EA_VER     "v1.370"   // 面板首行展示的迭代版本（改版时只需改这一处）

#define CLR_UP     C'255,110,110'   // 涨/多：红（中式配色）
#define CLR_DOWN   C'110,210,150'   // 跌/空：绿
#define CLR_WARN   C'255,180,90'
#define CLR_DIM    C'150,158,172'
#define CLR_KEY    C'120,200,255'
#define CLR_STOP   C'255,85,85'    // 停单：红

CTrade   trade;
double   g_lots[];                    // 解析后的手数阶梯
int      g_h_adx_h1  = INVALID_HANDLE;
int      g_h_adx_m15 = INVALID_HANDLE;
int      g_h_ema55   = INVALID_HANDLE;
int      g_h_ema21_h1 = INVALID_HANDLE;
int      g_h_ema200_h1 = INVALID_HANDLE;
int      g_h_ema21_m = INVALID_HANDLE;
int      g_h_ema55_m = INVALID_HANDLE;
int      g_h_ema50_h4 = INVALID_HANDLE;
int      g_h_atr     = INVALID_HANDLE;
int      g_h_atr_fast = INVALID_HANDLE;
int      g_h_atr_slow = INVALID_HANDLE;
int      g_h_atr_h4  = INVALID_HANDLE;
int      g_h_atr_m15 = INVALID_HANDLE;
int      g_h_ema21_m5 = INVALID_HANDLE;   // M5 EMA21（预警器信号④ + v1.314 M5前兆判据）
int      g_h_atr_m5   = INVALID_HANDLE;   // v1.314 M5 ATR14（M5前兆判据归一化用）
int      g_h_ema21_m15 = INVALID_HANDLE;  // M15 EMA21（趋势健康度信号③）
int      g_h_atr15_f  = INVALID_HANDLE;   // M15 ATR(5)（预警器信号③）
int      g_h_atr15_s  = INVALID_HANDLE;   // M15 ATR(20)（预警器信号③）
// v1.270 动态网格：RSI14（动能辅助）+ EMA20/EMA60（方向确认）
int      g_h_rsi14_dg  = INVALID_HANDLE;
int      g_h_ema20_dg  = INVALID_HANDLE;
int      g_h_ema60_dg  = INVALID_HANDLE;
datetime g_lock_until[2];             // 该方向禁止开新单的截止时间
datetime g_lock_from[2];              // 封锁开始时间
datetime g_reopen_after[2];           // 平仓后允许重开的时间
datetime g_emergency_until[2];        // v1.321 最后防线：该侧强平后的冷却截止（冷却期内不开该侧新单）
bool     g_emergency_fired[2] = {false, false};  // v1.321 本轮是否已触发（防同一波反复强平，浮亏回到线内才复位）
bool     g_paused     = false;        // 手动暂停开新单
bool     g_bigstop_ui_on = false;     // v1.323 面板按钮控制的7分平逆势开关（默认关=不平仓，点按钮开；重挂后复位回关）
bool     g_side_off[2] = {false, false};   // 手动停开多/空单（面板按钮切换，重挂后恢复）
// v1.255 自动停侧：单边方向明确+分数≥AutoSideOffScoreV1 → 自动停逆势侧；回落持续秒数后自动解除。
//   与手动 g_side_off 独立并存：任一为 true 即停该侧；手动按钮只切手动位，自动位由 EvalAutoSideOff 管理。
bool     g_autoside_off[2] = {false, false};
datetime g_autoside_low_since[2] = {0, 0};   // 分数/方向不达标的起始时刻（解除防抖计时）
int      g_autoside_dir[2] = {0, 0};         // 触发时的逆势方向快照（仅日志/面板用）
// v1.257 统一逆势停侧：汇总所有逆势闸 → 一个状态驱动「停多单/停空单」按钮；点击强制解除+冷却。
bool     g_uni_off[2]       = {false, false};   // 该侧当前是否被任一逆势闸拦（统一状态，驱动按钮亮）
string   g_uni_why[2]       = {"", ""};         // 命中原因汇总（面板 tooltip 用）
datetime g_force_open_until[2] = {0, 0};        // 强制解除到期时间：之前该侧所有逆势闸让行
int      g_uni_dir[2]       = {0, 0};           // 触发时的权威方向快照（仅日志）
double   g_cap_side[2] = {0, 0};           // 多/空侧各自的手数上限（面板 ±0.1 按钮调整，启动时取 MaxLotsPerSideV4）
bool     g_trail_side[2] = {false, false}; // 逐单追踪止盈开关（多/空侧独立，面板按钮切换，重挂后回到关）
int      g_panel_right_px = 0;        // 面板右边界像素（止盈线到此为止，绝不钻到面板下面）
int      g_panel_left_px  = 0;        // 面板左边界像素（面板在右侧时，止盈线右端退到这里）
// === 趋势风控（v1.238）：5道闸门恒开，面板按钮已移除，风控逻辑全部保留 ===
const bool g_ctban_on  = true;         // 逆势禁令：恒开（回调不解锁，严格禁逆势）；慢趋势/健康度/预警/衰竭旧向/状态机逆势禁令全部生效
const bool g_tw_on     = true;         // 趋势预警：恒开；M5 五信号抢跑器生效
const bool g_tsm_on    = true;         // 趋势状态机：恒开；S1~S4 分级限制生效
const bool g_big_on    = true;         // 大单边预测：恒开；十判据/停单/逆势拦截生效
const bool g_slow_on   = true;         // 慢趋势闸门：恒开；M15 累计位移判据参与
bool     g_th_on      = true;          // 趋势健康度开关（面板按钮）：默认开；开=结构健康判据参与
bool     g_ex_on      = true;          // 趋势衰竭开关（面板按钮）：默认开；开=五级衰竭判据参与
bool     g_l2_on      = false;         // v1.229 第二层功能软禁用：按钮与点击分支已删，无任何赋值点→恒 false，全部单走一层统一网格（二层分支保留但不可达）
bool     g_haltpri_on = true;          // v1.228 废弃恒开：单边优先按钮已删（放行期取消后无意义）；急停禁逆势仍由 HaltBlocksSide 执行
bool     g_detail_folded = true;       // v1.199 明细折叠（面板按钮 GP_BN35）：默认折叠=隐藏开关/风控两段明细；点按钮展开。只折文字不折按钮
bool     g_diag_hidden  = true;        // v1.258 默认隐藏红框全部8行趋势诊断明细（权威方向/秒级预判/回撤转向/判断/趋势预警/慢趋势闸门/趋势状态机/拦截汇总）；面板「明细·显示」按钮可恢复。只折文字不折按钮、不动交易逻辑
// === 滑点检测 + 超阈暂停 ===
datetime g_slip_pause_until = 0;       // 滑点超阈后的开仓暂停截止时刻（只停开新仓）
double   g_slip_last = 0.0;            // 最近一笔实际滑点（点，正=对己不利）
double   g_slip_max  = 0.0;            // 本次运行最大不利滑点（点）
int      g_slip_cnt  = 0;              // 已记录的成交笔数
double   g_slip_sum  = 0.0;            // 滑点累计（用于算均值）
// === 经济新闻过滤（缓存日历，取不到数据自动降级不拦） ===
datetime g_news_next    = 0;           // 下一个重要事件的公布时刻（服务器时间）
string   g_news_title   = "";          // 下一个重要事件名（用于面板/日志）
datetime g_news_scan_at = 0;           // 上次扫描日历的时刻（限频，60秒一次）
bool     g_news_hit     = false;       // 当前是否处于新闻禁开窗口
datetime g_news_warned_at = 0;         // 已预警过的事件时刻（同一事件只提示一次）
// === 顺势链状态（手动按钮 / 自动模式共用） ===
bool     g_tc_active    = false;      // 是否有正在铺的顺势链
int      g_tc_side      = -1;         // 顺势侧（SIDE_BUY/SIDE_SELL）
int      g_tc_adverse   = -1;         // 逆势侧（被套侧）
int      g_tc_step      = 0;          // 链条已铺笔数（下一笔序号）
double   g_tc_gap       = 0.0;        // 链间隔（点）= 启动时逆势侧当前间隔
double   g_tc_next_px   = 0.0;        // 下一笔触发价
double   g_tc_extreme   = 0.0;        // 链内极值（顺势方向最远价）：多单取最高Bid，空单取最低Ask
double   g_tc_lots[];                 // 本链手数序列（降序），启动时生成
int      g_tc_sig_dir   = 0;          // v1.189 B：连续稳定的信号方向（+1/-1），翻转即重置计时
datetime g_tc_sig_since = 0;          // v1.189 B：当前方向信号首次满足的起始时刻（用于确认秒数）
bool     g_tc_armed     = false;      // v1.189 A：回撤保护是否已武装（链整体浮盈过才置true）
bool     g_tc_auto_on   = true;       // 自动模式运行时开关（OnInit 取 TrendChainAuto 初值，面板按钮可切）
int      g_tc_auto_dir  = 0;          // 自动模式已为哪个方向起过链（+1/-1），方向反转或归零才重置
// v1.183 追势单：北京时间每日计数写进终端全局变量，重挂 EA / 换图表都不清零（同一终端内）
string   g_rush_gv_cnt  = "";         // 当日已开笔数的全局变量名
string   g_rush_gv_day  = "";         // 该计数对应北京时间日的全局变量名
// v1.182：移除折叠/分页/详情抽屉状态，面板固定全展开、按钮全显示
bool     g_guard_on   = true;         // 面板可切守卫
datetime g_guard_log_t[2];            // 每个方向最近一次「守卫拦单」日志时刻（限频用）
datetime g_guard_beat_t = 0;          // 守卫心跳日志时刻（每 5 分钟一次，便于和另一套EA对比）

// === v1.267 组合止损栈状态 ===
double   g_combo_peak_eq   = 0.0;     // 净值峰值（日内回撤基准，OnInit 取当前净值）
int      g_combo_eq_day    = 0;       // 峰值所属切日编号（切日重置峰值）
datetime g_combo_vol_until = 0;       // 波动异常禁开新仓截止时刻（只拦开仓）
datetime g_combo_day_stop  = 0;       // 日熔断后的当日停开截止（切日时刻；0=未熔断）
datetime g_combo_side_lock[2] = {0, 0}; // 单侧回撤/反转砍仓后的该侧封锁截止（独立于 g_lock_until，避免被旧守卫提前解锁）
int      g_combo_day_id    = 0;       // 当前切日编号（TodayCutDay 口径）
datetime g_combo_rev_since[2] = {0, 0};  // 趋势反转：逆势侧方向+分数持续达标的起始时刻（0=未计时）
int      g_combo_rev_dir[2]    = {0, 0}; // 趋势反转计时对应的权威方向（方向变了重新计时）
datetime g_combo_log_t[2]  = {0, 0};  // 组合止损日志限频（每侧）
datetime g_combo_vol_log_t = 0;       // 波动异常日志限频
bool     g_trap_settled[2] = {false, false}; // v1.293 深套收敛锁定：均价进目标区间后锁住，该侧不再追加大手数（浮亏回到阈值内自动解锁）

// === v1.310 大行情止损：分数判据触发 → 只平逆势侧 + 停开（v1.318 按行情恢复）===
datetime g_bigstop_until   = 0;       // 当日停开截止（切日时刻；0=未触发停开）
int      g_bigstop_day     = 0;       // 触发所属切日编号（用于切日自动解除，避免跨日误清当日新触发）
int      g_bigstop_dir     = 0;       // 分数持续计时对应的权威方向（方向变了重新计时）
int      g_bigstop_show_dir= 0;       // v1.317 触发全平时的方向快照，专供面板显示（与计时用的 g_bigstop_dir 分离，避免触发清零导致面板恒显示"下跌"）
datetime g_bigstop_since   = 0;       // 分数持续达标的起始时刻（0=未计时）
datetime g_bigstop_trig    = 0;       // v1.318 本轮全平触发时刻（算最短冷却用；0=未触发）
datetime g_bigstop_resume  = 0;       // v1.318 冷却满后分数首次≤恢复阈值的时刻（持续确认用；0=未开始确认）

// === v1.268 动态上限状态（顺势恒基准，逆势随分数收紧） ===
int      g_dyncap_level[2]  = {0, 0};  // 当前档位：0=基准 1=中(1.5手) 2=强(0.5手)
datetime g_dyncap_since[2]  = {0, 0};  // 分数<中档起始时刻（放松计时，防抖）
datetime g_dyncap_log_t[2]  = {0, 0};  // 档位切换日志限频（每侧）

// === v1.270 动态网格间隔状态 ===
double   g_dg_gap[2]     = {0.0, 0.0};  // 各侧平滑后的实际间隔（点）；0=未初始化
datetime g_dg_log_t[2]   = {0, 0};      // 状态切换/异常日志限频（每侧）
double   g_dg_last_tf[2] = {1.0, 1.0};  // 各侧上次TrendFactor（用于日志）

// --- v1.250 深度闸笔数封顶：暂停状态机（每侧独立） ---
bool   g_deep_pause[2] = {false, false};   // true=该侧已达笔数上限，暂停加仓
double g_deep_base[2]  = {0.0, 0.0};       // 本轮允许加仓的基准笔数（0=用 GridDeepBrakeCount；恢复后=当时笔数）
double g_deep_ext[2]   = {0.0, 0.0};       // 暂停期间记录的最不利价（多=最低Bid，空=最高Ask）

// --- 大单边预测：停单状态机 ---
datetime g_halt_until = 0;            // 全局停单截止时间（分数持续高则不断续期）
datetime g_halt_from  = 0;            // 本轮停单最后一次「高分」时刻
int      g_halt_dir   = 0;            // 触发方向 +1 涨 / -1 跌

// v1.201：二层独立的 M5 动量预测(L2LiveDir/L2DirBlocked)已删除——二层改走一层全套趋势闸与大单边逻辑。
int      g_halt_score = 0;            // 触发时的分数（面板显示用）
int      g_halt_kind  = 0;            // 0=分数停单 1=M15 直冲急停 2=多空冲突急停
int      g_halt_feat  = 0;            // 冲突急停触发时的单向判据数
double   g_halt_extreme = 0.0;        // 停单期间的极值价（多停=最高 Bid，空停=最低 Bid）
datetime g_halt_quiet_from = 0;      // 「已无涨跌」起算时刻；连续满 HaltExitConfirmSec 秒才解除停单（0=未在确认）
datetime g_halt_manual  = 0;          // 手动解除后的 20 分钟全放行保护期截止
// 单边解除后的补仓窗口（逐侧）：停单期间逆势侧被拦住加仓，单边一结束就按当前手数继续补
datetime g_catch_until[2];
int      g_catch_left[2];
datetime g_catch_cool[2];             // 窗口结束后的冷却截止：这段内不再开新窗口（补完就收手，等旧单按正常间隔走）
// 补仓三关的快照：开窗那一刻记下停单极值与逆势侧最后一笔开仓价，之后每 tick 用它判断「真需要补吗」
double   g_catch_ext[2];              // 停单期极值（开窗时快照，pos 方向为逆向极值）
double   g_catch_last[2];             // 逆势侧最后一笔开仓价（开窗时快照）
int      g_halt_renew = 0;            // 本次停单被「结构未回归」续期的次数
double   g_body_atr   = 0.0;          // 最近 N 根 M15 平均实体 / M15 ATR（急停 B 用，过滤小实体连收）
// 慢趋势闸门：看「累计位移 + 路径效率」，补分数判据对慢爬坡的滞后
double   g_slow_disp = 0.0;              // 最近 SlowTrendBars 根 M15 净位移（M15 ATR 倍数）
int      g_slow_dir  = 0;                // 慢趋势方向：+1 涨 / -1 跌 / 0 无
int      g_th_dir = 0;                  // 趋势健康度评估方向：+1 涨 / -1 跌 / 0 无
int      g_th_state = 0;                // 0 无结论 / 1 健康（有效趋势）/ 2 衰竭观察
string   g_th_note = "";                // 健康度命中明细（日志与面板共用）
int      g_ex_dir = 0;                  // 衰竭评估的趋势方向：+1 涨 / -1 跌 / 0 无
int      g_ex_score = 0;                // 衰竭评分 0~5
int      g_ex_state = 0;                // 0 无 / 1 预警 / 2 禁趋势加仓 / 3 解除旧趋势
string   g_ex_note = "";                // 衰竭命中明细
int      g_tsm_state = 0;               // 五级状态机：S0震荡 S1预警 S2形成 S3强单边 S4衰竭/反转
int      g_tsm_dir = 0;                 // 状态机认定的趋势方向：+1 涨 / -1 跌 / 0 无
datetime g_tsm_lower_from = 0;          // 连续低于当前状态的起始时刻（降级防抖）
// 趋势启动预警器：M5 五信号抢跑，不等 ADX≥30、不等大单边判据攒分
int      g_tw_level = 0;                 // 0 无 / 1 一级（禁逆势加仓）/ 2 二级（禁逆势首单）
int      g_tw_dir   = 0;                 // +1 上涨预警 / -1 下跌预警
int      g_tw_cnt   = 0;                 // 命中信号数
datetime g_tw_log_t = 0;                 // 预警日志限频
// 逆势减仓兜底：单侧浮亏超线 → 只减不加（可选自动平最差一笔）
bool     g_trim_block[2] = {false, false};
datetime g_trim_next  = 0;
datetime g_trim_day   = 0;
int      g_trim_count = 0;
// v1.214 手动解锁：点面板按钮后该侧解除「只减不加」到此截止时间（按侧独立），到点自动恢复
datetime g_trim_manual_until[2] = {0, 0};
// v1.215 C：一次性补仓放行额度（1=本轮放行1笔；转向消失清零，下完一笔也清零）
int      g_trim_once_quota[2] = {0, 0};
// v1.215 超线侧减到0笔后的重开冷却截止（该侧清仓后多久才允许重新开首单）
datetime g_trim_flat_until[2] = {0, 0};

// --- 大单边预测：判据明细（供日志/CSV/复盘，索引 0..11 原判据1..12；v1.314 新增索引12=M5前兆）---
int      g_feat[13];
// 四大类加权评分的中间结果（100 分制、带符号），供日志/面板展示明细
double   g_cat[4];                     // v1.314 权重重配：大周期H4/H1(25) / 中周期M15(25) / 推进突破(40) / 波动持续(10)
double   g_score100 = 0.0;             // 四类合计（-100 ~ +100）
double   g_diag[14];                   // ...now_thrust(12), m5_front(13=v1.314新增)

// 秒级急冲预判：每 2 秒采样一次 Bid 与时间戳（环形缓冲），算最近 FastBurstSec 秒净推进 / M15 ATR
#define  FB_N          61              // 61 点 × 2 秒 ≈ 122 秒，足够覆盖 30 秒窗口
double   g_fb_px[FB_N];
datetime g_fb_ts[FB_N];
int      g_fb_count = 0;
datetime g_fb_last = 0;
double   g_burst    = 0.0;             // 净推进（ATR 单位，带符号：正=涨，负=跌）
int      g_burst_dir = 0;              // 急冲方向：1 涨 / -1 跌 / 0 无
datetime g_burst_log_t[2] = {0, 0};    // 拦单日志限频
// 峰值回撤转向：实时专用，不写 g_feat/g_diag —— 自检回放不受影响
int      g_rev_dir = 0;              // 转向方向：+1 转涨 / -1 转跌 / 0 无（逐 tick 瞬时值，会抖）
int      g_rev_conf_dir = 0;         // 回调解锁确认后的转向方向：需持续 CtBanRevConfirmSec 秒同向才置位，供 CtBanActive 用
int      g_rev_conf_raw = 0;         // 瞬时转向的原始方向（用于检测方向变化、重置确认计时）
datetime g_rev_conf_since = 0;       // 当前转向方向开始时刻（用于确认计时）
double   g_rev_dn  = 0.0;            // 从近期高点回撤（ATR）
double   g_rev_up  = 0.0;            // 从近期低点反弹（ATR）
datetime g_rev_log_t = 0;            // 拦单日志限频
// 逆势硬锁：单边升分到阈值时给逆势侧上锁，期间判据怎么抖都不放行（顺势侧不受影响）
datetime g_adv_lock_until[2] = {0, 0};   // 多/空侧硬锁截止时刻
datetime g_adv_lock_from[2] = {0, 0};    // 多/空侧硬锁起始时刻（最短锁定期用）
int      g_adv_lock_dir  = 0;           // 上锁时的单边方向（+1涨/-1跌），方向反转时立即解锁重判
datetime g_adv_lock_log  = 0;           // 上锁/拦截日志限频
datetime g_adv_calm_from = 0;           // 提前解锁：分数跌回解锁线以下的平静起始时刻（分数回升则清零）
datetime g_adv_release_at = 0;          // 提前解锁后的再上锁冷却截止时刻（避免刚解又立刻锁回去）
bool     g_stalled  = false;         // 横盘衰竭标志：近 StallLookBars 根振幅收窄 → 方向状态应清除
bool     g_stall_rel = false;        // 横盘且已过「趋势三关」→ 才允许解除趋势保护（振幅小≠趋势结束）
datetime g_csv_t = 0;
bool     g_selfcheck_done = false;

// 分数缓存（BigTrendScore 用；自检回放后必须作废）
datetime g_sc_t   = 0;
int      g_sc_val = 0;
int      g_sc_dir = 0;
// v1.261 短周期方向翻转确认状态（仅 BigTrendScore 每秒裁决时用，防边缘抖动来回翻）
int      g_sf_dir      = 0;       // 已确认的短周期方向 +1/-1/0
int      g_sf_raw      = 0;       // 上一秒的原始短周期方向（用于判定"方向刚变化"）
datetime g_sf_since    = 0;       // 原始方向起始时间（确认秒数用）
int      g_sc_raw = 0;   // 纯收盘判据原始分（不含实时升分）：急停闸 FastStopMinScoreV2 专用，防止升分误复活双向停单
// v1.224 B 语义收口：唯一权威趋势方向。每 tick 由 ResolveTrendDirection() 裁决一次，
// 所有「判当前是否逆势」的闸统一读它；各 Compute* 的 g_xxx_dir 降级为证据/快照，仅供面板与评分燃料。
int      g_trend_dir = 0;
// v1.225 P2：横盘放行期 BigTrendScore 会故意把方向清 0（避免面板挂方向/分数闸升分），
// 但权威方向不能跟着消失——否则超 11 笔侧的慢趋势/健康/预警/状态机全部放假。
// 这里记住横盘前最后一个有效方向，横盘期兜底用；≤11 笔侧仍由各闸 InFreePass 放行，不受影响。
int      g_trend_last_dir = 0;
bool     g_trend_stale = false;     // 权威方向是否来自横盘兜底（面板标注用，避免横盘仍挂旧方向误导）
// v1.330 实时方向闸：绕过收盘判据，用实时直冲 g_diag[12] 定方向（与权威方向体系独立）
int      g_rts_dir      = 0;        // 本 tick 原始实时方向（+1涨/-1跌/0震荡）
int      g_rts_conf     = 0;        // 确认后的实时方向（连续同向满 ConfirmSec 秒才认，防抖）
int      g_rts_raw_prev = 0;        // 上一 tick 原始方向（检测方向变化用）
datetime g_rts_since    = 0;        // 当前原始方向起始时刻（确认计时用）
bool     g_rts_force[2] = {false, false};  // 该侧被实时闸判为「顺势且单数<上限」→ 放行（并入 UniForceActive 让行）

//==================================================================
// 通用小工具
//==================================================================
double Ask() { return SymbolInfoDouble(_Symbol, SYMBOL_ASK); }
double Bid() { return SymbolInfoDouble(_Symbol, SYMBOL_BID); }

double SpreadPoints()
{
   double a = Ask(), b = Bid();
   if(a <= 0.0 || b <= 0.0) return 0.0;
   return (a - b) / _Point;
}

int DirOf(const int side) { return (side == SIDE_BUY) ? 1 : -1; }

//==================================================================
// v1.257 统一逆势停侧：把所有逆势闸汇总成一个「该侧是否被拦」状态，驱动面板「停多单/停空单」按钮。
//   设计原则：叠加式——不改动任何现有拦截函数的判定与日志，只在统一层重算一遍并可视化；
//             强制解除期（g_force_open_until>now）该侧所有逆势闸让行，用户可人工 override。
//   汇聚的逆势闸：①分数闸(自动停侧≥3/首单≥5/加仓≥4) ②急停类(HaltBlocks/硬锁/回撤转向/秒级急冲)
//                 ③判据类(慢趋势/健康/衰竭/状态机S3-S4/预警) ④新闻窗口(只拦逆势侧)。
//   不含全局双向闸（≥7分双向停/暂停/点差/保证金）——那些是两侧一起停，不是「逆势侧」。
//==================================================================
bool UniForceActive(const int side)
{
   if(side < 0 || side > 1) return false;
   // v1.330：实时方向闸判该侧「顺势且单数<上限」时，并入强制放行语义——
   //   所有逆势闸（分数硬闸/自动停侧/急停/慢趋势/健康/衰竭/状态机/预警/统一停侧）统一让行，
   //   让实时反转后的顺势侧能真正开仓。安全闸（点差/保证金/总浮亏/保证金/数据）不受影响。
   if(EnableRtSideGateV1 && g_rts_force[side]) return true;
   return (g_force_open_until[side] > TimeCurrent());
}

// 汇总：该 side 是否被任一逆势闸拦截。纯读，复用现有判据函数（均不修改状态）。
//   why: 命中的闸名（逗号分隔），供面板 tooltip。
bool UniAdverseBlocked(const int side, string &why)
{
   why = "";
   if(!EnableUniSideV1) return false;                 // 总开关关：退回 v1.256（不点亮）
   if(UniForceActive(side)) return false;             // 强制解除期：一律视为放行，按钮熄灭

   int dir = 0;
   int sc  = BigTrendScore(dir);
   bool adverse = (dir != 0 && DirOf(side) != dir);   // 该侧是否为逆势侧

   // ① 分数闸
   if(AutoSideOff(side))                              why += "自动停侧, ";
   if(EnableFirstScoreBlockV1 && adverse && EnableBigTrendGuard && sc >= GuardBlockFirstScoreV2) why += "首单分数闸, ";
   // ② 急停类（HaltBlocksSide 内含逆势硬锁/单边急停/回撤转向等已由 GuardHeartbeat 汇总）
   if(HaltBlocksSide(side))                           why += "单边急停, ";
   if(AdverseLocked(side))                            why += "逆势硬锁, ";
   if(FastBurstAgainst(side, FastBurstAtrMult))       why += "秒级急冲, ";
   // ③ 判据类
   if(SlowTrendAgainst(side))                         why += "慢趋势, ";
   if(TrendHealthAgainst(side))                       why += "趋势健康, ";
   if(ExBlocksFirst(side) || ExBlocksAdd(side))       why += "趋势衰竭, ";
   if(TsmBlocksOldDir(side))                          why += "状态机旧向, ";
   if(TwBlocksFirst(side) || TwBlocksAdd(side))       why += "趋势预警, ";
   // ④ 新闻窗口（v1.256 已只拦逆势侧）
   if(NewsBlocksOpen(side))                           why += "新闻窗口, ";

   if(StringLen(why) <= 0) return false;
   if(StringSubstr(why, StringLen(why) - 2) == ", ") why = StringSubstr(why, 0, StringLen(why) - 2);
   return true;
}

// 每 tick 刷新统一状态；状态翻转时记日志（限频由各闸自身日志承担，这里只在翻转点记一条）。
void EvalUniSide()
{
   if(!EnableUniSideV1)
   {
      for(int s = 0; s < 2; s++) { g_uni_off[s] = false; g_uni_why[s] = ""; }
      return;
   }
   datetime now = TimeCurrent();
   for(int s = 0; s < 2; s++)
   {
      string why = "";
      bool blocked = UniAdverseBlocked(s, why);
      if(UniForceActive(s))
      {
         if(g_uni_off[s])
         {
            PrintFormat("【统一停侧·强制解除】%s侧点击强制放行 %d 分钟（%s侧逆势闸暂让行，到期自动恢复判定）",
                        (s == SIDE_BUY ? "多" : "空"), UniForceOpenMinV1, (s == SIDE_BUY ? "多" : "空"));
         }
         g_uni_off[s] = false;
         g_uni_why[s] = "强制放行中(" + IntegerToString((int)MathCeil((g_force_open_until[s] - now) / 60.0)) + "分)";
         continue;
      }
      if(blocked && !g_uni_off[s])
      {
         int d = 0; BigTrendScore(d);
         g_uni_dir[s] = d;
         PrintFormat("【统一停侧·亮灯】%s侧被拦（%s）→「%s」按钮亮红；点击可强制放行 %d 分钟",
                     (s == SIDE_BUY ? "多" : "空"), why,
                     (s == SIDE_BUY ? "停多单" : "停空单"), UniForceOpenMinV1);
      }
      else if(!blocked && g_uni_off[s])
      {
         PrintFormat("【统一停侧·熄灭】%s侧逆势条件消失 →「%s」按钮恢复（强制放行需等冷却结束）",
                     (s == SIDE_BUY ? "多" : "空"), (s == SIDE_BUY ? "停多单" : "停空单"));
      }
      g_uni_off[s] = blocked;
      g_uni_why[s] = why;
   }
}

// v1.257「停多单/停空单」统一按钮点击处理：
//   ① 该侧处于强制解除冷却中 → 点击=提前结束冷却，恢复逆势闸判定
//   ② 该侧被自动逆势闸点亮（g_uni_off=true）→ 点击=强制解除并冷却 UniForceOpenMinV1 分钟
//   ③ 其余（正常态）→ 切换手动停单位（保留 v1.255 前手动按钮语义）
void HandleSideBtn(const int side)
{
   string nm = (side == SIDE_BUY ? "多" : "空");
   // v1.330：这里只处理「手动强制放行」的提前结束，用原始时间判断——
   //   不能用 UniForceActive()（它现已含实时闸放行），否则实时顺势侧点按钮会被误判为"结束强制放行"。
   if(g_force_open_until[side] > TimeCurrent())
   {
      g_force_open_until[side] = 0;
      g_autoside_off[side] = false;
      g_autoside_low_since[side] = 0;
      PrintFormat("【面板】提前结束%s侧强制放行，逆势闸立即恢复判定", nm);
      return;
   }
   if(EnableUniSideV1 && g_uni_off[side])
   {
      g_force_open_until[side] = TimeCurrent() + UniForceOpenMinV1 * 60;
      g_autoside_off[side] = false;        // 清掉 v1.255 自动位，确保强制期真正放行
      g_autoside_low_since[side] = 0;
      g_uni_off[side] = false;             // 立即熄灭，不等下一 tick
      g_uni_why[side]  = "强制放行中(" + IntegerToString(UniForceOpenMinV1) + "分)";
      PrintFormat("【面板】强制解除%s侧逆势拦截 %d 分钟（%s侧首单+加仓都放行；到期若逆势仍在会自动重新点亮）",
                  nm, UniForceOpenMinV1, nm);
      return;
   }
   g_side_off[side] = !g_side_off[side];
   PrintFormat("【面板】%s%s单开单（首单+加仓）", nm, g_side_off[side] ? "手动停止" : "恢复");
}

int LotDigits()
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) return 2;
   int    d = 0;
   double v = step;
   while(d < 8 && MathAbs(v - MathRound(v)) > 1e-9) { v *= 10.0; d++; }
   return d;
}

double NormalizeLots(double lots)
{
   double minlot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double maxlot = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double step   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step   <= 0.0) step   = 0.01;
   if(minlot <= 0.0) minlot = 0.01;

   lots = MathRound(lots / step) * step;
   if(lots > maxlot) lots = maxlot;
   if(lots < minlot - step * 0.5) return 0.0;   // 不足最小手数：视为不能下单
   return NormalizeDouble(lots, LotDigits());
}

double BufValue(const int handle, const int index, const int shift = 0)
{
   if(handle == INVALID_HANDLE) return 0.0;
   double b[];
   if(CopyBuffer(handle, index, shift, 1, b) != 1) return 0.0;
   return b[0];
}

//==================================================================
// 持仓统计（本品种 / 本方向）
// ManageAllMagics=true 时不再看魔术号：手动单、别的EA的单、任何 magic 都算进来。
//==================================================================
bool IsMine(const ulong ticket)
{
   if(!PositionSelectByTicket(ticket)) return false;
   if(PositionGetString(POSITION_SYMBOL) != _Symbol) return false;
   if(!ManageAllMagics && (long)PositionGetInteger(POSITION_MAGIC) != MagicNumberV2) return false;
   return true;
}

// 顺势链单：备注带「★顺」标记。链单完全独立于普通网格——不占手数阶梯、
// 不进统一止盈线、不参与网格防火墙/动态止盈，只受自己的逐单TP和回撤保护约束。
bool IsChainTicket(const ulong ticket)
{
   if(!PositionSelectByTicket(ticket)) return false;
   return (StringFind(PositionGetString(POSITION_COMMENT), "★顺") >= 0);
}

// 深水补丁单：备注带「★深」标记。与网格/顺势链完全独立——不占网格阶梯、
// 不进统一止盈线、不进网格手数上限，只受自己的回撤止盈/硬止损约束。
bool IsDeepTicket(const ulong ticket)
{
   if(!PositionSelectByTicket(ticket)) return false;
   return (StringFind(PositionGetString(POSITION_COMMENT), "★深") >= 0);
}

// v1.183 追势单：备注带「★追」标记。第四独立通道——不占网格阶梯/手数/均价/止盈，
// 不被顺势链/深水管理带走，只有自己的 500 点 TP（不加保护，用户拍板）。
bool IsRushTicket(const ulong ticket)
{
   if(!PositionSelectByTicket(ticket)) return false;
   return (StringFind(PositionGetString(POSITION_COMMENT), "★追") >= 0);
}

// v1.335 双向锁仓单：备注带「★锁」标记。独立单种——不占网格阶梯/手数/均价/止盈/硬顶，
//   也不参与动态止盈/统一止盈线/逐单止盈；只保留在对冲池里，作为配对解套的弹药或被平对象。
//   自身不设独立止盈，靠对冲解套配对平掉。
bool IsLockTicket(const ulong ticket)
{
   if(!PositionSelectByTicket(ticket)) return false;
   return (StringFind(PositionGetString(POSITION_COMMENT), "★锁") >= 0);
}

// v1.348 达线锚点单判定：网格单（非★顺/★深/★追/★锁）且单笔手数≥LotStopLotV1(0.09)。
//   这是"单笔达线→反向开0.1★锁"的锚点，必须始终留在持仓里，否则达线状态丢失、反向★锁/持续对冲链断裂。
//   止盈落袋(v1.347 CloseProfitSmallFirst)与配对解套(v1.348 HedgePairClose/HedgeCrossClose)都不得平它。
//   ★锁单(IsLockTicket)本身不是锚点——它是配对解套的专用弹药，允许被配平平掉。
bool IsAnchorTicket(const ulong ticket)
{
   if(ticket == 0 || !IsMine(ticket)) return false;
   if(IsChainTicket(ticket) || IsDeepTicket(ticket) || IsRushTicket(ticket) || IsLockTicket(ticket)) return false;
   if(!PositionSelectByTicket(ticket)) return false;
   double anchor = NormalizeLots(LotStopLotV1);
   if(anchor <= 0.0) anchor = 0.09;
   return (NormalizeLots(PositionGetDouble(POSITION_VOLUME)) >= anchor - 1e-8);
}

// v1.349 对冲顺序：解套目标(被平掉的逆势单)按【手数从大到小】选——
//   先平 0.08 再 0.07…最后 0.01；达线锚点(≥0.09网格单)统一排到最后收尾(不再是永久豁免)。
//   规则优先级：①非锚点 优于 锚点(0.09最后) ②都非锚点→手数大优先 ③同类同手数→开仓时间早优先。
//   返回 true = cand 比 cur 更该先被对冲平掉。haveCur=false 时 cand 无条件入选。
bool BetterHedgeTarget(const double candVol, const bool candAnchor, const datetime candTime,
                       const bool haveCur, const double curVol, const bool curAnchor, const datetime curTime)
{
   if(!haveCur) return true;
   if(candAnchor != curAnchor) return (!candAnchor);          // 非锚点优先，锚点(≥0.09)排最后
   if(!candAnchor && MathAbs(candVol - curVol) > 1e-8)
      return (candVol > curVol);                              // 手数从大到小
   return (candTime < curTime);                               // 同手数按开仓时间 FIFO
}

// 统计网格持仓时排除链单 + 深水单 + 追势单（传 include_special=true 可拿到含特殊单的全部笔数）
int CountPositions(const int side, const bool exclude_chain = true)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(exclude_chain && (IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t))) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      n++;
   }
   return n;
}

int ChainCountAll()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(!IsChainTicket(t)) continue;
      n++;
   }
   return n;
}

// v1.189 A：链整体浮盈（只统计★顺单，含库存费）——用于回撤保护武装判定与亏损硬上限
double ChainProfitMoney()
{
   double p = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(!IsChainTicket(t)) continue;
      p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return p;
}

// v1.184：当前市场上存在的★追单笔数（不分多空）——「一次只能存在一笔」靠实时持仓判断，重挂也不失效
int RushCountAll()
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(!IsRushTicket(t)) continue;
      n++;
   }
   return n;
}

// v1.228：彻底取消「≤11笔放行」概念——所有单子（含首单）一律过全部行情拦截闸门。
// 保留函数体与 side 参数，恒返回 false，避免改动 30+ 处调用点；资金/浮亏/时段/点差/保证金等底线风控本就不走这里。
bool InFreePass(const int side)
{
   return false;                              // v1.228：全单过闸，不再有放行期
}

// 逆势禁令门控（v1.228）：v1.227 起 g_ctban_on 默认开且常驻，禁令恒生效、回调不解锁。
// v1.228 取消「≤11笔放行」后，原先「≤11笔自动关闭」分支已删除（InFreePass 恒 false，无放行期）。
// 下方分支仅在用户手动关掉「逆势禁令」按钮后才有意义：回调转向持续确认够秒数时自动放开补仓摊平。
bool CtBanActive(const int side)
{
   if(g_ctban_on) return true;                 // 面板开（v1.227 起默认开）：始终启用，回调不解锁
   // 手动关掉禁令后：行情朝该侧回调转向持续确认 → 自动放开，让网格补仓摊平解套。
   // 用 g_rev_conf_dir（已确认方向）而非瞬时 g_rev_dir，防价格边缘抖动导致禁令反复开关漏单。
   if(EnableReversal && g_rev_conf_dir != 0 && g_rev_conf_dir == DirOf(side)) return false;
   return true;
}

// 日志文案：判据命中时如实说明这道禁令当前是否真拦截，避免「喊禁止实际放行」误导。
// dir>0 上涨 → 逆势侧=空；dir<0 下跌 → 逆势侧=多。
string CtBanLogText(const int dir)
{
   if(dir == 0) return "仅报警·未拦截（方向未明确）";
   int adv = (dir > 0) ? SIDE_SELL : SIDE_BUY;
   if(CtBanActive(adv)) return "禁止逆势开仓";
   return "仅报警·未拦截（逆势禁令已手动关闭，或回调转向持续确认→自动放开补仓；v1.228 已无≤11笔放行）";
}

double SideLots(const int side)
{
   double v = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 链单/深水单不占网格手数上限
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
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 链单/深水单不进网格浮亏口径
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return p;
}

double TotalFloatingMoney()
{
   return SideProfitMoney(SIDE_BUY) + SideProfitMoney(SIDE_SELL);
}

double SideAvgPrice(const int side)
{
   double lots = 0.0, sum = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 链单/深水单不进网格均价
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      lots += v;
      sum  += PositionGetDouble(POSITION_PRICE_OPEN) * v;
   }
   if(lots <= 0.0) return 0.0;
   return sum / lots;
}

// 该方向均价相对现价的盈利点数（多：bid-均价；空：均价-ask）
double SideProfitPoints(const int side)
{
   if(CountPositions(side) <= 0) return 0.0;
   double avg = SideAvgPrice(side);
   if(side == SIDE_BUY) return (Bid() - avg) / _Point;
   return (avg - Ask()) / _Point;
}
//==================================================================
// 第二层（分层网格）辅助：二层单备注带「|L2」，靠备注区分层
// layer: 0=全部（一层+二层合并=摊平口径） 1=只一层 2=只二层
//==================================================================
int GL() { return (g_l2_on ? 2 : 0); }   // 网格层选择：二层开→网格逻辑只看二层；关→看全部

bool PosIsL2(const ulong ticket)
{
   if(!PositionSelectByTicket(ticket)) return false;
   string c = PositionGetString(POSITION_COMMENT);
   return (StringFind(c, "|L2") >= 0 || StringFind(c, "第二层") >= 0);   // 兼容新旧二层备注
}

bool PosInLayer(const ulong ticket, const int layer)
{
   if(layer == 0) return true;
   bool l2 = PosIsL2(ticket);
   return (layer == 2) ? l2 : !l2;
}

int CountL(const int side, const int layer)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 链单/深水单不占网格阶梯
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      n++;
   }
   return n;
}

//==================================================================
// v1.330 实时方向闸：绕过收盘判据，只用实时直冲 g_diag[12] 定方向。
//   g_diag[12] = (现价 − 2根M15前开盘) / M15_ATR，由 ComputeFeatures 每帧刷新，
//   几秒就有读数、不等 H4/H1/M15 收盘——解决「V型反转收盘判据还锁在旧方向」的滞后。
//   规则（用户 2026-12-16 确认的方案A）：
//     · |实时直冲| < RtSideGateAtrV1 → 震荡，本闸不介入（g_rts_conf=0，两侧不强制放行）
//     · 方向连续同向满 RtSideGateConfirmSecV1 秒 → 确认到 g_rts_conf（防抖）
//     · 确认后：实时顺势侧且单数 < RtSideGateMaxCountV1 → g_rts_force[side]=true（让所有逆势闸让行）
//               实时顺势侧但单数 ≥ 上限 → 不放行（保留拦截，止住继续铺单）
//               实时逆势侧 → g_rts_force=false，逆势闸照常拦
//   只影响放行/拦截，不改 BigTrendScore 全局方向、不加任何止损/强平。
//==================================================================
void ComputeRtSideGate()
{
   if(!EnableRtSideGateV1)
   {
      g_rts_dir = 0; g_rts_conf = 0; g_rts_raw_prev = 0; g_rts_since = 0;
      g_rts_force[0] = g_rts_force[1] = false;
      return;
   }

   // 原始实时方向：仅取实时直冲，完全绕开收盘判据 dir
   int raw = 0;
   if(MathAbs(g_diag[12]) >= RtSideGateAtrV1)
      raw = (g_diag[12] > 0.0 ? 1 : -1);
   g_rts_dir = raw;

   datetime now = TimeCurrent();
   // 方向变化（含归0）→ 重起确认计时
   if(raw != g_rts_raw_prev)
   {
      g_rts_raw_prev = raw;
      g_rts_since    = now;
   }
   // 连续同向满确认秒数才认；归0（震荡）立即清确认
   if(raw == 0)
      g_rts_conf = 0;
   else if(now - g_rts_since >= (datetime)RtSideGateConfirmSecV1)
      g_rts_conf = raw;

   // 每侧放行：实时顺势侧 + 单数<上限
   for(int s = 0; s < 2; s++)
   {
      bool favor = (g_rts_conf != 0 && DirOf(s) == g_rts_conf);
      int  cnt   = CountL(s, GL());
      bool pass  = (favor && cnt < RtSideGateMaxCountV1);
      if(g_rts_force[s] != pass)
      {
         g_rts_force[s] = pass;
         PrintFormat("【实时方向闸】实时%s %s侧%s（单数%d/%d）",
                     (g_rts_conf > 0 ? "涨" : (g_rts_conf < 0 ? "跌" : "震荡")),
                     (s == SIDE_BUY ? "多" : "空"),
                     (pass ? "放行·覆盖逆势闸" : "不放行·逆势闸照常"),
                     cnt, RtSideGateMaxCountV1);
      }
   }
}

double AvgL(const int side, const int layer)
{
   double lots = 0.0, sum = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 链单/深水单不进网格均价
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      double v = PositionGetDouble(POSITION_VOLUME);
      lots += v;
      sum  += PositionGetDouble(POSITION_PRICE_OPEN) * v;
   }
   if(lots <= 0.0) return 0.0;
   return sum / lots;
}

double LotsL(const int side, const int layer)
{
   double lots = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 链单/深水单不占网格手数
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      lots += PositionGetDouble(POSITION_VOLUME);
   }
   return lots;
}

double LayerProfitPoints(const int side, const int layer)
{
   if(CountL(side, layer) <= 0) return 0.0;
   double avg = AvgL(side, layer);
   if(side == SIDE_BUY) return (Bid() - avg) / _Point;
   return (avg - Ask()) / _Point;
}


// 该方向「最后一笔」的浮亏点数（加仓触发依据，含点差）
double LastOrderLossPoints(const int side, const int layer = 0)
{
   datetime newest = 0;
   ulong    best   = 0;
   double   open   = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 只看网格最后一单
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      datetime tm = (datetime)PositionGetInteger(POSITION_TIME);
      if(tm > newest || (tm == newest && t > best))
      {
         newest = tm;
         best   = t;
         open   = PositionGetDouble(POSITION_PRICE_OPEN);
      }
   }
   if(best == 0) return 0.0;
   if(side == SIDE_BUY) return (open - Bid()) / _Point;
   return (Ask() - open) / _Point;
}

// 该方向「最后一笔」的开仓价（补仓三关用它算「停单期极值到逆势单的缺口」）
double LastOrderOpenPrice(const int side, const int layer = 0)
{
   datetime newest = 0;
   ulong    best   = 0;
   double   open   = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 只看网格最后一单（深水锚点也用它）
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      datetime tm = (datetime)PositionGetInteger(POSITION_TIME);
      if(tm > newest || (tm == newest && t > best))
      {
         newest = tm;
         best   = t;
         open   = PositionGetDouble(POSITION_PRICE_OPEN);
      }
   }
   return open;
}

//==================================================================
// 止盈目标与挂单
//==================================================================
//------------------------------------------------------------------
// 波动自适应倍数：H1 ATR 相对基准波动放大 → 网格间隔、止盈同步放大。
// 100 点间隔（=$1）在 H1 ATR=$21 的行情里，一根 K 线就走穿 20 层；
// 90 点止盈扣掉 22 点点差，摩擦占 24%。放大后同样 40 层能覆盖 4 倍的价格空间。
//------------------------------------------------------------------
double AtrAdaptMult()
{
   if(!EnableAtrAdaptive) return 1.0;
   double atr = BufValue(g_h_atr, 0, 0);
   if(atr <= 0.0 || AtrAdaptRef <= 0.0) return 1.0;
   double m = atr / AtrAdaptRef;
   if(m < AtrAdaptMinMult) m = AtrAdaptMinMult;
   if(m > AtrAdaptMaxMult) m = AtrAdaptMaxMult;
   return m;
}

double TargetPoints(const int count)
{
   double t = InitialTpPoints - DecreaseTpPoints * (double)count;
   if(t < MinTpPoints) t = MinTpPoints;
   if(TpUseAtrAdapt) t *= AtrAdaptMult();      // 止盈随波动放大；默认关=参考EA原版（100点递减）

   // v1.290 深套止盈压缩：深套区（默认第15笔起）把目标线性压向 DeepTpTargetPtsV1，
   // 让止盈线贴近均价/现价，反弹少许即可整篮落袋。压缩只降不升（不抬高目标）。
   if(EnableDeepTpCompressV1 && count >= DeepTpCompressStartV1 && DeepTpCompressSpanV1 > 0)
   {
      double span = (double)(count - DeepTpCompressStartV1) / (double)DeepTpCompressSpanV1;
      if(span > 1.0) span = 1.0;
      double compressed = t + (DeepTpTargetPtsV1 - t) * span;
      if(compressed < t) t = compressed;
   }

   double floor_pts = SpreadPoints() + TpMinProfitPoints;
   if(t < floor_pts) t = floor_pts;
   return t;
}

//------------------------------------------------------------------
// 逐单追踪止盈（= GGR v1.03 的「逐单动态止盈」）：默认关，面板按钮开关。
// 每笔订单各自记浮盈峰值：浮盈 ≥ 单笔目标×DynTpArmPercent 后武装；
// 峰值回落 ≥DynTpGiveBackPct% 或停滞 ≥DynTpStallSeconds 秒 → 单独平掉那一笔。
// 止盈距离始终用固定公式，不改 TP。
//------------------------------------------------------------------

//------------------------------------------------------------------
// 逐单追踪止盈（= 上一版 GGR v1.03 的「逐单动态止盈」原样移植）
// 层内多笔时，整方向均价浮盈被深处亏损单压着，离触发线差很远，
// 而其中每一笔其实都闪过 50~90 点浮盈——所以按 ticket 逐笔记峰值：
// 浮盈 ≥ 单笔目标×ArmPercent 后开始追踪，从峰值回落 GiveBack% 或
// 停滞 StallSeconds 秒未创新高，就把那一笔单独平掉，与其他单子无关。
// 浮盈转负则峰值作废重新起算（不拿旧峰值砍新亏损）。
//------------------------------------------------------------------
ulong    g_tr_tk[];      // 持仓 ticket
double   g_tr_peak[];    // 该笔浮盈峰值（点）
double   g_tr_money[];   // 峰值时刻的浮盈金额
datetime g_tr_time[];    // 峰值时间（停滞计时）
bool     g_tr_armed[];   // 是否已过触发线

// v1.336 ★锁单独立动态止盈状态（放在此处供 ManageLockTrail 使用；与网格单 g_tr_* 完全分开）
ulong    g_lktk[];       // ★锁单 ticket
double   g_lkpeak[];     // 浮盈峰值（点）
double   g_lkmoney[];    // 峰值时刻浮盈金额
datetime g_lktime[];     // 峰值时间（停滞计时）
bool     g_lkarmed[];    // 是否已过武装线

int TrailIndex(const ulong ticket)
{
   int n = ArraySize(g_tr_tk);
   for(int i = 0; i < n; i++)
      if(g_tr_tk[i] == ticket) return i;
   return -1;
}

void TrailRemoveAt(const int idx)
{   int n = ArraySize(g_tr_tk);
   if(idx < 0 || idx >= n) return;
   int last = n - 1;
   g_tr_tk[idx]    = g_tr_tk[last];
   g_tr_peak[idx]  = g_tr_peak[last];
   g_tr_money[idx] = g_tr_money[last];
   g_tr_time[idx]  = g_tr_time[last];
   g_tr_armed[idx] = g_tr_armed[last];
   ArrayResize(g_tr_tk, last);
   ArrayResize(g_tr_peak, last);
   ArrayResize(g_tr_money, last);
   ArrayResize(g_tr_time, last);
   ArrayResize(g_tr_armed, last);
}

void TrailAdd(const ulong ticket, const double pts, const double money)
{
   int n = ArraySize(g_tr_tk);
   ArrayResize(g_tr_tk, n + 1);
   ArrayResize(g_tr_peak, n + 1);
   ArrayResize(g_tr_money, n + 1);
   ArrayResize(g_tr_time, n + 1);
   ArrayResize(g_tr_armed, n + 1);
   g_tr_tk[n]    = ticket;
   g_tr_peak[n]  = (pts > 0.0 ? pts : 0.0);
   g_tr_money[n] = (money > 0.0 ? money : 0.0);
   g_tr_time[n]  = (pts > 0.0 ? TimeCurrent() : 0);
   g_tr_armed[n] = false;
}

void TrailReset(const int idx)
{
   if(idx < 0 || idx >= ArraySize(g_tr_tk)) return;
   g_tr_peak[idx]  = 0.0;
   g_tr_money[idx] = 0.0;
   g_tr_time[idx]  = 0;
   g_tr_armed[idx] = false;
}

// 任一侧追踪开着就算开
bool TrailAny()
{
   if(!EnableDynTrailV1) return false;   // v1.284 总开关关：动态止盈彻底禁用（面板显示/按钮判断统一走这里）
   return (g_trail_side[0] || g_trail_side[1]);
}

// 关掉某一侧追踪时，把该侧的逐单记录清掉（重开后从零开始记峰值）
void TrailClearSide(const int side)
{
   for(int i = ArraySize(g_tr_tk) - 1; i >= 0; i--)
   {
      if(!PositionSelectByTicket(g_tr_tk[i])) { TrailRemoveAt(i); continue; }
      int s = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? SIDE_BUY : SIDE_SELL);
      if(s == side) TrailRemoveAt(i);
   }
}

int TrailTrackedCount(const int side)
{
   int n = 0;
   for(int i = 0; i < ArraySize(g_tr_armed); i++)
   {
      if(!g_tr_armed[i]) continue;
      if(i < ArraySize(g_tr_tk) && PositionSelectByTicket(g_tr_tk[i]))
      {
         int s = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? SIDE_BUY : SIDE_SELL);
         if(s == side) n++;
      }
      else n++;   // ticket 已不在，按原侧记也行，宁可显示不让它消失
   }
   return n;
}

// 返回平掉的笔数；>0 时持仓集合变了，调用方下一 tick 重算
int ManageOrderTrail()
{
   if(!EnableDynTrailV1) return 0;       // v1.284 总开关关：彻底不执行追踪止盈
   if(!g_trail_side[0] && !g_trail_side[1]) return 0;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return 0;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) return 0;
   datetime now = TimeCurrent();

   // 清掉已不在的 ticket（被止盈线/手动平掉的）
   for(int i = ArraySize(g_tr_tk) - 1; i >= 0; i--)
      if(!PositionSelectByTicket(g_tr_tk[i])) TrailRemoveAt(i);

   int closed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(!ManageAllMagics && (ulong)PositionGetInteger(POSITION_MAGIC) != (ulong)MagicNumberV2) continue;
      if(IsChainTicket(tk) || IsDeepTicket(tk) || IsRushTicket(tk) || IsLockTicket(tk)) continue;  // 链单/深水单走自己的出场，不参与动态止盈

      ENUM_POSITION_TYPE type = (ENUM_POSITION_TYPE)PositionGetInteger(POSITION_TYPE);
      int    side = (type == POSITION_TYPE_BUY ? SIDE_BUY : SIDE_SELL);
      if(!g_trail_side[side]) continue;         // 该侧追踪未开，只记账不管（下面 TrailAdd 也不会发生）
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double pts  = (side == SIDE_BUY ? (bid - open) : (open - ask)) / _Point;
      double money = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      double target = TargetPoints(1);          // 单笔按 1 笔的目标算触发线
      if(target <= 0.0) continue;

      int idx = TrailIndex(tk);
      if(idx < 0) { TrailAdd(tk, pts, money); continue; }
      if(pts <= 0.0 || money <= 0.0) { TrailReset(idx); continue; }

      if(pts > g_tr_peak[idx])
      {
         g_tr_peak[idx]  = pts;
         g_tr_money[idx] = money;
         g_tr_time[idx]  = now;
      }
      double arm = target * DynTpArmPercent / 100.0;
      if(g_tr_peak[idx] < arm) continue;           // 没到触发线，继续攒峰值
      if(g_tr_money[idx] < DynTpMinMoney) continue;
      bool was = g_tr_armed[idx];
      g_tr_armed[idx] = true;
      if(!was)
         PrintFormat("【追踪】开始追踪 %s #%I64u 峰值 %.1f 点（触发线 %.1f 点），回落 %.0f%% 或停滞 %d 秒即平这一笔",
                     (side == SIDE_BUY ? "多" : "空"), tk, g_tr_peak[idx], arm,
                     DynTpGiveBackPct, DynTpStallSeconds);

      double peak = g_tr_peak[idx];
      double giveback = peak - pts;
      string why = "";
      if(DynTpGiveBackPct > 0.0 && giveback >= peak * DynTpGiveBackPct / 100.0)
         why = StringFormat("峰值%.0f点回落%.0f点(≥%.0f%%)", peak, giveback, DynTpGiveBackPct);
      else if(DynTpStallSeconds > 0 && now - g_tr_time[idx] >= DynTpStallSeconds)
         why = StringFormat("峰值%.0f点停滞%d秒未创新高", peak, DynTpStallSeconds);
      if(why == "") continue;

      double vol = PositionGetDouble(POSITION_VOLUME);
      if(trade.PositionClose(tk))
      {
         PrintFormat("【追踪落袋】%s #%I64u %.2f手 浮盈 %.1f 点 / %+.2f（%s）",
                     (side == SIDE_BUY ? "多" : "空"), tk, vol, pts, money, why);
         TrailRemoveAt(idx);
         closed++;
      }
   }
   if(closed > 0)
   {
      UpdateSideTP(SIDE_BUY);    // 剩余单子的均价/止盈线跟着重算
      UpdateSideTP(SIDE_SELL);
   }
   return closed;
}


//==================================================================
// v1.336 ★锁单独立动态止盈：只扫 IsLockTicket() 的★锁单，与网格单动态止盈(ManageOrderTrail)完全分开。
//   逻辑抄逐单追踪：浮盈≥LockTrailArmPtsV1点武装 → 记峰值 → 从峰值回落≥LockTrailGiveBackPctV1%
//   或停滞≥LockTrailStallSecV1秒 → 单独平掉那一笔★锁单（防止锁仓单浮盈回吐被套）。
//   浮盈转负 → 峰值作废重起算。不受 EnableDynTrailV1(网格动态止盈总开关)影响，独立开关 EnableLockTrailV1。
//   注意：★锁单靠解套配对平仓是另一条路径；本函数是"落袋"路径，二者共用持仓，谁先满足谁平。
//==================================================================
int LockTrailIndex(const ulong ticket)
{
   int n = ArraySize(g_lktk);
   for(int i = 0; i < n; i++)
      if(g_lktk[i] == ticket) return i;
   return -1;
}

void LockTrailRemoveAt(const int idx)
{
   int n = ArraySize(g_lktk);
   if(idx < 0 || idx >= n) return;
   int last = n - 1;
   g_lktk[idx]    = g_lktk[last];
   g_lkpeak[idx]  = g_lkpeak[last];
   g_lkmoney[idx] = g_lkmoney[last];
   g_lktime[idx]  = g_lktime[last];
   g_lkarmed[idx] = g_lkarmed[last];
   ArrayResize(g_lktk, last);
   ArrayResize(g_lkpeak, last);
   ArrayResize(g_lkmoney, last);
   ArrayResize(g_lktime, last);
   ArrayResize(g_lkarmed, last);
}

void LockTrailAdd(const ulong ticket, const double pts, const double money)
{
   int n = ArraySize(g_lktk);
   ArrayResize(g_lktk, n + 1);
   ArrayResize(g_lkpeak, n + 1);
   ArrayResize(g_lkmoney, n + 1);
   ArrayResize(g_lktime, n + 1);
   ArrayResize(g_lkarmed, n + 1);
   g_lktk[n]    = ticket;
   g_lkpeak[n]  = (pts > 0.0 ? pts : 0.0);
   g_lkmoney[n] = (money > 0.0 ? money : 0.0);
   g_lktime[n]  = (pts > 0.0 ? TimeCurrent() : 0);
   g_lkarmed[n] = false;
}

void LockTrailReset(const int idx)
{
   if(idx < 0 || idx >= ArraySize(g_lktk)) return;
   g_lkpeak[idx]  = 0.0;
   g_lkmoney[idx] = 0.0;
   g_lktime[idx]  = 0;
   g_lkarmed[idx] = false;
}

int ManageLockTrail()
{
   if(!EnableLockTrailV1) return 0;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return 0;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   if(bid <= 0.0 || ask <= 0.0) return 0;
   datetime now = TimeCurrent();

   // 清掉已不在的★锁单（被解套配对/手动平掉的）
   for(int i = ArraySize(g_lktk) - 1; i >= 0; i--)
      if(!PositionSelectByTicket(g_lktk[i])) LockTrailRemoveAt(i);

   int closed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !PositionSelectByTicket(tk)) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(!IsMine(tk) || !IsLockTicket(tk)) continue;   // 只扫★锁单

      int    side  = (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? SIDE_BUY : SIDE_SELL);
      double open  = PositionGetDouble(POSITION_PRICE_OPEN);
      double pts   = (side == SIDE_BUY ? (bid - open) : (open - ask)) / _Point;
      double money = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      int idx = LockTrailIndex(tk);
      if(idx < 0) { LockTrailAdd(tk, pts, money); continue; }
      if(pts <= 0.0 || money <= 0.0) { LockTrailReset(idx); continue; }

      if(pts > g_lkpeak[idx])
      {
         g_lkpeak[idx]  = pts;
         g_lkmoney[idx] = money;
         g_lktime[idx]  = now;
      }

      if(g_lkpeak[idx] < LockTrailArmPtsV1) continue;
      if(g_lkmoney[idx] < LockTrailMinMoneyV1) continue;
      bool was = g_lkarmed[idx];
      g_lkarmed[idx] = true;
      if(!was)
         PrintFormat("【锁单追踪】开始追踪 %s★锁 #%I64u 峰值 %.1f 点（武装线 %.1f 点），回落 %.0f%% 或停滞 %d 秒即落袋",
                     (side == SIDE_BUY ? "多" : "空"), tk, g_lkpeak[idx], LockTrailArmPtsV1,
                     LockTrailGiveBackPctV1, LockTrailStallSecV1);

      double peak = g_lkpeak[idx];
      double giveback = peak - pts;
      string why = "";
      if(LockTrailGiveBackPctV1 > 0.0 && giveback >= peak * LockTrailGiveBackPctV1 / 100.0)
         why = StringFormat("峰值%.0f点回落%.0f点(≥%.0f%%)", peak, giveback, LockTrailGiveBackPctV1);
      else if(LockTrailStallSecV1 > 0 && now - g_lktime[idx] >= LockTrailStallSecV1)
         why = StringFormat("峰值%.0f点停滞%d秒未创新高", peak, LockTrailStallSecV1);
      if(why == "") continue;

      double vol = PositionGetDouble(POSITION_VOLUME);
      if(trade.PositionClose(tk))
      {
         PrintFormat("【锁单落袋】%s★锁 #%I64u %.2f手 浮盈 %.1f 点 / %+.2f（%s）",
                     (side == SIDE_BUY ? "多" : "空"), tk, vol, pts, money, why);
         LockTrailRemoveAt(idx);
         closed++;
      }
   }
   return closed;
}


//------------------------------------------------------------------
// 只平某一层：0=全部（同 CloseSide） 1=只一层 2=只二层（第二层防火墙落袋用）
//------------------------------------------------------------------
int CloseLayer(const int side, const int layer, const string reason)
{
   int    closed = 0;
   double profit = 0.0;
   double lots   = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;                       // 深水单独立出场，不被网格层平仓带走
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      profit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      lots   += PositionGetDouble(POSITION_VOLUME);
      if(trade.PositionClose(t)) closed++;
   }
   if(closed > 0)
      PrintFormat("【平仓·%s】%s %d 笔 %.2f 手，盈亏 %.2f",
                  reason, (side == SIDE_BUY ? "多单" : "空单"), closed, lots, profit);
   return closed;
}

//==================================================================
// v1.347 止盈落袋专用：按手数【从小到大】逐笔平，达线锚点单(单笔≥LotStopLotV1,默认0.09)豁免保留。
//   用户实测：旧 CloseSide 倒序遍历把 0.09 达线锚点也平掉 → maxLot 回落、反向★锁/持续对冲链受扰。
//   改为小单优先平 + 留 0.09 锚点：锚点一直在持仓 → 达线状态稳定 → 反向 0.1★锁持续开、持续配平逆势单。
//   layer=0 平该侧全部；1/2 只平对应层（PosInLayer 口径，与 CloseLayer 一致）。
//   注意：只用于【止盈落袋】；强平/止损/手动全平仍走 CloseSide/CloseLayer 全平语义，不受影响。
//==================================================================
int CloseProfitSmallFirst(const int side, const int layer, const string reason)
{
   ulong  tk[];
   double vol[];
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // ★锁/深/追 不参与网格止盈
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(layer != 0 && !PosInLayer(t, layer)) continue;
      if(!PositionSelectByTicket(t)) continue;
      ArrayResize(tk, n + 1);
      ArrayResize(vol, n + 1);
      tk[n]  = t;
      vol[n] = NormalizeLots(PositionGetDouble(POSITION_VOLUME));
      n++;
   }
   // 手数升序（小单先平）
   for(int i = 0; i < n - 1; i++)
      for(int j = i + 1; j < n; j++)
         if(vol[j] < vol[i] - 1e-9)
         {
            double tv = vol[i]; vol[i] = vol[j]; vol[j] = tv;
            ulong  tt = tk[i];  tk[i]  = tk[j];  tk[j]  = tt;
         }

   double anchorLine = NormalizeLots(LotStopLotV1);
   if(anchorLine <= 0.0) anchorLine = 0.09;
   int    closed = 0, kept = 0;
   double profit = 0.0, lots = 0.0;
   for(int i = 0; i < n; i++)
   {
      if(!PositionSelectByTicket(tk[i])) continue;
      if(vol[i] >= anchorLine - 1e-8) { kept++; continue; }   // v1.347 达线锚点豁免：0.09 留持仓当锚点
      profit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      lots   += vol[i];
      if(trade.PositionClose(tk[i])) closed++;
   }
   if(closed > 0)
   {
      PrintFormat("【止盈落袋 v1.347】%s 平掉%d笔%.2f手 盈亏%.2f｜保留达线锚点%d笔(单笔≥%.2f手,留作反向0.2★锁持续对冲)",
                  (side == SIDE_BUY ? "多单" : "空单"), closed, lots, profit, kept, anchorLine);
      g_reopen_after[side] = TimeCurrent() + ReopenDelaySeconds;
   }
   return closed;
}

double SideTpPrice(const int side, double &tgt_pts, const int layer = 0)
{
   int    count = CountL(side, layer);
   double avg   = AvgL(side, layer);
   tgt_pts = TargetPoints(count);
   // v1.292 深套模式：止盈目标压到 TrapTpPts（只降不升），配合反推均价让止盈线贴近现价。
   //   用笔数判定而非浮亏判定：均价一旦被拉近，止盈线就该跟着贴，不必等浮亏回到阈值内。
   if(EnableTrapModeV1 && count >= TrapStartCountV1 && layer == GL())
   {
      double floor_pts = SpreadPoints() + TpMinProfitPoints;
      double tp_pts = TrapTpPtsV1;
      if(tp_pts < floor_pts) tp_pts = floor_pts;
      if(tp_pts < tgt_pts) tgt_pts = tp_pts;
   }
   return (side == SIDE_BUY) ? (avg + tgt_pts * _Point) : (avg - tgt_pts * _Point);
}

//------------------------------------------------------------------
// 图表止盈线：多/空各一条水平实线，随均价/笔数变化实时跟新。
// 没持仓就删线，不留残影。名字带 GP_ 前缀，卸载时随面板一起清掉。
//------------------------------------------------------------------
void DrawSideTpLine(const int side, const string name, const color clr, const string label,
                    const int layer = 0)
{
   if(CountL(side, layer) <= 0)
   {
      if(ObjectFind(0, name) >= 0) ObjectDelete(0, name);
      return;
   }

   double tgt = 0.0;
   double tp  = SideTpPrice(side, tgt, layer);
   if(tp <= 0.0) return;

   // 用「线段 + 向右射线」：右侧留白不算 K 线，任何按 K 线索引算出来的右端都会落在最后一根K线上（图中间）。
   // 所以实测左端像素 → 时间，画一段 TpLinePixels 长的实线，再让 RAY_RIGHT 一直延伸到价格轴，必定紧贴右边。
   int secs      = PeriodSeconds(PERIOD_CURRENT);
   if(secs <= 0) secs = 60;
   int bars_back = MathMax(5, TpLineBarsBack);        // 换算失败时的兜底根数
   int cw        = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int px_len    = MathMax(40, TpLinePixels);

   bool panel_right_side = (PanelCorner == CORNER_RIGHT_UPPER || PanelCorner == CORNER_RIGHT_LOWER);

   int  rx  = cw - 2;                                 // 右端参考像素（面板在右侧时退到面板左边）
   bool ray = true;                                   // 右端用射线补到图表边缘
   if(panel_right_side && g_panel_left_px > 20)
   {
      rx  = g_panel_left_px - 12;
      ray = false;                                    // 面板在右边：不能往外射，否则压面板
   }
   if(cw < 120) rx = 120;
   if(rx > cw - 2) rx = cw - 2;
   if(rx < 40) rx = 40;

   int lx = rx - px_len;                              // 左端像素
   if(!panel_right_side && g_panel_right_px > 4 && lx < g_panel_right_px + 10)
      lx = g_panel_right_px + 10;                     // 不钻到面板下面
   if(lx < 10) lx = 10;
   if(lx > rx - 6) lx = rx - 6;

   int      sub = 0;
   double   pp  = 0.0;
   datetime t_left = 0, t_right = 0;
   if(!ChartXYToTimePrice(0, lx, 6, sub, t_left, pp) || t_left <= 0)
   {
      datetime b0 = iTime(_Symbol, PERIOD_CURRENT, 0);
      if(b0 <= 0) b0 = TimeCurrent();
      t_left = b0 - (datetime)((long)bars_back * secs);
   }
   if(!ChartXYToTimePrice(0, rx, 6, sub, t_right, pp) || t_right <= 0)
      t_right = t_left + (datetime)((long)3 * secs);
   if(t_right <= t_left) t_right = t_left + (datetime)((long)3 * secs);   // 至少 3 根，射线才有方向

   datetime t1 = t_left;                              // 左端
   datetime t2 = t_right;                             // 右端（射线从这往右补到边缘）

   if(ObjectFind(0, name) >= 0 && ObjectGetInteger(0, name, OBJPROP_TYPE) != OBJ_TREND)
      ObjectDelete(0, name);                                // 旧版画的是 HLINE，类型不符就重建

   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_TREND, 0, t1, tp, t2, tp);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetString(0, name, OBJPROP_TEXT, label);        // 悬停显示用途
   }
   // 每帧强制样式：实线 + 加粗 + 向右延伸到价格轴（不向左延伸）
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, (layer == 2 ? STYLE_DASH : STYLE_SOLID));
   ObjectSetInteger(0, name, OBJPROP_WIDTH, MathMax(2, TpLineWidth));
   ObjectSetInteger(0, name, OBJPROP_BACK, false);          // 画在K线前面，更显眼
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, ray);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT,  false);
   ObjectSetInteger(0, name, OBJPROP_TIME,  0, t1);
   ObjectSetInteger(0, name, OBJPROP_TIME,  1, t2);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 0, tp);
   ObjectSetDouble(0, name, OBJPROP_PRICE, 1, tp);
}

void UpdateTpLines()
{
   // 逐单模式下每笔 TP 各不相同，画一条"均价线"会误导 → 删掉旧线直接返回
   if(!ShowTpLines || UsePerOrderTPV3)
   {
      ObjectDelete(0, "GP_TP_BUY");
      ObjectDelete(0, "GP_TP_SELL");
      ObjectDelete(0, "GP_TP_BUY2");
      ObjectDelete(0, "GP_TP_SELL2");
      return;
   }
   DrawSideTpLine(SIDE_BUY,  "GP_TP_BUY",  TpLineClrBuy,  "多单止盈", GL());
   DrawSideTpLine(SIDE_SELL, "GP_TP_SELL", TpLineClrSell, "空单止盈", GL());
   if(g_l2_on)
   {
      DrawSideTpLine(SIDE_BUY,  "GP_TP_BUY2",  TpLineClrBuy,  "一层止盈(冻结)", 1);
      DrawSideTpLine(SIDE_SELL, "GP_TP_SELL2", TpLineClrSell, "一层止盈(冻结)", 1);
   }
   else
   {
      ObjectDelete(0, "GP_TP_BUY2");
      ObjectDelete(0, "GP_TP_SELL2");
   }
}

void UpdateLayerTP(const int side, const int layer)
{
   if(CountL(side, layer) <= 0) return;

   double tgt = 0.0;
   double tp  = SideTpPrice(side, tgt, layer);
   tp = NormalizeDouble(tp, _Digits);

   long stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_dist = (double)stops * _Point;
   if(min_dist < _Point * 2.0) min_dist = _Point * 2.0;

   // 目标价已经穿过现价（说明已经到位）：不挂 TP，交给防火墙市价落袋
   if(side == SIDE_BUY  && tp < Bid() + min_dist) return;
   if(side == SIDE_SELL && tp > Ask() - min_dist) return;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;  // 链单/深水单有自己的出场，不被统一止盈线覆盖
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      double cur = PositionGetDouble(POSITION_TP);
      if(MathAbs(cur - tp) <= _Point * 0.5) continue;   // 已经是同一条线，不用改
      if(!trade.PositionModify(t, 0.0, tp))
      {
         static datetime last_tp_warn = 0;
         if(TimeCurrent() - last_tp_warn >= 30)
         {
            last_tp_warn = TimeCurrent();
            PrintFormat("【止盈】改写失败 ticket=%I64u tp=%.*f ret=%d %s",
                        t, _Digits, tp, trade.ResultRetcode(), trade.ResultRetcodeDescription());
         }
      }
   }
}

//------------------------------------------------------------------
// 逐单独立止盈（对齐参考EA）：每笔按"自身开仓价 ± (首单点数 - 递减×序号)"单独挂 TP。
// 序号按开仓时间先后（同一秒按 ticket）排：第 1 笔拿满 InitialTpPoints，之后逐笔递减。
// 与统一止盈线的区别：均价被深套单拖着时，浅单也能按自己的目标先落袋。
//------------------------------------------------------------------
void UpdatePerOrderTP(const int side, const int layer)
{
   ulong    tks[];
   datetime tms[];
   double   ops[];
   ArrayResize(tks, 0); ArrayResize(tms, 0); ArrayResize(ops, 0);

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;  // 链单/深水单有自己的逐单TP，不参与网格逐单止盈
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      int n = ArraySize(tks);
      ArrayResize(tks, n + 1); ArrayResize(tms, n + 1); ArrayResize(ops, n + 1);
      tks[n] = t;
      tms[n] = (datetime)PositionGetInteger(POSITION_TIME);
      ops[n] = PositionGetDouble(POSITION_PRICE_OPEN);
   }
   int n = ArraySize(tks);
   if(n <= 0) return;

   // 按开仓时间升序（同秒按 ticket 升序）→ 序号 0 就是第 1 笔
   for(int i = 0; i < n - 1; i++)
      for(int j = i + 1; j < n; j++)
         if(tms[j] < tms[i] || (tms[j] == tms[i] && tks[j] < tks[i]))
         {
            ulong    a = tks[i]; tks[i] = tks[j]; tks[j] = a;
            datetime b = tms[i]; tms[i] = tms[j]; tms[j] = b;
            double   c = ops[i]; ops[i] = ops[j]; ops[j] = c;
         }

   long   stops    = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_dist = (double)stops * _Point;
   if(min_dist < _Point * 2.0) min_dist = _Point * 2.0;

   for(int i = 0; i < n; i++)
   {
      double pts = InitialTpPoints - DecreaseTpPoints * (double)i;
      if(pts < MinTpPoints) pts = MinTpPoints;
      if(pts <= 0.0) continue;

      double tp = (side == SIDE_BUY) ? (ops[i] + pts * _Point)
                                     : (ops[i] - pts * _Point);
      tp = NormalizeDouble(tp, _Digits);
      if(side == SIDE_BUY  && tp < Bid() + min_dist) continue;
      if(side == SIDE_SELL && tp > Ask() - min_dist) continue;

      if(!PositionSelectByTicket(tks[i])) continue;
      if(MathAbs(PositionGetDouble(POSITION_TP) - tp) <= _Point * 0.5) continue;
      if(!trade.PositionModify(tks[i], 0.0, tp))
      {
         static datetime last_warn = 0;
         if(TimeCurrent() - last_warn >= 30)
         {
            last_warn = TimeCurrent();
            PrintFormat("【逐单止盈】改写失败 ticket=%I64u tp=%.*f ret=%d %s",
                        tks[i], _Digits, tp, trade.ResultRetcode(), trade.ResultRetcodeDescription());
         }
      }
   }
}

void UpdateSideTP(const int side)
{
   // 逐单模式（对齐参考EA）：每笔挂自己的 TP；统一模式：每层摊平挂一条线
   if(g_l2_on)
   {
      if(UsePerOrderTPV3) { UpdatePerOrderTP(side, 2); UpdatePerOrderTP(side, 1); }
      else              { UpdateLayerTP(side, 2);      UpdateLayerTP(side, 1); }
   }
   else
   {
      if(UsePerOrderTPV3) UpdatePerOrderTP(side, 0);
      else              UpdateLayerTP(side, 0);
   }
}

// v1.194 自动对冲开关（默认关，面板按钮点击切换）：纯每次 tick 扫描，不设冷却
bool g_hedge_auto[2] = {false, false};   // [SIDE_BUY]=多, [SIDE_SELL]=空

// v1.247 被套自动对冲：EA 自动检测被套并置位的激活状态（与手动按钮叠加，互不影响）
bool   g_hedge_trap[2]      = {false, false};   // 该侧被套达线→自动激活对冲；浮亏收窄到关闭线内→自动撤销
datetime g_hedge_nowin_log[2] = {0, 0};          // 无盈利单报警节流时间戳

// v1.333 单笔手数达线自动对冲 + 不补回锁：
//   g_hedge_lot = 对冲是否激活（单笔达On线→开；最大单笔回落<Off线或清仓→关），只决定「是否执行解套平仓」。
//   g_lot_lock  = 不补回锁（单笔达On线→开；该侧彻底清仓→解除），决定 NextLot 是否恒返封顶手数、不回头补被平掉的小档。
//   两者分开的原因：对冲把0.1手盈利单配平后手数回落→对冲可关，但用户要求"对冲完不补前面平掉的手数"，
//   故锁定要一直保留到该侧清仓，期间继续按封顶0.1手+固定间隔铺单。
bool   g_hedge_lot[2] = {false, false};
bool   g_lot_lock[2]  = {false, false};

// v1.336 单笔达线停开：g_stop_lot = 该侧网格池出现单笔≥LotStopLotV1→停开该侧网格单(首单+加仓),该侧清仓→恢复。
//   与 g_lot_lock(不补回小档)独立：停开是硬停所有网格新单,不补回锁是改手数结构,互不干扰。
bool   g_stop_lot[2] = {false, false};
datetime g_stop_log_t[2] = {0, 0};    // 停开日志节流
//==================================================================
// v1.370 锁仓模块【推倒重写】：删除 v1.351-v1.360 全部内存状态变量
//   （g_stop_lock_done / g_stop_lock_target / g_stop_lock_opened / g_lock_side /
//     g_lock_order_side / g_lock_total_opened）。
//   病根：7个变量在10+处反复置位/复位，多轮回测或状态不同步即失控，补丁越打越乱。
//   新方案唯一真相源 = 账户当前真实存在的★锁持仓，每 tick 由 LockSnap 现算。
//   账户持仓是物理事实：多轮/多实例/状态重置都改变不了它——从根上杜绝"两边各20单"。
//==================================================================
datetime g_stop_lock_log_t[2] = {0, 0}; // 仅日志节流用（保留）
// ★锁账户快照：每 tick 重建，描述此刻账户上★锁的真实分布（只读，不缓存）
struct LockSnap
{
   int    buyCnt;      // ★锁多笔数
   int    sellCnt;     // ★锁空笔数
   int    side;        // 已有★锁的方向：-1=无 / SIDE_BUY / SIDE_SELL / -2=两侧都有(异常)
   ulong  firstBuyTk;  // 先开的多★锁最小 ticket
   ulong  firstSellTk; // 先开的空★锁最小 ticket
};
// v1.338 达线诊断降频：记录上次打印的(npos/maxLot/sumLot),数值变化才打+30秒心跳,不再每秒刷屏
int      g_diag_last_cnt[2]   = {0, 0};
double   g_diag_last_max[2]   = {0.0, 0.0};
double   g_diag_last_sum[2]   = {0.0, 0.0};
datetime g_diag_t[2]          = {0, 0};

//==================================================================
// v1.193 多对一对冲解套：手动指定侧，取【最早一笔】作解套目标，
//   其余【盈利单】作对冲方，两下合计浮盈 > 0 才动手（含库存费，口径同全EA）。
//   池子（用户 v1.193 拍板）：网格单 + ★深 + ★补，排除 ★顺/★追 两类主动单；
//   只挑盈利的晚单参与对冲，中间仍浮亏的单原样保留，不无谓认赔。
//   平仓顺序：先平盈利单锁利，再平最早那笔，避免两笔间价格跳动吃掉利润。
//   净额未达门槛或没有盈利单参与 → 不动，只写日志；一次一组，不循环。
//   min_net=0（手动按钮）：净额>0 即平；min_net>0（v1.194 自动）：净额 ≥ min_net 才平。
//   v1.248 quiet=true：失败日志静默（自动模式每tick调用，避免刷屏；成功日志仍写）。
//   返回 true = 本轮确实发出过平仓指令。
//==================================================================
// v1.274 安全修复：确认一笔平仓真的在服务器成交。
//   CTrade::PositionClose 返回 true 只代表请求已发出，不代表已成交。
//   必须同时满足：① retcode 为成功类；② 该持仓已确实消失（含部分成交未平净的情况）。
bool VerifyCloseDone(const ulong ticket)
{
   uint rc = trade.ResultRetcode();
   if(rc != TRADE_RETCODE_DONE && rc != TRADE_RETCODE_PLACED)
   {
      PrintFormat("【成交验证】平仓 #%I64u 未成交 ret=%d %s",
                  ticket, rc, trade.ResultRetcodeDescription());
      return false;
   }
   if(PositionSelectByTicket(ticket))
   {
      PrintFormat("【成交验证】平仓 #%I64u 返回成功但持仓仍在（可能部分成交），按未成交处理", ticket);
      return false;
   }
   return true;
}

// v1.274：从最近一次平仓成交里取真实已实现盈亏（含手续费/库存费），用于配对净额重算。
double LastCloseRealized()
{
   ulong deal = trade.ResultDeal();
   if(deal == 0 || !HistoryDealSelect(deal)) return 0.0;
   double p = HistoryDealGetDouble(deal, DEAL_PROFIT);
   double s = HistoryDealGetDouble(deal, DEAL_SWAP);
   double c = HistoryDealGetDouble(deal, DEAL_COMMISSION);
   if(p != p || MathAbs(p) > 1.0e12) p = 0.0;
   if(s != s || MathAbs(s) > 1.0e12) s = 0.0;
   if(c != c || MathAbs(c) > 1.0e12) c = 0.0;
   return p + s + c;
}

bool HedgePairClose(const int side, const double min_net = 0.0, const bool quiet = false)
{
   ulong    tk_early = 0;
   datetime t_early  = 0;
   int      n_pool   = 0;
   // v1.349 对冲顺序：目标按手数从大到小(0.08→…→0.01)，达线锚点(0.09)排最后收尾
   bool     hasTgt   = false;
   double   v_tgt    = 0.0;
   bool     a_tgt    = false;

   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsRushTicket(t)) continue;   // v1.193: ★深/★补 放行
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      bool   anchor = IsAnchorTicket(t);   // v1.349: 锚点不再豁免，改为排最后收尾
      double vol    = NormalizeLots(PositionGetDouble(POSITION_VOLUME));
      datetime ot   = (datetime)PositionGetInteger(POSITION_TIME);
      n_pool++;
      if(BetterHedgeTarget(vol, anchor, ot, hasTgt, v_tgt, a_tgt, t_early))
      {
         hasTgt = true; v_tgt = vol; a_tgt = anchor;
         t_early = ot; tk_early = t;
      }
   }

   string sname = (side == SIDE_BUY ? "多" : "空");
   if(n_pool < 2)
   {
      if(!quiet) PrintFormat("【对冲解套】%s侧可参与单 %d 笔，不足两笔，未对冲", sname, n_pool);
      return false;
      // v1.248：同侧凑不成 → 由 AutoHedgeTick 转跨侧配对（用对侧盈利单）
   }

   // 收集盈利单（排除最早那笔），盈亏口径：POSITION_PROFIT + POSITION_SWAP
   ulong  tk_win[];
   double p_win[];
   ArrayResize(tk_win, 0);
   ArrayResize(p_win, 0);
   int nwin = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t) || t == tk_early) continue;
      if(IsChainTicket(t) || IsRushTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(IsAnchorTicket(t)) continue;   // v1.348: 达线锚点(≥0.09网格单)豁免——盈利的0.09也不当弹药平掉
      if(!PositionSelectByTicket(t)) continue;
      double p = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(p <= 0.0) continue;
      ArrayResize(tk_win, nwin + 1);
      ArrayResize(p_win, nwin + 1);
      tk_win[nwin] = t;
      p_win[nwin] = p;
      nwin++;
   }

   if(nwin < 1)
   {
      if(!quiet) PrintFormat("【对冲解套】%s侧除最早单外无盈利单参与，未对冲（同侧凑不成，可转跨侧）", sname);
      return false;
   }

   double p_early = 0.0;
   if(PositionSelectByTicket(tk_early))
      p_early = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

   double sum_win = 0.0;
   for(int i = 0; i < nwin; i++) sum_win += p_win[i];
   double total = p_early + sum_win;

   PrintFormat("【对冲解套】%s侧多对一：目标 #%I64u(%.2f手,%s) 盈亏%.2f + 盈利单 %d 笔合计%.2f = 净额%.2f｜顺序:手数大到小,0.09最后",
               sname, tk_early, v_tgt, TimeToString(t_early, TIME_DATE|TIME_MINUTES), p_early,
               nwin, sum_win, total);

   if((min_net > 0.0 && total < min_net) || (min_net <= 0.0 && total <= 0.0))
   {
      if(!quiet) PrintFormat("【对冲解套】净额 %.2f 未达门槛 %.2f，不对冲", total, min_net);
      return false;
   }

   // v1.274：先平盈利单，逐笔确认真实成交；任一盈利单失败立即终止，绝不释放亏损单。
   int closed = 0;
   double realized_win = 0.0;
   bool all_win_ok = true;
   for(int i = 0; i < nwin; i++)
   {
      bool sent = trade.PositionClose(tk_win[i]);
      if(!sent || !VerifyCloseDone(tk_win[i]))
      {
         PrintFormat("【对冲解套·安全】%s侧平盈利单 #%I64u 未确认成交(ret=%d %s)，终止配对，不平亏损单 #%I64u",
                     sname, tk_win[i], trade.ResultRetcode(), trade.ResultRetcodeDescription(), tk_early);
         all_win_ok = false;
         break;
      }
      closed++;
      realized_win += LastCloseRealized();
   }

   // 盈利单未全部确认成交 → 直接返回，保护亏损单不失去盈利覆盖
   if(!all_win_ok) return (closed > 0);

   // v1.370【盈利闸·整组真实成交】先平盈利单后，重读目标单【当前真实浮盈】再算整组净额。
   //   旧版用平盈利单之前缓存的 p_early，价格一动就失真 → 可能"理论盈利、实际整组亏"仍平掉，
   //   这正是用户说的"对冲完全部亏了"。现在目标单盈亏现读现算，整组必须严格 >0 才平亏损单。
   double p_early_now = p_early;
   if(PositionSelectByTicket(tk_early))
      p_early_now = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   double real_total = p_early_now + realized_win;
   if(!(real_total > 0.0))   // 严格整组净盈利 >0 才对冲；=0 或为负一律不放行
   {
      PrintFormat("【对冲解套·盈利闸 v1.370】%s侧目标现价盈亏 %.2f + 盈利单兑现 %.2f = 整组 %.2f，未严格>0 → 不平亏损单 #%I64u",
                  sname, p_early_now, realized_win, real_total, tk_early);
      return (closed > 0);
   }

   if(trade.PositionClose(tk_early) && VerifyCloseDone(tk_early)) closed++;
   else PrintFormat("【对冲解套】平最早单 #%I64u 未确认成交 ret=%d %s",
                    tk_early, trade.ResultRetcode(), trade.ResultRetcodeDescription());

   PrintFormat("【对冲解套】%s侧对冲完成：平掉 %d/%d 笔，理论净额 %.2f，实际盈利单兑现 %.2f",
               sname, closed, nwin + 1, total, realized_win);
   return (closed > 0);
}

//==================================================================
// v1.248 跨侧配对解套：被套侧最早深套单 + 对侧盈利单，配对平仓。
//   调用条件：同侧 HedgePairClose 凑不成（无盈利单/笔数不足/净额不够），且 AutoHedgeCrossSide=true。
//   对侧盈利单池口径同 HedgePairClose（网格+★深+★补，排除★顺/★追），只挑盈利单。
//   净额门槛与同侧严格一致（≥min_net，自动=0.05）；先平对侧盈利单锁利，再平被套侧最早单。
//   注意：对侧盈利单被平会减少顺势侧仓位，故仅在同侧无解时启用；两侧互配同 tick 各最多一组。
//==================================================================
bool HedgeCrossClose(const int side, const double min_net = 0.05)
{
   int    other = (side == SIDE_BUY ? SIDE_SELL : SIDE_BUY);
   string sname = (side == SIDE_BUY ? "多" : "空");
   string oname = (other == SIDE_BUY ? "多" : "空");

   // v1.349 被套侧解套目标：按手数从大到小(0.08→…→0.01)，达线锚点(0.09)排最后收尾
   ulong tk_early = 0;
   datetime t_early = 0;
   bool     hasTgt = false;
   double   v_tgt  = 0.0;
   bool     a_tgt  = false;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t) || IsChainTicket(t) || IsRushTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      bool   anchor = IsAnchorTicket(t);   // v1.349: 锚点不再豁免，改为排最后收尾
      double vol    = NormalizeLots(PositionGetDouble(POSITION_VOLUME));
      datetime ot   = (datetime)PositionGetInteger(POSITION_TIME);
      if(BetterHedgeTarget(vol, anchor, ot, hasTgt, v_tgt, a_tgt, t_early))
      {
         hasTgt = true; v_tgt = vol; a_tgt = anchor;
         t_early = ot; tk_early = t;
      }
   }
   if(tk_early == 0) return false;

   // 对侧盈利单（排除链单/追势单，只挑盈利）
   ulong  tk_win[];
   double p_win[];
   ArrayResize(tk_win, 0);
   ArrayResize(p_win, 0);
   int nwin = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t) || IsChainTicket(t) || IsRushTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != other) continue;
      if(IsAnchorTicket(t)) continue;   // v1.348: 对侧达线锚点(≥0.09网格单)豁免——盈利的0.09也不当弹药平掉
      if(!PositionSelectByTicket(t)) continue;
      double p = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(p <= 0.0) continue;
      ArrayResize(tk_win, nwin + 1);
      ArrayResize(p_win, nwin + 1);
      tk_win[nwin] = t;
      p_win[nwin] = p;
      nwin++;
   }
   if(nwin < 1) return false;

   double p_early = 0.0;
   if(PositionSelectByTicket(tk_early))
      p_early = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

   double sum_win = 0.0;
   for(int i = 0; i < nwin; i++) sum_win += p_win[i];
   double total = p_early + sum_win;

   if((min_net > 0.0 && total < min_net) || (min_net <= 0.0 && total <= 0.0))
   {
      static datetime last_deny = 0;
      if(TimeCurrent() - last_deny >= 60)
      {
         last_deny = TimeCurrent();
         PrintFormat("【跨侧对冲】%s侧深套+对侧(%s)盈利单%d笔：净额%.2f 未达门槛%.2f，不对冲",
                     sname, oname, nwin, total, min_net);
      }
      return false;
   }

   PrintFormat("【跨侧对冲】%s侧目标 #%I64u(%.2f手,%s) 盈亏%.2f + %s侧盈利单 %d 笔合计%.2f = 净额%.2f → 配对平仓｜顺序:手数大到小,0.09最后",
               sname, tk_early, v_tgt, TimeToString(t_early, TIME_DATE|TIME_MINUTES), p_early,
               oname, nwin, sum_win, total);

   // v1.274：先平对侧盈利单并逐笔确认成交；任一失败立即终止，不平被套侧亏损单。
   int closed = 0;
   double realized_win = 0.0;
   bool all_win_ok = true;
   for(int i = 0; i < nwin; i++)
   {
      bool sent = trade.PositionClose(tk_win[i]);
      if(!sent || !VerifyCloseDone(tk_win[i]))
      {
         PrintFormat("【跨侧对冲·安全】平%s侧盈利单 #%I64u 未确认成交(ret=%d %s)，终止配对，不平%s侧亏损单 #%I64u",
                     oname, tk_win[i], trade.ResultRetcode(), trade.ResultRetcodeDescription(), sname, tk_early);
         all_win_ok = false;
         break;
      }
      closed++;
      realized_win += LastCloseRealized();
   }
   if(!all_win_ok) return (closed > 0);

   // v1.370【盈利闸·整组真实成交】同 HedgePairClose：平盈利单后重读目标单当前真实浮盈，
   //   整组必须严格 >0 才平被套亏损单，杜绝"对冲完全部亏了"。
   double p_early_now = p_early;
   if(PositionSelectByTicket(tk_early))
      p_early_now = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   double real_total = p_early_now + realized_win;
   if(!(real_total > 0.0))   // 严格整组净盈利 >0 才对冲
   {
      PrintFormat("【跨侧对冲·盈利闸 v1.370】%s侧目标现价盈亏 %.2f + 盈利单兑现 %.2f = 整组 %.2f，未严格>0 → 不平%s侧亏损单 #%I64u",
                  sname, p_early_now, realized_win, real_total, sname, tk_early);
      return (closed > 0);
   }

   if(trade.PositionClose(tk_early) && VerifyCloseDone(tk_early)) closed++;
   else PrintFormat("【跨侧对冲】平%s侧最早单 #%I64u 未确认成交 ret=%d %s",
                    sname, tk_early, trade.ResultRetcode(), trade.ResultRetcodeDescription());

   PrintFormat("【跨侧对冲】完成：平掉 %d/%d 笔，理论净额 %.2f，实际盈利单兑现 %.2f",
               closed, nwin + 1, total, realized_win);
   return (closed > 0);
}

//==================================================================
// v1.247 被套自动对冲检测：每 tick 判定两侧是否「被套达线」，自动置位/撤销 g_hedge_trap。
//   触发线：单侧网格浮亏 ≤ -余额×AutoHedgeTrapOnPct%（v1.248独立参数，默认3%；原复用逆势减仓6%已弃）
//   关闭线：浮亏收窄到 > -余额×AutoHedgeTrapOffPct%（默认1.5%）→撤销（滞回，防边界反复横跳）
//   无盈利单可配对时不动手、只按 AutoHedgeNoWinLogSec 节流报警（用户拍板：不放宽到浮亏单配对、不开锁仓）
//==================================================================
void CheckTrapHedge()
{
   if(!AutoHedgeOnTrapV3)
   {
      g_hedge_trap[0] = false;
      g_hedge_trap[1] = false;
      return;
   }
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(bal <= 0.0) return;
   double onLine  = bal * AutoHedgeTrapOnPct    / 100.0;   // 触发线（v1.248=3%，独立参数）
   double offLine = bal * AutoHedgeTrapOffPct   / 100.0;   // 关闭线（v1.248=1.5%，滞回）
   if(offLine > onLine) offLine = onLine;                  // 防关线>开线

   datetime now = TimeCurrent();
   for(int s = 0; s < 2; s++)
   {
      if(CountPositions(s) <= 0)
      {
         if(g_hedge_trap[s])
         {
            g_hedge_trap[s] = false;
            PrintFormat("【被套自动对冲】%s侧已无持仓，撤销自动对冲", (s == SIDE_BUY ? "多" : "空"));
         }
         continue;
      }
      double p = SideProfitMoney(s);
      string sname = (s == SIDE_BUY ? "多" : "空");

      if(!g_hedge_trap[s])
      {
         // 未激活：浮亏达触发线 → 自动开启该侧对冲
         if(p <= -onLine)
         {
            g_hedge_trap[s] = true;
            PrintFormat("【被套自动对冲】%s侧浮亏 %.2f 达余额 %.1f%%（线 %.2f）→ 自动开启对冲解套",
                        sname, p, AutoHedgeTrapOnPct, onLine);
         }
      }
      else
      {
         // 已激活：浮亏收窄到关闭线内 → 自动撤销
         if(p > -offLine)
         {
            g_hedge_trap[s] = false;
            PrintFormat("【被套自动对冲】%s侧浮亏收窄至 %.2f（进余额 %.1f%% 关闭线内）→ 撤销自动对冲",
                        sname, p, AutoHedgeTrapOffPct);
         }
      }

      // 无盈利单可配对的报警节流（HedgePairClose 内已有普通日志，这里额外定时提示一次，防刷屏）
      if(g_hedge_trap[s] && now - g_hedge_nowin_log[s] >= AutoHedgeNoWinLogSec)
      {
         g_hedge_nowin_log[s] = now;
         // 只在确实无盈利单时提示（轻量检查：除最早单外是否存在盈利网格单）
         bool hasWin = false;
         ulong earlyTk = 0; datetime earlyT = 0;
         for(int i = PositionsTotal() - 1; i >= 0; i--)
         {
            ulong t = PositionGetTicket(i);
            if(t == 0 || !IsMine(t) || IsChainTicket(t) || IsRushTicket(t)) continue;
            if((int)PositionGetInteger(POSITION_TYPE) != s) continue;
            datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
            if(earlyTk == 0 || ot < earlyT) { earlyTk = t; earlyT = ot; }
         }
         for(int i = PositionsTotal() - 1; i >= 0 && !hasWin; i--)
         {
            ulong t = PositionGetTicket(i);
            if(t == 0 || !IsMine(t) || t == earlyTk || IsChainTicket(t) || IsRushTicket(t)) continue;
            if((int)PositionGetInteger(POSITION_TYPE) != s) continue;
            if(!PositionSelectByTicket(t)) continue;
            if(PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP) > 0.0) hasWin = true;
         }
         if(!hasWin)
            PrintFormat("【被套自动对冲·等待】%s侧对冲已激活但无盈利单可配对，暂不对冲（等回调出现盈利单；净额≥0.05 才动手）", sname);
      }
   }
}

//==================================================================
// v1.333 单笔手数达线检测：每 tick 判定该侧网格池里是否出现「单笔手数 ≥ HedgeLotOnV1」。
//   达线 → 置位 g_hedge_lot[s]（开该侧解套对冲）+ g_lot_lock[s]（锁不补回小档）。
//   关闭：最大单笔回落 < HedgeLotOffV1（滞回）或该侧清仓 → 撤销 g_hedge_lot[s]（停止平仓）；
//         只有该侧彻底清仓才解除 g_lot_lock[s]（对冲配平后继续按封顶手数铺，不补小档）。
//   手数口径与 HedgePairClose 一致：排除 ★顺/★追，纳入网格+★深+★补。
//==================================================================
void CheckLotHedge()
{
   if(!EnableHedgeOnLotV1)
   {
      g_hedge_lot[0] = false; g_hedge_lot[1] = false;
      g_lot_lock[0]  = false; g_lot_lock[1]  = false;
      return;
   }
   double onLot  = NormalizeLots(HedgeLotOnV1);
   // v1.345：删除 offLot 回落关闭（改持续对冲到清仓），该变量已不用，避免未使用告警。

   for(int s = 0; s < 2; s++)
   {
      string sname = (s == SIDE_BUY ? "多" : "空");
      double maxLot = 0.0;   // 该侧网格池最大单笔手数
      int    npos   = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !IsMine(t)) continue;
         // v1.345：再加排除★锁——否则反向0.1★锁开在顺势侧后,顺势侧maxLot被★锁顶到0.1→误开顺势侧对冲。
         //   对冲解套只认被套的网格池(排除★顺/★追/★锁),与 CheckLotStop 达线口径完全一致。
         if(IsChainTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;
         if((int)PositionGetInteger(POSITION_TYPE) != s) continue;
         npos++;
         double v = NormalizeLots(PositionGetDouble(POSITION_VOLUME));
         if(v > maxLot) maxLot = v;
      }

      if(npos <= 0)
      {
         // 清仓：对冲+不补回锁一起撤销
         if(g_hedge_lot[s] || g_lot_lock[s])
            PrintFormat("【单笔达线对冲】%s侧已清仓，撤销对冲与不补回锁", sname);
         g_hedge_lot[s] = false;
         g_lot_lock[s]  = false;
         continue;
      }

      // v1.345：达线即开对冲，此后【一直保持到该侧清仓】——用户要"一直下多0.1★锁持续对冲"，
      //   撤销旧 maxLot<offLot 回落关闭（回落到0.08档就停对冲→配不平剩下的逆势单=没对冲）。
      //   清仓(npos<=0)才撤销对冲与不补回锁（见上面分支）。
      if(!g_hedge_lot[s] && maxLot >= onLot - 1e-8)
      {
         g_lot_lock[s]  = true;
         g_hedge_lot[s] = true;
         PrintFormat("【单笔达线对冲 v1.370】%s侧单笔最大 %.2f手 达线 %.2f → 开该侧解套对冲，持续对冲到清仓（不再回落关）",
                     sname, maxLot, onLot);
      }
   }
}

//==================================================================
// v1.336 单笔达线停开 + 反向锁仓：每 tick 判定某侧网格池是否出现单笔 ≥ LotStopLotV1。
//   达线 → 置位 g_stop_lot[s]（该侧停开网格单），并反向开一单 LotStopLockLotV1 手★锁单对冲。
//   恢复：该侧网格池清仓 → g_stop_lot[s]=false（重新允许开单）。
//   口径与对冲池一致：排除 ★顺/★追/★锁（★锁单不算网格单、不触发停开）。
//==================================================================
//==================================================================
// v1.194 自动对冲：每次 tick 调用。默认关，面板按钮切换开/关。
//   v1.247：叠加被套自动状态 g_hedge_trap（手动按钮=g_hedge_auto 强制，二者任一开即执行对冲）。
//   v1.248：同侧凑不成时转跨侧配对（对侧盈利单配被套侧深套单）；一 tick 只跨被套更深的一侧，防两侧互拆盈利单。
//   撞车跳过：只在真急停/平静确认期(g_halt_until)期间不动手，下一 tick 恢复检查。
//   v1.196：移除逆势硬锁(AdverseLocked)闸——硬锁是拦开单的，不该挡对冲平仓；
//   否则「多单多→硬锁→不准对冲→多单更多」死锁，净额再正也平不掉。
//   门槛：净额 ≥ 0.05（账户货币，美分账户=5美分）才动手，在 HedgePairClose/HedgeCrossClose 内判断。
//   不设冷却（用户拍板：纯每次 tick，符合条件就连续解，直到凑不够 $0.05）。
//   v1.333：局部恢复 v1.284 禁用的执行链，触发源增加 g_hedge_lot（单笔达线自动）；
//           手动按钮 g_hedge_auto/被套 g_hedge_trap 仍禁用（恒 false），仅单笔达线这条路径生效。
//==================================================================
void AutoHedgeTick()
{
   CheckLotHedge();   // v1.333：先更新单笔达线状态（开/关该侧对冲）

   // v1.284 手动按钮与被套自动两条路径仍禁用——强制清空，只有新增的 g_hedge_lot 生效。
   g_hedge_auto[SIDE_BUY]  = false;
   g_hedge_auto[SIDE_SELL] = false;
   g_hedge_trap[SIDE_BUY]  = false;
   g_hedge_trap[SIDE_SELL] = false;

   bool doBuy  = (g_hedge_lot[SIDE_BUY]  || g_hedge_auto[SIDE_BUY]  || g_hedge_trap[SIDE_BUY]);
   bool doSell = (g_hedge_lot[SIDE_SELL] || g_hedge_auto[SIDE_SELL] || g_hedge_trap[SIDE_SELL]);
   // v1.352：★锁没开够之前，暂停该侧配对解套——否则刚开的★锁(反向单,单边必浮盈)会被
   //   HedgePairClose 当"盈利弹药"立刻平掉，出现"开一笔平一笔、持仓只剩1笔"(用户实测)。
   //   CheckLotStop 把N笔★锁全部开够并置 g_stop_lock_done=true 后，闸自动放行开始一对一配对消耗。
   //   仅针对停开功能启用且确实达线的侧；停开功能关或正常侧完全不受影响。
   // v1.370: ★锁未开够前暂停配对——用账户快照判断(无内存状态):该侧停开中且账户完全无★锁=锁还没开始开→暂停
   {
      LockSnap _ls = GetLockSnap();
      if(g_stop_lot[SIDE_BUY]  && _ls.side < 0) doBuy  = false;
      if(g_stop_lot[SIDE_SELL] && _ls.side < 0) doSell = false;
   }
   if(!doBuy && !doSell) return;

   if(g_halt_until > TimeCurrent()) return;   // 真急停/平静确认期跳过（沿用v1.283）

   // v1.370【回退】撤销 v1.367 的"一 tick 连锁 64 轮"——用户实测：一笔一笔对冲时每笔都盈利，
   //   连锁批量对冲后本金反而亏了。恢复 v1.366 的节奏：一 tick 最多同侧配对一次 + 跨侧配对一次，
   //   跨侧节流放回循环内（每 tick 判一次）。这样每次对冲都基于当时的真实盘口重新算净额，
   //   不会在同一 tick 内反复配对把不盈利的单子也平掉。
   // v1.370【盈利闸】所有配对的净额门槛从 0.05 收紧到严格 >0（见 HedgePairClose/HedgeCrossClose
   //   内 min_net 判断改为 real_total>0 才动手）——"每一笔对冲都要盈利才能对冲"。
   bool buyDone  = doBuy  ? HedgePairClose(SIDE_BUY,  0.0, true) : true;
   bool sellDone = doSell ? HedgePairClose(SIDE_SELL, 0.0, true) : true;

   // v1.351 一对一同步：配对消耗一笔少一笔，不复位、不补开（沿用原逻辑）
   // 同侧凑不成的侧才转跨侧；一 tick 只处理被套更深的一侧，防两侧互拆对侧盈利单
   // v1.333：跨侧配对节流（HedgeLotCrossSecV1秒）——回退到循环外/每tick判一次
   if(AutoHedgeCrossSide && (!buyDone || !sellDone))
   {
      static datetime s_last_cross_try = 0;
      if(HedgeLotCrossSecV1 <= 0 || TimeCurrent() - s_last_cross_try >= (datetime)HedgeLotCrossSecV1)
      {
         s_last_cross_try = TimeCurrent();
         int trapSide = (SideProfitMoney(SIDE_BUY) <= SideProfitMoney(SIDE_SELL)) ? SIDE_BUY : SIDE_SELL;
         if(trapSide == SIDE_BUY  && !buyDone)
            HedgeCrossClose(SIDE_BUY,  0.0);
         if(trapSide == SIDE_SELL && !sellDone)
            HedgeCrossClose(SIDE_SELL, 0.0);
      }
   }
}

//==================================================================
// 手数 / 间隔
//==================================================================
double NextLotByCount(const int count)
{
   int n = ArraySize(g_lots);
   if(n <= 0) return NormalizeLots(InitialLots);
   int idx = count;
   if(idx < 0) idx = 0;
   if(idx >= n) idx = n - 1;
   return g_lots[idx];
}

// 目标序列第 idx 个位置应有的手数：idx=0 是首单（InitialLots），idx>=1 才吃阶梯第 idx 档。
// 于是完整序列 = 0.01×7（首单1+阶梯6）→ 0.02×4 → 0.05×2 → 0.06×2 → 0.07×2 → 0.08×2 …
double SeqLot(const int idx)
{
   if(idx <= 0) return NormalizeLots(InitialLots);
   return NextLotByCount(idx - 1);
}

// 按「缺哪档补哪档」算下一笔手数：把该侧现有持仓的手数和目标序列逐档比对，
// 找到第一个「持仓里该手数的笔数 < 序列里应有的笔数」的档位，就补这一档。
// 这样中间被追踪止盈/止盈平掉的 0.01、0.02 会被优先补回，而不是接着往下开 0.07/0.08，
// 均价不会被越垫越高，阶梯形态也始终和设计一致（而不是缺了小单、多了大单）。
// 补仓单识别：注释里带 ★补（如 GoldGridPro|★补空1/3★）。
// 补仓单不计入手数阶梯 —— 否则三层补仓会把阶梯从 0.02 直接推到 0.05，
// 价格正处在顶部时下一笔就是大手数，一逆势立刻被套。
bool IsCatchUpPosition()
{
   return (StringFind(PositionGetString(POSITION_COMMENT), "★补") >= 0);
}

double NextLot(const int side, const int count, const int layer = 0)
{
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;
   double eps  = step * 0.5;

   // v1.308 固定手数模式（已弃用、默认关，参数保留备用）：开=主网格统一固定手数、绕开38档阶梯；关=走38档阶梯（当前主方案）。
   //   单边手数上限仍生效（收口向下取整）。当前默认关，正常走不到这里。
   if(EnableFixedLotV2 && FixedLotValueV2 > 0.0)
   {
      double lots = NormalizeLots(FixedLotValueV2);
      double cap  = (side == SIDE_BUY ? g_cap_side[0] : g_cap_side[1]);
      if(cap > 0.0)
      {
         double room = cap - SideLots(side);
         if(room <= 0.0) return 0.0;
         if(lots > room) lots = MathFloor(room / step + 1e-7) * step;
      }
      return NormalizeLots(lots);
   }

   // 收集该侧持仓手数（补仓单跳过：它们不占用阶梯档位）
   double ha[];
   ArrayResize(ha, 0);
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 链单/深水单不占网格手数阶梯档位
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;              // 分层：二层开时只按二层持仓找档
      if(IsCatchUpPosition()) continue;                  // ★ 补仓单不计档
      int sz = ArraySize(ha);
      ArrayResize(ha, sz + 1);
      ha[sz] = NormalizeLots(PositionGetDouble(POSITION_VOLUME));
   }

   // 沿目标序列找第一个没铺满的档（结果存 lots）
   // v1.340：撤销 v1.333「不补回锁恒返封顶0.1」。原因：g_lot_lock 置位后 NextLot 恒返0.1，
   //   单笔永远跳过0.09档 → v1.339「单笔≥0.09 停开+反向0.1★锁」永远触发不了，面板显示"手数封顶0.1"。
   //   现无论 g_lot_lock 是否置位，一律按阶梯找第一个没铺满的档，单笔能正常爬到0.09触发停开。
   //   g_lot_lock 仍保留给 CheckLotHedge 的对冲状态使用，仅不再改变 NextLot 手数结构。
   //   代价（用户确认接受）：对冲平掉的小档以后会按阶梯补回。
   double lots   = 0.0;
   {
      // 沿目标序列找第一个没铺满的档
      int nseq = ArraySize(g_lots) + 1;        // 首单 + 阶梯
      for(int k = 0; k < nseq; k++)
      {
         double L = SeqLot(k);
         if(L <= 0.0) continue;
         int want = 0;
         for(int j = 0; j <= k; j++)
            if(MathAbs(SeqLot(j) - L) < eps) want++;
         int have = 0;
         for(int j = 0; j < ArraySize(ha); j++)
            if(MathAbs(ha[j] - L) < eps) have++;
         if(have < want) { lots = L; break; }
      }
   }
   // v1.331 手数封顶：阶梯铺满后不再停单，而是继续以封顶手数加（直到单边硬顶/保证金拦）
   if(EnableFlatLotGapV1 && MaxNormalLotV1 > 0.0)
   {
      if(lots <= 0.0) lots = MaxNormalLotV1;              // 38档已铺满 → 续开0.1手
      if(lots > MaxNormalLotV1) lots = MaxNormalLotV1;    // 高档手数钳到0.1
   }
   else if(lots <= 0.0) return 0.0;            // 序列已铺满，不再加单

   if(MaxOrderLotsV4 > 0.0 && lots > MaxOrderLotsV4) lots = MaxOrderLotsV4;

   double already = SideLots(side);
   double cap = (side == SIDE_BUY ? g_cap_side[0] : g_cap_side[1]);
   if(cap > 0.0)
   {
      double room = cap - already;
      if(room <= 0.0) return 0.0;
      // 触顶时向下取整，绝不允许超过单边上限
      if(lots > room) lots = MathFloor(room / step + 1e-7) * step;
   }
   return NormalizeLots(lots);
}

// v1.262：单边顺势侧「0.02 起逐笔拉大间隔」。
//   判据完全复用自动停侧的每秒缓存 g_sc_dir/g_sc_val（BigTrendScore 在 OnTick 早段刷新，EvalAutoSideOff 同源）：
//   方向明确(g_sc_dir≠0) 且 分数≥AutoSideOffScoreV1(=3) 才算单边；只作用顺势侧(DirOf(side)==g_sc_dir)。
//   手数阶梯 0.01×7 → 0.02×4 → …：准备开的下一笔仍是 0.01 → 返回 0（用原 100/150 档，照旧）。
//   从首笔 0.02 起：间隔 = Base + (该侧已铺 0.02+ 笔数)×Step，即 200→300→400…，不封顶。
//   已铺 0.02+ 笔数口径与 NextLot 阶梯一致（排除链/深水/追势/补仓单、按 GL() 分层）。
//   没单边、逆势侧、功能关 → 一律返回 0，调用方走原间隔。
double WideTrendGapForSide(const int side, const int count)
{
   if(!EnableWideGapTrendV1) return 0.0;
   if(g_sc_dir == 0 || g_sc_val < AutoSideOffScoreV1) return 0.0;   // 没到单边分数闸（与自动停侧同一判据）
   if(DirOf(side) != g_sc_dir) return 0.0;                          // 只拉大顺势侧，逆势侧照旧/本就被拦

   double nl = NextLot(side, count, GL());                          // 下一笔要开的手数
   if(nl <= 0.0 || nl < 0.02 - 1e-8) return 0.0;                   // 还是 0.01 → 正常间隔

   int big = 0;                                                     // 该侧已铺 0.02+ 的网格笔数
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, GL())) continue;
      if(IsCatchUpPosition()) continue;
      if(PositionGetDouble(POSITION_VOLUME) >= 0.02 - 1e-8) big++;
   }
   return WideGapTrendBaseV1 + big * WideGapTrendStepV1;            // 200 + big*100，不封顶
}

// v1.242：加仓间隔改回「按笔数」分档（用户要求），不再按手数：
//   每侧第 1~IntervalSwitchCount 单（默认15）→ FixedInterval1(100 点)；第 16 单起 → FixedInterval2(150 点)。
// count 传的是该侧当前层网格持仓笔数：count<15 时准备开的是第 1~15 笔；count>=15 时准备开第 16 笔。
// 手数阶梯照旧按 NextLot 爬升，只是不再决定间隔；纯固定值，不乘 ATR 自适应（v1.232 扩距已删）。
// v1.262：叠加「单边顺势侧 0.02 起拉大间隔」，没单边/逆势侧/0.01 阶段仍走原 100/150 档。
// side 参数保留免改调用点。
// v1.269：逆势侧动态间隔倍率——复用 v1.268 的 g_dyncap_level[] 档位状态机
//   档位由 UpdateDynCap() 维护：顺势侧恒0 / 逆势侧分数3~4=1、≥5=2 / 横盘回0
//   防抖（收紧立即、放松30秒确认）完全沿用 v1.268，不新建状态、不建 ATR/ADX 引擎。
//   只有逆势被套侧档位>0 才返回>1 的倍率；顺势侧/横盘恒1.0（间隔不变）。
double AdverseGapMultForSide(const int side)
{
   if(!EnableAdverseGapV1) return 1.0;
   if(!EnableDynCapV2)     return 1.0;   // 档位由 UpdateDynCap 维护；其关闭则不用陈旧档位
   int lvl = g_dyncap_level[side];
   if(lvl == 2)      return (AdvGapStrongMultV1 > 1.0 ? AdvGapStrongMultV1 : 1.0);
   else if(lvl == 1) return (AdvGapMidMultV1    > 1.0 ? AdvGapMidMultV1    : 1.0);
   return 1.0;
}

//==================================================================
// v1.270 动态网格间隔完整模块（照抄用户提案）
//   公式：GridDistance = clamp(ATR14 × K × TrendFactor, GridMin, GridMax) [美元] ×100 → 点
//   TrendFactor(ADX14)：<18→0.8 / 18~23→1.0 / 23~30→1.3 / 30~40→1.7 / ≥40→2.2
//   多空独立：用权威方向 DirOf(side) 判顺/逆势，逆势侧额外放大；顺势侧也受总上限约束
//   连续加仓：统计该侧近 ConsecutiveWindowSec 秒内的开仓笔数 → 2次×1.2 / 3次×1.5 / ≥4暂停该侧
//   波动率异常：ATR14/ATR_MA(用 g_h_atr_slow=H1 ATR20 近似基准)分级；≥2.0 暂停逆势，走现成 g_combo_side_lock
//   平滑恢复：GridNew = Old + α×(Target-Old)，防状态切换突变
//   RSI14 动能 + EMA20/60 方向确认：RSI 与 EMA 排列一致时增强 TrendFactor 一档
//   保证金约束：可用保证金不足时只放大间隔、不缩小
//   所有指标读已收盘K线(shift=1)，避免未收盘频繁变化
//   动作只通过两处出口生效：①返回间隔喂给 IntervalForSide；②暂停逆势写 g_combo_side_lock（ComboBlocksOpen 已检查）
//   不新建平仓逻辑、不动 v1.267 任何一层。
//==================================================================

// 该侧近窗口内的开仓笔数（含首单/加仓/链/追势，按 POSITION_TIME 统计已完成持仓）
int DgRecentAdds(const int side, const datetime now)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      datetime ot = (datetime)PositionGetInteger(POSITION_TIME);
      if(now - ot <= (datetime)ConsecutiveWindowSecV1) n++;
   }
   return n;
}

// ADX→TrendFactor（提案五档）
double DgTrendFactor(const double adx)
{
   if(adx < ADX_RangeV2)  return 0.8;
   if(adx < ADX_WeakV2)   return 1.0;
   if(adx < ADX_MediumV2) return 1.3;
   if(adx < ADX_StrongV2) return 1.7;
   return 2.2;
}

// v1.278：ADX→间隔点数（真动态100~1500点，替代ATR绝对基准；黄金ATR 11~16美元太稳定撑不出跨度）
double AdxGapPoints(const double adx)
{
   if(adx < ADX_RangeV2)  return AdxGapRangePtsV1;
   if(adx < ADX_WeakV2)   return AdxGapWeakPtsV1;
   if(adx < ADX_MediumV2) return AdxGapMidPtsV1;
   if(adx < ADX_StrongV2) return AdxGapStrongPtsV1;
   return AdxGapExtremePtsV1;
}

// 每 tick 计算一次：更新 g_dg_gap[2] 与异常波动/连续加仓/极端趋势的封锁
void DynGridCompute()
{
   if(!EnableDynamicGridV1) { g_dg_gap[0] = 0.0; g_dg_gap[1] = 0.0; return; }

   datetime now = TimeCurrent();
   // 已收盘K线（shift=1）读指标
   double atr   = BufValue(g_h_atr, 0, 1);       // H1 ATR14（提案基准）
   double atrMa = BufValue(g_h_atr_slow, 0, 1);  // H1 ATR20 近似 ATR_MA 基准
   double adx   = BufValue(g_h_adx_h1, 0, 1);    // H1 ADX14（只表强度，不表方向）
   if(atr <= 0.0) atr = BufValue(g_h_atr, 0, 0); // 退化：用当前值兜底
   if(atrMa <= 0.0) atrMa = atr;

   int dir = 0;
   int sc  = BigTrendScore(dir);                 // 权威方向（顺/逆势判定 + 极端趋势）
   double rsi = (UseRsiAndEmaV1 && g_h_rsi14_dg != INVALID_HANDLE) ? BufValue(g_h_rsi14_dg, 0, 1) : 50.0;
   double ema20 = (UseRsiAndEmaV1 && g_h_ema20_dg != INVALID_HANDLE) ? BufValue(g_h_ema20_dg, 0, 1) : 0.0;
   double ema60 = (UseRsiAndEmaV1 && g_h_ema60_dg != INVALID_HANDLE) ? BufValue(g_h_ema60_dg, 0, 1) : 0.0;

   double tf = DgTrendFactor(adx);               // 趋势强度系数
   double vr = atr / atrMa;                      // 波动率比值
   bool volPause = false;                        // 波动率异常→暂停逆势
   double volExpand = 1.0;                       // 波动率 1.2~1.5→扩大间隔

   if(EnableVolProtectionV1)
   {
      if(vr >= 2.5)      volPause = true;        // 极端波动保护：暂停逆势加仓（走现成封锁）
      else if(vr >= 2.0) volPause = true;        // 2.0~2.5 暂停逆势加仓
      else if(vr >= 1.5) volExpand = 1.3;        // 1.5~2.0 降低最大手数（用加大间隔等效收敞口，见下）
      else if(vr >= 1.2) volExpand = 1.15;       // 1.2~1.5 扩大网格间隔
   }

   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   bool marginThin = (freeMargin < AccountInfoDouble(ACCOUNT_BALANCE) * 0.20); // 保证金不足20%→只放大不缩小

   for(int s = 0; s < 2; s++)
   {
      bool adverse = (dir != 0 && DirOf(s) != dir);   // 逆势侧
      double sideTf = tf;

      // RSI+EMA 方向确认：v1.279 起 sideTf 仅用于状态切换日志显示，不再参与间隔计算
      //   （间隔已由 ADX 分档点数直给，逆势保守由 AdxGapAdverseMultV1 单独负责）
      if(UseRsiAndEmaV1 && ema20 > 0.0 && ema60 > 0.0)
      {
         int emaDir = (ema20 > ema60) ? 1 : ((ema20 < ema60) ? -1 : 0);
         bool rsiAgree = (emaDir > 0 && rsi > 55.0) || (emaDir < 0 && rsi < 45.0);
         if(rsiAgree && adverse) sideTf *= 1.15;      // 仅影响日志状态跟踪
      }

      // v1.278 基础：ADX 分档直给点数（真动态100~1500点），替代 ATR×K 美元基准。
      // 旧公式在黄金上因 ATR 11~16美元恒定→间隔恒顶1500点，故改用 ADX 分档。
      // v1.279 修复：去掉 sideTf/0.8 残留倍率——旧 ATR 公式遗留，极端档 tf=2.2→2.75倍，
      //   把基础1500点二次放大到4125点（30~40档也已1700超标），是间隔异常变大的元凶之一。
      //   ADX 分档点数本身已含趋势强度，无需再乘 tf；EnableAdxGapV1=false 退回旧 ATR 公式。
      double pointsPerDollar = 1.0 / _Point;          // 黄金 _Point=0.01 → 100 点/美元
      double target;
      if(EnableAdxGapV1)
      {
         double basePts = AdxGapPoints(adx);          // ADX 五档点数：100/150/350/800/1500
         target = basePts * volExpand;                // v1.279：不再乘 sideTf/0.8，分档点数即最终基数
         if(adverse) target *= AdxGapAdverseMultV1;   // 逆势侧额外保守（高位档会被最终钳制封顶1500）
      }
      else
      {
         double gridUsd = atr * GridBaseMultiplierV1 * sideTf * volExpand;
         if(gridUsd < GridMinV1) gridUsd = GridMinV1;
         if(gridUsd > GridMaxV1) gridUsd = GridMaxV1;
         target = gridUsd * pointsPerDollar;
      }

      // 连续加仓保护（按侧统计）
      int adds = DgRecentAdds(s, now);
      if(adds >= 4)
      {
         g_combo_side_lock[s] = now + (datetime)ConsecutiveWindowSecV1;  // ≥4次：暂停该侧一个窗口
      }
      else if(adds == 3) target *= ConsecutiveFactor3V1;
      else if(adds == 2) target *= ConsecutiveFactor2V1;

      // 极端趋势暂停逆势（≥5分持续，复用权威分数；与 v1.267 第3层同判据但只禁开不砍仓）
      if(EnableTrendProtectV1 && adverse && sc >= 5)
         g_combo_side_lock[s] = MathMax(g_combo_side_lock[s], now + (datetime)300);

      // 波动率异常暂停逆势
      if(volPause && adverse)
         g_combo_side_lock[s] = MathMax(g_combo_side_lock[s], now + (datetime)300);

      // 保证金约束：不足时只放大
      if(marginThin && g_dg_gap[s] > 0.0 && target < g_dg_gap[s]) target = g_dg_gap[s];

      // 平滑恢复：v1.278 默认「放宽也立即」（AdxGapWidenInstantV1=true）。
      // 裸奔模式下震荡转趋势若慢慢爬升间隔，会带着满仓撞净值硬线——安全优先，放宽立即。
      // 关掉开关则退回旧「收紧立即/放宽平滑」逻辑。
      bool widenNow = AdxGapWidenInstantV1 || target < g_dg_gap[s];
      if(EnableSmoothRecoveryV1 && g_dg_gap[s] > 0.0 && target > g_dg_gap[s] && !widenNow)
         g_dg_gap[s] = g_dg_gap[s] + GridSmoothAlphaV1 * (target - g_dg_gap[s]);
      else
         g_dg_gap[s] = target;                        // 放宽立即/收紧立即/首次

      // v1.274 安全修复：所有系数（趋势/连续加仓/保证金/平滑）算完后做最终钳制。
      // v1.279 修复：ADX分档模式上限由 AdxGapExtremePtsV1×1.3×1.5=2925 改为严格 AdxGapExtremePtsV1=1500。
      //   旧上限为容纳逆势/连加倍率故意放大到2925，打破"100~1500动态切换"承诺，是2925点的直接来源。
      //   现严格封顶1500：低档(100/150/350/800)逆势×1.3、连加×1.5仍有区分度，高档统一封顶1500。
      // 关键：旧 GridMin=2美元=200点 会把新映射的100点拉回200点，故ADX模式必须单独取下限。
      double gapMinPts = EnableAdxGapV1 ? MathMin(AdxGapRangePtsV1, AdxGapWeakPtsV1) : GridMinV1 * pointsPerDollar;
      double gapMaxPts = EnableAdxGapV1 ? AdxGapExtremePtsV1 : GridMaxV1 * pointsPerDollar;
      if(g_dg_gap[s] < gapMinPts) g_dg_gap[s] = gapMinPts;
      if(g_dg_gap[s] > gapMaxPts) g_dg_gap[s] = gapMaxPts;

      // 状态切换日志（限频）
      if(MathAbs(sideTf - g_dg_last_tf[s]) > 0.01 && now - g_dg_log_t[s] >= 30)
      {
         g_dg_log_t[s] = now;
         g_dg_last_tf[s] = sideTf;
         PrintFormat("【动态网格】%s侧 %s ADX%.1f→Factor%.2f ATR%.2f/基准%.2f=%.2f 间隔%.0f点(%.1f美元) 近%d次开仓 %s",
                     (s == SIDE_BUY ? "多" : "空"), (adverse ? "逆势" : (dir == 0 ? "横盘" : "顺势")),
                     adx, sideTf, atr, atrMa, vr, g_dg_gap[s], g_dg_gap[s]/pointsPerDollar, adds,
                     (g_combo_side_lock[s] > now ? "【暂停】" : ""));
      }
   }
}

// IntervalForSide 读取动态网格结果（关=返回0，回落固定档）
double DynGridGapForSide(const int side)
{
   if(!EnableDynamicGridV1) return 0.0;
   return g_dg_gap[side];
}

// v1.281：纯单数阶梯间隔——完全按该侧现有持仓笔数分档，不读ADX/ATR/趋势/波动任何行情因子。
//   入参 count = 已持有笔数；返回的间隔用于「下一笔」（第 count+1 笔）。
//   v1.289用户定稿：第1~15笔100 / 16~20笔200 / 21笔起500。
// v1.315 用 v1.314 预测分数调加仓节奏：分数越高 → 逆势侧加仓间隔越大（少铺单、慢摊平）。
//   只作用逆势侧(DirOf(side)!=g_sc_dir)：顺势侧照常铺、震荡/横盘(dir=0)/低分(<起点)倍率恒1.0。
//   分数从 PredictGapStartScoreV1 到 PredictGapFullScoreV1 线性插值 1.0 → PredictGapMaxMultV1。
//   直接读每秒缓存 g_sc_val/g_sc_dir（BigTrendScore 在 OnTick 早段刷新），零额外计算开销。
double PredictGapMult(const int side)
{
   if(!EnablePredictGapV1) return 1.0;
   if(g_sc_dir == 0 || DirOf(side) == g_sc_dir) return 1.0;   // 顺势侧/横盘不拉大
   double lo = PredictGapStartScoreV1;
   double hi = PredictGapFullScoreV1;
   if(hi <= lo) hi = lo + 1.0;                                 // 防除零/倒挂
   double sc = (double)g_sc_val;
   if(sc <= lo) return 1.0;
   if(sc >= hi) return PredictGapMaxMultV1;
   double t = (sc - lo) / (hi - lo);                           // 0~1 线性插值
   return 1.0 + t * (PredictGapMaxMultV1 - 1.0);
}

double CountGapPoints(const int count)
{
   // v1.332：恢复原密集分档（v1.331 的"恒返2500"已撤销）。
   //   封顶后固定间隔(现1000点)改由加仓路径在"下一笔手数已达MaxNormalLotV1封顶"时才套用，手数没爬到0.1前照原分档快速铺单。
   if(count <= 4)  return CntGap1PtsV5;   // 下一笔是第1~5笔 → 100
   if(count <= 9)  return CntGap2PtsV5;   // 第6~10笔 → 100
   if(count <= 14) return CntGap3PtsV5;   // 第11~15笔 → 100
   if(count <= 19) return CntGap4PtsV5;   // 第16~20笔 → 200
   // v1.324 第21笔起递增：入参count=已持有笔数，下一笔是第count+1笔。
   //   第21笔(count=20)→起始500；第22笔(count=21)→750；第23笔→1000…每多一笔+CountGapIncStepV1
   double gap = CountGapIncStartV1 + (double)(count - 20) * CountGapIncStepV1;
   if(CountGapIncCapV1 > 0.0 && gap > CountGapIncCapV1) gap = CountGapIncCapV1;  // 封顶（0=不封顶）
   return gap;
}

double IntervalForSide(const int side, const int count)
{
   // v1.281 纯单数阶梯：最优先，完全按笔数分档，绕开 ADX动态网格/逆势倍率/顺势拉大等全部行情因子
   if(EnableCountGapV1) return CountGapPoints(count);

   // v1.270 动态网格开启时优先：直接返回模块算好的间隔（已含全部因子），v1.269倍率自动让位
   double dg = DynGridGapForSide(side);
   if(dg > 0.0) return dg;

   double base = (count < IntervalSwitchCount) ? FixedInterval1 : FixedInterval2;   // 前 N 单 100 点 / 之后 150 点
   double wg   = WideTrendGapForSide(side, count);                  // v1.262 单边顺势侧拉大（返回 0=不拉）
   double gap  = (wg > base) ? wg : base;
   gap *= AdverseGapMultForSide(side);                              // v1.269 逆势被套侧按档位拉大间隔（顺势/横盘×1.0）
   return gap;
}

// v1.291 手数-间隔联动：v1.292 默认关（参数换V2/V3后缀强制刷新图表旧值true）。
//   保留函数备用；深套加仓改由 TrapLotForNext() 按目标均价精确反推。
double LotGapLinked(const int side, const int count, double lots)
{
   if(!EnableLotGapLinkV2) return lots;
   if(count < LotGapLinkStartV2 || lots <= 0.0) return lots;

   double gap = IntervalForSide(side, count);
   double base = CountGapPoints(0);                  // 前段基准间隔（第1档，通常100点）
   double result = lots;
   if(base > 0.0 && gap > base)
   {
      double mult = 1.0 + LotGapLinkFactorV3 * (gap / base - 1.0);
      if(mult > 1.0) result *= mult;
   }
   if(DeepAddLotsV2 > 0.0) result += DeepAddLotsV2;
   return result;
}

//------------------------------------------------------------------
// v1.292 深套模式判定：该侧净浮亏≤-TrapTriggerLoss 且笔数≥TrapStartCount。
//   浮亏用 SideProfitMoney（网格口径，排除链单/深水单/追势单），与面板一致。
//------------------------------------------------------------------
bool TrapModeActive(const int side)
{
   if(!EnableTrapModeV1) return false;
   if(CountL(side, GL()) < TrapStartCountV1) return false;
   if(TrapTriggerLossV2 <= 0.0) return true;
   return (SideProfitMoney(side) <= -TrapTriggerLossV2);
}

//------------------------------------------------------------------
// v1.294 浅套稀松判定：浮亏在 (0, TrapTriggerLossV2) 区间内、且笔数已过震荡区 → 用稀松间隔少下单。
//   与 TrapModeActive 互斥：深套一旦触发就走密集，浅套只在「亏了但没深套」this side 生效。
//   浮亏为正（盈利侧）不算浅套，仍走原阶梯——保护前段震荡。
//------------------------------------------------------------------
bool ShallowSparseActive(const int side)
{
   if(!EnableShallowSparseV1) return false;
   if(CountL(side, GL()) < TrapStartCountV1) return false;   // 前15笔震荡区不动
   double pf = SideProfitMoney(side);
   if(pf >= 0.0) return false;                                // 盈利侧不稀松
   if(TrapTriggerLossV2 > 0.0 && pf <= -TrapTriggerLossV2) return false;  // 已深套→走密集
   return true;
}

//------------------------------------------------------------------
// v1.295 首单开仓价：该侧最早一笔网格单的开仓价（作前后两段的价格锚点）。
//   与 LastOrderOpenPrice 反过来取 POSITION_TIME 最小值；排除链/深水/追势单，口径同网格。
//------------------------------------------------------------------
double FirstOrderOpenPrice(const int side, const int layer = 0)
{
   datetime oldest = 0;
   ulong    best   = 0;
   double   open   = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      datetime tm = (datetime)PositionGetInteger(POSITION_TIME);
      if(oldest == 0 || tm < oldest || (tm == oldest && t < best))
      {
         oldest = tm;
         best   = t;
         open   = PositionGetDouble(POSITION_PRICE_OPEN);
      }
   }
   return open;
}

// v1.301 后段判定：现价顺单边离首单开仓价达到 AnchorMoveUSD_V6 美元 → 切后段。
//   空单（被套在涨势）：Ask - first >= move；多单（被套在跌势）：first - Bid >= move。
bool AnchorRearActive(const int side)
{
   if(!EnableAnchorGridV2) return false;
   if(CountL(side, GL()) <= 0) return false;
   double first = FirstOrderOpenPrice(side, GL());
   if(first <= 0.0) return false;
   double move = AnchorMoveUSD_V6;
   if(move <= 0.0) return false;
   double price = (side == SIDE_BUY) ? Bid() : Ask();
   return (side == SIDE_BUY) ? ((first - price) >= move) : ((price - first) >= move);
}

// v1.305 后段已开单数：统计该侧网格持仓中「开仓价位移已达触发距离 move」的笔数，作为间隔累加基数。
//   与 AnchorRearActive 同口径（只是用开仓价代替现价）：空单开仓价高于首单价>=move、多单开仓价低于首单价>=move。
//   排除链/深水/追势单，按 GL() 分层；严格>=move 保证前段单不会被误算进去。
int AnchorRearOpenedCount(const int side, const int layer)
{
   double first = FirstOrderOpenPrice(side, layer);
   if(first <= 0.0) return 0;
   double move = AnchorMoveUSD_V6;
   if(move <= 0.0) return 0;
   int cnt = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!PosInLayer(t, layer)) continue;
      double op = PositionGetDouble(POSITION_PRICE_OPEN);
      if(side == SIDE_BUY) { if(first - op >= move) cnt++; }   // 多单后段：开仓价低于首单价>=move
      else                 { if(op - first >= move) cnt++; }   // 空单后段：开仓价高于首单价>=move
   }
   return cnt;
}

// v1.305 后段当前间隔：起始间隔 + 每多开一笔累加步长（实际下单与面板显示同源）。
//   第1笔后段单间隔=起始(1000)；开完第1笔后已开数=1→下一笔1500；再下一笔2000……步长0=固定不累加。
double AnchorRearGapNow(const int side, const int layer)
{
   if(AnchorRearGapStepV1 <= 0.0) return AnchorRearGapPtsV2;
   return AnchorRearGapPtsV2 + AnchorRearGapStepV1 * AnchorRearOpenedCount(side, layer);
}

//------------------------------------------------------------------
// v1.293 深套专用手数（收敛收口版）：按「把均价拉到 target」反推总需手数，平摊到 TrapSteps 笔。
//   ★修 v1.292 的 MathAbs 误判：达标后 abs 又变大→继续补；改带方向差距 only-if。
//   空单 target = Ask - dist（现价下方）；多单 target = Bid + dist（现价上方）。
//   带方向差距 gap = target-avg（买）/ avg-target（卖），仅当 gap>0 才需追价；
//   gap<=TrapConvergeBufPts → 均价进目标区间 → 锁 g_trap_settled[side]，此后只用封顶小单，不再追价。
//   浮亏回到触发阈值内（TrapModeActive=false）→ 解锁，下一轮深套可重新追价。
//------------------------------------------------------------------
double TrapLotForNext(const int side, const double fallback)
{
   if(!TrapModeActive(side)) { g_trap_settled[side] = false; return fallback; }
   // v1.331 深套也封顶0.1手：反推手数(原本可达2手)统一钳到MaxNormalLotV1
   //   注意fallback在进入深套前已被NextLot钳到0.1，这里对"反推放大"的分支再钳一次
   const double v1331_cap = (EnableFlatLotGapV1 && MaxNormalLotV1 > 0.0) ? MaxNormalLotV1 : 0.0;

   double L = LotsL(side, GL());
   double avg = AvgL(side, GL());
   if(L <= 0.0 || avg <= 0.0) return fallback;

   if(TrapMaxSideLotsV2 > 0.0 && L >= TrapMaxSideLotsV2) return 0.0;  // 总量硬顶：不再加

   double small = fallback;
   if(TrapConvergedCapLotV1 > 0.0 && small > TrapConvergedCapLotV1)
      small = TrapConvergedCapLotV1;   // 收敛后单笔封顶（v1.293 手数更省的核心）

   if(g_trap_settled[side]) return small;   // 已收敛锁定：无论价格再跑多远，只下小单

   double dist = TrapTargetDistPtsV1 * _Point;
   if(dist <= 0.0) return fallback;

   double price  = (side == SIDE_BUY) ? Bid() : Ask();
   double target = (side == SIDE_BUY) ? (price + dist) : (price - dist);
   // 带方向差距：仅「均价还没到目标」为正；越过去（已达标/优于目标）为负→不追
   double gap = (side == SIDE_BUY) ? (target - avg) : (avg - target);
   if(gap <= 0.0 || gap <= TrapConvergeBufPtsV1 * _Point)
   {
      g_trap_settled[side] = true;      // 进入目标区间，锁住不再追价
      return small;
   }

   double need = L * gap / dist;         // 反推总需补手数（gap>0 才有意义）
   int steps = TrapStepsV1;
   if(steps < 1) steps = 1;
   double lot = need / (double)steps;
   if(lot > TrapMaxLotPerOrderV2) lot = TrapMaxLotPerOrderV2;
   if(lot < small) lot = small;
   if(v1331_cap > 0.0 && lot > v1331_cap) lot = v1331_cap;   // v1.331 深套反推手数封顶0.1
   return NormalizeLots(lot);
}

//==================================================================
// 滑点检测 + 超阈暂停 + 经济新闻过滤（v1.163）
// 设计要点：
//  - 请求价 = 下单瞬间的 Ask/Bid；成交价 = CTrade.ResultPrice()（券商真实成交价）
//  - 滑点 = 成交价 - 请求价，按方向折成「对己不利为正」：多单成交价>请求价=亏；空单成交价<请求价=亏
//  - 超阈暂停只拦开新仓（首单/加仓/补仓/顺势链统一在两处开仓函数入口调用），不碰平仓/改TP
//  - 新闻用 MQL5 内置经济日历；终端没日历数据或读取失败 → 自动降级为不拦，不误伤交易
//==================================================================

// 把一笔成交的真实滑点记入统计，并按阈值决定是否暂停开仓
void RecordSlippage(const int side, const double req_price, const string tag)
{
   if(!EnableSlipDiag) return;
   double fill = trade.ResultPrice();
   if(fill <= 0.0 || req_price <= 0.0) return;   // 券商没返回成交价，跳过
   double raw = (side == SIDE_BUY) ? (fill - req_price) : (req_price - fill);
   double pts = raw / _Point;                    // 正=对己不利（多买贵/空卖便宜）
   g_slip_last = pts;
   g_slip_cnt++;
   g_slip_sum += pts;
   if(pts > g_slip_max) g_slip_max = pts;

   // 记录诊断：每笔成交都写日志（含请求价/成交价/滑点），日志含累计均值便于长期观察
   PrintFormat("【滑点记录】%s %s 请求%.*f 成交%.*f 滑点%+.1f点（正=不利）｜本次第%d笔 均值%+.1f 最大%+.1f",
               tag, (side == SIDE_BUY ? "多" : "空"), _Digits, req_price, _Digits, fill, pts,
               g_slip_cnt, (g_slip_cnt > 0 ? g_slip_sum / g_slip_cnt : 0.0), g_slip_max);

   // 超阈暂停：只看不利滑点；有利滑点按参数可忽略
   if(SlipPausePoints <= 0) return;
   bool adverse = (pts > 0.0);
   if(SlipIgnorePositive && !adverse) return;
   if(pts > (double)SlipPausePoints)
   {
      g_slip_pause_until = TimeCurrent() + SlipPauseSec;
      PrintFormat("【滑点超阈·暂停开仓】%s 实际滑点 %.1f 点 > %d 点 → 暂停开新仓 %d 秒（止盈/平仓照常）",
                  tag, pts, SlipPausePoints, SlipPauseSec);
   }
}

// 开仓总闸之一：滑点超阈暂停期内拦开新仓
bool SlipPauseBlocks()
{
   if(g_slip_pause_until <= TimeCurrent()) return false;
   static datetime last_log = 0;
   if(TimeCurrent() - last_log >= 10)
   {
      last_log = TimeCurrent();
      PrintFormat("【滑点暂停中】剩余 %d 秒不开新仓（已有持仓按止盈线管理，不受影响）",
                  (int)(g_slip_pause_until - TimeCurrent()));
   }
   return true;
}

// 字符串是否含某货币（逗号分隔，精确匹配）
bool NewsCurrencyMatch(const string cur)
{
   if(StringLen(NewsCurrencies) == 0) return true;   // 空串=所有货币
   string parts[];
   int n = StringSplit(NewsCurrencies, ',', parts);
   for(int i = 0; i < n; i++)
   {
      string s = parts[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      if(s == cur) return true;
   }
   return false;
}

// 扫描经济日历：找未来最近的、重要性达标、货币匹配的事件，缓存到全局变量。
// 返回 false 表示取不到日历数据（终端无日历/未授权），调用方据此降级不拦。
bool ScanNewsCalendar()
{
   datetime now = TimeCurrent();
   if(now - g_news_scan_at < 60 && g_news_scan_at > 0) return (g_news_next > 0 || g_news_hit);
   g_news_scan_at = now;
   g_news_next = 0; g_news_title = "";

   MqlCalendarValue vals[];
   datetime from = now - NewsAfterMin * 60;                 // 含刚公布后仍在窗口内的
   datetime to   = now + NewsLookAheadHours * 3600;
   int got = CalendarValueHistory(vals, from, to);
   if(got <= 0) return false;                               // 无日历数据 → 降级

   // 只留重要性/货币达标的，取其中时间最近的一个。
   // 注意：importance/currency_code 属于 MqlCalendarEvent，要用 event_id 反查；MqlCalendarValue 里只有 time/value。
   datetime best = 0;
   string   best_title = "";
   for(int i = 0; i < got; i++)
   {
      if(vals[i].time <= 0) continue;
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id, ev)) continue;
      if((int)ev.importance < NewsImportance) continue;
      MqlCalendarCountry country;
      if(!CalendarCountryById(ev.country_id, country)) continue;
      if(!NewsCurrencyMatch(country.currency)) continue;
      if(best == 0 || vals[i].time < best)
      {
         best = vals[i].time;
         best_title = ev.name;
      }
   }
   g_news_next  = best;
   g_news_title = best_title;
   return true;
}

// 统一刷新新闻状态：给开仓总闸和面板共用，避免面板用旧状态。
// 取不到日历时降级为不拦、也不预警；同一事件只预警一次，不刷屏。
void UpdateNewsState()
{
   g_news_hit = false;
   if(!EnableNewsFilter) return;
   if(!ScanNewsCalendar()) return;

   datetime now = TimeCurrent();
   if(g_news_next <= 0) return;
   g_news_hit = (now >= g_news_next - NewsBeforeMin * 60 &&
                 now <= g_news_next + NewsAfterMin * 60);

   if(NewsWarnMin > 0 && !g_news_hit && g_news_warned_at != g_news_next &&
      now >= g_news_next - NewsWarnMin * 60 && now < g_news_next - NewsBeforeMin * 60)
   {
      g_news_warned_at = g_news_next;
      PrintFormat("【新闻预警】%s %s 还有 %d 分钟公布（前%d/后%d分钟暂停开新仓）",
                  TimeToString(g_news_next, TIME_DATE | TIME_MINUTES), g_news_title,
                  (int)((g_news_next - now) / 60), NewsBeforeMin, NewsAfterMin);
   }
}

// 开仓总闸之二：当前是否处于重要新闻禁开窗口（前/后 N 分钟）
// v1.256：默认只拦逆势侧（NewsBlockAdverseOnlyV1=true），方向明确时顺势侧照常开；
//   方向不明(dir=0)时保守双向拦；设 false 退回旧行为（窗口内多空全停）。
bool NewsBlocksOpen(const int side = -1)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(!EnableNewsFilter) return false;
   UpdateNewsState();
   if(!g_news_hit) return false;

   // v1.256：只拦逆势侧——方向明确且本单是顺势侧 → 放行
   if(NewsBlockAdverseOnlyV1 && side >= 0 && g_trend_dir != 0 && DirOf(side) == g_trend_dir)
      return false;

   static datetime last_log = 0;
   datetime now = TimeCurrent();
   if(now - last_log >= 30)
   {
      last_log = now;
      PrintFormat("【新闻过滤·暂停开仓】%s %s 数据窗口（前%d/后%d分钟）→ %s；已有持仓照常管理",
                  TimeToString(g_news_next, TIME_DATE | TIME_MINUTES), g_news_title,
                  NewsBeforeMin, NewsAfterMin,
                  (NewsBlockAdverseOnlyV1 ? "暂停逆势侧开新仓（顺势侧照常）" : "暂停开新仓"));
   }
   return true;
}

//==================================================================
// 开仓 / 平仓
//==================================================================
void Diag352(const string msg);   // v1.370 前置声明：普通网格开仓也要写全量诊断

bool OpenPosition(const int side, const double lots, const string tag)
{
   if(BigTrendStopBlocks()) return false;   // v1.310 大行情止损：当日停开期内所有真实下单一律拦（最后一道保险）
   // v1.259 最后一道保险：任何真实下单出口，只要该侧停单按钮亮红就绝对不开（强制放行期豁免）。
   //   与 CanOpenNew 的硬闸双保险——即使将来新增下单路径忘记走 CanOpenNew，这里也拦得住。
   if(EnableUniSideV1 && g_uni_off[side] && !UniForceActive(side)) return false;
   if(SlipPauseBlocks()) return false;   // v1.163 滑点超阈暂停
   if(NewsBlocksOpen(side)) return false;   // v1.163 重要新闻窗口
   string cmt = OrderComment + "|" + tag;
   bool ok = false;
   double req_price = (side == SIDE_BUY) ? Ask() : Bid();   // 请求价（下单前取）
   if(side == SIDE_BUY)
      ok = trade.Buy(lots, _Symbol, 0.0, 0.0, 0.0, cmt);
   else
      ok = trade.Sell(lots, _Symbol, 0.0, 0.0, 0.0, cmt);

   if(ok)
   {
      RecordSlippage(side, req_price, tag);
      PrintFormat("【%s】%s %.2f 手 @%.*f（%s）", tag, (side == SIDE_BUY ? "开多" : "开空"),
                  lots, _Digits, req_price, cmt);
      // v1.370 全量开仓诊断：区分普通网格与★锁，锁定后不应再出现 GRID 开仓
      Diag352(StringFormat("OPEN side=%s lot=%.2f kind=GRID tag=%s lockside=%d",
                           (side == SIDE_BUY ? "多" : "空"), lots, tag, GetLockSnap().side));
   }
   else
   {
      // 失败原因一次只报一条：行情跳动/滑点会导致同一秒反复重试，不节流会刷满日志
      static datetime last_fail = 0;
      if(TimeCurrent() - last_fail >= 10)
      {
         last_fail = TimeCurrent();
         PrintFormat("【%s】%s %.2f 手下单失败 ret=%d %s", tag, (side == SIDE_BUY ? "多" : "空"),
                     lots, trade.ResultRetcode(), trade.ResultRetcodeDescription());
      }
   }
   return ok;
}

//==================================================================
// v1.335 双向锁仓单：某侧网格单铺到封顶手数时,反向同步开一单等手数★锁单。
//   ★锁单是独立单种——不计入网格手数/阶梯/均价/止盈/硬顶(见 IsLockTicket 排除点),
//   只留在对冲池里,作为解套配对的弹药或被平对象(net≥0.05 才动手,续 v1.333)。
//   本身不设 TP、不参与任何网格止盈,只靠对冲解套配对平掉。
//==================================================================
int CountLockSide(const int side)
{
   int n = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(!IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      n++;
   }
   return n;
}

// v1.370 面板★锁单统计：网格口径(CountL/SideLots/SideProfitMoney)用 IsLockTicket 排除了★锁，
//   面板原先完全看不到这20笔反向★锁。这里单独给出★锁的手数/浮盈，专供面板显示，不参与任何交易逻辑。
double LockLots(const int side)
{
   double v = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(!IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      v += PositionGetDouble(POSITION_VOLUME);
   }
   return v;
}

// v1.370 ★锁单浮盈（含库存费），专供面板显示
double LockProfitMoney(const int side)
{
   double p = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(!IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return p;
}

//==================================================================
// v1.370 重写核心：★锁账户快照——唯一真相源。
//   每 tick 从账户真实持仓现算，绝不缓存到内存变量。
//   这样策略测试多轮/EA重启/状态被重置都改变不了它：账户里有★锁就是锁过了。
//==================================================================
LockSnap GetLockSnap()
{
   LockSnap r;
   r.buyCnt = 0; r.sellCnt = 0;
   r.firstBuyTk = 0; r.firstSellTk = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(!IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY)
      {
         r.buyCnt++;
         if(r.firstBuyTk == 0 || t < r.firstBuyTk) r.firstBuyTk = t;
      }
      else
      {
         r.sellCnt++;
         if(r.firstSellTk == 0 || t < r.firstSellTk) r.firstSellTk = t;
      }
   }
   if(r.buyCnt > 0 && r.sellCnt > 0)      r.side = -2;          // 异常：两侧都有★锁
   else if(r.buyCnt > 0)                  r.side = SIDE_BUY;    // 只有多★锁
   else if(r.sellCnt > 0)                 r.side = SIDE_SELL;   // 只有空★锁
   else                                   r.side = -1;          // 无★锁
   return r;
}

// 账户当前是否已有任意★锁（网格冻结判据，替代旧的 g_lock_side）
bool HasAnyLock()
{
   return (GetLockSnap().side >= 0);
}

// 某方向★锁笔数（替代旧 CountLockSide 的封装，语义统一）
int LockCount(const int side)
{
   LockSnap s = GetLockSnap();
   return (side == SIDE_BUY ? s.buyCnt : s.sellCnt);
}

// v1.370 诊断：关键节点+所有真实开仓写文件（Common/Files/GG_v1370_diag.txt，回测后可读，证实每笔来自哪条路径）
void Diag352(const string msg)
{
   int h = FileOpen("GG_v1370_diag.txt", FILE_WRITE|FILE_READ|FILE_TXT|FILE_ANSI|FILE_COMMON);
   if(h == INVALID_HANDLE) return;
   FileSeek(h, 0, SEEK_END);
   FileWrite(h, TimeToString(TimeCurrent(), TIME_DATE|TIME_SECONDS), " ", msg);
   FileClose(h);
}

//==================================================================
// v1.370 重写：开一单★锁。唯一真相源=账户持仓快照，无任何内存状态。
//   规则（发单前从账户持仓现算，任何路径/多轮/重启都绕不过）：
//     1) 账户两侧都有★锁(异常) → 拒（交给 EnforceSingleLockGroup 清）
//     2) 账户已有某方向★锁：只允许同方向续开补满本组，反方向一律拒
//     3) 账户★锁总数 ≥ 20 → 全拒（本轮目标就是20笔一对一）
//     4) 账户无★锁 → 放行第一笔（方向由 CheckLotStop 唯一决定）
//   ★锁是配对弹药，不走 OpenPosition 的方向闸；仅保留大单边拦截+最小手数校验。
//==================================================================
// v1.370 治本：★锁手数跟随被套侧网格实际手数，消除"锁4手 vs 网格0.85手"的反向敞口错配。
//   旧版每笔★锁固定 0.2 手，20笔锁=4手，而被套网格20笔累计仅约0.85手 → 锁比被套重约5倍。
//   行情回头时被套侧解套赚回的钱，远不够覆盖反向★锁的亏损 → trim 平锁兑现实亏、本金缩水。
//   现在：每笔★锁手数 = 被套侧网格当前总手数(SideLots) / 目标锁笔数，使★锁总手数≈网格总手数，
//   方向相反、金额对等，行情回头时两侧盈亏基本抵消，只剩点差/库存费，不再结构性亏本金。
//   说明：SideLots 已排除★锁/链单/深水单，统计的是纯网格手数，口径正确。
//   只改手数计算，不改笔数/配对顺序/盈利闸/账户快照/只锁被套侧/三保护开关/无自动止损。
//==================================================================
double LockLotFollowGrid(const int adverseSide, const int lockTarget)
{
   if(lockTarget <= 0) return 0.0;
   double gridLots = SideLots(adverseSide);          // 被套侧纯网格总手数（排除★锁等）
   if(gridLots <= 0.0) return 0.0;
   double per = gridLots / (double)lockTarget;       // 平均分摊到每笔★锁
   double lo  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   if(lo <= 0.0) lo = 0.01;
   if(per < lo) per = lo;                            // 至少品种最小手数，避免开不出来
   return NormalizeLots(per);
}

//==================================================================
bool OpenLockPosition(const int side, const double lots)
{
   static datetime lk_block_log = 0;
   bool lk_canlog = (TimeCurrent() - lk_block_log >= 30);
   string sname = (side == SIDE_BUY ? "多" : "空");

   LockSnap snap = GetLockSnap();
   int snapTotal = snap.buyCnt + snap.sellCnt;

   // 闸1：两侧都有★锁=异常态，拒绝开新单（巡检会清掉后开组）
   if(snap.side == -2)
   {
      Diag352(StringFormat("LOCK_BLOCK side=%s reason=BOTH buy=%d sell=%d", sname, snap.buyCnt, snap.sellCnt));
      if(lk_canlog) { lk_block_log = TimeCurrent(); PrintFormat("【★锁 v1.370】%s侧拒开：账户两侧都有★锁(多%d/空%d)，等巡检去重", sname, snap.buyCnt, snap.sellCnt); }
      return false;
   }
   // 闸2：已有组但方向相反 → 绝不开第二组
   if(snap.side >= 0 && snap.side != side)
   {
      Diag352(StringFormat("LOCK_BLOCK side=%s reason=OPPOSITE existing=%s cnt=%d",
                           sname, (snap.side == SIDE_BUY ? "多" : "空"), snapTotal));
      if(lk_canlog) { lk_block_log = TimeCurrent(); PrintFormat("【★锁 v1.370】%s侧拒开：账户已有%s★锁组(%d笔)，只锁一边不开第二组",
                     sname, (snap.side == SIDE_BUY ? "多" : "空"), snapTotal); }
      return false;
   }
   // 闸3：本组已满20 → 全拒
   if(snapTotal >= 20)
   {
      Diag352(StringFormat("LOCK_BLOCK side=%s reason=CAP total=%d", sname, snapTotal));
      if(lk_canlog) { lk_block_log = TimeCurrent(); PrintFormat("【★锁 v1.370】%s侧拒开：账户★锁已满%d笔(20笔一对一硬顶)", sname, snapTotal); }
      return false;
   }

   double L = NormalizeLots(lots);
   if(L <= 0.0)
   {
      if(lk_canlog) { lk_block_log = TimeCurrent(); PrintFormat("【★锁 v1.370】手数%.2f 归一化后<=0（品种最小手数限制）", lots); }
      return false;
   }
   if(BigTrendStopBlocks())
   {
      if(lk_canlog) { lk_block_log = TimeCurrent(); PrintFormat("【★锁 v1.370】%s侧被大单边行情拦截", sname); }
      return false;
   }

   string tag = StringFormat("★锁%s★", (side == SIDE_BUY ? "多" : "空"));
   string cmt = OrderComment + "|" + tag;
   double price = (side == SIDE_BUY) ? Ask() : Bid();
   bool ok = (side == SIDE_BUY) ? trade.Buy(L, _Symbol, 0.0, 0.0, 0.0, cmt)
                                : trade.Sell(L, _Symbol, 0.0, 0.0, 0.0, cmt);
   if(ok)
   {
      // 方向不记内存：发完单重新扫账户，实际结果就是真相
      LockSnap after = GetLockSnap();
      Diag352(StringFormat("LOCKFILL side=%s lot=%.2f afterBuy=%d afterSell=%d total=%d",
                           sname, L, after.buyCnt, after.sellCnt, after.buyCnt + after.sellCnt));
      PrintFormat("【★锁 v1.370】反向开%s锁仓 %.2f 手 @%.*f（账户现%d笔★锁）——供对冲解套配对",
                  sname, L, _Digits, price, after.buyCnt + after.sellCnt);
   }
   else
      PrintFormat("【★锁 v1.370】反向开%s锁仓失败 ret=%d %s",
                  sname, trade.ResultRetcode(), trade.ResultRetcodeDescription());
   return ok;
}

// v1.370 Tick巡检兜底：若账户【同时】出现多★锁和空★锁（第二组），立即平掉【后开那组】，
//   只保留 ticket 最小的先开组（20笔一对一）。这是发单闸之外的最后一道物理保证——
//   哪怕真有未知路径绕过了 OpenLockPosition 的快照闸开出第二组，也会在下一 tick 被清掉，
//   账户层面永远只有一组★锁。只动★锁单(IsLockTicket)，绝不碰网格/★顺/★追/★深。
void EnforceSingleLockGroup()
{
   int    cnt[2] = {0, 0};
   ulong  minTk[2] = {0, 0};
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t) || !IsLockTicket(t)) continue;
      int sd = ((int)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? SIDE_BUY : SIDE_SELL;
      cnt[sd]++;
      if(minTk[sd] == 0 || t < minTk[sd]) minTk[sd] = t;
   }
   // 两侧都有★锁 → 违规，平掉后开组（ticket 最小那组=先开，保留它）
   if(cnt[SIDE_BUY] > 0 && cnt[SIDE_SELL] > 0)
   {
      int keepSide = (minTk[SIDE_BUY] < minTk[SIDE_SELL]) ? SIDE_BUY : SIDE_SELL;
      int dropSide = (keepSide == SIDE_BUY) ? SIDE_SELL : SIDE_BUY;
      int dropped = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !IsMine(t) || !IsLockTicket(t)) continue;
         int sd = ((int)PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY) ? SIDE_BUY : SIDE_SELL;
         if(sd != dropSide) continue;
         if(trade.PositionClose(t)) dropped++;
      }
      Diag352(StringFormat("LOCKPURGE keep=%s drop=%s dropped=%d",
                           (keepSide == SIDE_BUY ? "多" : "空"),
                           (dropSide == SIDE_BUY ? "多" : "空"), dropped));
      PrintFormat("【★锁组去重 v1.370】账户两侧同时存在★锁→保留先开%s组(%d笔)、平掉后开%s组%d笔，本轮只留一组一对一",
                  (keepSide == SIDE_BUY ? "多" : "空"), cnt[keepSide],
                  (dropSide == SIDE_BUY ? "多" : "空"), dropped);
   }
}

// v1.354 账户是否【彻底空仓】：没有任何本EA持仓（网格/★锁/★追/★深/★链 全算）。
//   用途：锁定侧 g_lock_side 只在账户全空时才解锁——防止同一波行情里被套侧网格被配对平光后
//   就解锁，另一侧随后铺到0.09又被锁定、再开一组★锁 → 两边各20单（用户截图实测的bug）。
bool IsAnyEAPosition()
{
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      return true;
   }
   return false;
}

// v1.370 清掉「盈利侧先达线」留下的那1笔0.09网格锚点：
//   单边空行情里，多侧网格也可能先摸到0.09→留1笔锚点(41单里的第41单)。
//   一旦锁定被套侧，这1笔已无意义（本轮只锁被套侧、盈利侧永不开锁），清掉后正好
//   20笔被套网格 + 20笔0.2★锁 = 40笔，不再出现“多1笔/两边各20单”。
int CloseOppositeAnchor(const int side)
{
   int closed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong tk = PositionGetTicket(i);
      if(tk == 0 || !IsMine(tk)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      if(!IsAnchorTicket(tk)) continue;             // 只清≥0.09的纯网格锚点，不碰★锁/★顺/★追/★深
      double vol = NormalizeLots(PositionGetDouble(POSITION_VOLUME));
      if(trade.PositionClose(tk))
      {
         closed++;
         Diag352(StringFormat("CLEANANCHOR side=%s lot=%.2f", (side == SIDE_BUY ? "多" : "空"), vol));
      }
   }
   if(closed > 0)
   {
      g_stop_lot[side] = false;   // v1.370：只清网格停开标志，锁仓方向/笔数一律从账户持仓现算，无内存状态
      PrintFormat("【清盈利侧锚点 v1.370】%s侧%d笔≥%.2f手网格锚点已清（先达线留下、锁定后不再需要）→ 总笔数回到40=20被套网格+20笔0.2★锁",
                  (side == SIDE_BUY ? "多" : "空"), closed, NormalizeLots(LotStopLotV1));
   }
   return closed;
}

// v1.352 铺到触发手数需要几笔：按手数阶梯(SeqLot: 第0笔=InitialLots,第k笔=g_lots[k-1])数到首个>=trigLot。
//   这就是用户说的"被套19笔"——固定笔数，不随盘中止盈平仓而缩小（旧版target=npos取当前持仓会被止盈压到1笔）。
int StopLockTargetCount(const double trigLot)
{
   double first = NormalizeLots(InitialLots);
   if(first >= trigLot - 1e-8) return 1;
   for(int i = 0; i < ArraySize(g_lots); i++)
   {
      if(g_lots[i] >= trigLot - 1e-8) return i + 2;   // g_lots[i] 对应第 (i+2) 笔（第1笔是InitialLots）
   }
   return MathMax(1, ArraySize(g_lots) + 1);
}

//==================================================================
// v1.336 单笔达线停开 + 反向锁仓：每 tick 判定某侧网格池是否出现单笔 ≥ LotStopLotV1。
//   达线 → 置位 g_stop_lot[s]（该侧停开网格单），并反向开一单 LotStopLockLotV1 手★锁单对冲。
//   恢复：该侧网格池清仓 → g_stop_lot[s]=false（重新允许开单）。
//   口径与对冲池一致：排除 ★顺/★追/★锁（★锁单不算网格单、不触发停开）。
//   v1.339：撤销 v1.338 累计≥0.3手口径，只认单笔≥LotStopLotV1；累计手数仅作诊断显示，不触发。
//   放在 OpenLockPosition 之后（MQL5 要求先定义后调用）。
//==================================================================
// v1.370【推倒重写】单笔达线停开 + 反向锁仓。
//   核心原则：唯一真相源=账户真实★锁持仓，零内存状态。
//   流程：
//     A. 功能关 → 清网格停开标志，返回。
//     B. 账户已有★锁（snap.side>=0）→ 本轮已锁，方向由持仓决定（不重判、不复位）：
//        - 两侧都有(异常) → 交给 EnforceSingleLockGroup 去重，本 tick 不开新单。
//        - 只有一侧 → 该侧就是已锁方向，被套侧=其反向；只把本组补到 target 笔，绝不碰反方向。
//     C. 账户无★锁 → 找被套侧(网格浮亏更深)单笔达 0.09 → 首次锁定：清盈利侧锚点 + 一次开满 N 笔反向★锁。
//   无论多轮回测/EA重启/状态重置，账户持仓不变，绝不会重判方向开出第二组。
//==================================================================
void CheckLotStop()
{
   if(!EnableLotStopV1)
   {
      g_stop_lot[0] = false; g_stop_lot[1] = false;
      return;
   }
   double trigLot = NormalizeLots(LotStopLotV1);
   if(trigLot <= 0.0) return;

   // ---- B. 账户已有★锁：本轮已锁，方向由账户持仓决定，直接按此推导，不再重判被套侧 ----
   //   这是根治"两边各20单"的关键：不缓存方向，账户里★锁在哪边，方向就是哪边。
   LockSnap snap = GetLockSnap();
   if(snap.side != -1)
   {
      if(snap.side == -2)
      {
         // 异常：两侧都有★锁 → 巡检稍后去重，本 tick 什么都不开
         Diag352(StringFormat("LOCKED state=BOTH buy=%d sell=%d (wait purge)", snap.buyCnt, snap.sellCnt));
         return;
      }
      // 已锁方向 = snap.side（★锁所在方向），被套网格侧 = 其反向
      int lockDir   = snap.side;
      int adverseS  = (lockDir == SIDE_BUY ? SIDE_SELL : SIDE_BUY);  // 被套网格侧
      int lockCount = (lockDir == SIDE_BUY ? snap.buyCnt : snap.sellCnt);

      // 本轮目标笔数：由被套侧网格笔数+阶梯笔数决定（无内存缓存，每 tick 现算，随配对消耗自然收敛）
      // v1.370 动态一对一：★锁笔数严格跟随被套侧【当前网格笔数】。
      //   对冲配对(HedgePairClose)只平同侧网格、不碰反向★锁 → 网格18笔而锁仍20笔，数量对不上。
      //   现在每 tick 用 gridN 当唯一目标：网格被对冲平掉几笔，★锁就同步平掉几笔，永远一对一。
      int gridN   = 0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !IsMine(t)) continue;
         if(IsChainTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;
         if((int)PositionGetInteger(POSITION_TYPE) != adverseS) continue;
         gridN++;
      }
      int target = gridN;            // v1.370：目标=当前网格笔数（不再 MathMax 阶梯数，也不再固定20）
      // v1.370【数量一致】撤销 v1.367 的硬上限 20——用户实测网格铺到 21 笔、★锁被卡在 20 笔，
      //   面板显示"空单21笔/★锁20笔"对不齐。阶梯最多 38 档，放宽到 40，让★锁严格跟随网格笔数。
      if(target > 40) target = 40;   // 安全上限：阶梯最多38档，留2笔余量

      g_stop_lot[adverseS] = true;   // 被套侧网格持续停开
      g_stop_lot[lockDir]   = true;   // ★锁侧也停开网格，防它再铺到0.09形成第二组

      // v1.370 治本：★锁手数跟随被套侧网格实际手数（不再固定0.2），金额对等、消除5倍反向敞口
      double lkLot = LockLotFollowGrid(adverseS, target);

      // ---- (1) 锁不够 → 补开到 target（网格新增/首次达线时）----
      if(lkLot > 0.0 && lockCount < target)
      {
         int need = target - lockCount;
         for(int k = 0; k < need; k++)
         {
            if(!OpenLockPosition(lockDir, lkLot)) break;
            LockSnap now = GetLockSnap();
            lockCount = (lockDir == SIDE_BUY ? now.buyCnt : now.sellCnt);
            if(lockCount >= target) break;
         }
         Diag352(StringFormat("LOCK_TOPUP dir=%s lockCount=%d target=%d gridN=%d",
                              (lockDir == SIDE_BUY ? "多" : "空"), lockCount, target, gridN));
      }

      // ---- (2) v1.370 锁多于网格 → 无条件平掉多余★锁，严格跟随网格保持一对一 ----
      //   v1.368 曾给 trim 卡盈利闸（只平浮盈>0的锁），实测导致数量永远对不齐：
      //   网格被对冲平掉后锁的浮亏单平不掉 → 锁卡在19笔、网格只剩4笔（截图实测）。
      //   v1.370 用户拍板：对冲保盈利（HedgePairClose/HedgeCrossClose 盈利闸不动），
      //   但 trim 只做数量同步、不卡盈利——网格减到几笔，锁就无条件平到几笔，数量永远一致。
      //   trim 平的是反向锁单（与网格方向相反），其浮亏会被网格侧对应浮盈覆盖，属配对同步。
      //   只动★锁单(IsLockTicket)，绝不碰网格/★顺/★追/★深。每 tick 最多平 excess 笔，下 tick 继续。
      if(lockCount > target)
      {
         int excess = lockCount - target;
         int dropped = 0;
         for(int i = PositionsTotal() - 1; i >= 0 && dropped < excess; i--)
         {
            ulong t = PositionGetTicket(i);
            if(t == 0 || !IsMine(t) || !IsLockTicket(t)) continue;
            if((int)PositionGetInteger(POSITION_TYPE) != lockDir) continue;
            if(!PositionSelectByTicket(t)) continue;
            if(trade.PositionClose(t) && VerifyCloseDone(t)) dropped++;
         }
         Diag352(StringFormat("LOCK_TRIM dir=%s lockCount=%d target=%d gridN=%d dropped=%d",
                              (lockDir == SIDE_BUY ? "多" : "空"), lockCount, target, gridN, dropped));
         if(dropped > 0)
            PrintFormat("【一对一跟随 v1.370】网格现%d笔、★锁%d笔 → 无条件平掉多余%d笔★锁，数量严格对齐",
                        gridN, lockCount, dropped);
      }
      return;   // 已锁：本 tick 到此为止，绝不再判另一侧的达线
   }

   // ---- C. 账户无★锁：找被套侧(网格浮亏更深)单笔达线 → 首次锁定 ----
   int adverseSide = (SideProfitMoney(SIDE_BUY) <= SideProfitMoney(SIDE_SELL)) ? SIDE_BUY : SIDE_SELL;
   int npos[2] = {0, 0};
   double maxLot[2] = {0.0, 0.0}, sumLot[2] = {0.0, 0.0};

   for(int s = 0; s < 2; s++)
   {
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !IsMine(t)) continue;
         if(IsChainTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;   // 纯网格口径
         if((int)PositionGetInteger(POSITION_TYPE) != s) continue;
         npos[s]++;
         double v = NormalizeLots(PositionGetDouble(POSITION_VOLUME));
         if(v > maxLot[s]) maxLot[s] = v;
         sumLot[s] += v;
      }
      if(npos[s] <= 0) g_stop_lot[s] = false;   // 该侧网格清仓 → 恢复开单

      // 未达线诊断（数值变化或心跳才打，接近线才报）
      bool near = (maxLot[s] >= trigLot - 0.03);
      bool changed = (npos[s] != g_diag_last_cnt[s]) ||
                     (MathAbs(maxLot[s] - g_diag_last_max[s]) > 1e-8) ||
                     (MathAbs(sumLot[s] - g_diag_last_sum[s]) > 1e-8);
      bool heartbeat = (StopDiagSecV1 > 0 && TimeCurrent() - g_diag_t[s] >= StopDiagSecV1);
      if(npos[s] > 0 && near && (changed || heartbeat))
      {
         g_diag_last_cnt[s] = npos[s];
         g_diag_last_max[s] = maxLot[s];
         g_diag_last_sum[s] = sumLot[s];
         g_diag_t[s] = TimeCurrent();
         PrintFormat("【达线诊断 v1.370】%s侧网格%d笔 单笔%.2f/线%.2f 累计%.2f 未达线",
                     (s == SIDE_BUY ? "多" : "空"), npos[s], maxLot[s], trigLot, sumLot[s]);
      }
   }

   // 只有被套侧单笔达线才触发；盈利侧即便达线也只停开网格、不开锁
   if(npos[adverseSide] <= 0 || maxLot[adverseSide] < trigLot - 1e-8) return;

   int s = adverseSide;
   string sname = (s == SIDE_BUY ? "多" : "空");
   int other = (s == SIDE_BUY ? SIDE_SELL : SIDE_BUY);
   g_stop_lot[s] = true;
   g_stop_lot[other] = true;   // 首次锁定即冻结两侧网格，防盈利侧继续铺到0.09
   int stepCnt = StopLockTargetCount(trigLot);
   int target  = MathMax(stepCnt, npos[s]);
   if(target > 40) target = 40;   // v1.370【数量一致】撤销硬上限20；阶梯最多38档，让★锁笔数=网格笔数

   // 首次锁定：清掉盈利侧先达线留下的0.09锚点（41单→40单）
   CloseOppositeAnchor(other);

   // v1.370 治本：★锁手数跟随被套侧网格实际手数（不再固定0.2），金额对等、消除5倍反向敞口
   double lkLot = LockLotFollowGrid(s, target);
   Diag352(StringFormat("HIT side=%s maxLot=%.2f npos=%d stepCnt=%d target=%d pf_buy=%.2f pf_sell=%.2f",
                        sname, maxLot[s], npos[s], stepCnt, target, SideProfitMoney(SIDE_BUY), SideProfitMoney(SIDE_SELL)));
   PrintFormat("【首次锁定 v1.370】%s侧被套单笔%.2f达线 → 停开两侧网格、清盈利侧锚点、反向开%d笔×%.2f手★锁一对一",
               sname, maxLot[s], target, lkLot);

   if(lkLot > 0.0)
   {
      for(int k = 0; k < target; k++)
      {
         if(!OpenLockPosition(other, lkLot))
         {
            Diag352(StringFormat("OPENFAIL k=%d/%d ret=%d", k + 1, target, trade.ResultRetcode()));
            break;   // 失败下 tick 会走 B 分支按账户实际笔数补开
         }
      }
      LockSnap done = GetLockSnap();
      Diag352(StringFormat("DONE dir=%s total=%d target=%d",
                           (other == SIDE_BUY ? "多" : "空"), done.buyCnt + done.sellCnt, target));
      PrintFormat("【反向开★锁 v1.370】%s侧反向开%s★锁完成：账户现%d笔（目标%d笔一对一）",
                  sname, (other == SIDE_BUY ? "多" : "空"), done.buyCnt + done.sellCnt, target);
   }
}


//==================================================================
// 顺势链：从「逆势最后手数」起，沿手数阶梯往回退，铺一条递减手数的顺势单链
//   逆势侧 = 浮亏金额更深的一侧（被套侧）；顺势侧 = 另一侧。
//   手数序列 = g_lots 中所有 ≤ 起点手数的档位，降序去重（0.05→0.02→0.01）。
//   间隔 = 逆势侧当前间隔（IntervalForSide），每顺势走够 gap 铺下一笔。
//   每笔独立 TP = 开仓价 ± TrendTpPoints；价格从链内极值回撤 TrendTrailStopPoints → 全平链单。
//   链单备注带「★顺」，不占网格阶梯/手数上限，不进统一止盈线，只受自己的 TP 和回撤保护。
//==================================================================

// 取逆势侧最后一笔（按开仓时间）的手数
double AdverseLastLot(const int side)
{
   ulong  best_tk = 0;
   datetime best_tm = 0;
   double lot = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t) || IsChainTicket(t) || IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t) || IsLockTicket(t)) continue;
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      datetime tm = (datetime)PositionGetInteger(POSITION_TIME);
      if(tm >= best_tm)
      {
         best_tm = tm;
         best_tk = t;
      }
   }
   if(best_tk != 0 && PositionSelectByTicket(best_tk))
      lot = PositionGetDouble(POSITION_VOLUME);
   return NormalizeLots(lot);
}

// 生成递减手数序列：g_lots 中所有 ≤ 起点手数的不同档位，降序（含首单 InitialLots）
int BuildChainLots(const double start_lot, double &out[])
{
   ArrayResize(out, 0);
   double step = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(step <= 0.0) step = 0.01;
   double eps = step * 0.5;

   // 收集所有 ≤ start_lot 的档位（首单 InitialLots + 阶梯各档）
   double raw[];
   ArrayResize(raw, 0);
   double first = NormalizeLots(InitialLots);
   if(first > 0.0 && first <= start_lot + eps)
   {
      ArrayResize(raw, 1);
      raw[0] = first;
   }
   for(int i = 0; i < ArraySize(g_lots); i++)
   {
      double L = g_lots[i];
      if(L <= 0.0 || L > start_lot + eps) continue;
      bool dup = false;
      for(int k = 0; k < ArraySize(raw); k++)
         if(MathAbs(raw[k] - L) <= eps) { dup = true; break; }
      if(dup) continue;
      int n = ArraySize(raw);
      ArrayResize(raw, n + 1);
      raw[n] = L;
   }
   // 降序排序
   for(int i = 0; i < ArraySize(raw) - 1; i++)
      for(int j = i + 1; j < ArraySize(raw); j++)
         if(raw[j] > raw[i])
         {
            double t = raw[i]; raw[i] = raw[j]; raw[j] = t;
         }
   int nout = ArraySize(raw);
   ArrayResize(out, nout);
   for(int i = 0; i < nout; i++) out[i] = raw[i];
   return nout;
}

// 开一笔链单（带逐单 TP，备注★顺）：skip_limits=true 时跳过网格单边手数上限，只守保证金/单笔上限
bool OpenChainLot(const int side, const double lots, const int seq, const double tp)
{
   if(MaxTotalLossMoney > 0.0 && TotalFloatingAllMoney() <= -MaxTotalLossMoney) return false;   // 防爆仓闸：双向总浮亏触线时链单也停开（与 CanOpenNew 同口径）
   if(BigTrendStopBlocks()) return false;   // v1.310 大行情止损：当日停开期内链单一律拦
   if(ComboBlocksOpen(side)) return false;   // v1.267 组合止损栈封锁（日熔断/波动异常/单侧封锁）
   if(SlipPauseBlocks()) return false;   // v1.163 滑点超阈暂停
   if(NewsBlocksOpen(side)) return false;   // v1.163 重要新闻窗口
   string tag = StringFormat("★顺%s%d★", (side == SIDE_BUY ? "多" : "空"), seq);
   string cmt = OrderComment + "|" + tag;
   bool ok = false;
   double req_price = (side == SIDE_BUY) ? Ask() : Bid();
   if(side == SIDE_BUY) ok = trade.Buy(lots, _Symbol, 0.0, 0.0, tp, cmt);
   else                 ok = trade.Sell(lots, _Symbol, 0.0, 0.0, tp, cmt);
   if(ok)
   {
      RecordSlippage(side, req_price, "顺势链");
      PrintFormat("【顺势链】第%d笔 %s %.2f 手 @%.*f TP=%.*f（%s）", seq,
                  (side == SIDE_BUY ? "开多" : "开空"), lots, _Digits,
                  req_price, _Digits, tp, cmt);
   }
   else
   {
      static datetime last_fail = 0;
      if(TimeCurrent() - last_fail >= 10)
      {
         last_fail = TimeCurrent();
         PrintFormat("【顺势链】第%d笔下单失败 ret=%d %s", seq,
                     trade.ResultRetcode(), trade.ResultRetcodeDescription());
      }
   }
   return ok;
}

// 计算链单 TP（满足 broker stops level）
double ChainTpPrice(const int side, const double ref, double &tp_out)
{
   tp_out = 0.0;
   if(TrendTpPoints <= 0.0) return 0.0;
   long   stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_dist = (double)stops * _Point;
   double raw = (side == SIDE_BUY) ? (ref + TrendTpPoints * _Point)
                                   : (ref - TrendTpPoints * _Point);
   if(side == SIDE_BUY  && raw < ref + min_dist) return 0.0;
   if(side == SIDE_SELL && raw > ref - min_dist) return 0.0;
   tp_out = NormalizeDouble(raw, _Digits);
   return tp_out;
}

// 启动一条顺势链。adverse_hint=-1 表示自动取浮亏更深侧；否则传入逆势侧
// 顺势链信号：方向明确 + 分数够高 + 非横盘放行 + 非冲突急停。
// v1.153 升分封顶 6 分后，原 GuardStopAllScore=7 永远到不了 → g_halt_dir 恒 0（v1.217 已把停单线降到6，此限制解除），
// 旧启动闸（要求 HaltActive）使顺势链再也无法启动。改用实时评分方向 g_sc_dir：
//   单边分数 ≥TrendChainMinScore(6) 且方向明确即可起链，不必等 7 分双向停单。
// 仍然「只顺单边、非顺势不启动」：方向取 BigTrendScore 的实时方向，冲突急停（多空打架）不算。
bool TrendChainSignal(int &dir)
{
   dir = 0;
   int sc = BigTrendScore(dir);
   // v1.189 B：任一前置条件不满足都清零确认计时，要求"连续稳定"，不允许断续累积
   if(dir == 0 || sc < TrendChainMinScore || g_stall_rel)
   {
      g_tc_sig_dir   = 0;
      g_tc_sig_since = 0;
      if(dir == 0) return false;
      if(sc < TrendChainMinScore) return false;
      return false;                                          // g_stall_rel：横盘放行期，不算单边
   }
   // v1.187：急停生效 / 平静确认期（g_halt_until 未清）一律不新起顺势链。
   //   实测：平静确认期内实时方向几秒内翻转 5 次（涨→跌→涨…），顺势链照实时方向
   //   开出空单，而急停冻结方向是「上涨→停空」——网格拦了空单，链却开了空单，自相矛盾。
   //   这两档期间纯观望，等确认解除、退回震荡后再按新方向起链。
   //   本条件覆盖原「冲突急停方向不明不起链」（kind==2 同样处于 g_halt_until 内）。
   if(g_halt_until > TimeCurrent())
   {
      g_tc_sig_dir   = 0;
      g_tc_sig_since = 0;
      return false;
   }

   // v1.189 B：方向确认——评分≥门槛且方向必须连续稳定 TrendChainConfirmSec 秒才放行。
   //   实测假信号在几秒内翻转5次，不确认会反复起链→开一笔→回撤全平→再起链的亏损循环。
   if(TrendChainConfirmSec > 0)
   {
      datetime now = TimeCurrent();
      if(g_tc_sig_dir != dir)
      {
         g_tc_sig_dir   = dir;
         g_tc_sig_since = now;
      }
      if(g_tc_sig_since == 0) g_tc_sig_since = now;
      if(now - g_tc_sig_since < TrendChainConfirmSec) return false;
   }
   return true;
}

bool StartTrendChain(const int adverse_hint = -1)
{
   // v1.212：用户拍板彻底禁用顺势链——不稳定。存量★顺单的识别/出场/回撤保护全部保留，
   //          这里只永久关掉新起链入口（自动/手动都走这里，参数怎么设都不再起链）。
   return false;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
   {
      Print("【顺势链】算法交易未开（Ctrl+E），未启动");
      return false;
   }
   // 顺势闸：实时评分方向明确 + 分数够高 + 非横盘/冲突急停。不再要求 7 分双向停单（那样永远起不来）
   int sig_dir = 0;
   if(!TrendChainSignal(sig_dir))
   {
      Print("【顺势链】当前无明确单边信号（分数不足/横盘放行/冲突急停），非顺势，未启动");
      return false;
   }
   int nb = CountPositions(SIDE_BUY), ns = CountPositions(SIDE_SELL);
   if(nb <= 0 && ns <= 0)
   {
      Print("【顺势链】两侧都无持仓，没有可参照的逆势手数，未启动");
      return false;
   }
   int adverse = adverse_hint;
   if(adverse != SIDE_BUY && adverse != SIDE_SELL)
   {
      // 顺势模式：逆势侧固定为「单边方向的反面」，链始终顺着单边方向铺
      //   单边涨(+1) → 逆势侧=空 → 链做多
      //   单边跌(-1) → 逆势侧=多 → 链做空
      if(sig_dir > 0)      adverse = SIDE_SELL;
      else if(sig_dir < 0) adverse = SIDE_BUY;
      else
      {
         if(nb <= 0)      adverse = SIDE_SELL;
         else if(ns <= 0) adverse = SIDE_BUY;
         else             adverse = (SideProfitMoney(SIDE_BUY) <= SideProfitMoney(SIDE_SELL)) ? SIDE_BUY : SIDE_SELL;
      }
   }
   int trend = (adverse == SIDE_BUY) ? SIDE_SELL : SIDE_BUY;
   // 双保险：推算方向必须顺单边信号，否则拒绝（非顺势链不启动）
   if((sig_dir > 0 && trend != SIDE_BUY) || (sig_dir < 0 && trend != SIDE_SELL))
   {
      Print("【顺势链】推算方向与大单边方向不一致（非顺势），未启动");
      return false;
   }

   double base = AdverseLastLot(adverse);
   if(base <= 0.0) base = NormalizeLots(InitialLots);
   double seq[];
   int nseq = BuildChainLots(base, seq);
   // v1.167：笔数上限生效（此前该参数从未被使用，链会铺满整个手数序列）
   if(TrendChainMaxOrders > 0 && nseq > TrendChainMaxOrders)
      nseq = TrendChainMaxOrders;
   if(nseq <= 0)
   {
      PrintFormat("【顺势链】起点手数 %.2f 无可用阶梯档位，未启动", base);
      return false;
   }

   double gap = IntervalForSide(adverse, CountPositions(adverse));
   if(gap <= 0.0) gap = 100.0;

   double ref = (trend == SIDE_BUY) ? Ask() : Bid();
   double first_lot = seq[0];
   if(MaxOrderLotsV4 > 0.0 && first_lot > MaxOrderLotsV4) first_lot = NormalizeLots(MaxOrderLotsV4);
   if(first_lot <= 0.0 || !MarginOK(trend, first_lot))
   {
      Print("【顺势链】首笔手数不足最小手或保证金不足，未启动");
      return false;
   }
   double tp = 0.0;
   ChainTpPrice(trend, ref, tp);
   if(!OpenChainLot(trend, first_lot, 1, tp)) return false;

   ArrayResize(g_tc_lots, nseq);
   for(int i = 0; i < nseq; i++) g_tc_lots[i] = seq[i];
   g_tc_active  = true;
   g_tc_side    = trend;
   g_tc_adverse = adverse;
   g_tc_step    = 1;                 // 已开 1 笔，下一笔取 seq[1]
   g_tc_gap     = gap;
   // v1.167：触发价/极值基准与 tick 更新同口径——多单用 Bid、空单用 Ask。
   // 原来用开仓成交价 ref（多=Ask/空=Bid），与后续 bid/ask 更新混用，差一个点差：
   // 多单极值被 Ask 抬高→回撤保护提前触发；下一笔触发价也偏一个点差。改为现价对应侧。
   double init_px = (trend == SIDE_BUY) ? Bid() : Ask();
   g_tc_next_px = init_px;
   g_tc_extreme = init_px;
   g_tc_armed   = false;              // v1.189 A：新链从浮亏起步，回撤保护未武装，等整体浮盈才启用

   PrintFormat("【顺势链】启动：%s方向（逆势%s最后一单 %.2f 手），手数序列 %s，间隔 %.0f 点，逐单TP %d 点，回撤保护 %d 点",
               (trend == SIDE_BUY ? "多" : "空"), (adverse == SIDE_BUY ? "多" : "空"), base,
               (nseq > 0 ? StringFormat("%.2f→%.2f→%.2f", seq[0], seq[MathMin(1, nseq - 1)], seq[nseq - 1]) : "—"),
               gap, TrendTpPoints, TrendTrailStopPoints);
   return true;
}

// 全平链单（回撤保护 / 手动撤链）
void CloseChainAll(const string reason)
{
   int    closed = 0;
   double profit = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t) || !IsChainTicket(t)) continue;
      profit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(trade.PositionClose(t)) closed++;
   }
   g_tc_active = false;
   g_tc_step   = 0;
   g_tc_armed  = false;               // v1.189 A：链清空后回撤保护重新待武装
   if(closed > 0)
      PrintFormat("【顺势链·%s】平掉 %d 笔链单，盈亏 %.2f", reason, closed, profit);
}

// 每 tick 维护链：回撤保护 + 按间隔铺下一笔 + 自动模式启动
void ManageTrendChain()
{
   // 自动模式：实时评分认出单边方向 → 起链；同一方向只起一次，反转或归零才重置
   if(g_tc_auto_on)
   {
      int sig_dir = 0;
      if(!TrendChainSignal(sig_dir)) g_tc_auto_dir = 0;
      else if(g_tc_auto_dir != sig_dir)
      {
         if(!g_tc_active && ChainCountAll() == 0)
         {
            int trend = (sig_dir > 0) ? SIDE_BUY : SIDE_SELL;
            int adv   = (trend == SIDE_BUY) ? SIDE_SELL : SIDE_BUY;
            if(StartTrendChain(adv)) g_tc_auto_dir = sig_dir;
         }
         else g_tc_auto_dir = sig_dir;   // 已有链在场也记账，避免方向反复时重复起链
      }
   }

   if(!g_tc_active) return;
   if(ChainCountAll() <= 0)
   {
      g_tc_active = false;
      g_tc_step   = 0;
      return;
   }

   // v1.187：急停生效 / 平静确认期暂停铺新链单（已挂的链单照常跑各自 TP / 回撤保护）。
   //   否则链在翻转的实时方向下继续铺单，与急停冻结方向相反。
   //   注意：不能在此清 g_tc_active，否则确认解除后链的剩余手数序列会丢失；
   //   只跳过铺单，等 g_halt_until 清零后自动恢复。
   if(g_halt_until > TimeCurrent()) return;

   double bid = Bid(), ask = Ask();
   if(bid <= 0.0 || ask <= 0.0) return;

   // v1.189 A：链整体浮盈（只统计★顺单，含库存费）
   double chain_pl = ChainProfitMoney();

   // v1.189 A：单链浮亏硬上限——方向判错时的最后兜底，防止无限扛单
   if(ChainMaxLossMoney > 0.0 && chain_pl <= -ChainMaxLossMoney)
   {
      PrintFormat("【顺势链】单链亏损上限触发：整体浮亏 %.2f（线 %.2f），全平链单",
                  chain_pl, ChainMaxLossMoney);
      CloseChainAll("亏损上限");
      return;
   }

   // 更新链内极值 + 回撤保护武装：
   //   v1.189 A：链整体浮盈过才武装；浮亏时冻结极值、不触发回撤保护。
   //   原逻辑不看盈亏，价格反弹200点就把亏着的链全平——正是三笔连亏的根因。
   if(!TrailArmOnlyInProfit || chain_pl > 0.0)
   {
      g_tc_armed = true;
      if(g_tc_side == SIDE_BUY) g_tc_extreme = MathMax(g_tc_extreme, bid);
      else                      g_tc_extreme = (g_tc_extreme <= 0.0 ? ask : MathMin(g_tc_extreme, ask));
   }

   // 回撤保护：只在已武装（链曾整体浮盈）且当前仍浮盈时，从极值回撤够点数 → 全平锁利
   if(TrendTrailStopPoints > 0.0 && g_tc_armed && chain_pl > 0.0)
   {
      double back = (g_tc_side == SIDE_BUY) ? (g_tc_extreme - bid) : (ask - g_tc_extreme);
      if(back / _Point >= (double)TrendTrailStopPoints)
      {
         PrintFormat("【顺势链】回撤保护触发：极值 %.*f 回撤 %.0f 点（线 %d 点），整体浮盈 %.2f",
                     _Digits, g_tc_extreme, back / _Point, TrendTrailStopPoints, chain_pl);
         CloseChainAll("回撤保护");
         return;
      }
   }

   // 手数序列铺完 → 链条结束（剩余单靠各自 TP 离场）
   if(g_tc_step >= ArraySize(g_tc_lots))
   {
      g_tc_active = false;
      Print("【顺势链】手数序列已铺完，链条结束（剩余单靠逐单TP/回撤保护离场）");
      return;
   }

   // 间隔触发：顺势方向走够 g_tc_gap → 铺下一笔
   double moved = (g_tc_side == SIDE_BUY) ? (bid - g_tc_next_px) : (g_tc_next_px - ask);
   if(moved / _Point < g_tc_gap) return;

   double lot = g_tc_lots[g_tc_step];
   if(MaxOrderLotsV4 > 0.0 && lot > MaxOrderLotsV4) lot = NormalizeLots(MaxOrderLotsV4);
   if(lot <= 0.0 || !MarginOK(g_tc_side, lot))
   {
      g_tc_active = false;
      Print("【顺势链】下一笔手数不足或保证金不足，链条提前结束");
      return;
   }
   double ref2 = (g_tc_side == SIDE_BUY) ? ask : bid;
   double tp2 = 0.0;
   ChainTpPrice(g_tc_side, ref2, tp2);
   if(!OpenChainLot(g_tc_side, lot, g_tc_step + 1, tp2)) return;
   g_tc_step++;
   // v1.168：触发基准与 moved 计算同口径——多单用 Bid、空单用 Ask。
   // ref2 是开仓成交参考价（多 Ask/空 Bid），直接当 next_px 会让第二笔起每笔间隔多算一个点差。
   g_tc_next_px = (g_tc_side == SIDE_BUY) ? bid : ask;
}


bool CloseSide(const int side, const string reason)
{
   int    closed = 0;
   double profit = 0.0;
   double lots   = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;                       // 深水单独立出场，网格平仓/手动平仓不带走它
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      profit += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      lots   += PositionGetDouble(POSITION_VOLUME);
      if(trade.PositionClose(t)) closed++;
   }
   if(closed > 0)
   {
      PrintFormat("【平仓·%s】%s %d 笔 %.2f 手，盈亏 %.2f",
                  reason, (side == SIDE_BUY ? "多单" : "空单"), closed, lots, profit);
      g_reopen_after[side] = TimeCurrent() + ReopenDelaySeconds;
   }
   return closed > 0;
}

//==================================================================
// 大单边预测器：10 个判据，H4 定背景 / H1 定结构 / M15 抢时间
//   1 H1 ADX≥30 且 DI± 拉开 ≥6        —— 趋势强度
//   2 H1 收盘偏离 EMA55 ≥2.5×ATR      —— 加速段
//   3 M15 最近 3 根累计推进 ≥1.5×ATR  —— 真推进（15 分钟内就能认出来）
//   4 M15 ADX≥25 且 EMA21/55 同向     —— 中周期确认
//   5 H4 收盘在 EMA50 一侧且 EMA50 有斜率 —— 大周期背景
//   6 M15 连续 ≥4 根同向收盘            —— 没有回调的单边
//   7 ATR(5) ≥1.5×ATR(20)             —— 波动扩张（启动特征）
//   8 收盘突破前 20 根 H1 极值          —— 区间/箱体被吃穿
//   9 H1 EMA21/55/200 完美排列         —— 趋势结构
//  10 实时拉伸：现价偏离 M15 EMA21 ≥2×ATR（不等收盘，最灵敏）
//  11 持续低回撤推进：8 根 H1 净推进 ≥1.5/2.5/3.5×ATR 且逆行 ≤0.7/0.9/1.1×ATR，计 1~3 分
//   分数 = 四大类加权合成（每类内部先合并再乘权重，同类判据同时亮灯不重复放大）：
//     大周期 H4/H1（30 分）：ADX强 + 偏离EMA + H4背景 + 均线排列（4 项均分）
//     中周期 M15（30 分）：M15确认 + M15连收（2 项均分）
//     价格推进与突破（25 分）：M15推进 + 破区间 + 实时拉伸 + 实时直冲（4 项均分）
//     波动率与持续性（15 分）：波动扩张 + 持续推进（持续推进幅度 0~3，类内最大合成 4）
//   合成 100 分制带符号总分，再 ÷10 折算回 0~10 分制输出（下游阈值 4/5/6 与面板不变）
//   方向 = 100 分制总分的符号；多空对冲时总分自然变小，冲突急停逻辑照旧接管
//==================================================================
int Sign(const double v) { return (v > 0.0 ? 1 : (v < 0.0 ? -1 : 0)); }

string FeatText()
{
   string names[13] = {"ADX强", "偏离EMA", "M15推进", "M15确认", "H4背景",
                       "M15连收", "波动扩张", "破区间", "均线排列", "实时拉伸", "持续推进", "实时直冲", "M5前兆"};
   string s = "";
   int shown = 0;
   for(int i = 0; i < 13; i++)
   {
      if(g_feat[i] == 0) continue;
      // 面板最多列 4 个：列全 10 个会把面板撑到半屏宽
      if(shown >= 4) { s += " 等"; break; }
      s += (s == "" ? "" : " + ") + names[i];
      shown++;
   }
   return (s == "" ? "无判据" : s);
}

//------------------------------------------------------------------
//------------------------------------------------------------------
// 峰值回撤转向：专治判据12的方向锁死。
// 判据12用「3根M15前开盘价」当基准，急涨后基准停在低位，价格从高点回落十几美元
// 仍显示 +3×ATR「上涨」，多单被当顺势一路加、手数越加越大。这里改看近期高低点：
// 谁离现在更近就以谁为峰；现价从最近的峰回撤够 ReversalAtrMultV2 倍 M15ATR → 翻方向。
//------------------------------------------------------------------
// 横盘衰竭：近 N 根 M15 的高低振幅收窄到阈值内 → 单边已停，方向状态该清掉
// 专治「跌完横住了还一直显示急跌/转跌」——三行状态统一以此为准
//------------------------------------------------------------------
//------------------------------------------------------------------
// 横盘终判：振幅收窄只是「横盘」；横盘 ≠ 趋势结束。
// 近 12 根 M15 净位移 ≥StallTrendMinAtr 说明刚走完一段趋势，
// 此时必须同时满足「趋势三关」才给放行（g_stall_rel）：
//   ① 急冲已停止：秒级不再与趋势同向冲击；
//   ② M15 短周期趋势不再持续强化：EMA21 斜率不再加速、最近收盘K线不再顺向推进；
//   ③ 价格没有继续突破原趋势极值：已从近 StallExtBars 根的极值缩回 ≥0.1×ATR。
// 三关全过（或根本无明显趋势）→ 横盘放行；任何一关未过 → 只算「横盘整理」，拦截全保留。
// 这正是「上涨 $30 后停 2 分钟」的中继整理场景：振幅小但极值没退、斜率没衰 → 不放行。
//------------------------------------------------------------------
void StallFinalize(const double span, const double atr)
{
   g_stalled   = (span < StallRangeAtrV2);
   g_stall_rel = false;
   if(!g_stalled) return;
   g_stall_rel = true;                                  // 默认可放行
   if(!StallNeedTrendOk) return;
   if(atr <= 0.0) return;
   double disp = iClose(_Symbol, PERIOD_M15, 1) - iClose(_Symbol, PERIOD_M15, 13);
   if(MathAbs(disp) < StallTrendMinAtr * atr) return;   // 近段无明显趋势：横盘即可放行
   int d = (disp > 0 ? 1 : -1);
   // 关① 急冲已停止
   if(g_burst_dir == d && MathAbs(g_burst) >= FastBurstAtrMult * 0.6)
   { g_stall_rel = false; return; }
   // 关② M15 短周期趋势不再持续强化
   double s1 = BufValue(g_h_ema21_m15, 0, 1) - BufValue(g_h_ema21_m15, 0, 1 + StallEmaBars);
   double s0 = BufValue(g_h_ema21_m15, 0, 1 + StallEmaBars) - BufValue(g_h_ema21_m15, 0, 1 + 2 * StallEmaBars);
   double body = iClose(_Symbol, PERIOD_M15, 1) - iOpen(_Symbol, PERIOD_M15, 1);
   if((d > 0 ? s1 : -s1) > (d > 0 ? s0 : -s0) * 1.05 || (d > 0 ? body : -body) >= 0.4 * atr)
   { g_stall_rel = false; return; }
   // 关③ 未突破原趋势极值
   int nb = MathMax(8, StallExtBars);
   if(d > 0)
   {
      int ih = iHighest(_Symbol, PERIOD_M15, MODE_HIGH, nb, 1);
      if(ih >= 0 && Bid() >= iHigh(_Symbol, PERIOD_M15, ih) - 0.1 * atr) { g_stall_rel = false; return; }
   }
   else
   {
      int il = iLowest(_Symbol, PERIOD_M15, MODE_LOW, nb, 1);
      if(il >= 0 && Bid() <= iLow(_Symbol, PERIOD_M15, il) + 0.1 * atr) { g_stall_rel = false; return; }
   }
}

void ComputeStall()
{
   g_stalled = false;
   if(!EnableStallClear) return;
   double atr = BufValue(g_h_atr_m15, 0, 0);
   if(atr <= 0.0) return;

   // 急冲强制唤醒：即便近窗口还判平静，只要 10 秒净推进已越过拦加仓线，
   // 就说明新单边刚起头——立刻不算横盘，让秒级/转向/方向三层拦截马上恢复（保证「拦截快」）。
   // 用上一次算好的 g_burst（SampleFastBurst 每 tick 更新），这里只读、不改。
   if(EnableFastBurst && g_burst_dir != 0 && MathAbs(g_burst) >= FastBurstAtrMult)
      return;   // g_stalled 保持 false → 拦截不松绑

   // 秒级平静判定：用 tick 采样缓冲算最近 StallSeconds 秒的高低振幅。
   // 缓冲按 2 秒采样，队头最新、越往后越旧；样本不足（刚挂载/未采够）时回退 M15 方式。
   datetime now = TimeCurrent();
   datetime target = now - (datetime)MathMax(30, StallSeconds);
   double   hi = -DBL_MAX, lo = DBL_MAX;
   int      cnt = 0;
   for(int i = 0; i < g_fb_count; i++)
   {
      if(g_fb_ts[i] < target) break;
      if(g_fb_ts[i] <= 0) continue;
      hi = MathMax(hi, g_fb_px[i]);
      lo = MathMin(lo, g_fb_px[i]);
      cnt++;
   }
   if(cnt >= 3 && hi > lo)
   {
      double span = (hi - lo) / atr;
      StallFinalize(span, atr);
      return;
   }

   // 回退：缓冲样本不够时用 M15 高低振幅（避免刚挂载就误放行）
   int nb = MathMax(3, StallLookBars);
   int ih = iHighest(_Symbol, PERIOD_M15, MODE_HIGH, nb, 1);
   int il = iLowest (_Symbol, PERIOD_M15, MODE_LOW,  nb, 1);
   if(ih < 0 || il < 0) return;
   double span = (iHigh(_Symbol, PERIOD_M15, ih) - iLow(_Symbol, PERIOD_M15, il)) / atr;
   StallFinalize(span, atr);
}

// 回调解锁确认（v1.162 bug②修复）：瞬时 g_rev_dir 在阈值边缘会反复 0↔±1 抖动，
// 直接拿它解锁逆势禁令会让空侧反复开关、漏单。这里要求方向连续同向够 CtBanRevConfirmSec 秒
// 才写入 g_rev_conf_dir 供 CtBanActive 用；方向一变计时重置。CtBanRevConfirmSec=0 时退化为即时（旧行为）。
// 必须在每次 ComputeReversal 后调用（含提前 return 路径），保证转向消失时确认立即作废。
void SyncRevConfirm()
{
   datetime now = TimeCurrent();
   if(g_rev_dir == 0)
   {
      g_rev_conf_dir = 0;          // 转向消失：确认立即作废，禁令恢复
      g_rev_conf_raw = 0;
      g_rev_conf_since = 0;
      return;
   }
   if(g_rev_dir != g_rev_conf_raw)
   {
      g_rev_conf_raw = g_rev_dir;  // 方向变了：重新起算
      g_rev_conf_since = now;
      if(CtBanRevConfirmSec <= 0) g_rev_conf_dir = g_rev_dir;   // 参数=0：即时生效
      else g_rev_conf_dir = 0;
      return;
   }
   if(g_rev_conf_since > 0 &&
      (CtBanRevConfirmSec <= 0 || now - g_rev_conf_since >= CtBanRevConfirmSec))
      g_rev_conf_dir = g_rev_dir;  // 同向持续够秒数：确认生效
}

//------------------------------------------------------------------
void ComputeReversal()
{
   g_rev_dir = 0; g_rev_dn = 0.0; g_rev_up = 0.0;
   if(!EnableReversal) { SyncRevConfirm(); return; }
   if(g_stalled) { SyncRevConfirm(); return; }   // 横盘衰竭：转向保持 0
   double atr = BufValue(g_h_atr_m15, 0, 0);
   double px  = Bid();
   if(atr <= 0.0 || px <= 0.0) { SyncRevConfirm(); return; }

   int nb = MathMax(3, ReversalLookBarsV2);
   int ih = iHighest(_Symbol, PERIOD_M15, MODE_HIGH, nb, 1);
   int il = iLowest (_Symbol, PERIOD_M15, MODE_LOW,  nb, 1);
   if(ih < 0 || il < 0) { SyncRevConfirm(); return; }
   double hh = iHigh(_Symbol, PERIOD_M15, ih);
   double ll = iLow (_Symbol, PERIOD_M15, il);
   if(hh <= 0.0 || ll <= 0.0) { SyncRevConfirm(); return; }
   if(px > hh) hh = px;
   if(px < ll) ll = px;

   double dn = (hh - px) / atr;   // 从近期高点回撤 → 转跌力度
   double up = (px - ll) / atr;   // 从近期低点反弹 → 转涨力度
   g_rev_dn = dn; g_rev_up = up;

   double rvth = ReversalAtrMultV2 * (EnableTrendExhaust && g_ex_state >= 3 ? ExRevRelaxMult : 1.0);   // 衰竭≥4：反转确认门槛放宽
   // 高点更近（或回撤远大于反弹）→ 刚从顶部下来 → 转跌
   if(dn >= rvth && (ih <= il || dn > up * 1.5)) g_rev_dir = -1;
   // 低点更近（或反弹远大于回撤）→ 刚从底部上来 → 转涨
   else if(up >= rvth && (il < ih || up > dn * 1.5)) g_rev_dir = 1;

   SyncRevConfirm();
}

// 12 判据计算核心：sh1/sh15/sh4 为各周期「最后一根已收盘」的 shift
// price = 判定「实时拉伸」用的价格（实盘用 Bid，自检用该根收盘价）
// 返回 分数 0~10，dir 输出方向；数据不全时返回 0，绝不用 0 值硬算
//------------------------------------------------------------------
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
   if(atr <= 0.0 || c1 <= 0.0) return 0;          // ATR 未就绪：直接不给分

   // 判据1：H1 ADX + DI 间距
   double adx = BufValue(g_h_adx_h1, 0, sh1);
   double dip = BufValue(g_h_adx_h1, 1, sh1);
   double dim = BufValue(g_h_adx_h1, 2, sh1);
   g_diag[0] = adx;
   g_diag[1] = atr;
   if(adx >= AdxStrongLevel && MathAbs(dip - dim) >= DiSeparationMin)
      g_feat[0] = (dip > dim ? 1 : -1);

   // 判据2：H1 收盘偏离 EMA55
   if(ema55 > 0.0)
   {
      g_diag[2] = MathAbs(c1 - ema55) / atr;
      if(g_diag[2] >= DeviationAtrMult)
         g_feat[1] = (c1 > ema55 ? 1 : -1);
   }

   // 判据3：M15 最近 N 根累计推进
   double atrm15 = BufValue(g_h_atr_m15, 0, sh15);
   // 用现价（含进行中 K 线）代替收盘价：收盘判据在急速反转时要落后 15 分钟
   double m1     = (price > 0.0 ? price : iClose(_Symbol, PERIOD_M15, sh15));
   double mn     = iClose(_Symbol, PERIOD_M15, sh15 + ImpulseBars);
   g_diag[8] = atrm15;
   if(atrm15 > 0.0 && m1 > 0.0 && mn > 0.0)
   {
      g_diag[3] = MathAbs(m1 - mn) / atrm15;
      if(g_diag[3] >= ImpulseAtrMult)
         g_feat[2] = (m1 > mn ? 1 : -1);
   }

   // 判据4：M15 ADX + EMA21/55
   double adxm = BufValue(g_h_adx_m15, 0, sh15);
   double e21m = BufValue(g_h_ema21_m, 0, sh15);
   double e55m = BufValue(g_h_ema55_m, 0, sh15);
   g_diag[4] = adxm;
   if(adxm >= AdxStrongM15 && e21m > 0.0 && e55m > 0.0 && MathAbs(e21m - e55m) > _Point * 5.0)
      g_feat[3] = (e21m > e55m ? 1 : -1);

   // 判据5：H4 背景（EMA50 一侧 + 斜率）
   double eh4   = BufValue(g_h_ema50_h4, 0, sh4);
   double eh4_6 = BufValue(g_h_ema50_h4, 0, sh4 + 6);
   double atrh4 = BufValue(g_h_atr_h4, 0, sh4);
   double ch4   = iClose(_Symbol, PERIOD_H4, sh4);
   if(eh4 > 0.0 && eh4_6 > 0.0 && atrh4 > 0.0 && ch4 > 0.0)
   {
      double slope = (eh4 - eh4_6) / atrh4;
      g_diag[5] = slope;
      int sd = (slope > 0.0 ? 1 : (slope < 0.0 ? -1 : 0));
      if(MathAbs(slope) >= H4SlopeAtrMult && sd != 0 && Sign(ch4 - eh4) == sd)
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

   // 急停 B 的实体约束：必须是「有实体」的连收，而不是 4 根各 2 点的小碎步。
   // 黄金震荡市里小实体连收极常见，不加约束会让急停变成常态误报。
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

   if(run >= ConsecutiveCloses && run_dir != 0)
      g_feat[5] = run_dir;

   // 判据7：波动扩张（方向借用推进/ADX）
   double af = BufValue(g_h_atr_fast, 0, sh1);
   double as = BufValue(g_h_atr_slow, 0, sh1);
   if(as > 0.0 && af > 0.0)
   {
      g_diag[6] = af / as;
      if(g_diag[6] >= AtrExpandMult)
      {
         int d0 = (g_feat[2] != 0 ? g_feat[2] : (g_feat[0] != 0 ? g_feat[0] : 0));
         if(d0 != 0) g_feat[6] = d0;
      }
   }

   // 判据8：突破最近 N 根 H1 极值（不含已收盘那根）
   int ih = iHighest(_Symbol, PERIOD_H1, MODE_HIGH, DonchianBars, sh1 + 1);
   int il = iLowest(_Symbol, PERIOD_H1, MODE_LOW,  DonchianBars, sh1 + 1);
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

   // 判据10：实时拉伸（不等收盘，最灵敏）
   if(atrm15 > 0.0 && e21m > 0.0 && price > 0.0)
   {
      double stretch = (price - e21m) / atrm15;
      g_diag[9] = stretch;
      if(MathAbs(stretch) >= 2.0)
         g_feat[9] = (stretch > 0.0 ? 1 : -1);
   }

   // 判据11：持续低回撤推进 —— 专抓「阴涨/阴跌」磨出来的单边。
   // 急停快线要求猛推进/连收，磨行情两者都不触发；其余判据多为事件型，
   // 对一路不回头的慢涨全程只给 1~2 分。历史上（1959 根）该判据 ≥2 档时
   // 8 小时后逆势幅度明显变小（顺/逆比 1.55~1.62，逆势≥1ATR 降到 34%~48%）。
   // 算法：回看 GrindBars 根 H1，净推进每满 GrindDispStep×ATR 计 1 分（上限 3），
   // 前提是途中最大逆行足够小（≤0.7/0.9/1.1×ATR 随分数放宽）——回撤大=还在震荡，不给分。
   {
      double c0g = iClose(_Symbol, PERIOD_H1, sh1 + GrindBars);
      double hhg = -1.0, llg = 0.0;
      bool   okg = (c0g > 0.0);
      for(int i = sh1; okg && i < sh1 + GrindBars; i++)
      {
         double h = iHigh(_Symbol, PERIOD_H1, i);
         double l = iLow(_Symbol, PERIOD_H1, i);
         if(h <= 0.0 || l <= 0.0) { okg = false; break; }
         if(hhg < 0.0 || h > hhg) hhg = h;
         if(llg <= 0.0 || l < llg) llg = l;
      }
      if(okg)
      {
         double netg  = c1 - c0g;
         double dispg = MathAbs(netg) / atr;
         double maeg  = (netg > 0.0 ? (c0g - llg) : (hhg - c0g)) / atr;
         g_diag[10] = dispg;
         g_diag[11] = maeg;
         int gv = 0;
         for(int k = 3; k >= 1; k--)
         {
            double dmin = GrindDispStep + (k - 1) * 1.0;
            double mmax = 0.7 + (k - 1) * 0.2;
            if(dispg >= dmin && maeg <= mmax) { gv = k; break; }
         }
         if(gv > 0) g_feat[10] = (netg > 0.0 ? gv : -gv);
      }
   }

   // 实时直冲（急停 C 的燃料）：现价（含正在走的那根 K 线）相对 2 根 M15 前的开盘价。
   // 所有收盘判据都要等 K 线收完，急速反转时落后 15~30 分钟；这条不等收盘，几秒就有读数。
   if(atrm15 > 0.0 && price > 0.0)
   {
      double o2 = iOpen(_Symbol, PERIOD_M15, sh15 + 2);
      if(o2 > 0.0) g_diag[12] = (price - o2) / atrm15;
      // 判据12「实时直冲」：急速反转时老判据还在指老方向，这一票让分数几分钟内翻转。
      // v1.241：门槛统一走 FastNowAtrMultV2，与急停 C / 方向直判用同一参数，避免改参数后口径不一致。
      if(MathAbs(g_diag[12]) >= FastNowAtrMultV2)
         g_feat[11] = (g_diag[12] > 0.0 ? 1 : -1);
   }

   // v1.314 第三刀：M5 前兆判据（判据13）——现价偏离「已收盘」M5 EMA21 达 M5FrontAtrMultV1×M5 ATR 即预警。
   //   M5 是本系统最快的收盘周期；用现价 price（含进行中 K）对已收盘 M5 EMA21 的偏离，比 H4/H1/M15
   //   收盘判据早一个周期级别，在单边刚启动、大周期还没转向时抢先给出方向票，归入「价格推进」类。
   //   注：自检回放传历史收盘价时，M5 均线取实时值，历史统计仅供参考（与既有实时判据 f9/f11 同口径）。
   if(EnableM5FrontV1)
   {
      double atrm5 = BufValue(g_h_atr_m5, 0, 1);     // 已收盘 M5 ATR14
      double e21m5 = BufValue(g_h_ema21_m5, 0, 1);   // 已收盘 M5 EMA21
      if(atrm5 > 0.0 && e21m5 > 0.0 && price > 0.0)
      {
         g_diag[13] = (price - e21m5) / atrm5;
         if(MathAbs(g_diag[13]) >= M5FrontAtrMultV1)
            g_feat[12] = (g_diag[13] > 0.0 ? 1 : -1);
      }
   }

   // ---- 四大类加权评分：同类判据（如 H1 ADX / H1 偏离 / EMA排列 / 连收）同属一类，
   // 同时亮灯只把该类推向其权重上限，不会像旧「12 票简单求和」那样被重复计分放大。
   // v1.314 第二刀权重重配：收盘类 30/30/15 → 25/25/10，实时推进 25 → 40（含新增 M5 前兆 f12），总和仍 100。
   g_cat[0] = (g_feat[0] + g_feat[1] + g_feat[4] + g_feat[8]) * (25.0 / 4.0);               // 大周期 H4/H1，最多 ±25
   g_cat[1] = (g_feat[3] + g_feat[5]) * (25.0 / 2.0);                                       // 中周期 M15，最多 ±25
   g_cat[2] = (g_feat[2] + g_feat[7] + g_feat[9] + g_feat[11] + g_feat[12]) * (40.0 / 5.0);   // 价格推进与突破(含M5前兆)，最多 ±40
   g_cat[3] = (g_feat[6] + g_feat[10]) * (10.0 / 4.0);                                      // 波动率+持续性（f10 幅度0~3），最多 ±10
   double tot = g_cat[0] + g_cat[1] + g_cat[2] + g_cat[3];
   g_score100 = tot;
   dir = (tot > 0.0 ? 1 : (tot < 0.0 ? -1 : 0));
   int score = (int)MathRound(MathAbs(tot) / 10.0);    // 折算回 0~10 分制，下游阈值(4/5/6)与面板口径不变
   if(score > 10) score = 10;

   // 方向直判：实时推进与净分方向相反且 ≥FastNowAtrMultV2×ATR → 急速反转正在进行，
   // 方向立刻以实时推进为准。老判据（ADX/排列/8小时推进）衰减太慢，压着方向会
   // 让 EA 在急跌里继续按"上涨"加多单——实测 23:19 一波砸下来还在按"上涨"加仓。
   if(g_feat[11] != 0 && MathAbs(g_diag[12]) >= FastNowAtrMultV2)
   {
      dir   = (g_diag[12] > 0.0 ? 1 : -1);
      score = MathMax(score, 2);
   }
   return score;
}

//==================================================================
// v1.261 短周期方向翻转：H4/H1 大周期背景把净分方向锁死在 +1（涨），
//   但 M15 已持续同向净跌（如 12-10 慢跌 3841→3826）时，净分方向翻不动，
//   导致多单被当"顺势"一路加到满仓、空单（真顺势）反被慢趋势闸拦。
//   本判据用已收盘 M15 的累计净推进 + 路径效率 + 最近一根反向实体保护，
//   直接裁决一个短周期方向，持续确认够秒数后翻转权威 dir。
//   自包含读 K 线，不依赖 g_slow_dir 的 30 秒刷新时序。
//   只用已收盘 K（shift 从 1 起），避免进行中 K 线抖动造成方向来回翻。
// 返回：+1 翻涨 / -1 翻跌 / 0 不翻（含参数关、数据不足、震荡、未确认）。
//==================================================================
int ShortSwingFlipDir()
{
   if(!EnableShortFlipV1) return 0;
   int nb = MathMax(3, ShortFlipBarsV1);
   if(Bars(_Symbol, PERIOD_M15) < nb + 5) return 0;

   double atr = BufValue(g_h_atr_m15, 0, 1);   // 已收盘 M15 的 ATR
   if(atr <= 0.0) return 0;

   double cEnd = iClose(_Symbol, PERIOD_M15, 1);        // 最近一根已收盘
   double cBeg = iClose(_Symbol, PERIOD_M15, 1 + nb);   // nb 根前
   if(cEnd <= 0.0 || cBeg <= 0.0) return 0;

   double net = cEnd - cBeg;
   double absnet = MathAbs(net);
   if(absnet / atr < ShortFlipDispAtrV1) return 0;      // 净推进不够 → 不翻

   // 路径效率：净位移 / 总路程，过滤来回震荡（效率太低=震荡，别翻）
   double path = 0.0;
   double prev = cEnd;
   for(int i = 1; i <= nb; i++)
   {
      double ci = iClose(_Symbol, PERIOD_M15, i);
      if(ci <= 0.0) return 0;
      path += MathAbs(prev - ci);
      prev = ci;
   }
   if(path <= 0.0 || absnet / path < ShortFlipEffMinV1) return 0;

   int raw = (net > 0.0 ? 1 : -1);

   // 最近一根反向实体保护：刚出现大反向 K（可能转势）→ 不急着翻
   if(ShortFlipRevAtrV1 > 0.0)
   {
      double cPrev = iClose(_Symbol, PERIOD_M15, 2);
      if(cPrev > 0.0)
      {
         bool rev = (raw > 0 && cEnd < cPrev) || (raw < 0 && cEnd > cPrev);
         if(rev && MathAbs(cEnd - cPrev) / atr >= ShortFlipRevAtrV1) raw = 0;
      }
   }
   if(raw == 0) { g_sf_raw = 0; g_sf_since = 0; g_sf_dir = 0; return 0; }

   // 确认秒数：新方向要持续够秒数才算数（防价格在阈值边缘反复横跳）
   datetime now = TimeCurrent();
   if(raw != g_sf_raw) { g_sf_raw = raw; g_sf_since = now; }
   if(ShortFlipConfirmSecV1 > 0 && now - g_sf_since < ShortFlipConfirmSecV1)
      return (g_sf_dir != 0 ? g_sf_dir : 0);   // 未确认：沿用旧确认方向，不立即翻

   g_sf_dir = raw;
   return g_sf_dir;
}

int BigTrendScore(int &dir)
{
   // 每秒缓存一次：一个 tick 内会被守卫、停单、面板、CSV 多处调用。
   // 缓存必须是全局的——自检回放结束后要能一句话作废，否则会拿历史特征去判实时行情。
   datetime now = TimeCurrent();
   if(g_sc_t == now)
   {
      dir = g_sc_dir;
      return g_sc_val;
   }

   int sc = 0;
   dir = 0;
   if(Bars(_Symbol, PERIOD_H1) > 260 && Bars(_Symbol, PERIOD_M15) > 60 && Bars(_Symbol, PERIOD_H4) > 60)
      sc = ComputeFeatures(1, 1, 1, Bid(), dir);
   // v1.316 稳健方向：记下收盘判据算出的方向，作为现价瞬时判据是否能翻方向的基准。
   //   收盘判据=多周期已收盘K线的结论，比现价瞬时回撤稳定；上涨途中的正常回调不该把它翻成下跌。
   int closeDir = dir;

   // 峰值回撤转向覆盖：现价刚从近期高点掉下来 → 方向立刻以它为准。
   // 自检直接调 ComputeFeatures，不走这里，所以历史统计不受实时 g_rev_dir 污染。
   if(g_rev_dir != 0)
   {
      // v1.316 稳健方向：现价回撤转向若与收盘判据方向相反，属"上涨途中回调/下跌途中反弹"，
      //   不能仅凭瞬时回撤就翻方向（这正是截图里上涨被判下跌的元凶）；只有收盘判据也没定方向、
      //   或回撤力度达到 StableDirRevConfirmAtrV1 的真正强反转才允许翻。
      bool revAllowed = true;
      if(EnableStableDirV1 && closeDir != 0 && g_rev_dir != closeDir)
      {
         double revMag = (g_rev_dir > 0 ? g_rev_up : g_rev_dn);
         if(revMag < StableDirRevConfirmAtrV1) revAllowed = false;
      }
      if(revAllowed)
      {
         dir = g_rev_dir;
         sc  = MathMax(sc, 2);
      }
   }

   // 横盘衰竭：单边已停，方向归 0（分数保留供面板显示「未触发」），避免三行一直挂跌/涨
   if(g_stall_rel) dir = 0;   // 只有通过趋势三关的横盘才清方向

   //    v1.261 短周期方向翻转：H4背景把净分锁死在涨、但 M15 已持续同向净推进时，
   //   让权威方向跟随短周期（慢跌→翻跌→多单变逆势被拦）。分数打底放到 g_sc_raw 存档之后，
   //   避免污染急停闸用的原始分 g_sc_raw（翻转只是方向证据，不该虚增急停原始分）。
   //   放在回撤转向/横盘清0之后（它们优先），实时直冲之前（直冲更快更强，可覆盖本翻转）。
   //   g_stall_rel 横盘时不翻（避免震荡误拦）。
   bool sf_fired = false;   // v1.261 本秒是否发生短周期翻转（用于分数打底，且不污染急停原始分）
   if(EnableShortFlipV1 && !g_stall_rel)
   {
      int sf = ShortSwingFlipDir();
      if(sf != 0 && sf != dir)
      {
         dir = sf;
         sf_fired = true;
      }
   }

   // v1.220 A：实时直冲方向优先。急涨/急跌时 g_rev_dir（回撤转向）会被途中的小回撤
   // 翻成反方向（如 12-09 涨$30，途中回撤让它判"跌"），g_stall_rel 也可能误清方向；
   // 而 g_diag[12]（现价相对 2 根 M15 前开盘）几秒就有读数、不会被小回撤翻盘。
   // 强直冲（≥FastNowAtrMultV2×ATR）时强制用它定方向并给分数打底，让升分闸和逆势拦截
   // 都认这个方向。只改 BigTrendScore 的返回值，不动 g_rev_dir 本身（转向拦截照常独立工作）。
   if(MathAbs(g_diag[12]) >= FastNowAtrMultV2)
   {
      // v1.316 稳健方向：实时直冲若与收盘判据方向相反（上涨途中的几根阴线回撤），
      //   不再无条件翻方向、也不给方向打底分；只有收盘判据未明、或直冲力度达到真正强反转门槛
      //   StableDirRevConfirmAtrV1 才允许翻。真单边启动时收盘判据会同向，届时正常翻转不受影响。
      int  nowDir  = (g_diag[12] > 0.0 ? 1 : -1);
      bool nowAllowed = true;
      if(EnableStableDirV1 && closeDir != 0 && nowDir != closeDir &&
         MathAbs(g_diag[12]) < StableDirRevConfirmAtrV1)
         nowAllowed = false;
      if(nowAllowed)
      {
         dir = nowDir;
         sc  = MathMax(sc, 2);
      }
   }

   // 原始收盘分留档：急停闸 FastStopMinScoreV2 必须用它，否则实时升分后会把 M15 急停"复活"→ 双向停单，
   // 违背「只停逆势侧」的设定。这里存的是含方向覆盖、但不含实时升分的分。
   g_sc_raw = sc;

   // v1.261 翻转分数打底（放在 g_sc_raw 之后：只让分数闸/统一停侧看到，不虚增急停原始分）
   if(sf_fired && ShortFlipMinScoreV1 > 0 && sc < ShortFlipMinScoreV1) sc = ShortFlipMinScoreV1;

   // 实时强信号升分：H4/H1/M15 收盘判据要等 K 线收完，非农这种几分钟急拉它还没跟上，
   // 但回撤转向/慢趋势/秒级急冲已经在喊单边。把这些实时强度按 ATR 幅度折算进分数：
   //   ≥RtBoostAddAtr×ATR → 至少 5 分（停逆势加仓）
   //   ≥RtBoostFirstAtr×ATR → 至少 6 分（停逆势首单+加仓）
   // v1.314 第一刀：新增 ≥RtBoostStopAtrV2×ATR → 至少 8 分（直达大行情全平止损线）。
   //   原来升分档封顶6、永远够不到8分止损线，强实时信号只能干等着收盘判据；现在强到 4×ATR 直接给8分，
   //   配合封顶 RealtimeBoostCapV2=8，秒级触发止损。只升分数不改方向。
   // v1.220 A：新增「实时直冲」g_diag[12] 作为第 4 路燃料；v1.314 再加 M5 前兆 g_diag[13] 第 5 路。
   // 方向明确即升；横盘放行期原则上不升，但强直冲（≥FastNowAtrMultV2）说明是真起单边，例外放行。
   if(EnableRealtimeBoost && dir != 0 && (!g_stall_rel || MathAbs(g_diag[12]) >= FastNowAtrMultV2))
   {
      // v1.320 快慢分档：把 5 路燃料按"急冲/慢爬"拆两组，各自判 8 分门槛。
      //   快信号(秒级急冲/实时直冲/M5前兆)几秒冲高易误报 → 用 RtBoostStopAtrV2(=6) 高门槛；
      //   慢信号(慢趋势位移/回撤转向)慢单边幅度小 → 用 RtBoostSlowStopAtrV1(=4) 低门槛，保住慢逆势识别。
      //   取同向的最大值；5/6 分档仍取全部燃料最大值 rt，行为不变。
      double rtSlow = 0.0, rtFast = 0.0;
      if(g_rev_dir == dir)  rtSlow = MathMax(rtSlow, (dir > 0 ? g_rev_up : g_rev_dn));  // 回撤转向=慢信号
      if(g_slow_dir == dir) rtSlow = MathMax(rtSlow, g_slow_disp);                        // 慢趋势位移=慢信号
      if(g_burst_dir == dir) rtFast = MathMax(rtFast, MathAbs(g_burst));                  // 秒级急冲=快信号
      // v1.220 A：实时直冲计入升分燃料（与方向同向才计，避免反向信号错误加成）
      if((g_diag[12] > 0.0 ? 1 : -1) == dir) rtFast = MathMax(rtFast, MathAbs(g_diag[12]));
      // v1.314：M5 前兆计入升分燃料（与方向同向才计）
      if(EnableM5FrontV1 && (g_diag[13] > 0.0 ? 1 : -1) == dir && MathAbs(g_diag[13]) > 0.0)
         rtFast = MathMax(rtFast, MathAbs(g_diag[13]));
      double rt = MathMax(rtSlow, rtFast);   // 5/6 分档用全部燃料最大值，维持原行为

      int boost = 0;
      // v1.320：快信号走高门槛（治急拉误报）、慢信号走低门槛（治慢逆势漏判），任一达标即 8 分
      if(rtFast >= RtBoostStopAtrV2 || rtSlow >= RtBoostSlowStopAtrV1) boost = 8;
      else if(rt >= RtBoostFirstAtr) boost = 6;
      else if(rt >= RtBoostAddAtr)   boost = 5;
      if(boost > 0)
      {
         if(boost > RealtimeBoostCapV2) boost = RealtimeBoostCapV2;   // 封顶：v1.314 解到8
         if(boost > sc) sc = boost;                                   // 只升不降
      }
   }

   g_sc_t   = now;
   g_sc_val = sc;
   g_sc_dir = dir;
   return sc;
}

void InvalidateTrendCache() { g_sc_t = 0; }

//==================================================================
// v1.224 B 语义收口：唯一权威趋势方向 g_trend_dir
//   BigTrendScore 的 dir 已是完整裁决（内部按优先级：实时直冲 g_diag[12] >
//   回撤转向 g_rev_dir > 净分方向；横盘 g_stall_rel 先清 0，强直冲再覆盖回来）。
//   这里直接取它的方向作为唯一权威，每 tick 在所有 Compute* 之后刷新一次。
//   只服务于「判当前是否逆势」这一类闸：慢趋势 / 趋势健康 / 趋势预警 / 状态机定方向。
//   不并入（各自方向语义独立，强行统一会破坏其正确性）：
//     大单边急停 g_halt_dir（触发时快照）、逆势硬锁 g_adv_lock_dir（上锁时快照）、
//     趋势衰竭 g_ex_dir（旧趋势反向语义）、秒级急冲 g_burst_dir 与回撤快闸 g_rev_dir（方向+幅度配套）。
//==================================================================
void ResolveTrendDirection()
{
   int d = 0;
   BigTrendScore(d);          // 刷新/读取本秒裁决方向（每秒缓存，直冲/回撤/横盘/净分已在内部排序）
   // v1.225 P2：BigTrendScore 在横盘放行(g_stall_rel)时会把方向清 0。
   // 那是给「分数闸升分/面板三行挂方向」用的语义，不该让拦单方向一起消失：
   // ≤11 笔侧本来就由各闸的 InFreePass(side) 放行；超 11 笔侧必须继续受方向闸保护。
   // 这里横盘期沿用最后有效方向兜底；真出现强直冲时 BigTrendScore 已覆盖成新方向，不受影响。
   if(d != 0)
   {
      g_trend_last_dir = d;
      g_trend_stale = false;
   }
   else if(g_stall_rel && g_trend_last_dir != 0)
   {
      d = g_trend_last_dir;
      g_trend_stale = true;
   }
   else
      g_trend_stale = false;
   g_trend_dir = d;
}

//==================================================================
// 逆势硬锁：大单边升分到 6 分（只停逆势那档）时，给逆势侧上一段硬锁。
// 背景：回撤转向/慢趋势/实时升分这些判据是逐 tick 软判断，价格在阈值边缘
// 抖动时某些 tick 会掉下来 → 守卫那一瞬间放行 → 漏开逆势单（实测 21:42 连漏 3 笔）。
// 硬锁一旦上了就不看判据，首单/加仓一律拦，直到到期或方向反转；顺势侧完全不受影响。
// 11 单放行仍优先：该侧未超过 AdverseLockFreePassV2 时不上锁。
//==================================================================
bool AdverseLocked(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(AdverseLockMinutesV2 <= 0) return false;
   return (g_adv_lock_until[side] > TimeCurrent());
}

void ManageAdverseLock()
{
   datetime now = TimeCurrent();
   if(AdverseLockMinutesV2 <= 0)
   {
      g_adv_lock_until[0] = 0; g_adv_lock_until[1] = 0; g_adv_lock_from[0] = 0; g_adv_lock_from[1] = 0; g_adv_lock_dir = 0;
      g_adv_calm_from = 0; g_adv_release_at = 0;
      return;
   }

   // 1) 到期的锁清掉
   for(int s = 0; s < 2; s++)
      if(g_adv_lock_until[s] > 0 && g_adv_lock_until[s] <= now) { g_adv_lock_until[s] = 0; g_adv_lock_from[s] = 0; }

   // 2) 方向反转：旧锁立刻作废，避免行情掉头后还锁着已经变成顺势的那一侧
   int dir = 0;
   int sc  = BigTrendScore(dir);
   if(g_adv_lock_dir != 0 && dir != 0 && dir != g_adv_lock_dir)
   {
      g_adv_lock_until[0] = 0; g_adv_lock_until[1] = 0; g_adv_lock_from[0] = 0; g_adv_lock_from[1] = 0; g_adv_lock_dir = 0;
      if(now - g_adv_lock_log >= 30)
      {
         g_adv_lock_log = now;
         PrintFormat("【逆势硬锁】单边方向反转为%s，旧锁提前解除", (dir > 0 ? "上涨" : "下跌"));
      }
   }

   // 2.5) 提前解锁：锁期内分数跌回解锁线以下且持续平静够秒数 → 提前解除，不必干等满时长。
   // 方案①最短锁定期：上锁未满 AdverseLockMinHoldSec 秒时，即使分数回落也不解锁（防刚锁就解漏单）。
   // 分数回升则平静计时清零；AdverseLockReleaseSec<=0 时关闭本功能，干等满 AdverseLockMinutesV2。
   bool any_lock = (g_adv_lock_until[0] > now || g_adv_lock_until[1] > now);
   int locked_side = -1;
   for(int s = 0; s < 2; s++)
      if(g_adv_lock_until[s] > now) { locked_side = s; break; }
   bool min_hold_ok = true;
   if(AdverseLockMinHoldSec > 0 && locked_side >= 0 && g_adv_lock_from[locked_side] > 0)
      min_hold_ok = (now - g_adv_lock_from[locked_side] >= AdverseLockMinHoldSec);
   if(AdverseLockReleaseSec > 0 && any_lock)
   {
      if(dir == 0 || sc < (int)MathCeil(AdverseLockReleaseScore))
      {
         // 最短锁定期未满：不解锁，也不起算平静（面板据此显示「最短锁定还需 Ns」）
         if(!min_hold_ok) { g_adv_calm_from = 0; }
         else
         {
            if(g_adv_calm_from == 0) g_adv_calm_from = now;
            if(now - g_adv_calm_from >= AdverseLockReleaseSec)
            {
               g_adv_lock_until[0] = 0; g_adv_lock_until[1] = 0;
               g_adv_lock_from[0] = 0; g_adv_lock_from[1] = 0; g_adv_lock_dir = 0;
               g_adv_calm_from = 0;
               g_adv_release_at = now + AdverseLockReleaseSec;   // 冷却期=平静秒数，期间不重上锁；分数重新站稳才会再锁
               if(now - g_adv_lock_log >= 30)
               {
                  g_adv_lock_log = now;
                  PrintFormat("【逆势硬锁】分数已回落至 %d/10 分（<%d）且平静 %d 秒 → 提前解锁，逆势恢复开仓（%d 秒冷却期内不重锁）",
                              sc, (int)MathCeil(AdverseLockReleaseScore), AdverseLockReleaseSec, AdverseLockReleaseSec);
               }
            }
         }
      }
      else g_adv_calm_from = 0;   // 分数回升 → 平静计时作废
   }
   else g_adv_calm_from = 0;

   // 3) 上锁（v1.228）：方向明确即锁，取消原「逆势侧>11笔」笔数缓冲——首单起就上硬锁。
   // 默认不看评分（AdverseLockRequireScore=false），只要 dir≠0 就锁，
   // 堵住评分在 6↔3 抖动、掉到 3 分就锁不上的漏洞。需要旧行为时把 AdverseLockRequireScore 设 true。
   if(dir == 0) return;
   if(AdverseLockRequireScore && sc < (int)MathCeil(AdverseLockScore)) return;
   if(now < g_adv_release_at) return;   // 提前解锁冷却期内不再上锁
   int adv = (dir > 0) ? SIDE_SELL : SIDE_BUY;
   // v1.228：删除原 `if(CountPositions(adv) <= AdverseLockFreePassV2) return;`——不再有笔数缓冲
   if(g_adv_lock_until[adv] > now) return;                       // 已在锁期内，不反复续

   g_adv_lock_until[adv] = now + AdverseLockMinutesV2 * 60;
   g_adv_lock_from[adv]  = now;                                  // 记录起始时刻（最短锁定期用）
   g_adv_lock_dir = dir;
   if(now - g_adv_lock_log >= 30)
   {
      g_adv_lock_log = now;
      PrintFormat("【逆势硬锁】单边%s %d/10分 · 逆势%s %d笔 → 锁 %d 分钟（v1.228无笔数缓冲，首单/加仓全拦，判据抖动不再漏单；顺势侧照常）",
                  (dir > 0 ? "上涨" : "下跌"), sc, (adv == SIDE_BUY ? "多" : "空"),
                  CountPositions(adv), AdverseLockMinutesV2);
   }
}

//------------------------------------------------------------------
// 秒级急冲预判：纯 tick 采样，不等 K 线收盘、不等分数。
// 每 2 秒记一次 Bid，回看 FastBurstSec 秒算净推进 / M15 ATR。
// 目的：单边刚起头的几十秒内就察觉，抢在逆势单被一层层加上去之前拦住。
// 注意：只用现价快照，不写 g_feat / g_diag，避免污染收盘判据和自检回放。
//------------------------------------------------------------------
void SampleFastBurst()
{
   // 注意：采样永远进行，绝不因 g_stalled / EnableFastBurst 提前 return——
   // 秒级缓冲同时是「横盘快速放行」的数据源，冻结了就判不出平静、也算不出新单边的净推进。
   // 「不拦」由 FastBurstAgainst / EvalFastStop 各自读 g_stalled 判定，采样层不插手。
   datetime now = TimeCurrent();
   double   bid = Bid();
   double   atrm15 = BufValue(g_h_atr_m15, 0, 0);
   if(atrm15 <= 0.0 || bid <= 0.0) return;

   if(now - g_fb_last >= 2)
   {
      // 左移一位，最新放队头
      for(int i = FB_N - 1; i > 0; i--) { g_fb_px[i] = g_fb_px[i - 1]; g_fb_ts[i] = g_fb_ts[i - 1]; }
      g_fb_px[0] = bid;
      g_fb_ts[0] = now;
      if(g_fb_count < FB_N) g_fb_count++;
      g_fb_last = now;
   }

   if(!EnableFastBurst) { g_burst = 0.0; g_burst_dir = 0; return; }

   // 找离 now-FastBurstSec 最近（且不晚于它）的采样点
   datetime target = now - (datetime)MathMax(5, FastBurstSec);
   int idx = -1;
   for(int i = 0; i < g_fb_count; i++)
   {
      if(g_fb_ts[i] <= target) { idx = i; break; }   // 队头最新、越往后越旧
   }
   if(idx < 0) { g_burst = 0.0; g_burst_dir = 0; return; }  // 历史不够（刚挂载）

   g_burst = (bid - g_fb_px[idx]) / atrm15;
   g_burst_dir = (g_burst > 0.0 ? 1 : (g_burst < 0.0 ? -1 : 0));
}

// 秒级急冲是否正在冲击 side 的反方向（即 side 是逆势侧，要拦它）
bool FastBurstAgainst(const int side, const double mult)
{
   if(UniForceActive(side)) return false;                  // v1.257 强制解除期：该侧逆势闸让行
   if(WideStallFree()) return false;                      // v1.236：震荡期逆势放行
   if(!EnableFastBurst || g_burst_dir == 0) return false;
   if(g_stall_rel) return false;                      // 横盘放行：须过趋势三关（振幅小≠趋势结束）
   if(DirOf(side) == g_burst_dir) return false;       // 顺势，不拦
   return (MathAbs(g_burst) >= mult);
}

// 判据方向分布：用来识别「多空互相抵消」——净分 0 但四五个判据同时亮，是大波动前兆
void FeatSplit(int &up, int &dn)
{
   up = 0; dn = 0;
   for(int i = 0; i < 13; i++)
   {
      if(g_feat[i] > 0)      up++;
      else if(g_feat[i] < 0) dn++;
   }
}

//------------------------------------------------------------------
// 自检：拿终端里已有的历史，按同一套判据回放
// 输出「分数 → 之后 2 小时的最大顺势/逆势幅度」，用来定停单线
// ---- 自检回放序列（供「预测提前量与保护效果」统计用；0=最老，n-1=最新）----
#define RS_MAX 6000
int      g_rs_s[RS_MAX];       // 当根分数
int      g_rs_d[RS_MAX];       // 当根方向
double   g_rs_c[RS_MAX];       // 收盘
double   g_rs_h[RS_MAX];       // 最高
double   g_rs_l[RS_MAX];       // 最低
double   g_rs_atr[RS_MAX];     // H1 ATR（价格单位）
int      g_rs_n = 0;

//------------------------------------------------------------------
// 预测提前量与保护效果统计：
// 在自检回放序列上用「未来数据」标注趋势段（ground truth），
// 再量化判据的识别滞后 / 提前预警 / 误报 / 保护后逆行 / 过早放行 / 反转识别，
// 以及网格最关心的两项：趋势里逆势还能加几层、预警到保护期间浮亏增加多少。
// 趋势段口径（与慢趋势闸门一致）：未来 12 根 M15 净位移 ≥2.5×ATR，
// 且期间对趋势方向的逆行 ≤1.0×ATR（排除 V 型反转误标）。段间不重叠。
// 预警 = 分数 ≥GuardBlockAddScoreV2；保护 = 分数 ≥GuardBlockFirstScoreV2（回放无 M5/秒级数据，
// 预警器与急停快线不在本统计内，读数时注意口径）。
//------------------------------------------------------------------
void TrendLeadStats()
{
   int n = g_rs_n;
   if(n < 300) return;
   const int K = 12, LB = 12;

   int epS[200], epE[200], epD[200];
   int nep = 0;
   for(int i = 0; i + K < n && nep < 200; i++)
   {
      double a = g_rs_atr[i];
      if(a <= 0.0) continue;
      double mv = g_rs_c[i + K] - g_rs_c[i];
      if(MathAbs(mv) < 2.5 * a) continue;
      int dd = (mv > 0 ? 1 : -1);
      bool ok = true;
      for(int j = i + 1; j <= i + K; j++)
      {
         if(dd > 0 && g_rs_l[j] < g_rs_c[i] - 1.0 * a) { ok = false; break; }
         if(dd < 0 && g_rs_h[j] > g_rs_c[i] + 1.0 * a) { ok = false; break; }
      }
      if(!ok) continue;
      epS[nep] = i; epE[nep] = i + K; epD[nep] = dd; nep++;
      i += K;
   }
   if(nep <= 0)
   {
      Print("—— 预测提前量：这段历史里没有符合口径的趋势段（可调大 TrendCheckBars 再挂一次）——");
      return;
   }

   int lag4 = 0, lag4n = 0, lag5 = 0, lag5n = 0, miss = 0, prewarn = 0;
   int    adv_cnt = 0;  double adv_sum = 0.0, adv_max = 0.0;
   int    release_cnt = 0;
   int    rev_ok = 0, rev_n = 0;  double rev_lag = 0.0;
   double lay_free = 0.0, lay_guard = 0.0;
   double w4w5_atr = 0.0;  int w4w5_n = 0;  double w4w5_money = 0.0;
   int up_ep = 0, dn_ep = 0;
   double cs = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_CONTRACT_SIZE);

   for(int e = 0; e < nep; e++)
   {
      int i0 = epS[e], i1 = epE[e], D = epD[e];
      if(D > 0) up_ep++; else dn_ep++;

      int j4 = -1, j5 = -1;
      for(int j = i0; j <= i1 && j < n; j++)
      {
         if(j4 < 0 && g_rs_s[j] >= GuardBlockAddScoreV2   && g_rs_d[j] == D) j4 = j;
         if(j5 < 0 && g_rs_s[j] >= GuardBlockFirstScoreV2 && g_rs_d[j] == D) j5 = j;
      }
      if(j4 >= 0) { lag4 += j4 - i0; lag4n++; } else miss++;
      if(j5 >= 0) { lag5 += j5 - i0; lag5n++; }
      for(int j = MathMax(0, i0 - 3); j < i0; j++)
         if(g_rs_s[j] >= GuardBlockAddScoreV2 && g_rs_d[j] == D) { prewarn++; break; }

      // ⑤ 触发后最大逆行（没触发就量整个段：判据完全没保护的趋势段逆行必然更深）
      int jb = (j5 >= 0 ? j5 : i0);
      double a0 = g_rs_atr[jb];
      if(a0 > 0.0)
      {
         double ex = 0.0;
         if(D > 0) { double mx = g_rs_c[jb]; for(int j = jb; j <= i1; j++) mx = MathMax(mx, g_rs_h[j]); ex = (mx - g_rs_c[jb]) / a0; }
         else      { double mn = g_rs_c[jb]; for(int j = jb; j <= i1; j++) mn = MathMin(mn, g_rs_l[j]); ex = (g_rs_c[jb] - mn) / a0; }
         adv_cnt++; adv_sum += ex; if(ex > adv_max) adv_max = ex;
      }

      // ⑥ 过早放行：保护触发后、趋势段还没走完就掉回预警线以下/方向翻走
      if(j5 >= 0)
         for(int j = j5 + 1; j <= i1; j++)
            if(g_rs_s[j] < GuardBlockAddScoreV2 || g_rs_d[j] != D) { release_cnt++; break; }

      // ⑦ 反转识别：段内峰值 → 反方向亮预警的滞后
      int p = i0;
      if(D > 0) { for(int j = i0; j <= i1; j++) if(g_rs_h[j] >= g_rs_h[p]) p = j; }
      else      { for(int j = i0; j <= i1; j++) if(g_rs_l[j] <= g_rs_l[p]) p = j; }
      int qend = MathMin(i1 + 12, n - 1);
      for(int q = p; q <= qend; q++)
         if(g_rs_d[q] == -D && g_rs_s[q] >= GuardBlockAddScoreV2) { rev_ok++; rev_lag += q - p; rev_n++; break; }

      // ⑧⑨ 网格视角：0.3×ATR 间隔下逆势可加层数，预警保护后能省几层
      double aS = g_rs_atr[i0];
      if(aS > 0.0)
      {
         double step = 0.3 * aS;
         double mvA = 0.0;
         if(D > 0) { double mx = g_rs_c[i0]; for(int j = i0; j <= i1; j++) mx = MathMax(mx, g_rs_h[j]); mvA = mx - g_rs_c[i0]; }
         else      { double mn = g_rs_c[i0]; for(int j = i0; j <= i1; j++) mn = MathMin(mn, g_rs_l[j]); mvA = g_rs_c[i0] - mn; }
         lay_free += MathFloor(mvA / step);
         int je = (j4 >= 0 ? j4 : i1);
         double mvG = 0.0;
         if(D > 0) { double mx = g_rs_c[i0]; for(int j = i0; j <= je; j++) mx = MathMax(mx, g_rs_h[j]); mvG = mx - g_rs_c[i0]; }
         else      { double mn = g_rs_c[i0]; for(int j = i0; j <= je; j++) mn = MathMin(mn, g_rs_l[j]); mvG = g_rs_c[i0] - mn; }
         lay_guard += MathFloor(mvG / step);
         if(j4 >= 0 && j5 > j4)
         {
            double a4 = g_rs_atr[j4];
            if(a4 > 0.0)
            {
               double ex2 = 0.0;
               if(D > 0) { double mx = g_rs_c[j4]; for(int j = j4; j <= j5; j++) mx = MathMax(mx, g_rs_h[j]); ex2 = (mx - g_rs_c[j4]) / a4; }
               else      { double mn = g_rs_c[j4]; for(int j = j4; j <= j5; j++) mn = MathMin(mn, g_rs_l[j]); ex2 = (g_rs_c[j4] - mn) / a4; }
               w4w5_atr += ex2; w4w5_n++;
               double layers2 = MathFloor(ex2 / 0.3);
               w4w5_money += layers2 * 0.01 * cs * (ex2 * a4) * 0.5;   // 每层0.01手，趋势继续走一半的保守估计
            }
         }
      }
   }

   // 假突破 + 震荡误触发（全序列扫描，不限于趋势段）
   int brk = 0, brk_false = 0, trig = 0, trig_false = 0;
   for(int j = LB; j < n - 8; j++)
   {
      double a = g_rs_atr[j];
      if(a <= 0.0) continue;
      double hh = -DBL_MAX, ll = DBL_MAX;
      for(int z = j - LB; z < j; z++) { hh = MathMax(hh, g_rs_h[z]); ll = MathMin(ll, g_rs_l[z]); }
      if(hh <= -DBL_MAX * 0.5 || ll >= DBL_MAX * 0.5) continue;
      if(g_rs_c[j] > hh || g_rs_c[j] < ll)
      {
         brk++;
         bool back = false;
         for(int z = j + 1; z <= j + 6 && z < n; z++)
            if((g_rs_c[j] > hh && g_rs_c[z] < hh) || (g_rs_c[j] < ll && g_rs_c[z] > ll)) { back = true; break; }
         if(back) brk_false++;
      }
      if(g_rs_s[j] >= GuardBlockFirstScoreV2 && g_rs_d[j] != 0)
      {
         trig++;
         if(MathAbs(g_rs_c[j + 8] - g_rs_c[j]) < 1.0 * a) trig_false++;
      }
   }

   Print("—— 预测提前量与保护效果（预警=s≥4，保护=s≥5；口径：趋势=未来12根净位移≥2.5ATR且回撤≤1ATR）——");
   PrintFormat("趋势段 %d 段（涨 %d / 跌 %d），段长固定 12 根，不重叠", nep, up_ep, dn_ep);
   if(lag4n > 0)
      PrintFormat("①识别滞后：预警平均 %.1f 根（识别 %.0f%%，漏报 %d 段）｜保护平均 %.1f 根（识别 %d 段）",
                  (double)lag4 / lag4n, 100.0 * lag4n / nep, miss,
                  (lag5n > 0 ? (double)lag5 / lag5n : 0.0), lag5n);
   PrintFormat("②提前预警：%d/%d 段在启动前 3 根内已亮预警", prewarn, nep);
   if(brk > 0)
      PrintFormat("③假突破：突破 %d 次，其中 6 根内收回 %d 次（假突破率 %.0f%%）", brk, brk_false, 100.0 * brk_false / brk);
   if(trig > 0)
      PrintFormat("④震荡误触发：保护触发 %d 次，其中事后 2 小时净位移<1ATR 的 %d 次（误报率 %.0f%%）",
                  trig, trig_false, 100.0 * trig_false / trig);
   if(adv_cnt > 0)
      PrintFormat("⑤触发后最大逆行：平均 %.1f ATR / 最深 %.1f ATR（保护后趋势仍走的幅度，越小保护越值）", adv_sum / adv_cnt, adv_max);
   if(lag5n > 0)
      PrintFormat("⑥趋势中解除保护：%d 段发生过（占已保护段 %.0f%%）——过早放行风险", release_cnt, 100.0 * release_cnt / lag5n);
   if(rev_n > 0)
      PrintFormat("⑦反转识别：峰值后平均 %.1f 根翻向，识别 %d/%d 段", rev_lag / rev_n, rev_ok, nep);
   if(nep > 0)
      PrintFormat("⑧网格保护效果：趋势段逆势平均可达 %.1f 层（0.3ATR 间隔），有预警保护平均 %.1f 层 → 每段省 %.1f 层",
                  lay_free / nep, lay_guard / nep, (lay_free - lay_guard) / nep);
   if(w4w5_n > 0)
      PrintFormat("⑨预警→保护期间：平均逆行 %.2f ATR，按每层 0.01 手估算浮亏增加约 $%.0f", w4w5_atr / w4w5_n, w4w5_money);
   Print("说明：M15 回放拿不到 M5/秒级数据，预警器与急停快线不计入本节；①~⑨只评「分数判据」的提前量。");
}

//------------------------------------------------------------------
void TrendSelfCheck()
{
   if(!RunTrendSelfCheck) return;
   g_rs_n = 0;

   int avail = Bars(_Symbol, PERIOD_M15) - 20;
   int bars  = MathMin(TrendCheckBars, avail);
   if(bars < 400)
   {
      PrintFormat("【自检】M15 历史不足（可用 %d 根），跳过；等终端多下载些历史再挂一次", avail);
      return;
   }

   // 两个前瞻尺度：短的口径看「能不能等到回调出场」，长的口径看「会不会一路不回头」
   int hb[2];
   hb[0] = ForwardBars;          // 默认 8 根 = 2 小时
   hb[1] = ForwardBars * 4;      // 默认 32 根 = 8 小时
   int maxhb = hb[1];

   int    cnt[14];
   double sumFavA[14], sumAdvA[14];   // 幅度单位 = H1 ATR 的倍数
   int    h2a[14], a1a[14];           // 顺势≥2ATR / 逆势≥1ATR 样本数
   ArrayInitialize(cnt, 0);
   ArrayInitialize(sumFavA, 0.0);
   ArrayInitialize(sumAdvA, 0.0);
   ArrayInitialize(h2a, 0);
   ArrayInitialize(a1a, 0);

   int    fcnt = 0, fh2 = 0, fa1 = 0; // 急停快线命中与结果（按 8 小时口径）
   double fsf = 0.0, fsa = 0.0;

   int total = 0, high = 0;

   // 把每个样本点的 OHLC + 10 个判据 + 分数原样导出，供本地做「网格模拟」复盘。
   // EA 只负责算判据（已验证），策略效果在本地跑 Python，不用反复改 EA 重挂。
   int fh = INVALID_HANDLE;
   if(LogTrendCsv)
   {
      fh = FileOpen("GoldGridPro_SelfCheck_" + _Symbol + ".csv",
                    FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
      if(fh != INVALID_HANDLE)
         FileWrite(fh, "time", "open", "high", "low", "close", "score", "dir",
                   "atr_pts", "adx", "dev_atr", "impulse", "adx_m15", "h4slope",
                   "atr_ratio", "consec", "body_atr", "stretch", "grind_disp", "grind_mae",
                   "f1", "f2", "f3", "f4", "f5", "f6", "f7", "f8", "f9", "f10", "f11");
   }

   for(int k = maxhb + 10; k <= bars; k++)
   {
      datetime t = iTime(_Symbol, PERIOD_M15, k);
      if(t <= 0) continue;
      int h1r = iBarShift(_Symbol, PERIOD_H1, t, false);
      int h4r = iBarShift(_Symbol, PERIOD_H4, t, false);
      if(h1r < 0 || h4r < 0) continue;
      int h1 = h1r + 1;      // 该时刻最后一根「已收盘」的 H1
      int h4 = h4r + 1;
      if(h1 + 260 > Bars(_Symbol, PERIOD_H1)) continue;
      if(h4 + 60  > Bars(_Symbol, PERIOD_H4)) continue;

      double c0 = iClose(_Symbol, PERIOD_M15, k);
      if(c0 <= 0.0) continue;

      int dir = 0;
      int sc  = ComputeFeatures(h1, k, h4, c0, dir);
      total++;
      if(sc >= GuardStopAllScoreV4) high++;

      if(fh != INVALID_HANDLE)
         FileWrite(fh, TimeToString(t, TIME_DATE | TIME_MINUTES),
                   DoubleToString(iOpen (_Symbol, PERIOD_M15, k), _Digits),
                   DoubleToString(iHigh (_Symbol, PERIOD_M15, k), _Digits),
                   DoubleToString(iLow  (_Symbol, PERIOD_M15, k), _Digits),
                   DoubleToString(c0, _Digits),
                   IntegerToString(sc), IntegerToString(dir),
                   DoubleToString(g_diag[1] / _Point, 1),
                   DoubleToString(g_diag[0], 2), DoubleToString(g_diag[2], 2),
                   DoubleToString(g_diag[3], 2), DoubleToString(g_diag[4], 2),
                   DoubleToString(g_diag[5], 3), DoubleToString(g_diag[6], 2),
                   DoubleToString(g_diag[7], 0), DoubleToString(g_body_atr, 3),
                   DoubleToString(g_diag[9], 2), DoubleToString(g_diag[10], 2),
                   DoubleToString(g_diag[11], 2),
                   IntegerToString(g_feat[0]), IntegerToString(g_feat[1]),
                   IntegerToString(g_feat[2]), IntegerToString(g_feat[3]),
                   IntegerToString(g_feat[4]), IntegerToString(g_feat[5]),
                   IntegerToString(g_feat[6]), IntegerToString(g_feat[7]),
                   IntegerToString(g_feat[8]), IntegerToString(g_feat[9]),
                   IntegerToString(g_feat[10]));

      double atr_pts = g_diag[1] / _Point;   // ComputeFeatures 里算出的 H1 ATR（价格→点）
      if(atr_pts <= 0.0) continue;           // ATR 未就绪的样本不参与幅度统计
      if(g_rs_n < RS_MAX)                    // 存进回放序列，供预测提前量统计
      {
         g_rs_s[g_rs_n] = sc;   g_rs_d[g_rs_n] = dir;
         g_rs_c[g_rs_n] = c0;
         g_rs_h[g_rs_n] = iHigh(_Symbol, PERIOD_M15, k);
         g_rs_l[g_rs_n] = iLow (_Symbol, PERIOD_M15, k);
         g_rs_atr[g_rs_n] = atr_pts * _Point;
         g_rs_n++;
      }

      // 一次遍历同时取两个尺度的高低点（避免重复扫历史）
      double hiA[2], loA[2];
      hiA[0] = -DBL_MAX; loA[0] = DBL_MAX;
      hiA[1] = -DBL_MAX; loA[1] = DBL_MAX;
      for(int j = k - 1; j >= k - maxhb && j >= 0; j--)
      {
         double h = iHigh(_Symbol, PERIOD_M15, j);
         double l = iLow(_Symbol, PERIOD_M15, j);
         if(h > 0.0)
         {
            hiA[1] = MathMax(hiA[1], h);
            if(j >= k - hb[0]) hiA[0] = MathMax(hiA[0], h);
         }
         if(l > 0.0)
         {
            loA[1] = MathMin(loA[1], l);
            if(j >= k - hb[0]) loA[0] = MathMin(loA[0], l);
         }
      }
      if(hiA[1] <= -DBL_MAX * 0.5 || loA[1] >= DBL_MAX * 0.5) continue;

      double up2 = (hiA[1] - c0) / _Point;   // 8 小时最大上涨点数
      double dn2 = (c0 - loA[1]) / _Point;

      // 急停快线（与实盘同一套条件，方向只取推进方向，不依赖净分）
      int  fd = 0, fk = 0;
      bool fast = EvalFastStop(fd, sc, fk);
      if(fast)
      {
         double f_fav = (fd > 0 ? up2 : dn2) / atr_pts;
         double f_adv = (fd > 0 ? dn2 : up2) / atr_pts;
         fcnt++;
         fsf += f_fav;
         fsa += f_adv;
         if(f_fav >= 2.0) fh2++;
         if(f_adv >= 1.0) fa1++;
      }

      if(dir == 0) continue;      // 只跳过「没有方向」的样本；0-1 档要保留，作为对比基线

      int b = (sc <= 1 ? 0 : (sc >= 7 ? 6 : sc - 1));
      for(int hh = 0; hh < 2; hh++)
      {
         double up = (hiA[hh] - c0) / _Point;
         double dn = (c0 - loA[hh]) / _Point;
         double favA = (dir > 0 ? up : dn) / atr_pts;
         double advA = (dir > 0 ? dn : up) / atr_pts;
         int idx = hh * 7 + b;
         cnt[idx]++;
         sumFavA[idx] += favA;
         sumAdvA[idx] += advA;
         if(favA >= 2.0) h2a[idx]++;
         if(advA >= 1.0) a1a[idx]++;
      }
   }

   if(fh != INVALID_HANDLE)
   {
      FileClose(fh);
      PrintFormat("【自检】原始样本已导出 MQL5/Files/GoldGridPro_SelfCheck_%s.csv（%d 行）", _Symbol, total);
   }

   // 自检会把 g_feat/g_diag 覆盖成最后一根（最老）样本的值：必须清空并作废缓存，
   // 否则紧接着的 ManageBigTrendHalt 会拿 20 天前的特征去判实时行情，可能误停 30 分钟。
   for(int i = 0; i < 13; i++) g_feat[i] = 0;
   for(int i = 0; i < 14; i++) g_diag[i] = 0.0;
   InvalidateTrendCache();

   if(total <= 0) { Print("【自检】没有足够样本"); return; }

   string names[7] = {"0-1", "2", "3", "4", "5", "6", "7+"};
   PrintFormat("===== 大单边预测 自检（%d 根 M15 ≈ %.1f 天）=====",
               total, total * 15.0 / 1440.0);
   Print("幅度单位=H1 ATR 倍数。黄金 2 小时正常波动就有 1000+ 点，用固定点数做基准毫无区分度");
   Print("顺/逆比 = 顺势最大幅度 ÷ 逆势最大幅度：≈1 说明来回震荡（网格最舒服），≥2 说明一路不回头（网格必死）");

   for(int hh = 0; hh < 2; hh++)
   {
      PrintFormat("—— 前瞻 %d 根 M15 = %d 分钟 ——", hb[hh], hb[hh] * 15);
      Print("分数 | 样本 | 占比 | 顺势ATR | 逆势ATR | 顺/逆 | 顺势≥2ATR | 逆势≥1ATR");
      for(int b = 0; b < 7; b++)
      {
         int idx = hh * 7 + b;
         if(cnt[idx] <= 0) continue;
         double n  = (double)cnt[idx];
         double sf = sumFavA[idx] / n;
         double sa = sumAdvA[idx] / n;
         PrintFormat("%4s | %4d | %4.1f%% | %7.1f | %7.1f | %5.2f | %8.0f%% | %8.0f%%",
                     names[b], cnt[idx], 100.0 * n / total, sf, sa,
                     (sa > 1e-9 ? sf / sa : 0.0), 100.0 * h2a[idx] / n, 100.0 * a1a[idx] / n);
      }
   }

   // 停单线候选：设成 N 分 = 「N 分及以上全部双向停手」。以长尺度（8 小时）为准，因为那才是爆仓来源
   Print("—— 停单线候选（按 8 小时口径）——");
   Print("停单线 | 停单时间占比 | 顺/逆比 | 顺势≥2ATR | 逆势≥1ATR");
   int sug = -1, best_s0 = -1;
   double best_ratio = 0.0;
   for(int s0 = 2; s0 <= 7; s0++)
   {
      int c = 0, h2 = 0, a1 = 0;
      double sf = 0.0, sa = 0.0;
      for(int b = s0 - 1; b < 7; b++)
      {
         int idx = 7 + b;        // 长尺度那一组
         c  += cnt[idx];
         sf += sumFavA[idx];
         sa += sumAdvA[idx];
         h2 += h2a[idx];
         a1 += a1a[idx];
      }
      if(c <= 0) continue;
      double ratio = (sa > 1e-9 ? sf / sa : 0.0);
      PrintFormat("%5d | %11.1f%% | %6.2f | %8.0f%% | %8.0f%%",
                  s0, 100.0 * c / total, ratio, 100.0 * h2 / c, 100.0 * a1 / c);
      if(ratio > best_ratio) { best_ratio = ratio; best_s0 = s0; }
      if(sug < 0 && c >= 30 && ratio >= 2.0 && 100.0 * h2 / c >= 40.0 &&
         100.0 * c / total <= 40.0) sug = s0;
   }

   if(fcnt > 0)
   {
      PrintFormat("—— 急停快线（A 推进≥2ATR且拉伸≥2ATR / B 推进≥1.5ATR且连收≥%d 根）——", ConsecutiveCloses);
      PrintFormat("命中 %d 次（占 %.1f%% 的时间）｜平均顺势 %.1f ATR、平均逆势 %.1f ATR｜顺势≥2ATR %.0f%%｜逆势≥1ATR %.0f%%",
                  fcnt, 100.0 * fcnt / total, fsf / fcnt, fsa / fcnt,
                  100.0 * fh2 / fcnt, 100.0 * fa1 / fcnt);
   }
   else
      Print("—— 急停快线：这段历史里一次都没命中（阈值偏严，或行情太温和）——");

   TrendLeadStats();

   PrintFormat("停单线 %d 分：%.1f%% 的时间处于停单状态（%d/%d 根）",
               GuardStopAllScoreV4, 100.0 * high / total, high, total);

   if(sug > 0)
      PrintFormat("【建议】GuardStopAllScoreV4 ≈ %d（当前 %d）：该档及以上 8 小时内「顺势/逆势 ≥ 2」，加仓等不到回调",
                  sug, GuardStopAllScoreV4);
   else if(best_s0 > 0)
      PrintFormat("【建议】没有哪一档能做到「顺/逆 ≥ 2」。最高只到 %.2f（%d 分档）——说明这套判据在这段时间里"
                  "没有预测出「一边倒」，靠分数停单会连利润一起停掉；先只保留急停快线，等积累更多数据再定线。",
                  best_ratio, best_s0);
   else
      Print("【建议】样本不足，先按当前设置跑几天再看。");

   Print("读法：① 先看「顺/逆比」在哪一档开始往上跳 → 那档就是危险起点；② 再看「逆势≥1ATR」占比，它掉了就说明回调变小了，"
         "网格等不到出场；③ 停单时间占比别超 35%，超了就是太敏感。");
}

bool GuardBlocksAdd(const int side)
{
   // v1.257 强制解除期：逆势闸让行（但手动停单锁仍优先——它属于全局双向闸，不是逆势闸）
   bool uniForce = UniForceActive(side);
   // v1.236：手动停单锁是用户主动干预，任何放行都不绕过它——提到最前面
   if(g_lock_until[side] > TimeCurrent()) return true;
   // v1.236：震荡期（无大单边急停）逆势闸全放行——硬锁/回撤转向/秒级急冲/分数闸一律不拦
   if(WideStallFree()) return false;
   if(AdverseLocked(side))              // 逆势硬锁：急停期内拦
   {
      if(TimeCurrent() - g_adv_lock_log >= 30)
      {
         g_adv_lock_log = TimeCurrent();
         PrintFormat("【逆势硬锁】拦%s加仓：剩 %d 分钟", (side == SIDE_BUY ? "多" : "空"),
                     (int)MathCeil((g_adv_lock_until[side] - TimeCurrent()) / 60.0));
      }
      return true;
   }
   // v1.218：放行期判定后移到两道快闸之后——放行期只豁免「分数闸」，回撤转向/秒级急冲照常拦
   if(!EnableBigTrendGuard || !g_guard_on || !g_big_on) return false;
   if(TimeCurrent() < g_halt_manual) return false;   // 手动解除保护期内：分数层拦截全部放行
   if(uniForce) return false;                       // v1.257 强制解除期：回撤转向/分数闸让行（硬锁已在上方让行）

   // 峰值回撤转向：现价刚从近期高点掉下来，逆势侧（下跌中的多单）立刻停加，不等分数
   if(EnableReversal && g_rev_dir != 0 && DirOf(side) != g_rev_dir)
   {
      if(TimeCurrent() - g_rev_log_t >= 20)
      {
         g_rev_log_t = TimeCurrent();
         PrintFormat("【回撤转向】停%s加仓：现价从%s回撤 %.1f×ATR（高回撤 %.1f / 低反弹 %.1f，现价 %.2f）",
                     (side == SIDE_BUY ? "多单" : "空单"),
                     (g_rev_dir < 0 ? "高点" : "低点"),
                     MathMax(g_rev_dn, g_rev_up), g_rev_dn, g_rev_up, Bid());
      }
      return true;
   }

   // 秒级急冲：不等分数、不等K线收盘，逆势侧正在被急冲 → 先别加（防挂树的最快一层）
   if(FastBurstAgainst(side, FastBurstAtrMult))
   {
      if(TimeCurrent() - g_burst_log_t[side] >= 20)
      {
         g_burst_log_t[side] = TimeCurrent();
         PrintFormat("【秒级预判】拦%s加仓：近 %d 秒急%s %.1f×ATR（现价 %.2f，单向判据都还没亮）",
                     (side == SIDE_BUY ? "多单" : "空单"), FastBurstSec,
                     (g_burst_dir > 0 ? "涨" : "跌"), MathAbs(g_burst), Bid());
      }
      return true;
   }

   // v1.218 C：放行期（≤11笔）只豁免分数闸——上面的回撤转向/秒级急冲已抢先拦过，顺势侧本就不满足逆势条件故不受影响
   if(InFreePass(side)) return false;

   int dir = 0;
   int sc  = BigTrendScore(dir);
   if(dir != 0 && DirOf(side) != dir && sc >= GuardBlockAddScoreV2)
   {
      // 限频 60 秒：拦单必须留痕，否则实盘里「为什么没加仓」无从判断
      if(TimeCurrent() - g_guard_log_t[side] >= 60)
      {
         g_guard_log_t[side] = TimeCurrent();
         PrintFormat("【守卫】停%s加仓：单边%s %d/10 分（%s）｜%s侧 %d 笔 %.2f 手",
                     (side == SIDE_BUY ? "多单" : "空单"),
                     (dir > 0 ? "上涨" : "下跌"), sc, FeatText(),
                     (side == SIDE_BUY ? "多" : "空"),
                     CountPositions(side), SideLots(side));
      }
      return true;
   }
   return false;
}


//==================================================================
// v1.253 慢磨单边早判·提前提速：用户诉求「越早判出越好、也要判断准确」。
//   v1.252 实测判出太晚（截图：慢涨一路堆到18笔才停）——根因是回撤用「绝对 0.5ATR」：
//   慢涨里一波正常回调就超 0.5ATR，判据一直不成立，只能等实时直冲晚触发。
//   v1.253 三处提速 + 一处保准：
//     ① 窗口 6→GrindEarlyBarsV2(4) 根已收盘 M15（1.5h→1h）
//     ② 净推进 0.8→GrindEarlyDispAtrV2(0.6) ×ATR
//     ③ 连收 3→GrindEarlyRunBarsV2(2)
//     ④ 回撤改为「占净推进比例」：途中最大逆行 ≤GrindEarlyRetraceRatioV2×|net|
//        ——比例口径自适应：慢涨的正常回调占比小能过；震荡来回占比大被滤掉（保准）
//     ⑤ 最近一根反向实体 >GrindEarlyReverseAtrV2×ATR 则不判——防刚转向的假单边
//   全部满足才判单边，方向=净推进方向；走急停通道只拦逆势侧（首单+加仓），顺势照常。
//   只用已收盘 K 线（shift 从 1 起），避免进行中 K 线抖动造成亮了又灭。
//==================================================================
bool EvalGrindEarly(int &fd)
{
   fd = 0;
   if(!EnableGrindEarlyV2) return false;

   int nb = MathMax(3, GrindEarlyBarsV2);
   double atr = BufValue(g_h_atr_m15, 0, 1);   // 已收盘 M15 的 ATR
   if(atr <= 0.0) return false;

   double cEnd = iClose(_Symbol, PERIOD_M15, 1);        // 最近一根已收盘
   double cBeg = iClose(_Symbol, PERIOD_M15, 1 + nb);   // nb 根前
   if(cEnd <= 0.0 || cBeg <= 0.0) return false;

   double net = cEnd - cBeg;
   double absnet = MathAbs(net);
   if(absnet / atr < GrindEarlyDispAtrV2) return false;

   // 最近一根反向实体：涨势里收大阴线、跌势里收大阳线 → 可能刚转向，不判（保准）
   if(GrindEarlyReverseAtrV2 > 0.0)
   {
      double cPrev = iClose(_Symbol, PERIOD_M15, 2);
      if(cPrev > 0.0)
      {
         bool reverse = (net > 0.0 && cEnd < cPrev) || (net < 0.0 && cEnd > cPrev);
         if(reverse && MathAbs(cEnd - cPrev) / atr >= GrindEarlyReverseAtrV2) return false;
      }
   }

   // 途中最大逆行：涨势看最低点回撤、跌势看最高点反抽，与净推进的【比例】比较
   double mae = 0.0;
   for(int i = 1; i <= nb; i++)
   {
      double hi = iHigh(_Symbol, PERIOD_M15, i);
      double lo = iLow (_Symbol, PERIOD_M15, i);
      if(hi <= 0.0 || lo <= 0.0) return false;
      double adv = (net > 0.0 ? (cBeg - lo) : (hi - cBeg));
      if(adv > mae) mae = adv;
   }
   if(absnet > 0.0 && mae / absnet > GrindEarlyRetraceRatioV2) return false;

   // 连续同向收盘根数（g_diag[7] 由 ComputeFeatures 每轮算好，取已收盘口径）
   if(g_diag[7] < (double)GrindEarlyRunBarsV2) return false;

   fd = (net > 0.0 ? 1 : -1);
   return true;
}


//------------------------------------------------------------------
// 急停快线：不看总分，直接判「是不是已经在直冲」。fd 输出触发方向
//   A 直冲：M15 三根推进 ≥2×ATR 且现价拉伸 ≥2×ATR
//   B 无回调冲刺：M15 三根推进 ≥1.5×ATR 且连续 ≥N 根同向收盘
// 方向只取「推进」本身（g_feat[2]），不用净分方向——多周期打架时净分会是 0，
// 那时恰恰最容易直冲，用净分方向会把最该停的行情漏掉。
//------------------------------------------------------------------
bool EvalFastStop(int &fd, const int sc, int &kind)
{
   fd   = 0;
   kind = 0;

   // v1.252 慢磨早判：放在最前，kind=3 独立类型（绕开 FastStopMinScoreV2 原始分门槛——
   // 慢磨行情分数天生低，截图实测只有 2/10，用分数门槛会把早判又掐掉）。
   if(EvalGrindEarly(fd))
   {
      kind = 3;
      return true;
   }

   int up = 0, dn = 0;
   FeatSplit(up, dn);
   int mx = MathMax(up, dn);
   int cd = (up > dn ? 1 : (dn > up ? -1 : 0));

   // C 冲突急停（最高优先）：短周期一边倒，长周期还没跟上，净分被抵消成很低。
   // 实测这种形态（净分≤3 且单向判据≥5）后续 8 小时逆行中位 1.70 ATR，是其他状态的 1.7 倍，
   // 也是「逆势加仓一路加在最高点」的典型现场。净分方向在这里是 0，必须用多数判据方向。
   if(GuardConflictStop && cd != 0 && mx >= GuardConflictMinFeat && sc <= GuardConflictMaxScore)
   {
      fd   = cd;
      kind = 2;
      return true;
   }

   // R 峰值回撤转向（最高优先）：现价刚从近期高点回撤够多 → 方向以转向为准，
   // 立即按转向方向急停（只停逆势侧）。不用老基准 g_diag[12] 的方向——它停在低位会把
   // 下跌误判成上涨、停错侧（停空单而不是多单）。
   if(EnableReversal && g_rev_dir != 0)
   {
      fd   = g_rev_dir;
      kind = 1;
      return true;
   }

   // S 秒级急冲（最快，纯 tick）：近 FastBurstSec 秒净推进 ≥FastBurstStopMultV2×ATR，
   // 不等 K 线收盘、不等分数，抢在逆势单被加上去之前停手。方向与急冲一致。
   // 横盘放行期不算（微抖不触发急停）；真单边由 ComputeStall 的急冲唤醒提前解除放行。
   if(EnableFastBurst && !g_stalled && MathAbs(g_burst) >= FastBurstStopMultV2)
   {
      fd   = g_burst_dir;
      kind = 1;
      return true;
   }

   if(!GuardFastStop) return false;

   // C 实时直冲（次快）：现价相对 2 根 M15 前的开盘价急速推进 ≥FastNowAtrMultV2×ATR。
   // 含正在走的 K 线，几秒内就有读数——专抓「刚涨完就开始急跌」这种急速反转，
   // 等收盘判据翻转要 15~30 分钟，来不及。
   if(MathAbs(g_diag[12]) >= FastNowAtrMultV2)
   {
      fd   = Sign(g_diag[12]);
      kind = 1;
      return true;
   }

   if(g_feat[2] != 0) fd = g_feat[2];
   else if(MathAbs(g_diag[9]) >= 2.0) fd = Sign(g_diag[9]);
   if(fd == 0) return false;

   bool sig_a = (g_diag[3] >= 2.0 && g_diag[9] * (double)fd >= 2.0);
   bool sig_b = (g_diag[3] >= 1.5 && g_diag[7] >= (double)ConsecutiveCloses &&
                 g_body_atr >= GuardFastBodyAtr);
   if(sig_a || sig_b) kind = 1;
   return (sig_a || sig_b);
}

//------------------------------------------------------------------
// 停单状态机：分数≥停单线 → 双向全部停手；分数持续高就不断续期
//------------------------------------------------------------------
bool HaltActive()
{
   if(!StopAllOnBigTrendV2 || !g_guard_on || !g_big_on) return false;
   return (g_halt_until > TimeCurrent());
}

//==================================================================
// v1.236：震荡全放逆势（用户拍板「震荡就不要拦逆势」）。
//   只要没进入大单边急停(HaltActive)，所有「拦逆势」的闸一律放行——多空双向都能开新单/加仓。
//   进入大单边急停后，各闸照常工作（HaltBlocksSide 只拦逆势侧，顺势照常）。
//   不误伤：手动停单锁(g_lock_until/side_off)、浮亏超线只减不加、顺势侧限额(TsmTrendCapBlock)、
//           数据/时段/点差/滑点/新闻等底线，均不走这个放行，照常生效。
//   逆势硬锁(AdverseLocked)也算逆势闸：震荡期一并放行；急停期仍锁。
//   v1.265：默认 StallFreeAllAdverseV4=true 恢复震荡全放（只认大单预测拦逆势）；设 false 退回分级拦截。
//==================================================================
bool WideStallFree()
{
   if(!StallFreeAllAdverseV4) return false;   // 保险关：恢复原分级拦截
   return !HaltActive();                      // 没大单边急停 = 震荡(宽口径) → 逆势全放行
}

//==================================================================
// v1.255：分数驱动自动停侧（面板「停多单/停空单」自动点亮）。
//   单边方向明确(dir≠0)且分数≥AutoSideOffScoreV1 → 停掉逆势侧（首单+加仓一起拦）。
//   回落条件：方向归0 或 分数<触发线，持续 AutoSideOffReleaseSecV1 秒 → 自动解除（防抖）。
//   与手动按钮 g_side_off 独立并存，任一为 true 就停该侧；本函数只管自动位。
//   放在 ResolveTrendDirection 之后调用，直接复用 BigTrendScore 的权威方向/分数缓存，零额外计算。
//==================================================================
void EvalAutoSideOff()
{
   if(!EnableAutoSideOffV2 || !EnableBigTrendGuard || !g_guard_on)
   {
      // 功能关闭或守卫关：清空自动停侧，避免残留锁死
      for(int s = 0; s < 2; s++)
      {
         if(g_autoside_off[s])
            PrintFormat("【自动停侧·解除】%s侧自动停侧已清除（功能关闭/守卫关闭）", (s == SIDE_BUY ? "多" : "空"));
         g_autoside_off[s]      = false;
         g_autoside_low_since[s] = 0;
         g_autoside_dir[s]      = 0;
      }
      return;
   }

   int dir = 0;
   int sc  = BigTrendScore(dir);       // 每秒缓存，与拦单同源
   datetime now = TimeCurrent();

   for(int s = 0; s < 2; s++)
   {
      // 该侧是逆势侧：权威方向明确且方向 ≠ 该侧方向
      bool adverse = (dir != 0 && DirOf(s) != dir);
      bool hot     = (adverse && sc >= AutoSideOffScoreV1);

      if(hot)
      {
         // 满足停侧条件：复位解除计时；首次触发记日志
         g_autoside_low_since[s] = 0;
         if(!g_autoside_off[s])
         {
            g_autoside_off[s] = true;
            g_autoside_dir[s] = dir;
            PrintFormat("【自动停侧·触发】单边%s %d/10分（≥%d）→ 自动停%s单（%s侧首单+加仓一起拦，面板按钮亮红）；分数回落到<%d 连续%d秒后自动恢复",
                        (dir > 0 ? "上涨" : "下跌"), sc, AutoSideOffScoreV1,
                        (s == SIDE_BUY ? "多" : "空"), (s == SIDE_BUY ? "多" : "空"),
                        AutoSideOffScoreV1, AutoSideOffReleaseSecV1);
         }
      }
      else if(g_autoside_off[s])
      {
         // 不再满足：累计回落时间，够秒数才解除（防分数在门槛附近抖动反复开关）
         if(g_autoside_low_since[s] == 0) g_autoside_low_since[s] = now;
         if(now - g_autoside_low_since[s] >= AutoSideOffReleaseSecV1)
         {
            g_autoside_off[s] = false;
            g_autoside_low_since[s] = 0;
            g_autoside_dir[s] = 0;
            PrintFormat("【自动停侧·恢复】%s侧连续%d秒无单边（现 %d/10分、方向 %d）→ 自动恢复开单",
                        (s == SIDE_BUY ? "多" : "空"), AutoSideOffReleaseSecV1, sc, dir);
         }
      }
   }
}

// 该侧是否被「自动停侧」拦住（与手动 g_side_off 独立，任一为真即停）
bool AutoSideOff(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   return g_autoside_off[side];
}

//==================================================================
// v1.245 手数档位刹车：欲开≥BrakeTriggerLot 且有单边苗头时压回小档。
//   v1.254 默认关(EnableLotBrakeV3=false)：用户要求「非单边严格按手数列表下」，
//   这道刹车会在苗头误判时压住手数，与诉求冲突，故默认关；开=true 可恢复旧行为。
//==================================================================
double BrakeLotForMomentum(const int side, const double want)
{
   if(!EnableLotBrakeV3) return want;
   if(want <= 0.0 || want < BrakeTriggerLot) return want;   // 小档本就安全，不刹

   int sideDir = DirOf(side);
   int td = 0;
   int tsc = BigTrendScore(td);
   bool menace = false;
   // 大单边苗头：分数够 + 方向逆着该侧（该侧是逆势侧）
   if(td != 0 && td != sideDir && tsc >= BrakeMinScore) menace = true;
   // 秒级急冲苗头：急冲方向逆着该侧
   if(!menace && EnableFastBurst && g_burst_dir != 0 && g_burst_dir != sideDir &&
      MathAbs(g_burst) >= FastBurstAtrMult) menace = true;
   if(!menace) return want;

   double small = NormalizeLots(BrakeSmallLot);
   if(small <= 0.0 || small >= want) return want;
   static datetime last_brake_log = 0;
   if(TimeCurrent() - last_brake_log >= 60)
   {
      last_brake_log = TimeCurrent();
      PrintFormat("【手数刹车】%s侧欲开 %.2f 手，但已有单边苗头(分数%d/秒冲%.2fATR)→ 压回 %.2f 小档摊平，不爬大手数",
                  (side == SIDE_BUY ? "多" : "空"), want, tsc, MathAbs(g_burst), small);
   }
   return small;
}

//==================================================================
// v1.249 网格深度硬闸：慢涨行情里 ATR 判据还没亮灯，手数阶梯已爬到 0.08。
//   不依赖趋势判定——只看「该侧已有多少笔 + 该侧是否净浮亏」：
//   已有 ≥GridDeepBrakeCount(6) 笔且该侧净浮亏 <0 → 后续单笔手数封顶 GridDeepBrakeMaxLot(0.02)。
//   该侧回到净浮盈即自动解除（顺势侧吃满阶梯不受影响）。
//   v1.254 默认关(EnableGridDeepBrakeV2=false)：这道闸不看单边就压0.02，
//   与用户「非单边严格按手数列表下」冲突，故默认关；开=true 可恢复旧行为。
//==================================================================
double GridDeepBrake(const int side, const int cnt, const double want)
{
   if(!EnableGridDeepBrakeV2) return want;
   if(want <= 0.0 || want <= GridDeepBrakeMaxLot) return want;
   if(cnt < GridDeepBrakeCount) return want;          // 笔数不够，阶梯照常
   if(SideProfitMoney(side) >= 0.0) return want;      // 未套不刹（顺势侧不误伤）
   double cap = NormalizeLots(GridDeepBrakeMaxLot);
   if(cap <= 0.0 || cap >= want) return want;
   static datetime last_deep_log = 0;
   if(TimeCurrent() - last_deep_log >= 120)
   {
      last_deep_log = TimeCurrent();
      PrintFormat("【深度硬闸】%s侧已 %d 笔且净浮亏 %.2f → 单笔封顶 %.2f（不等趋势判据，防慢涨爬大手数）",
                  (side == SIDE_BUY ? "多" : "空"), cnt, SideProfitMoney(side), cap);
   }
   return cap;
}

//==================================================================
// v1.250 深度闸笔数封顶：解决「压成0.02后仍每100点下一笔，堆到24笔0.4手」。
//   深度闸触发（≥GridDeepBrakeCount 笔且净浮亏）后，再允许加 GridDeepMaxAddsV2 笔，
//   到「基准+额度」笔数即暂停该侧加仓，直到价格从极值反向走够 GridDeepRecoveryPtsV2。
//   恢复时基准重置为当时笔数 → 再给 GridDeepMaxAddsV2 笔额度，防一次恢复永久放行。
//   极值含义：多单记暂停后的最低 Bid、空单记最高 Ask（继续走坏就续新低/新高）。
//==================================================================
void ManageDeepBrake()
{
   if(!EnableGridDeepBrakeV2 || GridDeepMaxAddsV2 <= 0)
   {
      g_deep_pause[0] = g_deep_pause[1] = false;
      g_deep_base[0]  = g_deep_base[1]  = 0.0;
      g_deep_ext[0]   = g_deep_ext[1]   = 0.0;
      return;
   }

   double need = GridDeepRecoveryPtsV2 * _Point;
   for(int s = 0; s < 2; s++)
   {
      int cnt = CountL(s, GL());
      string sname = (s == SIDE_BUY ? "多" : "空");

      if(cnt == 0)
      {
         g_deep_pause[s] = false;
         g_deep_base[s]  = 0.0;
         g_deep_ext[s]   = 0.0;
         continue;
      }

      if(g_deep_pause[s])
      {
         // 暂停中：续记极值（多取最低 Bid，空取最高 Ask）
         double px = (s == SIDE_BUY ? Bid() : Ask());
         if(s == SIDE_BUY) g_deep_ext[s] = (g_deep_ext[s] <= 0.0 ? px : MathMin(g_deep_ext[s], px));
         else              g_deep_ext[s] = (g_deep_ext[s] <= 0.0 ? px : MathMax(g_deep_ext[s], px));

         // 反向走够：多单价格从最低反弹、空单从最高回落
         double back = (s == SIDE_BUY ? (Bid() - g_deep_ext[s]) : (g_deep_ext[s] - Ask()));
         if(back >= need)
         {
            g_deep_pause[s] = false;
            g_deep_base[s]  = (double)cnt;   // 重置额度起点
            g_deep_ext[s]   = 0.0;
            if(GridDeepHardMaxV2 > 0 && cnt >= GridDeepHardMaxV2)
               PrintFormat("【深度闸·恢复】%s侧价格从极值反向走 %.0f 点（≥%.0f）→ 解除待反转，但已达 %d 笔硬顶；须先减仓到 %d 笔以下才能再加",
                           sname, back / _Point, GridDeepRecoveryPtsV2, GridDeepHardMaxV2, GridDeepHardMaxV2);
            else
               PrintFormat("【深度闸·恢复】%s侧价格从极值反向走 %.0f 点（≥%.0f）→ 恢复加仓，重给 %d 笔额度",
                           sname, back / _Point, GridDeepRecoveryPtsV2, GridDeepMaxAddsV2);
         }
         continue;
      }

      // 未暂停：净浮亏 + 笔数达「基准+额度」→ 进入暂停
      double base = (g_deep_base[s] > 0.0 ? g_deep_base[s] : (double)GridDeepBrakeCount);
      if(SideProfitMoney(s) < 0.0 && cnt >= (int)(base + GridDeepMaxAddsV2))
      {
         g_deep_pause[s] = true;
         g_deep_ext[s]   = (s == SIDE_BUY ? Bid() : Ask());
         if(g_deep_base[s] <= 0.0) g_deep_base[s] = (double)GridDeepBrakeCount;
         PrintFormat("【深度闸·笔数封顶】%s侧已 %d 笔且净浮亏 %.2f → 暂停加仓，等价格从极值反向走 %.0f 点恢复",
                     sname, cnt, SideProfitMoney(s), GridDeepRecoveryPtsV2);
      }
   }
}

//==================================================================
// v1.183 大单边急停追势单（独立第四通道 ★追）
//   触发：大单边急停「首次」确认那一刻（方向明确、非冲突急停），续期不重复开。
//   出场：只挂 RushTpPoints 点 TP，不加回撤/状态机保护（用户拍板）。
//   额度：北京时间每天 RushMaxPerDay 笔，计数写终端全局变量，重挂 EA 不清零。
//   隔离：★追 不占网格阶梯/手数/均价/止盈，不被网格平仓、顺势链、深水管理带走。
//==================================================================
int BeijingDay()
{
   // TimeLocal() 是运行 EA 的机器本地墙钟时间；用户 PC 为北京时间时直接取日。
   // 若 EA 跑在别的时区机器上，用 RushDayShiftHours 平移到北京时间日。
   datetime t = (datetime)(TimeLocal() + (long)RushDayShiftHours * 3600);
   return (int)((long)t / 86400);
}

//==================================================================
// v1.206 今日已落袋：切日时刻 + 显示倍率做成参数（对齐 DPrime）。
//   口径：以「北京时间 TodayCutHour 点」为日界，所有平仓成交的
//         profit + swap + commission 之和 × TodayPnlScaleV2。
//   - TodayCutHour=7 对齐 DPrime 美区 0 点(冬令时)口径；夏令时改 6。
//   - v1.210：实测成交单原始值已是美分，TodayPnlScaleV2=1（旧名 TodayPnlScale=100 作废）。
//   - 不受重挂 EA、出入金影响；每秒最多重算一次。
//==================================================================
int TodayCutDay(const datetime bj_time)
{
   // 北京时间时间戳往前推 TodayCutHour 小时再取日号 → 日界落在当天那个钟点
   return (int)(((long)bj_time - (long)TodayCutHour * 3600) / 86400);
}

double TodayRealizedPnL()
{
   static datetime last_calc  = 0;
   static double   cached_pnl = 0.0;
   datetime now_srv = TimeCurrent();
   if(now_srv != 0 && now_srv - last_calc < 1) return cached_pnl;   // 每秒算一次
   last_calc = (last_calc == 0 ? now_srv : now_srv);

   // 服务器时间 → 北京时间：加 (本机-服务器) 偏移 + 时区平移
   long   offset = (long)TimeLocal() - (long)TimeCurrent();
   long   bjnow  = (long)now_srv + offset + (long)RushDayShiftHours * 3600;
   int    day    = TodayCutDay((datetime)bjnow);

   // 取最近 2 天历史（服务器时间口径），逐笔再按北京时间日界过滤，覆盖跨日边界
   datetime from = (datetime)((long)now_srv - 2 * 86400);
   datetime to   = (datetime)((long)now_srv + 60);
   if(!HistorySelect(from, to)) { cached_pnl = 0.0; return cached_pnl; }

   double sum = 0.0;
   int total  = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0) continue;
      // 只统计交易类成交（BUY/SELL），排除入金 BALANCE / 赠金 CREDIT
      long dtype = HistoryDealGetInteger(ticket, DEAL_TYPE);
      if(dtype != DEAL_TYPE_BUY && dtype != DEAL_TYPE_SELL) continue;
      // 北京时间日界过滤（TodayCutHour 点切日）
      datetime dt = (datetime)HistoryDealGetInteger(ticket, DEAL_TIME);
      long   bjt  = (long)dt + offset + (long)RushDayShiftHours * 3600;
      int d = TodayCutDay((datetime)bjt);
      if(d != day) continue;
      // v1.207：历史字段偶发返回 EMPTY_VALUE(DBL_MAX)，直接累加会溢出成 INF，
      //        之后 StringFormat 会输出残缺字符串（面板「今日 +」后面空白）。
      //        这里先剔除超范围值，再对总额做兜底钳位。
      double p = HistoryDealGetDouble(ticket, DEAL_PROFIT);
      double s = HistoryDealGetDouble(ticket, DEAL_SWAP);
      double c = HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      if(p == p && MathAbs(p) < 1.0e12) sum += p;   // v1.208：x==x 自检 NaN，比 MathIsValidNumber 更可靠
      if(s == s && MathAbs(s) < 1.0e12) sum += s;
      if(c == c && MathAbs(c) < 1.0e12) sum += c;
   }
   sum *= TodayPnlScaleV2;
   // 最终兜底：非有限数 / 天文数字一律归零，绝不让坏值流到面板字符串
   if(sum != sum || MathAbs(sum) > 1.0e12)
   {
      static bool warned = false;
      if(!warned)
      {
         Print("GP_TODAY 异常汇总值已归零（原始 sum=", sum, " 原始成交额=", total, "）");
         warned = true;
      }
      sum = 0.0;
   }
   cached_pnl = sum;
   return cached_pnl;
}

int RushTodayCount()
{
   if(g_rush_gv_cnt == "" || g_rush_gv_day == "") return 0;
   int day = BeijingDay();
   long saved_day = (long)GlobalVariableGet(g_rush_gv_day);
   if(saved_day != day)   // 跨北京时间 00:00 → 计数重置（覆盖，不删变量）
   {
      GlobalVariableSet(g_rush_gv_day, (double)day);
      GlobalVariableSet(g_rush_gv_cnt, 0.0);
      PrintFormat("【追势单】北京时间跨日（%d），今日额度重置为 %d 笔", day, RushMaxPerDay);
      return 0;
   }
   return (int)GlobalVariableGet(g_rush_gv_cnt);
}

double RushTpPrice(const int side, const double ref, double &tp_out)
{
   tp_out = 0.0;
   if(RushTpPoints <= 0) return 0.0;
   long   stops = SymbolInfoInteger(_Symbol, SYMBOL_TRADE_STOPS_LEVEL);
   double min_dist = (double)stops * _Point;
   double raw = (side == SIDE_BUY) ? (ref + RushTpPoints * _Point)
                                   : (ref - RushTpPoints * _Point);
   if(side == SIDE_BUY  && raw < ref + min_dist) return 0.0;
   if(side == SIDE_SELL && raw > ref - min_dist) return 0.0;
   tp_out = NormalizeDouble(raw, _Digits);
   return tp_out;
}

bool OpenRushLot(const int side, const double lots, const double tp)
{
   if(MaxTotalLossMoney > 0.0 && TotalFloatingAllMoney() <= -MaxTotalLossMoney) return false;   // 防爆仓闸：双向总浮亏触线时追势单也停开（与 CanOpenNew 同口径）
   if(BigTrendStopBlocks()) return false;   // v1.310 大行情止损：当日停开期内追势单一律拦
   if(ComboBlocksOpen(side)) return false;   // v1.267 组合止损栈封锁（日熔断/波动异常/单侧封锁）
   if(SlipPauseBlocks()) return false;
   if(NewsBlocksOpen(side)) return false;
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return false;
   double price = (side == SIDE_BUY) ? Ask() : Bid();
   if(price <= 0.0) return false;
   double need = 0.0;
   double free_margin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   ENUM_ORDER_TYPE type = (side == SIDE_BUY) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(OrderCalcMargin(type, _Symbol, lots, price, need) && need > free_margin * 0.80)
   {
      PrintFormat("【追势单】保证金不足：需 %.0f 可用 %.0f（保留20%%缓冲），本次跳过", need, free_margin);
      return false;
   }
   string tag = StringFormat("★追%s★", (side == SIDE_BUY ? "多" : "空"));
   string cmt = OrderComment + "|" + tag;
   bool ok = false;
   if(side == SIDE_BUY) ok = trade.Buy(lots, _Symbol, 0.0, 0.0, tp, cmt);
   else                 ok = trade.Sell(lots, _Symbol, 0.0, 0.0, tp, cmt);
   if(ok)
   {
      RecordSlippage(side, price, "追势单");
      PrintFormat("【追势单】%s %.2f 手 @%.*f TP=%.*f（大单边急停顺势，%s）",
                  (side == SIDE_BUY ? "开多" : "开空"), lots, _Digits, price, _Digits, tp, cmt);
   }
   else
   {
      PrintFormat("【追势单】下单失败 ret=%d %s", trade.ResultRetcode(), trade.ResultRetcodeDescription());
   }
   return ok;
}

void TryRushOnHalt()
{
   // v1.212：用户拍板彻底禁用追势单——不稳定。存量★追单的识别/出场逻辑全部保留，
   //          这里只永久关掉新开单入口（参数怎么设都不再开）。
   return;
   if(!EnableRushOnHalt) return;
   if(RushLots <= 0.0 || RushMaxPerDay < 0) return;
   if(g_halt_dir == 0 || g_halt_kind == 2) return;   // 冲突急停方向不明 → 不追
   if(!HaltActive()) return;
   // v1.191 评分底线：急停触发时实时评分须≥RushMinScore 才追。
   //   口径与顺势链一致（BigTrendScore 含实时升分、封顶6）——只追强单边，挡掉低分的M15快线急停。
   if(RushMinScore > 0)
   {
      int  rush_dir = 0;
      int  rush_sc  = BigTrendScore(rush_dir);
      if(rush_sc < RushMinScore || rush_dir == 0)
      {
         PrintFormat("【追势单】实时评分 %d/10 分 < 底线 %d 分（或方向不明），本次不追", rush_sc, RushMinScore);
         return;
      }
   }
   int side = (g_halt_dir > 0) ? SIDE_BUY : SIDE_SELL;
   // v1.184：一次只能存在一笔★追单（不分多空）——上一笔 TP 没平掉前，新急停一律跳过
   int alive = RushCountAll();
   if(alive >= 1)
   {
      PrintFormat("【追势单】市场上已有 %d 笔★追单未平，本次跳过（一次只留一笔，不分多空）", alive);
      return;
   }
   int used = RushTodayCount();
   if(RushMaxPerDay > 0 && used >= RushMaxPerDay)
   {
      PrintFormat("【追势单】今日已开 %d/%d 笔（北京时间日 %d），跳过", used, RushMaxPerDay, BeijingDay());
      return;
   }
   double lots = NormalizeLots(RushLots);
   double ref  = (side == SIDE_BUY) ? Ask() : Bid();
   double tp   = 0.0;
   RushTpPrice(side, ref, tp);
   if(RushTpPoints > 0 && tp == 0.0)
   {
      Print("【追势单】TP 距离不满足经纪商 stops level，本次跳过");
      return;
   }
   if(!OpenRushLot(side, lots, tp)) return;
   GlobalVariableSet(g_rush_gv_cnt, (double)(used + 1));
   PrintFormat("【追势单】今日第 %d/%d 笔已开（北京时间日 %d）", used + 1, RushMaxPerDay, BeijingDay());
}

// 大单边停单只拦「逆势侧」：单边上涨(+1)只停空单，多单（顺势）照常开单/加仓；
// 单边下跌(-1)反之。冲突急停(g_halt_kind==2)多空打架、方向不明，仍双向全停。
bool HaltBlocksSide(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(WideStallFree()) return false;   // v1.236：震荡期（无大单边急停）逆势一律放行，含硬锁
   if(AdverseLocked(side)) return true; // 逆势硬锁：急停期内一律拦

   // v1.186 单边优先：大单边急停生效时，压过 11 单放行，一律禁逆势开仓（不分笔数）。
   // 只在「急停真正生效」这一档触发（HaltActive），不含 6 分评分档——避免放行期天天失效。
   if(g_haltpri_on && HaltActive())
   {
      if(g_halt_kind == 2) return true;              // 冲突急停：方向不明，两侧都禁
      if(g_halt_dir > 0) return (side == SIDE_SELL); // 单边上涨→禁空
      if(g_halt_dir < 0) return (side == SIDE_BUY);  // 单边下跌→禁多
   }

   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔，停单期间也放行开仓
   if(!HaltActive()) return false;
   if(g_halt_kind == 2) return true;
   if(g_halt_dir > 0) return (side == SIDE_SELL);
   if(g_halt_dir < 0) return (side == SIDE_BUY);
   return false;
}

//------------------------------------------------------------------
// 补仓窗口：停单期间逆势侧一笔都加不上，等价格回到「上一笔 - 正常间隔」往往要很久，
// 于是单边一解除就开一个短窗口：该侧间隔压到 CatchUpSpacingPoints，按当前手数阶梯继续补，
// 最多补 CatchUpMaxOrders 笔、超时作废。
//------------------------------------------------------------------
double CatchUpSpacing()
{
   // 至少要比点差宽，否则每个 tick 都会触发一笔
   double s = (double)CatchUpSpacingPoints * MathMin(2.0, AtrAdaptMult());   // 补仓也别在 $21 波动里 60 点一补
   double floor_pts = SpreadPoints() + 30.0;
   return MathMax(s, floor_pts);
}

bool CatchUpActive(const int side)
{
   // v1.234：补仓窗口用户确认彻底关闭——代码级恒关，不受图表旧参数 EnableHaltCatchUp 影响
   return false;
   if(!EnableHaltCatchUp) return false;
   if(g_catch_left[side] <= 0) return false;
   if(g_catch_until[side] <= TimeCurrent()) return false;
   return true;
}

// 补仓三关（关2 真回撤 + 关3 仍浮亏）：窗口开着还不够，必须确认「转向了」且「还亏着」才真补。
// 关1（真缺口）在 ArmCatchUp 开窗时已判过一次。返回 false 时窗口保留但不加仓，等条件自己长出来。
bool CatchUpReady(const int side)
{
   if(!CatchUpActive(side)) return false;
   if(!EnableCatchUpSmart)  return true;

   double atr = (g_diag[8] > 0.0 ? g_diag[8] : 0.0);
   if(atr <= 0.0) return true;                       // 拿不到 ATR 就不拦，保持旧行为

   // 关2·真回撤：价格已从停单极值朝「对逆势侧有利」的方向走够 CatchUpRetraceAtr×ATR。
   //   side==SELL（单边上涨停空单）：极值是最高价，要看到价格从高点跌下来 → ext - Bid
   //   side==BUY （单边下跌停多单）：极值是最低价，要看到价格从低点涨上来 → Bid - ext
   double ext = g_catch_ext[side];
   if(ext > 0.0)
   {
      double retr = (side == SIDE_SELL ? (ext - Bid()) : (Bid() - ext)) / atr;
      if(retr < CatchUpRetraceAtr) return false;     // 还在极值附近磨 → 只是停顿，不是转向，先别补
   }

   // 关3·仍浮亏：逆势侧整体还亏着 CatchUpMinLossAtr×ATR 以上才补；已经回本/浮盈就不补（补了只是加仓套在更好的位置）
   double pp_pts = SideProfitPoints(side);           // 正=浮盈点数，负=浮亏点数
   double atr_pts = atr / _Point;
   if(pp_pts > -CatchUpMinLossAtr * atr_pts) return false;

   return true;
}

// 面板用：窗口开着但没通过关2/关3 时，给出「在等什么」的简短说明
string CatchUpWaitHint(const int side)
{
   if(!CatchUpActive(side) || !EnableCatchUpSmart) return "";
   double atr = (g_diag[8] > 0.0 ? g_diag[8] : 0.0);
   if(atr <= 0.0) return "";
   double ext = g_catch_ext[side];
   if(ext > 0.0)
   {
      double retr = (side == SIDE_SELL ? (ext - Bid()) : (Bid() - ext)) / atr;
      if(retr < CatchUpRetraceAtr)
         return StringFormat("等回撤 %.2f/%.2f×ATR", MathMax(0.0, retr), CatchUpRetraceAtr);
   }
   double pp_pts = SideProfitPoints(side);
   double atr_pts = atr / _Point;
   if(pp_pts > -CatchUpMinLossAtr * atr_pts)
      return StringFormat("已回本不补（浮盈 %+.0f 点）", pp_pts);
   return "";
}

void ArmCatchUp(const int halt_dir, const int kind, const double halt_extreme)
{
   // v1.234：补仓彻底关闭——开窗入口直接返回，永不再触发密补
   return;
   if(!EnableHaltCatchUp || CatchUpMaxOrders <= 0) return;

   int s0 = -1, s1 = -1;
   if(kind == 2)                 { s0 = SIDE_BUY;  s1 = SIDE_SELL; }   // 冲突急停两侧都被停过
   else if(halt_dir > 0)         s0 = SIDE_SELL;                       // 单边上涨停的是空单
   else if(halt_dir < 0)         s0 = SIDE_BUY;                        // 单边下跌停的是多单
   else return;

   string who = "";
   for(int k = 0; k < 2; k++)
   {
      int side = (k == 0 ? s0 : s1);
      if(side < 0) continue;
      if(CountPositions(side) <= 0) continue;                          // 没持仓不用补
      if(CountPositions(side) >= MaxPositionsPerSideV6) continue;         // 笔数到顶，开窗也没用
      {
         // 补仓单是固定手数：只要单边上限还剩下一层就允许开窗（阶梯满了不影响固定手数补仓）
         double capp = (side == SIDE_BUY ? g_cap_side[0] : g_cap_side[1]);
         if(capp > 0.0 && capp - SideLots(side) < NormalizeLots(CatchUpLots) - 1e-8) continue;
      }
      // 关1·真缺口：停单期极值必须确实甩开了逆势侧最后一笔（≥CatchUpGapAtr×ATR）。
      // 价格只是在原地磨、根本没跳过档位 → 逆势侧本来就没被亏待，不需要「补」。
      double atr_g = (g_diag[8] > 0.0 ? g_diag[8] : 0.0);
      double last  = LastOrderOpenPrice(side, GL());
      double gap_atr = 0.0;
      if(atr_g > 0.0 && last > 0.0 && halt_extreme > 0.0)
         gap_atr = MathAbs(halt_extreme - last) / atr_g;
      if(EnableCatchUpSmart && atr_g > 0.0 && gap_atr < CatchUpGapAtr)
      {
         PrintFormat("【补仓·跳过】%s 停单极值 %.2f 只比最后一笔 %.2f 远 %.2f×ATR < 门槛 %.2f → 没跳过档位，不需要补",
                     (side == SIDE_BUY ? "多单" : "空单"), halt_extreme, last, gap_atr, CatchUpGapAtr);
         continue;
      }
      // 冷却中：上一轮已经补满/超时，这段行情按正常间隔走，不许再补
      if(g_catch_cool[side] > TimeCurrent()) continue;
      // 窗口还活着：只续时间，不重置额度。急停会来回闪（停→解→停→解），
      // 每次解除都重开的话，几秒内就能把同一价位补成一堆单；额度用完后更是绝不能再补。
      if(g_catch_until[side] > TimeCurrent())
      {
         if(g_catch_left[side] > 0)
         {
            datetime ext = TimeCurrent() + (datetime)(CatchUpMinutes * 60);
            if(ext > g_catch_until[side]) g_catch_until[side] = ext;
         }
         continue;                                                     // 额度=0 时同样 continue：不重置、不再补
      }
      g_catch_until[side] = TimeCurrent() + CatchUpMinutes * 60;
      g_catch_left[side]  = CatchUpMaxOrders;
      // 快照：停单极值 + 逆势最后一笔开仓价，供关2（真回撤）/关3（仍浮亏）每 tick 判定
      g_catch_ext[side]  = halt_extreme;
      g_catch_last[side] = (last > 0.0 ? last : LastOrderOpenPrice(side, GL()));
      if(who != "") who += "、";
      who += StringFormat("%s（缺口 %.1f×ATR）", (side == SIDE_BUY ? "多单" : "空单"), gap_atr);
   }
   if(who == "") return;

   PrintFormat("【补仓窗口】单边结束 → %s %d 分钟内最多补 %d 层（每层固定 %.2f 手、间隔 %.0f 点），补完或超时自动结束",
               who, CatchUpMinutes, CatchUpMaxOrders, NormalizeLots(CatchUpLots), CatchUpSpacing());
}

// 每个 tick 检查窗口是否已经收尾：额度用完（补满 CatchUpMaxOrders 层）或超时，
// 就关窗并进入冷却。冷却期内不再开新窗口 —— 补满三层就收手，后面行情再怎么急涨急跌，
// 也只按原来的正常间隔（100/150 点）慢慢加，不会在同一段顶部被反复套。
void TickCatchUp()
{
   static bool     s_open[2] = {false, false};
   static datetime s_lastlog  = 0;
   datetime now = TimeCurrent();

   for(int s = 0; s < 2; s++)
   {
      bool open = (g_catch_left[s] > 0 && g_catch_until[s] > now);
      if(s_open[s] && !open)
      {
         int cool = MathMax(0, CatchUpCooldownMinutes);
         g_catch_cool[s] = now + (datetime)(cool * 60);
         if(now - s_lastlog >= 5)
         {
            s_lastlog = now;
            PrintFormat("【补仓窗口】%s 结束（%s）→ 恢复正常间隔，%d 分钟内不再补仓",
                        (s == SIDE_BUY ? "多单" : "空单"),
                        (g_catch_left[s] <= 0 ? StringFormat("%d 层已补满", CatchUpMaxOrders) : "超时未补满"),
                        cool);
         }
      }
      s_open[s] = open;
   }
}

// 每次 ManageBigTrendHalt 之后调用：检测「停单 → 解除」的跳变，自动开补仓窗口
void TrackHaltRelease()
{
   static bool   s_was  = false;
   static int    s_dir  = 0;
   static int    s_kind = 0;
   static double s_ext  = 0.0;   // 停单期极值快照：解除那一 tick g_halt_extreme 已被清零，只能靠上一 tick 记下的值

   bool cur = HaltActive();
   if(s_was && !cur && EnableBigTrendGuard && g_guard_on)
      ArmCatchUp(s_dir, s_kind, s_ext);

   s_was = cur;
   if(cur) { s_dir = g_halt_dir; s_kind = g_halt_kind; s_ext = g_halt_extreme; }

   TickCatchUp();
}

//------------------------------------------------------------------
// 单边解除的「平静确认」：
// 预测到单边后，即便判据显示「已无涨跌」，也不立刻退回震荡——
// 必须连续 HaltExitConfirmSec 秒保持平静（无急停、净分回落、突破与拉伸回归），
// 期间任何一次新的方向性推进都会把计时清零、继续停单。
// 目的：单边刚歇一口气就放进来、随即被下一波打穿；给 2 分钟确认期，退出更稳。
//------------------------------------------------------------------
void ClearHaltState()
{
   g_halt_until = 0;
   g_halt_dir   = 0;
   g_halt_score = 0;
   g_halt_kind  = 0;
   g_halt_feat  = 0;
   g_halt_renew = 0;
   g_halt_extreme = 0;
   g_halt_quiet_from = 0;
}

bool HaltQuietHolds(const bool quiet)
{
   if(!quiet)
   {
      if(g_halt_quiet_from > 0)
      {
         PrintFormat("【大单边·平静被打断】已平静 %d 秒，行情又有方向性推进（净分回升/急停/突破拉伸）→ 计时清零，继续停单",
                     (int)(TimeCurrent() - g_halt_quiet_from));
         g_halt_quiet_from = 0;
      }
      return false;
   }
   if(HaltExitConfirmSec <= 0) return true;             // 参数=0：回到「判定即放行」的老行为
   datetime now = TimeCurrent();
   if(g_halt_quiet_from <= 0)
   {
      g_halt_quiet_from = now;
      PrintFormat("【大单边·平静确认】预测已无涨跌 → 连续平静 %d 秒后才退回震荡（期间再有推进即重新计时）",
                  HaltExitConfirmSec);
      return false;
   }
   return ((int)(now - g_halt_quiet_from) >= HaltExitConfirmSec);
}

void ManageBigTrendHalt()
{
   if(!EnableBigTrendGuard || !g_guard_on || !g_big_on)
   {
      ClearHaltState();
      return;
   }

   int dir = 0;
   int sc  = BigTrendScore(dir);
   datetime now = TimeCurrent();

   int  fdir = 0, fkind = 0;
   bool fast = EvalFastStop(fdir, sc, fkind);
   // FastStopMinScoreV2 是0-100制(50=5/10)，用 g_sc_raw 原始收盘分比较：
   // 实时升分后 sc 可能到5-6，若用升分后的 sc 会把 M15 急停"复活"→ 触发双向停单，
   // 违背「只停逆势侧」的设定。故这里锁在原始分上，升分只影响 GuardBlocksAdd/First。
   if(fast && fkind == 1 && FastStopMinScoreV2 > 0 && g_sc_raw * 10 < FastStopMinScoreV2) fast = false;
   int  hdir = (fast ? fdir : dir);          // 急停用推进方向，不用净分方向
   int  hfeat = 0;
   if(fkind == 2) { int u = 0, d = 0; FeatSplit(u, d); hfeat = MathMax(u, d); }

   // v1.241 bug 修复：高分分支只在「尚未停单」时首次触发。
   // 原代码在停单期间也每 tick 把 g_halt_until 续满，导致下方「到期续期」分支永远进不去，
   // GuardMaxRenew 安全阀失效——行情一直不走就能无限停单。停单中的复评/回撤解除统一交给下面两个分支。
   if(StopAllOnBigTrendV2 && hdir != 0 && (fast || sc >= GuardStopAllScoreV4) &&
      now >= g_halt_manual && g_halt_until <= now)
   {
      g_halt_until = now + GuardStopAllMinutes * 60;
      g_halt_from  = now;
      g_halt_dir   = hdir;
      g_halt_score = sc;
      g_halt_kind  = fkind;
      g_halt_feat  = hfeat;
      g_halt_renew = 0;
      g_halt_extreme = Bid();
      g_halt_quiet_from = 0;

      string what = (fkind == 2 ? "冲突急停" : (fkind == 3 ? "慢磨早判" : (fkind == 1 ? "M15急停" : "停单")));
      PrintFormat("【大单边·%s】%s %d/10 分｜%s｜实时推进 %+.1f×ATR、M15 三根推进 %.1f×ATR、拉伸 %.1f×ATR、连收 %.0f 根（实体 %.2f×ATR）｜双向停止开新单 %d 分钟，持仓照常跑止盈",
                  what, (hdir > 0 ? "单边上涨" : "单边下跌"), sc, FeatText(),
                  g_diag[12], g_diag[3], MathAbs(g_diag[9]), g_diag[7], g_body_atr, GuardStopAllMinutes);
      if(fkind == 3)
         PrintFormat("    └ 慢磨早判依据：近 %d 根已收盘 M15 净推进达标 + 途中回撤占比小 + 连收同向 + 无反向大实体 → 逆势侧首单+加仓一起拦（分数仅 %d/10 属正常，慢磨本就低分）",
                     GrindEarlyBarsV2, sc);
      if(fkind == 2)
         PrintFormat("    └ 冲突急停依据：短周期 %d 个判据一边倒，净分只有 %d/10（长周期在抵消）→ 这正是逆势加仓加在最高点的形态", hfeat, sc);
      TryRushOnHalt();   // v1.183：急停首次确认 → 顺势下一笔★追单（内部已挡冲突/额度/方向不明）
      return;
   }

   // 停单期间每秒复评。判定「已无涨跌」后不立刻放行，先挂平静确认计时：
   //   ① 价格从停单期极值回撤 ≥HaltRetraceAtr×ATR → 单边走完；
   //   ② 行情「停住」（无急停信号、净分回落到加仓线以下、突破与拉伸都已回归震荡）。
   if(g_halt_until > now)
   {
      g_halt_score = sc;                 // 停单中分数回落也反映到面板，避免一直显示触发时的旧分
      if(g_halt_dir > 0)      g_halt_extreme = MathMax(g_halt_extreme, Bid());
      else if(g_halt_dir < 0) g_halt_extreme = (g_halt_extreme > 0 ? MathMin(g_halt_extreme, Bid()) : Bid());

      double retrace_atr = (g_diag[8] > 0 ? g_diag[8] : 1.0);
      bool retraced = (g_halt_extreme > 0 &&
                       ((g_halt_dir > 0 && Bid() <= g_halt_extreme - HaltRetraceAtr * retrace_atr) ||
                        (g_halt_dir < 0 && Bid() >= g_halt_extreme + HaltRetraceAtr * retrace_atr)));
      bool brk_still     = (g_halt_dir != 0 && g_feat[7] == g_halt_dir);
      bool stretch_still = (g_halt_dir != 0 && g_diag[9] * (double)g_halt_dir >= 1.0);
      bool calm  = (!fast && sc < GuardBlockAddScoreV2 && !brk_still && !stretch_still);
      bool quiet = (retraced || calm);
      if(HaltQuietHolds(quiet))
      {
         string why = (retraced
                       ? StringFormat("价格已从极值 %.2f 回撤 %.1f×ATR（现 %.2f）", g_halt_extreme, HaltRetraceAtr, Bid())
                       : StringFormat("行情已停住（净分 %d/10、无急停信号、突破与拉伸均已回归）", sc));
         PrintFormat("【大单边·解除】%s，且已连续平静 %d 秒 → 退回震荡，双向恢复开新单", why, HaltExitConfirmSec);
         ClearHaltState();
      }
      return;
   }

   if(g_halt_until > 0 && now >= g_halt_until)
   {
      // 时间到 ≠ 单边结束。停单的目的是「躲开单边」，只要结构还在一边倒就继续停：
      //   a) 价格仍在最近 DonchianBars 根 H1 极值之外（突破没被打回）
      //   b) 现价相对 M15 EMA21 的拉伸仍 ≥1×ATR 且方向与停单方向一致
      // 两者任一成立 → 续期 10 分钟。否则进入「平静确认」，满 HaltExitConfirmSec 秒才放行。
      if(g_halt_dir > 0)      g_halt_extreme = MathMax(g_halt_extreme, Bid());
      else if(g_halt_dir < 0) g_halt_extreme = (g_halt_extreme > 0 ? MathMin(g_halt_extreme, Bid()) : Bid());
      double retrace_atr = (g_diag[8] > 0 ? g_diag[8] : 1.0);
      bool retraced = (g_halt_extreme > 0 &&
                       ((g_halt_dir > 0 && Bid() <= g_halt_extreme - HaltRetraceAtr * retrace_atr) ||
                        (g_halt_dir < 0 && Bid() >= g_halt_extreme + HaltRetraceAtr * retrace_atr)));
      bool brk_still = (g_halt_dir != 0 && g_feat[7] == g_halt_dir);
      bool stretch_still = (g_halt_dir != 0 && g_diag[9] * (double)g_halt_dir >= 1.0);
      bool calm  = (!fast && sc < GuardBlockAddScoreV2 && !brk_still && !stretch_still);
      bool quiet = (retraced || calm);
      if(HaltQuietHolds(quiet))
      {
         PrintFormat("【大单边·解除】停满 %d 分钟且已连续平静 %d 秒 → 退回震荡，恢复双向开新单（共续期 %d 次）",
                     GuardStopAllMinutes, HaltExitConfirmSec, g_halt_renew);
         ClearHaltState();
         return;
      }
      if(quiet)
      {
         // 平静确认未满：短暂续期保持拦截，下一 tick 由上面的「提前解除」分支继续计时
         g_halt_until = now + 10;
         return;
      }
      if(g_halt_renew < GuardMaxRenew)
      {
         g_halt_until = now + 600;
         g_halt_renew++;
         g_halt_quiet_from = 0;
         PrintFormat("【大单边·续期】第 %d/%d 次：结构未回归（%s），再停 10 分钟",
                     g_halt_renew, GuardMaxRenew,
                     (brk_still ? "仍破 H1 区间极值" : (stretch_still ? "仍拉伸≥1×ATR" : StringFormat("净分仍 %d/10", sc))));
         return;
      }
      PrintFormat("【大单边·强制解除】已连续停单 %d 分钟（续期 %d 次到顶），结构虽未回归也放行，请人工确认行情",
                  GuardStopAllMinutes + g_halt_renew * 10, g_halt_renew);
      ClearHaltState();
   }
}

// 每 5 分钟打一条心跳：分数/方向/两侧持仓，方便与另一套 EA 同时段对比
void GuardHeartbeat()
{
   if(!EnableBigTrendGuard || !g_guard_on) return;
   datetime now = TimeCurrent();
   if(g_guard_beat_t > 0 && now - g_guard_beat_t < 300) return;
   g_guard_beat_t = now;

   int dir = 0;
   int sc  = BigTrendScore(dir);
   string dtxt = (dir > 0 ? "上涨" : (dir < 0 ? "下跌" : "无"));
   if(dir == 0)
   {
      int fu = 0, fdn = 0;
      FeatSplit(fu, fdn);
      if(fu + fdn >= 4) dtxt = StringFormat("多空冲突 多%d/空%d", fu, fdn);
   }
   string hstate;
   if(!HaltActive())                    hstate = "未停单";
   else if(g_halt_kind == 2)            hstate = "双向停单";
   else if(g_halt_dir > 0)              hstate = "只停空单(顺势多照常)";
   else                                 hstate = "只停多单(顺势空照常)";
   PrintFormat("【大单边心跳】%d/10 分 · %s · %s｜大类100分制：大周期 %+.0f/30 中周期 %+.0f/30 推进突破 %+.0f/25 波动持续 %+.0f/15（合计 %+.0f）｜实时推进 %+.1f×ATR｜停单线 %d 分（%s）｜多 %d 笔 %.2f 手 %+.2f ｜空 %d 笔 %.2f 手 %+.2f ｜点差 %.0f",
               sc, dtxt, FeatText(), g_cat[0], g_cat[1], g_cat[2], g_cat[3], g_score100,
               g_diag[12], GuardStopAllScoreV4, hstate,
               CountPositions(SIDE_BUY),  SideLots(SIDE_BUY),  SideProfitMoney(SIDE_BUY),
               CountPositions(SIDE_SELL), SideLots(SIDE_SELL), SideProfitMoney(SIDE_SELL),
               SpreadPoints());
}

//------------------------------------------------------------------
// 特征落盘：每 N 分钟一行 CSV，攒够数据就能反查「什么形态之后真出了大单边」
// 文件：MQL5/Files/GoldGridPro_Trend_<品种>.csv
//------------------------------------------------------------------
void TrendCsvSample()
{
   if(!LogTrendCsv) return;
   datetime now = TimeCurrent();
   if(g_csv_t > 0 && now - g_csv_t < TrendCsvMinutes * 60) return;
   g_csv_t = now;

   int dir = 0;
   int sc  = BigTrendScore(dir);

   string fn = "GoldGridPro_Trend_" + _Symbol + ".csv";
   bool isnew = !FileIsExist(fn);

   int fh = FileOpen(fn, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI, ',');
   if(fh == INVALID_HANDLE) return;

   if(isnew)
      FileWrite(fh, "time", "bid", "score", "dir",
                "adx_h1", "atr", "dev_atr", "impulse_atr", "adx_m15",
                "h4slope_atr", "atr_ratio", "consec", "atr_m15", "stretch_m15",
                "grind_disp", "grind_mae",
                "f1_adx", "f2_dev", "f3_imp", "f4_m15", "f5_h4",
                "f6_run", "f7_vol", "f8_break", "f9_stack", "f10_stretch", "f11_grind");

   FileSeek(fh, 0, SEEK_END);
   FileWrite(fh,
             TimeToString(now, TIME_DATE | TIME_MINUTES),
             DoubleToString(Bid(), _Digits),
             IntegerToString(sc), IntegerToString(dir),
             DoubleToString(g_diag[0], 1), DoubleToString(g_diag[1], _Digits),
             DoubleToString(g_diag[2], 2), DoubleToString(g_diag[3], 2),
             DoubleToString(g_diag[4], 1), DoubleToString(g_diag[5], 2),
             DoubleToString(g_diag[6], 2), DoubleToString(g_diag[7], 0),
             DoubleToString(g_diag[8], _Digits), DoubleToString(g_diag[9], 2),
             DoubleToString(g_diag[10], 2), DoubleToString(g_diag[11], 2),
             IntegerToString(g_feat[0]), IntegerToString(g_feat[1]),
             IntegerToString(g_feat[2]), IntegerToString(g_feat[3]),
             IntegerToString(g_feat[4]), IntegerToString(g_feat[5]),
             IntegerToString(g_feat[6]), IntegerToString(g_feat[7]),
             IntegerToString(g_feat[8]), IntegerToString(g_feat[9]),
             IntegerToString(g_feat[10]));
   FileClose(fh);
}

// 逆势侧浮亏过大时强平该侧（默认关闭：只停不砍）；趋势消失后自动解除封锁
void ManageGuard()
{
   if(!EnableBigTrendGuard || !g_guard_on) return;

   int dir = 0;
   int sc  = BigTrendScore(dir);
   datetime now = TimeCurrent();

   for(int s = 0; s < 2; s++)
   {
      if(g_lock_until[s] == 0) continue;
      bool expired = (now >= g_lock_until[s]);
      bool trend_gone = (sc == 0) && (now >= g_lock_from[s] + 300);   // 只有完全无趋势才提前解封
      if(expired || trend_gone)
      {
         PrintFormat("【守卫】%s方向解除封锁", (s == SIDE_BUY ? "多" : "空"));
         g_lock_until[s] = 0;
         g_lock_from[s]  = 0;
      }
   }

   if(GuardCloseLossPercent <= 0.0 || dir == 0 || sc < GuardStopAllScoreV4) return;

   int    counter = (dir > 0) ? SIDE_SELL : SIDE_BUY;
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double thr     = balance * GuardCloseLossPercent / 100.0;
   if(thr <= 0.0) return;

   double loss = SideProfitMoney(counter);
   if(loss <= -thr && CountPositions(counter) > 0)
   {
      PrintFormat("【守卫】逆势侧（%s）浮亏 %.2f ≤ -%.2f（余额的 %.0f%%），强平并封锁 %d 分钟",
                  (counter == SIDE_BUY ? "多" : "空"), loss, thr, GuardCloseLossPercent, GuardLockMinutes);
      CloseSide(counter, "大单边强平");
      g_lock_until[counter] = now + GuardLockMinutes * 60;
      g_lock_from[counter]  = now;
   }
}

//==================================================================
// 开单许可
//==================================================================
bool InTimeWindow()
{
   if(!EnableTimeFilter) return true;
   MqlDateTime dt;
   TimeToStruct(TimeCurrent(), dt);
   if(StartHour <= EndHour)
      return (dt.hour >= StartHour && dt.hour <= EndHour);
   return (dt.hour >= StartHour || dt.hour <= EndHour);
}

//------------------------------------------------------------------
// 慢趋势闸门：治「分数判据滞后」
// 判据看「3 根 M15 推进 1.5×ATR」，慢爬坡每根都不够、累计却很大（今天 $25 爬了两小时，分数只有 1-4）。
// 这里直接看最近 N 根 M15 的净位移 + 路径效率：位移够大且不是来回震荡 → 判趋势，禁该方向逆势开仓。
//------------------------------------------------------------------
void ComputeSlowTrend()
{
   if(!EnableSlowTrend || !g_slow_on) { g_slow_dir = 0; g_slow_disp = 0.0; return; }
   static datetime last = 0;
   if(last != 0 && TimeCurrent() - last < 30) return;   // 30 秒重算一次足够
   last = TimeCurrent();

   int n = MathMax(4, SlowTrendBars);
   if(Bars(_Symbol, PERIOD_M15) < n + 5) { g_slow_dir = 0; return; }
   double atr = BufValue(g_h_atr_m15, 0, 0);
   if(atr <= 0.0) { g_slow_dir = 0; return; }

   double c_now = iClose(_Symbol, PERIOD_M15, 0);
   double c_old = iClose(_Symbol, PERIOD_M15, n);
   if(c_now <= 0.0 || c_old <= 0.0) { g_slow_dir = 0; return; }

   double net  = c_now - c_old;
   double path = 0.0;
   double prev = c_now;
   for(int i = 1; i <= n; i++)
   {
      double c = iClose(_Symbol, PERIOD_M15, i);
      if(c <= 0.0) break;
      path += MathAbs(prev - c);
      prev = c;
   }
   double eff = (path > 0.0 ? MathAbs(net) / path : 0.0);
   g_slow_disp = MathAbs(net) / atr;

   int prev_dir = g_slow_dir;
   g_slow_dir = 0;
   if(g_slow_disp >= SlowTrendDispAtr && eff >= SlowTrendEffMin)
      g_slow_dir = (net > 0.0 ? 1 : -1);

   if(g_slow_dir != prev_dir)
   {
      if(g_slow_dir == 0)
         PrintFormat("【慢趋势闸门】解除：近 %d 根 M15 净位移 %.1f×ATR（效率 %.2f）不构成趋势", n, g_slow_disp, eff);
      else
         PrintFormat("【慢趋势闸门】%s趋势确认：近 %d 根 M15 净%s %.1f×ATR（效率 %.2f）→ %s",
                     (g_slow_dir > 0 ? "上涨" : "下跌"), n, (g_slow_dir > 0 ? "涨" : "跌"), g_slow_disp, eff,
                     CtBanLogText(g_slow_dir));
   }
}

bool SlowTrendAgainst(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(WideStallFree()) return false;   // v1.236：震荡期逆势放行
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   if(!CtBanActive(side)) return false;   // 面板开 或 超11笔自动启用；≤11笔自动关闭
   // v1.224 B：方向统一读权威 g_trend_dir；g_slow_dir 降级为证据（面板/评分燃料仍用）。
   // 慢趋势闸的参与与否仍由 EnableSlowTrend/g_slow_on 控制，只是不再用它的滞后方向拦单。
   if(!EnableSlowTrend || !g_slow_on || g_trend_dir == 0) return false;
   return (DirOf(side) != g_trend_dir);      // 与权威方向相反＝逆势
}

//------------------------------------------------------------------
// 逆势减仓兜底：某一侧浮亏 ≥ 余额 TrimLossBalancePct% → 该侧「只减不加」。
// TrimAutoClose=true 时再每隔 TrimEveryMinutes 分钟平掉浮亏最大的一笔（不是全砍），慢慢卸风险。
//------------------------------------------------------------------
bool CloseWorstPosition(const int side, const string reason)
{
   ulong  worst   = 0;
   double worst_p = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsDeepTicket(t) || IsRushTicket(t) || IsLockTicket(t)) continue;                       // 深水单独立出场，不参与逆势减仓
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      double p = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      if(worst == 0 || p < worst_p) { worst = t; worst_p = p; }
   }
   if(worst == 0) return false;

   double vol = PositionGetDouble(POSITION_VOLUME);
   double opx = PositionGetDouble(POSITION_PRICE_OPEN);
   if(!trade.PositionClose(worst))
   {
      static datetime last_f = 0;
      if(TimeCurrent() - last_f >= 60)
      {
         last_f = TimeCurrent();
         PrintFormat("【逆势减仓】平仓失败 ret=%d %s", trade.ResultRetcode(), trade.ResultRetcodeDescription());
      }
      return false;
   }
   PrintFormat("【逆势减仓】平掉最差一笔 %s %.2f 手 @%.*f（该笔 %+.0f，%s）",
               (side == SIDE_BUY ? "多单" : "空单"), vol, _Digits, opx, worst_p, reason);
   return true;
}

void ManageTrim()
{
   g_trim_block[0] = false;
   g_trim_block[1] = false;
   if(!EnableTrimWorstV2) return;

   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(bal <= 0.0) return;
   double line = bal * TrimLossBalancePct / 100.0;
   if(line <= 0.0) return;

   bool any = false;
   datetime now = TimeCurrent();
   for(int s = 0; s < 2; s++)
   {
      if(CountPositions(s) <= 0) continue;
      if(SideProfitMoney(s) > -line) continue;

      // v1.214 解锁口子①：手动解锁——面板「超线解锁」点过、且未到期 → 该侧放行补仓摊平
      if(g_trim_manual_until[s] > now) continue;

      // v1.214 解锁口子②：转向确认自动解锁——行情已确认朝该侧转向（该侧由逆势变顺势）→ 放行补仓摊平。
      // v1.215 A+C 加固：转向确认只是「短线回撤够」，不等于「大单边结束」。原逻辑一次小回调就全放行补仓，
      //   回调一过继续大单边→新补的逆势单立刻深套。现加两关：
      //   A 分数关：大单边评分必须已跌破 TrimReleaseScoreGate（单边熄火），否则判假回调不放行。
      //   C 一次性：即便放行也只给 1 笔额度，下完立刻重锁；转向消失则额度作废（下一轮重新评估）。
      bool rev_match = (g_rev_conf_dir != 0 && g_rev_conf_dir == DirOf(s));
      if(!rev_match) g_trim_once_quota[s] = 0;    // 转向确认消失/反向：本轮额度作废

      if(TrimReleaseOnReversal && rev_match)
      {
         int tdir = 0;
         int tsc  = BigTrendScore(tdir);
         // v1.245 A 分数关放宽：震荡期（无大单边急停）转向确认即放行，豁免分数关，让回调能摊平；
         //   仅大单边急停期仍守 tsc<ScoreGate（防假回调骗过解锁继续套）。
         bool scorePass = (tsc < TrimReleaseScoreGate) || WideStallFree();
         if(scorePass)
         {
            // v1.245 C：额度由 1 笔放宽到 TrimReleaseQuotaV2(默认3) 笔，下完逐笔递减（原来一下就清零）
            if(g_trim_once_quota[s] <= 0)
            {
               g_trim_once_quota[s] = (TrimReleaseOneShot ? TrimReleaseQuotaV2 : -1);   // -1=不限
               static datetime last_rel_log = 0;
               if(now - last_rel_log >= 60)
               {
                  last_rel_log = now;
                  PrintFormat("【超线解锁】%s侧浮亏超线·转向确认（%s）·%s→ %s；本轮额度 %d 笔",
                              (s == SIDE_BUY ? "多" : "空"), (g_rev_conf_dir > 0 ? "转涨" : "转跌"),
                              (WideStallFree() ? StringFormat("震荡放行(分数%d)", tsc)
                                               : StringFormat("分数%d<%.1f已熄火", tsc, TrimReleaseScoreGate)),
                              (TrimReleaseOneShot ? "小档摊平" : "放行补仓"),
                              (TrimReleaseOneShot ? TrimReleaseQuotaV2 : -1));
               }
            }
            if(g_trim_once_quota[s] != 0) continue;   // 有额度：该侧本 tick 放行补仓
         }
         else
         {
            static datetime last_deny_log = 0;
            if(now - last_deny_log >= 120)
            {
               last_deny_log = now;
               PrintFormat("【超线解锁·拒】%s侧转向确认（%s），但单边分数%d≥%.1f（未熄火，判小回调）→ 维持只减不加，不放行补仓",
                           (s == SIDE_BUY ? "多" : "空"), (g_rev_conf_dir > 0 ? "转涨" : "转跌"), tsc, TrimReleaseScoreGate);
            }
         }
      }

      g_trim_block[s] = true;
      any = true;
   }
   if(!any) return;

   if(!TrimAutoClose) return;

   datetime day = (datetime)((long)TimeCurrent() - (long)TimeCurrent() % 86400);
   if(day != g_trim_day) { g_trim_day = day; g_trim_count = 0; g_trim_next = 0; }
   if(g_trim_count >= TrimMaxPerDay) return;
   if(TimeCurrent() < g_trim_next) return;

   int    ws  = (SideProfitMoney(SIDE_BUY) <= SideProfitMoney(SIDE_SELL)) ? SIDE_BUY : SIDE_SELL;
   if(!g_trim_block[ws]) return;
   if(CountPositions(ws) <= 1) return;                  // 只剩一笔时不动，留给止盈/强平线
   if(!CloseWorstPosition(ws, "浮亏超线")) return;

   // v1.215：超线侧被减到 0 笔 → 浮亏清零使 g_trim_block 自动解除、≤11笔又触发 InFreePass，
   //   下一 tick 会立刻重开首单又套进去。这里给该侧设重开冷却，期间首单一律不开。
   if(CountPositions(ws) <= 0 && TrimFlatReopenMin > 0)
   {
      g_trim_flat_until[ws] = TimeCurrent() + (datetime)(TrimFlatReopenMin * 60);
      PrintFormat("【超线清仓·重开冷却】%s侧已减到0笔，%d分钟内不开首单（防立刻重开又套）",
                  (ws == SIDE_BUY ? "多" : "空"), TrimFlatReopenMin);
   }

   g_trim_count++;
   int gap = (TrimEveryMinutes > 0 ? TrimEveryMinutes : 20);
   g_trim_next = TimeCurrent() + gap * 60;
   PrintFormat("【逆势减仓】%s侧浮亏 %.0f 已超 余额 %.1f%%（%.0f）→ 之后只减不加；今日第 %d/%d 笔，下次最早 %d 分钟后",
               (ws == SIDE_BUY ? "多" : "空"), SideProfitMoney(ws), TrimLossBalancePct, line,
               g_trim_count, TrimMaxPerDay, gap);
}

//==================================================================
// v1.321 最后防线：三层资金风控的硬闸。
//   与 BigTrendStopGuard 的信号割肉完全不同——这道只看钱，不看分数：
//   单侧浮亏（含深水单，含 swap）达本金 EmergencyStopEquityPctV1% → 整侧市价强平
//   （追势单/顺势链单有各自独立出场，不卷入；深水单必须算进来，它是最大风险源）。
//   强平后该侧冷却 EmergencyCoolMinV1 分钟不开新单；浮亏回到线内才复位 fired，
//   防同一波单边里价格贴线反复强平。
//==================================================================
double SideFloatingAll(const int side)
{
   double p = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
   {
      ulong t = PositionGetTicket(i);
      if(t == 0 || !IsMine(t)) continue;
      if(IsChainTicket(t) || IsRushTicket(t)) continue;   // 链单/追势单独立，不卷入
      if((int)PositionGetInteger(POSITION_TYPE) != side) continue;
      p += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
   }
   return p;   // 含深水单（★深）——这是与 SideProfitMoney 的唯一区别
}

// v1.328 防爆仓闸专用：含深水单的双向总浮亏。深套时深水单才是最大浮亏来源，
//   若用 TotalFloatingMoney()(排除深水) 会让浮亏闸漏掉最危险部分 → 必须含深水。
double TotalFloatingAllMoney()
{
   return SideFloatingAll(SIDE_BUY) + SideFloatingAll(SIDE_SELL);
}

void EmergencyStopGuard()
{
   if(!EnableEmergencyStopV2) return;
   datetime now = TimeCurrent();

   // 冷却期内：只维持封锁，不再判触发
   for(int s = 0; s < 2; s++)
      if(g_emergency_until[s] > 0 && now >= g_emergency_until[s])
      {
         g_emergency_until[s] = 0;
         g_emergency_fired[s] = false;
         PrintFormat("【最后防线】%s侧冷却%d分钟已满 → 恢复开仓（双向正常运行）",
                     (s == SIDE_BUY ? "多" : "空"), EmergencyCoolMinV1);
      }

   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   if(bal <= 0.0 || eq <= 0.0) return;
   double line = bal * EmergencyStopEquityPctV1 / 100.0;
   if(line <= 0.0) return;

   for(int s = 0; s < 2; s++)
   {
      if(g_emergency_until[s] > now) continue;          // 冷却中，不重复触发
      if(CountPositions(s, false) <= 0) continue;        // 该侧无仓（含特殊单口径）
      double loss = SideFloatingAll(s);
      if(loss > -line)
      {
         if(g_emergency_fired[s]) g_emergency_fired[s] = false;   // 浮亏回到线内 → 复位，允许下一波再触发
         continue;
      }
      if(g_emergency_fired[s]) continue;                 // 本波已强平过，等回到线内复位

      // 触发：整侧市价强平（含深水单，逐个平，不用 CloseSide——它跳过深水单）
      int    closed = 0;
      double lots   = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; i--)
      {
         ulong t = PositionGetTicket(i);
         if(t == 0 || !IsMine(t)) continue;
         if(IsChainTicket(t) || IsRushTicket(t)) continue;
         if((int)PositionGetInteger(POSITION_TYPE) != s) continue;
         lots += PositionGetDouble(POSITION_VOLUME);
         if(trade.PositionClose(t)) closed++;
      }
      if(closed <= 0) continue;

      g_emergency_fired[s] = true;
      g_emergency_until[s] = now + (datetime)(EmergencyCoolMinV1 * 60);
      g_reopen_after[s]    = g_emergency_until[s];       // 复用开仓拦截：冷却期内首单/加仓都不开
      PrintFormat("【最后防线】%s侧浮亏 %.0f 已达本金 %.1f%%（%.0f）→ 整侧强平 %d 笔 %.2f 手（含深水单）；冷却 %d 分钟，双向恢复",
                  (s == SIDE_BUY ? "多" : "空"), loss, EmergencyStopEquityPctV1, line,
                  closed, lots, EmergencyCoolMinV1);
   }
}

//------------------------------------------------------------------
// 趋势启动预警器：用 M5 短周期五信号提前发现趋势启动
// ① M5 连续同向实体 ≥TwBarsM5 根   ② 近 TwDispBarsM5 根 M5 净位移 ≥TwDispAtrMult×M15ATR
// ③ M15 ATR(5)/ATR(20) ≥TwAtrExpandMult（中性，计给信号更多的一侧）
// ④ M5 EMA21 斜率连续同向          ⑤ 突破最近 TwBreakBars 根 M5 高低点
// 命中 ≥TwLevel1Count → 一级预警：禁逆势加仓（含补仓）；
// 命中 ≥TwLevel2Count → 二级预警：再禁逆势首单，面板提示「准备对冲」；
// 正式趋势确认仍由大单边判据/慢趋势闸门接管，本预警只负责抢跑。
//------------------------------------------------------------------
void ComputeTwWarn()
{
   if(!EnableTwWarn || !g_tw_on) { g_tw_level = 0; g_tw_dir = 0; g_tw_cnt = 0; return; }
   static datetime last = 0;
   if(last != 0 && TimeCurrent() - last < 5) return;      // 5 秒重算一次足够
   last = TimeCurrent();

   if(Bars(_Symbol, PERIOD_M5) < TwBreakBars + 6) return; // M5 历史不足先不算
   double atr15 = BufValue(g_h_atr_m15, 0, 0);
   if(atr15 <= 0.0) return;

   // ① M5 连续同向实体（看已收盘的 K 线，从 shift=1 往前数）
   int consec = 0, d0 = 0;
   for(int i = 1; i <= TwBarsM5 + 3; i++)
   {
      double o = iOpen(_Symbol, PERIOD_M5, i), c = iClose(_Symbol, PERIOD_M5, i);
      if(o <= 0.0 || c <= 0.0) break;
      int d = (c > o ? 1 : (c < o ? -1 : 0));
      if(d == 0) break;
      if(consec == 0) { d0 = d; consec = 1; }
      else if(d == d0) consec++;
      else break;
   }
   bool s1u = (d0 > 0 && consec >= TwBarsM5);
   bool s1d = (d0 < 0 && consec >= TwBarsM5);

   // ② M5 净位移（含当前未收盘根的实时价，反应最快）
   int    nb = MathMax(2, TwDispBarsM5);
   double c0 = iClose(_Symbol, PERIOD_M5, 0), cn = iClose(_Symbol, PERIOD_M5, nb);
   double disp = (c0 > 0.0 && cn > 0.0 ? c0 - cn : 0.0);
   bool s2u = (disp >=  TwDispAtrMult * atr15);
   bool s2d = (disp <= -TwDispAtrMult * atr15);

   // ③ M15 ATR 扩张：ATR(5) ≥ 倍数 × ATR(20)，方向中性
   double af  = BufValue(g_h_atr15_f, 0, 0);
   double asl = BufValue(g_h_atr15_s, 0, 0);
   bool   s3  = (af > 0.0 && asl > 0.0 && af >= TwAtrExpandMult * asl);
   double atr_ratio15 = (asl > 0.0 ? af / asl : 0.0);

   // ④ M5 EMA21 斜率连续两步同向
   double e1 = BufValue(g_h_ema21_m5, 0, 1), e2 = BufValue(g_h_ema21_m5, 0, 2), e3 = BufValue(g_h_ema21_m5, 0, 3);
   bool s4u = (e1 > 0.0 && e2 > 0.0 && e3 > 0.0 && e1 > e2 && e2 > e3);
   bool s4d = (e1 > 0.0 && e2 > 0.0 && e3 > 0.0 && e1 < e2 && e2 < e3);

   // ⑤ 突破最近 TwBreakBars 根 M5 高/低点（已收盘根）
   double hh = -1e9, ll = 1e9;
   for(int i = 1; i <= TwBreakBars; i++)
   {
      double h = iHigh(_Symbol, PERIOD_M5, i), l = iLow(_Symbol, PERIOD_M5, i);
      if(h > 0.0 && h > hh) hh = h;
      if(l > 0.0 && l < ll) ll = l;
   }
   bool s5u = (hh > -1e8 && Bid() > hh);
   bool s5d = (ll <  1e8 && Bid() < ll);

   int cu = (s1u ? 1 : 0) + (s2u ? 1 : 0) + (s4u ? 1 : 0) + (s5u ? 1 : 0);
   int cd = (s1d ? 1 : 0) + (s2d ? 1 : 0) + (s4d ? 1 : 0) + (s5d ? 1 : 0);
   if(s3) { if(cu > cd) cu++; else if(cd > cu) cd++; else { cu++; cd++; } }

   int dir = 0, cnt = 0;
   if(cu > cd && cu >= TwLevel1Count)      { dir = 1;  cnt = cu; }
   else if(cd > cu && cd >= TwLevel1Count) { dir = -1; cnt = cd; }
   int lvl = (cnt >= TwLevel2Count ? 2 : (cnt >= TwLevel1Count ? 1 : 0));

   if((lvl != g_tw_level || dir != g_tw_dir) && TimeCurrent() - g_tw_log_t >= 60)
   {
      g_tw_log_t = TimeCurrent();
      string names = "";
      if(dir > 0)
      {
         if(s1u) names += StringFormat("M5连%d实体 ", TwBarsM5);
         if(s2u) names += StringFormat("净位移%.1f×ATR ", disp / atr15);
         if(s3)  names += StringFormat("ATR扩张%.2f ", atr_ratio15);
         if(s4u) names += "EMA21斜率 ";
         if(s5u) names += StringFormat("破%d根高点 ", TwBreakBars);
      }
      else if(dir < 0)
      {
         if(s1d) names += StringFormat("M5连%d实体 ", TwBarsM5);
         if(s2d) names += StringFormat("净位移%.1f×ATR ", -disp / atr15);
         if(s3)  names += StringFormat("ATR扩张%.2f ", atr_ratio15);
         if(s4d) names += "EMA21斜率 ";
         if(s5d) names += StringFormat("破%d根低点 ", TwBreakBars);
      }
      if(lvl == 0)
         Print("【趋势预警】解除（信号消退，恢复原判据管辖）");
      else if(lvl == 1)
         PrintFormat("【趋势预警】一级·%s：%d 项命中（%s）→ 禁逆势加仓[%s]", (dir > 0 ? "上涨" : "下跌"), cnt, names, CtBanLogText(dir));
      else
         PrintFormat("【趋势预警】二级·%s：%d 项命中（%s）→ 禁逆势首单[%s]", (dir > 0 ? "上涨" : "下跌"), cnt, names, CtBanLogText(dir));
   }

   g_tw_level = lvl;
   g_tw_dir   = dir;
   g_tw_cnt   = cnt;
}

// 一级预警：禁逆势加仓（普通加仓与 ★补仓 都拦）
bool TwBlocksAdd(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(WideStallFree()) return false;   // v1.236：震荡期逆势放行
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   if(!CtBanActive(side)) return false;   // 面板开 或 超11笔自动启用；≤11笔自动关闭
   // v1.224 B：预警等级门槛(g_tw_level)照旧、方向改用权威 g_trend_dir。
   if(!EnableTwWarn || g_tw_level < 1 || g_trend_dir == 0) return false;
   return (DirOf(side) != g_trend_dir);
}

// 二级预警：再禁逆势首单（加仓已被一级拦住）
bool TwBlocksFirst(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(WideStallFree()) return false;   // v1.236：震荡期逆势放行
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   if(!CtBanActive(side)) return false;   // 面板开 或 超11笔自动启用；≤11笔自动关闭
   // v1.224 B：方向统一读权威 g_trend_dir，仲裁也用权威方向，避免预警方向与权威打架。
   if(!EnableTwWarn || g_tw_level < 2 || g_trend_dir == 0) return false;
   if(DirOf(side) == g_trend_dir) return false;
   // 仲裁（2026-12-04）：大单边未确认该方向时，趋势预警降级为「只禁加仓」，不禁逆势首单。
   // 大单边是 H4/H1/M15 十判据的正式确认，M5 预警只负责抢跑；多空冲突/低分时不能单方面锁死一侧。
   int bdir = 0;
   int bsc  = BigTrendScore(bdir);
   if(bsc < GuardBlockAddScoreV2 || bdir != g_trend_dir) return false;
   return true;
}

//------------------------------------------------------------------
// 趋势健康度辅助：M15 收盘价路径效率（净位移 / 总路程）
//------------------------------------------------------------------
double TH_PathEff(const int bars)
{
   double net  = MathAbs(iClose(_Symbol, PERIOD_M15, 1) - iClose(_Symbol, PERIOD_M15, 1 + bars));
   double path = 0.0;
   for(int i = 1; i <= bars; i++)
      path += MathAbs(iClose(_Symbol, PERIOD_M15, i) - iClose(_Symbol, PERIOD_M15, i + 1));
   return (path > 0.0 ? net / path : 0.0);
}

double TH_MinLow(const int from, const int to)   // shift from(近)..to(远) 的最低价
{
   double m = 0.0;
   for(int j = from; j <= to; j++)
   {
      double v = iLow(_Symbol, PERIOD_M15, j);
      if(m == 0.0 || v < m) m = v;
   }
   return m;
}

double TH_MaxHigh(const int from, const int to)  // shift from(近)..to(远) 的最高价
{
   double m = 0.0;
   for(int j = from; j <= to; j++)
   {
      double v = iHigh(_Symbol, PERIOD_M15, j);
      if(v > m) m = v;
   }
   return m;
}

//------------------------------------------------------------------
// 趋势健康度：效率 + 回撤深度 + 创新高幅度 + EMA21 斜率。
// 与 ADX/分数无关。上涨中「不断创新高、回撤越来越浅、EMA21 持续向上、效率不降」
// ——即使 ADX 不高也认为趋势仍有效 → 拦逆势开仓（专治缓慢单边里网格一路逆势加仓）。
// 反之「新高变小、回撤变深、斜率下行、效率下行」→ 趋势衰竭观察：
// 不再拦逆势（对面网格等的就是这个），同时提示趋势方暂缓追单。
// 命中 ≥ThHealthyMin 项 → 健康；衰竭项 ≥ThExhaustMin 项 → 衰竭观察。
//------------------------------------------------------------------
void ComputeTrendHealth()
{
   g_th_note = "";
   if(!EnableTrendHealth || !g_th_on) { g_th_dir = 0; g_th_state = 0; return; }

   // 保证 g_diag[12] 是本秒实时值（BigTrendScore 内部每秒缓存一次；大单边守卫关闭时也能刷新）
   {
      int bd = 0;
      BigTrendScore(bd);
   }

   // v1.224 B：评估方向统一读权威 g_trend_dir（已在 OnTick 早于本函数刷新）；慢趋势 g_slow_dir 降级为证据。
   int d = g_trend_dir;
   if(d == 0) { g_th_dir = 0; g_th_state = 0; return; }

   // v1.223 A：强直冲（≥FastNowAtrMultV2×ATR）时慢趋势/摆动点结构还停在老方向，
   // 会出现「显示上涨健康禁逆势」但实际正在急跌——慢趋势看 12 根 M15，直冲几秒就有读数。
   // 这里让趋势健康方向与实时直冲一致，并强制为「不判定」：不再拿滞后结构挡顺势补仓。
   // 只改趋势健康这一路；回撤转向/秒级急冲/分数闸等风控照常独立工作。
   if(MathAbs(g_diag[12]) >= FastNowAtrMultV2)
   {
      d = (g_diag[12] > 0.0 ? 1 : -1);
      g_th_dir = d;
      g_th_state = 0;
      g_th_note = StringFormat("实时直冲%+.1f×ATR → 不判定（方向跟快信号）", g_diag[12]);
      return;
   }

   double atr = BufValue(g_h_atr_m15, 0, 1);
   if(atr <= 0.0 || Bars(_Symbol, PERIOD_M15) < 80) { g_th_dir = 0; g_th_state = 0; return; }

   // 最近 60 根 M15 的摆动点（左右各 2 根确认的分形），最近在前
   double hi[6], lo[6]; int hidx[6], lidx[6]; int nh = 0, nl = 0;
   for(int i = 2; i <= 58 && (nh < 6 || nl < 6); i++)
   {
      double h0 = iHigh(_Symbol, PERIOD_M15, i), l0 = iLow(_Symbol, PERIOD_M15, i);
      if(nh < 6 && h0 >= iHigh(_Symbol, PERIOD_M15, i+1) && h0 >= iHigh(_Symbol, PERIOD_M15, i+2) &&
         h0 >  iHigh(_Symbol, PERIOD_M15, i-1) && h0 >  iHigh(_Symbol, PERIOD_M15, i-2))
      { hi[nh] = h0; hidx[nh] = i; nh++; }
      if(nl < 6 && l0 <= iLow(_Symbol, PERIOD_M15, i+1) && l0 <= iLow(_Symbol, PERIOD_M15, i+2) &&
         l0 <  iLow(_Symbol, PERIOD_M15, i-1) && l0 <  iLow(_Symbol, PERIOD_M15, i-2))
      { lo[nl] = l0; lidx[nl] = i; nl++; }
   }

   // EMA21 斜率（近段 vs 前段）
   double s1 = BufValue(g_h_ema21_m15, 0, 1) - BufValue(g_h_ema21_m15, 0, 1 + ThEmaSlopeBars);
   double s0 = BufValue(g_h_ema21_m15, 0, 1 + ThEmaSlopeBars) - BufValue(g_h_ema21_m15, 0, 1 + 2 * ThEmaSlopeBars);
   double eff15 = TH_PathEff(15), eff30 = TH_PathEff(30);
   // 效率地板：来回震荡（效率极低）时不判趋势，避免和状态机打架、两边都禁
   if(ThEffFloor > 0.0 && eff15 < ThEffFloor)
   {
      g_th_dir = d; g_th_state = 0;
      g_th_note = StringFormat("效率%.2f<%.2f → 按震荡处理", eff15, ThEffFloor);
      return;
   }

   int hc = 0, ec = 0;
   string note = "";
   if(d > 0)
   {
      if(nh < 2) { g_th_dir = d; g_th_state = 0; g_th_note = "上涨摆动点不足"; return; }
      double inc1  = (hi[0] - hi[1]) / atr;                                   // 最近一次创新高幅度
      double inc2  = (nh >= 3 ? (hi[1] - hi[2]) / atr : 1.0);                 // 上一次创新高幅度
      bool   fresh = (hidx[0] <= 10);                                         // 近 10 根内还在创新高
      double ret1  = (hi[0] - TH_MinLow(1, hidx[0] - 1)) / atr;               // 当前回撤深度
      double ret0  = (hi[1] - TH_MinLow(hidx[0], hidx[1] - 1)) / atr;         // 上次回撤深度
      if(fresh && inc1 >= ThNewHighMinAtr)                       hc++;        // ① 仍创新高且不乏力
      if(ret1 < ThRetraceShallowAtr)                             hc++;        // ② 回撤浅
      if(s1 > 0.0 && s1 >= s0 * 0.8)                             hc++;        // ③ EMA21 斜率向上且未衰减
      if(eff15 >= 0.35 && eff15 >= eff30 * 0.8)                  hc++;        // ④ 推进效率不降
      if(inc1 < inc2 * 0.6 || inc1 < ThNewHighMinAtr * 0.5)      ec++;        // 新高变小
      if(ret1 > ret0 + 0.15 || ret1 > ThRetraceDeepAtr)          ec++;        // 回撤变深
      if(s1 < 0.0 || s1 < s0 * 0.8)                              ec++;        // 斜率下行
      if(eff15 < eff30 * 0.8)                                    ec++;        // 效率下行
      note = StringFormat("新高%+.1fATR 回撤%.1fATR 效率%.2f", inc1, ret1, eff15);
   }
   else
   {
      if(nl < 2) { g_th_dir = d; g_th_state = 0; g_th_note = "下跌摆动点不足"; return; }
      double inc1  = (lo[1] - lo[0]) / atr;
      double inc2  = (nl >= 3 ? (lo[2] - lo[1]) / atr : 1.0);
      bool   fresh = (lidx[0] <= 10);
      double ret1  = (TH_MaxHigh(1, lidx[0] - 1) - lo[0]) / atr;
      double ret0  = (TH_MaxHigh(lidx[0], lidx[1] - 1) - lo[1]) / atr;
      if(fresh && inc1 >= ThNewHighMinAtr)                       hc++;
      if(ret1 < ThRetraceShallowAtr)                             hc++;
      if(s1 < 0.0 && s1 <= s0 * 0.8)                             hc++;
      if(eff15 >= 0.35 && eff15 >= eff30 * 0.8)                  hc++;
      if(inc1 < inc2 * 0.6 || inc1 < ThNewHighMinAtr * 0.5)      ec++;
      if(ret1 > ret0 + 0.15 || ret1 > ThRetraceDeepAtr)          ec++;
      if(s1 > 0.0 || s1 > s0 * 0.8)                              ec++;
      if(eff15 < eff30 * 0.8)                                    ec++;
      note = StringFormat("新低%+.1fATR 回撤%.1fATR 效率%.2f", inc1, ret1, eff15);
   }

   int st = 0;
   if(hc >= ThHealthyMin && hc > ec)      st = 1;
   else if(ec >= ThExhaustMin)            st = 2;
   g_th_dir = d;
   g_th_state = st;
   g_th_note = note;

   static int s_log_key = -99;                            // 状态变化才打日志，避免刷屏
   int key = d * 10 + st;
   if(key != s_log_key)
   {
      s_log_key = key;
      if(st == 1)
         PrintFormat("【趋势健康】%s趋势结构仍健康：%s → 拦逆势开仓[%s]（ADX不高也认趋势，防缓慢单边逆势加仓）",
                     (d > 0 ? "上涨" : "下跌"), note, CtBanLogText(d));
      else if(st == 2)
         PrintFormat("【趋势健康】%s趋势衰竭观察：%s → 解除逆势拦截，趋势方暂缓追单",
                     (d > 0 ? "上涨" : "下跌"), note);
   }
}

bool TrendHealthAgainst(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   // v1.226：应用户要求禁用趋势健康闸（与慢趋势闸收口后高度重叠、边际贡献≈0）。
   // ComputeTrendHealth 照常运行，g_th_dir/g_th_state/g_th_note 仅作面板证据保留。
   // 需恢复时把下面 return 删掉即可，原判定逻辑完整保留在下方。
   return false;
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   if(!CtBanActive(side)) return false;   // 面板开 或 超11笔自动启用；≤11笔自动关闭
   return (EnableTrendHealth && g_th_on && g_th_state == 1 && g_trend_dir != 0 &&
           side == (g_trend_dir > 0 ? SIDE_SELL : SIDE_BUY));
}

//------------------------------------------------------------------
// 趋势衰竭评分（5 信号分级）：回撤大 ≠ 反转，衰竭是渐进的。
// 信号（对当前趋势方向评估，近12根M15净位移 ≥ExTrendMinAtr 才有意义）：
//   ① 推进减弱：最近三次推进幅度连续下降（越推越短）
//   ② 回撤扩大：当前回撤比上一次深（越退越深）
//   ③ M15 EMA21 斜率连续 3 根下降（或 EMA 本身已走平/反向）
//   ④ M15 ADX 连续 3 根下降
//   ⑤ 结构破坏：跌破前一个有效摆动低点（上涨）/ 升破前一个有效摆动高点（下跌）
// 分级（永不直接反手开仓）：
//   ≥ExWarnMin(2)    衰竭预警——只提示；
//   ≥ExDimAddMin(3)  原趋势方向降级——禁加仓（含补仓），首单保留；
//   ≥ExRevMin(4)     解除旧趋势——再禁其首单，同时反转确认回撤门槛放宽 ExRevRelaxMult 倍。
// 旧方向只是被逐步解除权限；新方向必须由既有转向/判据机制确认后才可能开单。
//------------------------------------------------------------------
void ComputeExhaust()
{
   g_ex_note = "";
   if(!EnableTrendExhaust || !g_ex_on) { g_ex_dir = 0; g_ex_score = 0; g_ex_state = 0; return; }
   double atr = BufValue(g_h_atr_m15, 0, 1);
   if(atr <= 0.0 || Bars(_Symbol, PERIOD_M15) < 80) { g_ex_dir = 0; g_ex_score = 0; g_ex_state = 0; return; }
   double disp = iClose(_Symbol, PERIOD_M15, 1) - iClose(_Symbol, PERIOD_M15, 13);
   if(MathAbs(disp) < ExTrendMinAtr * atr) { g_ex_dir = 0; g_ex_score = 0; g_ex_state = 0; return; }
   int d = (disp > 0 ? 1 : -1);

   double hi[6], lo[6]; int hidx[6], lidx[6]; int nh = 0, nl = 0;   // 摆动点（左右各2根确认），最近在前
   for(int i = 2; i <= 58 && (nh < 6 || nl < 6); i++)
   {
      double h0 = iHigh(_Symbol, PERIOD_M15, i), l0 = iLow(_Symbol, PERIOD_M15, i);
      if(nh < 6 && h0 >= iHigh(_Symbol, PERIOD_M15, i+1) && h0 >= iHigh(_Symbol, PERIOD_M15, i+2) &&
         h0 >  iHigh(_Symbol, PERIOD_M15, i-1) && h0 >  iHigh(_Symbol, PERIOD_M15, i-2))
      { hi[nh] = h0; hidx[nh] = i; nh++; }
      if(nl < 6 && l0 <= iLow(_Symbol, PERIOD_M15, i+1) && l0 <= iLow(_Symbol, PERIOD_M15, i+2) &&
         l0 <  iLow(_Symbol, PERIOD_M15, i-1) && l0 <  iLow(_Symbol, PERIOD_M15, i-2))
      { lo[nl] = l0; lidx[nl] = i; nl++; }
   }

   // ADX 连降（④，两方向同判）
   double a1 = BufValue(g_h_adx_m15, 0, 1), a2 = BufValue(g_h_adx_m15, 0, 2),
          a3 = BufValue(g_h_adx_m15, 0, 3), a4 = BufValue(g_h_adx_m15, 0, 4);
   bool adxfall = (a1 < a2 && a2 < a3 && a3 < a4);
   // EMA21 逐根斜率
   double s1 = BufValue(g_h_ema21_m15, 0, 1) - BufValue(g_h_ema21_m15, 0, 2);
   double s2 = BufValue(g_h_ema21_m15, 0, 2) - BufValue(g_h_ema21_m15, 0, 3);
   double s3 = BufValue(g_h_ema21_m15, 0, 3) - BufValue(g_h_ema21_m15, 0, 4);

   int cnt = 0; string note = "";
   if(d > 0)
   {
      if(nh >= 4)
      {
         double i1 = (hi[0]-hi[1])/atr, i2 = (hi[1]-hi[2])/atr, i3 = (hi[2]-hi[3])/atr;
         if(i1 < i2*0.85 && i2 < i3*0.85) { cnt++; note += "推进连弱 "; }          // ①
      }
      if(nh >= 2)
      {
         double r1 = (hi[0] - TH_MinLow(1, hidx[0]-1))/atr;
         double r0 = (hi[1] - TH_MinLow(hidx[0], hidx[1]-1))/atr;
         if(r1 > r0 + 0.15) { cnt++; note += StringFormat("回撤扩大%.1f→%.1f ", r0, r1); }   // ②
      }
      if((s1 < s2 && s2 < s3) || BufValue(g_h_ema21_m15, 0, 1) < BufValue(g_h_ema21_m15, 0, 4))
      { cnt++; note += "EMA斜率降 "; }                                              // ③
      if(adxfall) { cnt++; note += "ADX连降 "; }                                    // ④
      if(nl >= 1 && Bid() < lo[0]) { cnt++; note += StringFormat("破前低%.2f ", lo[0]); }  // ⑤
   }
   else
   {
      if(nl >= 4)
      {
         double i1 = (lo[1]-lo[0])/atr, i2 = (lo[2]-lo[1])/atr, i3 = (lo[3]-lo[2])/atr;
         if(i1 < i2*0.85 && i2 < i3*0.85) { cnt++; note += "推进连弱 "; }
      }
      if(nl >= 2)
      {
         double r1 = (TH_MaxHigh(1, lidx[0]-1) - lo[0])/atr;
         double r0 = (TH_MaxHigh(lidx[0], lidx[1]-1) - lo[1])/atr;
         if(r1 > r0 + 0.15) { cnt++; note += StringFormat("回撤扩大%.1f→%.1f ", r0, r1); }
      }
      if((s1 > s2 && s2 > s3) || BufValue(g_h_ema21_m15, 0, 1) > BufValue(g_h_ema21_m15, 0, 4))
      { cnt++; note += "EMA斜率降 "; }
      if(adxfall) { cnt++; note += "ADX连降 "; }
      if(nh >= 1 && Bid() > hi[0]) { cnt++; note += StringFormat("破前高%.2f ", hi[0]); }
   }

   int st = 0;
   if(cnt >= ExWarnMin)   st = 1;
   if(cnt >= ExDimAddMin) st = 2;
   if(cnt >= ExRevMin)    st = 3;
   g_ex_dir = d; g_ex_score = MathMin(cnt, 5); g_ex_state = st; g_ex_note = note;

   static int s_prev = -1;                              // 分级变化才打日志
   if(st != s_prev)
   {
      if(st > 0)
         PrintFormat("【趋势衰竭】%s %d/5 分 · %s：%s",
                     (d > 0 ? "上涨" : "下跌"), cnt,
                     (st == 1 ? "衰竭预警" : (st == 2 ? "原趋势禁加仓" : "解除旧趋势·反转确认门槛放宽")),
                     note);
      else if(s_prev > 0)
         Print("【趋势衰竭】信号消退，评分归 0，权限恢复");
      s_prev = st;
   }
}

bool ExBlocksAdd(const int side)     // 衰竭≥3：原趋势方向禁加仓（含补仓）
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(WideStallFree()) return false;   // v1.236：震荡期逆势放行
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   return (EnableTrendExhaust && g_ex_on && g_ex_state >= 2 && g_ex_dir != 0 &&
           side == (g_ex_dir > 0 ? SIDE_BUY : SIDE_SELL));
}

bool ExBlocksFirst(const int side)   // v1.226：已禁用（原衰竭≥4解旧趋势、首单也停）
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   // v1.226：应用户要求禁用衰竭首单闸——它被状态机 S4（g_ex_state>=2→st=4，同侧同门控）完全覆盖，属重复拦单。
   // ExBlocksAdd（衰竭加仓闸）、ComputeExhaust（喂状态机S4/反转门槛）、面板证据全部照常保留。
   // 需恢复时把下面 return 删掉即可，原判定逻辑完整保留在下方。
   return false;
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   if(!CtBanActive(side)) return false;   // 面板开 或 超11笔自动启用；≤11笔自动关闭
   return (EnableTrendExhaust && g_ex_on && g_ex_state >= 3 && g_ex_dir != 0 &&
           side == (g_ex_dir > 0 ? SIDE_BUY : SIDE_SELL));
}

//------------------------------------------------------------------
// 五级趋势状态机：把分数/预警器/慢趋势/衰竭评分统一成一个状态，
// 每级只做该级该做的事；晋升即时、降级需连续 TsmDemoteSec 秒（防抖）。
//   S0 正常震荡：双向正常交易
//   S1 趋势预警：停止扩大逆势风险——逆势补仓停（降低权限而非全禁；v1.243 间隔放大已删）
//   S2 趋势形成：禁逆势加仓/首单（既有判据链），开始对冲评估（只评估不下单）
//   S3 强单边：顺势侧独立限额（最大手数/最大笔数），接近上限限速；逆势最差持仓减仓评估
//   S4 趋势衰竭/反转：旧趋势方向停止追单（首单+加仓全停），检查对冲，等待新方向确认
// 方向来源：衰竭评分（S4 优先）> 大单边判据 > 慢趋势 > 二级预警器。
//------------------------------------------------------------------
void ComputeTsm()
{
   if(!EnableTrendState || !g_tsm_on) { g_tsm_state = 0; g_tsm_dir = 0; g_tsm_lower_from = 0; return; }
   // v1.224 B：状态机方向统一读权威 g_trend_dir；原先 g_sc_dir/g_slow_dir/g_tw_dir 三选一
   // 会在快信号与慢结构分裂时定错方向（截图现场）。状态分级阈值(sc/g_tw_level/g_slow_dir)保持不动。
   // v1.225 P0：晋升/降级两条路径统一写 g_tsm_dir = d，杜绝「等级在、方向空/旧」的下游闸放假。
   // 方向不缺值由 v1.225 P2 的 g_trend_last_dir 横盘兜底保证；升 S2 的门槛仍用 g_slow_dir 证据，不放宽。
   int sc = g_sc_val;
   int d = g_trend_dir;

   int st = 0;
   if(g_ex_state >= 2 && g_ex_dir != 0)      { st = 4; d = g_ex_dir; }              // 衰竭：旧趋势进入退出流程（旧方向语义保留，不并入权威）
   else if(HaltActive() || sc >= GuardStopAllScoreV4)           st = 3;
   else if(sc >= GuardBlockFirstScoreV2 || g_tw_level >= 2 || g_slow_dir != 0)  st = 2;
   else if(sc >= GuardBlockAddScoreV2 || g_tw_level >= 1)       st = 1;

   // 晋升即时；降级需连续 TsmDemoteSec 秒低于当前状态
   datetime now = TimeCurrent();
   int old_st = g_tsm_state, old_dir = g_tsm_dir;
   if(st >= g_tsm_state)
   {
      g_tsm_lower_from = 0;
      g_tsm_state = st;
      g_tsm_dir = d;                                                                // v1.225 P0：与降级路径一致
   }
   else
   {
      if(g_tsm_lower_from == 0) g_tsm_lower_from = now;
      if(now - g_tsm_lower_from >= TsmDemoteSec) { g_tsm_state = st; g_tsm_dir = d; g_tsm_lower_from = 0; }
   }

   if(g_tsm_state != old_st || g_tsm_dir != old_dir)
   {
      static string names[5] = {"S0 正常震荡", "S1 趋势预警", "S2 趋势形成", "S3 强单边", "S4 趋势衰竭/反转"};
      string act = "";
      if(g_tsm_state == 1)      act = "逆势降低权限：逆势补仓停（间隔放大已删）";
      else if(g_tsm_state == 2) act = "禁逆势加仓/首单；开始对冲评估（只评估不下单）";
      else if(g_tsm_state == 3) act = StringFormat("顺势限额：手数≤%.2f·笔数≤%d；逆势减仓评估",
                                                    TsmTrendMaxLotsV2, TsmTrendMaxCount);
      else if(g_tsm_state == 4) act = "旧趋势方向停止追单（首单+加仓全停）；等待新方向确认";
      else                      act = "双向正常交易";
      PrintFormat("【趋势状态机】%s%s → %s",
                  names[g_tsm_state], (g_tsm_dir != 0 ? (g_tsm_dir > 0 ? "·上涨" : "·下跌") : ""), act);
      // S2/S3 进入时给一次对冲/减仓评估快照（只报数，不下单）
      if(g_tsm_state >= 2 && g_tsm_dir != 0)
      {
         int ct = (g_tsm_dir > 0 ? SIDE_SELL : SIDE_BUY);          // 逆势侧
         int td = (g_tsm_dir > 0 ? SIDE_BUY  : SIDE_SELL);         // 顺势侧
         PrintFormat("   └ 评估：逆势(%s) %d笔 %.2f手 浮亏%+.2f｜顺势 %d笔 %.2f手 浮盈%+.2f｜净敞口 %+.2f 手",
                     (ct == SIDE_BUY ? "多" : "空"),
                     CountPositions(ct), SideLots(ct), SideProfitMoney(ct),
                     CountPositions(td), SideLots(td), SideProfitMoney(td),
                     SideLots(td) - SideLots(ct));
      }
   }
}

string TsmStateName()
{
   if(g_tsm_state == 1) return "趋势预警";
   if(g_tsm_state == 2) return "趋势形成";
   if(g_tsm_state == 3) return "强单边";
   if(g_tsm_state == 4) return "衰竭/反转";
   return "正常震荡";
}

bool TsmIsTrendSide(const int side)
{
   return (g_tsm_dir != 0 && side == (g_tsm_dir > 0 ? SIDE_BUY : SIDE_SELL));
}

// S4：旧趋势方向停止追单——首单和加仓都停，等待新方向确认（不自动反手）
bool TsmBlocksOldDir(const int side)
{
   if(UniForceActive(side)) return false;   // v1.257 强制解除期：该侧逆势闸让行
   if(WideStallFree()) return false;   // v1.236：震荡期逆势放行
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   if(!CtBanActive(side)) return false;   // 面板开 或 超11笔自动启用；≤11笔自动关闭
   return (EnableTrendState && g_tsm_state >= 4 && TsmIsTrendSide(side));
}

// S3：顺势侧触顶（最大手数/最大笔数）→ 首单和加仓都停
bool TsmTrendCapBlock(const int side)
{
   if(!EnableTrendState || g_tsm_state < 3 || !TsmIsTrendSide(side)) return false;
   if(TsmTrendMaxLotsV2 > 0 && SideLots(side) >= TsmTrendMaxLotsV2 - 0.0001) return true;
   if(TsmTrendMaxCount > 0 && CountPositions(side) >= TsmTrendMaxCount) return true;
   return false;
}

// S1 起：逆势补仓停（降低逆势风险的第一步）
bool TsmCtBlocked(const int side)
{
   if(InFreePass(side)) return false;   // 放行期：该侧未超 11 笔
   if(!CtBanActive(side)) return false;   // 面板开 或 超11笔自动启用；≤11笔自动关闭
   return (EnableTrendState && g_tsm_state >= 1 && g_tsm_dir != 0 && !TsmIsTrendSide(side));
}

bool ComboBlocksOpen(const int side)
{
   if(!EnableComboGuardV2) return false;
   datetime now = TimeCurrent();
   if(g_combo_day_stop > 0 && now < g_combo_day_stop) return true;     // 日熔断：当日停开
   if(g_combo_vol_until > 0 && now < g_combo_vol_until) return true;    // 波动异常：禁开新仓
   if(g_combo_side_lock[side] > 0 && now < g_combo_side_lock[side]) return true;  // 单侧回撤/反转砍仓封锁
   return false;
}

//------------------------------------------------------------------
// v1.303 分数独立硬闸：分数≥ScoreBlockPtsV3(=6，v1.322从7降) 且权威方向明确、该侧为逆势侧 → 拦首单+加仓。
//   与现有逆势闸的关键区别：不经过 WideStallFree() 裸奔总闸——分数到线直接拦。
//   ——分数<7 完全裸奔；分数≥7 只拦逆势侧，顺势侧照常。
//   ——面板「停X单·放」强制放行期(UniForceActive)让行，尊重用户手动干预。
//   ——v1.303原设计：实时升分封顶6到不了7；v1.314起封顶解到8，强实时信号(≥4×ATR)也能升到7/8提前触发本闸与大行情止损。
//------------------------------------------------------------------
bool ScoreBlockHard(const int side)
{
   if(!EnableScoreBlockV2) return false;
   if(ScoreBlockPtsV3 <= 0.0) return false;
   if(UniForceActive(side)) return false;              // 强制放行期让行
   int dir = 0;
   int sc  = BigTrendScore(dir);                       // 权威方向+分数（含实时升分）
   if(dir == 0) return false;                          // 方向未明确不拦
   if(DirOf(side) == dir) return false;                // 顺势侧不拦
   if(sc < (int)MathCeil(ScoreBlockPtsV3)) return false;
   static datetime sb_log = 0;
   if(TimeCurrent() - sb_log >= 30)
   {
      sb_log = TimeCurrent();
      PrintFormat("【分数硬闸】停%s首单+加仓：单边%s %d/10分（≥%.0f，绕过裸奔总闸；分数回落或点强制放行可解）",
                  (side == SIDE_BUY ? "多" : "空"), (dir > 0 ? "上涨" : "下跌"), sc, ScoreBlockPtsV3);
   }
   return true;
}

//------------------------------------------------------------------
// v1.310 大行情止损：分数≥BigTrendStopScoreV2 且方向明确，持续 BigTrendStopSecV1 秒 →
//   v1.318：只市价平掉逆势侧（顺势侧保留），随后停开；恢复不再只靠切日——
//   最短冷却 StopResumeCoolSecV1(默认2小时)满、且分数回落到≤StopResumeScoreV1(默认5)持续
//   StopResumeHoldSecV1(默认30秒)即提前恢复开仓；切日仍作兜底；开关关=退回旧切日恢复+旧双侧平的逻辑另需改回。
//   与 v1.303 分数硬闸区别：那道只拦逆势侧开单（7分），这道触发后平逆势仓+全停开单。
//   独立于 WideStallFree 裸奔总闸；不读 UniForceActive——强制放行按钮不能解除本止损。
//   横盘 dir=0 不触发；方向变了重新计时；停开期内不再重复计时/平仓。
//------------------------------------------------------------------
bool BigTrendStopBlocks()
{
   return (g_bigstop_until > 0 && TimeCurrent() < g_bigstop_until);
}

// v1.318 统一清理大行情止损的停开状态（切日兜底解除 / 按行情提前恢复 / OnInit 三处共用）
void BigTrendStopClear()
{
   g_bigstop_until    = 0;
   g_bigstop_day      = 0;
   g_bigstop_since    = 0;
   g_bigstop_dir      = 0;
   g_bigstop_show_dir = 0;
   g_bigstop_trig     = 0;
   g_bigstop_resume   = 0;
}

void BigTrendStopGuard()
{
   // v1.325：强平保护全关，平逆势闸由参数独立关死（按钮已撤）
   if(!EnableBigTrendStopV4) return;
   datetime now = TimeCurrent();

   // 北京时间切日编号 + 当日切日的服务器时间戳（复用 v1.267 日熔断口径）
   long   off  = (long)TimeLocal() - (long)now;
   long   bjn  = (long)now + off + (long)RushDayShiftHours * 3600;
   int    day  = TodayCutDay((datetime)bjn);

   // === 停开期内 ===
   if(g_bigstop_until > 0)
   {
      // 切日兜底：过了切日无条件恢复（防趋势持续多日时永不复开；新模式关掉时这也成为唯一恢复途径）
      if(now >= g_bigstop_until)
      {
         BigTrendStopClear();
         Print("【大行情止损】已过切日 → 解除当日停开，恢复开单");
         return;
      }
      // v1.318 按行情提前恢复：最短冷却已满 + 分数回落到阈值以下持续确认
      if(EnableStopResumeByMarketV1 && g_bigstop_trig > 0 &&
         now - g_bigstop_trig >= (datetime)StopResumeCoolSecV1)
      {
         int rdir = 0;
         int rsc  = BigTrendScore(rdir);              // 每秒缓存，停开期内调用零额外开销
         if(rdir == 0 || rsc <= (int)MathCeil(StopResumeScoreV1))
         {
            if(g_bigstop_resume == 0) g_bigstop_resume = now;
            if(now - g_bigstop_resume >= (datetime)StopResumeHoldSecV1)
            {
               BigTrendStopClear();
               PrintFormat("【大行情止损】冷却%d秒已满且分数回落至%d/10≤%.0f持续%d秒 → 行情平稳，提前恢复开仓（切日兜底仍有效）",
                           StopResumeCoolSecV1, rsc, StopResumeScoreV1, StopResumeHoldSecV1);
               return;
            }
         }
         else g_bigstop_resume = 0;                   // 分数又升回去 → 重置恢复确认
      }
      return;                                         // 仍停开：维持封锁，不再计时、不再平仓
   }

   int dir = 0;
   int sc  = BigTrendScore(dir);                 // 权威方向+分数（含实时升分；横盘清0）
   if(dir == 0 || sc < (int)MathCeil(BigTrendStopScoreV2))
   {
      g_bigstop_since = 0;
      g_bigstop_dir   = 0;
      return;
   }
   if(g_bigstop_since == 0 || g_bigstop_dir != dir)
   {
      g_bigstop_since = now;                      // 起算/方向变了重置计时
      g_bigstop_dir   = dir;
      return;
   }
   if(now - g_bigstop_since < (datetime)BigTrendStopSecV1) return;   // 持续确认未够，防抖

   // 分数持续达标 → 多空全平 + 停开到下一切日（v1.318：切日仅作兜底，正常按行情提前恢复）
   long cutBJ = (long)(day + 1) * 86400 + (long)TodayCutHour * 3600;
   datetime cutSrv = (datetime)(cutBJ - off - (long)RushDayShiftHours * 3600);
   if(cutSrv <= now) cutSrv = now + 1;
   g_bigstop_until = cutSrv;
   g_bigstop_day   = day;
   g_bigstop_since = 0;
   g_bigstop_dir   = 0;
   g_bigstop_show_dir = dir;   // v1.317 保存触发方向快照供面板显示
   g_bigstop_trig     = now;   // v1.318 记触发时刻，用于最短冷却计时
   g_bigstop_resume   = 0;     // v1.318 恢复确认重新开始
   int advSide = (dir > 0 ? SIDE_SELL : SIDE_BUY);   // v1.318 只平逆势侧：预测涨→平空、预测跌→平多；顺势侧保留
   PrintFormat("【大行情止损】单边%s %d/10分持续%d秒（≥%.0f）→ 只平逆势%s（顺势保留）+停开（最短%d秒且分数≤%.0f持续%d秒可提前恢复；切日 %s 兜底；强制放行不可解）",
               (dir > 0 ? "上涨" : "下跌"), sc, BigTrendStopSecV1, BigTrendStopScoreV2,
               (dir > 0 ? "空" : "多"), StopResumeCoolSecV1, StopResumeScoreV1, StopResumeHoldSecV1, TimeToString(cutSrv));
   CloseSide(advSide, "大行情止损");
}

bool CanOpenNew(const int side, const bool l2first = false)
{
   if(g_paused) return false;

   // v1.336 单笔达线停开：该侧出现单笔≥LotStopLotV1手 → 该侧首单+加仓全停，到该侧网格清仓才恢复。
   //   只拦网格开单；★锁单走 OpenLockPosition 独立出口，不经过这里，故反向锁仓不受影响。
   if(g_stop_lot[side]) return false;

   // v1.370 账户快照闸：账户已有任意★锁 → 冻结所有网格新单（无内存状态，账户是唯一真相源）
   //   ★锁单走 OpenLockPosition 独立出口，本轮20笔照常开满；锁定后两侧网格都不再新增，杜绝第二组。
   if(HasAnyLock())
   {
      static datetime freeze_log = 0;
      if(TimeCurrent() - freeze_log >= 30)
      {
         freeze_log = TimeCurrent();
         LockSnap _fk = GetLockSnap();
         Diag352(StringFormat("GRIDFREEZE side=%s lockside=%d buy=%d sell=%d",
                              (side == SIDE_BUY ? "多" : "空"), _fk.side, _fk.buyCnt, _fk.sellCnt));
         PrintFormat("【★锁冻结网格 v1.370】账户已有%s★锁组(%d笔)，所有网格新单冻结（只留被套网格+一组★锁）",
                     (_fk.side == SIDE_BUY ? "多" : "空"), _fk.buyCnt + _fk.sellCnt);
      }
      return false;
   }

   // v1.321 最后防线冷却期：强平后该侧首单+加仓一律不开（双向恢复指另一侧不受影响）
   if(EnableEmergencyStopV2 && g_emergency_until[side] > TimeCurrent()) return false;

   // v1.310 大行情止损：停开期内首单+加仓一律不开（全平后防立刻重开）
   if(BigTrendStopBlocks()) return false;

   // v1.303 分数独立硬闸：放在所有闸最前面、且不读 WideStallFree——裸奔框架下分数≥7仍拦逆势侧。
   if(ScoreBlockHard(side)) return false;

   // v1.267 组合止损栈硬闸：日熔断/波动异常/单侧封锁 → 首单+加仓一律不开（顺势链/追势单另在各自入口拦）
   if(ComboBlocksOpen(side)) return false;

   // v1.259 统一停侧硬闸：停单按钮亮红(g_uni_off)=该侧逆势被拦 → 首单+加仓一律不开。
   //   g_uni_off 由 EvalUniSide 汇总所有逆势闸实时刷新；强制放行期(点「停X单·放」)豁免。
   //   这解决 v1.257 遗留问题：原按钮只是状态灯、下单链从不读它 → 出现"按钮红着却开新单"。
   if(EnableUniSideV1 && g_uni_off[side] && !UniForceActive(side))
   {
      static datetime uni_log = 0;
      if(TimeCurrent() - uni_log >= 30)
      {
         uni_log = TimeCurrent();
         PrintFormat("【统一停侧·硬闸】停%s新单（首单+加仓）：按钮亮红[%s]；点「停%s单·放」可强制放行 %d 分钟",
                     (side == SIDE_BUY ? "多" : "空"), g_uni_why[side],
                     (side == SIDE_BUY ? "多" : "空"), UniForceOpenMinV1);
      }
      return false;
   }

   // v1.215：超线侧减到0笔后的重开冷却——首单/加仓都走这里，冷却期内该侧一律不开（解锁额度也不豁免，防刚砍就重开又套）
   if(g_trim_flat_until[side] > TimeCurrent()) return false;

   // 算法交易总开关（MT5 工具栏的「算法交易」按钮）：关着时所有下单都会被拒 ret=10027，
   // 且每笔都打一条日志 → 刷屏。这里提前拦下并提示，日志一分钟最多一条。
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
   {
      static datetime last_noalgo = 0;
      if(TimeCurrent() - last_noalgo >= 60)
      {
         last_noalgo = TimeCurrent();
         Print("【算法交易未开启】MT5 工具栏「算法交易」按钮是灰的，下单会被拒（ret=10027）。点绿后会自动恢复，不需重挂 EA");
      }
      return false;
   }
   // v1.201：一层/二层统一走全套趋势闸（去掉 l2first 豁免）；只停逆势侧，顺势照常
   if(AutoSideOff(side)) return false;                    // v1.255 自动停侧：单边≥3分停该侧（首单+加仓一起拦）
   if(HaltBlocksSide(side)) return false;                 // 大单边急停/逆势硬锁
   // v1.254：首单分数闸——趋势有苗头(≥GuardBlockFirstScoreV2=5)且方向逆着该侧 → 首单也不开。
   // 原状态机 S4 要超11笔才拦首单太晚；这条直接按分数拦，贴合「有单边意思就拦、首单+加仓一起拦」。
   {
      int fdir = 0;
      int fsc  = BigTrendScore(fdir);
      if(EnableFirstScoreBlockV1 && !UniForceActive(side) && EnableBigTrendGuard && fdir != 0 && DirOf(side) != fdir && fsc >= GuardBlockFirstScoreV2)
      {
         static datetime first_log = 0;
         if(TimeCurrent() - first_log >= 60)
         {
            first_log = TimeCurrent();
            PrintFormat("【守卫·首单】停%s首单：单边%s %d/10 分（有单边意思，首单也不开）",
                        (side == SIDE_BUY ? "多" : "空"), (fdir > 0 ? "上涨" : "下跌"), fsc);
         }
         return false;
      }
   }
   if(SlowTrendAgainst(side)) return false;               // 慢趋势：累计位移大、效率低 → 不逆势
   if(TrendHealthAgainst(side)) return false;             // 趋势健康度：结构健康 → 不逆势
   if(ExBlocksFirst(side)) return false;                  // 趋势衰竭≥4：解除旧趋势，首单也停
   if(TsmBlocksOldDir(side)) return false;                // 状态机S4：旧趋势方向停止追单
   if(TsmTrendCapBlock(side)) return false;               // 状态机S3：顺势侧触顶
   if(TwBlocksFirst(side)) return false;                  // 趋势二级预警：禁逆势首单

   // 守卫依赖的 H1/H4/M15 历史：不足时先主动请求补数据（CopyRates 会触发终端后台下载），
   // 只有「真不够判断」才拦；介于软硬阈值之间时降级放行（新终端补历史期间也能正常跑）。
   int b15 = Bars(_Symbol, PERIOD_M15);
   int b1  = Bars(_Symbol, PERIOD_H1);
   int b4  = Bars(_Symbol, PERIOD_H4);
   if(b15 < 300 || b1 < 300 || b4 < 100)
   {
      static datetime last_req = 0;
      if(TimeCurrent() - last_req >= 15)
      {
         last_req = TimeCurrent();
         MqlRates rr[];
         CopyRates(_Symbol, PERIOD_M15, 0, 300, rr);   // 主动触发历史下载
         CopyRates(_Symbol, PERIOD_H1,  0, 300, rr);
         CopyRates(_Symbol, PERIOD_H4,  0, 100, rr);
      }
   }
   // 硬阈值：低于此值判据会严重失真 → 仍不开新单
   if(!l2first && (b15 < 60 || b1 < 60 || b4 < 20))
   {
      static datetime last_dw = 0;
      if(TimeCurrent() - last_dw >= 60)
      {
         last_dw = TimeCurrent();
         PrintFormat("【数据不足·暂停开单】M15 %d 根 / H1 %d 根 / H4 %d 根（硬性下限 60/60/20），历史正在补，先不开新单", b15, b1, b4);
      }
      return false;
   }
   // 软阈值：够用但未达理想 → 降级放行，提示一次
   if(!l2first && (b15 < 300 || b1 < 300 || b4 < 100))
   {
      static datetime last_dw2 = 0;
      if(TimeCurrent() - last_dw2 >= 300)
      {
         last_dw2 = TimeCurrent();
         PrintFormat("【数据不足·降级运行】M15 %d / H1 %d / H4 %d 根（理想 300/300/100），守卫按现有数据判断，后台正在补历史", b15, b1, b4);
      }
   }
   if(!l2first && !InTimeWindow()) return false;   // 二层首单不受交易时段限制
   if(!l2first && MaxSpreadPoints > 0.0 && SpreadPoints() > MaxSpreadPoints) return false;   // 二层首单不限点差
   if(!l2first && MaxSpreadToTpRatio > 0.0)
   {
      // 用了自适应后的基准止盈来比，别跟着层数递减（否则层数一多就全停）
      double tp_base = InitialTpPoints;
      if(TpUseAtrAdapt) tp_base *= AtrAdaptMult();   // 口径与止盈一致：不放大时不乘 ATR
      if(tp_base > 0.0 && SpreadPoints() >= tp_base * MaxSpreadToTpRatio) return false;
   }
   if(MaxTotalLossMoney > 0.0 && TotalFloatingAllMoney() <= -MaxTotalLossMoney) return false;
   return true;
}

// 下单前保证金校验：可用保证金不足则跳过（留 20% 缓冲），避免一路刷 "no money"
bool MarginOK(const int side, const double lots)
{
   double price = (side == SIDE_BUY) ? Ask() : Bid();
   if(price <= 0.0) return false;

   double need = 0.0;
   ENUM_ORDER_TYPE type = (side == SIDE_BUY) ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   // v1.274 安全修复：保证金计算失败一律 Fail-Closed（禁止开仓），不再默认放行。
   // 旧逻辑 return true 会在 OrderCalcMargin 异常时裸开仓，是明确风控漏洞。
   if(!OrderCalcMargin(type, _Symbol, lots, price, need))
   {
      static datetime last_err = 0;
      if(TimeCurrent() - last_err >= 60)
      {
         last_err = TimeCurrent();
         int err = GetLastError();
         PrintFormat("【保证金·安全】%s %.2f 手保证金计算失败(err=%d)，按 Fail-Closed 禁止本次开仓",
                     (side == SIDE_BUY ? "多" : "空"), lots, err);
      }
      ResetLastError();
      return false;
   }

   double free_margin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(need > free_margin * 0.80)
   {
      static datetime last_warn = 0;
      if(TimeCurrent() - last_warn >= 60)
      {
         last_warn = TimeCurrent();
         PrintFormat("【保证金】%s %.2f 手需 %.0f，可用 %.0f（保留20%%缓冲），本次跳过",
                     (side == SIDE_BUY ? "多" : "空"), lots, need, free_margin);
      }
      return false;
   }
   return true;
}

//------------------------------------------------------------------
// 首单被 CanOpenNew 拦下时，给出「具体是哪一道闸」——避免笼统文案查不出原因。
// 顺序与 CanOpenNew 完全一致，只读不改状态。
//------------------------------------------------------------------
string CanOpenDetail(const int side, const bool l2first)
{
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
      return "算法交易未开（工具栏点绿 / Ctrl+E）";
   // v1.201：趋势闸一层/二层统一（去掉 l2first 豁免）；数据/时段/点差底线仍保留二层豁免，与 CanOpenNew 同口径
   if(AutoSideOff(side))
      return StringFormat("单边≥%d分自动停该侧", AutoSideOffScoreV1);
   if(HaltBlocksSide(side))
      return StringFormat("大单边停该侧（%s）", (g_halt_dir > 0 ? "单边上涨→停空" : "单边下跌→停多"));
   if(SlowTrendAgainst(side))       return "慢趋势禁逆势";
   if(TrendHealthAgainst(side))     return "趋势健康禁逆势";
   if(ExBlocksFirst(side))          return "趋势衰竭禁该向首单";
   if(TsmBlocksOldDir(side))        return "状态机S4禁追旧向";
   if(TsmTrendCapBlock(side))       return "顺势限额触顶（手数/笔数）";
   if(TwBlocksFirst(side))
      return StringFormat("趋势预警二级 %d/%d 权威%s（大单边已同向确认）", g_tw_cnt, TwLevel2Count,
                          (g_trend_dir > 0 ? "涨" : "跌"));
   int b15 = Bars(_Symbol, PERIOD_M15), b1 = Bars(_Symbol, PERIOD_H1), b4 = Bars(_Symbol, PERIOD_H4);
   if(!l2first && (b15 < 60 || b1 < 60 || b4 < 20))
      return StringFormat("历史K线不足 M15 %d / H1 %d / H4 %d（下限 60/60/20）", b15, b1, b4);
   if(!l2first && !InTimeWindow())              return "非交易时段";
   if(!l2first && MaxSpreadPoints > 0.0 && SpreadPoints() > MaxSpreadPoints)
      return StringFormat("点差 %.0f > 上限 %.0f", SpreadPoints(), MaxSpreadPoints);
   if(!l2first && MaxSpreadToTpRatio > 0.0)
   {
      double tp_base = InitialTpPoints;
      if(TpUseAtrAdapt) tp_base *= AtrAdaptMult();
      if(tp_base > 0.0 && SpreadPoints() >= tp_base * MaxSpreadToTpRatio)
         return StringFormat("点差 %.0f ≥ 止盈 %.0f×%.2f = %.0f 点（摩擦太大，等点差回落）",
                             SpreadPoints(), tp_base, MaxSpreadToTpRatio, tp_base * MaxSpreadToTpRatio);
   }
   if(MaxTotalLossMoney > 0.0 && TotalFloatingAllMoney() <= -MaxTotalLossMoney)
      return StringFormat("总浮亏(含深水) %.0f 触上限 %.0f", TotalFloatingAllMoney(), -MaxTotalLossMoney);
   return "未知原因";
}

//==================================================================
// 单边管理
//==================================================================
void TryOpenFirst(const int side)
{
   // 空仓却开不出首单时的原因诊断：30 秒最多一条，免得刷屏
   static datetime s_last_diag[2] = {0, 0};
   string why = "";
   if(g_side_off[side])                          why = "该侧被「停多单/停空单」按钮停了（面板有红字，再点一次解除）";
   else if(AutoSideOff(side))                    why = StringFormat("单边≥%d分自动停该侧（面板按钮亮红，分数回落自动恢复）", AutoSideOffScoreV1);
   else if(g_paused)                             why = "面板「暂停开单」处于暂停状态";
   else if(g_trim_flat_until[side] > TimeCurrent())
                                                 why = StringFormat("超线清仓后重开冷却还剩 %d 分钟（TrimFlatReopenMin）",
                                                                    (int)MathCeil((g_trim_flat_until[side] - TimeCurrent()) / 60.0));
   // v1.201：删除二层 M5 动量预测诊断；一层/二层统一走全套趋势闸（去掉 g_l2_on 豁免）
   else if(TimeCurrent() < g_reopen_after[side]) why = StringFormat("平仓后重开冷却还剩 %d 秒（ReopenDelaySeconds）",
                                                                   (int)(g_reopen_after[side] - TimeCurrent()));
   else if(g_lock_until[side] > TimeCurrent())   why = StringFormat("大单边强平封锁还剩 %d 分钟",
                                                                   (int)MathCeil((g_lock_until[side] - TimeCurrent()) / 60.0));
   // 秒级强急冲（1.2×ATR 门槛，比加仓的 0.8 严格）：单边刚起头时不逆势开第一单
   // v1.218 C：去掉 !InFreePass——放行期也拦逆势首单（FastBurstAgainst 内部已判顺势不拦，不误伤顺势侧）
   else if(FastBurstAgainst(side, FastBurstStopMultV2))
                                                 why = StringFormat("近 %d 秒急%s %.1f×ATR，暂缓逆势首单",
                                                                   FastBurstSec, (g_burst_dir > 0 ? "涨" : "跌"), MathAbs(g_burst));
   else if(SlowTrendAgainst(side))
                                                 why = StringFormat("慢趋势闸门：权威方向%s → 不逆势开仓（M15 证据 净%s %.1f×ATR）",
                                                                   (g_trend_dir > 0 ? "涨" : "跌"),
                                                                   (g_slow_dir > 0 ? "涨" : "跌"), g_slow_disp);
   else if(TrendHealthAgainst(side))
                                                 why = StringFormat("趋势健康度：权威方向%s 结构仍健康（%s）→ 不逆势开仓",
                                                                   (g_trend_dir > 0 ? "上涨" : "下跌"), g_th_note);
   else if(TwBlocksFirst(side))
                                                 why = StringFormat("趋势预警二级：%d/%d 权威%s → 禁逆势首单（准备对冲）",
                                                                   g_tw_cnt, TwLevel2Count, (g_trend_dir > 0 ? "涨" : "跌"));
   else if(!InFreePass(side) && EnableChaseGuard && g_burst_dir == DirOf(side) && MathAbs(g_burst) >= ChaseBurstAtr)
                                                 why = StringFormat("近 %d 秒同向已%s %.1f×ATR，追高风险 → 等回撤再开",
                                                                   FastBurstSec, (g_burst_dir > 0 ? "涨" : "跌"), MathAbs(g_burst));
   else if(!CanOpenNew(side, g_l2_on))            why = "CanOpenNew 拦截：" + CanOpenDetail(side, g_l2_on);

   if(why != "")
   {
      if(TimeCurrent() - s_last_diag[side] >= 30)
      {
         s_last_diag[side] = TimeCurrent();
         PrintFormat("【首单·等待】%s %s", (side == SIDE_BUY ? "多单" : "空单"), why);
      }
      return;
   }

   double lots = NextLot(side, 0, GL());      // 取阶梯第 1 档（受单边手数上限约束）
   if(lots <= 0.0) lots = NormalizeLots(InitialLots);
   if(lots <= 0.0) return;
   double cap0 = (side == SIDE_BUY ? g_cap_side[0] : g_cap_side[1]);
   if(cap0 > 0.0 && SideLots(side) + lots > cap0 + 1e-8) return;
   if(!MarginOK(side, lots)) return;

   string tag_first = StringFormat("%s%s首单", (g_l2_on ? "第二层" : "第一层"),
                                    (side == SIDE_BUY ? "多" : "空"));
   if(OpenPosition(side, lots, tag_first))
      UpdateSideTP(side);
}

void ManageSide(const int side)
{
   int count     = CountL(side, GL());      // 网格阶梯笔数：二层开=只数二层（从第一档重爬）；关=全部
   int count_all = CountPositions(side);    // 全部持仓（安全上限用）

   if(count_all == 0 || (g_l2_on && count == 0))   // 二层开且二层空仓 → 直接开二层首单（一层持仓不挡）
   {
      TryOpenFirst(side);
      return;
   }

   // 1) 维护统一止盈线（均价变化就重挂）
   UpdateSideTP(side);

   // 2) 防火墙：均价已达标但 TP 没成交（滑点/拒挂）→ 分层市价落袋
   // 逐单模式下整侧均价达标会提前平掉还没到自身目标的小单，破坏逐单节奏 → 自动跳过
   if(EnableTpFirewall && !UsePerOrderTPV3)
   {
      if(g_l2_on)
      {
         int c2 = CountL(side, 2);
            if(c2 > 0 && LayerProfitPoints(side, 2) >= TargetPoints(c2))
            {
               CloseProfitSmallFirst(side, 2, "二层止盈落袋");   // v1.347 小单优先+留0.09锚点
               return;
            }
            int c1 = CountL(side, 1);
            if(c1 > 0 && LayerProfitPoints(side, 1) >= TargetPoints(c1))
            {
               CloseProfitSmallFirst(side, 1, "一层止盈落袋");   // v1.347 小单优先+留0.09锚点
               return;
            }
         }
         else
         {
            double tgt = TargetPoints(count_all);
            double pp  = SideProfitPoints(side);
            if(pp >= tgt)
            {
               CloseProfitSmallFirst(side, 0, "止盈落袋");       // v1.347 小单优先+留0.09锚点
               return;
            }
         }
   }

   // 3) 加仓
   // v1.201：一层/二层统一走全套趋势闸（去掉 g_l2_on 豁免）；二层结构设定(独立上限/固定间隔/不补仓)保留
   if(g_side_off[side]) return;                 // 手动停开该侧
   if(AutoSideOff(side)) return;                // v1.255 自动停侧：单边≥3分停该侧（首单+加仓一起拦）
   if(HaltBlocksSide(side)) return;             // 大单边停单/逆势硬锁
   if(!CanOpenNew(side, g_l2_on)) return;       // 全套趋势闸（首单路径v1.201已统一）
   if(count_all >= MaxPositionsPerSideV6) return;   // 笔数上限按一+二层合计算
   if(g_l2_on && L2MaxCount > 0 && count >= L2MaxCount) return;   // 二层独立上限：0=不限，靠单边手数上限封顶

   if(g_trim_block[side]) return;               // 浮亏超线：该侧只减不加
   if(g_deep_pause[side]) return;               // v1.250 深度闸笔数封顶：v1.252 已撤销(额度0)，此闸恒不生效
   // v1.251 浮亏侧笔数硬上限：v1.252 已撤销(GridDeepHardMaxV2=0)，此闸恒不生效
   if(GridDeepHardMaxV2 > 0 && count >= GridDeepHardMaxV2 && SideProfitMoney(side) < 0.0) return;
   if(TwBlocksAdd(side)) return;                // 趋势一级预警：禁逆势加仓（含补仓）
   if(ExBlocksAdd(side)) return;                // 趋势衰竭≥3：禁加仓（含补仓）
   bool catch_up = CatchUpReady(side) && !TsmCtBlocked(side) && !g_l2_on;   // 三关全过才用补仓密间隔；二层仍不补仓
   // 补仓也守逆势禁令：CatchUpRespectGuard=true 时，CatchUpIgnoreScore 不再放行
   bool cu_ignore = (catch_up && CatchUpIgnoreScore && !CatchUpRespectGuard);
   if(!cu_ignore && GuardBlocksAdd(side)) return;   // 分数禁加仓

   // v1.332：先算下一笔"原始阶梯手数"（尚未叠加补仓/深套覆盖），用来决定间隔档——
   //   手数还没爬到MaxNormalLotV1(0.1)封顶 → 照原密集分档快速铺；爬到0.1了才用FixedGapPtsV2(1000)慢铺。
   double nextRaw  = NextLot(side, count, GL());
   bool   lotCapped = (EnableFlatLotGapV1 && MaxNormalLotV1 > 0.0 && nextRaw >= MaxNormalLotV1 - 1e-8);
   double interval = g_l2_on ? L2GapPoints : IntervalForSide(side, count);   // v1.243：扩距已删，间隔严格按笔数 100/150
   // v1.295 价格锚点两段：主方案开启时优先接管间隔与手数，v1.294浮亏分档整体让位
   bool anchor_on = (EnableAnchorGridV2 && !g_l2_on && !catch_up && CountL(side, GL()) > 0);
   bool rear      = anchor_on && AnchorRearActive(side);
   if(rear) interval = AnchorRearGapNow(side, GL());  // 后段：起始1000、每多开一笔+500累加（v1.305；与面板同源）
   bool shallow = (!anchor_on && !g_l2_on && !catch_up && ShallowSparseActive(side));
   if(shallow) interval = MathMax(interval, ShallowSparseGapPtsV1);
   // v1.292 深套专用：v1.295开启时让位（trap恒false）
   bool trap = (!anchor_on && !g_l2_on && !catch_up && TrapModeActive(side));
   // v1.326：用户要求递增彻底优先——深套不再把间隔砍到 TrapGapPtsV1(100点)，
   //   否则第22笔递增到750后一进深套就被 MathMin 压回100（用户反馈"递增只生效一次"）。
   //   现在深套侧间隔照走 CountGapPoints 递增(500→750→1000…)，仅手数反推 TrapLotForNext 仍生效。
   //   if(trap) interval = MathMin(interval, TrapGapPtsV1);   // v1.326 已废，保留参数备查/回退
   if(catch_up) interval = MathMin(interval, CatchUpSpacing());
   // v1.315 用 v1.314 预测分数调加仓节奏：逆势侧分数越高、加仓间隔越大（少铺单慢摊平）；
   //   放在 anchor/trap/catch_up 之后，只对最终基础间隔乘倍率；补仓(catch_up)是密间隔抄底，排除在外不拉大。
   if(!catch_up)
   {
      double pm = PredictGapMult(side);
      if(pm > 1.0)
      {
         interval *= pm;
         static datetime pg_log = 0;
         if(TimeCurrent() - pg_log >= 60)
         {
            pg_log = TimeCurrent();
            PrintFormat("【预测调节奏】%s侧 %d/10分（单边%s）→ 加仓间隔×%.1f = %.0f点（分数越高铺单越慢）",
                        (side == SIDE_BUY ? "多" : "空"), g_sc_val,
                        (g_sc_dir > 0 ? "涨" : "跌"), pm, interval);
         }
      }
   }
   // v1.332 间隔切换：手数已爬到MaxNormalLotV1(0.1)封顶、或深套模式 → 才用FixedGapPtsV2(1000)慢铺；
   //   手数还没到0.1（nextRaw<0.1）→ 保留上面算出的原密集分档(100/200/递增)，快速把单笔手数铺到0.1。
   //   补仓(catch_up)是独立密间隔抄底，不套1000。
   if(EnableFlatLotGapV1 && FixedGapPtsV2 > 0.0 && !catch_up && (lotCapped || trap)) interval = FixedGapPtsV2;
   double loss     = LastOrderLossPoints(side, GL());
   if(loss < interval) return;

   double next = nextRaw;   // v1.332：复用上面已算的原始阶梯手数（未叠加补仓/深套覆盖）
   if(catch_up) next = NormalizeLots(CatchUpLots);   // 补仓单固定 0.02，不跟阶梯爬升
   // v1.290 联动已默认关（V2后缀）；v1.292 深套区按目标均价反推手数，替代盲目×5.8
   if(!catch_up) next = NormalizeLots(LotGapLinked(side, count, next));
   if(trap)
   {
      next = TrapLotForNext(side, next);
      if(next <= 0.0) return;                        // 深套总手数硬顶：停止加仓
   }
   // v1.331 单笔手数封顶兜底（盖住正常阶梯/深套反推/联动/补仓全部分支）
   if(EnableFlatLotGapV1 && MaxNormalLotV1 > 0.0 && next > MaxNormalLotV1 + 1e-8)
      next = NormalizeLots(MaxNormalLotV1);
   // v1.328 敞口封顶兜底：深套反推/手数调整在 NextLot 的 cap 检查之后，会绕过单边硬顶 → 此处统一再钳一次
   {
      double capp = (side == SIDE_BUY ? g_cap_side[0] : g_cap_side[1]);
      if(capp > 0.0)
      {
         double step4 = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
         if(step4 <= 0.0) step4 = 0.01;
         double room4 = capp - SideLots(side);
         if(room4 <= 0.0) return;
         if(next > room4 + 1e-8) next = NormalizeLots(MathFloor(room4 / step4 + 1e-7) * step4);
         if(next <= 0.0) return;
      }
   }
   // v1.313 取消手数封顶（用户"手数上限、笔数上限、单笔上限都去了"）：
   //   GridMaxLotCapV2 默认0=不封顶，38档阶梯一路走到1.0手/笔；保留本判断仅为备用
   //   （日后把该值设>0 即恢复"下一档超过就永久停单"），默认恒不触发。
   if(GridMaxLotCapV2 > 0.0 && next > GridMaxLotCapV2 + 1e-8)
      return;
   // v1.245 手数档位刹车：逆势侧欲上大手数且有单边苗头 → 压回小档摊平（顺势/纯震荡不刹）
   if(!catch_up) next = BrakeLotForMomentum(side, next);
   // v1.249 深度硬闸：笔数≥6且该侧净浮亏→封顶小档（不依赖趋势判据，慢涨也拦得住）
   next = GridDeepBrake(side, count, next);
   if(next <= 0.0) return;   // 手数到顶或不足最小手
   if(catch_up)
   {
      // 固定手数用 NextLot 时那套「单边上限」收口要自己补一遍
      double capp = (side == SIDE_BUY ? g_cap_side[0] : g_cap_side[1]);
      if(capp > 0.0)
      {
         double step2 = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
         if(step2 <= 0.0) step2 = 0.01;
         double room  = capp - SideLots(side);
         if(room <= 0.0) return;
         if(next > room + 1e-8) next = NormalizeLots(MathFloor(room / step2 + 1e-7) * step2);
         if(next <= 0.0) return;
      }
   }
   if(!MarginOK(side, next)) return;

   // 备注：补仓单单独打标，终端持仓/历史里一眼能认出来（普通加仓仍是 |加仓）
   // 补仓单形如 GoldGridPro|★补空1/3★ —— 星号包裹在列表里最扎眼，中间直接写「补空/补多 + 第几笔」
   int    seq = 0;
   string tag = StringFormat("%s%s加仓", (g_l2_on ? "第二层" : "第一层"),
                             (side == SIDE_BUY ? "多" : "空"));
   if(catch_up)
   {
      seq = CatchUpMaxOrders - g_catch_left[side] + 1;
      tag = StringFormat("★第一层补%s%d/%d★", (side == SIDE_BUY ? "多" : "空"), seq, CatchUpMaxOrders);
   }

   if(OpenPosition(side, next, tag))
   {
      // v1.245：超线解锁放行的一笔已下出 → 额度递减 1（原 v1.215 一下清零只放1笔；现默认放3笔小档摊平）
      if(g_trim_once_quota[side] > 0) g_trim_once_quota[side]--;
      if(catch_up)
      {
         g_catch_left[side]--;
         PrintFormat("【补仓】%s 已补 %d/%d 笔，剩余 %d 笔、窗口剩 %d 分钟（备注 %s）",
                     (side == SIDE_BUY ? "多单" : "空单"), seq,
                     CatchUpMaxOrders, MathMax(0, g_catch_left[side]),
                     MathMax(0, (int)MathCeil((g_catch_until[side] - TimeCurrent()) / 60.0)),
                     tag);
      }
      // v1.335 双向锁仓：本笔网格单铺到封顶手数(默认0.1) → 反向同步开一单等手数★锁单。
      //   补仓单(0.02)不触发；只认真正爬到封顶的那笔。反向=另一侧，供对冲解套配对。
      if(!catch_up && EnableDualLockV1 && DualLockLotV1 > 0.0 && next >= DualLockLotV1 - 1e-8)
      {
         int lockSide = (side == SIDE_BUY ? SIDE_SELL : SIDE_BUY);
         OpenLockPosition(lockSide, DualLockLotV1);
      }
      UpdateSideTP(side);
   }
}

//==================================================================
// 面板
//==================================================================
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
   ObjectSetInteger(0, name, OBJPROP_COLOR, C'58,68,86');
}

void UI_Button(const string name, const int x, const int y, const int w, const int h,
               const string text, const color bg, const color fg)
{
   // v1.176：按钮统一配色，忽略调用点传入的红/绿/橙/黄花色（保留参数只为兼容旧调用）。
   // 状态只靠文字区分（「趋势预警·开」「暂停开单」等），不再靠颜色，避免眼花。
   color ubg = C'44,50,62';      // 统一深灰底
   color ufg = C'224,230,240';   // 统一浅灰白字
   // v1.200：开关按钮按真实状态上色——文字含「·开」绿字、「·关」灰字；动作按钮（平多单/暂停开单等）保持浅灰白
   // 判断依据只有文字本身，不碰任何开关逻辑；所有状态文字均为动态生成，颜色随状态自动切换
   if(StringFind(text, "·开") >= 0)      ufg = C'72,200,120';   // 开：绿
   else if(StringFind(text, "·关") >= 0) ufg = C'128,138,152';  // 关：灰
   // v1.255：「停多单·停」「停空单·停」按调用点传入的红底红字高亮（自动停侧/手动停侧都亮）
   if(StringFind(text, "·停") >= 0)      { ubg = C'96,34,42'; ufg = C'255,150,150'; }
   // v1.257：「停多单·放」「停空单·放」强制放行中=绿底绿字，区别于被拦的红色
   if(StringFind(text, "·放") >= 0)      { ubg = C'28,74,52'; ufg = C'130,230,170'; }
   if(ObjectFind(0, name) < 0)
   {
      ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
      ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
      ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
      ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
      ObjectSetString(0, name, OBJPROP_FONT, "Microsoft YaHei");
      ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   }
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, ubg);
   ObjectSetInteger(0, name, OBJPROP_COLOR, ufg);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   // 失去颜色区分后，给平仓类按钮加悬停警示，防误点
   if(StringFind(text, "平多单") >= 0 || StringFind(text, "平空单") >= 0 || StringFind(text, "全部平仓") >= 0)
      ObjectSetString(0, name, OBJPROP_TOOLTIP, text + "：立即市价平仓，不可撤销");
   else
      ObjectSetString(0, name, OBJPROP_TOOLTIP, "");
}

string SignText(const double v, const int digits = 2)
{
   return StringFormat("%+.*f", digits, v);
}

//------------------------------------------------------------------
// 真实文字测量：不再靠字符数估算，直接用 MT5 的 TextGetSize 量像素
// 之前用「中文×1.42 / 英文×0.78」估算，实际渲染更宽更高，导致文字互相压住、按钮叠到文字上
//------------------------------------------------------------------
int TextW(const string s, const int size)
{
   if(s == "") return 0;
   TextSetFont("Microsoft YaHei", -size * 10, FW_NORMAL);
   uint w = 0, h = 0;
   TextGetSize(s, w, h);
   if(w == 0) return StringLen(s) * size * 3 / 2;   // 字体缺失时给足余量，宁可宽也不要压字
   return (int)w;
}

int TextH(const string s, const int size)
{
   TextSetFont("Microsoft YaHei", -size * 10, FW_NORMAL);
   uint w = 0, h = 0;
   TextGetSize(s == "" ? "国" : s, w, h);
   if(h == 0) return size * 2;
   return (int)h;
}



// 面板行缓冲：先攒行，最后统一排版
// v1.174：每行可挂一条悬停原文（tip），短行只显示关键状态，鼠标停在行上看完整明细。
string g_row_tip[60];   // v1.370：扩容 56→60，容纳新增★锁统计行
void RowAdd(string &t[], color &c[], int &f[], bool &sp[], int &n,
            const string text, const color clr, const int size, const bool sep,
            const string tip = "")
{
   if(n >= 60) return;
   // v1.167：PanelFontSize 生效（此前参数从未使用，字号写死）。
   // 以默认 10 为基准做偏移：传入 size=10 → 实际 PanelFontSize；标题11/小字9/分隔6 同比缩放。
   // PanelFontSize=10 时偏移为 0，行为与旧版完全一致。
   int adj = size + (PanelFontSize - 10);
   if(adj < 5) adj = 5;
   if(adj > 18) adj = 18;
   t[n] = text; c[n] = clr; f[n] = adj; sp[n] = sep; g_row_tip[n] = tip;
   n++;
}

// v1.178：把用 \n 拼接的多条明细拆成独立行直接显示（替代悬停）。
// 空行跳过；每行原样作为一行文本，颜色/字号统一。
void RowAddLines(string &t[], color &c[], int &f[], bool &sp[], int &n,
                 const string multi, const color clr, const int size)
{
   if(multi == "") return;
   string parts[];
   int k = StringSplit(multi, '\n', parts);
   for(int i = 0; i < k; i++)
   {
      string one = parts[i];
      // StringSplit 后可能带 \r（Windows 换行），去掉尾部回车
      while(StringLen(one) > 0 && StringGetCharacter(one, StringLen(one) - 1) == '\r')
         one = StringSubstr(one, 0, StringLen(one) - 1);
      if(one == "") continue;
      RowAdd(t, c, f, sp, n, one, clr, size, false);
   }
}

//------------------------------------------------------------------
// 面板辅助：该侧加仓当前被哪道闸拦着（与 ManageSide 加仓路径同口径）。
// 返回空串 = 当前状态可以加仓；非空 = 拦截原因，显示在触发价行后面。
//------------------------------------------------------------------
string AddBlockReason(const int side, const int cnt)
{
   if(g_paused) return "已暂停";
   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED)) return "算法交易关";
   if(g_side_off[side]) return "手动停开该侧";
   if(AutoSideOff(side)) return StringFormat("单边≥%d分自动停", AutoSideOffScoreV1);
   // v1.201：一层/二层统一走全套趋势闸（去掉 g_l2_on 豁免）；v1.190 文案区分硬锁与急停
   if(HaltBlocksSide(side))
      return (AdverseLocked(side)
              ? StringFormat("逆势硬锁·剩%d分", MathMax(1, (int)MathCeil((g_adv_lock_until[side] - TimeCurrent()) / 60.0)))
              : "单边停单");
   if(SlowTrendAgainst(side)) return "慢趋势禁逆势";
   if(TrendHealthAgainst(side)) return "趋势健康禁逆势";
   if(ExBlocksFirst(side)) return "趋势衰竭禁单";
   if(TsmBlocksOldDir(side)) return "状态机S4禁追单";
   if(TsmTrendCapBlock(side)) return "顺势限额触顶";
   if(TwBlocksFirst(side)) return "二级预警禁单";
   int b15 = Bars(_Symbol, PERIOD_M15), b1 = Bars(_Symbol, PERIOD_H1), b4 = Bars(_Symbol, PERIOD_H4);
   if(b15 < 60 || b1 < 60 || b4 < 20) return StringFormat("历史数据不足(%d/%d/%d根)", b15, b1, b4);
   if(!InTimeWindow()) return "非交易时段";
   if(MaxSpreadPoints > 0.0 && SpreadPoints() > MaxSpreadPoints) return "点差超限";
   if(MaxSpreadToTpRatio > 0.0)
   {
      double tp_base = InitialTpPoints * AtrAdaptMult();
      if(tp_base > 0.0 && SpreadPoints() >= tp_base * MaxSpreadToTpRatio) return "点差超止盈比";
   }
   if(MaxTotalLossMoney > 0.0 && TotalFloatingAllMoney() <= -MaxTotalLossMoney) return "总浮亏超限(含深水)";
   if(CountPositions(side) >= MaxPositionsPerSideV6) return "笔数已满";
   if(g_trim_block[side]) return "浮亏超线只减不加";
   if(GridDeepHardMaxV2 > 0 && cnt >= GridDeepHardMaxV2 && SideProfitMoney(side) < 0.0)
      return StringFormat("浮亏侧%d笔硬顶·待减仓", GridDeepHardMaxV2);
   if(g_deep_pause[side]) return "深度闸封顶·待反转";
   if(TwBlocksAdd(side)) return "一级预警禁加仓";
   if(ExBlocksAdd(side)) return "趋势衰竭禁加仓";
   if(GuardBlocksAdd(side)) return "分数禁加仓";
   return "";
}

void PanelUpdate(const bool force = false)
{
   if(!ShowPanel) return;

   // 每 500 毫秒重绘一次即可，不必每个 tick 刷 20 多个对象
   static datetime s_last = 0;
   static uint     s_ms   = 0;
   uint ms = GetTickCount();
   if(!force && s_last == TimeCurrent() && ms - s_ms < 500) return;
   s_last = TimeCurrent();
   s_ms   = ms;

   // ---------------- 采集数据 ----------------
   double spread = SpreadPoints();
   double bal    = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq     = AccountInfoDouble(ACCOUNT_EQUITY);
   double fl     = TotalFloatingMoney();
   color  flc    = (fl > 0.01) ? CLR_UP : (fl < -0.01 ? CLR_DOWN : PanelFg);

   int dir = 0;
   int sc  = BigTrendScore(dir);
   string gtxt;
   color  gclr;
   // v1.312 面板分数行全面对齐真实生效闸（用户"面板和实际逻辑对不上"）：
   //   旧口径 GuardBlockFirst=5/Add=4 早被裸奔总闸 WideStallFree 短路、根本不拦；HaltActive 恒false
   //   (StopAllOnBigTrendV2=false)，那套急停文案是死代码。全删，改为只反映当前真正生效的两道独立闸：
   //     ①大行情止损：分数≥BigTrendStopScoreV2(7，v1.322从8降)持续BigTrendStopSecV1秒 → 只平逆势侧+停开（v1.318按行情/切日恢复）
   //     ②分数独立硬闸：分数≥ScoreBlockPtsV3(6，v1.322从7降)且方向明确 → 拦逆势侧首单+加仓
   //   两道都是独立开关(EnableBigTrendStopV4/EnableScoreBlockV2)，不受 g_guard_on/g_big_on 控制，
   //   故删掉"守卫关闭=全部放行"的误导文案。
   bool bStopHeld = BigTrendStopBlocks();                                             // 已触发：只平逆势+停开中
   bool bStopCnt  = (EnableBigTrendStopV4 && !bStopHeld && g_bigstop_since > 0);  // 平仓闸达标确认中（v1.325按钮已撤，只看参数）
   bool bScoreBlk = (EnableScoreBlockV2 && ScoreBlockPtsV3 > 0.0 && dir != 0 &&
                     sc >= (int)MathCeil(ScoreBlockPtsV3));                            // 禁逆势闸(6分)达标
   // v1.321 最后防线冷却优先显示：强平后该侧停开倒计时（比分数行更重要）
   int emSide = (g_emergency_until[SIDE_BUY] > TimeCurrent() ? SIDE_BUY
                : (g_emergency_until[SIDE_SELL] > TimeCurrent() ? SIDE_SELL : -1));
   if(emSide >= 0)
   {
      gtxt = StringFormat("最后防线   已平%s·冷却 %d 秒后恢复",
                          (emSide == SIDE_BUY ? "多" : "空"),
                          (int)(g_emergency_until[emSide] - TimeCurrent()));
      gclr = CLR_STOP;
   }
   else if(bStopHeld)
   {
      // v1.317 修「明明上涨却恒显示下跌」：旧版读 g_bigstop_dir，而触发全平后它已被清零(=0)，
      //   >0?上涨:下跌 恒取"下跌"。改读触发时的方向快照 g_bigstop_show_dir；快照异常为0时用实时 dir 兜底。
      string stopDir = (g_bigstop_show_dir != 0 ? (g_bigstop_show_dir > 0 ? "上涨" : "下跌")
                                                : (dir > 0 ? "上涨" : (dir < 0 ? "下跌" : "方向未明")));
      string advTxt  = (g_bigstop_show_dir > 0 ? "空" : (g_bigstop_show_dir < 0 ? "多" : "逆势"));
      string resumeTxt;
      if(EnableStopResumeByMarketV1 && g_bigstop_trig > 0)
      {
         long cooled = (long)(TimeCurrent() - g_bigstop_trig);
         if(cooled < (long)StopResumeCoolSecV1)
            resumeTxt = StringFormat("冷却%d/%ds", (int)cooled, StopResumeCoolSecV1);
         else
            resumeTxt = StringFormat("冷却满·等分数≤%.0f稳%d秒", StopResumeScoreV1, StopResumeHoldSecV1);
      }
      else resumeTxt = StringFormat("至%s切日", TimeToString(g_bigstop_until, TIME_DATE|TIME_MINUTES));
      gtxt = StringFormat("大行情止损   %d/10 分   单边%s   只平%s·停开中（%s）",
                          sc, stopDir, advTxt, resumeTxt);
      gclr = CLR_STOP;
   }
   else if(bStopCnt)
   {
      gtxt = StringFormat("大行情止损确认   %d/10 分   %d/%ds（够即只平逆势+停开）",
                          sc, (int)(TimeCurrent() - g_bigstop_since), BigTrendStopSecV1);
      gclr = CLR_STOP;
   }
   else if(bScoreBlk)
   {
      int advSide = (dir > 0 ? SIDE_SELL : SIDE_BUY);                                 // 逆势侧
      gtxt = StringFormat("大单边预测   %d/10 分   %s   停%s首单与加仓%s",
                          sc, (dir > 0 ? "单边上涨" : "单边下跌"),
                          (dir > 0 ? "空单" : "多单"),
                          (UniForceActive(advSide) ? "（已强制放行）" : ""));
      gclr = CLR_WARN;
   }
   else
   {
      int fu = 0, fdn = 0;
      FeatSplit(fu, fdn);
      if(sc == 0 && fu + fdn >= 4)
      {
         gtxt = StringFormat("大单边预测   多空判据打架 %d多/%d空   双向照常（波动放大）", fu, fdn);
         gclr = CLR_WARN;
      }
      else
      {
         string bsTxt = (EnableBigTrendStopV4 ? StringFormat("≥%.0f平逆势", BigTrendStopScoreV2)
                                              : "平逆势·关");                    // v1.325强平全关后恒显示"平逆势·关"
         gtxt = StringFormat("大单边预测   %d/10 分   未触发，双向正常（≥%.0f拦逆势/%s）",
                             sc, ScoreBlockPtsV3, bsTxt);
         gclr = CLR_DIM;
      }
   }

   // v1.212：追势单已彻底禁用，大单边行不再附追势额度

   // v1.182：折叠态已移除（无「收起」按钮，面板固定展开）

   // ---------------- 组行（每行只放一件事，绝不拼长句） ----------------
   string t[]; color c[]; int f[]; bool sp[];
   ArrayResize(t, 60); ArrayResize(c, 60); ArrayResize(f, 60); ArrayResize(sp, 60);   // v1.370：56→60
   for(int qi = 0; qi < 60; qi++) g_row_tip[qi] = "";   // v1.174：悬停原文逐帧重算
   int n = 0;

   // v1.174：基础信息压成 2 行，完整明细挂悬停，避免为 5 个短行各留一行高度
   string modeTip = ManageAllMagics ? "全单模式：手动单也管" : ("仅本EA单 · 魔术号 " + IntegerToString(MagicNumberV2));
   // v1.208：今日已落袋（成交单汇总×倍率，TodayCutHour 切日）。
   //   实测 v1.207 在两个终端表现不同（一个显示「-27」正常、一个显示「+」后空白），
   //   说明 DoubleToString/StringFormat 遇到特殊 double 会静默返回空串/残缺串。
   //   这里彻底不依赖浮点格式化：先 x==x 自检 NaN + 钳位，再用整数分手工拼两位小数。
   double todayPnl = TodayRealizedPnL();
   if(todayPnl != todayPnl || MathAbs(todayPnl) > 1.0e12) todayPnl = 0.0;
   long   todayCent = (long)MathRound(todayPnl * 100.0);       // 转成整数分，杜绝格式化
   bool   todayNeg  = (todayCent < 0);
   if(todayNeg) todayCent = -todayCent;
   long   ti = todayCent / 100;                                // 整数部分
   int    td = (int)(todayCent % 100);                         // 小数部分 0..99
   string todayTxt = (todayNeg ? "-" : "+") + IntegerToString(ti)
                     + "." + (td < 10 ? "0" : "") + IntegerToString(td);
   string headTip = "模式：" + modeTip + "\n点差：" + IntegerToString((int)spread) + " 点"
                    + "\n余额：" + DoubleToString(bal, 0) + "\n净值：" + DoubleToString(eq, 0)
                    + "\n浮动盈亏：" + SignText(fl) + "\n今日已落袋：" + todayTxt + "（平仓汇总×倍率，北京" + IntegerToString(TodayCutHour) + "点切日，含手续费/库存费）";
   // v1.209：首行恢复原长度（v1.208 把今日塞进首行导致右侧浮盈被图表边界裁掉）
   string headLine = "黄金网格 Pro " EA_VER " | 点差 " + IntegerToString((int)spread)
                     + " | 余额 " + DoubleToString(bal, 0) + " 净值 " + DoubleToString(eq, 0)
                     + " | 浮盈 " + SignText(fl);
   RowAdd(t, c, f, sp, n, headLine, flc, 10, false, headTip);
   // v1.211：今日已落袋单独占一行；负数红色警示、非负蓝色（整数分拼接，不依赖浮点格式化）
   color todayClr = (todayPnl < 0.0 ? CLR_UP : CLR_KEY);
   RowAdd(t, c, f, sp, n, "今日已落袋 " + todayTxt, todayClr, 10, false, headTip);
   int todayRow = n - 1;   // v1.229：今日已落袋行索引，明细隐藏按钮锚点（原锚大单边预测行长文字被按钮遮挡）
   // v1.180：全单模式不再单独占行显示（用户嫌醒目黄字碍眼）；非全单模式仍显示魔术号
   if(!ManageAllMagics)
      RowAdd(t, c, f, sp, n, "仅本EA · 魔术号 " + IntegerToString(MagicNumberV2),
             CLR_DIM, 9, false, modeTip);
   RowAdd(t, c, f, sp, n, "", PanelFg, 6, true);
   // v1.236：市场状态标签。大单边(HaltActive) → 只顺势下、逆势侧停；
   //   无大单边 → 逆势已全放(v1.236)，按真横盘口径再细分「震荡」与「震荡整理」提示。
   //   判定口径复用拦单同源的 HaltActive()/g_stall_rel，不会出现"标签说能下、实际被拦"。
   {
      string stateTxt, stateTip;
      color  stateClr;
      if(HaltActive())
      {
         if(g_halt_kind == 2)
         {
            stateTxt = "市场状态  大单边·方向冲突 → 双向停（方向不明）";
            stateTip = "市场状态：大单边冲突急停。短周期判据一边倒、净分被抵消，方向不明 → 多空两侧都暂停开新单；行情停住、平静确认后自动恢复双向。此状态下顺势侧也暂不开（因为方向无法判定）";
         }
         else
         {
            stateTxt = StringFormat("市场状态  大单边·只顺势做%s（%s单停）",
                                    (g_halt_dir > 0 ? "多" : "空"), (g_halt_dir > 0 ? "空" : "多"));
            stateTip = StringFormat("市场状态：大单边（%s）→ 只顺势开%s、%s侧停止开新单与加仓；持仓照常跑止盈。\n判定依据：%s，分数 %d/10，停单剩余 %d 分钟",
                                    (g_halt_dir > 0 ? "单边上涨" : "单边下跌"),
                                    (g_halt_dir > 0 ? "多" : "空"), (g_halt_dir > 0 ? "空" : "多"),
                                    (g_halt_kind == 1 ? "M15 直冲急停" : "大单边评分触发"),
                                    g_halt_score, MathMax(0, (int)MathCeil((g_halt_until - TimeCurrent()) / 60.0)));
         }
         stateClr = CLR_STOP;
      }
      else if(g_stall_rel)
      {
         stateTxt = "市场状态  震荡 → 多空双向可下";
         stateTip = "市场状态：真横盘（近 120 秒振幅收窄且过趋势三关）→ 多空两侧都开新单与加仓。\nv1.236 起震荡期逆势闸全部放行（慢趋势/预警/状态机/回撤转向/秒级急冲/分数闸/硬锁都不拦），只有大单边急停才恢复拦截。留意：横盘一旦转单边，急停会立即拦逆势侧";
         stateClr = CLR_KEY;
      }
      else
      {
         stateTxt = "市场状态  震荡整理 → 双向可下·留意转单边";
         stateTip = "市场状态：震荡整理（未判出大单边急停，但也没到真横盘标准）。\nv1.236 起逆势闸已全放，多空两侧都能开；但行情有单边苗头，分数闸/慢趋势等证据在后台仍在累积，一旦判出大单边急停会立刻只留顺势侧。此时双向可下，但请注意摊平节奏";
         stateClr = CLR_WARN;
      }
      RowAdd(t, c, f, sp, n, stateTxt, stateClr, 10, false, stateTip);
   }
   // v1.174：趋势判据合成「趋势 + 拦截」两行。关闭态/未触发项不再单独占行，原文进悬停。
   string trendTip = gtxt;
   string trendTxt = gtxt;
   string blockTip = "";
   string blockTxt = "";
   // v1.237：面板显示与真实拦单同源——震荡全放期(bFree)不显示任何「禁逆势/拦截/⛔」字样。
   //   bFree 与 8 道闸的 WideStallFree() 同一函数，杜绝「标签说放行、面板还喊拦截」打架。
   bool bFree = WideStallFree();
   // v1.224 B：趋势短行最前面展示唯一权威方向，所有判逆势闸都按它拦单，避免各模块方向打架误导。
   {
      string staleTag = (g_trend_stale ? "（横盘沿用）" : "");   // v1.230：删「仅保超11笔侧」，11笔概念 v1.228 已废止
      string dirTxt = (g_trend_dir > 0 ? "涨" : (g_trend_dir < 0 ? "跌" : "无"));
      // v1.312：对齐真实闸——7分硬闸/8分止损绕过 WideStallFree，触发时不能还写"逆势放行"打架
      string authTail = (g_trend_dir == 0 ? "（方向未明确）"
                         : (bStopHeld ? "（止损·当日停开）"
                           : (bScoreBlk ? "（分数闸·停逆势）"
                             : (bFree ? "（震荡·逆势放行）" : (g_trend_dir > 0 ? "（禁逆势空）" : "（禁逆势多）")))));
      string authTxt = "权威方向 " + dirTxt + authTail + staleTag;
      trendTip += "\n" + authTxt + "｜v1.224 起慢趋势/健康/预警/状态机均以此方向为准；横盘期沿用最后方向";   // v1.230：删「≤11笔侧仍放行」
      trendTxt += " ｜" + (g_trend_dir > 0 ? "权威↑涨" : (g_trend_dir < 0 ? "权威↓跌" : "权威—")) +
                  (g_trend_stale ? "·横盘沿用" : "");
   }

   // v1.330 实时方向闸：面板常显实时方向（绕过收盘判据），让反转时立刻可见
   if(EnableRtSideGateV1)
   {
      string rtsTxt  = (g_rts_conf > 0 ? "实时↑涨" : (g_rts_conf < 0 ? "实时↓跌" : "实时—震荡"));
      string rtsTail = StringFormat("｜实时直冲 %.1f×ATR", MathAbs(g_diag[12]));
      if(g_rts_conf != 0)
         rtsTail += StringFormat(" 顺势%s %s(%d/%d笔)",
                      (g_rts_conf > 0 ? "多" : "空"),
                      (g_rts_force[g_rts_conf > 0 ? SIDE_BUY : SIDE_SELL] ? "放行" : "已满停"),
                      CountL(g_rts_conf > 0 ? SIDE_BUY : SIDE_SELL, GL()), RtSideGateMaxCountV1);
      trendTxt += " ｜" + rtsTxt + rtsTail;
      trendTip += StringFormat("\nv1.330实时方向闸：%s（连续%d秒确认）· 顺势侧单数<%d放行覆盖旧逆势闸、≥%d停；震荡本闸不介入",
                     rtsTxt, RtSideGateConfirmSecV1, RtSideGateMaxCountV1, RtSideGateMaxCountV1);
   }

   // 秒级急冲：只在触发时进短行，数值与结论都进悬停
   if(EnableFastBurst)
   {
      double ab = MathAbs(g_burst);
      bool   quiet = g_stalled;
      string bs = (quiet ? (g_stall_rel ? "横盘" : "横盘·趋势未退") : (g_burst_dir > 0 ? "急涨" : (g_burst_dir < 0 ? "急跌" : "—")));
      string one = StringFormat("秒级预判  %d 秒 %s %.1f×ATR%s", FastBurstSec, bs, ab,
                                (bFree ? "" :
                                 (quiet ? "" :
                                  (ab >= FastBurstStopMultV2 ? " → 已触发急停" :
                                   (ab >= FastBurstAtrMult ? " → 拦逆势加仓" : "")))));
      trendTip += "\n" + one;
      if(quiet || ab >= FastBurstAtrMult)
         trendTxt += " | 秒级 " + bs + (quiet ? "" : StringFormat(" %.1f×ATR", ab));
   }
   // 峰值回撤转向
   if(EnableReversal)
   {
      string rs = (g_rev_dir > 0 ? "转涨" : (g_rev_dir < 0 ? "转跌" : "—"));
      string one = StringFormat("回撤转向  %s  高回撤 %.1f / 低反弹 %.1f×ATR%s", rs, g_rev_dn, g_rev_up,
                                (bFree ? "" : (g_rev_dir < 0 ? " → 停多单" : (g_rev_dir > 0 ? " → 停空单" : ""))));
      trendTip += "\n" + one;
      if(g_rev_dir != 0) trendTxt += " | 回撤" + rs;
   }
   int fu_all = 0, fd_all = 0;
   FeatSplit(fu_all, fd_all);
   if(g_guard_on && (HaltActive() || (dir != 0 && sc >= GuardBlockAddScoreV2) ||
                     (sc == 0 && fu_all + fd_all >= 4)))
      trendTip += "\n判据 " + FeatText();

   // 补仓窗口有倒计时，仍单独占一行（不塞进悬停）
   string catchTxt = "";
   {
      string cau = "";
      for(int s2 = 0; s2 < 2; s2++)
      {
         if(!CatchUpActive(s2)) continue;
         if(cau != "") cau += " · ";
         string hint = CatchUpWaitHint(s2);
         cau += StringFormat("%s 剩%d层/%d分%s", (s2 == SIDE_BUY ? "多" : "空"), g_catch_left[s2],
                             MathMax(1, (int)MathCeil((g_catch_until[s2] - TimeCurrent()) / 60.0)),
                             (hint == "" ? "" : "〔" + hint + "〕"));
      }
      if(cau != "")
         catchTxt = StringFormat("补仓窗口  %s（每层 %.2f 手 / %.0f 点）", cau, CatchUpLots, CatchUpSpacing());
   }

   // 各趋势闸门：关闭态只进悬停；真正触发才进「拦截」短行
   if(EnableTwWarn && !g_tw_on)
      trendTip += "\n趋势预警 已关闭（M5 抢跑器不参与判断）";
   else if(EnableTwWarn && g_tw_level > 0)
   {
      // v1.225 P1：拦单方向读权威；预警器自身方向降级为「证据」，不再冒充拦截方向
      // v1.237：震荡全放期只留证据、不喊禁逆势，也不进红色拦截行
      string one = bFree
         ? StringFormat("趋势预警%s级 权威%s（%d/5 信号，证据指%s）· 仅作证据（震荡放行）",
                        (g_tw_level >= 2 ? "二" : "一"),
                        (g_trend_dir > 0 ? "涨" : (g_trend_dir < 0 ? "跌" : "无")), g_tw_cnt,
                        (g_tw_dir > 0 ? "涨" : (g_tw_dir < 0 ? "跌" : "无")))
         : StringFormat("趋势预警%s级 权威%s·禁逆势（%d/5 信号，预警器证据指%s）→ %s",
                        (g_tw_level >= 2 ? "二" : "一"),
                        (g_trend_dir > 0 ? "涨" : (g_trend_dir < 0 ? "跌" : "无")), g_tw_cnt,
                        (g_tw_dir > 0 ? "涨" : (g_tw_dir < 0 ? "跌" : "无")),
                        (g_tw_level >= 2 ? "禁逆势首单·准备对冲" : "禁逆势加仓"));
      trendTip += "\n" + one;
      if(!bFree)
      {
         blockTip += "\n" + one;
         blockTxt += "预警" + (g_tw_level >= 2 ? "二级禁首单" : "一级禁加仓") + " · ";
      }
   }
   if(EnableSlowTrend && !g_slow_on)
      trendTip += "\n慢趋势闸门 已关闭（M15 位移判据不参与）";
   // v1.225 P1：触发条件由 g_slow_dir != 0 改为权威 g_trend_dir != 0，与 SlowTrendAgainst 拦单同源
   else if(EnableSlowTrend && g_trend_dir != 0)
   {
      // v1.237：震荡全放期只留证据、不喊禁逆势，也不进红色拦截行
      string one = bFree
         ? StringFormat("慢趋势闸门  权威%s（近%d根M15 净%.1f×ATR 证据）· 仅作证据（震荡放行）",
                        (g_trend_dir > 0 ? "涨" : "跌"), SlowTrendBars, g_slow_disp)
         : StringFormat("慢趋势闸门  权威%s·禁逆势（近%d根M15 净%.1f×ATR 证据）→ 禁逆势开仓",
                        (g_trend_dir > 0 ? "涨" : "跌"), SlowTrendBars, g_slow_disp);
      trendTip += "\n" + one;
      if(!bFree)
      {
         blockTip += "\n" + one;
         blockTxt += "慢趋势" + (g_trend_dir > 0 ? "涨" : "跌") + "禁逆势 · ";
      }
   }
   // v1.233：趋势健康/衰竭首单闸已禁用，证据行整行删除（证据计算照常在后台跑，供状态机S4/反转门槛使用）
   if(EnableTrendState)
   {
      string one = (!g_tsm_on ? "趋势状态机 已关闭（按 S0 震荡处理，不受 S1~S4 限制）"
                              : StringFormat("趋势状态机  S%d·%s%s", g_tsm_state, TsmStateName(),
                                (g_tsm_dir != 0 ? (g_tsm_dir > 0 ? " ·上涨" : " ·下跌") : "")));
      trendTip += "\n" + one;
      // v1.237：震荡全放期状态机只留证据，不进红色拦截行
      if(!bFree && g_tsm_on && g_tsm_state > 0)
      {
         blockTip += "\n" + one;
         blockTxt += "状态机S" + IntegerToString(g_tsm_state) + " · ";
      }
   }
   if(g_trim_block[0] || g_trim_block[1])
   {
      // v1.214：显示解锁状态（手动解锁剩余分钟 / 已确认转向自动解锁），避免"超线却不知已放行"
      string unlockTxt = "";
      datetime nowT = TimeCurrent();
      if(g_trim_manual_until[SIDE_BUY] > nowT || g_trim_manual_until[SIDE_SELL] > nowT)
      {
         int rem = 0;
         if(g_trim_manual_until[SIDE_BUY]  > nowT) rem = (int)MathCeil((g_trim_manual_until[SIDE_BUY]  - nowT) / 60.0);
         if(g_trim_manual_until[SIDE_SELL] > nowT) rem = MathMax(rem, (int)MathCeil((g_trim_manual_until[SIDE_SELL] - nowT) / 60.0));
         unlockTxt += "，手动解锁剩" + IntegerToString(rem) + "分";
      }
      if(TrimReleaseOnReversal && g_rev_conf_dir != 0)
      {
         int udir = 0;
         int usc  = BigTrendScore(udir);
         bool uPass = (usc < TrimReleaseScoreGate) || WideStallFree();   // v1.245：震荡期豁免分数关
         if(uPass)
            unlockTxt += StringFormat("，转%s确认·%s已解锁%s",
                                      (g_rev_conf_dir > 0 ? "涨" : "跌"),
                                      (WideStallFree() ? StringFormat("震荡放行(分数%d)", usc)
                                                       : StringFormat("分数%d<%.0f熄火", usc, TrimReleaseScoreGate)),
                                      (TrimReleaseOneShot ? StringFormat("·放%d笔", TrimReleaseQuotaV2) : ""));
         else
            unlockTxt += StringFormat("，转%s但分数%d≥%.0f未熄火·拒解锁",
                                      (g_rev_conf_dir > 0 ? "涨" : "跌"), usc, TrimReleaseScoreGate);
      }
      for(int cs = 0; cs < 2; cs++)
         if(g_trim_flat_until[cs] > nowT)
            unlockTxt += StringFormat("，%s清仓冷却%d分", (cs == SIDE_BUY ? "多" : "空"),
                                      (int)MathCeil((g_trim_flat_until[cs] - nowT) / 60.0));
      string one = StringFormat("逆势减仓  多%s · 空%s（浮亏≥余额%.1f%% 只减不加%s%s）",
                                (g_trim_block[0] ? "超线" : "正常"), (g_trim_block[1] ? "超线" : "正常"),
                                TrimLossBalancePct, (TrimAutoClose ? "，自动减仓开" : ""), unlockTxt);
      trendTip += "\n" + one; blockTip += "\n" + one;
      blockTxt += "逆势减仓超线 · ";
   }
   if(StringLen(blockTxt) > 3 && StringSubstr(blockTxt, StringLen(blockTxt) - 3) == " · ")
      blockTxt = StringSubstr(blockTxt, 0, StringLen(blockTxt) - 3);

   // v1.229：明细隐藏按钮锚点从「大单边预测」行改到「今日已落袋」行（todayRow）——那行文字短、右侧空白够，不遮任何文字
   int diagAnchorRow = todayRow;
   // v1.178：趋势判据全部直接铺开（首行 gtxt 已显示，去掉避免重复），不再靠悬停
   // v1.302 分数行常显：gtxt 是纯分数文本（大单边预测 X/10 分…），trendTxt 是它拼了权威方向/秒级/回撤的副本。
   //   明细隐藏态也渲染 gtxt 这一行——用户随时能看到当前分数；展开态渲染完整 trendTxt+明细，不重复。
   // v1.258：红框内其余诊断明细仍统一受 g_diag_hidden 控制；只影响显示，不影响任何拦截/下单逻辑
   if(g_diag_hidden)
   {
      RowAdd(t, c, f, sp, n, gtxt, gclr, 10, false, trendTip);   // 常显纯分数行（面板不变长）
   }
   else
   {
      RowAdd(t, c, f, sp, n, trendTxt, gclr, 10, false, trendTip);
      string tdetail = trendTip;
      int p = StringFind(tdetail, "\n");
      if(p >= 0) tdetail = StringSubstr(tdetail, p + 1);
      RowAddLines(t, c, f, sp, n, tdetail, CLR_DIM, 9);
      if(blockTxt != "") RowAdd(t, c, f, sp, n, "拦截  " + blockTxt, CLR_STOP, 10, false, blockTip);
   }
   if(catchTxt != "") RowAdd(t, c, f, sp, n, catchTxt, C'255,205,60', 10, false, catchTxt);
   RowAdd(t, c, f, sp, n, "", PanelFg, 6, true);

   // v1.174：每侧从 4~6 行压成 2 行（空仓 1 行），未拼进短行的明细全部进悬停
   int holdLastTextRow = -1;   // v1.202：空单持仓信息最后一行（分隔线前），钉住明细按钮用
   for(int side = 0; side < 2; side++)
   {
      int    cnt   = CountL(side, GL());      // 网格层口径：二层开=二层，关=全部
      double avg   = AvgL(side, GL());
      double pf    = SideProfitMoney(side);
      double pp    = (cnt > 0) ? LayerProfitPoints(side, GL()) : 0.0;
      double tgt   = TargetPoints(cnt);
      double tp    = (cnt > 0) ? ((side == SIDE_BUY) ? avg + tgt * _Point : avg - tgt * _Point) : 0.0;
      color  sclr  = (side == SIDE_BUY) ? CLR_UP : CLR_DOWN;
      string sname = (side == SIDE_BUY) ? "多单" : "空单";

      if(cnt <= 0)
      {
         string one = StringFormat("● %s 空仓 · 首单 %.2f 手 · 间隔 %.0f 点",
                                   sname, NextLot(side, 0, GL()), g_l2_on ? L2GapPoints : IntervalForSide(side, 0));
         RowAdd(t, c, f, sp, n, one, sclr, 11, false, one);
      }
      else
      {
         string head = g_l2_on
                     ? StringFormat("● %s 一层%d笔%.2f手｜二层%d笔%.2f手", sname,
                                    CountL(side,1), LotsL(side,1), CountL(side,2), LotsL(side,2))
                     : StringFormat("● %s %d笔 %.2f手", sname, cnt, SideLots(side));
         string headTip = head + StringFormat("\n均价 %.2f · 浮盈 %s（%+.0f 点）", avg, SignText(pf), pp);
         head += StringFormat(" · 均价 %.2f · 浮盈 %s(%+.0f点)", avg, SignText(pf), pp);
         RowAdd(t, c, f, sp, n, head, (pf >= 0 ? CLR_UP : CLR_DOWN), 10, false, headTip);

         double iv = g_l2_on ? L2GapPoints : IntervalForSide(side, cnt);   // v1.243：扩距已删，按笔数固定间隔
         bool   cuw = CatchUpActive(side);
         bool   cu  = cuw && CatchUpReady(side) && !TsmCtBlocked(side) && !g_l2_on;
         // v1.295 价格锚点两段 / v1.294 浮亏分档：展示与实际加仓同源的间隔档位
         bool   anc = (EnableAnchorGridV2 && !g_l2_on && !cu && CountL(side, GL()) > 0);
         bool   rew = anc && AnchorRearActive(side);
         bool   shw = (!anc && !g_l2_on && !cu && ShallowSparseActive(side));
         bool   trw = (!anc && !g_l2_on && !cu && TrapModeActive(side));
         if(rew) iv = AnchorRearGapNow(side, GL());
         if(shw) iv = MathMax(iv, ShallowSparseGapPtsV1);
         // v1.326：深套不再压间隔（与实际加仓路径一致），递增一路走到底
         // if(trw) iv = MathMin(iv, TrapGapPtsV1);
         if(cu)  iv = MathMin(iv, CatchUpSpacing());
         string ivtag = "";
         if(g_l2_on && cuw)      ivtag = "（二层开·不补仓）";
         else if(cuw && !cu)     ivtag = (TsmCtBlocked(side) ? "（补仓窗口开·状态机拦）" : "（补仓窗口开·三关未过）");
         else if(cu)             ivtag = "（补仓）";
         else if(rew)            ivtag = StringFormat("（锚点后段·当前%.0f点）", iv);
         else if(anc)            ivtag = "（锚点前段·已弃用）";
         else if(trw)            ivtag = "（深套·递增不压间隔）";   // v1.326：深套不再压回100点
         else if(shw)            ivtag = "（浅套稀松）";
         // v1.332 面板间隔与实际下单同源：下一笔手数爬到MaxNormalLotV1(0.1)封顶或深套 → 显示FixedGapPtsV2；
         //   手数没到0.1 → 保持上面的密集分档（这正是用户要的"手数没到0.1别急着拉大间隔"）。补仓不套1000。
         {
            double pn     = NextLot(side, cnt, GL());
            bool   capped = (EnableFlatLotGapV1 && MaxNormalLotV1 > 0.0 && pn >= MaxNormalLotV1 - 1e-8);
            if(EnableFlatLotGapV1 && FixedGapPtsV2 > 0.0 && !cu && (capped || trw))
            {
               iv    = FixedGapPtsV2;
               ivtag = (capped ? "（手数封顶0.1·1000点慢铺）" : "（深套·1000点慢铺）");
            }
         }
         double trig = LastOrderOpenPrice(side, GL()) + ((side == SIDE_BUY) ? -iv : iv) * _Point;
         string blk = AddBlockReason(side, cnt);
         double rawNext = NextLot(side, cnt, GL());                       // v1.245：面板显示的"下次手数"走与实际加仓同源的刹车
         // v1.308 全局手数封顶：不分前后段，下一档手数>封顶线即停单（与实际加仓同源）
         bool frontStopped = (GridMaxLotCapV2 > 0.0 && rawNext > GridMaxLotCapV2 + 1e-8);
         double showNext = (!cu && !g_l2_on) ? BrakeLotForMomentum(side, rawNext) : rawNext;
         showNext = GridDeepBrake(side, cnt, showNext);                    // v1.249：深度硬闸同源显示
         string brakeTag = (showNext < rawNext - 1e-8 ? "·刹车小档" : "");
         string nextTxt;
         if(frontStopped)
            nextTxt = StringFormat("已封顶%.2f手·永久停单%s", GridMaxLotCapV2, (blk != "" ? " ⛔" + blk : ""));
         else
            nextTxt = (showNext > 0.0
                       ? StringFormat("下次+%.2f@%s%.2f（%.0f点%s%s）%s", showNext,
                                      (side == SIDE_BUY ? "跌" : "涨"), trig, iv, ivtag, brakeTag,
                                      (blk != "" ? " ⛔" + blk : ""))
                       : StringFormat("已加满%.2f手", SideLots(side)));
         string line2 = StringFormat("止盈 %.2f(%s%.0f) · %s",
                                    tp, (side == SIDE_BUY ? "+" : "-"), tgt, nextTxt);
         string line2Tip = StringFormat("最后单 %.0f 点 · 下次 +%.2f @ %.0f 点 · %s %.2f%s%s%s\n止盈线 %.2f（%s %.0f 点）",
                                        LastOrderLossPoints(side, GL()), showNext, iv,
                                        (side == SIDE_BUY ? "跌到" : "涨到"), trig, ivtag,
                                        (brakeTag != "" ? " · " + brakeTag : ""),
                                        (blk != "" ? " · ⛔" + blk : ""), tp,
                                        (side == SIDE_BUY ? "+" : "-"), tgt);
         if(g_l2_on && CountL(side, 1) > 0)
         {
            double t1 = 0.0;
            double tp1 = SideTpPrice(side, t1, 1);
            line2Tip += StringFormat("\n一层止盈线 %.2f（%s %.0f 点，二层开期间冻结）",
                                     tp1, (side == SIDE_BUY ? "+" : "-"), t1);
         }
         // v1.178：把悬停里的最后单点数/止盈线/上限/一层止盈线铺成独立行，直接可见
         RowAddLines(t, c, f, sp, n, line2Tip, CLR_KEY, 10);

         // 补仓进度（三层单）：有进度才占行，★=已补 ☆=剩余
         int cu_used = MathMax(0, CatchUpMaxOrders - g_catch_left[side]);
         if(cu_used > 0 && (CatchUpActive(side) || g_catch_cool[side] > TimeCurrent()))
         {
            string stars = "";
            int    nstar = (int)MathMin(8.0, (double)CatchUpMaxOrders);
            for(int q = 0; q < nstar; q++) stars += (q < cu_used ? "★" : "☆");
            string cst = CatchUpActive(side)
                       ? StringFormat("补仓 %s %d/%d 层 · 每层 %.2f 手 · %.0f 点 · 剩 %d 分",
                                      stars, cu_used, CatchUpMaxOrders, CatchUpLots, CatchUpSpacing(),
                                      MathMax(1, (int)MathCeil((g_catch_until[side] - TimeCurrent()) / 60.0)))
                       : StringFormat("补仓 %s 已补满 %d 层 · 恢复 %.0f 点间隔（%d 分内不补）",
                                      stars, cu_used, IntervalForSide(side, cnt),
                                      MathMax(1, (int)MathCeil((g_catch_cool[side] - TimeCurrent()) / 60.0)));
            RowAdd(t, c, f, sp, n, cst, (CatchUpActive(side) ? C'255,205,60' : CLR_DIM), 9, false, cst);
         }
      }

      // v1.202：记录空单持仓信息最后一行的行索引，作明细按钮的纵向锚点
      // （持仓区在折叠段之前，展开/折叠都不改变这段的位置 → 按钮真正"固定"）
      if(side == 1 && n > 0) holdLastTextRow = n - 1;

      // v1.179：多、空两侧下方各封一条分隔线（原来只在多单后加，空单下方缺一条）
      RowAdd(t, c, f, sp, n, "", PanelFg, 6, true);
   }

   // v1.370 ★锁单统计行：网格口径(CountL/SideLots/SideProfitMoney)用 IsLockTicket 排除了★锁，
   //   面板原先完全看不到达线后开的反向0.2★锁。这里单独统计★锁笔数/手数/浮盈让面板可见，
   //   只影响显示，不参与任何交易逻辑（网格手数/阶梯/止盈/风控口径一律不变）。
   {
      int lb = CountLockSide(SIDE_BUY), ls = CountLockSide(SIDE_SELL);
      if(lb > 0 || ls > 0)
      {
         double lmB = LockLots(SIDE_BUY),  lmS = LockLots(SIDE_SELL);
         double lpB = LockProfitMoney(SIDE_BUY), lpS = LockProfitMoney(SIDE_SELL);
         // v1.370【面板统计】补上对应网格笔数+对齐标记：用户反馈"数量不一致(21 vs 20)、面板统计不到"。
         //   网格口径 CountPositions 已排除★锁，★锁口径 CountLockSide 只数★锁，两侧分列在此直接对照。
         int gb = CountPositions(SIDE_BUY), gs = CountPositions(SIDE_SELL);
         string okB = (lb == gb ? "√对齐" : "≠网格");
         string okS = (ls == gs ? "√对齐" : "≠网格");
         string lockRow = StringFormat("★锁仓  多%d笔%.2f手 %s(网格%d %s) / 空%d笔%.2f手 %s(网格%d %s)",
                             lb, lmB, SignText(lpB), gb, okB, ls, lmS, SignText(lpS), gs, okS);
         string lockTip = StringFormat("★锁单统计（独立于网格口径）：\n多 ★锁%d笔%.2f手 浮盈%s ｜ 网格%d笔 → %s\n空 ★锁%d笔%.2f手 浮盈%s ｜ 网格%d笔 → %s\n共★锁%d笔。\n一对一：★锁笔数=网格笔数、★锁手数≈网格手数(v1.370起锁手数跟随网格,金额对等)。v1.370 trim 无条件对齐数量（不卡盈利）。\n这些是单笔达0.09手后反向开的★锁(v1.370起手数跟随被套网格总手数分摊,不再固定0.2)，网格手数/阶梯/均价/止盈/硬顶口径均不含它们，故网格持仓行看不到，在此单独显示。",
                             lb, lmB, SignText(lpB), gb, okB, ls, lmS, SignText(lpS), gs, okS, lb + ls);
         RowAdd(t, c, f, sp, n, lockRow, CLR_KEY, 10, false, lockTip);
      }
   }

   // v1.174：开关类压成 1 行，明细挂悬停；放行/硬锁/顺势链压进下面的风控行
   long today = (long)(TimeCurrent() / 86400);
   string swTip = "", swTxt = "开关  ";
   {
      // v1.327：动态止盈拆多/空独立按钮，面板文案按两侧各自状态显示
      bool tOn = TrailAny();
      string stB = (g_trail_side[SIDE_BUY]  ? StringFormat("开(追踪%d笔)", TrailTrackedCount(SIDE_BUY))  : "关");
      string stS = (g_trail_side[SIDE_SELL] ? StringFormat("开(追踪%d笔)", TrailTrackedCount(SIDE_SELL)) : "关");
      string one = StringFormat("动态止盈｜多:%s 空:%s｜单笔 ≥%.0f 点｜回落 %.0f%%/停滞 %d 秒（点下方「多止盈」「空止盈」分别开关）",
                                stB, stS, TargetPoints(1) * DynTpArmPercent / 100.0,
                                DynTpGiveBackPct, DynTpStallSeconds);
      swTip += "\n" + one;
      swTxt += (tOn ? "动态止盈开 · " : "动态止盈关 · ");
   }
   {
      // v1.232：扩距已删除，面板不再显示扩距状态
      string one = StringFormat("加仓间隔：前%d单→%.0f / 之后→%.0f 点\n单边顺势侧0.02起逐笔拉大：%s（%.0f→+%.0f/笔，不封顶；0.01照旧）"
                                "\n手数档位刹车：%s（欲开≥%.2f手且有单边苗头→逆势侧压回 %.2f 小档摊平，顺势侧不刹）",
                                IntervalSwitchCount, FixedInterval1, FixedInterval2,
                                (EnableWideGapTrendV1 ? "开" : "关"), WideGapTrendBaseV1, WideGapTrendStepV1,
                                (EnableLotBrakeV3 ? "开" : "关"), BrakeTriggerLot, BrakeSmallLot);
      swTip += "\n" + one;
      // v1.269：逆势侧动态间隔实时档位（顺势侧永远×1.0）
      string gapLine = StringFormat("逆势动态间隔：%s（档位 多%d/空%d → 实际倍率 多%.1f/空%.1f；中档分数≥%d×%.1f / 强档≥%d×%.1f；顺势侧恒1.0）",
                          (EnableAdverseGapV1 ? "开" : "关"),
                          g_dyncap_level[0], g_dyncap_level[1],
                          AdverseGapMultForSide(SIDE_BUY), AdverseGapMultForSide(SIDE_SELL),
                          DynCapScoreMidV1, AdvGapMidMultV1, DynCapScoreStrongV1, AdvGapStrongMultV1);
      swTip += "\n" + gapLine;
      // v1.281 单数阶梯间隔实时档位（纯按笔数，完全不读行情）
      if(EnableCountGapV1)
      {
         int c0 = (int)CountL(SIDE_BUY, GL());
         int c1 = (int)CountL(SIDE_SELL, GL());
         string cntLine = StringFormat("单数阶梯间隔：开（多第%d笔→%.0f点/空第%d笔→%.0f点；"
                                       "1~15笔%.0f/16~20笔%.0f/21笔起%.0f+%.0f/笔递增；不读行情）"
                                       "\nv1.332手数封顶切换：单笔手数<%0.2f照上面密集分档铺，爬到%.2f封顶后才隔%.0f点"
                                       "\nv1.335双向锁仓：%s(v1.341默认关,避免抢★锁上限)｜多锁%d笔/空锁%d笔(上限%d)，★锁只进对冲池当弹药、不占网格"
                                       "\nv1.351达线停开+按笔数开N笔★锁：%s(单笔≥%.2f手→停开到清仓+首笔锁定网格N笔→反向开N笔×%.2f手★锁一对一;配对平掉不补开,清仓复位再来;闸仅留大单边)｜多%s/空%s"
                                       "\nv1.337反向锁仓：多%s/空%s(锁=已开出,重试中=被闸拦下每tick重试)"
                                       "\nv1.336锁单动态止盈：%s(浮盈≥%.0f点追踪,回落%.0f%%或停滞%d秒落袋；与网格止盈分开)",
                                       c0+1, CountGapPoints(c0), c1+1, CountGapPoints(c1),
                                       CntGap3PtsV5, CntGap4PtsV5, CountGapIncStartV1, CountGapIncStepV1,
                                       MaxNormalLotV1, MaxNormalLotV1, FixedGapPtsV2,
                                       (EnableDualLockV1 ? "开" : "关"),
                                       CountLockSide(SIDE_BUY), CountLockSide(SIDE_SELL), DualLockMaxPerSideV1,
                                       (EnableLotStopV1 ? "开" : "关"), LotStopLotV1, LotStopLockLotV1,   // v1.351 面板新增N笔手数占位
                                       (g_stop_lot[SIDE_BUY] ? "已停" : "正常"), (g_stop_lot[SIDE_SELL] ? "已停" : "正常"),
                                       (!g_stop_lot[SIDE_BUY] ? "-" : (LockCount(SIDE_SELL) > 0 ? "已锁" : "重试中")),
                                       (!g_stop_lot[SIDE_SELL] ? "-" : (LockCount(SIDE_BUY) > 0 ? "已锁" : "重试中")),
                                       (EnableLockTrailV1 ? "开" : "关"), LockTrailArmPtsV1,
                                       LockTrailGiveBackPctV1, LockTrailStallSecV1);
         swTip += "\n" + cntLine;
         swTxt += StringFormat("单数档%.0f/%.0f·", CountGapPoints(c0), CountGapPoints(c1));
      }
      // v1.270：动态网格间隔实时值（多/空各一条）；单数阶梯关掉时才显示，开时覆盖上面 v1.269 的固定档说明
      else if(EnableDynamicGridV1)
      {
         string dgLine;
         if(EnableAdxGapV1)
            dgLine = StringFormat("动态网格间隔：开（ADX分档 多%.0f点/空%.0f点；100~1500点，逆势×%.1f，放宽立即）",
                             g_dg_gap[0], g_dg_gap[1], AdxGapAdverseMultV1);
         else
            dgLine = StringFormat("动态网格间隔：开（多 %.0f点/空 %.0f点 = %.1f/%.1f美元；ATR×%.1f×ADX因子，钳制%.0f~%.0f点，平滑α%.1f）",
                             g_dg_gap[0], g_dg_gap[1], g_dg_gap[0]*_Point, g_dg_gap[1]*_Point,
                             GridBaseMultiplierV1, GridMinV1/_Point, GridMaxV1/_Point, GridSmoothAlphaV1);
         swTip += "\n" + dgLine;
         swTxt += StringFormat("网格%.0f/%.0f·", g_dg_gap[0], g_dg_gap[1]);
      }
      // v1.315 预测调节奏：实时分数 → 逆势侧加仓间隔倍率（顺势侧恒1.0）
      {
         string pgLine = StringFormat("预测调节奏v1.315：%s（分数%d/10，单边%s）→ 逆势侧加仓间隔倍率 多%.1f/空%.1f；"
                                      "≥%.0f分起拉大、%.0f分×%.1f；顺势侧与加仓手数不变",
                                      (EnablePredictGapV1 ? "开" : "关"), g_sc_val,
                                      (g_sc_dir > 0 ? "涨" : (g_sc_dir < 0 ? "跌" : "无")),
                                      PredictGapMult(SIDE_BUY), PredictGapMult(SIDE_SELL),
                                      PredictGapStartScoreV1, PredictGapFullScoreV1, PredictGapMaxMultV1);
         swTip += "\n" + pgLine;
      }
   }
   // v1.233：第二层功能已删除，说明行整行删除（按钮与分支早前已清）
   // v1.240：深水补丁已删除，原说明行整行移除
   // v1.228：11单限制/单边优先概念已删，全单过闸；顺势链 v1.212 起已禁用
   swTxt += "全单过闸（首单起过全部行情闸门）";
   // v1.199 明细折叠：记下开关段起点。折叠时把 n 回退到这里 → 开关段+风控段文字全不画；
   // 异常态行（暂停/停侧/熔断）与下方按钮区在其后攒行，不受影响。只折文字，不折按钮。
   int detail_start_n = n;
   // v1.182：开关明细全部直接铺开（取消抽屉），摘要行做分组标题
   RowAdd(t, c, f, sp, n, swTxt, CLR_KEY, 10, false, swTip);
   RowAddLines(t, c, f, sp, n, swTip, CLR_DIM, 9);

   // v1.174：风控 / 滑点 / 逆势拦截 / 新闻压成 1 行，异常态（暂停/停侧/熔断）单独 1 行
   string riskTip = "", riskTxt = "风控  ";

   {
      // v1.228：放行期已取消，所有单子都过闸；这里只显示两侧持仓笔数
      string one = StringFormat("全单过闸（无放行期）：多 %d 笔 · 空 %d 笔",
                                CountPositions(SIDE_BUY), CountPositions(SIDE_SELL));
      riskTip += "\n" + one;
      riskTxt += StringFormat("多%d/空%d · ", CountPositions(SIDE_BUY), CountPositions(SIDE_SELL));
   }

   // v1.237：震荡全放期硬锁已随逆势闸一并豁免（HaltBlocksSide 内 WideStallFree 优先），面板不再显示
   if(!bFree && (AdverseLocked(SIDE_BUY) || AdverseLocked(SIDE_SELL)))
   {
      string ls = "";
      if(AdverseLocked(SIDE_BUY))  ls += StringFormat("多侧剩 %d 分 ", (int)MathCeil((g_adv_lock_until[0]-TimeCurrent())/60.0));
      if(AdverseLocked(SIDE_SELL)) ls += StringFormat("空侧剩 %d 分 ", (int)MathCeil((g_adv_lock_until[1]-TimeCurrent())/60.0));
      int lside = AdverseLocked(SIDE_SELL) ? 1 : 0;
      bool minhold_pending = (AdverseLockMinHoldSec > 0 && g_adv_lock_from[lside] > 0 &&
                              (int)(TimeCurrent() - g_adv_lock_from[lside]) < AdverseLockMinHoldSec);
      if(minhold_pending)
      {
         int mleft = AdverseLockMinHoldSec - (int)(TimeCurrent() - g_adv_lock_from[lside]);
         if(mleft < 0) mleft = 0;
         ls += StringFormat(" · 最短锁定还需 %ds", mleft);
      }
      if(AdverseLockReleaseSec > 0 && g_adv_calm_from > 0 && !minhold_pending)
      {
         int left = AdverseLockReleaseSec - (int)(TimeCurrent() - g_adv_calm_from);
         if(left < 0) left = 0;
         ls += StringFormat(" · 提前解锁倒计时 %ds", left);
      }
      riskTip += "\n逆势硬锁：" + ls + "（首单/加仓全拦）";
      riskTxt += "硬锁" + ls + " · ";
   }

   // v1.233：顺势链功能 v1.212 已禁用，存量显示行整行删除（存量★顺单的识别/出场逻辑保留在后台）
   // v1.201：二层 M5 动量预测显示已删除（二层改走一层全套趋势闸，见上方 riskTxt/riskTip）

   if(EnableSlipDiag || SlipPausePoints > 0)
   {
      string stx = StringFormat("滑点检测：%s · 阈值%d点停%d秒 · 最近%+.1f 均值%+.1f 最大%+.1f（%d笔）",
                                (EnableSlipDiag ? "开" : "关"), SlipPausePoints, SlipPauseSec,
                                g_slip_last, (g_slip_cnt > 0 ? g_slip_sum / g_slip_cnt : 0.0),
                                g_slip_max, g_slip_cnt);
      if(g_slip_pause_until > TimeCurrent())
         stx += StringFormat(" · ⏸暂停剩%d秒", (int)(g_slip_pause_until - TimeCurrent()));
      riskTip += "\n" + stx;
      riskTxt += StringFormat("滑点最大%+.1f点%s · ", g_slip_max,
                              (g_slip_pause_until > TimeCurrent()
                               ? StringFormat("⏸剩%d秒", (int)(g_slip_pause_until - TimeCurrent())) : ""));
   }

   // 逆势下单拦截：原文进悬停，短行只留“哪一侧被拦/放行”
   // v1.237：震荡全放期一律显示「逆势放行·双向可下」，不喊拦截/⛔；大单边急停时照常显示拦截
   {
      if(bFree)
      {
         riskTip += "\n逆势下单：放行（震荡全放，多空两侧都可开新单/加仓；判出大单边急停才恢复拦截）";
         riskTxt += "逆势放行·双向可下 · ";
      }
      else
      {
         int dir = (g_adv_lock_dir != 0) ? g_adv_lock_dir :
                   ((g_tsm_dir != 0) ? g_tsm_dir : g_rev_conf_dir);
         int    adv = (dir > 0) ? SIDE_SELL : SIDE_BUY;
         string an  = (adv == SIDE_BUY ? "多" : "空");
         string atx;
         if(dir == 0)
            atx = "逆势下单拦截：待机（方向未明确，暂无逆势侧）";
         else if(AdverseLocked(adv))
         {
            int left = (int)(g_adv_lock_until[adv] - TimeCurrent());
            if(left < 0) left = 0;
            atx = StringFormat("逆势下单拦截：⛔%s单 · 硬锁剩%d秒（首单/加仓全拦）", an, left);
         }
         else if(CtBanActive(adv))
            // v1.230：删「超11笔自动开」——v1.228 起 11 笔概念已废止，禁令默认开、回调确认才解锁
            atx = StringFormat("逆势下单拦截：⛔%s单 · 禁令生效（%d笔）", an, CountPositions(adv));
         else
            atx = StringFormat("逆势下单拦截：%s单放行（%d笔；回调转向确认解锁）", an, CountPositions(adv));
         riskTip += "\n" + atx;
         if(dir == 0)                  riskTxt += "逆势待机 · ";
         else if(AdverseLocked(adv))   riskTxt += "⛔" + an + "硬锁 · ";
         else if(CtBanActive(adv))     riskTxt += "⛔" + an + "禁令 · ";
         else                          riskTxt += an + "放行 · ";
      }
   }

   // 新闻：关/无数据/窗口内/预警/下一事件，原文进悬停
   {
      string ntx, nshort;
      if(!EnableNewsFilter)
      {
         ntx = StringFormat("新闻过滤：关（重要性≥%d，%s，前%d/后%d分；预警关）",
                            NewsImportance, NewsCurrencies, NewsBeforeMin, NewsAfterMin);
         nshort = "关";
      }
      else if(g_news_next <= 0)
      {
         ntx = StringFormat("新闻过滤：开 · 无日历数据/暂无达标事件 → 不拦截（重要性≥%d，%s）",
                            NewsImportance, NewsCurrencies);
         nshort = "无数据";
      }
      else
      {
         datetime now = TimeCurrent();
         int mins = (int)((g_news_next - now) / 60);
         string when = TimeToString(g_news_next, TIME_DATE | TIME_MINUTES);
         if(g_news_hit)
         {
            ntx = StringFormat("新闻过滤：⛔%s %s 窗口内 → %s（前%d/后%d分）",
                               when, g_news_title,
                               (NewsBlockAdverseOnlyV1 ? "只停逆势侧·顺势照常开" : "暂停开新仓"),
                               NewsBeforeMin, NewsAfterMin);
            nshort = NewsBlockAdverseOnlyV1 ? "窗口内停逆势" : "窗口内停开";
         }
         else if(NewsWarnMin > 0 && mins <= NewsWarnMin && mins > NewsBeforeMin)
         {
            ntx = StringFormat("新闻预警：%s %s 还有 %d 分钟（前%d/后%d分停）",
                               when, g_news_title, mins, NewsBeforeMin, NewsAfterMin);
            nshort = StringFormat("预警%d分", mins);
         }
         else
         {
            if(mins < 0) mins = 0;
            ntx = StringFormat("新闻过滤：开 · 下一个 %s %s（%d分钟后，前%d/后%d分停）",
                               when, g_news_title, mins, NewsBeforeMin, NewsAfterMin);
            nshort = StringFormat("下个%d分后", mins);
         }
      }
      riskTip += "\n" + ntx;
      riskTxt += "新闻" + nshort + " · ";
   }

   if(StringLen(riskTxt) > 3 && StringSubstr(riskTxt, StringLen(riskTxt) - 3) == " · ")
      riskTxt = StringSubstr(riskTxt, 0, StringLen(riskTxt) - 3);
   // v1.182：风控明细全部直接铺开（取消抽屉），摘要行做分组标题
   RowAdd(t, c, f, sp, n, riskTxt,
          (g_slip_pause_until > TimeCurrent() || g_news_hit ? CLR_STOP : CLR_KEY), 10, false, riskTip);
   RowAddLines(t, c, f, sp, n, riskTip, CLR_DIM, 9);

   // v1.199 明细折叠：折叠时 n 回退到开关段起点 → 这两段文字整段不显示，按钮区照常绘制。
   if(g_detail_folded) n = detail_start_n;

   // 异常态单独一行，确保暂停/停侧/熔断不会被埋在长行里
   {
      string alarmTxt = "", alarmTip = "";
      if(g_paused)
      {
         alarmTxt += "暂停开单 · ";
         alarmTip += "\n已暂停开单（持仓仍按止盈线管理）";
      }
      if(BigTrendStopBlocks())
      {
         alarmTxt += "大行情止损·停开中 · ";
         string aStopDir = (g_bigstop_show_dir > 0 ? "上涨(已平空)" : (g_bigstop_show_dir < 0 ? "下跌(已平多)" : "已平逆势"));
         string aResume = (EnableStopResumeByMarketV1
                           ? StringFormat("最短%d秒后分数≤%.0f稳%d秒可提前恢复；切日兜底", StopResumeCoolSecV1, StopResumeScoreV1, StopResumeHoldSecV1)
                           : StringFormat("停开至 %s 切日恢复", TimeToString(g_bigstop_until)));
         alarmTip += StringFormat("\n分数≥%.0f持续%d秒触发：单边%s，只平逆势侧（顺势保留）；%s（强制放行不可解）",
                                  BigTrendStopScoreV2, BigTrendStopSecV1, aStopDir, aResume);
      }
      if(UniForceActive(SIDE_BUY) || UniForceActive(SIDE_SELL))
      {
         alarmTxt += "强制放行 · ";
         alarmTip += "\n有侧被强制放行中（「停X单·放」绿字），点该按钮可提前恢复逆势拦截";
      }
      if(g_side_off[0] || g_uni_off[0] || AutoSideOff(SIDE_BUY))
      {
         alarmTxt += "停多单 · ";
         alarmTip += g_side_off[0]
                     ? "\n已手动停多单开单（点「停多单」解除）"
                     : StringFormat("\n多单逆势被拦（%s）→「停多单」亮红；点按钮强制放行%d分钟",
                                    (StringLen(g_uni_why[0]) > 0 ? g_uni_why[0] : "单边"), UniForceOpenMinV1);
      }
      if(g_side_off[1] || g_uni_off[1] || AutoSideOff(SIDE_SELL))
      {
         alarmTxt += "停空单 · ";
         alarmTip += g_side_off[1]
                     ? "\n已手动停空单开单（点「停空单」解除）"
                     : StringFormat("\n空单逆势被拦（%s）→「停空单」亮红；点按钮强制放行%d分钟",
                                    (StringLen(g_uni_why[1]) > 0 ? g_uni_why[1] : "单边"), UniForceOpenMinV1);
      }
      if(alarmTxt != "")
      {
         if(StringLen(alarmTxt) > 3 && StringSubstr(alarmTxt, StringLen(alarmTxt) - 3) == " · ")
            alarmTxt = StringSubstr(alarmTxt, 0, StringLen(alarmTxt) - 3);
         RowAdd(t, c, f, sp, n, "⛔ " + alarmTxt, CLR_WARN, 10, false, alarmTip);
      }
   }

   // ---------------- 用真实像素测量排版 ----------------
   int rh[56];

   // 上一帧实测的「真实行高」：TextGetSize 与渲染偶尔有偏差，用它兜住，保证不压字。
   static int s_meas_h = 0;

   // v1.177：左栏宽度固定为「最长模板行」实测宽度——既不省略内容、按钮横坐标也不漂移。
   // 按钮改一竖后省出的横向空间全部让给左栏，常见长行都能完整显示。
   string twRef[5] = {
      "黄金网格 Pro v1.214 | 点差 99999 | 余额 999999999 净值 999999999 | 浮盈 -99999.99",
      "今日已落袋 -99999999.99",
      "新闻过滤：⛔2026-12-05 14:00 美国非农就业人数（30分钟后，前15/后15分停）",
      "逆势下单拦截：⛔多单 · 硬锁剩1200秒（首单/加仓全拦）",
      "全单过闸：首单起过全部行情闸门"
   };
   int textw = 0;
   for(int ri = 0; ri < 5; ri++) textw = MathMax(textw, TextW(twRef[ri], PanelFontSize));
   textw += 16;
   if(textw < 320) textw = 320;

   // v1.182：按钮全部显示、移到信息区下方横排。宽度由信息区决定，不再为右侧按钮列留空间。
   // 按钮宽取所有文案最大宽度，保证一行内等宽、不裁字
   // v1.212：删掉「顺势自动」按钮（功能已彻底禁用），数组 34→33
   // v1.229：删「第二层」「止盈摊平」「手数上限±0.1×4」「手动追单对冲×2」——对应文案清空，避免撑宽按钮
   string btxt[33] = {"暂停开单", "平多单", "平空单", "全部平仓",
                      (TrailAny() ? "动态止盈·开" : "动态止盈·关"), "解除停单", "停多单", "停空单",
                      "", "", "", "", "", "",   // 宽度测量占位：v1.327起动态止盈已拆多空独立按钮(GP_BN9/10)，见绘制数组
                      "恢复守卫", "", "", "", "", "", "", "", (g_th_on ? "健康度·开" : "健康度·关"), (g_ex_on ? "衰竭·开" : "衰竭·关"),
                      "", "",                       // v1.228：删「补仓1笔」「11单限制」按钮，仅留宽度测量占位
                      "",                           // v1.229：删「止盈摊平」
                      "",                           // v1.240：删「深水补丁」按钮
                      "", "",                       // v1.229：删「多单追单对冲」「空单追单对冲」手动按钮
                      ((g_hedge_lot[SIDE_BUY]  || g_hedge_auto[SIDE_BUY]  || g_hedge_trap[SIDE_BUY])  ? "多对冲·开" : "多对冲·关"),
                      ((g_hedge_lot[SIDE_SELL] || g_hedge_auto[SIDE_SELL] || g_hedge_trap[SIDE_SELL]) ? "空对冲·开" : "空对冲·关"),
                      ""};
   int blw = 0;
   for(int i = 0; i < 33; i++) blw = MathMax(blw, TextW(btxt[i], 10));
   int btn_bw = blw + 20;                 // 单个按钮宽度
   if(btn_bw < 92) btn_bw = 92;

   int cw  = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int chh = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);

   // 三档间距：正常 → 紧凑 → 极紧。图表矮时自动降档，保证按钮不被画布底边裁掉
   int gapv[3] = {8, 5, 3};
   int sepv[3] = {14, 9, 6};
   int padv[3] = {15, 11, 8};

   int pad = padv[0], sepH = sepv[0];
   int w = 0, h = 0;

   for(int pass = 0; pass < 3; pass++)
   {
      pad  = padv[pass];
      sepH = sepv[pass];
      int rowmin = (s_meas_h > 0 ? s_meas_h : 0) + gapv[pass];

      for(int i = 0; i < n; i++)
      {
         if(sp[i]) { rh[i] = sepH; continue; }
         rh[i] = MathMax(TextH(t[i], f[i]) + gapv[pass], rowmin);
         // v1.229：「今日已落袋」行单独加高到 28px，容纳 26px 的明细隐藏按钮，按钮不压下一行长文字
         if(i == todayRow) rh[i] = MathMax(rh[i], 28);
      }

      int rows_h = 0;
      for(int i = 0; i < n; i++) rows_h += rh[i];

      // v1.182：按钮横排在信息区下方。面板宽度取「信息区宽度」与「至少4列按钮宽度」的较大者。
      w = textw + 10 + pad * 2;
      int needBtnW = 4 * (btn_bw + 6) + pad * 2;        // 至少放得下 4 列按钮
      if(w < needBtnW) w = needBtnW;
      int inner = w - pad * 2;                          // 按钮区可用宽度
      int btn_cols = (inner + 6) / (btn_bw + 6);        // 每行能放的按钮数（含 6px 间隙）
      if(btn_cols < 1) btn_cols = 1;
      if(btn_cols > 6) btn_cols = 6;                    // 最多 6 列，避免面板过宽
      int btn_rows = (20 + btn_cols - 1) / btn_cols;    // v1.232：19 网格按钮+1 独立明细按钮共几行
      int btn_area_h = 8 + btn_rows * 28;               // 按钮区高（上方留 8px 间隙）
      h = pad + 10 + 26 + rows_h + btn_area_h + pad;

      if(chh <= 200 || h <= chh - 12) break;    // 装得下就停
   }

   if(cw > 200 && w > cw - 16) w = cw - 16;
   if(w < 240) w = 240;

   // ---------------- 四角定位 ----------------
   int x = PanelX, y = PanelY;
   if(PanelCorner == CORNER_RIGHT_UPPER || PanelCorner == CORNER_RIGHT_LOWER) x = cw - w - PanelX;
   if(PanelCorner == CORNER_LEFT_LOWER  || PanelCorner == CORNER_RIGHT_LOWER) y = chh - h - PanelY;
   if(x < 0) x = 0;
   if(chh > 200 && y + h > chh - 6) y = MathMax(6, chh - h - 6);   // 整体上移，绝不裁内容
   if(y < 0) y = 0;
   g_panel_right_px = x + w;      // 供止盈线裁剪用：线段左端不越过这条像素线
   g_panel_left_px  = x;

   // ---------------- 绘制 ----------------
   UI_Rect("GP_BG", x, y, w, h, PanelBg);

   int cy = y + pad;
   int foldBtnY = -1;   // v1.202：空单持仓信息最后一行的 y，明细按钮锚点
   int diagBtnY = -1;   // v1.213：大单边预测行的 y，红框诊断明细隐藏按钮锚点
   for(int i = 0; i < n; i++)
   {
      if(i == holdLastTextRow) foldBtnY = cy;
      if(i == diagAnchorRow)   diagBtnY = cy;
      if(sp[i])
      {
         UI_Rect("GP_SP" + IntegerToString(i), x + pad, cy + sepH / 2, MathMax(40, textw), 1, C'48,56,70');
         ObjectDelete(0, "GP_R" + IntegerToString(i));
      }
      else
      {
         string rname = "GP_R" + IntegerToString(i);
         UI_Label(rname, x + pad, cy, t[i], c[i], f[i]);
         // v1.177：完整显示不省略；悬停仍保留压缩前的完整明细
         string tip = (g_row_tip[i] != "" ? g_row_tip[i] : t[i]);
         ObjectSetString(0, rname, OBJPROP_TOOLTIP, tip);
         ObjectDelete(0, "GP_SP" + IntegerToString(i));
      }
      cy += rh[i];
   }
   for(int i = n; i < 56; i++)
   {
      ObjectDelete(0, "GP_R"  + IntegerToString(i));
      ObjectDelete(0, "GP_SP" + IntegerToString(i));
   }

   // 回采真实渲染行高，供下一帧校正（标签未绘制时返回 0，忽略即可）
   {
      int mh = 0;
      for(int i = 0; i < n; i++)
      {
         if(sp[i]) continue;
         string on = "GP_R" + IntegerToString(i);
         if(ObjectFind(0, on) < 0) continue;
         mh = MathMax(mh, (int)ObjectGetInteger(0, on, OBJPROP_YSIZE));
      }
      if(mh > 0 && mh < 60) s_meas_h = mh;   // 单行不可能超过 60px，异常值直接丢弃
   }

   // ---------------- v1.182：按钮全部显示，横排在信息区下方 ----------------
   int bh  = 26;
   int vst = 28;                                       // 行距
   int inner = w - pad * 2;
   int btn_cols = (inner + 6) / (btn_bw + 6);
   if(btn_cols < 1) btn_cols = 1;
   if(btn_cols > 6) btn_cols = 6;
   int by  = cy + 8;                                   // 信息区最后一行下方 8px 开始

   // v1.327：动态止盈拆成多/空两个独立按钮（GP_BN9多 / GP_BN10空），撤原来的总按钮 GP_BN5；10 个按钮
   int    bnum[10] = {1,2,3,4,7,8,9,10,33,34};
   string btxt2[10] = {g_paused ? "继续开单" : "暂停开单", "平多单", "平空单", "全部平仓",
                       (UniForceActive(SIDE_BUY) ? "停多单·放" : (g_side_off[SIDE_BUY] || g_uni_off[SIDE_BUY] || AutoSideOff(SIDE_BUY)) ? "停多单·停" : "停多单"),
                       (UniForceActive(SIDE_SELL) ? "停空单·放" : (g_side_off[SIDE_SELL] || g_uni_off[SIDE_SELL] || AutoSideOff(SIDE_SELL)) ? "停空单·停" : "停空单"),
                       (g_trail_side[SIDE_BUY] ? "多止盈·开" : "多止盈·关"),
                       (g_trail_side[SIDE_SELL] ? "空止盈·开" : "空止盈·关"),
                       ((g_hedge_lot[SIDE_BUY]  || g_hedge_auto[SIDE_BUY]  || g_hedge_trap[SIDE_BUY])  ? "多对冲·开" : "多对冲·关"),
                       ((g_hedge_lot[SIDE_SELL] || g_hedge_auto[SIDE_SELL] || g_hedge_trap[SIDE_SELL]) ? "空对冲·开" : "空对冲·关")};
   for(int i = 0; i < 10; i++)
   {
      int col = i % btn_cols;
      int row = i / btn_cols;
      int bx  = x + pad + col * (btn_bw + 6);
      int byy = by + row * vst;
      UI_Button("GP_BN" + IntegerToString(bnum[i]), bx, byy, btn_bw, bh, btxt2[i], C'42,48,60', PanelFg);
   }

   // v1.202：明细展开/收起按钮单独钉在空单持仓信息行右侧（红框处）。
   // 锚点行在折叠段之前，展开/折叠都不移动这个按钮。宽度用统一 btn_bw，不裁字。
   if(foldBtnY >= 0)
      UI_Button("GP_BN35", x + w - pad - btn_bw, foldBtnY, btn_bw, bh,
                (g_detail_folded ? "明细·展开" : "明细·收起"), C'42,48,60', PanelFg);

   // v1.229：趋势诊断明细隐藏按钮，钉在「今日已落袋」行右侧（该行文字短空白够，行高已加至 28px 容纳按钮）
   if(diagBtnY >= 0)
      UI_Button("GP_BN36", x + w - pad - btn_bw, diagBtnY, btn_bw, bh,
                (g_diag_hidden ? "明细·显示" : "明细·隐藏"), C'42,48,60', PanelFg);

   // v1.182：移除「详情」「收起」按钮，面板固定展开
   ObjectDelete(0, "GP_DETAIL");
   ObjectDelete(0, "GP_FOLD");
   ObjectDelete(0, "GP_FOLD_R");
}

//==================================================================
// 生命周期
//==================================================================
bool ParseLots()
{
   ArrayFree(g_lots);
   string parts[];
   int n = StringSplit(CustomLotsList, ',', parts);
   if(n <= 0)
   {
      ArrayResize(g_lots, 1);
      g_lots[0] = NormalizeLots(InitialLots);
      return false;
   }
   ArrayResize(g_lots, n);
   for(int i = 0; i < n; i++)
   {
      string s = parts[i];
      StringTrimLeft(s);
      StringTrimRight(s);
      double v = StringToDouble(s);
      if(v <= 0.0) v = InitialLots;
      g_lots[i] = NormalizeLots(v);
   }
   return true;
}

int OnInit()
{
   trade.SetExpertMagicNumber((ulong)MagicNumberV2);
   trade.SetDeviationInPoints(SlippagePoints);
   trade.SetTypeFillingBySymbol(_Symbol);
   trade.SetAsyncMode(false);
   trade.LogLevel(LOG_LEVEL_ERRORS);

   ParseLots();
   for(int s = 0; s < 2; s++)
   {
      g_lock_until[s]  = 0;
      g_lock_from[s]   = 0;
      g_reopen_after[s] = 0;
      g_trim_flat_until[s] = 0;    // v1.215：重挂清掉超线清仓冷却（可由面板手动全平后立即重开）
   }
   // v1.267 组合止损栈：净值峰值以挂载时刻为准（切日由 ComboRiskGuard 重置）
   g_combo_peak_eq   = AccountInfoDouble(ACCOUNT_EQUITY);
   if(g_combo_peak_eq <= 0.0) g_combo_peak_eq = AccountInfoDouble(ACCOUNT_BALANCE);
   g_combo_eq_day    = 0;
   g_combo_vol_until = 0;
   g_combo_day_stop  = 0;
   g_combo_day_id    = 0;
   for(int cs = 0; cs < 2; cs++) { g_combo_side_lock[cs] = 0; g_combo_rev_since[cs] = 0; g_combo_rev_dir[cs] = 0; }
   // v1.310 大行情止损状态归零（重挂=无停开、无计时）
   BigTrendStopClear();     // v1.318 统一清（含新增的 trig/resume；v1.317 show_dir 一并清）
   // v1.268 动态上限状态归零（重挂=从基准档起算）
   for(int dc = 0; dc < 2; dc++) { g_dyncap_level[dc] = 0; g_dyncap_since[dc] = 0; g_dyncap_log_t[dc] = 0; }
   for(int dc = 0; dc < 2; dc++) { g_dg_gap[dc] = 0.0; g_dg_log_t[dc] = 0; g_dg_last_tf[dc] = 1.0; }  // v1.270 动态网格

   g_paused   = false;
   g_guard_on = EnableBigTrendGuard;
   g_haltpri_on = true;   // v1.228 单边优先按钮已删，恒开：急停禁逆势由 HaltBlocksSide 自身逻辑执行，与放行无关

   g_h_adx_h1  = iADX(_Symbol, PERIOD_H1, 14);
   g_h_adx_m15 = iADX(_Symbol, PERIOD_M15, 14);
   g_h_ema55   = iMA(_Symbol, PERIOD_H1, 55, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema21_h1 = iMA(_Symbol, PERIOD_H1, 21, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema200_h1 = iMA(_Symbol, PERIOD_H1, 200, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema21_m = iMA(_Symbol, PERIOD_M15, 21, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema55_m = iMA(_Symbol, PERIOD_M15, 55, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema50_h4 = iMA(_Symbol, PERIOD_H4, 50, 0, MODE_EMA, PRICE_CLOSE);
   g_h_atr     = iATR(_Symbol, PERIOD_H1, 14);
   g_h_atr_fast = iATR(_Symbol, PERIOD_H1, 5);
   g_h_atr_slow = iATR(_Symbol, PERIOD_H1, 20);
   g_h_atr_h4  = iATR(_Symbol, PERIOD_H4, 14);
   g_h_atr_m15 = iATR(_Symbol, PERIOD_M15, 14);
   g_h_atr_m5   = iATR(_Symbol, PERIOD_M5, 14);   // v1.314 M5前兆判据归一化
   g_h_ema21_m5 = iMA(_Symbol, PERIOD_M5, 21, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema21_m15 = iMA(_Symbol, PERIOD_M15, 21, 0, MODE_EMA, PRICE_CLOSE);
   g_h_atr15_f  = iATR(_Symbol, PERIOD_M15, 5);
   g_h_atr15_s  = iATR(_Symbol, PERIOD_M15, 20);
   // v1.270 动态网格：RSI14 + EMA20/60（H1，已完成K线）
   g_h_rsi14_dg = iRSI(_Symbol, PERIOD_H1, 14, PRICE_CLOSE);
   g_h_ema20_dg = iMA(_Symbol, PERIOD_H1, 20, 0, MODE_EMA, PRICE_CLOSE);
   g_h_ema60_dg = iMA(_Symbol, PERIOD_H1, 60, 0, MODE_EMA, PRICE_CLOSE);

   if(g_h_adx_h1 == INVALID_HANDLE || g_h_atr == INVALID_HANDLE ||
      g_h_ema50_h4 == INVALID_HANDLE || g_h_ema200_h1 == INVALID_HANDLE)
   {
      Print("指标句柄创建失败，EA 退出");
      return INIT_FAILED;
   }

   PrintFormat("=== 黄金网格 Pro " EA_VER " 启动 ===  品种=%s 点值=%.5f 手数档=%d",
               _Symbol, _Point, ArraySize(g_lots));
   Print("参数整理v1.311：143个废弃/备用参数已从面板隐藏(代码与默认值保留、行为不变)；诊断CSV自检与当前生效参数保留");
   PrintFormat("预测加深v1.314：实时升分封顶%d(原6) 强实时≥%.1f×ATR直达8分止损 | 权重 大周期25/中周期25/推进40/波动10 | M5前兆:%s(现价偏离M5 EMA21≥%.1f×M5ATR)",
               RealtimeBoostCapV2, RtBoostStopAtrV2,
               (EnableM5FrontV1 ? "开" : "关"), M5FrontAtrMultV1);
   PrintFormat("快慢分档v1.320：快信号(急冲/直冲/M5前兆)≥%.1f×ATR→8分治误报；慢信号(慢趋势/回撤转向)≥%.1f×ATR→8分保慢逆势识别；5/6分档不变",
               RtBoostStopAtrV2, RtBoostSlowStopAtrV1);
   Print("保护全关v1.325：用户要求不要任何强平/熔断保护，只靠评分拦截。7分平逆势=%s 最后防线(25%整侧强平+熔断)=%s 只减不加(12%)=%s 逐步减仓=关 —— 全关；仅保留禁逆势闸(6分拦逆势开仓)+评分拦截+止盈解套。警告:一次单边可亏光本金，无自动止损");
   PrintFormat("分数闸v1.322：禁逆势闸=%.0f分(≥6先拦逆势开仓，仍生效)；平逆势闸=%.0f分已关(参数EnableBigTrendStopV4=false)",
               ScoreBlockPtsV3, BigTrendStopScoreV2);
   PrintFormat("递增间隔v1.324：第21笔起改为递增间隔，起始%.0f点/每多一笔+%.0f点（21笔%.0f→22笔%.0f→23笔%.0f…），封顶%s；1~20笔固定档(100/100/100/200)不变",
               CountGapIncStartV1, CountGapIncStepV1, CountGapIncStartV1,
               CountGapIncStartV1+CountGapIncStepV1, CountGapIncStartV1+2*CountGapIncStepV1,
               (CountGapIncCapV1 > 0.0 ? StringFormat("%.0f点", CountGapIncCapV1) : "不封顶"));
   PrintFormat("加仓间隔v1.334：封顶后固定间隔由2500→%.0f点(参数改名FixedGapPtsV2,强制图表加载新默认值防旧值2500残留)；手数未封顶仍照密集分档(100/200/递增),补仓/深套切换点不变",
               FixedGapPtsV2);
   PrintFormat("双向锁仓v1.335：%s（v1.341起默认关:它网格铺到封顶%.2f手就反向开%.2f手★锁但不停网格,锁仓堆到上限%d笔会占满★锁出口→v1.336真正要的反向锁反被拦;关掉后由单笔停开独占★锁出口);★锁单隔离网格体系(不计手数/阶梯/均价/止盈/硬顶),只进对冲池当弹药；⚠️锁仓双向吃库存费+占双倍保证金",
               (EnableDualLockV1 ? "开" : "关"), MaxNormalLotV1, DualLockLotV1, DualLockMaxPerSideV1);
   PrintFormat("达线停开+按笔数开N笔★锁v1.351：%s（某侧网格池【单笔手数≥%.2f手】→该侧首单+加仓全停到清仓；首次达线锁定该侧网格笔数N,反向开 N笔×%.2f手★锁,一笔对被套一笔,开够N笔为止｜v1.351一对一同步:配对平掉一笔被套+一笔★锁后【不再补开】,取消v1.345复位续开;清仓统一复位计数再来一轮）｜v1.346死锁修复:开★锁独立于hitByLot,0.09被平/maxLot回落也照开｜v1.347止盈小单优先:单笔≥%.2f手达线锚点(0.09)豁免,强平/止损/手动全平仍全平｜v1.348配对解套排除锚点(≥0.09网格单),★锁非锚点仍专用弹药｜v1.349对冲顺序:解套目标按手数从大到小平(0.08→…→0.01),锚点0.09最后收尾(同手数FIFO),盈利弹药池排除锚点｜闸口只留大单边",
               (EnableLotStopV1 ? "开" : "关"), LotStopLotV1, LotStopLockLotV1, LotStopLotV1);
   PrintFormat("重试+诊断v1.338：反向锁仓被闸拦下后每tick重试直到成功(成功才停)；每道闸拦截原因打【反向锁仓拦截】；【达线诊断】改为数值变化或每%d秒心跳一次(不再每秒刷屏)——回测请看「专家」页",
               StopDiagSecV1);
   PrintFormat("锁单独立动态止盈v1.345：%s（v1.345默认关:★锁单不再独立止盈落袋,专职留作对冲弹药,等配对解套时一起平;旧浮盈≥%.0f点回落%.0f%%/停滞%d秒落袋逻辑保留备用）",
               (EnableLockTrailV1 ? "开" : "关"), LockTrailArmPtsV1, LockTrailGiveBackPctV1,
               LockTrailStallSecV1);
   PrintFormat("单笔达线对冲v1.351：%s（单笔达%.2f手→开该侧解套对冲[多对一/一对一,净额≥0.05才动手],持续对冲到清仓不再回落关；★锁按网格笔数N一次开够、配对平掉不补开(v1.351一对一),不补回锁=%s）",
               (EnableHedgeOnLotV1 ? "开" : "关"), HedgeLotOnV1,
               (EnableHedgeOnLotV1 ? "随达线生效" : "关"));
   PrintFormat("动态止盈多空v1.327：撤「动态止盈」总按钮，拆成「多止盈·开/关」(GP_BN9切多侧)与「空止盈·开/关」(GP_BN10切空侧)两个独立按钮，各切各侧互不影响；底层g_trail_side[0/1]本就独立；总开关EnableDynTrailV1=%s(关=需在参数面板手动开true按钮才生效)",
               (EnableDynTrailV1 ? "开" : "关"));
   PrintFormat("防爆仓v1.328：总浮亏闸=%s(本金%.1f%%→金额动态换算,双向浮亏触线全侧停开新单,只拦不加不平仓)；单边硬顶=%.2f手(38档约11.5手不误伤；深套反推后补兜底钳制)。⚠️仍无自动强平——极端单边不回头时已有仓浮亏可能继续扩大，仅停止新增敞口",
               (MaxTotalLossPctV1 > 0.0 ? "开" : "关"), MaxTotalLossPctV1,
               (SideHardCapLotsV1 > 0.0 ? MathMin(MaxLotsPerSideV4, SideHardCapLotsV1) : MaxLotsPerSideV4));
   Print("递增优先v1.326：深套不再把加仓间隔砍到100点(原TrapMode的MathMin已废)，第21笔起递增500→750→1000…一路走到底；深套仅保留手数反推TrapLotForNext。用户反馈原递增只生效一次(750后回100)");
   PrintFormat("预测调节奏v1.315：%s（仅逆势侧）分数≥%.0f起拉大加仓间隔→%.0f分×%.1f倍；顺势/横盘/低分不变、手数结构不动",
               (EnablePredictGapV1 ? "开" : "关"), PredictGapStartScoreV1, PredictGapFullScoreV1, PredictGapMaxMultV1);
   PrintFormat("稳健方向v1.316：%s（关=退回v1.315瞬时回撤即可翻方向）；现价回撤/直冲与收盘方向相反时需≥%.1f×ATR才算真反转才翻向，上涨途中回调不再被判下跌全平",
               (EnableStableDirV1 ? "开" : "关"), StableDirRevConfirmAtrV1);
   Print("面板修复v1.317：大行情止损触发后方向不再恒显示下跌（改用触发时方向快照显示；仅显示层，交易逻辑不变）");
   // 实际下单序列：首单固定 InitialLots，之后逐笔吃阶梯 → 启动时打前 14 笔方便肉眼核对
   string ladd = "";
   for(int k = 1; k <= 14; k++)
   {
      int gi = MathMin(k - 2, ArraySize(g_lots) - 1);
      double L = (k == 1) ? NormalizeLots(InitialLots) : g_lots[gi];
      ladd += (k > 1 ? "、" : "") + DoubleToString(L, 2);
   }
   PrintFormat("手数序列（前14笔）：%s", ladd);
   if(EnableFixedLotV2)
      PrintFormat("固定手数v1.308：开（备用：主网格统一%.2f手，绕开38档阶梯）", NormalizeLots(FixedLotValueV2));
   else
      PrintFormat("固定手数v1.308：关（走38档阶梯；v1.313已取消全部下单上限：手数不封顶/笔数不限/单笔不限，阶梯一路到1.0手）");
   g_tc_auto_on  = false;                // v1.212：顺势链彻底禁用，运行时开关恒关（入口已 return false 双保险）
   // v1.183 追势单：全局变量名按 magic+品种隔离，重挂 EA / 换图表都保留当日计数
   g_rush_gv_cnt = "GP_RUSH_CNT_" + IntegerToString(MagicNumberV2) + "_" + _Symbol;
   g_rush_gv_day = "GP_RUSH_DAY_" + IntegerToString(MagicNumberV2) + "_" + _Symbol;
   // v1.212：追势单已彻底禁用，不再打印开单参数（存量单的全局变量初始化保留）
   Print("追势单：已彻底禁用（v1.212）；存量单照常管理出场");
   double _eff_cap = (SideHardCapLotsV1 > 0.0) ? MathMin(MaxLotsPerSideV4, SideHardCapLotsV1) : MaxLotsPerSideV4;
   g_cap_side[0] = _eff_cap;
   g_cap_side[1] = _eff_cap;
   PrintFormat("单边累计上限 %.2f 手（v1.328硬顶%.2f手,38档铺满约11.5手不误伤）；笔数上限已取消(实质无限)",
               _eff_cap, SideHardCapLotsV1);
   PrintFormat("加仓间隔（v1.242 按笔数分档）：每侧前 %d 单 %.0f 点 / 第 %d 单起 %.0f 点",
               IntervalSwitchCount, FixedInterval1, IntervalSwitchCount + 1, FixedInterval2);
   PrintFormat("v1.262 单边顺势侧0.02起逐笔拉大间隔：%s（首笔0.02→%.0f点，之后每多一笔+%.0f，不封顶；0.01照旧、逆势侧维持全拦）",
               (EnableWideGapTrendV1 ? "开" : "关"), WideGapTrendBaseV1, WideGapTrendStepV1);
   PrintFormat("滑点检测：%s，超阈%d点暂停%d秒；新闻过滤：%s（%s 重要性≥%d 前%d/后%d分，提前%d分预警，取不到日历自动不拦）",
               (EnableSlipDiag ? "开" : "关"), SlipPausePoints, SlipPauseSec,
               (EnableNewsFilter ? "开" : "关"), NewsCurrencies, NewsImportance, NewsBeforeMin, NewsAfterMin, NewsWarnMin);
   if(UsePerOrderTPV3)
      PrintFormat("止盈：逐单独立（对齐参考EA）每笔 = 自身开仓价 ± (%.0f - %.0f×序号) 点",
                  InitialTpPoints, DecreaseTpPoints);
   else
      PrintFormat("止盈：整方向一条线 = 均价 ± (%.0f - %.0f×笔数)，保底 点差+%.0f 点；深套压缩 %s（第%d笔起 %d笔内压向%.0f点）",
                  InitialTpPoints, DecreaseTpPoints, TpMinProfitPoints,
                  (EnableDeepTpCompressV1 ? "开" : "关"), DeepTpCompressStartV1, DeepTpCompressSpanV1, DeepTpTargetPtsV1);
   PrintFormat("手数-间隔联动：%s（v1.292默认关；第%d笔起，间隔200点×%.1f / 500点×%.1f；固定附加%.2f手）",
               (EnableLotGapLinkV2 ? "开" : "关"), LotGapLinkStartV2,
               1.0 + LotGapLinkFactorV3, 1.0 + LotGapLinkFactorV3 * 4.0, DeepAddLotsV2);
   PrintFormat("价格锚点两段v1.308：%s（用户要求不分前后端→默认关；开=旧前后段备用；关=走单数阶梯间隔、无后段续加）",
               (EnableAnchorGridV2 ? "开" : "关"));
   PrintFormat("浮亏分档间隔v1.294：浅套稀松 %s（浮亏0~-%.0f刀且≥%d笔 → 间隔%.0f点）；深套密集 %s（浮亏≤-%.0f刀 → 间隔%.0f点；目标距现价%.0f点；分%d笔、单笔≤%.2f手、总量≤%.0f手；收敛缓冲%.0f点、收敛后单笔≤%.2f手）",
               (EnableShallowSparseV1 ? "开" : "关"), TrapTriggerLossV2, TrapStartCountV1, ShallowSparseGapPtsV1,
               (EnableTrapModeV1 ? "开" : "关"), TrapTriggerLossV2,
               TrapGapPtsV1, TrapTargetDistPtsV1, TrapStepsV1, TrapMaxLotPerOrderV2, TrapMaxSideLotsV2,
               TrapConvergeBufPtsV1, TrapConvergedCapLotV1);
   PrintFormat("大单边预测：%s  逆势停加 %d/10 分 / 逆势停首单 %d/10 分 / 双向停单 %d/10 分（保持 %d 分钟）",
               (EnableBigTrendGuard ? "开启" : "关闭"), GuardBlockAddScoreV2, GuardBlockFirstScoreV2,
               GuardStopAllScoreV4, GuardStopAllMinutes);
   PrintFormat("分数独立硬闸v1.303：%s（分数≥%.0f且逆势侧 → 拦首单+加仓，绕过裸奔总闸；分数<%.0f维持裸奔；强制放行让行）",
               (EnableScoreBlockV2 ? "开" : "关"), ScoreBlockPtsV3, ScoreBlockPtsV3);
   PrintFormat("大行情止损v1.318：%s（分数≥%.0f持续%d秒 → 只平逆势侧+停开；恢复：%s；绕过裸奔总闸、强制放行不可解；与7分逆势闸独立）",
               (EnableBigTrendStopV4 ? "开" : "关"), BigTrendStopScoreV2, BigTrendStopSecV1,
               (EnableStopResumeByMarketV1
                ? StringFormat("按行情：停≥%d秒且分数≤%.0f稳%d秒即复开（切日兜底）", StopResumeCoolSecV1, StopResumeScoreV1, StopResumeHoldSecV1)
                : "仅切日恢复(旧行为)"));
   PrintFormat("急停快线：%s（A 三根推进≥2.0×ATR 且拉伸≥2.0×ATR 同向 / B 三根推进≥1.5×ATR 且连续≥%d 根同向收盘；命中任一即双向停单）",
               (GuardFastStop ? "开" : "关"), ConsecutiveCloses);
   PrintFormat("冲突急停：%s（单向判据 ≥%d 个但净分 ≤%d → 双向停单；续期上限 %d 次）",
               (GuardConflictStop ? "开" : "关"), GuardConflictMinFeat, GuardConflictMaxScore, GuardMaxRenew);
   PrintFormat("自检：%s（回放 %d 根 M15，前瞻 %d 根）；CSV 采样 %s（每 %d 分钟）",
               (RunTrendSelfCheck ? "开" : "关"), TrendCheckBars, ForwardBars,
               (LogTrendCsv ? "开" : "关"), TrendCsvMinutes);
   PrintFormat("停单后处理：%s",
               (GuardCloseLossPercent > 0.0
                ? StringFormat("逆势侧浮亏≥%.0f%% 强平 + 锁 %d 分钟", GuardCloseLossPercent, GuardLockMinutes)
                : "只停不砍，持仓照常跑止盈"));
   PrintFormat("重开延迟 %d 秒；点差上限 %.0f 点；单边最多 %d 笔",
               ReopenDelaySeconds, MaxSpreadPoints, MaxPositionsPerSideV6);

   // 账户环境自检：这套引擎靠「同一方向多笔独立持仓」，净额账户会被合并成一笔，必须提示
   ENUM_ACCOUNT_MARGIN_MODE mm = (ENUM_ACCOUNT_MARGIN_MODE)AccountInfoInteger(ACCOUNT_MARGIN_MODE);
   double bal0 = AccountInfoDouble(ACCOUNT_BALANCE);
   double lev  = (double)AccountInfoInteger(ACCOUNT_LEVERAGE);
   double margin_per_lot = 0.0;
   double px0  = (Ask() > 0.0 ? Ask() : 1.0);
   if(!OrderCalcMargin(ORDER_TYPE_BUY, _Symbol, 1.0, px0, margin_per_lot))
      margin_per_lot = 0.0;
   PrintFormat("账户：余额 %.2f  杠杆 1:%.0f  保证金模式 %s  每 1.0 手占用保证金 %.0f",
               bal0, lev,
               (mm == ACCOUNT_MARGIN_MODE_RETAIL_HEDGING ? "对冲（正常）" : "净额（异常）"),
               margin_per_lot);
   // v1.274 安全修复：净额账户由「仅警告」改为「拒绝初始化」。
   // 双向网格依赖同向多笔独立持仓；净额账户会合并成一笔，笔数/均价/手数阶梯全部失真，
   // 继续运行等于在不兼容环境里裸奔（含组合风控也会因无法平单侧而失效）。
   if(mm != ACCOUNT_MARGIN_MODE_RETAIL_HEDGING)
   {
      Print("❌ 致命：当前账户不是对冲模式（净额/交易所净额）。网格会被合并成一笔持仓，策略失效，EA 拒绝初始化。请换对冲账户。");
      return INIT_FAILED;
   }
   if(margin_per_lot > 0.0 && bal0 > 0.0)
      PrintFormat("按余额与 80%% 可用保证金估算：单边最多约 %.2f 手（手数阶梯名义上限 %.2f 手）",
                  bal0 / margin_per_lot * 0.8, MaxLotsPerSideV4);

   ObjectsDeleteAll(0, "GP_");   // 清掉上一版布局残留的对象，避免新旧标签叠在一起
   PanelUpdate(true);
   ChartRedraw();
   EventSetTimer(1);             // 没有 tick 时也能刷新面板/推进停单计时
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   ObjectsDeleteAll(0, "GP_");
   if(g_h_adx_h1  != INVALID_HANDLE) IndicatorRelease(g_h_adx_h1);
   if(g_h_adx_m15 != INVALID_HANDLE) IndicatorRelease(g_h_adx_m15);
   if(g_h_ema55   != INVALID_HANDLE) IndicatorRelease(g_h_ema55);
   if(g_h_ema21_h1 != INVALID_HANDLE) IndicatorRelease(g_h_ema21_h1);
   if(g_h_ema200_h1 != INVALID_HANDLE) IndicatorRelease(g_h_ema200_h1);
   if(g_h_ema21_m != INVALID_HANDLE) IndicatorRelease(g_h_ema21_m);
   if(g_h_ema55_m != INVALID_HANDLE) IndicatorRelease(g_h_ema55_m);
   if(g_h_ema50_h4 != INVALID_HANDLE) IndicatorRelease(g_h_ema50_h4);
   if(g_h_atr     != INVALID_HANDLE) IndicatorRelease(g_h_atr);
   if(g_h_atr_fast != INVALID_HANDLE) IndicatorRelease(g_h_atr_fast);
   if(g_h_atr_slow != INVALID_HANDLE) IndicatorRelease(g_h_atr_slow);
   if(g_h_atr_h4  != INVALID_HANDLE) IndicatorRelease(g_h_atr_h4);
   if(g_h_atr_m15 != INVALID_HANDLE) IndicatorRelease(g_h_atr_m15);
   if(g_h_atr_m5   != INVALID_HANDLE) IndicatorRelease(g_h_atr_m5);   // v1.314
   if(g_h_ema21_m5 != INVALID_HANDLE) IndicatorRelease(g_h_ema21_m5);
   if(g_h_ema21_m15 != INVALID_HANDLE) IndicatorRelease(g_h_ema21_m15);
   if(g_h_atr15_f  != INVALID_HANDLE) IndicatorRelease(g_h_atr15_f);
   if(g_h_atr15_s  != INVALID_HANDLE) IndicatorRelease(g_h_atr15_s);
   // v1.270 动态网格
   if(g_h_rsi14_dg != INVALID_HANDLE) IndicatorRelease(g_h_rsi14_dg);
   if(g_h_ema20_dg != INVALID_HANDLE) IndicatorRelease(g_h_ema20_dg);
   if(g_h_ema60_dg != INVALID_HANDLE) IndicatorRelease(g_h_ema60_dg);
   ChartRedraw();
}

//==================================================================
// v1.268 动态上限：顺势侧恒基准3.0手；逆势侧随权威分数收紧
//   分数≥5 → 0.5手；分数3~4 → 1.5手；分数<3 → 30秒确认后回3.0
//   横盘放行(g_sc_dir=0) → 直接恢复基准（可由 DynCapCalmReleaseV1 关）
//   只改 g_cap_side[]，不碰任何旧判据闸；已有持仓不强平（交给 v1.267 栈）
//==================================================================
void UpdateDynCap()
{
   if(!EnableDynCapV2)
   {
      double _eff_cap = (SideHardCapLotsV1 > 0.0) ? MathMin(MaxLotsPerSideV4, SideHardCapLotsV1) : MaxLotsPerSideV4;
      g_cap_side[0] = _eff_cap;
      g_cap_side[1] = _eff_cap;
      return;
   }

   int    dir = 0;
   int    sc  = BigTrendScore(dir);   // 每秒缓存权威方向/分数（横盘清0）
   datetime now = TimeCurrent();

   for(int s = 0; s < 2; s++)
   {
      int  want = g_dyncap_level[s];
      bool immediate = false;

      if(dir == 0)
      {
         // 横盘放行：直接回基准（可选保留当前档）
         if(DynCapCalmReleaseV1) { want = 0; immediate = true; }
      }
      else if(DirOf(s) == dir)
      {
         want = 0; immediate = true;              // 顺势侧恒基准，不压
      }
      else
      {
         // 逆势侧：分数分档
         if(sc >= DynCapScoreStrongV1)      { want = 2; immediate = true; }
         else if(sc >= DynCapScoreMidV1)    { want = 1; immediate = true; }
         else                                want = 0;                       // 放松要计时确认
      }

      if(want > g_dyncap_level[s])          // 收紧：立即
      {
         g_dyncap_level[s] = want;
         g_dyncap_since[s] = 0;
      }
      else if(want < g_dyncap_level[s])     // 放松：需持续确认（横盘/顺势侧除外）
      {
         if(immediate)
         {
            g_dyncap_level[s] = want;
            g_dyncap_since[s] = 0;
         }
         else
         {
            if(g_dyncap_since[s] == 0) g_dyncap_since[s] = now;
            else if(now - g_dyncap_since[s] >= (datetime)DynCapRelaxSecV1)
            {
               g_dyncap_level[s] = want;
               g_dyncap_since[s] = 0;
            }
         }
      }
      else g_dyncap_since[s] = 0;           // 档位不变，清空放松计时

      double cap = (g_dyncap_level[s] == 2 ? DynCapStrongLotsV1
                   : (g_dyncap_level[s] == 1 ? DynCapMidLotsV1 : MaxLotsPerSideV4));
      if(cap > MaxLotsPerSideV4) cap = MaxLotsPerSideV4;
      if(cap <= 0.0) cap = MaxLotsPerSideV4;

      if(MathAbs(cap - g_cap_side[s]) > 1e-8 && now - g_dyncap_log_t[s] >= 30)
      {
         g_dyncap_log_t[s] = now;
         PrintFormat("【动态上限】%s侧 %s → 上限 %.2f 手（权威%s %d/10分；收紧立即/放松需%d秒）",
                     (s == SIDE_BUY ? "多" : "空"),
                     (g_dyncap_level[s] == 2 ? "强档" : (g_dyncap_level[s] == 1 ? "中档" : "基准")),
                     cap, (dir > 0 ? "涨" : (dir < 0 ? "跌" : "横盘")), sc, DynCapRelaxSecV1);
      }
      g_cap_side[s] = cap;
   }
}

//==================================================================
// v1.267 组合止损栈：统一入口，5 层风控，全基于净值 equity
//   1 ATR调节：缩放第2层回撤阈值（波动大放宽/小收紧，钳制倍率）
//   2 单侧回撤：该侧浮亏 ≥ 净值×pct×ATR倍数 → 平该侧 + 封锁
//   3 趋势反转：权威方向明确 + 分数达标 + 持续确认 → 砍逆势侧 + 封锁
//   4 波动异常：M15 ATR(5)/ATR(20) ≥ ratio → 只禁开新仓（不砍仓）
//   5 日熔断：当日净亏损 ≥ 净值×pct → 全平 + 当日停开（切日自动重置）
//   与旧判据闸完全独立：本函数只做「平仓 + 设置自己的封锁」，拦截走 ComboBlocksOpen。
//==================================================================
void ComboRiskGuard()
{
   if(!EnableComboGuardV2) return;

   datetime now = TimeCurrent();
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   if(eq <= 0.0) eq = bal;
   if(eq <= 0.0) return;

   // --- 切日：重置净值峰值 / 日熔断状态 ---
   long   off  = (long)TimeLocal() - (long)now;
   long   bjn  = (long)now + off + (long)RushDayShiftHours * 3600;
   int    day  = TodayCutDay((datetime)bjn);
   if(g_combo_eq_day != day)
   {
      g_combo_eq_day  = day;
      g_combo_peak_eq = eq;
      g_combo_day_stop = 0;              // 新的一天：解除昨日熔断
      g_combo_day_id   = day;
      PrintFormat("【组合止损】切日：净值峰值重置为 %.0f，日熔断已解除", g_combo_peak_eq);
   }
   if(eq > g_combo_peak_eq) g_combo_peak_eq = eq;

   // --- 第1层 ATR调节倍数 ---
   double atrMult = 1.0;
   if(ComboAtrAdaptV2)
   {
      double atrH1 = BufValue(g_h_atr, 0, 0);
      if(atrH1 > 0.0 && ComboAtrRefV1 > 0.0)
      {
         atrMult = atrH1 / ComboAtrRefV1;
         if(atrMult < ComboAtrMinMultV1) atrMult = ComboAtrMinMultV1;
         if(atrMult > ComboAtrMaxMultV1) atrMult = ComboAtrMaxMultV1;
      }
   }

   // --- 第4层 波动率异常：只禁开仓，不动已有持仓 ---
   if(ComboVolGuardV2)
   {
      double aF = BufValue(g_h_atr15_f, 0, 0);
      double aS = BufValue(g_h_atr15_s, 0, 0);
      if(aS > 0.0 && aF >= ComboVolRatioV1 * aS)
      {
         datetime until = now + (datetime)(ComboVolPauseMinV1 * 60);
         if(until > g_combo_vol_until) g_combo_vol_until = until;   // 异常持续则续期，不缩短
         if(now - g_combo_vol_log_t >= 60)
         {
            g_combo_vol_log_t = now;
            PrintFormat("【组合止损·波动异常】M15 ATR5 %.2f / ATR20 %.2f = %.2f倍 ≥ %.1f → 禁开新仓至 %s（已有持仓不动）",
                        aF, aS, aS > 0.0 ? aF / aS : 0.0, ComboVolRatioV1, TimeToString(g_combo_vol_until));
         }
      }
   }

   // --- 第2层 单侧回撤保护（基于该侧浮亏，不误伤浮盈侧） ---
   if(ComboSideGuardV1)
   {
      double sideLine = eq * ComboSidePctV2 / 100.0 * atrMult;
      if(sideLine > 0.0)
      {
         for(int s = 0; s < 2; s++)
         {
            if(CountPositions(s) <= 0) continue;
            double loss = SideProfitMoney(s);
            if(loss < 0.0 && -loss >= sideLine)
            {
               if(now - g_combo_log_t[s] >= 60)
               {
                  g_combo_log_t[s] = now;
                  PrintFormat("【组合止损·单侧回撤】%s侧浮亏 %.0f ≥ 净值回撤线 %.0f（%.1f%%×ATR%.2f）→ 平该侧+封锁%d分钟",
                              (s == SIDE_BUY ? "多" : "空"), loss, sideLine,
                              ComboSidePctV2, atrMult, ComboSideLockMinV1);
               }
               CloseSide(s, "组合止损·单侧回撤");
               g_combo_side_lock[s] = now + (datetime)(ComboSideLockMinV1 * 60);
               g_combo_rev_since[s] = 0;   // 砍仓后反转计时作废
            }
         }
      }
   }

   // --- 第3层 趋势反转止损：权威方向明确 + 分数达标 + 持续确认 → 砍逆势侧 ---
   if(ComboRevGuardV2)
   {
      int tdir = 0;
      int tsc  = BigTrendScore(tdir);           // 每秒缓存权威方向（横盘会清0）
      bool calm = WideStallFree();              // 震荡放行期不砍，防判据抖动误伤
      for(int s = 0; s < 2; s++)
      {
         int advDir = (s == SIDE_BUY) ? -1 : 1; // 该侧若做多，逆势方向=下跌(-1)；做空则逆势=上涨(+1)
         bool revHit = (!calm && tdir != 0 && tdir == advDir && tsc >= ComboRevScoreV1
                        && CountPositions(s) > 0 && SideProfitMoney(s) < 0.0);
         if(!revHit)
         {
            g_combo_rev_since[s] = 0;
            g_combo_rev_dir[s]   = 0;
            continue;
         }
         if(g_combo_rev_since[s] == 0 || g_combo_rev_dir[s] != tdir)
         {
            g_combo_rev_since[s] = now;          // 开始/方向变了重新计时
            g_combo_rev_dir[s]   = tdir;
            continue;
         }
         if(now - g_combo_rev_since[s] >= (datetime)ComboRevConfirmSecV1)
         {
            if(now - g_combo_log_t[s] >= 60)
            {
               g_combo_log_t[s] = now;
               PrintFormat("【组合止损·趋势反转】%s侧逆势，权威方向%s %d/10分持续%d秒 → 砍该侧+封锁%d分钟",
                           (s == SIDE_BUY ? "多" : "空"), (tdir > 0 ? "上涨" : "下跌"),
                           tsc, ComboRevConfirmSecV1, ComboRevLockMinV1);
            }
            CloseSide(s, "组合止损·趋势反转");
            g_combo_side_lock[s] = now + (datetime)(ComboRevLockMinV1 * 60);
            g_combo_rev_since[s] = 0;
            g_combo_rev_dir[s]   = 0;
         }
      }
   }

   // --- 第5层 日熔断：当日已落袋 + 当前浮亏 ≤ -净值×pct → 全平 + 停开当日 ---
   if(ComboDayGuardV1 && g_combo_day_stop == 0)
   {
      double dayNet = TodayRealizedPnL() + TotalFloatingMoney();
      double dayLine = g_combo_peak_eq * ComboDayLossPctV2 / 100.0;
      if(dayLine > 0.0 && dayNet <= -dayLine)
      {
         // 停到「下一个切日时刻」：北京时间 (day+1) 的 TodayCutHour 点，换回服务器时间戳
         long cutBJ = (long)(day + 1) * 86400 + (long)TodayCutHour * 3600;
         datetime cutSrv = (datetime)(cutBJ - off - (long)RushDayShiftHours * 3600);
         if(cutSrv <= now) cutSrv = now + 1;   // 兜底避免过去时间
         g_combo_day_stop = cutSrv;
         PrintFormat("【组合止损·日熔断】当日净盈亏 %.0f ≤ -%.0f（净值峰值 %.0f×%.1f%%）→ 全平两侧+停开至 %s",
                     dayNet, dayLine, g_combo_peak_eq, ComboDayLossPctV2, TimeToString(cutSrv));
         CloseSide(SIDE_BUY,  "组合止损·日熔断");
         CloseSide(SIDE_SELL, "组合止损·日熔断");
         g_combo_side_lock[0] = 0;
         g_combo_side_lock[1] = 0;
      }
   }
}

void OnTick()
{
   if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
   {
      PanelUpdate();
      return;
   }

   EnsureSelfCheck();

   // v1.328 总浮亏闸：按本金百分比动态换算成金额（只拦不加·不平仓），供 CanOpenNew/加仓三处现成判断点使用
   double _pct = MaxTotalLossPctV1;
   if(_pct > 0.0)
   {
      double _bal = AccountInfoDouble(ACCOUNT_BALANCE);
      MaxTotalLossMoney = (_bal > 0.0) ? _bal * _pct / 100.0 : 0.0;
   }
   else MaxTotalLossMoney = 0.0;

   ComputeStall();           // 横盘衰竭检测：必须先算，供急冲/转向/方向三处共用
   SampleFastBurst();        // 秒级价格采样：急冲预判的数据源
   ComputeReversal();        // 峰值回撤转向：抓「涨完转跌」，治方向锁死
   ResolveTrendDirection();  // v1.224：唯一权威方向，一次裁决全 tick 共用（在回撤/急冲/横盘算完之后）
   ComputeRtSideGate();      // v1.330 实时方向闸：用刚刷新的 g_diag[12] 定实时方向、按单数算每侧放行（须在 EvalUniSide/下单之前）
   EvalAutoSideOff();        // v1.255 单边≥3分自动停逆势侧（面板按钮亮红），分数回落自动恢复
   ManageBigTrendHalt();     // 先判大单边：认出来就立刻双向停手
   TrackHaltRelease();       // 停单解除 → 自动开逆势侧补仓窗口
   ManageGuard();
   GuardHeartbeat();
   ComboRiskGuard();     // v1.267 组合止损栈：5层风控，基于净值，产出平仓+自己的封锁（总开关默认关）
   BigTrendStopGuard();  // v1.310 大行情止损：分数≥8持续60秒 → 只平逆势侧+停开（v1.318 按行情恢复；独立于裸奔总闸）
   UpdateDynCap();       // v1.268 动态上限：顺势恒3.0基准，逆势随分数收紧（只改 g_cap_side，不碰旧闸）
   DynGridCompute();     // v1.270 动态网格间隔：ATR×K×ADX五档 + 多空独立 + 连加保护 + 波动异常 + 平滑恢复（只写间隔+现成封锁出口）
   TrendCsvSample();

   ComputeSlowTrend();       // 慢趋势闸门：累计位移 + 路径效率
   ComputeTrendHealth();     // 趋势健康度：效率+回撤+持续时间，ADX 低也认趋势
   ComputeExhaust();         // 趋势衰竭评分：5信号分级，逐步解除旧趋势权限
   ComputeTsm();             // 五级趋势状态机：统一调度+顺势限额
   ComputeTwWarn();          // 趋势启动预警器：M5 五信号抢跑
   ManageTrim();             // 逆势减仓兜底：单侧浮亏超线 → 只减不加
   EmergencyStopGuard();     // v1.321 最后防线：单侧浮亏(含深水)达本金25% → 整侧强平+冷却30分钟
   ManageAdverseLock();      // 逆势硬锁：6分单边确认即锁逆势侧（防判据抖动漏单）
   ManageDeepBrake();        // v1.250 深度闸笔数封顶：达额度暂停、价格反向走够恢复

   // v1.259：EvalUniSide 必须在所有判据算完之后、下单之前——按钮亮红用的是本 tick 最新判据，
   //   且 CanOpenNew / OpenPosition 的硬闸读到的 g_uni_off 与下单判据同 tick，杜绝"按钮红却开新单"。
   EvalUniSide();            // v1.257 统一逆势停侧：汇总所有逆势闸 → 按钮状态；强制解除期让行
   CheckLotStop();           // v1.336 单笔达0.09手→该侧停开+反向开★锁（放ManageSide前，本tick即拦新单）
   EnforceSingleLockGroup(); // v1.370 巡检兜底：账户若同时有多/空★锁→平掉后开组，永远只留一组

   ManageSide(SIDE_BUY);
   ManageSide(SIDE_SELL);
   ManageTrendChain();       // 顺势链：自动模式启动 + 回撤保护 + 按间隔铺下一笔
   ManageOrderTrail();       // 动态止盈·追踪档：逐单记峰值、回落/停滞落袋
   ManageLockTrail();        // v1.336 ★锁单独立动态止盈（回落/停滞落袋,防锁单被套；与网格动态止盈分开）
   UpdateTpLines();          // 多/空止盈线跟均价走
   UpdateNewsState();        // 新闻状态/预警：面板与开仓闸共用同一份最新状态
   AutoHedgeTick();          // v1.194 自动对冲：每次 tick 扫描，净额≥$0.05 才平（默认关）

   PanelUpdate();
}

// 自检只跑一次：历史够 500 根 M15 才跑（启动瞬间历史可能还在下载）
void EnsureSelfCheck()
{
   if(g_selfcheck_done || !RunTrendSelfCheck) return;
   if(Bars(_Symbol, PERIOD_M15) < 500) return;
   g_selfcheck_done = true;
   TrendSelfCheck();
}

// 定时器：只做「不涉及交易」的事——自检、推进停单状态机、刷面板
void OnTimer()
{
   EnsureSelfCheck();
   ComputeStall();           // 横盘衰竭检测（与 OnTick 一致，供三处共用）
   SampleFastBurst();        // 没 tick 时也要推进价格采样，保持秒级窗口
   ComputeReversal();        // 没 tick 时也要更新转向方向
   ResolveTrendDirection();  // v1.224：定时器里同样刷新权威方向，保持与 OnTick 一致
   ComputeRtSideGate();      // v1.330 实时方向闸：没 tick 时也推进实时方向确认/放行状态
   EvalAutoSideOff();        // v1.255 自动停侧：没 tick 时也要推进分数回落计时，按时自动恢复
   ManageBigTrendHalt();
   TrackHaltRelease();
   ComputeSlowTrend();       // v1.259 补齐：EvalUniSide 汇总要用，与 OnTick 同一套判据
   ComputeTrendHealth();
   ComputeExhaust();         // 没 tick 时也更新衰竭评分
   ComputeTsm();             // 没 tick 时也更新状态机
   ComputeTwWarn();
   UpdateNewsState();        // 新闻判据先刷新，供 EvalUniSide 汇总
   // v1.259：定时器里也必须等判据算完再算按钮，否则会用旧/不全判据覆盖 g_uni_off → 硬闸误放行。
   EvalUniSide();            // v1.257 统一停侧：没 tick 时也刷新状态/推进强制解除冷却
   ManageOrderTrail();       // 没 tick 时停滞落袋也要走
   UpdateTpLines();          // 算法交易关着时也要能清线/跟价
   PanelUpdate();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   // 图表尺寸变化（缩放窗口、切换全屏）时立即重排，面板不会跑出边界
   if(id == CHARTEVENT_CHART_CHANGE)
   {
      PanelUpdate(true);
      return;
   }

   if(id != CHARTEVENT_OBJECT_CLICK) return;

   // v1.182：取消折叠/详情/分页按钮，面板固定全展开、按钮全显示
   if(sparam == "GP_BN1")
   {
      g_paused = !g_paused;
      PrintFormat("【面板】%s开新单", (g_paused ? "暂停" : "恢复"));
   }
   else if(sparam == "GP_BN2")
   {
      // 手动平仓后不设重开冷却：用户要求「只要没单子，直接开首单」
      CloseSide(SIDE_BUY, "手动平多");
   }
   else if(sparam == "GP_BN3")
   {
      CloseSide(SIDE_SELL, "手动平空");
   }
   else if(sparam == "GP_BN4")
   {
      // 全部平仓 → 两边立刻重开首单（下一 tick ManageSide 就会调 TryOpenFirst）
      CloseSide(SIDE_BUY, "手动全平");
      CloseSide(SIDE_SELL, "手动全平");
      g_reopen_after[SIDE_BUY]  = 0;
      g_reopen_after[SIDE_SELL] = 0;
      g_emergency_until[SIDE_BUY] = 0;   // v1.321：手动全平同时清最后防线冷却+复位
      g_emergency_until[SIDE_SELL] = 0;
      g_emergency_fired[SIDE_BUY] = false;
      g_emergency_fired[SIDE_SELL] = false;
      g_trim_flat_until[SIDE_BUY] = 0;   // v1.215：手动全平立即清冷却，下一 tick 正常重开
      g_trim_flat_until[SIDE_SELL] = 0;
   }
   else if(sparam == "GP_BN7")
   {
      HandleSideBtn(SIDE_BUY);   // v1.257 统一停侧按钮：自动亮=强制解除+冷却；否则切换手动停
   }
   else if(sparam == "GP_BN8")
   {
      HandleSideBtn(SIDE_SELL);  // v1.257 统一停侧按钮：自动亮=强制解除+冷却；否则切换手动停
   }
   // v1.239：GP_BN6「解除停单」按钮已删（原实现有 bug：清硬锁却把 g_adv_release_at 清零导致下一 tick 重锁）。
   // 停单改由自动解除逻辑处理（平静确认 / 续期到顶强制放行）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN6")
   {
      Print("【面板】解除停单按钮已于 v1.239 移除；停单由自动解除逻辑处理，无需手动");
      return;
   }
   // v1.239：GP_BN16「恢复守卫」按钮已删（手动放行保护期功能一并移除）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN16")
   {
      Print("【面板】恢复守卫按钮已于 v1.239 移除；守卫始终生效，无需手动恢复");
      return;
   }
   else if(sparam == "GP_BN9" || sparam == "GP_BN10")   // v1.327：动态止盈拆多/空独立按钮（GP_BN9多 / GP_BN10空）
   {
      if(!EnableDynTrailV1)            // v1.284 总开关关：面板按钮不生效
      {
         Print("【面板】动态止盈已被总开关 EnableDynTrailV1=false 禁用，按钮无效（改参数 true 后重挂才可用）");
         return;
      }
      int  ts   = (sparam == "GP_BN9") ? SIDE_BUY : SIDE_SELL;   // GP_BN9→多侧，GP_BN10→空侧
      bool to   = !g_trail_side[ts];                              // 只切该侧，另一侧不动
      g_trail_side[ts] = to;
      if(!to) TrailClearSide(ts);                                 // 关该侧时清掉该侧追踪记录
      PrintFormat("【面板】逐单追踪止盈·%s侧 %s%s", (ts == SIDE_BUY ? "多" : "空"), (to ? "开启" : "关闭"),
                  to ? StringFormat("（单笔 ≥%.0f 点开始追踪，回落 %.0f%%/停滞 %d 秒逐单落袋；另一侧%s）",
                              TargetPoints(1) * DynTpArmPercent / 100.0, DynTpGiveBackPct, DynTpStallSeconds,
                              (g_trail_side[1-ts] ? "保持开" : "保持关"))
                     : "（该侧止盈距离仍按固定公式，另一侧不变）");
   }
   // v1.327：GP_BN5 原「动态止盈」总按钮已撤，分支保留空操作防旧对象误触
   else if(sparam == "GP_BN5")
   {
      return;
   }
   // v1.232：GP_BN15「扩距」按钮已删（功能彻底删除）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN15")
   {
      return;
   }
   // v1.238：GP_BN17「逆势禁令」按钮已删（禁令恒开，逻辑保留）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN17")
   {
      Print("【面板】逆势禁令已于 v1.238 恒开，按钮移除；如需关闭请改源码");
      return;
   }
   // v1.229：GP_BN18「第二层」按钮已删（功能软禁用，g_l2_on 恒 false）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN18")
   {
      return;
   }
   // v1.238：GP_BN19/20/21/22（趋势预警/状态机/大单边/慢趋势）按钮已删，闸门恒开、逻辑保留
   else if(sparam == "GP_BN19" || sparam == "GP_BN20" || sparam == "GP_BN21" || sparam == "GP_BN22")
   {
      Print("【面板】趋势风控按钮已于 v1.238 移除（趋势预警/状态机/大单边/慢趋势恒开）；如需关闭请改源码");
      return;
   }
   else if(sparam == "GP_BN23")
   {
      // v1.226：健康度闸已禁用、按钮已隐藏；保留分支仅防旧图表残留对象误触，不再切换状态。
      Print("【面板】健康度闸已于 v1.226 禁用（按钮隐藏），如需恢复请改回源码");
   }
   else if(sparam == "GP_BN24")
   {
      // v1.226：衰竭首单闸已禁用、按钮已隐藏；g_ex_on 保持开以维持衰竭加仓闸与状态机S4。
      Print("【面板】衰竭首单闸已于 v1.226 禁用（按钮隐藏）；衰竭加仓闸与状态机S4仍照常工作");
   }
   // v1.228：GP_BN25 补仓1笔 / GP_BN26 11单限制 / GP_BN30 单边优先 已删，分支保留空操作防旧对象误触
   else if(sparam == "GP_BN25" || sparam == "GP_BN26" || sparam == "GP_BN30")
   {
      return;
   }

   // v1.229：GP_BN27「止盈摊平」按钮已删（功能删除）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN27")
   {
      return;
   }

   // v1.212：GP_BN28「顺势自动」按钮已删除（功能彻底禁用），点击分支一并移除

   // v1.240：GP_BN29「深水补丁」按钮已删除（功能彻底移除），分支保留空操作防旧对象误触
   else if(sparam == "GP_BN29") {}

   // v1.229：GP_BN31/32 手动追单对冲按钮已删（保留自动对冲 GP_BN33/34）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN31" || sparam == "GP_BN32")
   {
      return;
   }

   else if(sparam == "GP_BN33")
   {
      // v1.333：手动按钮仍不置位；对冲由单笔达线自动控制（达0.1手自动开/回落自动关/清仓解）
      Print("【面板】多单对冲由 v1.333 单笔达线自动控制（达0.1手自动开、回落自动关），手动按钮无效");
      return;
   }
   else if(sparam == "GP_BN34")
   {
      // v1.333：手动按钮仍不置位；对冲由单笔达线自动控制（达0.1手自动开/回落自动关/清仓解）
      Print("【面板】空单对冲由 v1.333 单笔达线自动控制（达0.1手自动开、回落自动关），手动按钮无效");
      return;
   }

   else if(sparam == "GP_BN35")
   {
      // v1.199 明细折叠：只折开关/风控两段文字，按钮区始终保留
      g_detail_folded = !g_detail_folded;
      PrintFormat("【面板】状态明细已%s（开关/风控文字，按钮区不受影响）", g_detail_folded ? "折叠收起" : "展开显示");
   }

   else if(sparam == "GP_BN36")
   {
      // v1.258 红框 8 行趋势诊断明细统一隐藏：只折文字，按钮区与交易逻辑不受影响
      g_diag_hidden = !g_diag_hidden;
      PrintFormat("【面板】红框趋势诊断明细已%s（v1.258 起默认隐藏，按钮区/交易逻辑不受影响）", g_diag_hidden ? "隐藏" : "显示");
   }

   // v1.298：GP_BN37「超线解锁」按钮已删（用户不要了）；手动解锁入口取消，自动解锁照常。
   //   分支保留空操作防图表残留旧对象误触。
   else if(sparam == "GP_BN37")
   {
      Print("【面板】超线解锁按钮已于 v1.298 移除；转向确认自动解锁仍生效，无需手动");
      return;
   }
   // v1.239：GP_BN38「解锁硬锁」按钮已删；硬锁改由自动解除逻辑处理（分数回落+平静确认→提前解锁）
   // 分支保留空操作防旧对象误触
   else if(sparam == "GP_BN38")
   {
      Print("【面板】解锁硬锁按钮已于 v1.239 移除；硬锁由自动解除逻辑处理，无需手动");
      return;
   }

   // v1.229：GP_BN11~14 手数上限±0.1 按钮已删（上限仍按 MaxLotsPerSideV4 固定生效）；分支保留空操作防旧对象误触
   else if(sparam == "GP_BN11" || sparam == "GP_BN12" || sparam == "GP_BN13" || sparam == "GP_BN14")
   {
      return;
   }

   PanelUpdate(true);
   ChartRedraw();
   if(ObjectGetInteger(0, sparam, OBJPROP_TYPE) == OBJ_BUTTON)
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
}
//+------------------------------------------------------------------+
