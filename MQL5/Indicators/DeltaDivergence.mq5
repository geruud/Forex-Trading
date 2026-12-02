//+------------------------------------------------------------------+
//| DeltaDivergence.mq5                                               |
//| Standalone indicator. No project includes: only the MT5 standard  |
//| library <Canvas\Canvas.mqh>.                                      |
//|                                                                   |
//| Marks the order-flow "delta divergence" on a normal candle chart  |
//| the way it is drawn by hand (Trader Dale, "Order Flow: Delta      |
//| Divergence Explained"):                                           |
//|                                                                   |
//|   BEARISH  a closed candle makes a NEW HIGH above the previous N  |
//|            candles, but its delta (buy - sell volume) is NEGATIVE |
//|   BULLISH  a closed candle makes a NEW LOW below the previous N   |
//|            candles, but its delta is POSITIVE                     |
//|                                                                   |
//| Markup per divergence: an arrow along the push into the new       |
//| extreme, a box around the candle, an ellipse around the candle    |
//| and its delta, the delta circled, a BEAR/BULL DELTA DIV label,    |
//| and, once a later candle closes beyond the divergence candle's    |
//| opposite extreme (CONFIRMED), a follow-through arrow to that      |
//| close. Unconfirmed marks are drawn faded.                         |
//|                                                                   |
//| Delta is built from the terminal's tick history:                  |
//|   - exchange symbols with BUY/SELL tick flags: real aggressor     |
//|     volume;                                                       |
//|   - forex/CFD (no flags): tick rule on the bid (an up-tick counts |
//|     as a buy, a down-tick as a sell, 1 per tick). This is tick-   |
//|     count delta, i.e. relative activity, not traded lots.         |
//| Candles without ticks in the terminal get no delta and no mark.   |
//+------------------------------------------------------------------+
#property copyright   "Delta Divergence"
#property version     "1.00"
#property description "Delta divergence: new high + negative delta (bearish) / new low + positive delta (bullish), marked like a hand-drawn chart."
#property indicator_chart_window
#property indicator_buffers 3
#property indicator_plots   1
#property indicator_label1  "Delta"
#property indicator_type1   DRAW_NONE

#include <Canvas\Canvas.mqh>

enum ENUM_DD_SOURCE
{
   DD_SRC_AUTO     = 0,   // Auto (BUY/SELL flags if present, else bid tick rule)
   DD_SRC_FLAGS    = 1,   // Exchange BUY/SELL tick flags only
   DD_SRC_TICKRULE = 2    // Bid/last tick rule only
};

input group "Detection"
input int            InpLookback      = 3;     // New high/low vs previous N candles
input double         InpMinDeltaPct   = 5.0;   // Min |delta| as % of candle volume (0 = any)
input int            InpConfirmBars   = 3;     // Confirm: close beyond opposite extreme within N candles (0 = off)
input bool           InpOnlyConfirmed = false; // Draw confirmed divergences only
input int            InpHistoryBars   = 300;   // Candles to compute delta for
input group "Delta source"
input ENUM_DD_SOURCE InpSource        = DD_SRC_AUTO; // Delta source
input group "Drawing"
input int            InpMaxMarks      = 10;    // Max divergences drawn (newest visible first)
input bool           InpShowArrows    = true;  // Push / follow-through arrows
input bool           InpShowAllDeltas = false; // Delta under every visible candle
input color          InpInkColor      = clrNONE;          // Pen colour (None = chart foreground)
input color          InpBearColor     = C'239,68,68';     // Bearish colour
input color          InpBullColor     = C'34,197,94';     // Bullish colour
input int            InpPenWidth      = 2;     // Pen width, px
input string         InpFont          = "Arial"; // Font
input int            InpFontSize      = 9;     // Font size, pt
input group "Alerts"
input bool           InpAlert         = false; // Alert when a candle closes as a divergence
input bool           InpAlertPush     = false; // Also send a push notification

//--- buffers (as series: index = bar shift)
double   g_delta[];     // plot (Data Window): buy - sell
double   g_vol[];       // buy + sell
double   g_state[];     // 0 not computed, 1 ok, 2 no data

//--- state
CCanvas  g_cv;
string   g_cvName;
bool     g_cvOk      = false;
int      g_total     = 0;
bool     g_pending   = false;
datetime g_alertTime = 0;
double   g_k         = 1.0;   // DPI scale
int      g_W = 0, g_H = 0;    // canvas size
double   g_alphaMul  = 1.0;   // faded drawing for unconfirmed marks

//+------------------------------------------------------------------+
//| Pure rule (unit-testable): -1 bearish, +1 bullish, 0 none          |
//| hi/lo/delta/vol of the candidate candle; priorHigh/priorLow =      |
//| extremes of the previous N candles.                                |
//+------------------------------------------------------------------+
int DDClassify(const double hi, const double lo, const double delta, const double vol,
               const double priorHigh, const double priorLow, const double minPct)
{
   if(delta == 0.0 || vol <= 0.0)
      return 0;
   if(minPct > 0.0 && MathAbs(delta) < minPct / 100.0 * vol)
      return 0;
   bool newHigh = (hi > priorHigh), newLow = (lo < priorLow);
   if(newHigh && !newLow)
      return (delta < 0.0) ? -1 : 0;
   if(newLow && !newHigh)
      return (delta > 0.0) ? 1 : 0;
   if(newHigh && newLow)                    // outside candle: the delta side decides which extreme failed
      return (delta < 0.0) ? -1 : 1;
   return 0;
}

//+------------------------------------------------------------------+
int OnInit()
{
   SetIndexBuffer(0, g_delta, INDICATOR_DATA);
   SetIndexBuffer(1, g_vol, INDICATOR_CALCULATIONS);
   SetIndexBuffer(2, g_state, INDICATOR_CALCULATIONS);
   ArraySetAsSeries(g_delta, true);
   ArraySetAsSeries(g_vol, true);
   ArraySetAsSeries(g_state, true);
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   IndicatorSetString(INDICATOR_SHORTNAME, "DeltaDivergence");
   IndicatorSetInteger(INDICATOR_DIGITS, 0);

   g_k = MathMax(1.0, TerminalInfoInteger(TERMINAL_SCREEN_DPI) / 96.0);
   g_cvName = "DDIV_canvas_" + IntegerToString(ChartID()) + "_" + IntegerToString(GetTickCount());
   int w = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int h = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);
   g_cvOk = g_cv.CreateBitmapLabel(0, 0, g_cvName, 0, 0, MathMax(1, w), MathMax(1, h), COLOR_FORMAT_ARGB_NORMALIZE);
   if(!g_cvOk)
     {
      Print("DeltaDivergence: canvas creation failed, error ", GetLastError());
      return INIT_FAILED;
     }
   ObjectSetInteger(0, g_cvName, OBJPROP_BACK, false);
   ObjectSetInteger(0, g_cvName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, g_cvName, OBJPROP_HIDDEN, true);
   g_cv.FontSet(InpFont, -MathMax(6, InpFontSize) * 10, FW_BOLD);
   EventSetTimer(1);
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(g_cvOk)
      g_cv.Destroy();
   ChartRedraw();
}

//+------------------------------------------------------------------+
//| Delta of [t0, t1) from ticks. 1 ok, 2 no data, 0 not ready yet.   |
//+------------------------------------------------------------------+
int ComputeDelta(const datetime t0, const datetime t1, double &delta, double &vol)
{
   delta = 0.0;
   vol = 0.0;
   MqlTick tk[];
   ResetLastError();
   int n = CopyTicksRange(_Symbol, tk, COPY_TICKS_ALL, (ulong)t0 * 1000, (ulong)t1 * 1000 - 1);
   int err = GetLastError();
   if(n < 0)
      return 0;
   if(n == 0)
      return (err != 0) ? 0 : 2;
   bool flags = false;
   if(InpSource != DD_SRC_TICKRULE)
      for(int i = 0; i < n && !flags; i++)
         if((tk[i].flags & (TICK_FLAG_BUY | TICK_FLAG_SELL)) != 0)
            flags = true;
   if(InpSource == DD_SRC_FLAGS && !flags)
      return 2;
   double buy = 0.0, sell = 0.0;
   if(flags)
     {
      for(int i = 0; i < n; i++)
        {
         uint f = tk[i].flags;
         bool b = (f & TICK_FLAG_BUY) != 0, s = (f & TICK_FLAG_SELL) != 0;
         if(b == s)
            continue;
         double v = (tk[i].volume_real > 0.0) ? tk[i].volume_real : ((tk[i].volume > 0) ? (double)tk[i].volume : 1.0);
         if(b)
            buy += v;
         else
            sell += v;
        }
     }
   else
     {
      //--- tick rule: last price if the symbol has trades, else bid
      double prev = 0.0;
      int dir = 0;
      for(int i = 0; i < n; i++)
        {
         uint f = tk[i].flags;
         double p = 0.0;
         double v = 1.0;
         if((f & TICK_FLAG_LAST) != 0 && tk[i].last > 0.0)
           {
            p = tk[i].last;
            if(tk[i].volume_real > 0.0)
               v = tk[i].volume_real;
            else if(tk[i].volume > 0)
               v = (double)tk[i].volume;
           }
         else if((f & TICK_FLAG_BID) != 0 && tk[i].bid > 0.0)
            p = tk[i].bid;
         else
            continue;
         if(prev > 0.0)
           {
            if(p > prev)
               dir = 1;
            else if(p < prev)
               dir = -1;
            if(dir > 0)
               buy += v;
            else if(dir < 0)
               sell += v;
           }
         prev = p;
        }
     }
   vol = buy + sell;
   if(vol <= 0.0)
      return 2;
   delta = buy - sell;
   return 1;
}

//+------------------------------------------------------------------+
//| Divergence at closed shift s (>= 1). cs = confirming shift or -1. |
//+------------------------------------------------------------------+
int Detect(const int s, int &cs)
{
   cs = -1;
   int lb = MathMax(1, InpLookback);
   if(s < 1 || s + lb > g_total - 1 || s >= ArraySize(g_state) || g_state[s] != 1.0)
      return 0;
   double ph = -DBL_MAX, pl = DBL_MAX;
   for(int k = s + 1; k <= s + lb; k++)
     {
      ph = MathMax(ph, iHigh(_Symbol, _Period, k));
      pl = MathMin(pl, iLow(_Symbol, _Period, k));
     }
   double hi = iHigh(_Symbol, _Period, s), lo = iLow(_Symbol, _Period, s);
   int dir = DDClassify(hi, lo, g_delta[s], g_vol[s], ph, pl, InpMinDeltaPct);
   if(dir == 0)
      return 0;
   int last = MathMax(1, s - MathMax(0, InpConfirmBars));
   for(int j = s - 1; j >= last; j--)
     {
      double c = iClose(_Symbol, _Period, j);
      if((dir < 0 && c < lo) || (dir > 0 && c > hi))
        {
         cs = j;
         break;
        }
     }
   return dir;
}

//+------------------------------------------------------------------+
int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[], const double &high[],
                const double &low[], const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
{
   ArraySetAsSeries(time, true);
   g_total = rates_total;
   if(rates_total < MathMax(3, InpLookback + 2))
      return 0;
   if(prev_calculated <= 0 || rates_total - prev_calculated > 1)
     {
      ArrayInitialize(g_delta, EMPTY_VALUE);
      ArrayInitialize(g_vol, 0.0);
      ArrayInitialize(g_state, 0.0);
      g_alertTime = time[1];            // never alert from history
     }
   else if(rates_total > prev_calculated)
     {
      g_delta[0] = EMPTY_VALUE;         // new forming candle
      g_vol[0] = 0.0;
      g_state[0] = 0.0;
     }
   //--- delta of closed candles, newest first, time-boxed per call
   int oldest = MathMin(rates_total - 1, MathMax(1, InpHistoryBars));
   uint t0 = GetTickCount();
   g_pending = false;
   for(int s = 1; s <= oldest; s++)
     {
      if(g_state[s] != 0.0)
         continue;
      if(GetTickCount() - t0 > 100)
        {
         g_pending = true;
         break;
        }
      double d, v;
      int st = ComputeDelta(time[s], time[s] + PeriodSeconds(), d, v);
      if(st == 0)
        {
         g_pending = true;
         continue;
        }
      g_state[s] = st;
      if(st == 1)
        {
         g_delta[s] = d;
         g_vol[s] = v;
        }
     }
   //--- alert on the just-closed candle
   if(InpAlert && prev_calculated > 0 && g_state[1] == 1.0 && time[1] != g_alertTime)
     {
      g_alertTime = time[1];
      int cs;
      int dir = Detect(1, cs);
      if(dir != 0)
        {
         string msg = _Symbol + " " + StringSubstr(EnumToString((ENUM_TIMEFRAMES)_Period), 7) + ": " +
                      ((dir < 0) ? "BEARISH delta divergence (new high, negative delta " : "BULLISH delta divergence (new low, positive delta ") +
                      SignedText(g_delta[1]) + ") at " + TimeToString(time[1], TIME_DATE | TIME_MINUTES);
         Alert(msg);
         if(InpAlertPush)
            SendNotification(msg);
        }
     }
   Redraw();
   return rates_total;
}

void OnTimer()
{
   if(g_pending)
      ChartSetSymbolPeriod(0, _Symbol, _Period);   // re-run OnCalculate to finish loading
}

void OnChartEvent(const int id, const long &lparam, const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_CHART_CHANGE)
      Redraw();
}

//+------------------------------------------------------------------+
//| drawing helpers (anti-aliased, alpha-composited into the canvas)  |
//+------------------------------------------------------------------+
string SignedText(const double v)
{
   double a = MathAbs(v);
   string s = (a >= 100000.0) ? DoubleToString(a / 1000.0, 0) + "K" : (a >= 10000.0) ? DoubleToString(a / 1000.0, 1) + "K" : DoubleToString(a, 0);
   return ((v > 0.0) ? "+" : (v < 0.0) ? "-" : "") + s;
}

void Blend(const int x, const int y, const uint argb, double a)
{
   if(x < 0 || y < 0 || x >= g_W || y >= g_H)
      return;
   a *= g_alphaMul;
   if(a <= 0.0)
      return;
   if(a > 1.0)
      a = 1.0;
   uint d = g_cv.PixelGet(x, y);
   double da = ((d >> 24) & 255) / 255.0;
   double oa = a + da * (1.0 - a);
   if(oa <= 0.0)
      return;
   double r = (((argb >> 16) & 255) * a + ((d >> 16) & 255) * da * (1.0 - a)) / oa;
   double g = (((argb >> 8) & 255) * a + ((d >> 8) & 255) * da * (1.0 - a)) / oa;
   double b = ((argb & 255) * a + (d & 255) * da * (1.0 - a)) / oa;
   g_cv.PixelSet(x, y, ((uint)MathRound(oa * 255.0) << 24) | ((uint)MathRound(r) << 16) | ((uint)MathRound(g) << 8) | (uint)MathRound(b));
}

//--- thick AA segment: walk the major axis, cover the stroke across it
void Line(const double x1, const double y1, const double x2, const double y2, const double w, const uint c)
{
   double vx = x2 - x1, vy = y2 - y1;
   double len2 = vx * vx + vy * vy;
   double hw = w / 2.0;
   int r = (int)MathCeil(hw + 1.5);
   bool xMajor = (MathAbs(vx) >= MathAbs(vy));
   double a0 = xMajor ? MathMin(x1, x2) : MathMin(y1, y2);
   double a1 = xMajor ? MathMax(x1, x2) : MathMax(y1, y2);
   int lim = xMajor ? g_W : g_H;
   int m0 = MathMax(0, (int)MathFloor(a0 - r)), m1 = MathMin(lim - 1, (int)MathCeil(a1 + r));
   for(int m = m0; m <= m1; m++)
     {
      double t = 0.0;
      if(xMajor)
         t = (MathAbs(vx) > 0.0) ? (m - x1) / vx : 0.0;
      else
         t = (MathAbs(vy) > 0.0) ? (m - y1) / vy : 0.0;
      t = MathMax(0.0, MathMin(1.0, t));
      double centre = xMajor ? y1 + t * vy : x1 + t * vx;
      for(int q = (int)MathFloor(centre) - r - 1; q <= (int)MathCeil(centre) + r + 1; q++)
        {
         int px = xMajor ? m : q, py = xMajor ? q : m;
         double u = 0.0;
         if(len2 > 0.0)
            u = MathMax(0.0, MathMin(1.0, ((px - x1) * vx + (py - y1) * vy) / len2));
         double dx = x1 + u * vx - px, dy = y1 + u * vy - py;
         double a = hw + 0.5 - MathSqrt(dx * dx + dy * dy);
         if(a > 0.0)
            Blend(px, py, c, a);
        }
     }
}

void Arrow(const double x1, const double y1, const double x2, const double y2, const double w, const double head, const uint c)
{
   Line(x1, y1, x2, y2, w, c);
   double vx = x2 - x1, vy = y2 - y1;
   double len = MathSqrt(vx * vx + vy * vy);
   if(len < 1.0)
      return;
   vx /= len;
   vy /= len;
   const double ca = 0.8660254, sa = 0.5;   // +-30 degrees
   Line(x2, y2, x2 + (-vx * ca + vy * sa) * head, y2 + (-vy * ca - vx * sa) * head, w, c);
   Line(x2, y2, x2 + (-vx * ca - vy * sa) * head, y2 + (-vy * ca + vx * sa) * head, w, c);
}

//--- AA ellipse outline; per row only the band between inner and outer ellipse
void Ellipse(const double cx, const double cy, const double rx, const double ry, const double w, const uint c)
{
   if(rx < 1.0 || ry < 1.0)
      return;
   double hw = w / 2.0;
   double rxo = rx + hw + 1.5, ryo = ry + hw + 1.5;
   double rxi = MathMax(0.0, rx - hw - 1.5), ryi = MathMax(0.0, ry - hw - 1.5);
   double irx2 = 1.0 / (rx * rx), iry2 = 1.0 / (ry * ry);
   int y0 = MathMax(0, (int)MathFloor(cy - ryo)), y1 = MathMin(g_H - 1, (int)MathCeil(cy + ryo));
   for(int y = y0; y <= y1; y++)
     {
      double dy = y - cy;
      double qo = 1.0 - (dy * dy) / (ryo * ryo);
      if(qo < 0.0)
         continue;
      double xo = rxo * MathSqrt(qo);
      double xi = 0.0;
      if(ryi > 0.0 && MathAbs(dy) < ryi)
         xi = rxi * MathSqrt(1.0 - (dy * dy) / (ryi * ryi));
      for(int side = -1; side <= 1; side += 2)
        {
         int xa = (int)MathFloor(cx + side * xi), xb = (int)MathCeil(cx + side * xo);
         int lo = MathMin(xa, xb) - 1, hi = MathMax(xa, xb) + 1;
         for(int x = lo; x <= hi; x++)
           {
            if(side < 0 && x > cx)
               continue;
            if(side > 0 && x <= cx)
               continue;
            double dx = x - cx;
            double f = MathSqrt(dx * dx * irx2 + dy * dy * iry2);
            if(f <= 0.0)
               continue;
            double gx = dx * irx2 / f, gy = dy * iry2 / f;
            double gl = MathSqrt(gx * gx + gy * gy);
            if(gl <= 0.0)
               continue;
            double a = hw + 0.5 - MathAbs(f - 1.0) / gl;
            if(a > 0.0)
               Blend(x, y, c, a);
           }
        }
     }
}

bool XY(const int shift, const double price, int &x, int &y)
{
   datetime t = iTime(_Symbol, _Period, shift);
   if(t == 0)
      return false;
   return ChartTimePriceToXY(0, 0, t, price, x, y);
}

void Text(const int x, const int y, const string s, const uint argb, const uint align)
{
   if(y < 0 || y > g_H)
      return;
   uint a = (uint)MathRound(((argb >> 24) & 255) * g_alphaMul);
   g_cv.TextOut(x, y, s, (a << 24) | (argb & 0xFFFFFF), align);
}

//+------------------------------------------------------------------+
void Redraw()
{
   if(!g_cvOk)
      return;
   int w = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   int h = (int)ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS, 0);
   if(w <= 0 || h <= 0)
      return;
   if(w != g_cv.Width() || h != g_cv.Height())
      g_cv.Resize(w, h);
   g_W = w;
   g_H = h;
   g_cv.Erase(0);
   if(g_total > 0)
     {
      int first = (int)ChartGetInteger(0, CHART_FIRST_VISIBLE_BAR);
      int vis = (int)ChartGetInteger(0, CHART_VISIBLE_BARS);
      int newest = MathMax(1, first - vis + 1);
      int sz = ArraySize(g_state);
      int spacing = 1 << (int)ChartGetInteger(0, CHART_SCALE);
      double hw = MathMax(3.0, spacing * 0.35);
      color ink = (InpInkColor == clrNONE) ? (color)ChartGetInteger(0, CHART_COLOR_FOREGROUND) : InpInkColor;
      uint inkA = ColorToARGB(ink, 255), bearA = ColorToARGB(InpBearColor, 255), bullA = ColorToARGB(InpBullColor, 255);
      //--- optional delta under every visible candle
      if(InpShowAllDeltas)
        {
         g_alphaMul = 0.85;
         for(int s = newest; s <= first && s < sz; s++)
           {
            if(g_state[s] != 1.0)
               continue;
            int x, y;
            if(!XY(s, iLow(_Symbol, _Period, s), x, y))
               continue;
            Text(x, y + (int)(8 * g_k), SignedText(g_delta[s]), (g_delta[s] >= 0.0) ? bullA : bearA, TA_CENTER | TA_TOP);
           }
         g_alphaMul = 1.0;
        }
      int marks = 0;
      for(int s = newest; s <= first && s < sz && marks < MathMax(1, InpMaxMarks); s++)
        {
         int cs;
         int dir = Detect(s, cs);
         if(dir == 0 || (InpOnlyConfirmed && cs < 0))
            continue;
         DrawMark(s, dir, cs, hw, inkA, (dir < 0) ? bearA : bullA);
         marks++;
        }
     }
   g_cv.Update(true);
}

void DrawMark(const int s, const int dir, const int cs, const double hw, const uint ink, const uint acc)
{
   int x, yH, yL;
   double hi = iHigh(_Symbol, _Period, s), lo = iLow(_Symbol, _Period, s);
   if(!XY(s, hi, x, yH) || !XY(s, lo, x, yL))
      return;
   bool conf = (cs >= 1);
   g_alphaMul = conf ? 1.0 : 0.55;
   double pen = MathMax(1.0, InpPenWidth * g_k);
   double pad = 4.0 * g_k;
   //--- 1) box around the candle
   double xL = x - hw - pad, xR = x + hw + pad, yT = yH - pad, yB = yL + pad;
   Line(xL, yT, xR, yT, pen, ink);
   Line(xR, yT, xR, yB, pen, ink);
   Line(xR, yB, xL, yB, pen, ink);
   Line(xL, yB, xL, yT, pen, ink);
   //--- 2) delta under the candle, circled in the bar colour
   string ds = SignedText(g_delta[s]);
   int th = g_cv.TextHeight(ds), tw = g_cv.TextWidth(ds);
   double yDc = yB + 6.0 * g_k + th / 2.0;
   Text(x, (int)MathRound(yDc), ds, acc, TA_CENTER | TA_VCENTER);
   double drx = tw / 2.0 + 7.0 * g_k, dry = th / 2.0 + 4.0 * g_k;
   Ellipse(x, yDc, drx, dry, pen, acc);
   //--- 3) ellipse around candle + delta (contains the box corners)
   double top = yT, bot = yDc + dry;
   double a = MathMax((xR - xL) / 2.0, drx), hb = (bot - top) / 2.0;
   double ecy = (top + bot) / 2.0;
   double ry = hb * 1.10 + 10.0 * g_k;
   double q = 1.0 - (hb * hb) / (ry * ry);
   double rx = MathMin(a / MathSqrt(MathMax(0.05, q)) + 4.0 * g_k, a * 2.4);
   Ellipse(x, ecy, rx, ry, pen, ink);
   //--- label
   Text(x, (int)MathRound(ecy - ry - 3.0 * g_k), (dir < 0) ? "BEAR DELTA DIV" : "BULL DELTA DIV", conf ? acc : ink, TA_CENTER | TA_BOTTOM);
   if(InpShowArrows)
     {
      double head = 11.0 * g_k;
      //--- 4) push arrow: from the opposite extreme of the lookback window
      int lb = MathMax(1, InpLookback), ex = -1;
      double ep = (dir < 0) ? DBL_MAX : -DBL_MAX;
      for(int k = s + 1; k <= s + lb; k++)
        {
         double p = (dir < 0) ? iLow(_Symbol, _Period, k) : iHigh(_Symbol, _Period, k);
         if((dir < 0 && p < ep) || (dir > 0 && p > ep))
           {
            ep = p;
            ex = k;
           }
        }
      int sx, sy;
      if(ex > 0 && XY(ex, ep, sx, sy))
        {
         double tx = xL - 6.0 * g_k, ty = (dir < 0) ? yT + (yB - yT) * 0.15 : yB - (yB - yT) * 0.15;
         if(MathAbs(tx - sx) + MathAbs(ty - sy) > 20.0 * g_k)
            Arrow(sx, sy, tx, ty, pen, head, ink);
        }
      //--- 5) follow-through arrow to the confirming close
      int fx, fy;
      if(conf && XY(cs, iClose(_Symbol, _Period, cs), fx, fy))
        {
         double mid = (yT + yB) / 2.0;
         Arrow(xR + 4.0 * g_k, mid, fx, fy + ((dir < 0) ? 10.0 : -10.0) * g_k, pen, head, acc);
        }
     }
   g_alphaMul = 1.0;
}
//+------------------------------------------------------------------+
