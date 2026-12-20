# Weekend Gap Vault

Cedric Thomas Jr.
NYU Tandon School of Engineering
Selected Topics in CS
December 19, 2026

A lending vault that trusts a frozen stock price can lend against a value that is already gone. This paper compares two vaults that share their code and differ by one loan-limit rule, reports the attack run against both, and states the losses the age check does not stop. The stock, the USDC, and the price feed are mocks. They are not real assets and not a Chainlink oracle. Anyone can mint the tokens, and the feed owner types the price in. That is only for the local tests and the Sepolia demo. The contracts are written in Solidity [5], use OpenZeppelin token and access-control contracts [3], and are built and tested with Foundry [4].

## The problem

A tokenized stock can trade on a weekend. Many stock price feeds do not update while the market is closed. A vault that reads the last price will treat Friday's close as if it were still true on Sunday. The scenario used here is one token of collateral: the feed says $100 at the Friday close and then stops; over the weekend the real value falls to $70; the attacker deposits 1 token, borrows the maximum, and walks away; on Monday the feed updates to $70. Bad debt is the unpaid loan minus the stock's full current value. A $50 loan on stock worth $70 is covered, so the bad debt is zero.

## One difference between the vaults

`BaseVault` holds deposit, borrow, repay, withdraw, each user's collateral and debt, and the price read. Both vaults reject a feed price that is zero or negative. Repay never reads the feed. A withdrawal with no debt does not read the feed either. The only function the two vaults implement themselves is `_loanLimitBps`. 7500 means 75%.

`NaiveVault` always returns 7500 and ignores the timestamp. A price frozen at Friday's close still gets a 75% loan. That is the bug. `GuardedVault` uses the age `block.timestamp - updatedAt`: 75% if the price is 1 hour old or less; 50% if it is older than 1 hour, through 4 days; after 4 days it reverts with `StalePrice`. Exactly 1 hour is still 75%. Exactly 4 days is still 50%.

The stock uses 18 decimals, the feed uses 8, and USDC uses 6, so the vault divides the product by `1e20`. One stock at $100 is 100 USDC. 75% of that is $75. 50% is $50. Integer division rounds down.

## Related work

Chainlink Data Feeds do not stream prices. An aggregator updates when the value moves past a deviation threshold or when the heartbeat idle time has passed, and the docs tell a consuming application to check `updatedAt` from `latestRoundData` and to pause or switch modes if the answer is older than the heartbeat [1]. Aave prices each reserve through an oracle, commonly a Chainlink feed that updates on its own heartbeat or deviation rule, and it also uses capped adapters for correlated assets so a manipulated print cannot move the protocol price without bound [2]. This project does not pause the vault when the price is old. The guarded vault keeps weekend loans open and cuts the loan limit from 75% to 50% once the price is more than an hour old, then rejects new risk after 4 days. It has no liquidations, and the feed is a mock whose owner writes the price and the timestamp.

## Methods

Local tests move the clock with `vm.warp`. Sepolia cannot do that, so the attack script publishes $100 and then calls `setPriceWithTimestamp` with a timestamp 48 hours in the past. Forty-eight hours is older than 1 hour and younger than 4 days, so the guarded vault is in the 50% band and the naive vault still lends 75%. Each vault receives 1 stock. The script borrows the maximum the vault will allow, then sets the price to $70. The contracts were deployed to Sepolia from `0x7D0673514c076b9bce16C8dfE985b76F62438bBD`. The same account then ran `script/Attack.s.sol` before the recording. The recording shows the contracts and the vault reads after that run.

On a local Anvil run, the naive vault borrowed `75000000` and had bad debt `5000000`. The guarded vault borrowed `50000000` and had bad debt `0`. Those are USDC units with 6 decimals. After the Sepolia attack, NaiveVault debt was `75000000` and bad debt was `5000000`. GuardedVault debt was `50000000` and bad debt was `0`. The feed price was `7000000000`, which is $70 with 8 decimals.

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

The guarded vault stays solvent down through $50. At $40 it still owes $10. A fuzz test opens the same $50 guarded loan and sets Monday's price to 256 values from $50 through $100. Bad debt is zero on every run. Gas was measured by `test_Measure_BorrowGas` with the optimizer off, Foundry 1.10.1, and Solidity 0.8.24. NaiveVault used 84116 gas before the refund. GuardedVault used 84325. The refund is 2800 on both, so the guarded vault costs 209 more gas. A different compiler can change these numbers.

## What the guard does not fix

`test_Limitation_GapBiggerThan50Percent` opens the stale $50 loan, then the stock opens at $40. GuardedVault bad debt is $10. `test_Limitation_LoanOpenedBeforeClose` borrows $75 while the $100 price is still fresh. The open at $70 leaves $5 of bad debt on the guarded vault as well, because the age check only changes new borrowing. `test_Limitation_FirstHourAfterClose` waits 30 minutes after the last update. The guarded vault still lends $75. The guard changes the weekend attack in the $70 case from $5 of bad debt to zero. It does not make the vault safe against every gap, every loan that was already open, or the first hour after the feed stops. This project has no interest, no liquidations, no governance, no multiple collateral types, and no frontend.

## Deployment

The five contracts are live on Sepolia. The stock, USDC, and feed are still the mocks.

| Contract | Address | Explorer |
| --- | --- | --- |
| MockStock | `0x6068815215A8a6492A9F11009A307319e273bCd1` | https://sepolia.etherscan.io/address/0x6068815215A8a6492A9F11009A307319e273bCd1 |
| MockUSDC | `0xd169243718E5C51f32F0F6083370c4f7c924b41c` | https://sepolia.etherscan.io/address/0xd169243718E5C51f32F0F6083370c4f7c924b41c |
| MockStockFeed | `0x14cAa7360078B6d7575E46BdADC666471621367b` | https://sepolia.etherscan.io/address/0x14cAa7360078B6d7575E46BdADC666471621367b |
| NaiveVault | `0x398A81297B8dd199965EC4dCaa2196f7a23F21b9` | https://sepolia.etherscan.io/address/0x398A81297B8dd199965EC4dCaa2196f7a23F21b9 |
| GuardedVault | `0x654E8F58efE0140F128A5B87d13D6A29e03AB414` | https://sepolia.etherscan.io/address/0x654E8F58efE0140F128A5B87d13D6A29e03AB414 |

## Conclusion

Trusting a frozen price lets a borrower take $75 against a stock the feed still calls $100. When Monday's price is $70, that loan leaves $5 of bad debt. Cutting the limit to 50% once the price is more than an hour old lends $50 instead, and the $70 open is covered. The same rule still loses $10 if the stock opens at $40, still loses $5 if the $75 loan was taken while the price was fresh, and still lends 75% for the first hour after the last update. The age check narrows the weekend gap. It does not close it.

## References

[1] Chainlink, "What are Chainlink Data Feeds?" https://docs.chain.link/data-feeds/overview

[2] Aave, "Aave Oracle." https://aave.com/docs/ecosystem/oracle

[3] OpenZeppelin, "OpenZeppelin Contracts." https://docs.openzeppelin.com/contracts

[4] Foundry, "Foundry Book." https://book.getfoundry.sh/

[5] Solidity, "Solidity Documentation." https://docs.soliditylang.org/
