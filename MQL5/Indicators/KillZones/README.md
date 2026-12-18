# KillZones 1.00 —— 时段高低点线（独立指标）

从 HMI v2.59 的时段线（Kill zone）单独拿出来的指标，画法与 v2.59 相同。只画线和标签：不出信号、不报警、不写日志。
HMI v2.59 默认已不画时段线（InpShowKillZones = false）。

安装：把 KillZones 文件夹放进 MT5 的 MQL5\Indicators\，MetaEditor 编译 KillZones.mq5，图上挂 Indicators\KillZones\KillZones。

- 时间全部是**经纪商服务器时间**，不跟夏令时自动调整。
- InpKZDays = 0：只画今天；N = 今天 + 之前 N 个有 K 线的交易日（周末不算）。跨午夜的时段算在它结束的那一天。
- 每段按完整时间窗统计高低点；已结束的时段向右延长 InpKZExtendBars（24）根 M5，正在进行的只延长 1 根。
- 四个时段（默认 ASIA 2:00–8:00、LONDON 9:00–12:00、NY AM 14:30–17:00、NY PM 18:00–20:00 关闭）各自可开关、改名、改时间、颜色、线型、粗细。
- 每根新 M5 收盘时整体重画一次。
