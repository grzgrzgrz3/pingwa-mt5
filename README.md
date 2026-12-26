# pingwa for MetaTrader 5

When a position closes, you get the result on WhatsApp: how much, and whether it was your stop loss or your take profit. You also get a warning when your margin runs low.

```
🟢 EURUSD buy 0.10 closed at 1.08620: +21.40 USD, take profit
🔴 XAUUSD sell 0.02 closed at 2391.55: -18.90 USD, stop loss
⚠️ Margin level 142%, below your limit of 150%. Equity 812.40 USD
```

It's one small Expert Advisor. It only reads your account and never opens, changes or closes a trade. There's no DLL and no other file.

The messages go through [pingwa](https://pingwa.dev), a hosted service that I run, and they come from pingwa's WhatsApp number. Your own WhatsApp isn't linked to anything.

## Set it up

1. Send **join mt5** to pingwa on WhatsApp ([the button is here](https://pingwa.dev/metatrader)). Your key comes straight back.
2. Download [pingwa.ex5](https://pingwa.dev/metatrader/pingwa.ex5). In MetaTrader 5, click **File > Open Data Folder**, open `MQL5`, then `Experts`, and put the file there.
3. Click **Tools > Options > Experts**. Tick **Allow WebRequest for listed URL** and add `https://pingwa.dev`.
4. In the **Navigator**, right-click **Expert Advisors** and click **Refresh**. Drag **pingwa** onto a chart. Any chart works: it watches the whole account.
5. Paste just the `pw_...` key into **Inputs** and click **OK**. "MetaTrader is connected" arrives on your phone. Algo Trading can stay off.

To build it yourself, open `pingwa.mq5` in MetaEditor and press F7.

## Inputs

| Input | Start value | What it does |
| --- | --- | --- |
| pingwa key | empty | The key from WhatsApp |
| Message when a position closes | true | Part of a position counts too |
| Message when a position opens | false | |
| Warn when the margin level is below this % | 150 | 0 turns it off. At most one warning an hour |
| Name shown in the message | empty | Useful if you have more than one account |

The result is profit plus swap, commission and fee of the closing deal. If your broker also takes a commission when you open, that part isn't in it.

## Good to know

**Keep your stop loss at the broker.** A message can be late or get lost, so never use WhatsApp as your only protection.

**MetaTrader must be running.** If your computer is off, nothing is sent. When you open MetaTrader again, you get what closed in the last 24 hours.

**You get up to 30 messages a month for free**, max 20 a day, and fewer in some countries. Positions that close together come in one message. There are paid plans at [pingwa.dev](https://pingwa.dev/pricing).

**No message?** Look at the top left corner of the chart. The program writes there what it's waiting for.

**Keep the key to yourself.** It's in the Inputs window, so leave that window out of screenshots.

MetaTrader is a trademark of MetaQuotes. This project isn't made by MetaQuotes, WhatsApp or Meta, and nothing here is financial advice.

MIT licence.
