# Roadmap

Linear tracks grant milestone acceptance and remaining tasks.
This table records the evidence available in the repository, and names the gaps this repository
cannot close on its own.

| Milestone | Repository evidence |
|---|---|
| M1 — Idea Verification | Mechanism, KPIs, and donation-resistance proof: [decisions](adr/README.md), [pricing](PRICING.md), [proof](DONATION-RESISTANCE-PROOF.md). Parameter/flow-intensity sweep: [simulation](../simulation/README.md), [notebook 04](../simulation/notebooks/04_parameter_frontier_sweep.ipynb). |
| M2 — Proof of Concept | [UI wizard](../apps/web/src/components/pages/) implemented end to end; [architecture](ARCHITECTURE.md) and [test plan](TEST-PLAN.md) written; repository is public. See "Testnet language" below. |
| M3 — Working Implementation | [Contracts](../packages/contracts/src/), [indexer](../apps/indexer/), and [LP app](../apps/web/) are present and wired to the real deployment. [Gas report](GAS-REPORT.md). See gaps below. |
| M4 — 1inch integration & required audit | Router inclusion and an external audit remain pending in the decision records. |

## Testnet language

Aqua has no testnet deployment on any chain, recorded directly in this repo's own git history.
Everywhere the Original Proposal's milestone text says "testnet," this team's
actual validation path was: [Base-mainnet-fork E2E tests](../packages/contracts/test/e2e/) during development,
then a real deployment to Base mainnet (`packages/contracts/broadcast/Deploy.s.sol/8453/`) once those tests
passed. There is no separate public testnet deployment to point to for M2/M3, because none could exist for
a strategy built on Aqua.

## Known gaps

- **No on-repo evidence that a real swap has executed against the live mainnet deployment.** The indexer
  tracks strategy lifecycle (`Shipped`/`Pushed`/`Docked`) and Chainlink price events, but no `Swapped`-style
  event or table. Swap execution is proven only in the Forge E2E suite, against a mainnet fork, not the live
  deployment itself.
- **"Implementation frozen" (M3) has a tag/release marker:**
  [`m3-frozen-build`](https://github.com/bleu/aqua-portfolio-manager/releases/tag/m3-frozen-build),
  the same build M4's own deliverable text calls "the frozen Milestone 3 build."
- **UI wireframes** (as a distinct artifact from the implemented UI) are not committed to this repository.
  The one candidate file on a development machine, `Portfolio Manager - Lo-fi (1).zip`, is untracked and
  contains an unrelated SVG graphic, not wireframes. If wireframes exist, they are in Figma and have not yet
  been exported here.
- **Rate-provider mapping**, named in M2's success criteria alongside oracle mapping, is not implemented and
  does not appear necessary for this strategy's current token set (USDC, USDT, WETH, cbBTC — all directly
  oracle-priced, none wrapped/rebasing). Nothing in the oracle-registry architecture would need to change to
  add one later if a wrapped/yield-bearing token were ever added to a basket. Worth confirming with 1inch
  whether this sub-deliverable is still expected to apply to this specific design.
