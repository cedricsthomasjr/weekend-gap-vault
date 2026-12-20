# Weekend Gap Vault

Tokenized stocks trade all weekend. Many stock price feeds do not. This project is a lending vault that can see that gap, and a second vault that cannot.

A user deposits one mock stock token and borrows mock USDC. On Friday the feed says the stock is worth $100, then it stops. Over the weekend the stock falls to $70. The feed still says $100 until Monday.

- **NaiveVault** ignores the age of the price and lends 75% of $100, which is $75. On Monday the stock is worth $70, so the vault is short **$5**.
- **GuardedVault** uses the same code, except the loan limit depends on how old the price is. A price 48 hours old gets a 50% limit, so the vault lends $50. On Monday that loan is still covered.

**The stock, USDC, and price feed in this project are mocks.** They are not real assets and not a Chainlink oracle. Anyone can mint the tokens. The feed owner types the price in. That is for local tests and the Sepolia demo only.

## How the guard works

Both vaults share `BaseVault`. The only difference is `_loanLimitBps`.

| Age of the price | GuardedVault loan limit |
| --- | --- |
| 1 hour or less | 75% |
| Older than 1 hour, through 4 days | 50% |
| Older than 4 days | Revert. No new loan, and no withdrawal while a loan is open. |

Exactly 1 hour is still 75%. Exactly 4 days is still 50%. One second past either boundary steps down. Repay never reads the feed. A withdrawal with no debt does not read the feed either, so both still work when the price is older than 4 days.

NaiveVault always returns 75% and ignores the timestamp. That is the bug.

## Setup

Foundry (`forge`, `cast`, `anvil`) is required. This project was built with Foundry 1.10.1, Solidity 0.8.24, and Cancun.

```shell
forge build
```

Libraries are git submodules in `lib/`:

- forge-std v1.18.0
- OpenZeppelin Contracts v5.7.0

If `lib/` is empty after a clone:

```shell
git submodule update --init --recursive
```

## Tests

```shell
forge test -vv
```

The tests use `vm.warp` to move the local clock. Sepolia cannot do that. The attack script writes an old timestamp instead, which is what `setPriceWithTimestamp` is for.

Two tests print the numbers in the tables below:

```shell
forge test --match-test test_Measure -vv
```

## Borrow gas

Both vaults deposit 1 stock and borrow $75 while the $100 price is fresh, so the calls match. The optimizer is off. Each call is its own transaction, so the gas number includes the base transaction cost. The refund is the same on both, and subtracting it does not change the gap.

| Vault | Gas before refund | Refund | Gas after refund |
| --- | ---: | ---: | ---: |
| NaiveVault | 84116 | 2800 | 81316 |
| GuardedVault | 84325 | 2800 | 81525 |

GuardedVault costs 209 more gas (`84325 - 84116`). That is the timestamp check. These numbers come from `test_Measure_BorrowGas` on Foundry 1.10.1 and Solidity 0.8.24. A different compiler can change them.

## Bad debt per 1 stock

The stale-price attack lends the maximum against a $100 price that is 48 hours old, then the feed updates. NaiveVault has lent $75. GuardedVault has lent $50. Bad debt is unpaid debt minus the stock's new full value. Every raw value below divides by `1e6` exactly.

| Monday price | Stock value | NaiveVault bad debt | GuardedVault bad debt |
| --- | ---: | ---: | ---: |
| $100 | $100 | $0 | $0 |
| $90 | $90 | $0 | $0 |
| $80 | $80 | $0 | $0 |
| $70 | $70 | $5 | $0 |
| $60 | $60 | $15 | $0 |
| $50 | $50 | $25 | $0 |
| $40 | $40 | $35 | $10 |

Raw USDC units from `test_Measure_BadDebtAfterStaleAttack`: naive bad debt is `0`, `0`, `0`, `5000000`, `15000000`, `25000000`, `35000000`. Guarded bad debt is `0`, `0`, `0`, `0`, `0`, `0`, `10000000`.

## What the guard does not fix

These three tests pass by showing a loss. They are not bugs in the suite.

- `test_Limitation_GapBiggerThan50Percent`: the stock opens at $40. GuardedVault lent $50 and still takes $10 of bad debt.
- `test_Limitation_LoanOpenedBeforeClose`: the user borrows $75 while the price is fresh. The open at $70 still leaves $5 of bad debt. The guard does not rewrite a loan that is already open.
- `test_Limitation_FirstHourAfterClose`: 30 minutes after the last update, GuardedVault still lends 75%.

## Future work

Out of scope for this project:

- Interest
- Liquidations
- Governance
- Multiple collateral types
- A frontend

## Run the attack on a local chain

Anvil unlocks its default accounts, so this uses an address and not a private key. Account 0 is `0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266`.

Terminal 1:

```shell
anvil
```

Terminal 2, from this directory:

```shell
forge script script/Deploy.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --broadcast \
  --unlocked \
  --sender 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266

forge script script/Attack.s.sol \
  --rpc-url http://127.0.0.1:8545 \
  --broadcast \
  --unlocked \
  --sender 0xf39Fd6e51aad88F6F4ce6aB8827279cffFb92266
```

The attack log should show naive borrowed `75000000`, guarded borrowed `50000000`, naive bad debt `5000000`, and guarded bad debt `0`.

Deploy writes `deployments/31337.json`. That file is gitignored. The attack script reads `deployments/<chain id>.json`, so a local deploy cannot be pointed at Sepolia by mistake. Run the attack from the same account that deployed. That account owns the mock feed, and only the owner can set the price.

## Run it on Sepolia yourself

Do not put a private key in `.env`, in a source file, or in a command. The wallet stays in an encrypted keystore.

```shell
cp .env.example .env
```

Edit `.env` so it has your Sepolia RPC URL and Etherscan API key. Then import a burner wallet. `cast` asks for the key in the terminal and encrypts it. The key is not written into the project.

```shell
cast wallet import sepolia-burner --interactive
```

The burner needs a small amount of Sepolia ETH for gas. Use a public Sepolia faucet.

Load the two env values and broadcast. `--account` asks for the keystore password.

```shell
set -a
source .env
set +a

forge script script/Deploy.s.sol \
  --rpc-url "$SEPOLIA_RPC_URL" \
  --account sepolia-burner \
  --broadcast \
  --verify \
  --etherscan-api-key "$ETHERSCAN_API_KEY"

forge script script/Attack.s.sol \
  --rpc-url "$SEPOLIA_RPC_URL" \
  --account sepolia-burner \
  --broadcast
```

Sepolia chain id is 11155111, so the address file is `deployments/11155111.json`. Use the same burner for both scripts.

## Sepolia contracts

The stock, USDC, and feed are still the mocks.

| Contract | Sepolia link |
| --- | --- |
| MockStock | https://sepolia.etherscan.io/address/0x6068815215A8a6492A9F11009A307319e273bCd1 |
| MockUSDC | https://sepolia.etherscan.io/address/0xd169243718E5C51f32F0F6083370c4f7c924b41c |
| MockStockFeed | https://sepolia.etherscan.io/address/0x14cAa7360078B6d7575E46BdADC666471621367b |
| NaiveVault | https://sepolia.etherscan.io/address/0x398A81297B8dd199965EC4dCaa2196f7a23F21b9 |
| GuardedVault | https://sepolia.etherscan.io/address/0x654E8F58efE0140F128A5B87d13D6A29e03AB414 |
