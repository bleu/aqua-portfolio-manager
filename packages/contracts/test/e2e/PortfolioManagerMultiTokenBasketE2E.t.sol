// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {Aqua} from "aqua/Aqua.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {IERC20Metadata} from "@openzeppelin/contracts/token/ERC20/extensions/IERC20Metadata.sol";
import {Safe} from "safe-smart-account/contracts/Safe.sol";
import {Enum} from "safe-smart-account/contracts/libraries/Enum.sol";
import {MultiSendCallOnly} from "safe-smart-account/contracts/libraries/MultiSendCallOnly.sol";
import {ISwapVM} from "swap-vm/interfaces/ISwapVM.sol";
import {MakerTraitsLib} from "swap-vm/libs/MakerTraits.sol";
import {TakerTraitsLib} from "swap-vm/libs/TakerTraits.sol";

import {AquaE2EBase} from "./base/AquaE2EBase.t.sol";
import {PortfolioManagerRouter} from "../../src/PortfolioManagerRouter.sol";
import {PortfolioManagerArgsCodec} from "../../src/utils/PortfolioManagerArgsCodec.sol";
import {PortfolioManagerProgramBuilder} from "../../src/utils/PortfolioManagerProgramBuilder.sol";
import {PortfolioManagerStrategyValidator} from "../../src/PortfolioManagerStrategyValidator.sol";
import {PortfolioManagerTokenRegistry} from "../../src/utils/PortfolioManagerTokenRegistry.sol";
import {PortfolioManagerFeedRegistry} from "../../src/utils/PortfolioManagerFeedRegistry.sol";
import {IPortfolioManagerStrategyValidator} from "../../src/interfaces/IPortfolioManagerStrategyValidator.sol";
import {IPortfolioManagerSwap} from "../../src/interfaces/IPortfolioManagerSwap.sol";
import {PortfolioManagerPricing} from "../../src/utils/PortfolioManagerPricing.sol";
import {OracleAdapter} from "../../src/utils/OracleAdapter.sol";
import {AggregatorV3Interface} from "../../src/interfaces/AggregatorV3Interface.sol";
import {PortfolioManagerFee} from "../../src/utils/PortfolioManagerFee.sol";
import {MockTaker} from "../../lib/swap-vm/test/mocks/MockTaker.sol";

/// @notice Tests {WETH, WBTC} and {DAI, USDT, USDC} groups with Base balances and Chainlink feeds.
/// @dev Uses its own PM fixture because PortfolioManagerE2EBase assumes two single-member groups.
contract PortfolioManagerMultiTokenBasketE2ETest is AquaE2EBase {
    uint256 internal constant MAJORS_WEIGHT = 0.5e18;
    uint256 internal constant STABLES_WEIGHT = 0.5e18;

    address internal constant WETH_BASE = 0x4200000000000000000000000000000000000006;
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

    /// @dev WBTC on Base — https://basescan.org/token/0x1cea84203673764244e05693e42e6ace62be9ba5
    address internal constant WBTC_BASE = 0x1ceA84203673764244E05693e42E6Ace62bE9BA5;
    /// @dev DAI on Base — https://basescan.org/token/0x50c5725949a6f0c72e6c4a641f24049a917db0cb
    address internal constant DAI_BASE = 0x50c5725949A6F0c72E6C4a641F24049A917DB0Cb;
    /// @dev USDT on Base — https://basescan.org/token/0xfde4c96c8593536e31f229ea8f37b2ada2699bb2
    address internal constant USDT_BASE = 0xfde4C96c8593536E31F229EA8f37b2ADa2699bb2;
    /// @dev USDC on Base — https://basescan.org/token/0x833589fcd6edb6e08f4c7c32d4f71b54bda02913
    address internal constant USDC_BASE = 0x833589fCD6eDb6E08f4c7C32D4f71b54bdA02913;

    /// @dev Chainlink ETH/USD on Base — https://basescan.org/address/0x71041dddad3595f9ced3dccfbe3d1f4b0a16bb70
    address internal constant ETH_USD_FEED_BASE = 0x71041dddad3595F9CEd3DcCFBe3D1F4b0a16Bb70;
    /// @dev Chainlink BTC/USD on Base — https://basescan.org/address/0x64c911996d3c6ac71f9b455b1e8e7266bcbd848f
    address internal constant BTC_USD_FEED_BASE = 0x64c911996D3c6aC71f9b455B1E8E7266BcbD848F;
    /// @dev Chainlink DAI/USD on Base — https://basescan.org/address/0x591e79239a7d679378ec8c847e5038150364c78f
    address internal constant DAI_USD_FEED_BASE = 0x591e79239a7d679378eC8c847e5038150364C78F;
    /// @dev Chainlink USDT/USD on Base — https://basescan.org/address/0xf19d560eb8d2adf07bd6d13ed03e1d11215721f9
    address internal constant USDT_USD_FEED_BASE = 0xf19d560eB8d2ADf07BD6D13ed03e1D11215721F9;
    /// @dev Chainlink USDC/USD on Base — https://basescan.org/address/0x7e860098f58bbfc8648a4311b374b1d669a2bc6b
    address internal constant USDC_USD_FEED_BASE = 0x7e860098F58bBFC8648a4311b374B1D669a2bc6B;

    uint256 internal constant WETH_FUNDING = 20e18;
    uint256 internal constant WBTC_FUNDING = 1e8;
    uint256 internal constant DAI_FUNDING = 60_000e18;
    uint256 internal constant USDT_FUNDING = 30_000e6;
    uint256 internal constant USDC_FUNDING = 30_000e6;

    /// @dev Real Chainlink Base heartbeats, confirmed on-chain (BLEUDEV-412/ADR-0018 and
    ///      packages/addresses/base-mainnet-feeds.json): WETH's feed updates every 1200s;
    ///      wbtcFeed here is the generic BTC/USD feed (not the WBTC-specific one in that file),
    ///      whose own observed round-to-round gaps stay well under 1200s, so the same bound
    ///      applies safely. Stablecoin feeds (DAI, USDT, USDC) almost never move enough to
    ///      trigger an early update, so they wait out their full 86400s heartbeat round after
    ///      round in practice.
    uint32 internal constant MAJOR_MAX_STALENESS = 1200;
    uint32 internal constant STABLE_MAX_STALENESS = 86400;

    PortfolioManagerRouter internal router;
    Safe internal multiTokenSafe;
    MockTaker internal taker;
    PortfolioManagerStrategyValidator internal strategyValidator;
    PortfolioManagerTokenRegistry internal tokenRegistry;
    PortfolioManagerFeedRegistry internal feedRegistry;
    MultiSendCallOnly internal multiSendCallOnly;

    IERC20 internal weth;
    IERC20 internal wbtc;
    IERC20 internal dai;
    IERC20 internal usdt;
    IERC20 internal usdc;
    address internal wethFeed;
    address internal wbtcFeed;
    address internal daiFeed;
    address internal usdtFeed;
    address internal usdcFeed;

    /// @dev groups[0] = majors {WETH, WBTC}, groups[1] = stables {DAI, USDT, USDC}.
    PortfolioManagerArgsCodec.Group[] internal groups;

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
        multiTokenSafe = _newSafe(2); // distinct salt nonce from the other E2E fixtures' Safes

        weth = IERC20(WETH_BASE);
        wbtc = IERC20(WBTC_BASE);
        dai = IERC20(DAI_BASE);
        usdt = IERC20(USDT_BASE);
        usdc = IERC20(USDC_BASE);
        wethFeed = ETH_USD_FEED_BASE;
        wbtcFeed = BTC_USD_FEED_BASE;
        daiFeed = DAI_USD_FEED_BASE;
        usdtFeed = USDT_USD_FEED_BASE;
        usdcFeed = USDC_USD_FEED_BASE;

        taker = new MockTaker(aqua, router, address(this));

        PortfolioManagerArgsCodec.Member[] memory majors = new PortfolioManagerArgsCodec.Member[](2);
        majors[0] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(weth)),
            feedIndex: feedRegistry.register(wethFeed, MAJOR_MAX_STALENESS)
        });
        majors[1] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(wbtc)),
            feedIndex: feedRegistry.register(wbtcFeed, MAJOR_MAX_STALENESS)
        });
        groups.push(PortfolioManagerArgsCodec.Group({weight: MAJORS_WEIGHT, members: majors}));

        PortfolioManagerArgsCodec.Member[] memory stables = new PortfolioManagerArgsCodec.Member[](3);
        stables[0] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(dai)),
            feedIndex: feedRegistry.register(daiFeed, STABLE_MAX_STALENESS)
        });
        stables[1] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(usdt)),
            feedIndex: feedRegistry.register(usdtFeed, STABLE_MAX_STALENESS)
        });
        stables[2] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(address(usdc)),
            feedIndex: feedRegistry.register(usdcFeed, STABLE_MAX_STALENESS)
        });
        groups.push(PortfolioManagerArgsCodec.Group({weight: STABLES_WEIGHT, members: stables}));
    }

    // ===== Helpers =====

    function _buildOrder(uint32 lpFeeBps) internal view returns (ISwapVM.Order memory) {
        return _buildOrder(lpFeeBps, 0);
    }

    function _buildOrder(uint32 lpFeeBps, uint32 maxDeviationBps) internal view returns (ISwapVM.Order memory) {
        bytes memory program = PortfolioManagerProgramBuilder.build(groups, lpFeeBps, maxDeviationBps);
        return MakerTraitsLib.build(
            MakerTraitsLib.Args({
                maker: address(multiTokenSafe),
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

    /// @dev Attest and ship atomically from the Safe.
    function _shipOnly(ISwapVM.Order memory order) internal returns (bytes32) {
        bool ok = _shipRaw(order, WETH_FUNDING, WBTC_FUNDING, DAI_FUNDING, USDT_FUNDING, USDC_FUNDING);
        require(ok, "ship through multi-token PM Safe failed");

        bytes32 strategyHash = keccak256(abi.encode(order));
        assertEq(strategyHash, router.hash(order), "strategy hash must match order hash");
        return strategyHash;
    }

    /// @dev Custom funding for deviation tests. Preserve the original execution result for revert assertions.
    function _shipRaw(
        ISwapVM.Order memory order,
        uint256 wethAmount,
        uint256 wbtcAmount,
        uint256 daiAmount,
        uint256 usdtAmount,
        uint256 usdcAmount
    ) internal returns (bool) {
        (address[] memory tokens, uint256[] memory amounts) =
            _fundAndApprove(wethAmount, wbtcAmount, daiAmount, usdtAmount, usdcAmount);
        return _execShipBatch(order, tokens, amounts);
    }

    /// @dev Fund and approve before arming expectRevert, which must target _execShipBatch.
    function _fundAndApprove(
        uint256 wethAmount,
        uint256 wbtcAmount,
        uint256 daiAmount,
        uint256 usdtAmount,
        uint256 usdcAmount
    ) internal returns (address[] memory tokens, uint256[] memory amounts) {
        tokens = new address[](5);
        tokens[0] = address(weth);
        tokens[1] = address(wbtc);
        tokens[2] = address(dai);
        tokens[3] = address(usdt);
        tokens[4] = address(usdc);

        deal(address(weth), address(multiTokenSafe), wethAmount);
        deal(address(wbtc), address(multiTokenSafe), wbtcAmount);
        deal(address(dai), address(multiTokenSafe), daiAmount);
        deal(address(usdt), address(multiTokenSafe), usdtAmount);
        deal(address(usdc), address(multiTokenSafe), usdcAmount);

        amounts = new uint256[](5);
        for (uint256 i = 0; i < 5; i++) {
            amounts[i] = IERC20(tokens[i]).balanceOf(address(multiTokenSafe));
        }

        vm.startPrank(address(multiTokenSafe));
        for (uint256 i = 0; i < 5; i++) {
            IERC20(tokens[i]).approve(address(aqua), type(uint256).max);
        }
        vm.stopPrank();
    }

    function _execShipBatch(ISwapVM.Order memory order, address[] memory tokens, uint256[] memory amounts)
        internal
        returns (bool)
    {
        return _execShipBatch(order, tokens, amounts, true);
    }

    /// @param attest Include attestation. False tests callers that ship without validation.
    function _execShipBatch(ISwapVM.Order memory order, address[] memory tokens, uint256[] memory amounts, bool attest)
        internal
        returns (bool)
    {
        bytes memory shipData = abi.encodeCall(Aqua.ship, (address(router), abi.encode(order), tokens, amounts));

        bytes memory batch = attest
            ? abi.encodePacked(
                _encodeMultiSendTx(
                    address(strategyValidator),
                    abi.encodeCall(
                        PortfolioManagerStrategyValidator.attestBuildParameters, (order, tokens, new string[](0))
                    )
                ),
                _encodeMultiSendTx(address(aqua), shipData)
            )
            : _encodeMultiSendTx(address(aqua), shipData);
        bytes memory multiSendData = abi.encodeCall(MultiSendCallOnly.multiSend, (batch));

        vm.prank(deployer);
        return multiTokenSafe.execTransaction(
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
    }

    function _encodeMultiSendTx(address to, bytes memory data) internal pure returns (bytes memory) {
        return abi.encodePacked(uint8(0), to, uint256(0), data.length, data);
    }

    function _exactInTakerData() internal view returns (bytes memory) {
        return TakerTraitsLib.build(
            TakerTraitsLib.Args({
                taker: address(taker),
                isExactIn: true,
                shouldUnwrapWeth: false,
                isStrictThresholdAmount: false,
                isFirstTransferFromTaker: false,
                useTransferFromAndAquaPush: false,
                threshold: "",
                to: address(0),
                deadline: 0,
                hasPreTransferInCallback: true,
                hasPreTransferOutCallback: false,
                preTransferInHookData: "",
                postTransferInHookData: "",
                preTransferOutHookData: "",
                postTransferOutHookData: "",
                preTransferInCallbackData: "",
                preTransferOutCallbackData: "",
                instructionsArgs: "",
                signature: ""
            })
        );
    }

    function _swapExactIn(ISwapVM.Order memory order, address tokenIn, address tokenOut, uint256 amount)
        internal
        returns (uint256, uint256)
    {
        bytes memory takerData = _exactInTakerData();
        deal(tokenIn, address(taker), amount * 2);
        return taker.swap(order, tokenIn, tokenOut, amount, takerData);
    }

    /// @dev Compute group value from balances and feeds independently of the production aggregation helper.
    function _groupValueWad(PortfolioManagerArgsCodec.Member[] memory members, bool roundUp)
        internal
        view
        returns (uint256 total)
    {
        for (uint256 i = 0; i < members.length; i++) {
            address token = tokenRegistry.tokenAt(members[i].tokenIndex);
            (address feedAddr, uint32 feedMaxStaleness) = feedRegistry.feedAt(members[i].feedIndex);
            OracleAdapter.PriceFeed memory feed =
                OracleAdapter.PriceFeed({feed: AggregatorV3Interface(feedAddr), maxStaleness: feedMaxStaleness});
            uint256 price =
                OracleAdapter.priceWad(feed, roundUp ? OracleAdapter.Rounding.Up : OracleAdapter.Rounding.Down);
            uint8 decimals = IERC20Metadata(token).decimals();
            uint256 numerator = IERC20(token).balanceOf(address(multiTokenSafe)) * price;
            uint256 unit = 10 ** decimals;
            total += numerator / unit;
            if (roundUp && numerator % unit != 0) total += 1;
        }
    }

    /// @dev Convert a token amount to WAD-scaled USD for comparisons across tokens.
    function _usdValueWad(address token, address feed, uint256 amount) internal view returns (uint256) {
        OracleAdapter.PriceFeed memory pf =
            OracleAdapter.PriceFeed({feed: AggregatorV3Interface(feed), maxStaleness: _maxStalenessOf(feed)});
        uint256 price = OracleAdapter.priceWad(pf, OracleAdapter.Rounding.Down);
        uint8 decimals = IERC20Metadata(token).decimals();
        return amount * price / 10 ** decimals;
    }

    /// @dev Mirrors the per-feed staleness bound each feed was registered with in setUp --
    ///      majors (WETH, WBTC) vs. stables (DAI, USDT, USDC).
    function _maxStalenessOf(address feed) internal view returns (uint32) {
        return (feed == wethFeed || feed == wbtcFeed) ? MAJOR_MAX_STALENESS : STABLE_MAX_STALENESS;
    }

    /// @dev The real swap path skims the DAO, revenue-share, and Trim fees off the full native
    ///      amountIn first (independently of each other), then feeds the remainder into the curve
    ///      (which applies its own feeWad cut). Reference PoolStates built with feeWad: 0 only
    ///      capture the curve's cut, so this replicates all four stages.
    function _expectedAmountOutWithFees(PortfolioManagerPricing.PoolState memory quote, uint256 fullAmountIn)
        internal
        pure
        returns (uint256)
    {
        uint32 feePmBps = uint32(quote.feeWad * 1e9 / 1e18);
        uint32 protocolBps = PortfolioManagerFee.shareBps(feePmBps, FEE_RATE_BPS);
        uint32 operatorBps = PortfolioManagerFee.shareBps(feePmBps, FEE_RATE_BPS);
        uint32 revenueShareBps = PortfolioManagerFee.shareBps(feePmBps, REVENUE_SHARE_RATE_BPS_TEST);
        uint256 protocolAmount = fullAmountIn * protocolBps / 1e9;
        uint256 operatorAmount = fullAmountIn * operatorBps / 1e9;
        uint256 revenueShareAmount = fullAmountIn * revenueShareBps / 1e9;
        return
            PortfolioManagerPricing.exactIn(quote, fullAmountIn - protocolAmount - operatorAmount - revenueShareAmount);
    }

    // ===== Tests =====

    // Distinct fees give these test orders distinct strategy hashes.

    function test_ShipsTwoGroupStrategyAndLedgerReflectsIt() public {
        ISwapVM.Order memory order = _buildOrder(5_000_000);

        bytes32 strategyHash = _shipOnly(order);

        (uint248 ledgerBalance, uint8 tokensCount) =
            aqua.rawBalances(address(multiTokenSafe), address(router), strategyHash, address(weth));
        assertEq(ledgerBalance, WETH_FUNDING, "Aqua's ledger must reflect the real WETH balance shipped");
        assertEq(tokensCount, 5, "Aqua's ledger must track all 5 declared tokens for this strategy");
    }

    function test_CrossGroupTradePricesOffBothGroupsFullOracleValuedSum() public {
        uint32 lpFeeBps = 5_000_001;
        ISwapVM.Order memory order = _buildOrder(lpFeeBps);
        _shipOnly(order);

        // USDC enters stables and WETH leaves majors. The output reserve includes WBTC too.
        uint256 correctBalanceIn = _groupValueWad(groups[1].members, true);
        uint256 correctBalanceOut = _groupValueWad(groups[0].members, false);

        uint256 usdcAmountIn = 300e6; // 300 USDC, well within the stables group's funded balance

        // feeWad mirrors lpFeeBps (PM_BPS-scaled) so the fee helpers below can recover it.
        uint256 feeWad = uint256(lpFeeBps) * 1e9;

        PortfolioManagerPricing.PoolState memory correctPoolState = PortfolioManagerPricing.PoolState({
            balanceIn: correctBalanceIn,
            balanceOut: correctBalanceOut,
            weightIn: STABLES_WEIGHT,
            weightOut: MAJORS_WEIGHT,
            feeWad: feeWad
        });

        // Wrong expectation (what a regression to single-token-only pricing would compute):
        // balanceOut = WETH's own oracle value alone, ignoring WBTC entirely.
        uint256 wethOnlyValueWad = _usdValueWad(address(weth), wethFeed, weth.balanceOf(address(multiTokenSafe)));
        PortfolioManagerPricing.PoolState memory wrongPoolState = PortfolioManagerPricing.PoolState({
            balanceIn: correctBalanceIn,
            balanceOut: wethOnlyValueWad,
            weightIn: STABLES_WEIGHT,
            weightOut: MAJORS_WEIGHT,
            feeWad: feeWad
        });

        // Convert native USDC to value WAD before pricing, then convert output value to native WETH.
        uint256 usdcAmountInValueWad = _usdValueWad(address(usdc), usdcFeed, usdcAmountIn);
        uint256 expectedCorrectOutValueWad = _expectedAmountOutWithFees(correctPoolState, usdcAmountInValueWad);
        uint256 expectedWrongOutValueWad = _expectedAmountOutWithFees(wrongPoolState, usdcAmountInValueWad);

        uint256 wethPriceWad = OracleAdapter.priceWad(
            OracleAdapter.PriceFeed({feed: AggregatorV3Interface(wethFeed), maxStaleness: MAJOR_MAX_STALENESS}),
            OracleAdapter.Rounding.Down
        );
        uint256 expectedCorrectOut = expectedCorrectOutValueWad * 1e18 / wethPriceWad;
        uint256 expectedWrongOut = expectedWrongOutValueWad * 1e18 / wethPriceWad;

        (, uint256 actualAmountOut) = _swapExactIn(order, address(usdc), address(weth), usdcAmountIn);

        // Allow conversion-rounding differences below 0.001% between the reference and production paths.
        assertApproxEqAbs(
            actualAmountOut,
            expectedCorrectOut,
            expectedCorrectOut / 1e5,
            "must price off majors' full WETH+WBTC oracle-valued sum"
        );
        // Including WBTC increases the output reserve and therefore the quote.
        assertGt(
            actualAmountOut,
            expectedWrongOut,
            "a WETH-balance-only quote (ignoring WBTC) would understate the majors group's value and yield less output"
        );
    }

    /// @notice Consecutive same-direction trades use updated balances and give a worse second rate.
    function test_SecondTradeInSameDirectionGetsWorseRateThanTheFirst() public {
        ISwapVM.Order memory order = _buildOrder(5_000_006);
        _shipOnly(order);

        uint256 amountIn = 300e6; // 300 USDC each time, well within the funded stables balance

        (, uint256 firstOut) = _swapExactIn(order, address(usdc), address(weth), amountIn);
        (, uint256 secondOut) = _swapExactIn(order, address(usdc), address(weth), amountIn);

        assertLt(
            secondOut,
            firstOut,
            "a second same-direction trade must get a worse rate once the first trade's real balance change is priced in"
        );
    }

    function test_SkewReducingBeatsSkewWorseningAtTheSameTradeSize() public {
        ISwapVM.Order memory order = _buildOrder(5_000_002);
        _shipOnly(order);

        // Donate DAI to make stables overweight.
        deal(address(dai), address(multiTokenSafe), dai.balanceOf(address(multiTokenSafe)) + 40_000e18);

        uint256 snapshot = vm.snapshotState();

        // Skew-reducing: the wallet sheds the overweight side -- taker gives WETH (majors),
        // receives USDC (stables).
        (, uint256 reducingOut) = _swapExactIn(order, address(weth), address(usdc), 0.05e18);

        vm.revertToState(snapshot);

        // Skew-worsening: the wallet gains even more of the already-overweight side -- taker
        // gives USDC (stables), receives WETH (majors).
        (uint256 worseningIn, uint256 worseningOut) = _swapExactIn(order, address(usdc), address(weth), 300e6);

        // Compare USD output per USD input because the trades use different tokens and directions.
        uint256 reducingRateWad =
            _usdValueWad(address(usdc), usdcFeed, reducingOut) * 1e18 / _usdValueWad(address(weth), wethFeed, 0.05e18);
        uint256 worseningRateWad = _usdValueWad(address(weth), wethFeed, worseningOut) * 1e18
            / _usdValueWad(address(usdc), usdcFeed, worseningIn);

        assertGt(
            reducingRateWad,
            worseningRateWad,
            "shedding an overweight group must be priced better than piling further into it, per PRICING.md"
        );
    }

    function test_StaleFeedEventuallyBlocksTrade() public {
        ISwapVM.Order memory order = _buildOrder(5_000_003);
        _shipOnly(order);

        // Expire whichever feed breaches its own staleness bound first and assert its exact
        // error. Per-feed bounds (majors vs. stables) mean the first to expire is no longer
        // necessarily the one with the oldest raw timestamp.
        // Mock-based tests isolate the non-traded-member case.
        address[5] memory feeds = [wethFeed, wbtcFeed, daiFeed, usdtFeed, usdcFeed];
        uint256 earliestExpiry = type(uint256).max;
        address soonestStaleFeed;
        uint256 soonestStaleFeedUpdatedAt;
        uint32 soonestStaleFeedMaxStaleness;
        for (uint256 i = 0; i < feeds.length; i++) {
            (,,, uint256 updatedAt,) = AggregatorV3Interface(feeds[i]).latestRoundData();
            uint32 feedMaxStaleness = _maxStalenessOf(feeds[i]);
            uint256 expiry = updatedAt + feedMaxStaleness;
            if (expiry < earliestExpiry) {
                earliestExpiry = expiry;
                soonestStaleFeed = feeds[i];
                soonestStaleFeedUpdatedAt = updatedAt;
                soonestStaleFeedMaxStaleness = feedMaxStaleness;
            }
        }

        vm.warp(earliestExpiry + 1);

        // Fund and build calldata before expectRevert so swap is the next external call.
        uint256 amount = 300e6;
        deal(address(usdc), address(taker), amount * 2);
        bytes memory takerData = _exactInTakerData();

        vm.expectRevert(
            abi.encodeWithSelector(
                OracleAdapter.OracleAdapterStalePrice.selector,
                soonestStaleFeed,
                soonestStaleFeedUpdatedAt,
                soonestStaleFeedMaxStaleness
            )
        );
        taker.swap(order, address(usdc), address(weth), amount, takerData);
    }

    // ===== Price-deviation circuit breaker (ADR-0012) =====

    function test_ShipSucceedsWithGenerousToleranceUnderNormalFunding() public {
        // A wide limit checks that validation accepts the fixture's normal funding.
        ISwapVM.Order memory order = _buildOrder(5_000_004, 0.9e9);
        _shipOnly(order);
    }

    function test_ShipRevertsWhenWalletIsExtremelySkewedBeyondDeviationTolerance() public {
        ISwapVM.Order memory order = _buildOrder(5_000_005, 0.1e9); // 10% band

        // Funding stables 1000x above normal produces excessive deviation from the 50/50 target.
        (address[] memory tokens, uint256[] memory amounts) =
            _fundAndApprove(WETH_FUNDING, WBTC_FUNDING, DAI_FUNDING * 1000, USDT_FUNDING * 1000, USDC_FUNDING * 1000);

        // Live oracle prices make the exact `actualShareWad` argument unpredictable -- match on
        // the selector alone, not the full encoded error.
        vm.expectPartialRevert(
            IPortfolioManagerStrategyValidator.PortfolioManagerStrategyValidatorExcessivePriceDeviation.selector
        );
        _execShipBatch(order, tokens, amounts);
    }

    // ===== Build-parameter attestation gate =====

    function test_SwapRevertsWhenShippedWithoutAttestingBuildParameters() public {
        ISwapVM.Order memory order = _buildOrder(5_000_007);

        // Real Safe/MultiSendCallOnly path, but with only the ship() leg -- exactly what a
        // caller that skips the recommended attest+ship batch would do.
        (address[] memory tokens, uint256[] memory amounts) =
            _fundAndApprove(WETH_FUNDING, WBTC_FUNDING, DAI_FUNDING, USDT_FUNDING, USDC_FUNDING);
        bool ok = _execShipBatch(order, tokens, amounts, false);
        require(ok, "ship-only batch (no attest leg) must still succeed on its own");

        uint256 amount = 300e6;
        deal(address(usdc), address(taker), amount * 2);
        bytes memory takerData = _exactInTakerData();

        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapBuildParametersNotAttested.selector, router.hash(order)
            )
        );
        taker.swap(order, address(usdc), address(weth), amount, takerData);
    }
}
