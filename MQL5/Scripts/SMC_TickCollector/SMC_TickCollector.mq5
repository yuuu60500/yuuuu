//+------------------------------------------------------------------+
//|                                          SMC_TickCollector.mq5   |
//|  历史 Tick 采集：按天下载，逐日核验，按月输出 CSV。                    |
//|  只读历史行情，只写 MQL5\Files\SMC_Ticks，不含任何交易函数。            |
//|                                                                  |
//|  一天的数据必须同时满足以下条件才会保存：                                |
//|   1. 请求没有报错，时间不倒序，不越界；                                 |
//|   2. 每根 M5 都有 Tick，且最高、最低价与 Bid 完全一致；                  |
//|   3. 连续两次请求逐笔完全相同（两次的请求区间长度不同）。                   |
//|   4. 有 Tick 而没有 M5、或两边都没有行情的时段，都有正常的解释。           |
//|  一个月的每一天都通过后，才生成该月的 CSV。                             |
//|  休市必须有依据：周末，或 InpHolidays 中已确认的日期。请求报错不算休市。      |
//+------------------------------------------------------------------+
#property copyright "SMC Quant Research"
#property version   "1.01"
#property description "历史 Tick 采集（只读行情，不交易）"
#property script_show_inputs

input string   InpSymbol   = "EURUSD";        // 品种（与市场报价窗口中的名称一致）
input datetime InpDateFrom = D'2025.12.01';   // 开始日期（包含，服务器时间）
input datetime InpDateTo   = D'2025.12.31';   // 结束日期（包含，服务器时间）
input string   InpHolidays = "2025.12.25,2026.01.01"; // 已确认的全天休市日（逗号分隔，依据见说明）
input int      InpRetries  = 12;              // 每天最多尝试次数
input int      InpWaitSec  = 5;               // 失败后的等待秒数（逐次加长，最多 6 倍）

#define ROOT     "SMC_Ticks\\"
#define HEADER   "<DATE>\t<TIME>\t<BID>\t<ASK>\t<LAST>\t<VOLUME>\t<FLAGS>\r\n"
#define DAY_SEC  86400
#define M5_SEC   300
#define SLOTS    288
#define SHOW_BAD 5
#define GAP_MAX  3                  // 两边都没有行情的 5 分钟段，一天最多容许几段。依据: 已核对的年度 M5 中交易日最多缺 3 根

//--- 一天的核验统计
struct DayCheck
  {
   int               bars;          // M5 根数
   int               empty;         // 有 M5 但没有 Tick
   int               hl_diff;       // 高低点与 Tick 不一致
   int               oc_diff;       // 开收盘与首末 Tick 不一致，仅供参考
   int               no_bar;        // 有正常报价但没有 M5，无法解释
   int               ask_only;      // 没有 M5，但该段只有 Ask 变动（M5 按 Bid 生成）
   int               odd_only;      // 没有 M5，但该段只有异常报价（零价或 ask < bid）
   int               gap;           // M5 和 Tick 都没有，而同一星期几的其他日子通常有
   int               same_ms;       // 与上一笔同一毫秒
   int               zero;          // 有一侧价格为 0
   int               crossed;       // ask < bid
   long              tick_volume;   // M5 tick_volume 合计，仅供参考
   string            bad;           // 前几根有问题的 M5
   string            gaps;          // 前几个 no_bar 和 gap 的时间
  };

MqlRates g_bars[];                  // 整个区间前后各多 10 天的 M5
string   g_dir, g_id;               // 品种文件夹；数据来源标识（服务器、品种、小数位）
int      g_digits = 0;
double   g_point = 0.0;
string   g_report = "";

//+------------------------------------------------------------------+
//| 文字与时间                                                         |
//+------------------------------------------------------------------+
void Say(const string s)
  {
   Print(s);
   g_report += s + "\r\n";
  }

datetime DayStart(const datetime t) { return((datetime)((long)t - (long)t % DAY_SEC)); }

string Ymd(const datetime t)        // 20251201
  {
   string s = TimeToString(t, TIME_DATE);
   StringReplace(s, ".", "");
   return(s);
  }

string Ym(const datetime t)         // 2025-12
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   return(StringFormat("%04d-%02d", d.year, d.mon));
  }

string DayName(const datetime t)    // 2025-12-01 周一
  {
   MqlDateTime d;
   TimeToStruct(t, d);
   string w = "周日";
   if(d.day_of_week == 1) w = "周一";
   if(d.day_of_week == 2) w = "周二";
   if(d.day_of_week == 3) w = "周三";
   if(d.day_of_week == 4) w = "周四";
   if(d.day_of_week == 5) w = "周五";
   if(d.day_of_week == 6) w = "周六";
   return(StringFormat("%04d-%02d-%02d ", d.year, d.mon, d.day) + w);
  }

string ClockMs(const long msc)      // 14:35:01.120
  {
   int x = (int)(msc % ((long)DAY_SEC * 1000));
   return(StringFormat("%02d:%02d:%02d.%03d", x / 3600000, x / 60000 % 60, x / 1000 % 60, x % 1000));
  }

string MonthFile(const datetime from, const datetime end)      // 不含扩展名
  {
   return(g_dir + "\\" + Ym(from) + "\\" + InpSymbol + "_ticks_" + Ymd(from) + "_" + Ymd((datetime)(end - DAY_SEC)));
  }

string DayFile(const datetime day, const string ext) { return(g_dir + "\\work\\" + Ymd(day) + ext); }

//+------------------------------------------------------------------+
//| 等待                                                              |
//+------------------------------------------------------------------+
void Wait(const int attempt)
  {
   int sec = MathMax(InpWaitSec, 1) * MathMin(attempt + 1, 6);
   for(int i = 0; i < sec && !IsStopped(); i++)
      Sleep(1000);
  }

bool WaitConnection()
  {
   for(int i = 0; i < 300 && !IsStopped(); i++)
     {
      if(TerminalInfoInteger(TERMINAL_CONNECTED) != 0)
         return(true);
      if(i % 30 == 0)
         Print("等待连接服务器...");
      Sleep(1000);
     }
   return(false);
  }

//+------------------------------------------------------------------+
//| M5                                                               |
//+------------------------------------------------------------------+
//--- 区间前后都必须有 M5，否则无法区分休市与缺数据
bool LoadBars(const datetime from, const datetime end)
  {
   int prev = -1;
   for(int k = 0; k < MathMax(InpRetries, 3) && !IsStopped(); k++)
     {
      if(!WaitConnection())
         break;
      ResetLastError();
      int n = CopyRates(InpSymbol, PERIOD_M5, (datetime)(from - 10 * DAY_SEC), (datetime)(end + 10 * DAY_SEC), g_bars);
      int err = GetLastError();
      bool synced = SeriesInfoInteger(InpSymbol, PERIOD_M5, SERIES_SYNCHRONIZED) != 0;
      if(synced && n > 0 && n == prev && g_bars[0].time < from && g_bars[n - 1].time >= end)
         return(true);
      if(n > 0)
         Print("等待 M5 同步: ", IntegerToString(n), " 根，", TimeToString(g_bars[0].time), " -> ", TimeToString(g_bars[n - 1].time));
      else
         Print("等待 M5 同步: 没有数据，错误 ", IntegerToString(err));
      prev = n;
      Wait(k);
     }
   return(false);
  }

int FirstBar(const datetime t)      // 第一根开盘时间 >= t 的 M5
  {
   int lo = 0, hi = ArraySize(g_bars);
   while(lo < hi)
     {
      int mid = (lo + hi) / 2;
      if(g_bars[mid].time < t)
         lo = mid + 1;
      else
         hi = mid;
     }
   return(lo);
  }

int BarsBetween(const datetime from, const datetime end) { return(FirstBar(end) - FirstBar(from)); }

//--- 其他日期（同一星期几）在该时刻通常也没有 M5 = 固定休市时段。没有可比的日期时返回 false
bool UsualBreak(const datetime t)
  {
   int days = 0, have = 0;
   datetime first = DayStart(g_bars[0].time), last = g_bars[ArraySize(g_bars) - 1].time;
   for(datetime x = (datetime)(t - ((long)t - (long)first) / (7 * DAY_SEC) * (7 * DAY_SEC)); x <= last; x = (datetime)(x + 7 * DAY_SEC))
     {
      if(x == t || BarsBetween(DayStart(x), (datetime)(DayStart(x) + DAY_SEC)) == 0)
         continue;
      days++;
      have += BarsBetween(x, (datetime)(x + M5_SEC));
     }
   return(days > 0 && 2 * have <= days);
  }

//--- 全天没有 M5 也没有 Tick 时，休市的依据；没有依据返回空
string ClosedReason(const datetime day)
  {
   string list = InpHolidays;
   StringReplace(list, " ", "");
   if(StringFind("," + list + ",", "," + TimeToString(day, TIME_DATE) + ",") >= 0)
      return("已确认的休市记录");
   MqlDateTime d;
   TimeToStruct(day, d);
   if(d.day_of_week != 0 && d.day_of_week != 6)
      return("");
   int n = ArraySize(g_bars);
   for(int i = 0; i < n; i++)                                   // 该品种周末也交易时，周末不能当作休市依据
     {
      MqlDateTime b;
      TimeToStruct(g_bars[i].time, b);
      if(b.day_of_week == d.day_of_week)
         return("");
     }
   return("周末");
  }

//+------------------------------------------------------------------+
//| [a, b) 请求报错且 M5 也没有行情时，改为请求"前一根 M5 至后一根 M5"。       |
//| 该请求成功、两侧都有报价、中间没有，才能确定 [a, b) 没有报价               |
//+------------------------------------------------------------------+
bool ProvenEmpty(const datetime a, const datetime b)
  {
   int before = FirstBar(a) - 1, after = FirstBar(b);
   if(before < 0 || after >= ArraySize(g_bars))
      return(false);
   MqlTick t[];
   ResetLastError();
   int n = CopyTicksRange(InpSymbol, t, COPY_TICKS_ALL, (ulong)((long)g_bars[before].time * 1000), (ulong)(((long)g_bars[after].time + M5_SEC) * 1000 - 1));
   if(GetLastError() != 0 || n <= 0)
      return(false);
   int left = 0, right = 0;
   for(int i = 0; i < n; i++)
     {
      if(t[i].time_msc < (long)a * 1000)
         left++;
      if(t[i].time_msc >= (long)b * 1000)
         right++;
     }
   return(left > 0 && right > 0 && left + right == n);
  }

//+------------------------------------------------------------------+
//| 下载一天。hours = 每次请求覆盖的小时数。失败时 why 写明原因               |
//+------------------------------------------------------------------+
bool FetchDay(const datetime day, const int hours, MqlTick &out[], string &why)
  {
   ArrayResize(out, 0);
   MqlTick part[];
   for(int h = 0; h < 24; h += hours)
     {
      if(IsStopped())
        {
         why = "用户停止";
         return(false);
        }
      datetime a = (datetime)(day + h * 3600), b = (datetime)(a + hours * 3600);
      long from = (long)a * 1000, to = (long)b * 1000 - 1;      // CopyTicksRange 两端都包含
      string span = TimeToString(a, TIME_MINUTES) + " 起 " + IntegerToString(hours) + " 小时";
      ResetLastError();
      int n = CopyTicksRange(InpSymbol, part, COPY_TICKS_ALL, (ulong)from, (ulong)to);
      int err = GetLastError();
      if(err != 0 || n < 0)                                     // 请求失败。超时时可能返回一部分数据，同样不能用
        {
         if(n <= 0 && BarsBetween(a, b) == 0 && ProvenEmpty(a, b))
            continue;
         why = "请求失败 | " + span + ": 返回 " + IntegerToString(n) + " 笔，错误 " + IntegerToString(err);
         return(false);
        }
      if(n == 0)                                                // 请求成功，没有报价
        {
         if(BarsBetween(a, b) == 0)
            continue;                                           // M5 也没有，是否正常由 CheckDay 和 ClosedReason 判断
         why = "历史缺失 | " + span + ": 有 M5 但没有 Tick";
         return(false);
        }
      for(int i = 0; i < n; i++)
         if(part[i].time_msc < from || part[i].time_msc > to || (i > 0 && part[i].time_msc < part[i - 1].time_msc))
           {
            why = span + ": 第 " + IntegerToString(i + 1) + " 笔时间倒序或越界";
            return(false);
           }
      int size = ArraySize(out);
      if(ArrayResize(out, size + n, 100000) != size + n || ArrayCopy(out, part, size, 0, n) != n)
        {
         why = "内存不足";
         return(false);
        }
     }
   return(true);
  }

bool SameTicks(const MqlTick &a[], const MqlTick &b[])
  {
   int n = ArraySize(a);
   if(n != ArraySize(b))
      return(false);
   for(int i = 0; i < n; i++)
      if(a[i].time_msc != b[i].time_msc || a[i].bid != b[i].bid || a[i].ask != b[i].ask || a[i].flags != b[i].flags ||
         a[i].last != b[i].last || a[i].volume_real != b[i].volume_real)
         return(false);
   return(true);
  }

//+------------------------------------------------------------------+
//| 与 M5 核对，口径同 check_market.py：ask < bid 或缺价的报价不参与        |
//+------------------------------------------------------------------+
void CheckDay(const datetime day, const MqlTick &t[], DayCheck &c)
  {
   c.bars = 0; c.empty = 0; c.hl_diff = 0; c.oc_diff = 0; c.no_bar = 0; c.ask_only = 0; c.odd_only = 0; c.gap = 0; c.gaps = "";
   c.same_ms = 0; c.zero = 0; c.crossed = 0; c.tick_volume = 0; c.bad = "";
   int hi[], lo[], first[], last[];                             // 每 5 分钟一格，单位 point；hi = 0 表示没有正常报价
   int odd[], moved[];                                          // 每格的异常报价数；Bid 有变动的报价数
   ArrayResize(odd, SLOTS); ArrayResize(moved, SLOTS);
   ArrayResize(hi, SLOTS); ArrayResize(lo, SLOTS); ArrayResize(first, SLOTS); ArrayResize(last, SLOTS);
   for(int s = 0; s < SLOTS; s++)
     {
      hi[s] = 0; lo[s] = 0; first[s] = 0; last[s] = 0; odd[s] = 0; moved[s] = 0;
     }
   int n = ArraySize(t), prev_bid = 0;
   for(int i = 0; i < n; i++)
     {
      int s = (int)((t[i].time_msc / 1000 - (long)day) / M5_SEC);
      if(i > 0 && t[i].time_msc == t[i - 1].time_msc)
         c.same_ms++;
      if(t[i].bid <= 0.0 || t[i].ask <= 0.0)
        {
         c.zero++;
         odd[s]++;
         continue;
        }
      if(t[i].ask < t[i].bid)
        {
         c.crossed++;
         odd[s]++;
         continue;
        }
      int p = (int)MathRound(t[i].bid / g_point);
      if((t[i].flags & TICK_FLAG_BID) != 0 || p != prev_bid)
         moved[s]++;
      prev_bid = p;
      if(hi[s] == 0)
        {
         hi[s] = p; lo[s] = p; first[s] = p;
        }
      hi[s] = MathMax(hi[s], p);
      lo[s] = MathMin(lo[s], p);
      last[s] = p;
     }
   int end = FirstBar((datetime)(day + DAY_SEC));
   for(int k = FirstBar(day); k < end; k++)
     {
      int s = (int)(((long)g_bars[k].time - (long)day) / M5_SEC);
      int bh = (int)MathRound(g_bars[k].high / g_point), bl = (int)MathRound(g_bars[k].low / g_point);
      c.bars++;
      c.tick_volume += g_bars[k].tick_volume;
      bool none = hi[s] == 0, diff = !none && (hi[s] != bh || lo[s] != bl);
      if(none)
         c.empty++;
      if(diff)
         c.hl_diff++;
      if(!none && (first[s] != (int)MathRound(g_bars[k].open / g_point) || last[s] != (int)MathRound(g_bars[k].close / g_point)))
         c.oc_diff++;
      if((none || diff) && c.empty + c.hl_diff <= SHOW_BAD)
         c.bad += " [" + TimeToString(g_bars[k].time) + " M5 " + IntegerToString(bh) + "/" + IntegerToString(bl) +
                  (none ? " 没有 Tick]" : " Tick " + IntegerToString(hi[s]) + "/" + IntegerToString(lo[s]) + "]");
      hi[s] = -1;                                               // 已核对
     }
   if(c.bars == 0)                                              // 全天没有 M5，由 Unexplained 处理
      return;
   for(int s = 0; s < SLOTS; s++)
     {
      if(hi[s] < 0)
         continue;
      datetime at = (datetime)(day + s * M5_SEC);
      if(hi[s] > 0 && moved[s] == 0)
         c.ask_only++;
      else
         if(hi[s] == 0 && odd[s] > 0)
            c.odd_only++;
         else
            if(hi[s] > 0 || !UsualBreak(at))
              {
               if(hi[s] > 0)
                  c.no_bar++;
               else
                  c.gap++;
               if(c.no_bar + c.gap <= SHOW_BAD)
                  c.gaps += " [" + TimeToString(at) + (hi[s] > 0 ? " 有 Tick 没有 M5]" : " 两边都没有]");
              }
     }
  }

//--- 数据稳定、与已有 M5 相符，但仍有无法解释的时段。返回原因；空 = 没有
string Unexplained(const DayCheck &c, const int ticks)
  {
   if(c.bars == 0)
      return("有 " + IntegerToString(ticks) + " 笔 Tick，但全天没有 M5");
   if(c.no_bar > 0 || c.gap > GAP_MAX)
      return("有正常报价但没有 M5 的 " + IntegerToString(c.no_bar) + " 段，两边都没有行情的 " + IntegerToString(c.gap) + " 段（每段 5 分钟）" + c.gaps);
   return("");
  }

//+------------------------------------------------------------------+
//| 文件                                                              |
//+------------------------------------------------------------------+
bool ReadBytes(const string name, uchar &data[])
  {
   ArrayResize(data, 0);
   int h = FileOpen(name, FILE_READ | FILE_BIN);
   if(h == INVALID_HANDLE)
      return(false);
   int size = (int)FileSize(h);
   ArrayResize(data, size);
   int got = size > 0 ? (int)FileReadArray(h, data, 0, size) : 0;
   FileClose(h);
   return(got == size);
  }

string Sha256(const uchar &data[])
  {
   uchar key[], hash[];
   ArrayResize(key, 0);
   int n = CryptEncode(CRYPT_HASH_SHA256, data, key, hash);
   string s = "";
   for(int i = 0; i < n; i++)
      s += StringFormat("%02x", (int)hash[i]);
   return(s);
  }

//--- 纯 ASCII 追加
void Append(uchar &buf[], int &pos, const string s)
  {
   int n = StringLen(s);
   if(pos + n > ArraySize(buf))
      ArrayResize(buf, pos + n + 1048576);
   for(int i = 0; i < n; i++)
      buf[pos + i] = (uchar)StringGetCharacter(s, i);
   pos += n;
  }

//--- 格式同 MT5 手动导出；Bid 和 Ask 两侧都写，Flags 写原值
void ToCsv(const datetime day, const MqlTick &t[], uchar &buf[])
  {
   string date = TimeToString(day, TIME_DATE);
   int n = ArraySize(t), pos = 0;
   ArrayResize(buf, n * 64 + 1024);
   for(int i = 0; i < n; i++)
     {
      string last = t[i].last > 0.0 ? DoubleToString(t[i].last, g_digits) : "";
      string vol = t[i].volume_real > 0.0 ? DoubleToString(t[i].volume_real, 2) : "";
      Append(buf, pos, date + "\t" + ClockMs(t[i].time_msc) + "\t" + DoubleToString(t[i].bid, g_digits) + "\t" + DoubleToString(t[i].ask, g_digits) +
             "\t" + last + "\t" + vol + "\t" + IntegerToString((long)t[i].flags) + "\r\n");
     }
   ArrayResize(buf, pos);
  }

//--- 当天 M5 的内容指纹
string BarsHash(const datetime day)
  {
   uchar buf[];
   int pos = 0, end = FirstBar((datetime)(day + DAY_SEC));
   for(int k = FirstBar(day); k < end; k++)
      Append(buf, pos, IntegerToString((long)g_bars[k].time) + "," + DoubleToString(g_bars[k].open, g_digits) + "," + DoubleToString(g_bars[k].high, g_digits) + "," +
             DoubleToString(g_bars[k].low, g_digits) + "," + DoubleToString(g_bars[k].close, g_digits) + "," + IntegerToString(g_bars[k].tick_volume) + "\n");
   if(pos == 0)
      return("");
   ArrayResize(buf, pos);
   return(Sha256(buf));
  }

//--- .day = 数据；.ok = 完成标记，最后写入。没有 .ok 或内容不符就重新下载
bool SaveDay(const datetime day, const MqlTick &t[], string &line, string &why)
  {
   uchar buf[], back[];
   ToCsv(day, t, buf);
   FileDelete(DayFile(day, ".ok"));                             // 旧标记先作废，再覆盖数据
   int h = FileOpen(DayFile(day, ".day"), FILE_WRITE | FILE_BIN);
   if(h == INVALID_HANDLE)
     {
      why = "无法写入文件，错误 " + IntegerToString(GetLastError());
      return(false);
     }
   FileWriteArray(h, buf, 0, ArraySize(buf));
   FileClose(h);
   string sha = Sha256(buf), m5 = BarsHash(day);
   if(StringLen(sha) != 64 || StringLen(m5) != 64 || !ReadBytes(DayFile(day, ".day"), back) || Sha256(back) != sha)
     {
      why = "写入后回读不一致（检查磁盘空间）";
      return(false);
     }
   line += " | sha256 " + sha;
   h = FileOpen(DayFile(day, ".tmp"), FILE_WRITE | FILE_TXT | FILE_ANSI, '\t', CP_UTF8);
   if(h == INVALID_HANDLE)
     {
      why = "无法写入完成标记，错误 " + IntegerToString(GetLastError());
      return(false);
     }
   FileWriteString(h, g_id + "\r\n" + sha + "\r\n" + m5 + "\r\n" + IntegerToString(ArraySize(t)) + "\r\n" + line + "\r\n");
   FileClose(h);
   if(!FileMove(DayFile(day, ".tmp"), 0, DayFile(day, ".ok"), FILE_REWRITE))
     {
      why = "无法写入完成标记，错误 " + IntegerToString(GetLastError());
      return(false);
     }
   return(true);
  }

//--- 读取已完成的一天。来源、内容、当天的 M5 都与保存时相同才返回 true
bool LoadDay(const datetime day, uchar &data[], int &ticks, string &line)
  {
   if(!FileIsExist(DayFile(day, ".ok")))
      return(false);
   int h = FileOpen(DayFile(day, ".ok"), FILE_READ | FILE_TXT | FILE_ANSI, '\t', CP_UTF8);
   if(h == INVALID_HANDLE)
      return(false);
   string id = FileReadString(h), sha = FileReadString(h), m5 = FileReadString(h);
   ticks = (int)StringToInteger(FileReadString(h));
   line = FileReadString(h);
   FileClose(h);
   if(id == g_id && m5 != BarsHash(day))
     {
      Say("注意: " + DayName(day) + " 的 M5 与保存时不同，重新采集并核验");
      return(false);
     }
   return(id == g_id && ticks > 0 && ReadBytes(DayFile(day, ".day"), data) && Sha256(data) == sha);
  }

//+------------------------------------------------------------------+
//| 采集一天。返回 1 = 有数据，0 = 休市，-1 = 失败，-2 = 待核验               |
//+------------------------------------------------------------------+
int CollectDay(const datetime day)
  {
   uchar data[];
   int ticks = 0;
   string line = "", why = "用户停止";
   if(LoadDay(day, data, ticks, line))
     {
      Say(line + "（已完成，跳过）");
      return(1);
     }
   MqlTick cur[], prev[];
   bool have = false;                                           // prev 已通过全部核验，等待第二次确认
   for(int k = 0; k < MathMax(InpRetries, 3) && !IsStopped(); k++)
     {
      Comment("SMC Tick 采集  " + DayName(day) + "  第 " + IntegerToString(k + 1) + " 次请求");
      if(!WaitConnection())
        {
         why = "未连接服务器";
         break;
        }
      int hours = k == 0 ? 24 : (k == 1 ? 6 : 1);               // 请求区间逐次缩短，长区间可能被截断
      bool ok = FetchDay(day, hours, cur, why);
      if(ok && ArraySize(cur) == 0)
        {
         string reason = ClosedReason(day);
         if(reason == "")
           {
            Say(DayName(day) + " 待核验 | 全天没有 M5 也没有 Tick，不是周末，也不在已确认的休市记录中");
            return(-2);
           }
         Say(DayName(day) + " 休市（没有 M5，也没有 Tick；依据: " + reason + "）");
         return(0);
        }
      if(ok)
        {
         DayCheck c;
         CheckDay(day, cur, c);
         if(c.empty > 0 || c.hl_diff > 0)
           {
            ok = false;
            why = IntegerToString(ArraySize(cur)) + " 笔，与 M5 不符: 没有 Tick 的 " + IntegerToString(c.empty) + " 根，高低点不一致 " +
                  IntegerToString(c.hl_diff) + " 根" + c.bad;
           }
         else
            if(have && SameTicks(prev, cur))
              {
               int n = ArraySize(cur);
               why = Unexplained(c, n);
               if(why != "")
                 {
                  Say(DayName(day) + " 待核验 | " + why);
                  return(-2);
                 }
               line = DayName(day) + " 成功 | " + IntegerToString(n) + " 笔 | " + ClockMs(cur[0].time_msc) + " -> " + ClockMs(cur[n - 1].time_msc) +
                      " | M5 " + IntegerToString(c.bars) + " 根，缺 Tick 0，高低点不一致 0，开收盘不一致 " + IntegerToString(c.oc_diff) +
                      " | 没有 M5 的 5 分钟段: 仅 Ask 变动 " + IntegerToString(c.ask_only) + " 段，仅异常报价 " + IntegerToString(c.odd_only) +
                      " 段，两边都没有 " + IntegerToString(c.gap) + " 段" + c.gaps + " | 同毫秒 " + IntegerToString(c.same_ms) + " | 零价 " + IntegerToString(c.zero) +
                      " | ask<bid " + IntegerToString(c.crossed) + " | M5 tick_volume " + IntegerToString(c.tick_volume) + " | 请求 " + IntegerToString(k + 1) + " 次";
               if(SaveDay(day, cur, line, why))
                 {
                  Say(line);
                  return(1);
                 }
               break;                                           // 磁盘问题，重试没有意义
              }
            else
              {
               why = have ? "两次请求的结果不同" : "尚未得到两次相同的结果";
               ArrayFree(prev);
               ArrayCopy(prev, cur);
               have = true;
               continue;
              }
        }
      have = false;
      Print(DayName(day), " 第 ", IntegerToString(k + 1), " 次未通过: ", why);
      Wait(k);
     }
   Say(DayName(day) + " 失败 | " + (IsStopped() ? "用户停止" : why));
   return(-1);
  }

//+------------------------------------------------------------------+
//| 合并 [from, end) 为一个月文件。先写 .tmp，全部正确才改名为 .csv            |
//+------------------------------------------------------------------+
bool WriteMonth(const datetime from, const datetime end, const int &state[], const int offset)
  {
   string base = MonthFile(from, end);
   uchar buf[];
   int pos = 0, total = 0, days = 0;
   Append(buf, pos, HEADER);
   int h = FileOpen(base + ".tmp", FILE_WRITE | FILE_BIN);
   if(h == INVALID_HANDLE)
     {
      Say(Ym(from) + " 失败 | 无法写入文件，错误 " + IntegerToString(GetLastError()));
      return(false);
     }
   bool ok = (int)FileWriteArray(h, buf, 0, pos) == pos;
   long size = pos;
   int i = offset;
   for(datetime d = from; ok && d < end; d = (datetime)(d + DAY_SEC), i++)
     {
      if(state[i] <= 0)
         continue;
      string line;
      int ticks = 0;
      ok = LoadDay(d, buf, ticks, line) && (int)FileWriteArray(h, buf, 0, ArraySize(buf)) == ArraySize(buf);
      size += ArraySize(buf);
      total += ticks;
      days++;
     }
   FileClose(h);
   h = ok ? FileOpen(base + ".tmp", FILE_READ | FILE_BIN) : INVALID_HANDLE;      // 重新打开，核对实际落盘的大小
   ok = h != INVALID_HANDLE && (long)FileSize(h) == size;
   if(h != INVALID_HANDLE)
      FileClose(h);
   if(!ok || !FileMove(base + ".tmp", 0, base + ".csv", FILE_REWRITE))
     {
      Say(Ym(from) + " 失败 | 月文件写入出错（磁盘空间不足，或文件被其他程序打开），错误 " + IntegerToString(GetLastError()));
      return(false);
     }
   Say(Ym(from) + " 完成 | " + IntegerToString(days) + " 个交易日 | " + IntegerToString(total) + " 笔 | " + IntegerToString(size) + " 字节 | MQL5\\Files\\" + base + ".csv");
   return(true);
  }

//+------------------------------------------------------------------+
//| 主流程                                                            |
//+------------------------------------------------------------------+
bool Collect(const datetime from, const datetime end)
  {
   if(!LoadBars(from, end))
     {
      Say("错误: M5 历史没有覆盖整个区间（前后都要多一段）。把“图表最大柱数”设为 Unlimited，打开该品种的 M5 图表后重试；结束日期之后要有新的行情");
      return(false);
     }
   int count = (int)(((long)end - (long)from) / DAY_SEC), bad = 0;
   int state[];                                                 // 每天: 1 有数据，0 休市，-1 失败，-2 待核验
   ArrayResize(state, count);
   int month = 0, month_bad = 0;                                // 当前月份的起始下标与未通过的天数
   for(int i = 0; i < count && !IsStopped(); i++)
     {
      datetime day = (datetime)(from + (long)i * DAY_SEC), next = (datetime)(day + DAY_SEC);
      int r = CollectDay(day);
      state[i] = r;
      month_bad += r < 0 ? 1 : 0;
      if(i + 1 < count && Ym(next) == Ym(day))
         continue;
      bool any = false;
      for(int k = month; k <= i; k++)
         any = any || state[k] > 0;
      datetime month_from = (datetime)(from + (long)month * DAY_SEC);
      if(month_bad > 0)
        {
         Say(Ym(day) + " 未生成 CSV | " + IntegerToString(month_bad) + " 天失败或待核验。重新运行脚本只会处理这些天");
         string old = MonthFile(month_from, next);
         if(FileIsExist(old + ".csv"))                          // 以前生成的文件已不能代表当前核验结果
            Say(FileMove(old + ".csv", 0, old + ".old", FILE_REWRITE) ? "以前生成的 CSV 已改名为 .old" : "以前生成的 CSV 无法改名，请不要使用: " + old + ".csv");
        }
      else
         if(!any)
            Say(Ym(day) + " 未生成 CSV | 所选日期全部休市");
         else
            month_bad += WriteMonth(month_from, next, state, month) ? 0 : 1;
      bad += month_bad;
      month = i + 1;
      month_bad = 0;
     }
   if(IsStopped())
      Say("用户停止。重新运行脚本会从未完成的日期继续");
   return(bad == 0 && !IsStopped());
  }

void OnStart()
  {
   datetime from = DayStart(InpDateFrom), end = (datetime)(DayStart(InpDateTo) + DAY_SEC);
   g_dir = ROOT + InpSymbol;
   int lock = FileOpen(g_dir + "\\work\\lock", FILE_WRITE | FILE_BIN);        // 独占；脚本结束或终端关闭时自动释放
   if(lock == INVALID_HANDLE)
     {
      Alert("同一品种的采集脚本已在运行，或 MQL5\\Files 无法写入。RESULT: FAILED");
      return;
     }
   Say("SMC_TickCollector 1.01 | " + InpSymbol + " | " + DayName(from) + " 至 " + DayName((datetime)(end - DAY_SEC)) + "（两端包含，服务器时间）");
   bool ok = false;
   ResetLastError();
   if(from >= end)
      Say("错误: 开始日期晚于结束日期");
   else
      if(!WaitConnection())
         Say("错误: 未连接服务器");
      else
         if(end > DayStart(TimeTradeServer()))
            Say("错误: 结束日期必须早于今天（服务器时间），当天的数据还不完整");
         else
            if(!SymbolSelect(InpSymbol, true))
               Say("错误: 找不到品种 " + InpSymbol + "，请核对市场报价窗口中的名称");
            else
               if(SymbolInfoInteger(InpSymbol, SYMBOL_CHART_MODE) != SYMBOL_CHART_MODE_BID)
                  Say("错误: 该品种的 K 线不是按 Bid 生成，无法与 Tick 核对");
               else
                 {
                  g_digits = (int)SymbolInfoInteger(InpSymbol, SYMBOL_DIGITS);
                  g_point = SymbolInfoDouble(InpSymbol, SYMBOL_POINT);
                  g_id = "2|" + AccountInfoString(ACCOUNT_SERVER) + "|" + InpSymbol + "|" + IntegerToString(g_digits);
                  Say("服务器 " + AccountInfoString(ACCOUNT_SERVER) + " | 小数位 " + IntegerToString(g_digits) + " | 终端 build " + IntegerToString(TerminalInfoInteger(TERMINAL_BUILD)));
                  ok = Collect(from, end);
                 }
   string result = ok ? "RESULT: OK" : "RESULT: FAILED";
   Say(result);
   string file = g_dir + "\\report_" + Ymd(from) + "_" + Ymd((datetime)(end - DAY_SEC)) + ".txt";
   int h = FileOpen(file, FILE_WRITE | FILE_TXT | FILE_ANSI, '\t', CP_UTF8);
   if(h != INVALID_HANDLE)
     {
      FileWriteString(h, g_report);
      FileClose(h);
     }
   FileClose(lock);
   Comment("");
   Alert("Tick 采集结束。", result, "。报告: MQL5\\Files\\" + file);
  }
//+------------------------------------------------------------------+
