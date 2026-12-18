# PeriodLevels 1.20 —— 前日 / 前周 / 前月高低点 + 时段线（独立指标）

从 HMI v2.59 的 PD / PW / PM 显示和时段线（Kill zone）单独拿出来、合在一起的指标（1.10 起并入原 KillZones 1.00）。只画线和标签：不出信号、不报警、不写日志、没有缓冲区。
与 HMI 互不依赖；两个同时挂在一张图上时，可把 HMI 的 InpShowPD / InpShowPW / InpShowPM、InpShowKillZones 设为 false（HMI v2.59 默认已是 false），避免重复。

安装：把 PeriodLevels 文件夹放进 MT5 的 MQL5\Indicators\，MetaEditor 编译 PeriodLevels.mq5，图上挂 Indicators\PeriodLevels\PeriodLevels。

| 输入 | 默认 | 说明 |
|---|---|---|
| InpShowPD / PW / PM | true | 组开关 |
| InpShowPDH … InpShowPML | true | 六条线各自开关（与组开关都为 true 才画） |
| InpPDDays / InpPWWeeks / InpPMMonths | 3 / 1 / 1 | 每种画几条（含当前）；更早的标签为「PDL -1」「PDL -2」 |
| InpFromExtreme | true | 线从打出高 / 低点的那根 K 线开始（M5，没有就 H1）；false = 从该日 / 周 / 月起点 |
| InpSkipSunday | true | 短的周日时段不算交易日 |
| InpCurrentEnd | sweep or break | 当前线在第一次扫荡或突破处结束（同 HMI） |
| InpOlderEnd | break only | 更早的线在第一次突破处结束，扫荡不停（同 HMI v2.59） |
| InpBreakMarginPips / InpReclaimBars | 0.3 / 3 | 越过余量；越过后几根 M5 内收回算扫荡，否则算突破（同 HMI 默认） |
| InpExtendBars | 12 | 没结束的线画到最后一根之后几根 M5 |
| InpLabelPos | LABEL_RIGHT_EDGE | 标签位置：LABEL_RIGHT_EDGE = 图表最右侧（随滚动 / 缩放移动，只对还没结束的线；已被扫荡 / 突破的线标签仍在线尾）；LABEL_AT_LINE_END = 线尾（1.10 的样子） |
| 标签、字体、六条线的颜色 / 线型 / 粗细 | 同 HMI 默认 | |

与 HMI 的差别：高低点直接取经纪商的 D1 / W1 / MN1 K 线（HMI 由 H4 合成，数值相同）；余量只按点数（HMI 的 ATR 配置图用 ATR 比例）；
每根新 M5 收盘时全部重画一次。

## 时段线（=== Kill zones === 及 Kill zone 1–4）

- InpShowKillZones：总开关。时间全部是**经纪商服务器时间**，不跟夏令时自动调整。
- InpKZDays = 0：只画今天；N = 今天 + 之前 N 个有 K 线的交易日（周末不算）。跨午夜的时段算在它结束的那一天。
- 每段按完整时间窗统计高低点；已结束的向右延长 InpKZExtendBars（24）根 M5，进行中的只延长 1 根。
- 四个时段（默认 ASIA 2:00–8:00、LONDON 9:00–12:00、NY AM 14:30–17:00、NY PM 18:00–20:00 关闭）各自可开关、改名、改时间、颜色、线型、粗细；
  标签颜色 / 字号 InpKZTextColor / InpKZTextSize，字体与 PD 标签共用 InpFontName。
- InpKZFill = true（1.20）：每个时段从开始到结束、从高点到低点画一个填充框，放在 K 线后面；颜色为各时段的 InpKZ1Fill … InpKZ4Fill（默认浅黄 / 浅蓝 / 浅橙 / 浅紫，适合白底图；深色底图请改成深色）。
- InpKZLabelPos = LABEL_RIGHT_EDGE（1.20）：今天的时段标签放在图表最右侧；之前几天的（InpKZDays > 0 时）仍在线尾。
