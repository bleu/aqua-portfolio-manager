// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {Safe} from "safe-smart-account/contracts/Safe.sol";
import {Enum} from "safe-smart-account/contracts/libraries/Enum.sol";
import {MultiSendCallOnly} from "safe-smart-account/contracts/libraries/MultiSendCallOnly.sol";
import {TokenMock} from "@1inch/solidity-utils/contracts/mocks/TokenMock.sol";
import {ISwapVM} from "swap-vm/interfaces/ISwapVM.sol";
import {MakerTraitsLib} from "swap-vm/libs/MakerTraits.sol";
import {TakerTraitsLib} from "swap-vm/libs/TakerTraits.sol";
import {Controls} from "swap-vm/instructions/Controls.sol";
import {Aqua} from "aqua/Aqua.sol";

import {AquaE2EBase} from "./base/AquaE2EBase.t.sol";
import {PortfolioManagerRouter} from "../../src/PortfolioManagerRouter.sol";
import {PortfolioManagerArgsCodec} from "../../src/utils/PortfolioManagerArgsCodec.sol";
import {PortfolioManagerProgramBuilder} from "../../src/utils/PortfolioManagerProgramBuilder.sol";
import {GatedPortfolioManagerProgramBuilder} from "../../src/utils/GatedPortfolioManagerProgramBuilder.sol";
import {PortfolioManagerStrategyValidator} from "../../src/PortfolioManagerStrategyValidator.sol";
import {PortfolioManagerTokenRegistry} from "../../src/utils/PortfolioManagerTokenRegistry.sol";
import {PortfolioManagerFeedRegistry} from "../../src/utils/PortfolioManagerFeedRegistry.sol";
import {IPortfolioManagerSwap} from "../../src/interfaces/IPortfolioManagerSwap.sol";
import {Arbitrageur} from "../../src/Arbitrageur.sol";
import {IArbitrageur} from "../../src/interfaces/IArbitrageur.sol";

/// @dev Stands in for whatever real DEX route Fynd would have found to convert the curve's
///      `tokenOut` proceeds back into `tokenIn` -- pulls `amountIn` of `tokenIn` via the
///      allowance `Arbitrageur` grants it, sends back a configurable `amountOut` of `tokenOut`.
///      Its own balance of `tokenOut` must be pre-funded by the test (`deal`), same as the real
///      market would need to actually hold the liquidity Fynd's route claims to use.
contract MockFyndRouter {
    using SafeERC20 for IERC20;

    function swap(IERC20 tokenIn, IERC20 tokenOut, uint256 amountIn, uint256 amountOut) external {
        tokenIn.safeTransferFrom(msg.sender, address(this), amountIn);
        tokenOut.safeTransfer(msg.sender, amountOut);
    }
}

/// @notice Real-fork proof that `Arbitrageur.executeFlashArbitrage` genuinely borrows, trades,
/// and repays within one transaction against a real, shipped PM strategy and the real Uniswap V4
/// PoolManager (`0x4985...52b2b`, same canonical address as every EVM chain Uniswap V4 is
/// deployed to, already live on this Base fork -- no mock needed for the manager itself).
/// `MockFyndRouter` above stands in for the real DEX route Fynd would find for the return leg,
/// since hitting live DEX liquidity deterministically from a test isn't practical. Access-control
/// reverts (`onlyOwner`, `unlockCallback` manager-only) are covered separately in
/// `test/Arbitrageur.t.sol` (no fork needed there) -- same split `ArbitrageurE2E.t.sol` uses.
contract ArbitrageurFlashE2ETest is AquaE2EBase {
    /// @dev Real Uniswap V4 PoolManager -- same address on every EVM chain it's deployed to, Base
    ///      included: https://basescan.org/address/0x498581ff718922c3f8e6a244956af099b2652b2b
    address internal constant POOL_MANAGER_BASE = 0x498581fF718922c3f8e6A244956aF099B2652b2b;

    address internal constant WETH_BASE = 0x4200000000000000000000000000000000000006;
    /// @dev WBTC on Base — https://basescan.org/token/0x1cea84203673764244e05693e42e6ace62be9ba5
    address internal constant WBTC_BASE = 0x1ceA84203673764244E05693e42E6Ace62bE9BA5;
    /// @dev USDT on Base — https://basescan.org/token/0xfde4c96c8593536e31f229ea8f37b2ada2699bb2
    address internal constant USDT_BASE = 0xfde4C96c8593536E31F229EA8f37b2ADa2699bb2;
    /// @dev USDC on Base — https://basescan.org/token/0x833589fcd6edb6e08f4c7c32d4f71b54bda02913
    address internal constant USDC_BASE = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    /// @dev Both DAO and Trim launch at the same rate, 1/6 (~16.67%), per the business decision
    ///      recorded on BLEUDEV-457.
    uint32 internal constant FEE_RATE_BPS = 166_666_667;
    address internal constant PROTOCOL_TREASURY_TEST = address(0xDA0);
    address internal constant OPERATOR_TREASURY_TEST = address(0x7121);
    address internal constant OPERATOR_TEST = address(0x7120);
    address internal constant REVENUE_SHARE_ADMIN_TEST = address(0x7122);
    address internal constant REVENUE_SHARE_TREASURY_TEST = address(0xDA2);
    address internal constant PROTOCOL_ADMIN_TEST = address(0x7123);
    uint32 internal constant REVENUE_SHARE_RATE_BPS_TEST = 16_666_667;

    /// @dev Indexed to match IPortfolioManagerSwap.FeeRole: Protocol, RevenueShare, Operator.
    function _initialFees() internal pure returns (IPortfolioManagerSwap.FeeSlice[3] memory fees) {
        fees[uint256(IPortfolioManagerSwap.FeeRole.Protocol)] =
            IPortfolioManagerSwap.FeeSlice({treasury: PROTOCOL_TREASURY_TEST, rateBps: FEE_RATE_BPS});
        fees[uint256(IPortfolioManagerSwap.FeeRole.RevenueShare)] = IPortfolioManagerSwap.FeeSlice({
            treasury: REVENUE_SHARE_TREASURY_TEST, rateBps: REVENUE_SHARE_RATE_BPS_TEST
        });
        fees[uint256(IPortfolioManagerSwap.FeeRole.Operator)] =
            IPortfolioManagerSwap.FeeSlice({treasury: OPERATOR_TREASURY_TEST, rateBps: FEE_RATE_BPS});
    }

    /// @dev Chainlink ETH/USD on Base — https://basescan.org/address/0x71041dddad3595f9ced3dccfbe3d1f4b0a16bb70
    address internal constant ETH_USD_FEED_BASE = 0x71041dddad3595F9CEd3DcCFBe3D1F4b0a16Bb70;
    /// @dev Chainlink BTC/USD on Base — https://basescan.org/address/0x64c911996d3c6ac71f9b455b1e8e7266bcbd848f
    address internal constant BTC_USD_FEED_BASE = 0x64c911996D3c6aC71f9b455B1E8E7266BcbD848F;
    /// @dev Chainlink USDT/USD on Base — https://basescan.org/address/0xf19d560eb8d2adf07bd6d13ed03e1d11215721f9
    address internal constant USDT_USD_FEED_BASE = 0xf19d560eB8d2ADf07BD6D13ed03e1D11215721F9;
    /// @dev Chainlink USDC/USD on Base — https://basescan.org/address/0x7e860098f58bbfc8648a4311b374b1d669a2bc6b
    address internal constant USDC_USD_FEED_BASE = 0x7e860098F58bBFC8648a4311b374B1D669a2bc6B;

    uint256 internal constant GROUP_WEIGHT = 0.5e18;

    uint256 internal constant WETH_FUNDING = 20e18;
    uint256 internal constant WBTC_FUNDING = 1e8;
    uint256 internal constant USDT_FUNDING = 30_000e6;
    uint256 internal constant USDC_FUNDING = 30_000e6;

    uint256 private constant OWNER_KEY = 0xA12BEE;

    /// @dev Real Chainlink Base heartbeats, confirmed on-chain (BLEUDEV-412/ADR-0018 and
    ///      packages/addresses/base-mainnet-feeds.json): WETH's feed updates every 1200s;
    ///      BTC_USD_FEED_BASE here is the generic BTC/USD feed (not the WBTC-specific one in
    ///      that file), whose own observed round-to-round gaps stay well under 1200s, so the
    ///      same bound applies safely. Stablecoin feeds (USDT, USDC) almost never move enough
    ///      to trigger an early update, so they wait out their full 86400s heartbeat round
    ///      after round in practice.
    uint32 internal constant MAJOR_MAX_STALENESS = 1200;
    uint32 internal constant STABLE_MAX_STALENESS = 86400;

    PortfolioManagerRouter internal router;
    PortfolioManagerStrategyValidator internal strategyValidator;
    PortfolioManagerTokenRegistry internal tokenRegistry;
    PortfolioManagerFeedRegistry internal feedRegistry;
    MultiSendCallOnly internal multiSendCallOnly;
    Safe internal pmSafe;
    Arbitrageur internal arbitrageur;
    MockFyndRouter internal fyndRouter;
    address internal arbitrageurOwner;

    IERC20 internal weth;
    IERC20 internal wbtc;
    IERC20 internal usdt;
    IERC20 internal usdc;

    /// @dev groups[0] = {USDT, USDC}, groups[1] = {WBTC, WETH} -- the two-group basket this
    ///      feature is built for.
    PortfolioManagerArgsCodec.Group[] internal groups;

    /// @dev Stands in for 1inch's real per-chain resolver KYC credential (`KycNFT`/`RES`) --
    ///      `Controls._onlyTxOriginTokenBalanceNonZero` only calls `balanceOf(tx.origin)`, so any
    ///      ERC20-shaped mock is faithful (same interface call as the real ERC721 credential).
    TokenMock internal resolverKycToken;

    function setUp() public override {
        super.setUp();

        tokenRegistry = new PortfolioManagerTokenRegistry();
        feedRegistry = new PortfolioManagerFeedRegistry(address(this));
        strategyValidator = new PortfolioManagerStrategyValidator(
            SEQUENCER_UPTIME_FEED_MAINNET, address(tokenRegistry), address(feedRegistry)
        );
        router = new PortfolioManagerRouter(
            address(aqua),
            WETH_BASE,
            deployer,
            "AquaPortfolioManager",
            "1",
            address(strategyValidator),
            SEQUENCER_UPTIME_FEED_MAINNET,
            address(tokenRegistry),
            address(feedRegistry),
            PROTOCOL_ADMIN_TEST,
            OPERATOR_TEST,
            REVENUE_SHARE_ADMIN_TEST,
            _initialFees()
        );
        multiSendCallOnly = new MultiSendCallOnly();
        pmSafe = _newSafe(3); // distinct salt nonce from the other E2E fixtures' Safes

        weth = IERC20(WETH_BASE);
        wbtc = IERC20(WBTC_BASE);
        usdt = IERC20(USDT_BASE);
        usdc = IERC20(USDC_BASE);

        arbitrageurOwner = vm.addr(OWNER_KEY);
        arbitrageur = new Arbitrageur(address(router), POOL_MANAGER_BASE, arbitrageurOwner);
        fyndRouter = new MockFyndRouter();
        resolverKycToken = new TokenMock("Aqua Resolver", "RES");

        PortfolioManagerArgsCodec.Member[] memory stables = new PortfolioManagerArgsCodec.Member[](2);
        stables[0] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(usdt)),
            feedIndex: feedRegistry.register(USDT_USD_FEED_BASE, STABLE_MAX_STALENESS)
        });
        stables[1] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(usdc)),
            feedIndex: feedRegistry.register(USDC_USD_FEED_BASE, STABLE_MAX_STALENESS)
        });
        groups.push(PortfolioManagerArgsCodec.Group({weight: GROUP_WEIGHT, members: stables}));

        PortfolioManagerArgsCodec.Member[] memory majors = new PortfolioManagerArgsCodec.Member[](2);
        majors[0] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(wbtc)),
            feedIndex: feedRegistry.register(BTC_USD_FEED_BASE, MAJOR_MAX_STALENESS)
        });
        majors[1] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(weth)),
            feedIndex: feedRegistry.register(ETH_USD_FEED_BASE, MAJOR_MAX_STALENESS)
        });
        groups.push(PortfolioManagerArgsCodec.Group({weight: GROUP_WEIGHT, members: majors}));
    }

    // ===== Helpers =====

    function _buildOrder(uint32 lpFeeBps) internal view returns (ISwapVM.Order memory) {
        bytes memory program = PortfolioManagerProgramBuilder.build(groups, lpFeeBps);
        return MakerTraitsLib.build(
            MakerTraitsLib.Args({
                maker: address(pmSafe),
                shouldUnwrapWeth: false,
                useAquaInsteadOfSignature: true,
                allowZeroAmountIn: false,
                receiver: address(0),
                hasPreTransferInHook: false,
                hasPostTransferInHook: false,
                hasPreTransferOutHook: false,
                hasPostTransferOutHook: false,
                preTransferInTarget: address(0),
                preTransferInData: "",
                postTransferInTarget: address(0),
                postTransferInData: "",
                preTransferOutTarget: address(0),
                preTransferOutData: "",
                postTransferOutTarget: address(0),
                postTransferOutData: "",
                program: program
            })
        );
    }

    /// @dev Same as `_buildOrder`, but the strategy carries the resolver KYC gate (ADR-0015):
    ///      only a `tx.origin` holding `resolverKycToken` can trade against it. Proves the
    ///      arbitrageur -- as the actual resolver/taker role the gate exists to protect -- works
    ///      correctly against a strategy that requires it, not just an ungated one.
    function _buildGatedOrder(uint32 lpFeeBps) internal view returns (ISwapVM.Order memory) {
        bytes memory program = GatedPortfolioManagerProgramBuilder.build(groups, lpFeeBps, address(resolverKycToken));
        return MakerTraitsLib.build(
            MakerTraitsLib.Args({
                maker: address(pmSafe),
                shouldUnwrapWeth: false,
                useAquaInsteadOfSignature: true,
                allowZeroAmountIn: false,
                receiver: address(0),
                hasPreTransferInHook: false,
                hasPostTransferInHook: false,
                hasPreTransferOutHook: false,
                hasPostTransferOutHook: false,
                preTransferInTarget: address(0),
                preTransferInData: "",
                postTransferInTarget: address(0),
                postTransferInData: "",
                preTransferOutTarget: address(0),
                preTransferOutData: "",
                postTransferOutTarget: address(0),
                postTransferOutData: "",
                program: program
            })
        );
    }

    /// @dev Same batched-multisend ship pattern `PortfolioManagerMultiTokenBasketE2E.t.sol` uses.
    function _shipOnly(ISwapVM.Order memory order) internal {
        address[] memory tokens = new address[](4);
        tokens[0] = address(usdt);
        tokens[1] = address(usdc);
        tokens[2] = address(wbtc);
        tokens[3] = address(weth);

        deal(address(usdt), address(pmSafe), USDT_FUNDING);
        deal(address(usdc), address(pmSafe), USDC_FUNDING);
        deal(address(wbtc), address(pmSafe), WBTC_FUNDING);
        deal(address(weth), address(pmSafe), WETH_FUNDING);

        uint256[] memory amounts = new uint256[](4);
        for (uint256 i = 0; i < 4; i++) {
            amounts[i] = IERC20(tokens[i]).balanceOf(address(pmSafe));
        }

        vm.startPrank(address(pmSafe));
        for (uint256 i = 0; i < 4; i++) {
            IERC20(tokens[i]).approve(address(aqua), type(uint256).max);
        }
        vm.stopPrank();

        bytes memory attestData =
            abi.encodeCall(PortfolioManagerStrategyValidator.attestBuildParameters, (order, tokens, new string[](0)));
        bytes memory shipData = abi.encodeCall(Aqua.ship, (address(router), abi.encode(order), tokens, amounts));

        bytes memory batch = abi.encodePacked(
            _encodeMultiSendTx(address(strategyValidator), attestData), _encodeMultiSendTx(address(aqua), shipData)
        );
        bytes memory multiSendData = abi.encodeCall(MultiSendCallOnly.multiSend, (batch));

        vm.prank(deployer);
        bool ok = pmSafe.execTransaction(
            address(multiSendCallOnly),
            0,
            multiSendData,
            Enum.Operation.DelegateCall,
            0,
            0,
            0,
            address(0),
            payable(address(0)),
            _selfApprovedSignature()
        );
        require(ok, "ship through PM Safe failed");
    }

    function _encodeMultiSendTx(address to, bytes memory data) internal pure returns (bytes memory) {
        return abi.encodePacked(uint8(0), to, uint256(0), data.length, data);
    }

    /// @dev Overwrites the real PoolManager's balance of `token` directly, isolating "does our
    ///      contract's flash-loan logic work" from "does Uniswap V4's Base deployment happen to
    ///      hold enough of this token across its pools at whatever block this fork lands on" --
    ///      `take` just transfers out of the manager's own balance (see `PoolManager.sol::take`),
    ///      so this is a faithful stand-in for real pool liquidity, not a mechanism bypass.
    function _ensurePoolManagerLiquidity(IERC20 token, uint256 amount) internal {
        deal(address(token), POOL_MANAGER_BASE, amount);
    }

    /// @dev Shared by every test below: ships the strategy, quotes the real curve for `amountIn`
    ///      USDT -> WBTC, and funds the manager so the flash loan itself is never the bottleneck
    ///      -- each test only supplies what it's actually varying (see `_flashParams`).
    function _setUpFlashArb(uint256 amountIn) internal returns (ISwapVM.Order memory order, uint256 quotedOut) {
        order = _buildOrder(5_000_000);
        _shipOnly(order);
        quotedOut = arbitrageur.quoteExactIn(order, address(usdt), address(wbtc), amountIn);
        assertGt(quotedOut, 0, "curve quote must be non-zero for a funded, shipped strategy");
        _ensurePoolManagerLiquidity(usdt, amountIn * 10);
    }

    /// @dev Same as `_setUpFlashArb`, for a resolver-KYC-gated strategy (`_buildGatedOrder`).
    ///      `runLoop` executes every instruction in the program for a `quote()` call exactly like
    ///      it does for a real `swap()` -- so `quoteExactIn` on a gated strategy reverts too
    ///      unless `tx.origin` holds the credential (discovered running this test: the original
    ///      assumption here, that a `view` call sidesteps the gate, was wrong). `quotingOrigin`
    ///      is pranked for this call the same way the real bot would need to: `eth_call`ing with
    ///      `from` set to its own resolver EOA, since that's the identity it intends to trade as.
    ///      Split from the quote step itself (`_shipGatedOrder` below) so a test that expects the
    ///      quote call to revert can arm `vm.expectRevert` immediately before it -- `expectRevert`
    ///      attaches to the very next call, and shipping alone makes several real external calls
    ///      (deal, approve, `execTransaction`) that would otherwise be the ones it catches.
    function _setUpGatedFlashArb(uint256 amountIn, address quotingOrigin)
        internal
        returns (ISwapVM.Order memory order, uint256 quotedOut)
    {
        order = _shipGatedOrder();
        vm.prank(quotingOrigin, quotingOrigin);
        quotedOut = arbitrageur.quoteExactIn(order, address(usdt), address(wbtc), amountIn);
        assertGt(quotedOut, 0, "curve quote must be non-zero for a funded, shipped gated strategy");
        _ensurePoolManagerLiquidity(usdt, amountIn * 10);
    }

    function _shipGatedOrder() internal returns (ISwapVM.Order memory order) {
        order = _buildGatedOrder(5_000_000);
        _shipOnly(order);
    }

    /// @dev Funds the mock Fynd router with `fyndReturnAmount` USDT and builds the params for a
    ///      trade where it pulls `fyndPulledAmount` of the curve's WBTC payout in exchange.
    ///      `minCurveAmountOut` is a separate input (not derived from `_setUpFlashArb`'s own
    ///      `quotedOut`) specifically so tests can set an unreachable threshold and exercise the
    ///      curve leg's own slippage revert.
    function _flashParams(
        ISwapVM.Order memory order,
        uint256 amountIn,
        uint256 minCurveAmountOut,
        uint256 fyndPulledAmount,
        uint256 fyndReturnAmount
    ) internal returns (IArbitrageur.FlashArbParams memory) {
        return _flashParams(order, amountIn, minCurveAmountOut, fyndPulledAmount, fyndReturnAmount, 0);
    }

    /// @dev Same as the 5-arg overload above, with an explicit `minProfit` floor for tests that
    ///      exercise `ArbitrageurProfitBelowMinimum` specifically.
    function _flashParams(
        ISwapVM.Order memory order,
        uint256 amountIn,
        uint256 minCurveAmountOut,
        uint256 fyndPulledAmount,
        uint256 fyndReturnAmount,
        uint256 minProfit
    ) internal returns (IArbitrageur.FlashArbParams memory) {
        deal(address(usdt), address(fyndRouter), fyndReturnAmount);
        return IArbitrageur.FlashArbParams({
            order: order,
            tokenIn: address(usdt),
            tokenOut: address(wbtc),
            amountIn: amountIn,
            minCurveAmountOut: minCurveAmountOut,
            fyndTarget: address(fyndRouter),
            fyndSpender: address(fyndRouter),
            fyndCalldata: abi.encodeCall(MockFyndRouter.swap, (wbtc, usdt, fyndPulledAmount, fyndReturnAmount)),
            deadline: uint40(block.timestamp + 60),
            minProfit: minProfit
        });
    }

    // ===== Tests =====

    function test_FlashArbitrageRepaysLoanAndKeepsProfit() public {
        uint256 amountIn = 1_000e6; // 1,000 USDT
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        // The mock Fynd route returns 5% more USDT than the flash loan owes -- the "arbitrage
        // profit" this test is proving actually lands on the contract, sweepable by the owner.
        uint256 owed = amountIn; // Uniswap V4 flash loans have no fee at all
        uint256 fyndReturnAmount = (owed * 105) / 100;
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, quotedOut, quotedOut, fyndReturnAmount);

        vm.prank(arbitrageurOwner);
        arbitrageur.executeFlashArbitrage(params);

        uint256 expectedProfit = fyndReturnAmount - owed;
        assertEq(usdt.balanceOf(address(arbitrageur)), expectedProfit, "profit must remain on the contract");

        vm.prank(arbitrageurOwner);
        arbitrageur.sweep(address(usdt), expectedProfit, arbitrageurOwner);
        assertEq(usdt.balanceOf(arbitrageurOwner), expectedProfit, "owner must be able to sweep the profit out");
    }

    /// @dev Nothing previously bound the submitted transaction to the off-chain profitability
    ///      check's own floor, so a stale or buggy check could submit a trade that only broke
    ///      even or lost money net of gas. `minProfit` above the real 5% profit must
    ///      revert instead of settling for less than the caller actually required.
    function test_FlashArbitrageRevertsWhenProfitBelowMinProfit() public {
        uint256 amountIn = 1_000e6;
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        uint256 owed = amountIn;
        uint256 fyndReturnAmount = (owed * 105) / 100; // same 5% profit as the happy-path test
        uint256 actualProfit = fyndReturnAmount - owed;
        uint256 minProfit = actualProfit + 1; // just out of reach
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, quotedOut, quotedOut, fyndReturnAmount, minProfit);

        vm.prank(arbitrageurOwner);
        vm.expectRevert(
            abi.encodeWithSelector(IArbitrageur.ArbitrageurProfitBelowMinimum.selector, minProfit, actualProfit)
        );
        arbitrageur.executeFlashArbitrage(params);
    }

    function test_FlashArbitrageRevertsWhenFyndRouteReturnsInsufficientRepayment() public {
        uint256 amountIn = 1_000e6;
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        // The mock Fynd route returns less than what's owed -- the flash loan, and with it the
        // whole transaction including the already-settled curve trade, must revert atomically.
        uint256 owed = amountIn;
        uint256 fyndReturnAmount = owed - 1;
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, quotedOut, quotedOut, fyndReturnAmount);

        vm.prank(arbitrageurOwner);
        vm.expectRevert(
            abi.encodeWithSelector(IArbitrageur.ArbitrageurInsufficientRepayment.selector, owed, fyndReturnAmount)
        );
        arbitrageur.executeFlashArbitrage(params);
    }

    /// @notice The off-chain-built Fynd calldata isn't guaranteed to spend every unit of the
    /// curve's actual payout (e.g. it was sized off a slightly stale quote) -- this pulls only
    /// part of the approved `wbtc`, leaving the rest on the contract. The approval to `fyndSpender`
    /// must still end at zero rather than surviving as a standing, unbounded allowance.
    function test_FlashArbitrageResetsFyndApprovalEvenWhenNotFullySpent() public {
        uint256 amountIn = 1_000e6;
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        uint256 fyndPulledAmount = quotedOut / 2; // only spends half the approved curve payout
        uint256 fyndReturnAmount = (amountIn * 105) / 100;
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, quotedOut, fyndPulledAmount, fyndReturnAmount);

        vm.prank(arbitrageurOwner);
        arbitrageur.executeFlashArbitrage(params);

        assertEq(wbtc.allowance(address(arbitrageur), address(fyndRouter)), 0, "leftover wbtc allowance must be reset");
        assertEq(wbtc.balanceOf(address(arbitrageur)), quotedOut - fyndPulledAmount, "unspent wbtc remains on contract");
    }

    /// @notice An exact-in curve trade against this codebase's own PortfolioManagerRouter always
    ///         pulls the full approved amountIn today, so this real-fork flow can't force a
    ///         genuine partial-pull the way MockFyndRouter above does on purpose -- the reset is
    ///         unconditional either way, so pinning the post-condition on a real successful trade
    ///         still proves the invariant: no approval to ROUTER ever survives `unlockCallback`.
    function test_FlashArbitrageResetsRouterApprovalAfterCurveSwap() public {
        uint256 amountIn = 1_000e6;
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        uint256 fyndReturnAmount = (amountIn * 105) / 100;
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, quotedOut, quotedOut, fyndReturnAmount);

        vm.prank(arbitrageurOwner);
        arbitrageur.executeFlashArbitrage(params);

        assertEq(usdt.allowance(address(arbitrageur), address(router)), 0, "leftover ROUTER allowance must be reset");
    }

    /// @notice Proves the repayment check reads this trade's own gain, not the contract's
    /// absolute tokenIn balance -- a prior flash arbitrage's unswept profit sitting on the
    /// contract must not be able to paper over a losing current trade.
    function test_FlashArbitrageRevertsOnInsufficientRepaymentEvenWithStaleProfitOnContract() public {
        uint256 amountIn = 1_000e6;
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        // Leftover profit from some earlier flash arbitrage -- large enough that, combined with
        // this trade's own (insufficient) return, the contract's absolute tokenIn balance would
        // clear `owed`. The fix must still see through this and revert.
        uint256 staleProfit = 10_000e6;
        deal(address(usdt), address(arbitrageur), staleProfit);

        uint256 owed = amountIn;
        uint256 fyndReturnAmount = owed - 1;
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, quotedOut, quotedOut, fyndReturnAmount);

        assertGt(staleProfit + fyndReturnAmount, owed, "stale profit must be large enough to mask the shortfall");

        vm.prank(arbitrageurOwner);
        vm.expectRevert(
            abi.encodeWithSelector(IArbitrageur.ArbitrageurInsufficientRepayment.selector, owed, fyndReturnAmount)
        );
        arbitrageur.executeFlashArbitrage(params);
    }

    /// @notice The curve leg inside `unlockCallback` carries its own slippage floor
    /// (`minCurveAmountOut`, enforced by `TakerTraitsLib.validate` the same way the router
    /// enforces it for every other taker) -- proves it actually reverts the whole flash
    /// arbitrage, not just that the field exists on `FlashArbParams`.
    function test_FlashArbitrageRevertsWhenCurveSlippageFloorNotMet() public {
        uint256 amountIn = 1_000e6;
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        // One wei above what the curve can actually pay out for this amountIn at this block --
        // unreachable by construction, so the curve leg itself must revert before ever reaching
        // the Fynd call or the repayment check.
        uint256 unreachableMinCurveAmountOut = quotedOut + 1;
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, unreachableMinCurveAmountOut, quotedOut, amountIn);

        vm.prank(arbitrageurOwner);
        vm.expectRevert(
            abi.encodeWithSelector(
                TakerTraitsLib.TakerTraitsInsufficientMinOutputAmount.selector, quotedOut, unreachableMinCurveAmountOut
            )
        );
        arbitrageur.executeFlashArbitrage(params);
    }

    /// @notice The curve leg's deadline (`params.deadline`, the same field `_takerTraits` threads
    /// through) must actually be enforced on the flash-loan path -- proves an expired deadline
    /// reverts the whole flash arbitrage, not just the self-funded path this repo already deleted
    /// coverage for when `executeArbitrage` was removed (see PR #37 item #6).
    function test_FlashArbitrageRevertsAfterDeadline() public {
        uint256 amountIn = 1_000e6;
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpFlashArb(amountIn);

        IArbitrageur.FlashArbParams memory params = _flashParams(order, amountIn, quotedOut, quotedOut, amountIn);

        // Past the deadline `_flashParams` set (block.timestamp + 60 at build time).
        vm.warp(params.deadline + 1);

        vm.prank(arbitrageurOwner);
        vm.expectRevert(TakerTraitsLib.TakerTraitsDeadlineExpired.selector);
        arbitrageur.executeFlashArbitrage(params);
    }

    /// @notice The arbitrageur bot's own EOA is the resolver the KYC gate (ADR-0015) checks -- it
    /// calls both `quoteExactIn` and `executeFlashArbitrage` directly, with no intermediate
    /// contract, so `tx.origin` equals its own address in production for either call.
    ///
    /// Real finding from writing this test: `runLoop` executes every instruction in the program
    /// -- including the gate -- for a `quote()` call exactly like it does for a real `swap()`.
    /// The original assumption here was that a `view` quote call would sidestep the gate; it
    /// doesn't. So an uncredentialed resolver can't even *size* a trade against a gated strategy,
    /// let alone execute one -- `_setUpGatedFlashArb` itself reverts, before `executeFlashArbitrage`
    /// is ever reached. This has a real consequence for the off-chain bot: it must `eth_call`
    /// `quoteExactIn` with `from` set to its own resolver EOA, or every quote against a gated
    /// strategy fails, not just execution.
    /// @dev Uses `vm.prank`'s two-arg form deliberately: the one-arg form only ever changes
    ///      `msg.sender`, never `tx.origin`, and this test is specifically about `tx.origin`.
    function test_FlashArbitrageRevertsForGatedStrategyWithoutResolverCredential() public {
        uint256 amountIn = 1_000e6;
        ISwapVM.Order memory order = _shipGatedOrder();

        vm.expectRevert(
            abi.encodeWithSelector(
                Controls.TxOriginTokenBalanceIsZero.selector, arbitrageurOwner, address(resolverKycToken)
            )
        );
        vm.prank(arbitrageurOwner, arbitrageurOwner);
        arbitrageur.quoteExactIn(order, address(usdt), address(wbtc), amountIn);
    }

    /// @notice Same gated strategy, this time with the arbitrageur owner actually holding the
    /// resolver credential before even quoting -- proves the flash arbitrage completes exactly
    /// like the ungated case once the gate is satisfied at both the quote and execute steps, not
    /// that gating silently breaks something else in the path.
    function test_FlashArbitrageSucceedsForGatedStrategyWithResolverCredential() public {
        uint256 amountIn = 1_000e6;
        resolverKycToken.mint(arbitrageurOwner, 1);
        (ISwapVM.Order memory order, uint256 quotedOut) = _setUpGatedFlashArb(amountIn, arbitrageurOwner);

        uint256 owed = amountIn;
        uint256 fyndReturnAmount = (owed * 105) / 100;
        IArbitrageur.FlashArbParams memory params =
            _flashParams(order, amountIn, quotedOut, quotedOut, fyndReturnAmount);

        vm.prank(arbitrageurOwner, arbitrageurOwner);
        arbitrageur.executeFlashArbitrage(params);

        uint256 expectedProfit = fyndReturnAmount - owed;
        assertEq(
            usdt.balanceOf(address(arbitrageur)), expectedProfit, "profit must remain on the contract, gate satisfied"
        );
    }
}
