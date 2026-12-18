//+------------------------------------------------------------------+
//|                                                 KillZones.mq5    |
//|  Session (kill zone) HIGH / LOW lines                            |
//|                                                                  |
//|  Taken out of HMI v2.59 (InpShowKillZones and the v2.59 day      |
//|  selection) as a stand-alone indicator. Mark only: lines and     |
//|  labels, no buffers, no alerts, no log rows.                     |
//|                                                                  |
//|  All hours are BROKER SERVER TIME, not your local time and not   |
//|  New York time. Check the server clock in MT5 (Market Watch) and |
//|  shift these values yourself; they do not follow DST for you.    |
//+------------------------------------------------------------------+
#property copyright "HMI"
#property version   "1.00"
#property description "Session (kill zone) high / low lines - ASIA, LONDON, NY AM, NY PM."
#property description "Hours are broker server time. Mark only."
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0

// No comment on the input lines themselves: the MT5 dialog then shows the
// variable names. What each one does is written above it.

input group "=== General ==="
// today (the server day of the newest M5 bar) plus this many earlier trading
// days (days with M5 bars - weekends do not count); 0 = today only
input int    InpKZDays          = 0;
// a finished window's lines run this many M5 bars past its last bar
// (a window still forming runs one bar past it)
input int    InpKZExtendBars    = 24;
input bool   InpKZShowLabel     = true;
input string InpFontName        = "Arial";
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

//--- state -----------------------------------------------------------
#define KZ_COUNT  4
#define KZ_MAX    256          // windows kept at most

bool            g_on[KZ_COUNT];
string          g_name[KZ_COUNT];
int             g_start[KZ_COUNT];     // minutes from midnight
int             g_end[KZ_COUNT];
color           g_clr[KZ_COUNT];
ENUM_LINE_STYLE g_sty[KZ_COUNT];
int             g_wid[KZ_COUNT];

string   g_pfx    = "";
datetime g_lastM5 = 0;
bool     g_done   = false;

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

//--- build -------------------------------------------------------------
bool Recompute()
  {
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

   ObjectsDeleteAll(0, g_pfx);
   for(int j = 0; j < wn; j++)
     {
      int z = w[j].zone;
      int ext = (w[j].complete ? MathMax(0, InpKZExtendBars) : 1);
      datetime t2 = w[j].t_to + (datetime)((long)ext * PeriodSeconds(PERIOD_M5));
      string base = g_pfx + IntegerToString(z) + "_" + IntegerToString((long)w[j].anchor);
      DrawLine(base + "_H", w[j].t_from, t2, w[j].hi, z);
      DrawLine(base + "_L", w[j].t_from, t2, w[j].lo, z);
      if(InpKZShowLabel)
        {
         DrawLabel(base + "_HT", t2, w[j].hi, g_name[z] + " HIGH", true);
         DrawLabel(base + "_LT", t2, w[j].lo, g_name[z] + " LOW",  false);
        }
     }
   ChartRedraw();
   return(true);
  }

void DrawLine(const string name, const datetime t1, const datetime t2, const double px, const int z)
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

void DrawLabel(const string name, const datetime t, const double px, const string text, const bool above)
  {
   if(!ObjectCreate(0, name, OBJ_TEXT, 0, t, px))
      ObjectMove(0, name, 0, t, px);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, InpFontName);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, InpKZTextSize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, InpKZTextColor);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, above ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void Refresh()
  {
   datetime m5t = iTime(_Symbol, PERIOD_M5, 0);
   if(m5t == 0) return;                            // M5 history not ready yet
   if(g_done && m5t == g_lastM5) return;           // nothing new has closed
   if(Recompute()) { g_done = true; g_lastM5 = m5t; }
  }

void SetZone(const int z, const bool on, const string nm, const int sh, const int sm,
             const int eh, const int em, const color c, const ENUM_LINE_STYLE st, const int wd)
  {
   g_on[z]    = on;
   g_name[z]  = nm;
   g_start[z] = sh * 60 + sm;
   g_end[z]   = eh * 60 + em;
   g_clr[z]   = c;
   g_sty[z]   = st;
   g_wid[z]   = wd;
  }

//--- events ----------------------------------------------------------
int OnInit()
  {
   SetZone(0, InpKZ1On, InpKZ1Name, InpKZ1StartH, InpKZ1StartM, InpKZ1EndH, InpKZ1EndM, InpKZ1Color, InpKZ1Style, InpKZ1Width);
   SetZone(1, InpKZ2On, InpKZ2Name, InpKZ2StartH, InpKZ2StartM, InpKZ2EndH, InpKZ2EndM, InpKZ2Color, InpKZ2Style, InpKZ2Width);
   SetZone(2, InpKZ3On, InpKZ3Name, InpKZ3StartH, InpKZ3StartM, InpKZ3EndH, InpKZ3EndM, InpKZ3Color, InpKZ3Style, InpKZ3Width);
   SetZone(3, InpKZ4On, InpKZ4Name, InpKZ4StartH, InpKZ4StartM, InpKZ4EndH, InpKZ4EndM, InpKZ4Color, InpKZ4Style, InpKZ4Width);
   g_pfx = "KZN_" + IntegerToString((long)ChartID() % 100000) + "_";
   IndicatorSetString(INDICATOR_SHORTNAME, "KillZones");
   g_done = false;
   g_lastM5 = 0;
   EventSetTimer(15);                              // retries while history loads; weekends
   return(INIT_SUCCEEDED);
  }

void OnDeinit(const int reason)
  {
   EventKillTimer();
   ObjectsDeleteAll(0, g_pfx);
   ChartRedraw();
  }

void OnTimer() { Refresh(); }

int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[], const double &high[],
                const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
  {
   Refresh();
   return(rates_total);
  }
//+------------------------------------------------------------------+
