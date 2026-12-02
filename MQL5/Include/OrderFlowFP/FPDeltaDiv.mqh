//+------------------------------------------------------------------+
//| FPDeltaDiv.mqh - OrderFlowFP: single-bar delta divergence         |
//|                                                                    |
//| The footprint read from Trader Dale's "Order Flow: Delta           |
//| Divergence Explained":                                             |
//|   BEARISH: a bar prints a NEW HIGH above the previous N bars but   |
//|            its own delta is NEGATIVE (sellers won the bar that     |
//|            made the high) -> buyers are exhausted.                 |
//|   BULLISH: a bar prints a NEW LOW below the previous N bars but    |
//|            its delta is POSITIVE -> sellers are exhausted.         |
//| Optional confirmation: within M later closed bars one closes       |
//| beyond the divergence bar's opposite extreme (below its low for a  |
//| bearish, above its high for a bullish divergence).                 |
//|                                                                    |
//| This is a DISPLAY study. It is not the EA's DIV setup (that one is |
//| pivot + CVD based, see FPSignals.mqh s4.3).                        |
//| Pure function: no chart, engine or terminal access (unit-tested in |
//| Scripts/OrderFlowFP/FPSignalTests.mq5).                            |
//+------------------------------------------------------------------+
#ifndef ORDERFLOWFP_FPDELTADIV_MQH
#define ORDERFLOWFP_FPDELTADIV_MQH

//--- one CLOSED bar, oldest first
struct FPDDBar
{
   bool     ok;        // bar has data (state 0, rows > 0)
   double   high, low, close;
   double   delta;     // buy - sell
   double   volume;    // buy + sell
};

//+------------------------------------------------------------------+
//| Divergence at b[idx]?  Returns -1 bearish, +1 bullish, 0 none.    |
//| lookback   : previous bars the extreme must exceed (>= 1)         |
//| minPct     : |delta| must be >= minPct % of the bar volume (0=any)|
//| confirmBars: later bars searched for confirmation (0 = none)      |
//| confirmIdx : index of the confirming bar, or -1                   |
//+------------------------------------------------------------------+
int FPDeltaDivDetect(const FPDDBar &b[], const int count, const int idx, const int lookback,
                     const double minPct, const int confirmBars, int &confirmIdx)
{
   confirmIdx = -1;
   if(lookback < 1 || idx < lookback || idx >= count || !b[idx].ok)
      return 0;
   double ph = -DBL_MAX, pl = DBL_MAX;
   for(int i = idx - lookback; i < idx; i++)
     {
      if(!b[i].ok)
         return 0;                       // a gap in the window: no reliable "new extreme"
      ph = MathMax(ph, b[i].high);
      pl = MathMin(pl, b[i].low);
     }
   double d = b[idx].delta;
   if(d == 0.0 || b[idx].volume <= 0.0)
      return 0;
   if(minPct > 0.0 && MathAbs(d) < minPct / 100.0 * b[idx].volume)
      return 0;
   bool newHigh = (b[idx].high > ph), newLow = (b[idx].low < pl);
   int dir = 0;
   if(newHigh && !newLow && d < 0.0)
      dir = -1;
   else if(newLow && !newHigh && d > 0.0)
      dir = 1;
   else if(newHigh && newLow)            // outside bar: the delta side decides which extreme failed
      dir = (d < 0.0) ? -1 : 1;
   if(dir == 0)
      return 0;
   int last = MathMin(count - 1, idx + MathMax(0, confirmBars));
   for(int j = idx + 1; j <= last; j++)
     {
      if(!b[j].ok)
         continue;
      if((dir < 0 && b[j].close < b[idx].low) || (dir > 0 && b[j].close > b[idx].high))
        {
         confirmIdx = j;
         break;
        }
     }
   return dir;
}

#endif // ORDERFLOWFP_FPDELTADIV_MQH
//+------------------------------------------------------------------+
