# Gas report

Measured directly from the Forge test suite, not from a real mainnet transaction. Regenerate with:

```sh
cd packages/contracts
forge test --gas-report
```

## Swap gas cost

Every `swap()` call the test suite exercises, across all 392 tests (`lib/swap-vm/test/mocks/MockTaker.sol:MockTaker.swap`), as of this revision:

| Min | Avg | Median | Max | Calls |
|---|---|---|---|---|
| 37,746 | 326,073 | 323,346 | 519,687 | 1,894 |

This spans every scenario in the suite (plain in-group fills, cross-group trades, donation/skew
scenarios, deviation-cap edge cases, fuzzed extreme skew), not one single "typical" rebalancing swap
-- the spread reflects that mix, not measurement noise. It is Forge's own gas accounting against a
Base-mainnet fork, using this repo's `foundry.toml` optimizer settings; it is not a number captured
from a transaction actually mined on Base.
