# PeriodLevels 1.00 —— 前日 / 前周 / 前月高低点（独立指标）

从 HMI v2.59 的 PD / PW / PM 显示单独拿出来的指标。只画线和标签：不出信号、不报警、不写日志、没有缓冲区。
与 HMI 互不依赖；两个同时挂在一张图上时，可把 HMI 的 InpShowPD / InpShowPW / InpShowPM 设为 false，避免重复。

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
| 标签、字体、六条线的颜色 / 线型 / 粗细 | 同 HMI 默认 | |

与 HMI 的差别：高低点直接取经纪商的 D1 / W1 / MN1 K 线（HMI 由 H4 合成，数值相同）；余量只按点数（HMI 的 ATR 配置图用 ATR 比例）；
每根新 M5 收盘时全部重画一次。
