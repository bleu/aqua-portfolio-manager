# Test plan

Scenarios this strategy's test suite must cover, mapped to the actual Forge suite that implements
each one. See [packages/contracts/README.md](../packages/contracts/README.md) for how to run it and
[GAS-REPORT.md](GAS-REPORT.md) for measured gas costs.

| Scenario | Covered by |
|---|---|
| Group valuation and weighted-curve pricing (exact-in/exact-out, rounding) | `PortfolioManagerPricing.t.sol`, `PortfolioManagerOpcodes.t.sol` |
| Cross-group trades across a multi-token, multi-group universe | `PortfolioManagerSwapMultiTokenGroups.t.sol` |
| Donation / balance-inflation resistance | `PortfolioManagerSwapMultiTokenGroups.t.sol` (fuzzed round-trip), `PortfolioManagerSkewReducingE2E.t.sol`, `PortfolioManagerSkewWorseningE2E.t.sol` |
| Price-deviation circuit breaker (per-trade step cap) | `DeviationStepRelativeScaling.t.sol` |
| Oracle feed staleness and registry-indexed members | `OracleAdapter.t.sol`, `PortfolioManagerFeedRegistry.t.sol`, `PortfolioManagerTokenRegistry.t.sol` |
| Strategy attestation (universe match, balance tolerance) | `PortfolioManagerStrategyValidator.t.sol` |
| Shipping, docking, and reshipping a strategy | `PortfolioManagerShipE2E.t.sol`, `PortfolioManagerDockAndReshipE2E.t.sol` |
| Basket Scope Guard (token/group restriction on direct `ship()`) | `BasketScopeGuard.t.sol`, `BasketScopeGuardFactory.t.sol`, `BasketScopeGuardE2E.t.sol` |
| Cross-order nested-settlement lock | `PortfolioManagerSwapCrossOrderLock.t.sol` |
| Reentrancy guard | `PortfolioManagerSwapReentrancyGuard.t.sol` |
| DAO/operator/revenue-share protocol fee, including a skipped-fee path | `PortfolioManagerProtocolFeeE2E.t.sol`, `PortfolioManagerProtocolFeeSkipE2E.t.sol` |
| Full multi-token basket end to end on a mainnet fork | `PortfolioManagerMultiTokenBasketE2E.t.sol` |
| Arbitrageur flash-loan execution and profit floor | `Arbitrageur.t.sol`, `ArbitrageurFlashE2E.t.sol` |
| Constructor/wiring guards (zero-address deps, registry mismatch) | `PortfolioManagerSwapConstructorGuards.t.sol`, `PortfolioManagerRouter.t.sol` |
| Program/args encoding, including the gated program builder | `PortfolioManagerArgsCodec.t.sol`, `PortfolioManagerProgramBuilder.t.sol`, `GatedPortfolioManagerProgramBuilder.t.sol`, `PortfolioManagerEncodingGoldenVectors.t.sol`, `PortfolioManagerOpcodesLayoutGuard.t.sol` |
| Fixed-point math primitives | `FixedPointMath.t.sol` |

Current result: `forge test` passes this entire suite (392 tests, 0 failures, as of this revision).
No numeric line/branch coverage percentage is available — `forge coverage` does not compile against
this codebase (`PortfolioManagerRouter`'s constructor is too large for coverage's required
no-optimizer / `--ir-minimum` build modes, a known Foundry limitation). Pass/fail across the scenario
table above is the coverage evidence this repository can produce without changing contract source.
