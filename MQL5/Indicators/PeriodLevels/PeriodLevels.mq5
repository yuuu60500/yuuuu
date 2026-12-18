//+------------------------------------------------------------------+
//|                                              PeriodLevels.mq5    |
//|  PDH / PDL / PWH / PWL / PMH / PML and session (kill zone) lines |
//|  Previous day / week / month high / low, and the HIGH / LOW of    |
//|  up to four server-time sessions (ASIA, LONDON, NY AM, NY PM).    |
//|                                                                  |
//|  Taken out of HMI v2.59 (PD / PW / PM and kill zones, with the    |
//|  v2.59 display options) as a stand-alone indicator. Mark only: it|
//|  draws lines, nothing else - no buffers, no alerts, no log rows.  |
//|                                                                  |
//|  All times are BROKER SERVER TIME (the D1 / W1 / MN1 bars).      |
//+------------------------------------------------------------------+
#property copyright "HMI"
#property version   "1.20"
#property description "PDH / PDL / PWH / PWL / PMH / PML and kill zone (session) high / low lines."
#property description "Mark only: lines and labels, no signals."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

// How a line ends: at the first close-confirmed break, at the first sweep
// or break, or never (to the right edge).
enum PPLEnd
  {
   END_ON_BREAK          = 0,   // break only
   END_ON_SWEEP_OR_BREAK = 1,   // sweep or break
   END_NEVER             = 2    // never (to the right edge)
  };

// Where a label goes: at the end of its line, or at the right edge of the
// chart window (it follows scrolling and zooming).
enum PPLLabelPos
  {
   LABEL_AT_LINE_END = 0,       // at the line end
   LABEL_RIGHT_EDGE  = 1        // at the right edge of the chart
  };

// No comment on the input lines themselves: the MT5 dialog then shows the
// variable names. What each one does is written above it.

input group "=== Show ==="
// group switches: a line is drawn when its group switch AND its own switch are on
input bool   InpShowPD          = true;
input bool   InpShowPW          = true;
input bool   InpShowPM          = true;
input bool   InpShowPDH         = true;
input bool   InpShowPDL         = true;
input bool   InpShowPWH         = true;
input bool   InpShowPWL         = true;
input bool   InpShowPMH         = true;
input bool   InpShowPML         = true;
// how many levels of each kind, the current one included: 1 = only the
// current one; 3 days = PDH/PDL plus "PDH -1"/"PDL -1" and "-2"
input int    InpPDDays          = 3;
input int    InpPWWeeks         = 1;
input int    InpPMMonths        = 1;
// true: a line starts at the bar that printed the high / low;
// false: at the start of the day / week / month it applies to
input bool   InpFromExtreme     = true;
// a short Sunday session does not count as a trading day
input bool   InpSkipSunday      = true;

input group "=== Line end ==="
// current levels (PDH, PDL, ...) and earlier ones ("PDL -1", ...)
input PPLEnd InpCurrentEnd      = END_ON_SWEEP_OR_BREAK;
input PPLEnd InpOlderEnd        = END_ON_BREAK;
// pierce = an M5 high / low beyond the level by more than this margin;
// sweep = an M5 close back at or inside the level within InpReclaimBars
// M5 bars of the pierce (0 = the same bar only); otherwise it is a break
input double InpBreakMarginPips = 0.3;
input int    InpReclaimBars     = 3;
// a line that has not ended runs this many M5 bars past the last closed bar
input int    InpExtendBars      = 12;

input group "=== Labels ==="
input bool   InpShowLabels      = true;
// right edge: only for lines still running; a line that has ended (swept /
// broken) keeps its label at its end
input PPLLabelPos InpLabelPos   = LABEL_RIGHT_EDGE;
input string InpFontName        = "Arial";
input int    InpTextSize        = 7;

input group "=== Style ==="
input color           InpPDHColor = clrSteelBlue;
input ENUM_LINE_STYLE InpPDHStyle = STYLE_DASH;
input int             InpPDHWidth = 1;
input color           InpPDLColor = clrSteelBlue;
input ENUM_LINE_STYLE InpPDLStyle = STYLE_DASH;
input int             InpPDLWidth = 1;
input color           InpPWHColor = clrMediumPurple;
input ENUM_LINE_STYLE InpPWHStyle = STYLE_DASH;
input int             InpPWHWidth = 1;
input color           InpPWLColor = clrMediumPurple;
input ENUM_LINE_STYLE InpPWLStyle = STYLE_DASH;
input int             InpPWLWidth = 1;
input color           InpPMHColor = clrGoldenrod;
input ENUM_LINE_STYLE InpPMHStyle = STYLE_DASH;
input int             InpPMHWidth = 1;
input color           InpPMLColor = clrGoldenrod;
input ENUM_LINE_STYLE InpPMLStyle = STYLE_DASH;
input int             InpPMLWidth = 1;

// Kill zone hours are BROKER SERVER TIME; they do not follow DST for you.
input group "=== Kill zones ==="
input bool   InpShowKillZones   = true;
// today (the server day of the newest M5 bar) plus this many earlier trading
// days (days with M5 bars - weekends do not count); 0 = today only
input int    InpKZDays          = 0;
// a finished window's lines run this many M5 bars past its last bar
// (a window still forming runs one bar past it)
input int    InpKZExtendBars    = 24;
input bool   InpKZShowLabel     = true;
// right edge: only the newest day's windows; earlier days keep theirs at the line end
input PPLLabelPos InpKZLabelPos = LABEL_RIGHT_EDGE;
// fill each window (start to end, high to low) with the zone's fill colour,
// drawn behind the candles
input bool   InpKZFill          = true;
input color  InpKZTextColor     = clrGainsboro;
input int    InpKZTextSize      = 7;

input group "=== Kill zone 1 ==="
input bool            InpKZ1On     = true;
input string          InpKZ1Name   = "ASIA";
input int             InpKZ1StartH = 2;
input int             InpKZ1StartM = 0;
input int             InpKZ1EndH   = 8;
input int             InpKZ1EndM   = 0;
input color           InpKZ1Color  = clrKhaki;
input ENUM_LINE_STYLE InpKZ1Style  = STYLE_DOT;
input int             InpKZ1Width  = 1;
input color           InpKZ1Fill   = C'255,246,214';

input group "=== Kill zone 2 ==="
input bool            InpKZ2On     = true;
input string          InpKZ2Name   = "LONDON";
input int             InpKZ2StartH = 9;
input int             InpKZ2StartM = 0;
input int             InpKZ2EndH   = 12;
input int             InpKZ2EndM   = 0;
input color           InpKZ2Color  = clrSkyBlue;
input ENUM_LINE_STYLE InpKZ2Style  = STYLE_DOT;
input int             InpKZ2Width  = 1;
input color           InpKZ2Fill   = C'221,228,250';

input group "=== Kill zone 3 ==="
input bool            InpKZ3On     = true;
input string          InpKZ3Name   = "NY AM";
input int             InpKZ3StartH = 14;
input int             InpKZ3StartM = 30;
input int             InpKZ3EndH   = 17;
input int             InpKZ3EndM   = 0;
input color           InpKZ3Color  = clrLightSalmon;
input ENUM_LINE_STYLE InpKZ3Style  = STYLE_DOT;
input int             InpKZ3Width  = 1;
input color           InpKZ3Fill   = C'252,230,220';

input group "=== Kill zone 4 ==="
input bool            InpKZ4On     = false;
input string          InpKZ4Name   = "NY PM";
input int             InpKZ4StartH = 18;
input int             InpKZ4StartM = 0;
input int             InpKZ4EndH   = 20;
input int             InpKZ4EndM   = 0;
input color           InpKZ4Color  = clrThistle;
input ENUM_LINE_STYLE InpKZ4Style  = STYLE_DOT;
input int             InpKZ4Width  = 1;
input color           InpKZ4Fill   = C'240,230,245';

//--- state -----------------------------------------------------------
#define PPL_KINDS  6            // 0 PDH 1 PDL 2 PWH 3 PWL 4 PMH 5 PML
#define PPL_MAXN   40           // levels per kind at most

string   g_pfx    = "";         // object name prefix, unique per chart window instance
string   g_pfx_pl = "";         // PD / PW / PM objects
string   g_pfx_kz = "";         // kill zone objects
datetime g_lastM5 = 0;          // M5 bar the last successful draw was made for
bool     g_done   = false;

MqlRates g_m5[];                // closed M5 bars, oldest first
int      g_m5n = 0;

struct PPLLevel
  {
   int      kind;               // 0..5
   int      back;               // 0 = current, 1 = one period before, ...
   double   price;
   datetime pfrom;              // period that printed it: [pfrom, pto)
   datetime pto;
   datetime applied;            // start of the period it is the level for
  };
PPLLevel g_lv[];
int      g_lvn = 0;

//--- helpers ---------------------------------------------------------
double PipSize()   { return((_Digits == 3 || _Digits == 5) ? 10.0 * _Point : _Point); }
int    Pts(const double a, const double b) { return((int)MathRound((a - b) / _Point)); }
int    MarginPts() { return((int)MathRound(MathMax(0.0, InpBreakMarginPips) * PipSize() / _Point)); }

string KindName(const int k)
  {
   switch(k)
     {
      case 0: return("PDH");
      case 1: return("PDL");
      case 2: return("PWH");
      case 3: return("PWL");
      case 4: return("PMH");
     }
   return("PML");
  }

bool KindShown(const int k)
  {
   switch(k)
     {
      case 0: return(InpShowPD && InpShowPDH);
      case 1: return(InpShowPD && InpShowPDL);
      case 2: return(InpShowPW && InpShowPWH);
      case 3: return(InpShowPW && InpShowPWL);
      case 4: return(InpShowPM && InpShowPMH);
     }
   return(InpShowPM && InpShowPML);
  }

color KindColor(const int k)
  {
   switch(k)
     {
      case 0: return(InpPDHColor);
      case 1: return(InpPDLColor);
      case 2: return(InpPWHColor);
      case 3: return(InpPWLColor);
      case 4: return(InpPMHColor);
     }
   return(InpPMLColor);
  }

ENUM_LINE_STYLE KindStyle(const int k)
  {
   switch(k)
     {
      case 0: return(InpPDHStyle);
      case 1: return(InpPDLStyle);
      case 2: return(InpPWHStyle);
      case 3: return(InpPWLStyle);
      case 4: return(InpPMHStyle);
     }
   return(InpPMLStyle);
  }

int KindWidth(const int k)
  {
   switch(k)
     {
      case 0: return(InpPDHWidth);
      case 1: return(InpPDLWidth);
      case 2: return(InpPWHWidth);
      case 3: return(InpPWLWidth);
      case 4: return(InpPMHWidth);
     }
   return(InpPMLWidth);
  }

void AddLevel(const int kind, const int back, const double px,
              const datetime pfrom, const datetime pto, const datetime applied)
  {
   if(!KindShown(kind)) return;
   ArrayResize(g_lv, g_lvn + 1);
   g_lv[g_lvn].kind    = kind;
   g_lv[g_lvn].back    = back;
   g_lv[g_lvn].price   = px;
   g_lv[g_lvn].pfrom   = pfrom;
   g_lv[g_lvn].pto     = pto;
   g_lv[g_lvn].applied = applied;
   g_lvn++;
  }

//--- levels from the D1 / W1 / MN1 bars --------------------------------
// Days: the D1 list newest first, Sundays dropped when InpSkipSunday (the
// newest bar is always kept). Level `back` is printed by list[back + 1] and
// applies from list[back].
bool CollectDays()
  {
   int want = MathMax(0, MathMin(InpPDDays, PPL_MAXN));
   if(want == 0 || !(InpShowPD && (InpShowPDH || InpShowPDL))) return(true);
   MqlRates d[];
   ArraySetAsSeries(d, true);
   int n = CopyRates(_Symbol, PERIOD_D1, 0, want * 2 + 10, d);
   if(n < 2) return(false);
   datetime t[];  double hi[], lo[];
   int ln = 0;
   ArrayResize(t, n); ArrayResize(hi, n); ArrayResize(lo, n);
   for(int k = 0; k < n; k++)
     {
      MqlDateTime s;
      TimeToStruct(d[k].time, s);
      if(InpSkipSunday && k > 0 && s.day_of_week == 0) continue;
      t[ln] = d[k].time;  hi[ln] = d[k].high;  lo[ln] = d[k].low;
      ln++;
     }
   for(int b = 0; b < want && b + 1 < ln; b++)
     {
      AddLevel(0, b, hi[b + 1], t[b + 1], t[b + 1] + 86400, t[b]);
      AddLevel(1, b, lo[b + 1], t[b + 1], t[b + 1] + 86400, t[b]);
     }
   return(true);
  }

// Weeks / months: bar[back + 1] printed the level that applies from bar[back].
bool CollectTf(const ENUM_TIMEFRAMES tf, const int count, const int kind_hi, const bool group_on)
  {
   int want = MathMax(0, MathMin(count, PPL_MAXN));
   if(want == 0 || !group_on || !(KindShown(kind_hi) || KindShown(kind_hi + 1))) return(true);
   MqlRates r[];
   ArraySetAsSeries(r, true);
   int n = CopyRates(_Symbol, tf, 0, want + 1, r);
   if(n < 2) return(false);
   for(int b = 0; b < want && b + 1 < n; b++)
     {
      AddLevel(kind_hi,     b, r[b + 1].high, r[b + 1].time, r[b].time, r[b].time);
      AddLevel(kind_hi + 1, b, r[b + 1].low,  r[b + 1].time, r[b].time, r[b].time);
     }
   return(true);
  }

// Closed M5 bars from `from` on, oldest first (the forming bar is dropped).
bool LoadM5(const datetime from)
  {
   ArraySetAsSeries(g_m5, false);
   int n = CopyRates(_Symbol, PERIOD_M5, from, TimeCurrent() + 86400, g_m5);
   if(n < 2) { g_m5n = 0; return(false); }
   g_m5n = n - 1;
   return(true);
  }

// Open time of the first bar in [pfrom, pto) that printed `px` (side +1 its
// high, -1 its low): the M5 bar if loaded, else the H1 bar, else `fallback`.
datetime ExtremeTime(const datetime pfrom, const datetime pto, const int side,
                     const double px, const datetime fallback)
  {
   for(int k = 0; k < g_m5n; k++)
     {
      if(g_m5[k].time < pfrom) continue;
      if(g_m5[k].time >= pto)  break;
      if(Pts(side > 0 ? g_m5[k].high : g_m5[k].low, px) == 0) return(g_m5[k].time);
     }
   MqlRates h[];
   ArraySetAsSeries(h, false);
   int n = CopyRates(_Symbol, PERIOD_H1, pfrom, pto - 1, h);
   for(int k = 0; k < n; k++)
      if(Pts(side > 0 ? h[k].high : h[k].low, px) == 0) return(h[k].time);
   return(fallback);
  }

// Close time of the M5 bar that ended the level (see PPLEnd), or `redge`.
// Pierce: high above the level by more than the margin (a low: low below).
// From the pierce bar on, a close back at or inside the level within
// InpReclaimBars bars is a sweep; otherwise, at that count, a break.
datetime EndTime(const int side, const double px, const datetime from,
                 const PPLEnd mode, const datetime redge)
  {
   if(mode == END_NEVER) return(redge);
   int mp = MarginPts();
   int pending = -1;                                  // pierce bar index, -1 = intact
   for(int k = 0; k < g_m5n; k++)
     {
      if(g_m5[k].time < from) continue;
      if(pending < 0)
        {
         bool beyond = (side > 0) ? (Pts(g_m5[k].high, px) >  mp)
                                  : (Pts(g_m5[k].low,  px) < -mp);
         if(!beyond) continue;
         pending = k;
        }
      bool back = (side > 0) ? (Pts(g_m5[k].close, px) <= 0) : (Pts(g_m5[k].close, px) >= 0);
      if(back)
        {
         if(mode == END_ON_SWEEP_OR_BREAK) return(g_m5[k].time + (datetime)PeriodSeconds(PERIOD_M5));
         pending = -1;                                // a sweep does not end it: watch again
         continue;
        }
      if(k - pending >= MathMax(0, InpReclaimBars))
         return(g_m5[k].time + (datetime)PeriodSeconds(PERIOD_M5));
     }
   return(redge);
  }

//--- right-edge labels ----------------------------------------------------
string g_edge[];                // labels kept at the right edge (moved on scroll / zoom)
int    g_edgen = 0;

// Time of the bar one bar in from the right edge of the chart window (in the
// future when the chart is shifted).
datetime RightEdgeTime()
  {
   long first = ChartGetInteger(0, CHART_FIRST_VISIBLE_BAR);
   long width = ChartGetInteger(0, CHART_WIDTH_IN_BARS);
   long idx   = first - width + 2;
   int  ps    = PeriodSeconds(_Period);
   if(idx >= 0)
     {
      datetime t = iTime(_Symbol, _Period, (int)idx);
      if(t > 0) return(t);
     }
   datetime t0 = iTime(_Symbol, _Period, 0);
   if(idx >= 0) return(t0);
   return(t0 + (datetime)((-idx) * ps));
  }

void EdgeAdd(const string name)
  {
   ArrayResize(g_edge, g_edgen + 1);
   g_edge[g_edgen++] = name;
  }

void EdgeDrop(const string pfx)
  {
   int k = 0;
   for(int i = 0; i < g_edgen; i++)
      if(StringFind(g_edge[i], pfx) != 0) g_edge[k++] = g_edge[i];
   g_edgen = k;
   ArrayResize(g_edge, k);
  }

void EdgeMove()
  {
   if(g_edgen == 0) return;
   datetime t = RightEdgeTime();
   bool moved = false;
   for(int i = 0; i < g_edgen; i++)
     {
      if(ObjectFind(0, g_edge[i]) < 0) continue;
      if((datetime)ObjectGetInteger(0, g_edge[i], OBJPROP_TIME, 0) == t) continue;
      ObjectMove(0, g_edge[i], 0, t, ObjectGetDouble(0, g_edge[i], OBJPROP_PRICE, 0));
      moved = true;
     }
   if(moved) ChartRedraw();
  }

//--- drawing -----------------------------------------------------------
void DrawLine(const string name, const datetime t1, const datetime t2, const double px, const int kind)
  {
   if(!ObjectCreate(0, name, OBJ_TREND, 0, t1, px, t2, px))
     {
      ObjectMove(0, name, 0, t1, px);
      ObjectMove(0, name, 1, t2, px);
     }
   ObjectSetInteger(0, name, OBJPROP_COLOR, KindColor(kind));
   ObjectSetInteger(0, name, OBJPROP_STYLE, KindStyle(kind));
   ObjectSetInteger(0, name, OBJPROP_WIDTH, KindWidth(kind));
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void DrawLabel(const string name, const datetime t, const double px, const string text,
               const int kind, const bool above, const bool right)
  {
   if(!ObjectCreate(0, name, OBJ_TEXT, 0, t, px))
      ObjectMove(0, name, 0, t, px);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, InpFontName);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, InpTextSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, KindColor(kind));
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, right ? (above ? ANCHOR_RIGHT_LOWER : ANCHOR_RIGHT_UPPER)
                                                   : (above ? ANCHOR_LEFT_LOWER  : ANCHOR_LEFT_UPPER));
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

string LevelText(const int j)
  {
   string s = KindName(g_lv[j].kind);
   if(g_lv[j].back > 0) s += " -" + IntegerToString(g_lv[j].back);
   return(s);
  }

// Rebuilds every object. Returns false while the history is not there yet.
bool Recompute()
  {
   g_lvn = 0;
   ArrayResize(g_lv, 0);
   if(!CollectDays()) return(false);
   if(!CollectTf(PERIOD_W1,  InpPWWeeks,  2, InpShowPW)) return(false);
   if(!CollectTf(PERIOD_MN1, InpPMMonths, 4, InpShowPM)) return(false);

   ObjectsDeleteAll(0, g_pfx_pl);
   EdgeDrop(g_pfx_pl);
   if(g_lvn == 0) { ChartRedraw(); return(true); }

   datetime oldest = g_lv[0].pfrom;
   for(int j = 1; j < g_lvn; j++) if(g_lv[j].pfrom < oldest) oldest = g_lv[j].pfrom;
   if(!LoadM5(oldest)) return(false);

   datetime last  = g_m5[g_m5n - 1].time;
   datetime redge = last + (datetime)((long)MathMax(0, InpExtendBars) * PeriodSeconds(PERIOD_M5));

   datetime t1s[], t2s[];
   ArrayResize(t1s, g_lvn);  ArrayResize(t2s, g_lvn);
   for(int j = 0; j < g_lvn; j++)
     {
      int side = (g_lv[j].kind % 2 == 0 ? +1 : -1);
      t1s[j] = InpFromExtreme ? ExtremeTime(g_lv[j].pfrom, g_lv[j].pto, side, g_lv[j].price, g_lv[j].applied)
                              : g_lv[j].applied;
      t2s[j] = EndTime(side, g_lv[j].price, g_lv[j].applied,
                       g_lv[j].back == 0 ? InpCurrentEnd : InpOlderEnd, redge);
      if(t2s[j] < t1s[j]) t2s[j] = t1s[j];
     }

   for(int j = 0; j < g_lvn; j++)
     {
      int side = (g_lv[j].kind % 2 == 0 ? +1 : -1);
      string base = g_pfx_pl + KindName(g_lv[j].kind) + "_" + IntegerToString(g_lv[j].back);
      DrawLine(base + "_L", t1s[j], t2s[j], g_lv[j].price, g_lv[j].kind);

      if(!InpShowLabels) continue;
      // levels at the same price that end on the same bar share one label
      // ("PDH\x00B7PWH"); the first of them in drawing order owns it
      bool first = true;
      string txt = LevelText(j);
      for(int q = 0; q < g_lvn; q++)
        {
         if(q == j || Pts(g_lv[q].price, g_lv[j].price) != 0 || t2s[q] != t2s[j]) continue;
         if(q < j) { first = false; break; }
         txt += "\x00B7" + LevelText(q);
        }
      if(!first) continue;
      // a line still running reaches redge; only those go to the right edge
      bool edge = (InpLabelPos == LABEL_RIGHT_EDGE && t2s[j] >= redge);
      DrawLabel(base + "_T", edge ? RightEdgeTime() : t2s[j], g_lv[j].price, txt, g_lv[j].kind, side > 0, edge);
      if(edge) EdgeAdd(base + "_T");
     }
   ChartRedraw();
   return(true);
  }

//=== kill zones (from KillZones 1.00 / HMI v2.59) ====================
#define KZ_COUNT  4
#define KZ_MAX    256          // windows kept at most

bool            g_on[KZ_COUNT];
string          g_name[KZ_COUNT];
int             g_start[KZ_COUNT];     // minutes from midnight
int             g_end[KZ_COUNT];
color           g_clr[KZ_COUNT];
ENUM_LINE_STYLE g_sty[KZ_COUNT];
int             g_wid[KZ_COUNT];
color           g_fill[KZ_COUNT];


struct KZWin
  {
   int      zone;
   datetime anchor;            // midnight of the day the window STARTED on
   datetime t_from;
   datetime t_to;
   double   hi;
   double   lo;
   bool     complete;          // window fully elapsed: levels are final
  };

//--- window arithmetic (same as HMI v2.59) ----------------------------
datetime DayOf(const datetime t) { return((datetime)((long)t / 86400 * 86400)); }

// Is bar time t inside window z? A window may wrap midnight; it then belongs
// to (is anchored on) the day it STARTED on.
bool Contains(const int z, const datetime t, datetime &anchor)
  {
   int s = g_start[z], e = g_end[z];
   if(s == e) return(false);
   int m = (int)(((long)t % 86400) / 60);
   datetime day = DayOf(t);
   if(s < e)
     {
      if(m < s || m >= e) return(false);
      anchor = day;
      return(true);
     }
   if(m >= s) { anchor = day;                   return(true); }
   if(m <  e) { anchor = day - (datetime)86400; return(true); }
   return(false);
  }

datetime WindowEnd(const int z, const datetime anchor)
  {
   datetime e = anchor + (datetime)((long)g_end[z] * 60);
   if(g_end[z] <= g_start[z]) e += (datetime)86400;
   return(e);
  }

// The day a window is counted under: the day it ENDS on, so a window that
// wraps midnight belongs to the trading day it runs into.
datetime WindowDay(const int z, const datetime anchor) { return(DayOf(WindowEnd(z, anchor) - 1)); }

//--- kill zone build -----------------------------------------------------
bool KZRecompute()
  {
   if(!InpShowKillZones) { ObjectsDeleteAll(0, g_pfx_kz); EdgeDrop(g_pfx_kz); return(true); }
   int days = MathMax(0, MathMin(InpKZDays, 30));
   // enough M5 bars for the days asked plus weekends and a wrapped window
   int want = (days + 5) * 288;
   MqlRates r[];
   ArraySetAsSeries(r, false);
   int n = CopyRates(_Symbol, PERIOD_M5, 0, want, r);
   if(n < 2) return(false);
   n--;                                            // drop the forming bar

   datetime newest = r[n - 1].time;
   // oldest day drawn: the newest bar's day, then back `days` more days with bars
   datetime first = DayOf(newest);
   int left = days;
   for(int i = n - 2; i >= 0 && left > 0; i--)
     {
      datetime d = DayOf(r[i].time);
      if(d < first) { first = d; left--; }
     }
   datetime oldest = first - (datetime)86400;      // a wrapped window may start the day before

   KZWin w[];
   int wn = 0;
   for(int i = n - 1; i >= 0; i--)
     {
      if(r[i].time < oldest) break;
      for(int z = 0; z < KZ_COUNT; z++)
        {
         if(!g_on[z]) continue;
         datetime anc = 0;
         if(!Contains(z, r[i].time, anc)) continue;
         if(WindowDay(z, anc) < first) continue;   // whole windows of the drawn days only
         int k = -1;
         for(int j = 0; j < wn; j++)
            if(w[j].zone == z && w[j].anchor == anc) { k = j; break; }
         if(k < 0)
           {
            if(wn >= KZ_MAX) continue;
            ArrayResize(w, wn + 1);
            w[wn].zone     = z;
            w[wn].anchor   = anc;
            w[wn].hi       = r[i].high;
            w[wn].lo       = r[i].low;
            w[wn].t_from   = r[i].time;
            w[wn].t_to     = r[i].time;
            w[wn].complete = (newest + (datetime)PeriodSeconds(PERIOD_M5) >= WindowEnd(z, anc));
            wn++;
           }
         else
           {
            if(r[i].high > w[k].hi)     w[k].hi     = r[i].high;
            if(r[i].low  < w[k].lo)     w[k].lo     = r[i].low;
            if(r[i].time < w[k].t_from) w[k].t_from = r[i].time;
            if(r[i].time > w[k].t_to)   w[k].t_to   = r[i].time;
           }
        }
     }

   ObjectsDeleteAll(0, g_pfx_kz);
   EdgeDrop(g_pfx_kz);
   datetime today = DayOf(newest);
   datetime tedge = RightEdgeTime();
   int      m5s   = PeriodSeconds(PERIOD_M5);
   for(int j = 0; j < wn; j++)
     {
      int z = w[j].zone;
      int ext = (w[j].complete ? MathMax(0, InpKZExtendBars) : 1);
      datetime t2 = w[j].t_to + (datetime)((long)ext * PeriodSeconds(PERIOD_M5));
      string base = g_pfx_kz + IntegerToString(z) + "_" + IntegerToString((long)w[j].anchor);
      if(InpKZFill)
        {
         // the window itself: its first bar to its end (the forming bar for a window still running)
         datetime fe = w[j].complete ? WindowEnd(z, w[j].anchor) : w[j].t_to + (datetime)m5s;
         KZDrawBox(base + "_F", w[j].t_from, fe, w[j].hi, w[j].lo, z);
        }
      KZDrawLine(base + "_H", w[j].t_from, t2, w[j].hi, z);
      KZDrawLine(base + "_L", w[j].t_from, t2, w[j].lo, z);
      if(InpKZShowLabel)
        {
         bool edge = (InpKZLabelPos == LABEL_RIGHT_EDGE && WindowDay(z, w[j].anchor) == today);
         datetime lt = edge ? tedge : t2;
         KZDrawLabel(base + "_HT", lt, w[j].hi, g_name[z] + " HIGH", true,  edge);
         KZDrawLabel(base + "_LT", lt, w[j].lo, g_name[z] + " LOW",  false, edge);
         if(edge) { EdgeAdd(base + "_HT"); EdgeAdd(base + "_LT"); }
        }
     }
   ChartRedraw();
   return(true);
  }

void KZDrawLine(const string name, const datetime t1, const datetime t2, const double px, const int z)
  {
   if(!ObjectCreate(0, name, OBJ_TREND, 0, t1, px, t2, px))
     {
      ObjectMove(0, name, 0, t1, px);
      ObjectMove(0, name, 1, t2, px);
     }
   ObjectSetInteger(0, name, OBJPROP_COLOR, g_clr[z]);
   ObjectSetInteger(0, name, OBJPROP_STYLE, g_sty[z]);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, g_wid[z]);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_RAY_LEFT, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void KZDrawBox(const string name, const datetime t1, const datetime t2, const double hi,
               const double lo, const int z)
  {
   if(!ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, hi, t2, lo))
     {
      ObjectMove(0, name, 0, t1, hi);
      ObjectMove(0, name, 1, t2, lo);
     }
   ObjectSetInteger(0, name, OBJPROP_COLOR, g_fill[z]);
   ObjectSetInteger(0, name, OBJPROP_FILL, true);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void KZDrawLabel(const string name, const datetime t, const double px, const string text,
                 const bool above, const bool right)
  {
   if(!ObjectCreate(0, name, OBJ_TEXT, 0, t, px))
      ObjectMove(0, name, 0, t, px);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, InpFontName);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, InpKZTextSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, InpKZTextColor);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, right ? (above ? ANCHOR_RIGHT_LOWER : ANCHOR_RIGHT_UPPER)
                                                   : (above ? ANCHOR_LEFT_LOWER  : ANCHOR_LEFT_UPPER));
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void SetZone(const int z, const bool on, const string nm, const int sh, const int sm,
             const int eh, const int em, const color c, const ENUM_LINE_STYLE st, const int wd,
             const color fc)
  {
   g_on[z]    = on;
   g_name[z]  = nm;
   g_start[z] = sh * 60 + sm;
   g_end[z]   = eh * 60 + em;
   g_clr[z]   = c;
   g_sty[z]   = st;
   g_wid[z]   = wd;
   g_fill[z]  = fc;
  }

void Refresh()
  {
   datetime m5t = iTime(_Symbol, PERIOD_M5, 0);
   if(m5t == 0) return;                           // M5 history not ready yet
   if(g_done && m5t == g_lastM5) return;          // nothing new has closed
   bool ok = Recompute();
   if(!KZRecompute()) ok = false;
   if(ok) { g_done = true; g_lastM5 = m5t; }
  }

//--- events ----------------------------------------------------------
int OnInit()
  {
   SetZone(0, InpKZ1On, InpKZ1Name, InpKZ1StartH, InpKZ1StartM, InpKZ1EndH, InpKZ1EndM, InpKZ1Color, InpKZ1Style, InpKZ1Width, InpKZ1Fill);
   SetZone(1, InpKZ2On, InpKZ2Name, InpKZ2StartH, InpKZ2StartM, InpKZ2EndH, InpKZ2EndM, InpKZ2Color, InpKZ2Style, InpKZ2Width, InpKZ2Fill);
   SetZone(2, InpKZ3On, InpKZ3Name, InpKZ3StartH, InpKZ3StartM, InpKZ3EndH, InpKZ3EndM, InpKZ3Color, InpKZ3Style, InpKZ3Width, InpKZ3Fill);
   SetZone(3, InpKZ4On, InpKZ4Name, InpKZ4StartH, InpKZ4StartM, InpKZ4EndH, InpKZ4EndM, InpKZ4Color, InpKZ4Style, InpKZ4Width, InpKZ4Fill);
   g_pfx    = "PPL_" + IntegerToString((long)ChartID() % 100000) + "_";
   g_pfx_pl = g_pfx + "P_";
   g_pfx_kz = g_pfx + "K_";
   IndicatorSetString(INDICATOR_SHORTNAME, "PeriodLevels");
   g_done = false;
   g_lastM5 = 0;
   EventSetTimer(15);                             // retries while history loads; weekends
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, g_pfx);
   g_edgen = 0;
   ArrayResize(g_edge, 0);
   ChartRedraw();
  }

void OnTimer() { Refresh(); EdgeMove(); }

// scroll / zoom / resize: keep the right-edge labels at the edge
void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
  {
   if(id == CHARTEVENT_CHART_CHANGE) EdgeMove();
  }

int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[], const double &high[],
                const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
  {
   Refresh();
   EdgeMove();                                    // a new bar on a shifted chart moves the edge
   return(rates_total);
  }
//+------------------------------------------------------------------+
