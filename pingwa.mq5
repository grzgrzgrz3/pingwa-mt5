//+------------------------------------------------------------------+
//|                                                       pingwa.mq5 |
//|  Closed trades and margin warnings as WhatsApp messages.         |
//|                                        MIT License, pingwa.dev   |
//+------------------------------------------------------------------+
#property copyright "pingwa.dev"
#property link      "https://pingwa.dev/metatrader"
#property version   "1.00"
#property description "Sends a WhatsApp message to your own phone when a position closes,"
#property description "with the result and the reason: stop loss, take profit or stop out."
#property description "It only reads your account. It never opens, changes or closes a trade."
#property description "Allow https://pingwa.dev in Tools > Options > Experts > WebRequest."

#define PINGWA_URL       "https://pingwa.dev"
#define PINGWA_VERSION   "1.0.0"
#define TIMEOUT_MS       5000    // WebRequest blocks this program, not the terminal
#define MAX_LINES        10      // positions in one message
#define MAX_AGE_S        86400   // older news is not sent after a long break
#define RETRY_S          30      // no connection, or the server has a problem
#define REFUSED_S        900     // pingwa said no: out of messages, or the daily limit
#define MARGIN_REPEAT_S  3600

//+------------------------------------------------------------------+
//| Inputs                                                           |
//+------------------------------------------------------------------+
input string InpKey          = "";     // pingwa key (starts with pw_)
input bool   InpClosed       = true;   // Message when a position closes
input bool   InpOpened       = false;  // Message when a position opens
input double InpMarginLevel  = 150.0;  // Warn when the margin level is below this % (0 = off)
input string InpAccountName  = "";     // Name shown in the message (for more than one account)

string   g_key;
bool     g_stopped = false;            // no key or a wrong key: nothing to retry
bool     g_url_told = false;
datetime g_retry_at = 0;
int      g_failed = 0;                 // tries in a row without an answer
string   g_text = "";                  // the message that is not sent yet
string   g_id = "";                    // its Idempotency-Key: a retry never arrives twice
long     g_text_time = 0;              // the newest deal in g_text
ulong    g_text_deal = 0;
bool     g_text_is_margin = false;
long     g_seen_time = 0;              // everything up to this deal is done
ulong    g_seen_deal = 0;
bool     g_ready = false;
bool     g_margin_low = false;
datetime g_margin_told = 0;

//+------------------------------------------------------------------+
//| Reads the key and starts the timer                               |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_key = InpKey;
   StringTrimLeft(g_key);
   StringTrimRight(g_key);
   g_stopped = false;
   g_ready = false;
   g_text = "";
   g_retry_at = 0;
   g_failed = 0;
   if(StringFind(g_key, "pw_") != 0)
     {
      Stop("Paste your pingwa key into the inputs. It starts with pw_.");
      return(INIT_SUCCEEDED);
     }
   if(!MQLInfoInteger(MQL_TESTER) && !EventSetTimer(2))
      return(INIT_FAILED);
   Status("Waiting for the trade server");
   return(INIT_SUCCEEDED);
  }

//+------------------------------------------------------------------+
//| Stops the timer and clears the text on the chart                 |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   EventKillTimer();
   Comment("");
  }

// In the Strategy Tester there is no WebRequest: the messages go to the log.
void OnTick()
  {
   if(MQLInfoInteger(MQL_TESTER))
      Work();
  }

//+------------------------------------------------------------------+
//| Runs every 2 seconds                                             |
//+------------------------------------------------------------------+
void OnTimer()
  {
   Work();
  }

//+------------------------------------------------------------------+
//| One round: collect the news, then send it                        |
//+------------------------------------------------------------------+
void Work()
  {
   if(g_stopped)
      return;
   if(!g_ready && !Start())
      return;
   if(g_text == "")
      CollectDeals();
   if(g_text == "")
      CheckMargin();
   if(g_text != "" && TimeLocal() >= g_retry_at)
      Send();
  }

// The first run starts from now. Later runs go on from the last deal that was
// sent, so a stop loss that hit while the terminal was closed is not lost.
bool Start()
  {
   if(!TerminalInfoInteger(TERMINAL_CONNECTED) && !MQLInfoInteger(MQL_TESTER))
      return(false);
   if(AccountInfoInteger(ACCOUNT_LOGIN) == 0 || TimeCurrent() == 0)
      return(false);
   g_seen_time = (long)TimeCurrent() * 1000;
   g_seen_deal = 0;
   bool first = true;
   if(!MQLInfoInteger(MQL_TESTER) && GlobalVariableCheck(Name("time")))
     {
      first = false;
      g_seen_time = (long)GlobalVariableGet(Name("time"));
      g_seen_deal = (ulong)GlobalVariableGet(Name("deal"));
     }
   g_ready = true;
   if(first)     // Done() writes the start down, so a wrong key does not use it up
     {
      Queue("MetaTrader is connected. You get a message here when a position " +
            (InpClosed ? "closes" : "opens") + ".", "start-" + (string)TimeLocal());
     }
   Status("Watching the account");
   return(true);
  }

//+------------------------------------------------------------------+
//| Names of the values kept in the terminal, one set per account    |
//+------------------------------------------------------------------+
string Name(const string what)
  {
   return("pingwa." + (string)AccountInfoInteger(ACCOUNT_LOGIN) + "." + what);
  }

//+------------------------------------------------------------------+
//| Saves the last deal that was sent                                |
//+------------------------------------------------------------------+
void Remember()
  {
   if(MQLInfoInteger(MQL_TESTER))
      return;
   GlobalVariableSet(Name("time"), (double)g_seen_time);
   GlobalVariableSet(Name("deal"), (double)g_seen_deal);
   GlobalVariablesFlush();
  }

//+------------------------------------------------------------------+
//| New deals since the last message, all in one text                |
//+------------------------------------------------------------------+
void CollectDeals()
  {
   long oldest = ((long)TimeCurrent() - MAX_AGE_S) * 1000;
   if(g_seen_time < oldest)
     {
      g_seen_time = oldest;
      g_seen_deal = 0;
     }
// to: far ahead, because a deal can be newer than the last quote
   if(!HistorySelect((datetime)(g_seen_time / 1000), TimeCurrent() + MAX_AGE_S))
      return;
   string lines = "";
   int    count = 0, more = 0;
   long   last_time = g_seen_time;
   ulong  last_deal = g_seen_deal, first_deal = 0;
   int    total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong deal = HistoryDealGetTicket(i);
      long  time = HistoryDealGetInteger(deal, DEAL_TIME_MSC);
      if(deal == 0 || time < g_seen_time || (time == g_seen_time && deal <= g_seen_deal))
         continue;
      if(time > last_time || (time == last_time && deal > last_deal))
        {
         last_time = time;
         last_deal = deal;
        }
      string line = DealLine(deal);
      if(line == "")
         continue;
      if(first_deal == 0)
         first_deal = deal;
      if(count < MAX_LINES)
        {
         lines += (count > 0 ? "\n" : "") + line;
         count++;
        }
      else
         more++;
     }
   if(count == 0)
     {
      if(last_time != g_seen_time || last_deal != g_seen_deal)
        {
         g_seen_time = last_time;
         g_seen_deal = last_deal;
         Remember();
        }
      return;
     }
   if(more > 0)
      lines += "\nand " + (string)more + " more";
   Queue(lines, (string)first_deal + "-" + (string)last_deal);
   g_text_time = last_time;
   g_text_deal = last_deal;
  }

// "" = a deal that you did not ask for (a deposit, an opened position)
string DealLine(const ulong deal)
  {
   long type = HistoryDealGetInteger(deal, DEAL_TYPE);
   if(type != DEAL_TYPE_BUY && type != DEAL_TYPE_SELL)
      return("");
   long   entry  = HistoryDealGetInteger(deal, DEAL_ENTRY);
   string symbol = HistoryDealGetString(deal, DEAL_SYMBOL);
   string volume = Lots(HistoryDealGetDouble(deal, DEAL_VOLUME));
   string price  = Price(HistoryDealGetDouble(deal, DEAL_PRICE), symbol);
   if(entry == DEAL_ENTRY_IN)
     {
      if(!InpOpened)
         return("");
      return(Emoji(0xD83D, 0xDD35) + " " + symbol + " " + (type == DEAL_TYPE_BUY ? "buy" : "sell") +
             " " + volume + " opened at " + price);
     }
   if(!InpClosed)
      return("");
   double result = HistoryDealGetDouble(deal, DEAL_PROFIT) + HistoryDealGetDouble(deal, DEAL_SWAP) +
                   HistoryDealGetDouble(deal, DEAL_COMMISSION) + HistoryDealGetDouble(deal, DEAL_FEE);
// the deal that closes a buy is a sell
   return((result < 0 ? Emoji(0xD83D, 0xDD34) : Emoji(0xD83D, 0xDFE2)) + " " + symbol + " " +
          (type == DEAL_TYPE_SELL ? "buy" : "sell") + " " + volume + " closed at " + price + ": " +
          (result > 0 ? "+" : "") + Money(result) + Reason(HistoryDealGetInteger(deal, DEAL_REASON)));
  }

//+------------------------------------------------------------------+
//| Why the position closed, "" = by hand or by a program            |
//+------------------------------------------------------------------+
string Reason(const long reason)
  {
   if(reason == DEAL_REASON_SL)
      return(", stop loss");
   if(reason == DEAL_REASON_TP)
      return(", take profit");
   if(reason == DEAL_REASON_SO)
      return(", closed by the broker (stop out)");
   return("");
  }

//+------------------------------------------------------------------+
//| Volume with 2 to 8 digits                                        |
//+------------------------------------------------------------------+
string Lots(const double volume)
  {
   int digits = 2;
   while(digits < 8 && MathAbs(volume - NormalizeDouble(volume, digits)) > 1e-9)
      digits++;
   return(DoubleToString(volume, digits));
  }

//+------------------------------------------------------------------+
//| Price with the digits of the symbol                              |
//+------------------------------------------------------------------+
string Price(const double price, const string symbol)
  {
   long digits = 5;
   if(!SymbolInfoInteger(symbol, SYMBOL_DIGITS, digits))
      digits = 5;
   return(DoubleToString(price, (int)digits));
  }

//+------------------------------------------------------------------+
//| Amount in the account currency                                   |
//+------------------------------------------------------------------+
string Money(const double amount)
  {
   return(DoubleToString(amount, (int)AccountInfoInteger(ACCOUNT_CURRENCY_DIGITS)) + " " +
          AccountInfoString(ACCOUNT_CURRENCY));
  }

//+------------------------------------------------------------------+
//| One emoji from its two UTF-16 halves                             |
//+------------------------------------------------------------------+
string Emoji(const int high, const int low)
  {
   return(ShortToString((ushort)high) + ShortToString((ushort)low));
  }

//+------------------------------------------------------------------+
//| One warning when the margin level falls below the limit          |
//+------------------------------------------------------------------+
void CheckMargin()
  {
   double level = AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
   if(InpMarginLevel <= 0 || level <= 0)   // level 0 = no open position
      return;
   if(level >= InpMarginLevel * 1.1)
      g_margin_low = false;
   if(level >= InpMarginLevel || g_margin_low || TimeCurrent() - g_margin_told < MARGIN_REPEAT_S)
      return;
   Queue(Emoji(0x26A0, 0xFE0F) + " Margin level " + DoubleToString(MathFloor(level), 0) + "%, below your limit of " +
         DoubleToString(InpMarginLevel, 0) + "%. Equity " + Money(AccountInfoDouble(ACCOUNT_EQUITY)),
         "margin-" + (string)TimeCurrent());
   g_text_is_margin = true;
  }

//+------------------------------------------------------------------+
//| Keeps one message until it is sent                               |
//+------------------------------------------------------------------+
void Queue(const string text, const string id)
  {
   g_text = (InpAccountName == "" ? "" : InpAccountName + "\n") + text;
   g_id = "mt5-" + (string)AccountInfoInteger(ACCOUNT_LOGIN) + "-" + id;
   g_text_time = g_seen_time;
   g_text_deal = g_seen_deal;
   g_text_is_margin = false;
  }

//+------------------------------------------------------------------+
//| The message is sent: go on from its last deal                    |
//+------------------------------------------------------------------+
void Done()
  {
   if(g_text_is_margin)
     {
      g_margin_low = true;
      g_margin_told = TimeCurrent();
     }
   g_text = "";
   g_seen_time = g_text_time;
   g_seen_deal = g_text_deal;
   Remember();
  }

//+------------------------------------------------------------------+
//| Posts the message and decides when to try again                  |
//+------------------------------------------------------------------+
void Send()
  {
   if(MQLInfoInteger(MQL_TESTER))
     {
      Print("pingwa (not sent in the tester): ", g_text);
      Done();
      return;
     }
   char   body[], answer[];
   string answer_headers;
   int    size = StringToCharArray("{\"text\":\"" + Json(g_text) + "\"}", body, 0, WHOLE_ARRAY, CP_UTF8);
   ArrayResize(body, size - 1);            // without the zero at the end
   string headers = "Authorization: Bearer " + g_key + "\r\nContent-Type: application/json\r\n" +
                    "User-Agent: pingwa-mt5/" + PINGWA_VERSION + "\r\nIdempotency-Key: " + g_id + "\r\n";
   ResetLastError();
   int status = WebRequest("POST", PINGWA_URL + "/v1/notify", headers, TIMEOUT_MS, body, answer, answer_headers);
   int error  = GetLastError();
   string said = CharArrayToString(answer, 0, WHOLE_ARRAY, CP_UTF8);

   if(status >= 200 && status < 300)
     {
      Done();
      Status("Last message sent " + TimeToString(TimeLocal(), TIME_DATE | TIME_MINUTES));
     }
   else
      if(status == -1 && error == ERR_FUNCTION_NOT_ALLOWED)
        {
         // keeps trying, so it starts by itself when the address is in the list
         string help = "Allow " + PINGWA_URL + ": Tools > Options > Experts > Allow WebRequest";
         Later(RETRY_S, help);
         if(!g_url_told)
            Alert("pingwa: ", help);
         g_url_told = true;
        }
      else
         if(status == 401)
            Stop("This key is wrong. Check it in the inputs.");
         else
            if(status == 403)                   // for example: you sent "stop" on WhatsApp
               Stop(Field(said, "message"));
            else
               if(status == 402 || status == 409 || status == 429)
                  Later(REFUSED_S, "Not sent: " + Field(said, "message"));
               else
                  if(status >= 400 && status < 500 && status != 408)
                    {
                     Print("pingwa: message dropped, HTTP ", status, " ", said);
                     Done();
                    }
                  else
                    {
                     // the first request after a pause often fails, because the old connection is closed by then
                     g_failed++;
                     Later(g_failed == 1 ? 2 : RETRY_S, "No connection to pingwa, HTTP " + (string)status + ", error " + (string)error);
                     return;
                    }
   g_failed = 0;
  }

//+------------------------------------------------------------------+
//| Tries again after some seconds                                   |
//+------------------------------------------------------------------+
void Later(const int seconds, const string why)
  {
   g_retry_at = TimeLocal() + seconds;
   Print("pingwa: ", why);
   Status(why + "\nNext try " + TimeToString(g_retry_at, TIME_SECONDS));
  }

//+------------------------------------------------------------------+
//| Gives up until the inputs change                                 |
//+------------------------------------------------------------------+
void Stop(const string why)
  {
   g_stopped = true;
   Status(why);
   Alert("pingwa: ", why);
  }

//+------------------------------------------------------------------+
//| Shows a line on the chart                                        |
//+------------------------------------------------------------------+
void Status(const string text)
  {
   Comment("pingwa: ", text);
  }

//+------------------------------------------------------------------+
//| Everything outside plain ASCII as \uXXXX                         |
//+------------------------------------------------------------------+
string Json(const string text)
  {
   string out = "";
   int length = StringLen(text);
   for(int i = 0; i < length; i++)
     {
      ushort c = StringGetCharacter(text, i);
      if(c == '"' || c == '\\')
         out += "\\" + ShortToString(c);
      else
         if(c == '\n')
            out += "\\n";
         else
            if(c < 32 || c > 126)
               out += StringFormat("\\u%04x", c);
            else
               out += ShortToString(c);
     }
   return(out);
  }

// The first "name":"..." of a JSON answer, enough to show an error message
string Field(const string json, const string name)
  {
   int from = StringFind(json, "\"" + name + "\":\"");
   if(from < 0)
      return("");
   from += StringLen(name) + 4;
   int to = StringFind(json, "\"", from);
   return(to < 0 ? "" : StringSubstr(json, from, to - from));
  }
//+------------------------------------------------------------------+
