//+------------------------------------------------------------------+
//| HMI_ObjectManager.mqh — the ONLY module allowed to call Object*  |
//| State is never read back from the chart (Rule 53).               |
//+------------------------------------------------------------------+
#ifndef HMI_OM_MQH
#define HMI_OM_MQH
#include "HMI_BPREngine.mqh"
#include "HMI_Style.mqh"
#include "HMI_KillZone.mqh"
#include "HMI_Ranges.mqh"
#include "HMI_PriceActionEngine.mqh"
#include "HMI_LiquidityLevels.mqh"
#include "HMI_StrengthEngine.mqh"     // v2.56: strength line (display only)
#include "HMI_QualityEngine.mqh"      // v2.57: quality line (display only)
#include "HMI_StageEngine.mqh"        // v2.58: stage, reasons, the trend panel's rows (display only)

#define TT_MARK  "MK"
#define TT_CTX   "CX"
#define TT_TR    "TR"
#define TT_LIQ   "LQ"
#define TT_POI   "P4"
#define TT_BLK   "MB"
#define TT_ARM   "MA"
#define TT_MDL   "ML"
#define TT_LVL   "LV"
#define TT_BPR   "BZ"
#define TT_PRV   "DB"
#define TT_KZ    "KZ"
#define TT_PL    "PL"     // BRI-09 PD / PW / PM level lines + labels
#define TT_LQE   "LE"     // BRI-09 SWEEP / BROKEN labels
#define TT_PLH   "PH"     // v2.59 earlier PD / PW / PM levels (display only)
#define TT_TPN   "TP"     // v2.58 trend panel: background + label column + value column

string OM_Prefix() { return(HMI_PREFIX + "_" + g_inst + "_"); }

string OM_Name(const string tt, const long owner, const int sub)
  {
   return(OM_Prefix() + tt + "_" + IntegerToString(owner) + "_" + IntegerToString(sub));
  }

void OM_Register(const string name)
  {
   // Unique by name, whatever the caller believes about ObjectCreate's return
   // value (9.1). A registry that can hold the same name twice makes OM_Trim
   // delete a real object for every phantom entry, and the callers are spread
   // over six sites - making the invariant hold here is the only place it
   // cannot be forgotten.
   for(int i = 0; i < g_obj_n; i++) if(g_obj[i] == name) return;
   if(g_obj_n >= MAX_OBJREG) return;
   g_obj[g_obj_n] = name;
   g_obj_n++;
  }

//--- multi-instance safety (Rule 55) --------------------------------
// The instance marker carries the id of the terminal PROCESS that made it.
// Chart objects are saved with the chart, so after a kill, a crash or a
// restart the previous run's marker is still there: the old code saw it,
// took the next tag, and left every object of the dead run on the chart for
// good (OM_DeleteOwnAll only ever touches its own prefix). The run id lives
// in a TEMPORARY terminal global - created on the first HMI init of a
// terminal session, never written to disk, gone when the terminal exits -
// so a marker whose run id is not ours was made by a terminal that no
// longer runs, and its whole family is safe to delete. Within one run a
// marker is either live or already removed by its owner's OnDeinit. This
// reads ownership from the chart, not state (Rule 53): no engine sees it.
#define HMI_RUN_GV  "HMI_RUN_ID"

long OM_RunId()
  {
   if(g_run_id > 0) return(g_run_id);
   if(!GlobalVariableCheck(HMI_RUN_GV))
     {
      GlobalVariableTemp(HMI_RUN_GV);                                  // 0, not persisted
      GlobalVariableSetOnCondition(HMI_RUN_GV, (double)(long)TimeLocal(), 0.0);
     }
   g_run_id = (long)GlobalVariableGet(HMI_RUN_GV);
   if(g_run_id <= 0)                                                   // pathological: still be unique
     {
      g_run_id = (long)TimeLocal();
      GlobalVariableSet(HMI_RUN_GV, (double)g_run_id);
     }
   return(g_run_id);
  }

// Every OnInit of every HMI instance in this terminal run takes the next
// number, so (run, init) names one indicator lifetime: the log can tell a
// build of this initialisation from one of the previous initialisation on
// the same chart, where inst and build= start over (A-48). CAS loop: two
// charts initialising at once must not share a number.
#define HMI_INIT_GV "HMI_INIT_SEQ"
int OM_NextInitSeq()
  {
   if(!GlobalVariableCheck(HMI_INIT_GV)) GlobalVariableTemp(HMI_INIT_GV);
   for(int tries = 0; tries < 32; tries++)
     {
      double cur = GlobalVariableGet(HMI_INIT_GV);
      if(GlobalVariableSetOnCondition(HMI_INIT_GV, cur + 1.0, cur)) return((int)(cur + 1.0));
     }
   return((int)(GetTickCount64() % 1000000));         // contended beyond reason: still unique enough
  }

string OM_MarkerName(const string tag) { return(HMI_PREFIX + "_" + tag + "_" + TT_MARK + "_0_0"); }

bool OM_MarkerCreate(const string mk)
  {
   if(!ObjectCreate(0, mk, OBJ_LABEL, 0, 0, 0)) return(false);
   ObjectSetInteger(0, mk, OBJPROP_TIMEFRAMES, OBJ_NO_PERIODS);
   ObjectSetInteger(0, mk, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, mk, OBJPROP_SELECTABLE, false);
   ObjectSetString (0, mk, OBJPROP_TEXT, "run=" + IntegerToString(OM_RunId()));
   return(true);
  }

void OM_DeleteByPrefix(const string pfx)
  {
   for(int i = ObjectsTotal(0, -1, -1) - 1; i >= 0; i--)
     {
      string nm = ObjectName(0, i, -1, -1);
      if(StringFind(nm, pfx) == 0) ObjectDelete(0, nm);
     }
  }

// Collect first, delete second: deleting while walking the object list by
// index would shift the entries still to be visited.
void OM_SweepStaleInstances()
  {
   string head = HMI_PREFIX + "_";
   string tail = "_" + TT_MARK + "_0_0";
   int    hl   = StringLen(head);
   long   run  = OM_RunId();
   string stale[];
   int    ns = 0;

   for(int i = ObjectsTotal(0, -1, -1) - 1; i >= 0; i--)
     {
      string nm = ObjectName(0, i, -1, -1);
      if(StringLen(nm) != hl + 4 + StringLen(tail)) continue;
      if(StringFind(nm, head) != 0 || StringFind(nm, tail) != hl + 4) continue;
      string txt = ObjectGetString(0, nm, OBJPROP_TEXT);
      if(StringFind(txt, "run=") != 0) continue;              // pre-v2.49 marker: owner unknown, leave it
      if(StringToInteger(StringSubstr(txt, 4)) == run) continue;   // alive in this terminal run
      ArrayResize(stale, ns + 1);
      stale[ns] = StringSubstr(nm, hl, 4);
      ns++;
     }
   for(int s2 = 0; s2 < ns; s2++)
     {
      OM_DeleteByPrefix(head + stale[s2] + "_");
      PrintFormat("HMI: removed the objects of instance %s left by a previous terminal run", stale[s2]);
     }
  }

bool OM_ClaimInstance()
  {
   OM_SweepStaleInstances();

   long h = ChartID();
   for(int i = 0; i < StringLen(_Symbol); i++)
      h = h * 31 + StringGetCharacter(_Symbol, i);

   for(int k = 0; k < 64; k++)
     {
      int  v   = (int)((h + (long)k * 40503) & 0xFFFF);
      string tag = StringFormat("%04X", v);
      string mk  = OM_MarkerName(tag);
      if(ObjectFind(0, mk) >= 0) continue;                 // taken by another live instance
      if(!OM_MarkerCreate(mk)) continue;
      g_inst = tag;
      OM_Register(mk);
      return(true);
     }
   return(false);
  }

void OM_DeleteOwnAll()
  {
   OM_DeleteByPrefix(OM_Prefix());                          // own instance only (Rule 55)
   g_obj_n = 0;
  }

void OM_RecreateMarker()
  {
   string mk = OM_MarkerName(g_inst);
   OM_MarkerCreate(mk);
   OM_Register(mk);
  }

void OM_Unregister(const string name)
  {
   for(int i = 0; i < g_obj_n; i++)
      if(g_obj[i] == name)
        {
         for(int k = i + 1; k < g_obj_n; k++) g_obj[k-1] = g_obj[k];
         g_obj_n--;
         return;
        }
  }

// Drop the graphics of one owner while its record stays in memory
// (Spec 14.7: graphics are trimmed, records are not).
void OM_DeleteOwner(const string tt, const long owner, const int subs)
  {
   for(int s2 = 0; s2 < subs; s2++)
     {
      string nm = OM_Name(tt, owner, s2);
      ObjectDelete(0, nm);
      OM_Unregister(nm);
     }
  }

void OM_DeleteName(const string name)
  {
   ObjectDelete(0, name);
   OM_Unregister(name);
  }

bool OM_Protected(const string name)
  {
   // the instance marker owns the tag and the panel is rebuilt every bar:
   // trimming either one would break multi-instance safety or flicker
   return(StringFind(name, "_" + TT_MARK + "_") >= 0 ||
          StringFind(name, "_" + TT_CTX  + "_") >= 0 ||
          StringFind(name, "_" + TT_TPN  + "_") >= 0 ||
          StringFind(name, "_" + TT_KZ   + "_") >= 0 ||
          StringFind(name, "_" + TT_LIQ  + "_") >= 0 ||
          StringFind(name, "_" + TT_PL   + "_") >= 0 ||
          StringFind(name, "_" + TT_PLH  + "_") >= 0 ||
          StringFind(name, "_" + TT_LQE  + "_") >= 0);     // v2.46: bounded by MAX_LIQEV; trimming
                                                           // them live but not after a rebuild made
                                                           // the two show different label sets
  }

void OM_Trim()
  {
   int lim = MathMax(50, InpObjectHistoryLimit);
   int i = 0;
   while(g_obj_n > lim && i < g_obj_n)
     {
      if(OM_Protected(g_obj[i])) { i++; continue; }
      ObjectDelete(0, g_obj[i]);
      for(int k = i + 1; k < g_obj_n; k++) g_obj[k-1] = g_obj[k];
      g_obj_n--;
     }
  }

//--- primitives -----------------------------------------------------
void OM_Rect(const string name, const datetime t1, const double p1,
             const datetime t2, const double p2, const StyleZone &st,
             const int tf_mask = OBJ_ALL_PERIODS)
  {
   if(!ObjectCreate(0, name, OBJ_RECTANGLE, 0, t1, p1, t2, p2))
     {
      ObjectMove(0, name, 0, t1, p1);
      ObjectMove(0, name, 1, t2, p2);
     }
   else OM_Register(name);
   ObjectSetInteger(0, name, OBJPROP_COLOR, st.clr);
   ObjectSetInteger(0, name, OBJPROP_FILL, st.fill);
   ObjectSetInteger(0, name, OBJPROP_STYLE, st.style);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, st.width);
   ObjectSetInteger(0, name, OBJPROP_BACK, true);
   ObjectSetInteger(0, name, OBJPROP_TIMEFRAMES, tf_mask);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void OM_Text(const string name, const datetime t, const double p,
             const string text, const StyleText &st, const ENUM_ANCHOR_POINT anchor,
             const int tf_mask = OBJ_ALL_PERIODS)
  {
   if(!ObjectCreate(0, name, OBJ_TEXT, 0, t, p))
      ObjectMove(0, name, 0, t, p);
   else OM_Register(name);
   ObjectSetString(0, name, OBJPROP_TEXT, text);            // text never goes in the name
   ObjectSetString(0, name, OBJPROP_FONT, InpFontName);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, st.size);
   ObjectSetInteger(0, name, OBJPROP_COLOR, st.clr);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, anchor);
   ObjectSetInteger(0, name, OBJPROP_TIMEFRAMES, tf_mask);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void OM_Level(const string name, const datetime t1, const datetime t2,
              const double price, const StyleZone &st,
              const int tf_mask = OBJ_ALL_PERIODS)
  {
   if(!ObjectCreate(0, name, OBJ_TREND, 0, t1, price, t2, price))
     {
      ObjectMove(0, name, 0, t1, price);
      ObjectMove(0, name, 1, t2, price);
     }
   else OM_Register(name);
   ObjectSetInteger(0, name, OBJPROP_COLOR, st.clr);
   ObjectSetInteger(0, name, OBJPROP_STYLE, st.style);
   ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, false);
   ObjectSetInteger(0, name, OBJPROP_WIDTH, st.width);
   ObjectSetInteger(0, name, OBJPROP_TIMEFRAMES, tf_mask);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

//--- v2.58 panel boxes -----------------------------------------------
// A box is a background rectangle with one or two columns of labels, laid
// out from the measured text widths, so no text sits on the candles or the
// level lines behind it. Every draw deletes and recreates the box's objects,
// background first: MT5 paints chart objects in creation order, so a box
// made once would end up under every line drawn after it.
#define MAX_PANEL_ROWS 16

color OM_PanelBg()
  {
   if(InpPanelBgColor != clrNONE) return(InpPanelBgColor);
   return((color)ChartGetInteger(0, CHART_COLOR_BACKGROUND));
  }

void OM_BoxLabel(const string name, const string text, const ENUM_BASE_CORNER corner, const int x, const int y,
                 const int fsize, const color clr)
  {
   if(ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0)) OM_Register(name);
   ObjectSetInteger(0, name, OBJPROP_CORNER, corner);
   ObjectSetInteger(0, name, OBJPROP_ANCHOR, ANCHOR_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetString(0, name, OBJPROP_FONT, InpPanelFontName);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, fsize);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
  }

void OM_BoxClear(const string tt, const int maxrows)
  {
   for(int i = 0; i <= 2 * maxrows; i++) OM_DeleteName(OM_Name(tt, 0, i));
  }

// the background (sub 0); left / top as the corner measures them
void OM_BoxBg(const string tt, const ENUM_BASE_CORNER corner, const int left, const int top, const int W, const int H)
  {
   string bg = OM_Name(tt, 0, 0);
   if(ObjectCreate(0, bg, OBJ_RECTANGLE_LABEL, 0, 0, 0)) OM_Register(bg);
   ObjectSetInteger(0, bg, OBJPROP_CORNER, corner);
   ObjectSetInteger(0, bg, OBJPROP_XDISTANCE, left);
   ObjectSetInteger(0, bg, OBJPROP_YDISTANCE, top);
   ObjectSetInteger(0, bg, OBJPROP_XSIZE, W);
   ObjectSetInteger(0, bg, OBJPROP_YSIZE, H);
   ObjectSetInteger(0, bg, OBJPROP_BGCOLOR, OM_PanelBg());
   ObjectSetInteger(0, bg, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, bg, OBJPROP_COLOR, InpPanelBorderColor);
   ObjectSetInteger(0, bg, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, bg, OBJPROP_BACK, false);
   ObjectSetInteger(0, bg, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, bg, OBJPROP_HIDDEN, true);
  }

// Sub 0 = the background, 1 .. maxrows = the left column, maxrows + 1 .. = the
// right one; an empty left column (all "") gives a one-column box. For a
// right / lower corner the distances are measured to the box's left / top
// side, so every text is anchored at its upper left and both columns stay
// aligned whichever corner is chosen.
void OM_DrawBox(const string tt, const ENUM_BASE_CORNER corner, const int bx, const int by, const int fsize,
                const string &lab[], const color &lc[], const string &val[], const color &vc[], const int n,
                const int maxrows)
  {
   OM_BoxClear(tt, maxrows);
   int rows = MathMin(n, maxrows);
   if(rows <= 0) return;
   TextSetFont(InpPanelFontName, -fsize * 10);     // the font and size an OBJ_LABEL of fsize points is drawn at
   int lw = 0, vw = 0, th = 0;
   for(int i = 0; i < rows; i++)
     {
      uint w = 0, h = 0;
      if(lab[i] != "" && TextGetSize(lab[i], w, h)) { lw = MathMax(lw, (int)w);  th = MathMax(th, (int)h); }
      if(val[i] != "" && TextGetSize(val[i], w, h)) { vw = MathMax(vw, (int)w);  th = MathMax(th, (int)h); }
     }
   if(th <= 0) th = fsize + 6;
   int pad  = 6;
   int gap  = (lw > 0 ? 12 : 0);
   int step = th + 2;
   // + 6: a measured width can still come out a few pixels short of the drawn
   // one (font substitution; the MT5 run 2026-10-28 had the last bracket on the border)
   int W = pad + lw + gap + vw + pad + 6;
   int H = pad + rows * step - 2 + pad;
   bool right = (corner == CORNER_RIGHT_UPPER || corner == CORNER_RIGHT_LOWER);
   bool lower = (corner == CORNER_LEFT_LOWER  || corner == CORNER_RIGHT_LOWER);
   int left = (right ? bx + W : bx);
   int top  = (lower ? by + H : by);
   OM_BoxBg(tt, corner, left, top, W, H);
   int xl = (right ? left - pad : left + pad);
   int xv = (right ? left - pad - lw - gap : left + pad + lw + gap);
   for(int i = 0; i < rows; i++)
     {
      int y = (lower ? top - pad - i * step : top + pad + i * step);
      if(lab[i] != "") OM_BoxLabel(OM_Name(tt, 0, 1 + i), lab[i], corner, xl, y, fsize, lc[i]);
      if(val[i] != "") OM_BoxLabel(OM_Name(tt, 0, 1 + maxrows + i), val[i], corner, xv, y, fsize, vc[i]);
     }
  }

// v2.58r4: a one-column box whose rows are runs of coloured segments
// (seg / sc / rw = text, colour, row; rows in order). A segment starts at the
// measured width of its row's text before it - the whole prefix, not a sum of
// pieces - so a row reads as one text. Subs 1 .. maxsub; deletes 0 .. maxsub.
void OM_DrawSegBox(const string tt, const ENUM_BASE_CORNER corner, const int bx, const int by, const int fsize,
                   const string &seg[], const color &sc[], const int &rw[], const int n, const int maxsub)
  {
   for(int i = 0; i <= maxsub; i++) OM_DeleteName(OM_Name(tt, 0, i));
   int segs = MathMin(n, maxsub);
   if(segs <= 0) return;
   TextSetFont(InpPanelFontName, -fsize * 10);
   int off[];
   ArrayResize(off, segs);
   int rwid = 0, th = 0, cur = -1;
   string pre = "";
   for(int i = 0; i < segs; i++)
     {
      if(rw[i] != cur) { cur = rw[i];  pre = ""; }
      uint w = 0, h = 0;
      off[i] = 0;
      if(pre != "" && TextGetSize(pre, w, h)) off[i] = (int)w;
      pre += seg[i];
      if(TextGetSize(pre, w, h)) { rwid = MathMax(rwid, (int)w);  th = MathMax(th, (int)h); }
     }
   if(th <= 0) th = fsize + 6;
   int pad  = 6;
   int step = th + 2;
   int rows = rw[segs - 1] + 1;
   int W = pad + rwid + pad + 6;                      // + 6 as in OM_DrawBox
   int H = pad + rows * step - 2 + pad;
   bool right = (corner == CORNER_RIGHT_UPPER || corner == CORNER_RIGHT_LOWER);
   bool lower = (corner == CORNER_LEFT_LOWER  || corner == CORNER_RIGHT_LOWER);
   int left = (right ? bx + W : bx);
   int top  = (lower ? by + H : by);
   OM_BoxBg(tt, corner, left, top, W, H);
   for(int i = 0; i < segs; i++)
     {
      if(seg[i] == "") continue;
      int x = (right ? left - pad - off[i] : left + pad + off[i]);
      int y = (lower ? top - pad - rw[i] * step : top + pad + rw[i] * step);
      OM_BoxLabel(OM_Name(tt, 0, 1 + i), seg[i], corner, x, y, fsize, sc[i]);
     }
  }

//--- the trend panel (requirement §2): H4 direction, strength, quality, stage, reasons ---
#define TPN_ROWS 8                    // the trend panel's subs: 0 .. 2 TPN_ROWS (FULL's two columns, COMPACT's segments)

color OM_TrendColor(const int ck)
  {
   if(ck == PC_LAB) return(InpTrendLabelColor);                // v2.58r4: 强度 / 质量 / 原因 / ｜ in a compact row
   if(ck == PC_HIGH || ck == PC_MID || ck == PC_LOW)          // v2.58r3: tier colours, never red / green by default
     {
      if(!InpTrendTierColors) return(InpTrendValueColor);
      return(ck == PC_HIGH ? InpTierHighColor : (ck == PC_MID ? InpTierMidColor : InpTierLowColor));
     }
   if(!InpPanelColorByContext || ck == PC_BASE) return(InpTrendValueColor);
   if(ck == PC_BULL)  return(InpPanelCtxBullColor);
   if(ck == PC_BEAR)  return(InpPanelCtxBearColor);
   if(ck == PC_TRANS) return(InpPanelCtxTransColor);
   return(InpPanelCtxRangeColor);
  }

// COMPACT (default): three rows - H4 空头｜正常回撤 / 强度 …｜质量 … / 原因 …
// FULL: the five labelled rows. Neither has the 数据截至 row (v2.58r4).
void OM_DrawTrendPanel()
  {
   if(InpPanelMode == PANEL_OFF) { OM_BoxClear(TT_TPN, TPN_ROWS);  return; }
   if(InpPanelMode == PANEL_COMPACT)
     {
      string seg[];
      int    ck[], rw[];
      int n = StgCompactRows(seg, ck, rw);
      color sc[];
      ArrayResize(sc, n);
      for(int i = 0; i < n; i++) sc[i] = OM_TrendColor(ck[i]);
      OM_DrawSegBox(TT_TPN, InpTrendCorner, InpTrendX, InpTrendY, InpTrendFontSize, seg, sc, rw, n, 2 * TPN_ROWS);
      return;
     }
   string lab[], val[];
   int    ck[];
   StgPanelRows(lab, val, ck);
   color lc[STG_FULL_ROWS], vc[STG_FULL_ROWS];
   for(int i = 0; i < STG_FULL_ROWS; i++) { lc[i] = InpTrendLabelColor;  vc[i] = OM_TrendColor(ck[i]); }
   OM_DrawBox(TT_TPN, InpTrendCorner, InpTrendX, InpTrendY, InpTrendFontSize, lab, lc, val, vc, STG_FULL_ROWS, TPN_ROWS);
  }

//================== kill zone bookkeeping ==========================
#define MAX_KZ_DRAWN MAX_KZ_INST     // one bookkeeping slot per window KZCollect can return
int      g_kzd_zone[MAX_KZ_DRAWN];
datetime g_kzd_anchor[MAX_KZ_DRAWN];
int      g_kzd_n = 0;

// The trading range is versioned (Rule 4): every BOS / CHOCH / forward
// extension closes the live version and appends a new one with a NEW id,
// hence a NEW object name. Without tracking the drawn version, the
// superseded rectangle stayed on the chart forever (A-18).
long     g_tr_drawn_id = -1;

void OM_KZDelete(const int zone, const datetime anchor)
  {
   for(int s2 = 0; s2 < 4; s2++)
     {
      string nm = OM_Name(TT_KZ, (long)anchor, zone * 4 + s2);
      ObjectDelete(0, nm);
      OM_Unregister(nm);
     }
  }

void OM_SyncKillZones()
  {
   KZInst kz[];
   int n = (InpShowKillZones ? KZCollect(kz) : 0);

   //--- drop windows that scrolled out of range or were switched off
   for(int d = g_kzd_n - 1; d >= 0; d--)
     {
      bool still = false;
      for(int i = 0; i < n && !still; i++)
         if(kz[i].zone == g_kzd_zone[d] && kz[i].anchor == g_kzd_anchor[d]) still = true;
      if(still) continue;
      OM_KZDelete(g_kzd_zone[d], g_kzd_anchor[d]);
      for(int k = d + 1; k < g_kzd_n; k++)
        {
         g_kzd_zone[k-1]   = g_kzd_zone[k];
         g_kzd_anchor[k-1] = g_kzd_anchor[k];
        }
      g_kzd_n--;
     }
   if(n <= 0) return;

   for(int i = 0; i < n; i++)
     {
      int z = kz[i].zone;
      // a window still forming is not extended: it reads as live, not final
      int ext = (kz[i].complete ? InpKZExtendBars : 1);
      datetime t2 = kz[i].t_to + (datetime)((long)ext * PeriodSeconds(PERIOD_M5));

      OM_Level(OM_Name(TT_KZ, (long)kz[i].anchor, z * 4 + 0),
               kz[i].t_from, t2, kz[i].hi, g_kz_style[z]);
      OM_Level(OM_Name(TT_KZ, (long)kz[i].anchor, z * 4 + 1),
               kz[i].t_from, t2, kz[i].lo, g_kz_style[z]);
      if(InpKZShowLabel)
        {
         OM_Text(OM_Name(TT_KZ, (long)kz[i].anchor, z * 4 + 2), t2, kz[i].hi,
                 g_kz_name[z] + " HIGH", TS_KZ, ANCHOR_LEFT_LOWER);
         OM_Text(OM_Name(TT_KZ, (long)kz[i].anchor, z * 4 + 3), t2, kz[i].lo,
                 g_kz_name[z] + " LOW", TS_KZ, ANCHOR_LEFT_UPPER);
        }

      bool known = false;
      for(int d = 0; d < g_kzd_n && !known; d++)
         if(g_kzd_zone[d] == z && g_kzd_anchor[d] == kz[i].anchor) known = true;
      if(!known && g_kzd_n < MAX_KZ_DRAWN)
        {
         g_kzd_zone[g_kzd_n]   = z;
         g_kzd_anchor[g_kzd_n] = kz[i].anchor;
         g_kzd_n++;
        }
     }
  }

//--- helpers --------------------------------------------------------
datetime OM_RightEdge()
  {
   datetime last = (g_m5_n > 0 ? g_m5[g_m5_n-1].time : TimeCurrent());
   return(last + (datetime)((long)InpLevelLineExtendBars * PeriodSeconds(PERIOD_M5)));
  }

int POIVis(const H4POI &p)
  {
   if(p.state == POI_INVALID || p.state == POI_EXPIRED) return(2);
   return(p.state == POI_TOUCHED ? 1 : 0);
  }

// v2.59 display only: open time of the first M5 bar of the oldest of the last
// `days` server-time days in the loaded window; 0 = no limit (days <= 0, or the
// window holds no more than that many days).
datetime M5DaysKeepFrom(const int days)
  {
   if(days <= 0 || g_m5_n <= 0) return(0);
   long cur  = (long)g_m5[g_m5_n - 1].time / 86400;
   int  seen = 1;
   for(int k = g_m5_n - 2; k >= 0; k--)
     {
      long d = (long)g_m5[k].time / 86400;
      if(d == cur) continue;
      if(++seen > days) return(g_m5[k + 1].time);
      cur = d;
     }
   return(0);
  }

int BlkVis(const M5Block &b)
  {
   switch(b.state)
     {
      case BLOCK_ARMED:   return(3);
      case BLOCK_TOUCHED: return(2);
      case BLOCK_INVALID:
      case BLOCK_EXPIRED: return(4);
     }
   return(1);
  }

//--- panel text ----------------------------------------------------
// PANEL_FULL's cycle row: which models of the cycle have fired, and which are
// N/A ("no reference was frozen, it will never fire" - invisible on the
// chart). v2.58r4: no longer in COMPACT, whose M5 row gives the counts.
string OM_PanelCycleLine()
  {
   if(!SafeIdx(g_active_cyc, g_cyc_n)) return("CYCLE: none");

   IdentificationCycle cy = g_cyc[g_active_cyc];
   string s = "#" + IntegerToString(cy.cycle_id) + " " +
              (cy.dir == DIR_BULL ? "BULL" : "BEAR");
   string done = "", na = "";
   for(int m = 0; m < MDL_COUNT; m++)
     {
      if(cy.result[m] == MR_CONFIRMED) done += "  " + ModelName(m) + " OK";
      if(cy.result[m] == MR_NA)        na   += "  " + ModelName(m) + " N/A";
     }
   if(done == "" && na == "") s += "   (watching)";
   else                       s += "  " + done + na;
   if(cy.anchor_invalidated) s += "   [ANCHOR INVALIDATED]";
   if(cy.ctx_changed)        s += "   [CTX CHANGED]";
   return(s);
  }

// a diagnostic row: longer than an OBJ_LABEL shows (63 characters) -> wrapped
// onto indented rows (StgWrap = stage_sim.wrap), never cut off
void OM_PanelAdd(string &L[], color &C[], int &n, const string text, const color clr)
  {
   string parts[];
   int k = StgWrap(text, parts);
   for(int i = 0; i < k && n < MAX_PANEL_ROWS; i++) { L[n] = parts[i];  C[n] = clr;  n++; }
  }

// v2.58r4 COMPACT row 1 (StgM5Row): the active cycle's model counts and flags,
// else the session, else the context
string OM_M5StatusRow(bool &tracking)
  {
   bool cyc_on = (SafeIdx(g_active_cyc, g_cyc_n) && g_cyc[g_active_cyc].state == CY_ACTIVE);
   int done = 0, pend = 0;
   string armed = "";
   bool anc = false, chg = false;
   if(cyc_on)
     {
      for(int m = 0; m < MDL_COUNT; m++)
        {
         if(g_cyc[g_active_cyc].result[m] == MR_CONFIRMED) done++;
         if(g_cyc[g_active_cyc].result[m] == MR_PENDING)   pend++;
        }
      armed = StgShortTime(g_cyc[g_active_cyc].armed_time);
      anc   = g_cyc[g_active_cyc].anchor_invalidated;
      chg   = g_cyc[g_active_cyc].ctx_changed;
     }
   tracking = (cyc_on && pend > 0);
   return(StgM5Row(g_ready, cyc_on, armed, done, pend, anc, chg, g_sess.active, StgShortTime(g_sess.start_time),
                   g_ctx == CTX_BULLISH || g_ctx == CTX_BEARISH));
  }

// v2.58: the trend (direction, strength, quality, stage, reasons) is the trend
// panel's; this one keeps the diagnostics. v2.58r4 COMPACT: two rows - the M5
// tracking state and today's range against ADR (+ ATR when switched on, + the
// liquidity history wait while it lasts). FULL: the header, the same M5 row,
// the structure counters, the score items, POI / gap rejections, session,
// liquidity history, the cycle with its six models, ATR / ADR.
void OM_DrawPanel()
  {
   OM_DrawTrendPanel();
   if(InpPanelMode == PANEL_OFF) { OM_BoxClear(TT_CTX, MAX_PANEL_ROWS);  return; }

   string L[MAX_PANEL_ROWS], E[MAX_PANEL_ROWS];
   color  C[MAX_PANEL_ROWS], EC[MAX_PANEL_ROWS];
   int n = 0;
   color base = TS_PANEL.clr;

   int poi_active = 0;
   for(int i = 0; i < g_poi_n; i++) if(g_poi[i].state == POI_ACTIVE) poi_active++;

   string ctx = CtxName(g_ctx);
   if(g_ctx == CTX_TRANSITION)
      ctx += " (pending " + (g_ctx_pending == DIR_BULL ? "UP" : "DOWN") + ")";

   bool tracking = false;
   string m5row = OM_M5StatusRow(tracking);

   if(InpPanelMode == PANEL_COMPACT)
     {
      // No build yet / a rebuild waiting for data: M5 等待数据 and 等待数据 for
      // ADR - never the state of an older build
      OM_PanelAdd(L, C, n, m5row, base);
      if(g_ready && InpShowATR) OM_PanelAdd(L, C, n, RangesATRText(), base);
      if(InpShowADR)
        {
         double p = RangesADRUsedPct();
         OM_PanelAdd(L, C, n, StgADRRow(g_ready && p >= 0.0, DoubleToString(p, 0),
                                        RangesPips(MathMax(g_adr - g_today_range, 0.0)), p >= InpADRExhaustPct),
                     (g_ready ? RangesADRColor(base) : base));
        }
      if(g_ready && g_lh_state == LH_WAITING) OM_PanelAdd(L, C, n, HMI_U(ZH_LIQ_WAIT), base);
     }
   else if(!g_ready)
     {
      OM_PanelAdd(L, C, n, "HMI v" + HMI_VERSION + "  MARK ONLY - NO ENTRY DECISION", base);
      OM_PanelAdd(L, C, n, m5row, base);
     }
   else   // PANEL_FULL
     {
      OM_PanelAdd(L, C, n, "HMI v" + HMI_VERSION + "  MARK ONLY - NO ENTRY DECISION", base);
      OM_PanelAdd(L, C, n, m5row, base);
      // the BOS count (g_ctx_strength) and CLEAN / MESSY are structure
      // diagnostics, not the trend strength / quality (requirement §1.4)
      OM_PanelAdd(L, C, n, "H4 CONTEXT: " + ctx +
                  "   BOS " + HMI_U(ZH_COUNT) + " " + IntegerToString(g_ctx_strength) +
                  "   " + HMI_U(ZH_STRUCT) + (g_ctx_messy ? " MESSY" : " CLEAN"), CtxPanelColor(base));
      string si = StgStrItemsText();
      if(si != "") OM_PanelAdd(L, C, n, si, base);
      string qi = StgQltItemsText();
      if(qi != "") OM_PanelAdd(L, C, n, qi, base);
      OM_PanelAdd(L, C, n, "H4 POI: " + IntegerToString(poi_active) + " ACTIVE / " +
                  IntegerToString(g_diag_poi_rejected_gap) + " REJECTED-BY-GAP" +
                  "   |   M5 BLOCK GAP-REJECTED: " + IntegerToString(g_diag_blk_rejected_gap), base);
      OM_PanelAdd(L, C, n, "SESSION: " + (g_sess.active ? "ACTIVE since " +
                  TimeToString(g_sess.start_time, TIME_DATE|TIME_MINUTES) : "none"), base);
      if(g_lh_state == LH_WAITING)
         OM_PanelAdd(L, C, n, "LIQ HISTORY: WAITING - " + IntegerToString(g_lh_pend_n) +
                     " level(s) from " + TimeToString(g_lh_need, TIME_DATE|TIME_MINUTES) +
                     " (attempt " + IntegerToString(g_lh_attempts) +
                     (g_lh_attempts >= HMI_LH_FAST_TRIES ? ", slow retry" : "") + ")   |   liquidity lines provisional", base);
      // a cycle with no model left to check is history (StgM5Row): LAST CYCLE
      if(!SafeIdx(g_active_cyc, g_cyc_n)) OM_PanelAdd(L, C, n, OM_PanelCycleLine(), base);
      else OM_PanelAdd(L, C, n, (tracking ? "CYCLE " : "LAST CYCLE ") + OM_PanelCycleLine(), base);
      if(InpShowATR) OM_PanelAdd(L, C, n, RangesATRText(), base);
      if(InpShowADR) OM_PanelAdd(L, C, n, RangesADRText(), RangesADRColor(base));
     }

   for(int i = 0; i < n; i++) { E[i] = "";  EC[i] = base; }
   OM_DrawBox(TT_CTX, InpPanelCorner, InpPanelX, InpPanelY, TS_PANEL.size, E, EC, L, C, n, MAX_PANEL_ROWS);
  }

//====================== full sync ===================================

//--- BRI-09 display helpers ------------------------------------------
// v2.59: the group switch (InpShowPD / PW / PM) AND the line's own switch
bool PLShown(const int i)
  {
   switch(i)
     {
      case 0: return(InpShowPD && InpShowPDH);
      case 1: return(InpShowPD && InpShowPDL);
      case 2: return(InpShowPW && InpShowPWH);
      case 3: return(InpShowPW && InpShowPWL);
      case 4: return(InpShowPM && InpShowPMH);
     }
   return(InpShowPM && InpShowPML);
  }

// "?" = resolved before M5 coverage began (v2.45 UNKNOWN): taken, but
// whether as a sweep or a break the data on hand cannot say.
string PLLabel(const int i) { return(PLName(i) + (g_pl[i].lq_state == LQ_UNKNOWN ? "?" : "")); }

StyleZone PLZone(const int i) { return(ZS_PL[MathMax(0, MathMin(5, i))]); }
StyleText PLText(const int i) { return(TS_PL[MathMax(0, MathMin(5, i))]); }

//--- v2.59 display only: EARLIER PD / PW / PM levels -----------------
// InpPDDays / InpPWWeeks / InpPMMonths = how many levels of each kind are
// drawn, the current one included (1 = only the current, as in v2.58r4).
// An earlier level is drawn from the bar that printed it (InpPLFromExtreme)
// until the first BROKEN after it took effect - the same pierce-then-no-
// reclaim judgement as the current levels (LiqJudgeBar); a SWEEP does not
// end it. Labels: "PDL -1" = one day before the current PDL, "-2" two ...
// Nothing here is read by any engine, logged, or alerted.
string g_ph_names[];  int g_ph_n = 0;      // objects drawn by the last sync

// Close time of the bar that BROKE `px` at or after `from`; `redge` if none.
// Before the M5 window the H4 closes stand in (close beyond by the H4 margin).
datetime PLHistEnd(const int side, const double px, const datetime from, const datetime redge)
  {
   datetime m5first = (g_m5_n > 0 ? g_m5[0].time : redge);
   for(int h = 0; h < g_h4_cursor && h < g_h4_n && from < m5first; h++)
     {
      if(g_h4[h].time < from) continue;
      if(g_h4[h].time >= m5first) break;
      bool br = (side > 0) ? BreakUp(g_h4[h].close, px, MarginH4Pts(h))
                           : BreakDown(g_h4[h].close, px, MarginH4Pts(h));
      if(br) return(CloseTimeOf(g_h4[h].time, PERIOD_H4));
     }
   int st = LQ_INTACT, pi = -1;
   for(int k = 0; k < g_m5_n; k++)
     {
      if(g_m5[k].time < from) continue;
      int r = LiqJudgeBar(side, px, g_m5[k], LiqMarginAt(k), k, st, pi);
      if(r == LQ_BROKEN) return(CloseTimeOf(g_m5[k].time, PERIOD_M5));
      if(r == LQ_SWEPT) { st = LQ_INTACT; pi = -1; }
     }
   return(redge);
  }

void PLHistAdd(const string nm)
  {
   ArrayResize(g_ph_names, g_ph_n + 1);
   g_ph_names[g_ph_n] = nm;
   g_ph_n++;
  }

// One earlier level pair: `applied` = start of the day / week / month it was
// the PD / PW / PM level for, [pfrom, pto) = the period that printed it.
// `back` = how many periods before the current level: the label reads "PDL -1", "PDL -2" ...
void PLHistPair(const int i0, const datetime applied, const datetime pfrom, const datetime pto,
                const int back, const datetime redge)
  {
   double hi = 0.0, lo = 0.0;
   if(!H4PeriodHiLo(pfrom, pto, hi, lo)) return;
   string tag = "-" + IntegerToString(back);
   for(int s2 = 0; s2 < 2; s2++)
     {
      int i = i0 + s2;
      if(!PLShown(i)) continue;
      int    side = (s2 == 0 ? +1 : -1);
      double px   = (s2 == 0 ? hi : lo);
      datetime t1 = (InpPLFromExtreme ? PLExtremeTime(pfrom, pto, side, px, applied) : applied);
      datetime t2 = PLHistEnd(side, px, applied, redge);
      string ln = OM_Name(TT_PLH, (long)applied, i * 2);
      string lb = OM_Name(TT_PLH, (long)applied, i * 2 + 1);
      OM_Level(ln, t1, t2, px, PLZone(i));
      OM_Text(lb, t2, px, PLName(i) + " " + tag, PLText(i),
              side > 0 ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER);
      PLHistAdd(ln);
      PLHistAdd(lb);
     }
  }

void OM_SyncPLHistory(const datetime redge)
  {
   string old[];
   int old_n = g_ph_n;
   ArrayResize(old, old_n);
   for(int k = 0; k < old_n; k++) old[k] = g_ph_names[k];
   g_ph_n = 0;
   ArrayResize(g_ph_names, 0);

   //--- days: the current PD level is for g_pl_key[0] and printed by the
   //--- previous trading day; each earlier one steps back a trading day
   if(g_pl_key[0] > 0)
     {
      datetime a = g_pl_key[0];
      datetime p = PrevTradingDay(a);
      for(int k = 1; k < MathMin(InpPDDays, 20) && p > 0; k++)
        {
         a = p;
         p = PrevTradingDay(a);
         if(p <= 0) break;
         PLHistPair(0, a, p, p + 86400, k, redge);
        }
     }
   //--- weeks
   if(g_pl_key[1] > 0)
     {
      datetime a = g_pl_key[1];
      for(int k = 1; k < MathMin(InpPWWeeks, 12); k++)
        {
         a -= 7 * 86400;
         PLHistPair(2, a, a - 7 * 86400, a, k, redge);
        }
     }
   //--- months
   if(g_pl_key[2] > 0)
     {
      datetime a = g_pl_key[2];
      for(int k = 1; k < MathMin(InpPMMonths, 6); k++)
        {
         a = PrevMonthStartOf(a);
         PLHistPair(4, a, PrevMonthStartOf(a), a, k, redge);
        }
     }

   //--- drop what the last sync drew and this one did not
   for(int k = 0; k < old_n; k++)
     {
      bool keep = false;
      for(int j = 0; j < g_ph_n && !keep; j++) if(g_ph_names[j] == old[k]) keep = true;
      if(!keep) OM_DeleteName(old[k]);
     }
  }

bool LiqEventShown(const string name)
  {
   for(int i = 0; i < PL_COUNT; i++)          // v2.59: per-line switches
      if(name == PLName(i)) return(PLShown(i));
   return(InpShowLiquidity);                 // BSL / SSL
  }

// v2.46: labels on one bar and one side are one stack. Identical events -
// same bar, side, price and kind (PDH and PWH are often the same high) -
// share ONE label ("PDH\x00B7PWH SWEEP"); different ones on that bar and
// side are offset instead of printed over each other. The log keeps every
// event separately: this is drawing only.
bool LiqSameGroup(const int a, const int b)
  {
   return(g_liqev[a].bar_time == g_liqev[b].bar_time && g_liqev[a].side == g_liqev[b].side &&
          g_liqev[a].kind == g_liqev[b].kind && Pts(g_liqev[a].price, g_liqev[b].price) == 0);
  }

bool LiqIsLeader(const int e)                 // first shown member of its group
  {
   for(int j = 0; j < e; j++)
      if(LiqEventShown(g_liqev[j].name) && LiqSameGroup(j, e)) return(false);
   return(true);
  }

void OM_SyncAll()
  {
   datetime redge = OM_RightEdge();

   OM_SyncKillZones();
   RangesUpdate();                       // panel metrics only (ATR / ADR)

   OM_DrawPanel();

   //--- trading range: exactly one version on screen ----------------
   if(InpShowTradingRange && g_tr_n > 0)
     {
      int i = g_tr_n - 1;
      long vid = g_tr[i].version_id;
      if(g_tr_drawn_id >= 0 && g_tr_drawn_id != vid)
         OM_DeleteOwner(TT_TR, g_tr_drawn_id, 3);      // retire the superseded version
      OM_Rect(OM_Name(TT_TR, vid, 0), g_tr[i].valid_from, g_tr[i].a_hi,
              redge, g_tr[i].a_lo, ZS_TRANGE);
      if(InpTRangeShowLabel)
        {
         OM_Text(OM_Name(TT_TR, vid, 1), redge, g_tr[i].a_hi,
                 "H4 RANGE HIGH", TS_TRANGE, ANCHOR_LEFT_LOWER);
         OM_Text(OM_Name(TT_TR, vid, 2), redge, g_tr[i].a_lo,
                 "H4 RANGE LOW", TS_TRANGE, ANCHOR_LEFT_UPPER);
        }
      g_tr_drawn_id = vid;
     }
   else if(g_tr_drawn_id >= 0)
     {
      OM_DeleteOwner(TT_TR, g_tr_drawn_id, 3);
      g_tr_drawn_id = -1;
     }

   //--- liquidity: newest un-swept pools first, capped per side ------
   //--- a pool that gets swept must LOSE its line, not keep it -------
   int shown_bsl = 0, shown_ssl = 0;
   int liq_cap = MathMax(0, InpLiqMaxLines);
   for(int i = g_liq_n - 1; i >= 0; i--)
     {
      bool want = false;
      if(InpShowLiquidity && !g_liq[i].swept)
        {
         if(g_liq[i].type == DIR_BULL) { if(shown_bsl < liq_cap) { want = true; shown_bsl++; } }
         else                          { if(shown_ssl < liq_cap) { want = true; shown_ssl++; } }
        }
      if(want)
        {
         OM_Level(OM_Name(TT_LIQ, g_liq[i].id, 0), g_liq[i].origin_time, redge,
                  g_liq[i].price, g_liq[i].type == DIR_BULL ? ZS_BSL : ZS_SSL);
         g_liq[i].vis = 0;
        }
      else if(g_liq[i].vis >= 0)
        {
         OM_DeleteOwner(TT_LIQ, g_liq[i].id, 1);
         g_liq[i].vis = -2;
        }
     }

   //--- BRI-09: PD / PW / PM - one line per level, labels merged -----
   //--- where levels coincide ("PDH\x00B7PWH"); a resolved level's line
   //--- stops at the bar that resolved it ---------------------------
   for(int i = 0; i < PL_COUNT; i++)
     {
      long owner = (long)g_pl[i].from;
      bool show  = g_pl[i].valid && PLShown(i);
      if(g_pl_drawn[i] != 0 && (!show || g_pl_drawn[i] != owner))
        {
         OM_DeleteName(OM_Name(TT_PL, g_pl_drawn[i], i * 2));
         OM_DeleteName(OM_Name(TT_PL, g_pl_drawn[i], i * 2 + 1));
         g_pl_drawn[i] = 0;
        }
      if(!show) continue;
      datetime t2 = (g_pl[i].event_time > 0 ? g_pl[i].event_time : redge);
      // v2.59: start at the bar that printed the level (InpPLFromExtreme); the
      // owner (object name) stays the period start, so the bookkeeping is unchanged
      datetime t1 = (InpPLFromExtreme && g_pl[i].draw_from > 0 ? g_pl[i].draw_from : g_pl[i].from);
      OM_Level(OM_Name(TT_PL, owner, i * 2), t1, t2, g_pl[i].price, PLZone(i));
      g_pl_drawn[i] = owner;

      bool first = true;                       // an earlier shown level at this price owns the label
      for(int j = 0; j < i; j++)
         if(g_pl[j].valid && PLShown(j) && Pts(g_pl[j].price, g_pl[i].price) == 0) { first = false; break; }
      string lnm = OM_Name(TT_PL, owner, i * 2 + 1);
      if(!first) { OM_DeleteName(lnm); continue; }
      string txt = PLLabel(i);
      for(int j = i + 1; j < PL_COUNT; j++)
         if(g_pl[j].valid && PLShown(j) && Pts(g_pl[j].price, g_pl[i].price) == 0)
            txt += "\x00B7" + PLLabel(j);
      OM_Text(lnm, t2, g_pl[i].price, txt, PLText(i),
              g_pl[i].side > 0 ? ANCHOR_LEFT_LOWER : ANCHOR_LEFT_UPPER);
     }

   OM_SyncPLHistory(redge);               // v2.59: earlier PD / PW / PM levels

   //--- BRI-09: SWEEP / BROKEN labels, last InpLiqSweepDays days ------
   long first_uid = (g_liqev_n > 0 ? g_liqev[0].uid : g_liqev_uid + 1);
   for(long u = g_lqe_del_from; u < first_uid; u++)    // records rotated out of the ring
      OM_DeleteName(OM_Name(TT_LQE, u, 0));
   g_lqe_del_from = first_uid;
   datetime newest   = (g_m5_n > 0 ? g_m5[g_m5_n - 1].time : 0);
   datetime keep_from = newest - (datetime)((long)MathMax(0, InpLiqSweepDays) * 86400);
   for(int e = 0; e < g_liqev_n; e++)
     {
      bool want = InpShowLiqEvents && M5LayerOn() && LiqEventShown(g_liqev[e].name) &&
                  g_liqev[e].bar_time >= keep_from && LiqIsLeader(e);
      string nm = OM_Name(TT_LQE, g_liqev[e].uid, 0);
      if(want && g_liqev[e].vis < 0)
        {
         bool sw = (g_liqev[e].kind == LQ_SWEPT);
         StyleText lts = TS_LQ_BROKEN;
         if(sw) lts = TS_LQ_SWEEP;
         string txt = g_liqev[e].name;
         for(int f = e + 1; f < g_liqev_n; f++)
            if(LiqEventShown(g_liqev[f].name) && LiqSameGroup(e, f)) txt += "\x00B7" + g_liqev[f].name;
         int stack = 0;                             // earlier groups on this bar and side
         for(int j = 0; j < e; j++)
            if(LiqEventShown(g_liqev[j].name) && g_liqev[j].bar_time == g_liqev[e].bar_time &&
               g_liqev[j].side == g_liqev[e].side && LiqIsLeader(j)) stack++;
         double off = stack * InpLabelStackOffsetPips * PipSize();
         double py  = (g_liqev[e].side > 0 ? g_liqev[e].price + off : g_liqev[e].price - off);
         OM_Text(nm, g_liqev[e].bar_time, py,
                 txt + (sw ? " SWEEP" : " BROKEN"), lts,
                 g_liqev[e].side > 0 ? ANCHOR_LOWER : ANCHOR_UPPER, M5LayerMask());
         g_liqev[e].vis = 0;
        }
      else if(!want && g_liqev[e].vis >= 0)
        {
         OM_DeleteName(nm);
         g_liqev[e].vis = -2;
        }
     }

   //--- H4 POI ------------------------------------------------------
   if(InpShowH4POI)
      for(int i = 0; i < g_poi_n; i++)
        {
         if(g_poi[i].out_of_window)          // left the display window: drop graphics once
           {
            if(g_poi[i].vis >= 0) { OM_DeleteOwner(TT_POI, g_poi[i].id, 2); g_poi[i].vis = -2; }
            continue;
           }
         int vis = POIVis(g_poi[i]);
         bool dead = (vis == 2);

         // POI-04 keeps an invalidated POI on the chart in a dead style, because
         // the record outlives the level. When the user does not want that
         // history drawn, the graphics must be DELETED rather than skipped -
         // skipping would strand the last rectangle on screen for good, which is
         // exactly how A-15 and A-18 left superseded objects behind. The record
         // itself is untouched: state, dedup and the log do not change (AX-6).
         if(dead && !InpShowDeadH4POI)
           {
            if(g_poi[i].vis >= 0) { OM_DeleteOwner(TT_POI, g_poi[i].id, 2); g_poi[i].vis = -2; }
            continue;
           }

         if(dead && g_poi[i].vis == vis) continue;
         StyleZone zst = POIStyleOf(g_poi[i]);
         datetime t2 = dead ? (g_poi[i].invalid_time > 0 ? g_poi[i].invalid_time : redge) : redge;
         OM_Rect(OM_Name(TT_POI, g_poi[i].id, 0), g_poi[i].origin_time, g_poi[i].hi,
                 t2, g_poi[i].lo, zst);
         OM_Text(OM_Name(TT_POI, g_poi[i].id, 1), g_poi[i].origin_time, g_poi[i].hi,
                 "H4 POI", TS_POI, ANCHOR_LEFT_LOWER);
         g_poi[i].vis = vis;
        }

   //--- M5 blocks ---------------------------------------------------
   datetime blk_from = M5DaysKeepFrom(InpM5BlockDays);
   if(InpShowM5Blocks && M5LayerOn())
      for(int i = 0; i < g_blk_n; i++)
        {
         if(!InpShowCounterDirBlocks && g_blk[i].counter_dir) continue;
         int vis = BlkVis(g_blk[i]);
         bool dead = (vis == 4);
         // v2.59 display only: a hidden block is DELETED, not skipped - skipping
         // would strand its last rectangle on the chart (cf. A-15 / A-18 and
         // InpShowDeadH4POI). The record itself is untouched.
         if((dead && !InpShowDeadM5Blocks) || (blk_from > 0 && g_blk[i].origin_time < blk_from))
           {
            if(g_blk[i].vis != -2) { OM_DeleteName(OM_Name(TT_BLK, g_blk[i].id, 0)); g_blk[i].vis = -2; }
            continue;
           }
         if(dead && g_blk[i].vis == vis) continue;
         StyleZone bst = BlockStyleOf(g_blk[i]);
         datetime t2 = dead ? (g_blk[i].invalid_time > 0 ? g_blk[i].invalid_time : redge) : redge;
         OM_Rect(OM_Name(TT_BLK, g_blk[i].id, 0), g_blk[i].origin_time, g_blk[i].hi,
                 t2, g_blk[i].lo, bst, M5LayerMask());
         g_blk[i].vis = vis;
        }

   //--- cycles: ARMED label, models, levels -------------------------
   int m5mask = M5LayerMask();
   for(int ci = 0; ci < g_cyc_n && M5LayerOn(); ci++)
     {
      IdentificationCycle cy = g_cyc[ci];
      double off = InpLabelStackOffsetPips * PipSize();

      if(InpShowArmedLabel && (cy.drawn_mask & (1 << 6)) == 0)
        {
         string txt = (cy.anchor_type == BT_M5_OB ? "M5 OB ARMED" : "M5 BREAKER ARMED");
         double p   = (cy.dir == DIR_BULL ? cy.anchor_lo - off : cy.anchor_hi + off);
         OM_Text(OM_Name(TT_ARM, cy.cycle_id, 0), cy.armed_time, p, txt, TS_ARMED,
                 cy.dir == DIR_BULL ? ANCHOR_UPPER : ANCHOR_LOWER, m5mask);
         cy.drawn_mask |= (1 << 6);
        }

      for(int m = 0; m < MDL_COUNT; m++)
        {
         if(cy.result[m] != MR_CONFIRMED) continue;
         if((cy.drawn_mask & (1 << m)) != 0) continue;
         if(m == MDL_CISD && !InpShowCISD) continue;
         if(m == MDL_MSS  && !InpShowMSS)  continue;
         if(m == MDL_BPR  && !InpShowBPR)  continue;
         if(m >= MDL_PA_ENGULF && !InpShowPA) continue;

         int k = 0;                                   // vertical stacking (Rule 45)
         for(int q = 0; q < m; q++)
            if(cy.result[q] == MR_CONFIRMED && cy.cfm_time[q] == cy.cfm_time[m]) k++;

         double p = (cy.dir == DIR_BULL ? cy.cfm_price[m] - (k + 1) * off
                                        : cy.cfm_price[m] + (k + 1) * off);
         OM_Text(OM_Name(TT_MDL, cy.cycle_id, m), cy.cfm_time[m], p,
                 DirGlyph(cy.dir) + " " + ModelName(m),
                 ModelStyleOf(m, cy.dir),
                 cy.dir == DIR_BULL ? ANCHOR_UPPER : ANCHOR_LOWER, m5mask);
         cy.drawn_mask |= (1 << m);
        }

      if(InpShowLevelLines && InpShowCISD && cy.result[MDL_CISD] == MR_CONFIRMED &&
         (cy.drawn_mask & (1 << 7)) == 0)
        {
         datetime t2 = cy.cfm_time[MDL_CISD] + (datetime)((long)InpLevelLineExtendBars * PeriodSeconds(PERIOD_M5));
         OM_Level(OM_Name(TT_LVL, cy.cycle_id, 0), cy.cisd_ref_time, t2, cy.cisd_level,
                  ZS_CISD_LINE, m5mask);
         OM_Text(OM_Name(TT_LVL, cy.cycle_id, 1), t2, cy.cisd_level, "CISD Level",
                 TS_LEVEL, ANCHOR_LEFT, m5mask);
         cy.drawn_mask |= (1 << 7);
        }
      if(InpShowLevelLines && InpShowMSS && cy.result[MDL_MSS] == MR_CONFIRMED &&
         (cy.drawn_mask & (1 << 8)) == 0)
        {
         datetime t2 = cy.cfm_time[MDL_MSS] + (datetime)((long)InpLevelLineExtendBars * PeriodSeconds(PERIOD_M5));
         OM_Level(OM_Name(TT_LVL, cy.cycle_id, 2), cy.mss_ref_time, t2, cy.mss_level,
                  ZS_MSS_LINE, m5mask);
         OM_Text(OM_Name(TT_LVL, cy.cycle_id, 3), t2, cy.mss_level, "MSS Break Level",
                 TS_LEVEL, ANCHOR_LEFT, m5mask);
         cy.drawn_mask |= (1 << 8);
        }
      g_cyc[ci] = cy;
     }

   //--- BPR zones ---------------------------------------------------
   // v2.59: a live zone ends at the current (forming) M5 bar unless InpBPRExtendToEdge
   datetime bpr_end = InpBPRExtendToEdge ? redge
                    : (g_m5_n > 0 ? g_m5[g_m5_n - 1].time + (datetime)PeriodSeconds(PERIOD_M5) : redge);
   if(InpShowBPR && M5LayerOn())
      for(int i = 0; i < g_bpr_n; i++)
        {
         int vis = (g_bpr[i].state == ZS_INVALID ? 2 : (g_bpr[i].state == ZS_TOUCHED ? 1 : 0));
         // v2.59 display only: broken (InpShowDeadBPR) or spent at the second touch
         // (InpBPRHideOnRetouch) - delete the rectangle; the record is untouched
         if((vis == 2 && !InpShowDeadBPR) || (InpBPRHideOnRetouch && g_bpr[i].retouch_time > 0))
           {
            if(g_bpr[i].vis != -2) { OM_DeleteName(OM_Name(TT_BPR, g_bpr[i].id, 0)); g_bpr[i].vis = -2; }
            continue;
           }
         if(vis == 2 && g_bpr[i].vis == vis) continue;
         StyleZone pst = BPRStyleOf(g_bpr[i]);
         datetime t2 = (vis == 2 && g_bpr[i].invalid_time > 0 ? g_bpr[i].invalid_time : bpr_end);
         OM_Rect(OM_Name(TT_BPR, g_bpr[i].id, 0), g_bpr[i].formation_time, g_bpr[i].hi,
                 t2, g_bpr[i].lo, pst, m5mask);
         g_bpr[i].vis = vis;
        }
  }

//--- bar-0 preview: drawing only, never state (Spec 8.2 / 18.4) -----
void OM_Preview()
  {
   string nm = OM_Name(TT_PRV, 0, 0);
   ObjectDelete(0, nm);
   OM_Unregister(nm);          // A-26: without this the redraw below re-registers
                               // the SAME name every time it runs - up to 20x a
                               // second - and OM_Trim then deletes real marks from
                               // the head of the registry to make room for them.
   if(!g_sess.active || !M5LayerOn()) return;
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(bid <= 0.0) return;
   for(int i = 0; i < g_blk_n; i++)
     {
      if(g_blk[i].state != BLOCK_ACTIVE || g_blk[i].dir != g_sess.dir) continue;
      if(bid > g_blk[i].hi || bid < g_blk[i].lo) continue;
      double off = InpLabelStackOffsetPips * PipSize();
      datetime t0 = iTime(_Symbol, PERIOD_M5, 0);
      OM_Text(nm, t0, (g_blk[i].dir == DIR_BULL ? g_blk[i].lo - off : g_blk[i].hi + off),
              "PENDING TOUCH", TS_PREVIEW,
              g_blk[i].dir == DIR_BULL ? ANCHOR_UPPER : ANCHOR_LOWER, M5LayerMask());
      return;
     }
  }

#endif // HMI_OM_MQH
