# Weekend Gap Vault

A lending vault that trusts a frozen stock price can lend against a value that is already gone. This paper describes two vaults that share their code and differ by one rule, the attack run against both, and the losses the age check does not stop.

The stock, the USDC, and the price feed are mocks. They are not real assets and not a Chainlink oracle. Anyone can mint the tokens, and the feed owner types the price in. That is only for the local tests and the Sepolia demo.

## The problem

A tokenized stock can trade on a weekend. Many stock price feeds do not update while the market is closed. A vault that reads the last price will treat Friday's close as if it were still true on Sunday.

The scenario used here is one token of collateral.

1. At the Friday close the feed says $100, then it stops updating.
2. Over the weekend the real value falls to $70. The feed still says $100.
3. The attacker deposits 1 token, borrows the maximum, and walks away.
4. On Monday the feed updates to $70.

Bad debt is the unpaid loan minus the stock's full current value. It is not the amount above the 75% or 50% cap. A $50 loan on stock worth $70 is covered, so the bad debt is zero.

## One difference between the vaults

`BaseVault` holds the shared logic: deposit, borrow, repay, withdraw, the collateral and debt of each user, and the price read. Both vaults reject a feed price that is zero or negative. Repay never reads the feed, so a borrower can still pay when the price is old, zero, or negative. A withdrawal with no debt does not read the feed either.

The only function the two vaults implement themselves is `_loanLimitBps`, the loan limit in basis points. 7500 means 75%.

`NaiveVault` always returns 7500 and ignores the timestamp. A price frozen at Friday's close still gets a 75% loan. That is the bug.

`GuardedVault` uses the age `block.timestamp - updatedAt`:

- Age of 1 hour or less: 75%.
- Older than 1 hour, through 4 days: 50%.
- Older than 4 days: revert with `StalePrice`. No new loan, and no withdrawal while a loan is still open.

Exactly 1 hour is still 75%. Exactly 4 days is still 50%. One second past either boundary steps down.

Each threshold is a tradeoff. One hour lets a feed that updates during the trading day miss a heartbeat without cutting the loan. The cost is the first hour after the close, when the feed has already stopped and the vault still lends 75%. The 50% band keeps weekend loans open, and it survives a fall to half of Friday's price. A fall past that still leaves bad debt. Four days covers a long weekend. After that the feed is treated as dead for new risk. Repay, and a withdrawal with no debt, still work.

## The decimal math

The stock uses 18 decimals, the feed uses 8, and USDC uses 6. The product of a stock amount and a price has 26 decimals. USDC has 6, and 26 - 6 = 20, so the vault divides by `1e20`.

One stock at $100:

`1e18 * (100 * 1e8) / 1e20 = 100e6`, which is 100 USDC.

75% of that is `75e6`, which is $75. 50% is `50e6`, which is $50. Integer division rounds down, so the vault never rounds a loan up. These round prices divide exactly.

## The attack

Local tests move the clock with `vm.warp`. Sepolia cannot do that, so the attack script publishes $100 and then calls `setPriceWithTimestamp` with a timestamp 48 hours in the past. Forty-eight hours is older than 1 hour and younger than 4 days. The guarded vault is in the 50% band. The naive vault still lends 75%.

Each vault receives 1 stock. The script borrows the maximum the vault will allow, then sets the price to $70.

On a local Anvil run, the script logged:

- Naive vault borrowed `75000000` and had bad debt `5000000`.
- Guarded vault borrowed `50000000` and had bad debt `0`.

Those are USDC units with 6 decimals: $75, $5, $50, and $0. A direct read of the vaults after that run returned the same debt and bad debt.

## Results

The bad-debt table comes from `test_Measure_BadDebtAfterStaleAttack`. The loan is opened against a $100 price that is 48 hours old. Then the feed is set to the Monday price. NaiveVault has lent $75. GuardedVault has lent $50.

| Monday price | Stock value | NaiveVault bad debt | GuardedVault bad debt |
| --- | ---: | ---: | ---: |
| $100 | $100 | $0 | $0 |
| $90 | $90 | $0 | $0 |
| $80 | $80 | $0 | $0 |
| $70 | $70 | $5 | $0 |
| $60 | $60 | $15 | $0 |
| $50 | $50 | $25 | $0 |
| $40 | $40 | $35 | $10 |

The guarded vault stays solvent down through $50, because it only lent $50. At $40 it still owes $10. The naive vault starts losing money at $70. At $60 the naive shortfall is $75 - $60 = $15. At $40 it is $75 - $40 = $35.

A fuzz test opens the same $50 guarded loan and sets Monday's price to 256 values from $50 through $100. Bad debt is zero on every run. $50 is included: the stock is worth exactly the debt, and bad debt is the amount by which the debt exceeds that value.

Gas was measured by `test_Measure_BorrowGas`. Both vaults deposit 1 stock and borrow $75 while the $100 price is fresh, so the calls match. The optimizer is off. Foundry 1.10.1 and Solidity 0.8.24 were used. Each call is its own transaction, so the gas figure includes the base transaction cost.

| Vault | Gas before refund | Refund | Gas after refund |
| --- | ---: | ---: | ---: |
| NaiveVault | 84116 | 2800 | 81316 |
| GuardedVault | 84325 | 2800 | 81525 |

GuardedVault costs 209 more gas before the refund (`84325 - 84116`). The refund is 2800 on both, so subtracting it does not change the gap. The extra gas is the timestamp check. The naive vault returns 7500. The guarded vault subtracts the timestamp and compares it with 1 hour and 4 days. A different compiler can change these gas numbers.

## What the guard does not fix

These three tests pass by showing that the loss still happens. They are the limits of the rule, not failures of the suite.

**A gap bigger than 50%.** `test_Limitation_GapBiggerThan50Percent` opens the stale loan, so the guarded vault lends $50. The stock then opens at $40. Bad debt is $10. A 50% cap protects a fall to $50. It does not protect a fall to $40. A lower cap would also cut the loan on weekends when the stock barely moved.

**A loan opened before the close.** `test_Limitation_LoanOpenedBeforeClose` borrows $75 while the $100 price is still fresh. The open at $70 leaves $5 of bad debt on the guarded vault as well. The age check only changes new borrowing. It does not rewrite a loan that is already open. A vault that wanted to close this hole would need liquidations, which this project does not have.

**The first hour after the close.** `test_Limitation_FirstHourAfterClose` waits 30 minutes after the last update. The guarded vault still lends $75. Thirty minutes is inside the one-hour fresh band. Shortening that band would also cut loans during the trading day whenever the feed was a few minutes late.

The guard changes the weekend attack in the $70 case from $5 of bad debt to zero. It does not make the vault safe against every gap, every loan that was already open, or the first hour after the feed stops.

## Out of scope

This project has no interest, no liquidations, no governance, no multiple collateral types, and no frontend. Those are future work. Without liquidations, a loan that is already open stays open when the price falls. The repay function lets the borrower pay it back. The vault cannot force that payment.

## Conclusion

Trusting a frozen price lets a borrower take $75 against a stock the feed still calls $100. When Monday's price is $70, that loan leaves $5 of bad debt. Cutting the limit to 50% once the price is more than an hour old lends $50 instead, and the $70 open is covered. The same rule still loses $10 if the stock opens at $40, still loses $5 if the $75 loan was taken while the price was fresh, and still lends 75% for the first hour after the last update. The age check narrows the weekend gap. It does not close it.
