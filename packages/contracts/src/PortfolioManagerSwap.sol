// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Context, ContextLib} from "swap-vm/libs/VM.sol";
import {Fee, BPS as FEE_BPS} from "swap-vm/instructions/Fee.sol";
import {IMakerHooks} from "swap-vm/interfaces/IMakerHooks.sol";
import {IPortfolioManagerSwap} from "./interfaces/IPortfolioManagerSwap.sol";
import {IPortfolioManagerStrategyValidator} from "./interfaces/IPortfolioManagerStrategyValidator.sol";
import {PortfolioManagerArgsCodec} from "./utils/PortfolioManagerArgsCodec.sol";
import {PortfolioManagerPricing} from "./utils/PortfolioManagerPricing.sol";
import {PortfolioManagerFee} from "./utils/PortfolioManagerFee.sol";
import {PortfolioManagerTokenRegistry} from "./utils/PortfolioManagerTokenRegistry.sol";
import {PortfolioManagerFeedRegistry} from "./utils/PortfolioManagerFeedRegistry.sol";
import {OracleAdapter} from "./utils/OracleAdapter.sol";
import {AggregatorV3Interface} from "./interfaces/AggregatorV3Interface.sol";
import {FixedPointMath} from "./utils/FixedPointMath.sol";

/// @title PortfolioManagerSwap
/// @notice Prices cross-group swaps from real wallet balances, oracle values, and target weights.
/// @dev Every group member uses its feed, including single-token groups, except each group's own
///      optional numeraire member (BLEUDEV-412/ADR-0017), which uses none. Different groups may
///      use different numeraires (or none) -- this contract never needs to reconcile them.
///      Members reference a token and a feed by registry index (BLEUDEV-412/ADR-0018) --
///      TOKEN_REGISTRY/FEED_REGISTRY are immutables so every helper below can resolve one
///      directly instead of carrying it as a parameter through the whole call chain.
///      All three fee transfers are inside this opcode so programs cannot omit a separate fee instruction.
///      Collection remains best-effort. Fee inheritance supplies the Aqua reference, scale, and skipped-fee event.
///      See docs/PRICING.md for formulas and units.
abstract contract PortfolioManagerSwap is Fee, IPortfolioManagerSwap, IMakerHooks {
    using ContextLib for Context;

    /// @dev Set by preTransferIn/preTransferOut, cleared by the matching postTransferIn/
    ///      postTransferOut -- brackets each transfer phase's own callback window independently.
    ///      A taker-controlled callback that tries to nest a second swap for the same maker hits
    ///      this lock in that second order's own pre-hook and reverts, instead of completing
    ///      against this order's already-fixed, now-stale price.
    mapping(address maker => bool locked) private _crossOrderLocked;

    /// @dev Aqua.ship() does not enforce validation. The opcode checks this validator's attestation.
    IPortfolioManagerStrategyValidator private immutable STRATEGY_VALIDATOR;
    /// @dev Chainlink's L2 sequencer-uptime feed for this chain. See OracleAdapter.requireSequencerUp.
    AggregatorV3Interface private immutable SEQUENCER_UPTIME_FEED;
    PortfolioManagerTokenRegistry private immutable TOKEN_REGISTRY;
    PortfolioManagerFeedRegistry private immutable FEED_REGISTRY;

    /// @notice 1inch's own operational key for the DAO's protocol fee.
    address public immutable PROTOCOL_ADMIN;
    /// @notice Bleu/Trim's own operational key for their operator fee.
    address public immutable OPERATOR;
    /// @notice 1inch's own operational key for their revenue-share fee -- a separate immutable
    ///         from PROTOCOL_ADMIN so 1inch can use different wallets for each cut if they choose;
    ///         nothing here requires them to be the same.
    address public immutable REVENUE_SHARE_ADMIN;

    /// @notice Treasury and PM_BPS-scaled rate for each of the three cuts carved out of the LP's
    ///         own `feeBps`, indexed by FeeRole. Mutable one slot at a time, only by that slot's
    ///         own admin (see `_adminFor`) via `setFeeTreasury`/`setFeeRateBps` -- no new Router
    ///         deployment needed for any of the three. The three admin addresses above stay
    ///         separate named immutables rather than living in this array, so that security
    ///         property keeps compiler-enforced immutability instead of just convention.
    FeeSlice[3] public fees;

    constructor(
        address aqua,
        address strategyValidator,
        address sequencerUptimeFeed,
        address tokenRegistry,
        address feedRegistry,
        address protocolAdmin,
        address operator,
        address revenueShareAdmin,
        FeeSlice[3] memory initialFees
    ) Fee(aqua) {
        require(
            aqua != address(0) && strategyValidator != address(0) && sequencerUptimeFeed != address(0)
                && tokenRegistry != address(0) && feedRegistry != address(0) && protocolAdmin != address(0)
                && operator != address(0) && revenueShareAdmin != address(0)
                && initialFees[uint256(FeeRole.Protocol)].treasury != address(0)
                && initialFees[uint256(FeeRole.RevenueShare)].treasury != address(0)
                && initialFees[uint256(FeeRole.Operator)].treasury != address(0),
            PortfolioManagerSwapZeroAddressDependency()
        );
        STRATEGY_VALIDATOR = IPortfolioManagerStrategyValidator(strategyValidator);
        SEQUENCER_UPTIME_FEED = AggregatorV3Interface(sequencerUptimeFeed);
        TOKEN_REGISTRY = PortfolioManagerTokenRegistry(tokenRegistry);
        FEED_REGISTRY = PortfolioManagerFeedRegistry(feedRegistry);
        // The validator attests a strategy's compact token/feed indices through its own registry
        // references; this contract prices swaps by resolving the same indices through TOKEN_
        // REGISTRY/FEED_REGISTRY above. Those must be the exact same deployed instances, or an
        // attested strategy's indices mean one thing at attest time and another at swap time.
        require(
            STRATEGY_VALIDATOR.tokenRegistry() == tokenRegistry && STRATEGY_VALIDATOR.feedRegistry() == feedRegistry,
            PortfolioManagerSwapRegistryMismatch()
        );
        PROTOCOL_ADMIN = protocolAdmin;
        OPERATOR = operator;
        REVENUE_SHARE_ADMIN = revenueShareAdmin;
        fees[0] = initialFees[0];
        fees[1] = initialFees[1];
        fees[2] = initialFees[2];
        _requireFeesBelowCap(initialFees);
    }

    /// @dev Which admin controls one FeeRole's slot.
    function _adminFor(FeeRole role) private view returns (address) {
        if (role == FeeRole.Protocol) return PROTOCOL_ADMIN;
        if (role == FeeRole.RevenueShare) return REVENUE_SHARE_ADMIN;
        return OPERATOR;
    }

    /// @dev Shared cap: the three rates must stay below feeBps's PM_BPS budget, or exact-out
    ///      underflows netBps. Called from the constructor and setFeeRateBps.
    function _requireFeesBelowCap(FeeSlice[3] memory candidateFees) private pure {
        uint256 combinedBps = uint256(candidateFees[0].rateBps) + candidateFees[1].rateBps + candidateFees[2].rateBps;
        require(combinedBps < PortfolioManagerArgsCodec.PM_BPS, PortfolioManagerSwapCombinedFeeRateTooHigh(combinedBps));
    }

    /// @notice Lets a FeeRole's own admin redirect its treasury, without a new Router deployment.
    ///         Never affects the other two roles.
    function setFeeTreasury(FeeRole role, address newTreasury) external {
        require(msg.sender == _adminFor(role), PortfolioManagerSwapOnlyFeeAdmin(role));
        require(newTreasury != address(0), PortfolioManagerSwapZeroAddressDependency());
        emit FeeTreasuryUpdated(role, fees[uint256(role)].treasury, newTreasury);
        fees[uint256(role)].treasury = newTreasury;
    }

    /// @notice Lets a FeeRole's own admin change its rate, without a new Router deployment.
    /// @dev Bounded below 100% alone (a fat-fingered-rate sanity check), and below feeBps's
    ///      budget combined with the other two roles' current rates.
    function setFeeRateBps(FeeRole role, uint32 newRateBps) external {
        require(msg.sender == _adminFor(role), PortfolioManagerSwapOnlyFeeAdmin(role));
        require(newRateBps < PortfolioManagerArgsCodec.PM_BPS, PortfolioManagerSwapFeeRateTooHigh(newRateBps));
        FeeSlice[3] memory candidateFees;
        candidateFees[0] = fees[0];
        candidateFees[1] = fees[1];
        candidateFees[2] = fees[2];
        candidateFees[uint256(role)].rateBps = newRateBps;
        _requireFeesBelowCap(candidateFees);
        emit FeeRateUpdated(role, fees[uint256(role)].rateBps, newRateBps);
        fees[uint256(role)].rateBps = newRateBps;
    }

    /// @notice 1inch DAO's treasury for this deployment. Mutable by PROTOCOL_ADMIN.
    function protocolTreasury() external view returns (address) {
        return fees[uint256(FeeRole.Protocol)].treasury;
    }

    /// @notice DAO's share of the LP fee, PM_BPS-scaled (1e9 = 100%). Mutable by PROTOCOL_ADMIN.
    function protocolFeeRateBps() external view returns (uint32) {
        return fees[uint256(FeeRole.Protocol)].rateBps;
    }

    /// @notice Bleu/Trim's own treasury for this deployment. Mutable by OPERATOR.
    function operatorTreasury() external view returns (address) {
        return fees[uint256(FeeRole.Operator)].treasury;
    }

    /// @notice Bleu/Trim's own share of the LP fee, PM_BPS-scaled. Mutable by OPERATOR.
    function operatorFeeRateBps() external view returns (uint32) {
        return fees[uint256(FeeRole.Operator)].rateBps;
    }

    /// @notice 1inch's revenue-share treasury. Mutable by REVENUE_SHARE_ADMIN, tracked separately
    ///         from protocolTreasury even though both currently pay the same address.
    function revenueShareTreasury() external view returns (address) {
        return fees[uint256(FeeRole.RevenueShare)].treasury;
    }

    /// @notice 1inch's revenue-share rate, PM_BPS-scaled, on top of -- not instead of -- the
    ///         protocol fee. Mutable by REVENUE_SHARE_ADMIN.
    function revenueShareRateBps() external view returns (uint32) {
        return fees[uint256(FeeRole.RevenueShare)].rateBps;
    }

    /// @dev Only this contract's own swap-processing code ever legitimately calls these four --
    ///      SwapVM invokes a hook target directly (`target.preTransferIn(...)`), so when an
    ///      order's hook target is this contract's own address, msg.sender inside the hook is
    ///      this contract itself. A direct external call from anyone else is rejected instead of
    ///      silently manipulating another maker's lock state.
    modifier onlySelf() {
        _requireSelf();
        _;
    }

    function _requireSelf() private view {
        require(msg.sender == address(this), PortfolioManagerSwapOnlySelf());
    }

    /// @inheritdoc IMakerHooks
    function preTransferIn(
        address maker,
        address,
        address,
        address,
        uint256,
        uint256,
        bytes32,
        bytes calldata,
        bytes calldata
    ) external onlySelf {
        require(!_crossOrderLocked[maker], PortfolioManagerSwapCrossOrderLocked(maker));
        _crossOrderLocked[maker] = true;
    }

    /// @inheritdoc IMakerHooks
    function postTransferIn(
        address maker,
        address,
        address,
        address,
        uint256,
        uint256,
        bytes32,
        bytes calldata,
        bytes calldata
    ) external onlySelf {
        _crossOrderLocked[maker] = false;
    }

    /// @inheritdoc IMakerHooks
    function preTransferOut(
        address maker,
        address,
        address,
        address,
        uint256,
        uint256,
        bytes32,
        bytes calldata,
        bytes calldata
    ) external onlySelf {
        require(!_crossOrderLocked[maker], PortfolioManagerSwapCrossOrderLocked(maker));
        _crossOrderLocked[maker] = true;
    }

    /// @inheritdoc IMakerHooks
    function postTransferOut(
        address maker,
        address,
        address,
        address,
        uint256,
        uint256,
        bytes32,
        bytes calldata,
        bytes calldata
    ) external onlySelf {
        _crossOrderLocked[maker] = false;
    }

    /// @param args Group configuration, LP fee, and deviation limit encoded by PortfolioManagerArgsCodec.
    /// @dev The opcode table requires a non-view function pointer.
    function _portfolioManagerSwapXd(Context memory ctx, bytes calldata args) internal {
        // Checked before decoding args to skip parse cost when unattested; the flag is
        // monotonic (set once, never unset), so re-checking every swap is intentional, not a
        // missed firstness optimization.
        require(
            STRATEGY_VALIDATOR.buildParamsAttested(ctx.query.orderHash),
            PortfolioManagerSwapBuildParametersNotAttested(ctx.query.orderHash)
        );
        OracleAdapter.requireSequencerUp(SEQUENCER_UPTIME_FEED);

        // Attestation validates these exact argument bytes. Decode them without repeating
        // validation. Bridge feeds (ADR-0017) exist only for the ship-time deviation check --
        // swap pricing always uses each group's own unit, never a bridge -- so this skips
        // decoding them entirely instead of materializing an unused Bridge[] every swap.
        (PortfolioManagerArgsCodec.Group[] memory groups, uint32 feeBps, uint32 maxDeviationBps) =
            PortfolioManagerArgsCodec.decodeTrustedForSwap(args);

        (uint256 groupInIdx, uint256 memberInIdx) = _resolve(groups, ctx.query.tokenIn);
        (uint256 groupOutIdx, uint256 memberOutIdx) = _resolve(groups, ctx.query.tokenOut);
        require(groupInIdx != groupOutIdx, PortfolioManagerSwapSameGroupSwap(groupInIdx));

        // Each traded member's feed is read at most once here, however many times its group
        // valuation and native-unit conversion need its price (BLEUDEV-412): _buildQuote fetches
        // the raw (answer, decimals) for both traded members and reuses it for every rounding
        // direction the rest of this function needs, instead of re-reading the same feed.
        (
            PortfolioManagerPricing.PoolState memory quote,
            OracleAdapter.RawPrice memory rawIn,
            OracleAdapter.RawPrice memory rawOut,
            uint8 tokenInDecimals,
            uint8 tokenOutDecimals,
            uint256 tokenOutWalletBalance
        ) = _buildQuote(groups[groupInIdx], memberInIdx, groups[groupOutIdx], memberOutIdx, ctx.query.maker, feeBps);

        uint256[3] memory amounts;
        if (ctx.query.isExactIn) {
            require(ctx.swap.amountOut == 0, PortfolioManagerSwapRecomputeDetected());
            (ctx.swap.amountOut, amounts) = _priceExactIn(
                quote, rawIn, rawOut, tokenInDecimals, tokenOutDecimals, ctx.swap.amountIn, feeBps, maxDeviationBps
            );
        } else {
            require(ctx.swap.amountIn == 0, PortfolioManagerSwapRecomputeDetected());
            (ctx.swap.amountIn, amounts) = _priceExactOut(
                quote, rawIn, rawOut, tokenInDecimals, tokenOutDecimals, ctx.swap.amountOut, feeBps, maxDeviationBps
            );
        }

        // A group's total value does not guarantee enough units of the output token -- and
        // neither does the wallet balance alone: Aqua's own ledger authorization for this
        // strategy (set at ship() time, independent of the wallet's own balance) is a separate
        // settlement constraint. A computed output that fits the wallet but exceeds the
        // strategy's remaining Aqua allocation can never actually settle. tokenOutWalletBalance
        // was already read while valuing groupOut above -- no second balanceOf call here.
        (uint256 tokenOutLedgerBalance,) =
            _AQUA.rawBalances(ctx.query.maker, address(this), ctx.query.orderHash, ctx.query.tokenOut);
        uint256 tokenOutAvailable =
            tokenOutWalletBalance < tokenOutLedgerBalance ? tokenOutWalletBalance : tokenOutLedgerBalance;
        require(
            ctx.swap.amountOut <= tokenOutAvailable,
            PortfolioManagerSwapInsufficientMemberBalance(ctx.query.tokenOut, ctx.swap.amountOut, tokenOutAvailable)
        );

        // Preserve swap availability when fee collection fails, matching Fee.sol (OpenZeppelin M-09, Theori #10).
        // Quotes skip the transfer. Each cut is pulled independently in FeeRole order (protocol,
        // revenue share, operator) so one recipient's failed pull never blocks the others or the
        // swap; a partially-authorized maker pays the earlier recipients and the rest are skipped,
        // not pro-rated.
        if (!ctx.vm.isStaticContext) {
            for (uint256 i = 0; i < 3; i++) {
                if (amounts[i] == 0) continue;
                address treasury = fees[i].treasury;
                try _AQUA.pull(ctx.query.maker, ctx.query.orderHash, ctx.query.tokenIn, amounts[i], treasury) {
                    ctx.swap.amountNetPulled += amounts[i];
                } catch {
                    emit ProtocolFeeSkipped(ctx.query.orderHash, ctx.query.tokenIn, treasury, amounts[i]);
                }
            }
        }
    }

    /// @dev Fetches each traded member's raw price once and values both groups, reusing that
    ///      single read instead of letting group valuation and native-unit conversion each read
    ///      the same feed under their own rounding (BLEUDEV-412). Split out of
    ///      _portfolioManagerSwapXd to keep that function under the stack-depth limit.
    function _buildQuote(
        PortfolioManagerArgsCodec.Group memory groupIn,
        uint256 memberInIdx,
        PortfolioManagerArgsCodec.Group memory groupOut,
        uint256 memberOutIdx,
        address maker,
        uint32 feeBps
    )
        private
        view
        returns (
            PortfolioManagerPricing.PoolState memory quote,
            OracleAdapter.RawPrice memory rawIn,
            OracleAdapter.RawPrice memory rawOut,
            uint8 tokenInDecimals,
            uint8 tokenOutDecimals,
            uint256 tokenOutWalletBalance
        )
    {
        rawIn = OracleAdapter.fetchRawPrice(_feedOf(groupIn.members[memberInIdx]));
        rawOut = OracleAdapter.fetchRawPrice(_feedOf(groupOut.members[memberOutIdx]));

        uint256 balanceInWad;
        uint256 balanceOutWad;
        (balanceInWad, tokenInDecimals,) = _groupValueWad(groupIn, maker, OracleAdapter.Rounding.Up, memberInIdx, rawIn);
        (balanceOutWad, tokenOutDecimals, tokenOutWalletBalance) =
            _groupValueWad(groupOut, maker, OracleAdapter.Rounding.Down, memberOutIdx, rawOut);

        quote = PortfolioManagerPricing.PoolState({
            balanceIn: balanceInWad,
            balanceOut: balanceOutWad,
            weightIn: groupIn.weight,
            weightOut: groupOut.weight,
            feeWad: FixedPointMath.divDown(feeBps, PortfolioManagerArgsCodec.PM_BPS)
        });
    }

    /// @dev Prices an exact-in trade and enforces the ADR-0016 deviation step cap, from an
    ///      already-built quote and already-fetched traded-member raw prices (BLEUDEV-412) --
    ///      no oracle or balanceOf calls happen in this function.
    function _priceExactIn(
        PortfolioManagerPricing.PoolState memory quote,
        OracleAdapter.RawPrice memory rawIn,
        OracleAdapter.RawPrice memory rawOut,
        uint8 tokenInDecimals,
        uint8 tokenOutDecimals,
        uint256 fullAmountIn,
        uint32 feeBps,
        uint32 maxDeviationBps
    ) private view returns (uint256 amountOut, uint256[3] memory amounts) {
        uint256 tokenInPriceWad = OracleAdapter.roundPrice(rawIn, OracleAdapter.Rounding.Down);
        uint256 tokenOutPriceWad = OracleAdapter.roundPrice(rawOut, OracleAdapter.Rounding.Up);
        uint256 tokenInUnit = FixedPointMath.scaleDown(1, 0, tokenInDecimals);
        uint256 tokenOutUnit = FixedPointMath.scaleDown(1, 0, tokenOutDecimals);

        // Price after all three cuts; the caller keeps the full input for SwapVM settlement.
        uint256 totalFeeAmount;
        for (uint256 i = 0; i < 3; i++) {
            uint32 bps = PortfolioManagerFee.shareBps(feeBps, fees[i].rateBps);
            amounts[i] = _dustSafeShare(fullAmountIn, bps, FEE_BPS);
            totalFeeAmount += amounts[i];
        }
        // _dustSafeShare's per-role floor isn't bounded by fullAmountIn the way a plain
        // mulDivDown sum would be -- reject outright rather than underflow this subtraction.
        require(
            totalFeeAmount < fullAmountIn, PortfolioManagerSwapAmountTooSmallForFeeFloor(fullAmountIn, totalFeeAmount)
        );
        uint256 netAmountIn = fullAmountIn - totalFeeAmount;

        uint256 curveAmountInValueWad = FixedPointMath.mulDivDown(netAmountIn, tokenInPriceWad, tokenInUnit);
        uint256 curveAmountOutValueWad = PortfolioManagerPricing.exactIn(quote, curveAmountInValueWad);
        if (maxDeviationBps != 0) {
            _requireWithinDeviationStep(quote, curveAmountInValueWad, curveAmountOutValueWad, maxDeviationBps);
        }
        amountOut = FixedPointMath.mulDivDown(curveAmountOutValueWad, tokenOutUnit, tokenOutPriceWad);
    }

    /// @dev Prices an exact-out trade and enforces the ADR-0016 deviation step cap. See
    ///      _priceExactIn's doc comment for why this takes a pre-built quote and pre-fetched
    ///      raw prices instead of fetching its own.
    function _priceExactOut(
        PortfolioManagerPricing.PoolState memory quote,
        OracleAdapter.RawPrice memory rawIn,
        OracleAdapter.RawPrice memory rawOut,
        uint8 tokenInDecimals,
        uint8 tokenOutDecimals,
        uint256 amountOut,
        uint32 feeBps,
        uint32 maxDeviationBps
    ) private view returns (uint256 amountIn, uint256[3] memory amounts) {
        uint256 tokenInPriceWad = OracleAdapter.roundPrice(rawIn, OracleAdapter.Rounding.Down);
        uint256 tokenOutPriceWad = OracleAdapter.roundPrice(rawOut, OracleAdapter.Rounding.Up);
        uint256 tokenInUnit = FixedPointMath.scaleDown(1, 0, tokenInDecimals);
        uint256 tokenOutUnit = FixedPointMath.scaleDown(1, 0, tokenOutDecimals);

        // The curve includes the LP fee. Add all three independent cuts to its required input.
        uint256 curveAmountOutValueWad = FixedPointMath.mulDivUp(amountOut, tokenOutPriceWad, tokenOutUnit);
        uint256 curveAmountInValueWad = PortfolioManagerPricing.exactOut(quote, curveAmountOutValueWad);
        if (maxDeviationBps != 0) {
            _requireWithinDeviationStep(quote, curveAmountInValueWad, curveAmountOutValueWad, maxDeviationBps);
        }
        uint256 cleanAmountIn = FixedPointMath.mulDivUp(curveAmountInValueWad, tokenInUnit, tokenInPriceWad);

        uint32[3] memory bpsPerRole;
        uint256 totalBps;
        for (uint256 i = 0; i < 3; i++) {
            bpsPerRole[i] = PortfolioManagerFee.shareBps(feeBps, fees[i].rateBps);
            totalBps += bpsPerRole[i];
        }
        uint256 netBps = FEE_BPS - totalBps;

        uint256 totalFeeAmount;
        for (uint256 i = 0; i < 3; i++) {
            amounts[i] = _dustSafeShare(cleanAmountIn, bpsPerRole[i], netBps);
            totalFeeAmount += amounts[i];
        }
        amountIn = cleanAmountIn + totalFeeAmount;
    }

    /// @dev Plain `mulDivDown` floors a positive-rate role's cut to zero on a small enough
    ///      `amount`. Rounds up to 1 instead, but only when `bps` is actually positive -- a role
    ///      at 0% (e.g. the operator fee at launch) must still pay exactly zero.
    function _dustSafeShare(uint256 amount, uint32 bps, uint256 denominator) private pure returns (uint256 share) {
        share = FixedPointMath.mulDivDown(amount, bps, denominator);
        if (share == 0 && bps > 0 && amount > 0) share = 1;
    }

    /// @dev ADR-0016: caps how far this trade itself moves the pair, not the pair's starting
    ///      deviation -- a trade that already passed the curve (so curveAmountOutValueWad <
    ///      quote.balanceOut, per PortfolioManagerPricing's own invariant) can't push spotPrice
    ///      more than maxDeviationBps away from where it started, in either direction. Split out
    ///      from _portfolioManagerSwapXd, and recomputes spBefore here instead of taking it as a
    ///      param, to keep that function under the stack-depth limit.
    /// @dev `stepBps` scales by `spBefore`, not a fixed WAD, so it reads the move's size relative
    ///      to where the pair started -- scale-invariant across numeraires. See docs/PRICING.md's
    ///      Deviation checks section for why a fixed-WAD scale isn't.
    function _requireWithinDeviationStep(
        PortfolioManagerPricing.PoolState memory quote,
        uint256 curveAmountInValueWad,
        uint256 curveAmountOutValueWad,
        uint32 maxDeviationBps
    ) private pure {
        uint256 spBefore = PortfolioManagerPricing.spotPrice(quote);
        // A relative step is undefined against a zero baseline -- treat it as the maximum
        // possible deviation (always rejected) instead of dividing by zero below.
        require(spBefore > 0, PortfolioManagerSwapExcessivePriceDeviation(spBefore, maxDeviationBps));
        PortfolioManagerPricing.PoolState memory postQuote = PortfolioManagerPricing.PoolState({
            balanceIn: quote.balanceIn + curveAmountInValueWad,
            balanceOut: quote.balanceOut - curveAmountOutValueWad,
            weightIn: quote.weightIn,
            weightOut: quote.weightOut,
            feeWad: quote.feeWad
        });
        uint256 spAfter = PortfolioManagerPricing.spotPrice(postQuote);
        uint256 delta = spAfter > spBefore ? spAfter - spBefore : spBefore - spAfter;
        uint256 stepBps = FixedPointMath.mulDivDown(delta, PortfolioManagerArgsCodec.PM_BPS, spBefore);
        require(stepBps <= maxDeviationBps, PortfolioManagerSwapExcessivePriceDeviation(spAfter, maxDeviationBps));
    }

    /// @dev Aqua's token list can differ from the encoded PM universe. Enforce membership here
    ///      too. Resolves `token` to its registry index once (one external call), then scans
    ///      members comparing indices directly -- cheaper than resolving every candidate
    ///      member's own tokenIndex just to find the match.
    function _resolve(PortfolioManagerArgsCodec.Group[] memory groups, address token)
        private
        view
        returns (uint256 groupIdx, uint256 memberIdx)
    {
        uint16 tokenIndex = TOKEN_REGISTRY.indexOf(token);
        for (uint256 i = 0; i < groups.length; i++) {
            PortfolioManagerArgsCodec.Member[] memory members = groups[i].members;
            for (uint256 j = 0; j < members.length; j++) {
                if (members[j].tokenIndex == tokenIndex) return (i, j);
            }
        }
        revert PortfolioManagerSwapTokenNotDeclared(token);
    }

    function _feedOf(PortfolioManagerArgsCodec.Member memory member)
        private
        view
        returns (OracleAdapter.PriceFeed memory)
    {
        (address feed, uint32 maxStaleness) = FEED_REGISTRY.feedAt(member.feedIndex);
        return OracleAdapter.PriceFeed({feed: AggregatorV3Interface(feed), maxStaleness: maxStaleness});
    }

    /// @dev Values every member through OracleAdapter, including single-token groups, except
    ///      this group's own numeraire member if any (BLEUDEV-412/ADR-0017). Reuses `tradedMemberRaw`
    ///      for the member at `tradedMemberIdx` instead of fetching its feed again, and returns
    ///      that member's decimals and native balance alongside the group total so the caller
    ///      doesn't have to look either up a second time.
    /// @dev The token registry is permissionless, so `token` below can be a
    ///      malicious contract. Its `balanceOf()`/`decimals()` cannot reenter this router with any
    ///      state-changing call: both are invoked through `IERC20`/`IERC20Metadata`, interfaces
    ///      that declare them `view`, so Solidity compiles these two calls as `STATICCALL` --
    ///      and the EVM itself (not just Solidity) propagates that read-only context to every call
    ///      the token's own code makes in turn, with no bypass available to the callee (not even
    ///      via inline assembly). Confirmed empirically for `balanceOf()`, not assumed: see
    ///      test/PortfolioManagerSwapReentrancyGuard.t.sol, which has a malicious member token
    ///      attempt exactly this and shows it revert with `StateChangeDuringStaticCall` -- the
    ///      same STATICCALL-propagation mechanism protects `decimals()` identically, since both
    ///      calls go through an interface that declares the function `view`.
    function _groupValueWad(
        PortfolioManagerArgsCodec.Group memory group,
        address maker,
        OracleAdapter.Rounding rounding,
        uint256 tradedMemberIdx,
        OracleAdapter.RawPrice memory tradedMemberRaw
    ) private view returns (uint256 totalValueWad, uint8 tradedMemberDecimals, uint256 tradedMemberBalance) {
        uint256 n = group.members.length;
        address[] memory tokens = new address[](n);
        uint256[] memory balances = new uint256[](n);
        OracleAdapter.PriceFeed[] memory feeds = new OracleAdapter.PriceFeed[](n);
        for (uint256 i = 0; i < n; i++) {
            PortfolioManagerArgsCodec.Member memory m = group.members[i];
            address token = TOKEN_REGISTRY.tokenAt(m.tokenIndex);
            tokens[i] = token;
            balances[i] = IERC20(token).balanceOf(maker);
            feeds[i] = _feedOf(m);
        }
        (totalValueWad, tradedMemberDecimals) = OracleAdapter.groupValueWadWithOverride(
            tokens, balances, feeds, rounding, tradedMemberIdx, tradedMemberRaw
        );
        tradedMemberBalance = balances[tradedMemberIdx];
    }
}
