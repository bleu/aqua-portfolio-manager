# ADR-0019: Per-maker cross-order lock closes the nested-order exploit

**Status:** Accepted.

## Context

`swap-vm`'s reentrancy guard (`lib/swap-vm/src/SwapVM.sol`) is keyed per order hash
(`_reentrancyGuards[orderHash]`), not per maker. A taker-controlled callback
(`ITakerCallbacks.preTransferInCallback`/`preTransferOutCallback`) fires mid-settlement, after an
order's price is fixed but before its balances finish moving. That callback can call `swap()`
again with a **different** order -- a second, independently shipped strategy for the same
maker -- without tripping the first order's own per-order-hash guard. The second order then
prices against balances the first order has already committed to trade at its own, now-stale
price. Any maker running two or more strategies over the same basket is exposed, with no
misconfiguration or special deployment needed; this was reported by a Cyfrin audit finding
(tracked as BLEUDEV-464) and rated High.

The reentrancy guard itself lives in the vendored `swap-vm` dependency (1inch's code, not this
repo's) -- not something this repo can safely patch in place. The fix has to live at the
`PortfolioManagerSwap` level instead.

## Decision

Use `swap-vm`'s existing `IMakerHooks` mechanism -- already present in `MakerTraitsLib`, unused
by this app until now -- to add a maker-scoped lock that `PortfolioManagerSwap` itself owns:

```solidity
mapping(address maker => bool locked) private _crossOrderLocked;
```

Every order this app builds now sets all four `IMakerHooks` callbacks
(`preTransferIn`/`postTransferIn`/`preTransferOut`/`postTransferOut`), targeted at the router's
own address. Each transfer phase (IN or OUT) independently brackets its own
pre-hook -> taker-callback -> transfer -> post-hook window:

- `preTransferIn`/`preTransferOut`: revert if `_crossOrderLocked[maker]` is already `true`,
  otherwise set it `true`.
- `postTransferIn`/`postTransferOut`: clear it back to `false`.

One order's own `swap()` call runs its two transfer phases sequentially, never overlapping, so
this never self-blocks. A taker callback that tries to nest a second order for the same maker
hits the lock in that second order's own pre-hook and reverts the whole nested call -- regardless
of which specific order it is, since the lock is keyed by maker, not by order hash.

Access control: `swap-vm` invokes a hook target with a genuine external call
(`target.preTransferIn(...)`). Since every hook target here is the router's own deployed
address, `msg.sender` inside the hook equals `address(this)` -- `require(msg.sender ==
address(this))` is sufficient to stop any third party from calling these hooks directly to
manipulate another maker's lock state.

This changes the on-chain order format: `order.data` now carries four 20-byte hook-target
slices ahead of the program bytes, instead of being the program directly. Both the Solidity
builder (`MakerTraitsLib.build`) and this app's own TypeScript port
(`apps/web/src/lib/portfolioManagerEncoding.ts`) read the program back out through
`MakerTraitsLib.program()`/`programSlice()`, which skip exactly as many bytes as the order's own
traits declare -- `0` for an order with no hooks set (every order shipped before this change),
`80` for every order this app builds now. A pre-existing, already-indexed order with no hooks
decodes exactly as before; a reship of one picks up hooks going forward, same as a freshly built
strategy.

## Alternatives considered

- **Fork `swap-vm` and key its reentrancy guard per maker instead of per order hash.** Closes the
  exploit at its root, but means maintaining a fork of a third-party dependency indefinitely,
  including picking up its own upstream fixes by hand. Rejected in favor of a fix this repo owns
  entirely, using a mechanism `swap-vm` already exposes for exactly this kind of maker-level
  policy.
- **A global (not per-maker) lock.** Would also block two different makers' orders from settling
  concurrently in the same block, for no benefit -- the exploit is specifically about one maker's
  own balances being traded against twice before the first trade's effect lands. Rejected as
  strictly more restrictive than the problem requires.

## Consequences

- Every order this app ships from now on carries hook data; `order.data`'s layout changed
  (see Decision). Nothing changes for a maker running only one strategy at a time -- the lock is
  set and cleared within a single `swap()` call's own two phases, never observed as "locked" by
  that same call.
- A maker who deliberately wants two strategies to settle through the *same* taker transaction
  (not a nested-callback attack, just an ordinary multi-order batch) can no longer do so -- the
  second order's own pre-hook now sees the first one's lock. This is the intended effect: this
  app does not currently support or rely on multi-order atomic batches for a single maker.
- `apps/web`'s reship flow (`buildReshipSteps` in `safeProposal.ts`) must rebuild `order.data`
  through the hook-aware `appendNonceToOrderData` helper, not by appending directly to `data` --
  appending a nonce without accounting for the hook-target prefix would corrupt the program
  bytes for any order built after this change.

## References

- `packages/contracts/src/PortfolioManagerSwap.sol` -- `_crossOrderLocked`,
  `preTransferIn`/`postTransferIn`/`preTransferOut`/`postTransferOut`.
- `packages/contracts/lib/swap-vm/src/libs/MakerTraits.sol` -- `IMakerHooks` wiring and the
  `orderDataIndexes` bit-packing this relies on.
- `packages/contracts/test/PortfolioManagerSwapCrossOrderLock.t.sol` -- reproduces the nested-order
  attack against a hook-enabled order and confirms it now reverts.
- `apps/web/src/lib/portfolioManagerEncoding.ts` -- `buildOrder`, `programSlice`,
  `appendNonceToOrderData`.
