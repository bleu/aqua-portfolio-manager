// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {Aqua} from "aqua/Aqua.sol";
import {IAqua} from "aqua/interfaces/IAqua.sol";
import {TokenMock} from "@1inch/solidity-utils/contracts/mocks/TokenMock.sol";
import {ISwapVM} from "swap-vm/interfaces/ISwapVM.sol";
import {MakerTraitsLib} from "swap-vm/libs/MakerTraits.sol";
import {TakerTraitsLib} from "swap-vm/libs/TakerTraits.sol";
import {Fee} from "swap-vm/instructions/Fee.sol";
import {MockTaker} from "../lib/swap-vm/test/mocks/MockTaker.sol";

import {PortfolioManagerRouter} from "../src/PortfolioManagerRouter.sol";
import {PortfolioManagerProgramBuilder} from "../src/utils/PortfolioManagerProgramBuilder.sol";
import {PortfolioManagerFee} from "../src/utils/PortfolioManagerFee.sol";
import {PortfolioManagerArgsCodec} from "../src/utils/PortfolioManagerArgsCodec.sol";
import {PortfolioManagerPricing} from "../src/utils/PortfolioManagerPricing.sol";
import {PortfolioManagerStrategyValidator} from "../src/PortfolioManagerStrategyValidator.sol";
import {PortfolioManagerTokenRegistry} from "../src/utils/PortfolioManagerTokenRegistry.sol";
import {PortfolioManagerFeedRegistry} from "../src/utils/PortfolioManagerFeedRegistry.sol";
import {IPortfolioManagerSwap} from "../src/interfaces/IPortfolioManagerSwap.sol";
import {MockAggregatorV3} from "./OracleAdapter.t.sol";

/// @notice Tests fee collection and enforcement through SwapVM settlement against Aqua.
contract PortfolioManagerOpcodesTest is Test {
    uint256 internal constant FEE_BPS_SCALE = 1e9;
    uint256 internal constant INITIAL_BALANCE = 100_000e18;
    uint256 internal constant SWAP_AMOUNT = 1_000e18;
    uint32 internal constant DEFAULT_MAX_STALENESS = 1 hours;

    /// @dev Two distinct valid feeBps values used across tests below (both DAO's 1/6 and Trim's
    ///      1/10 are flat rates now, no tiering) -- LOW_TIER_FEE_BPS is PortfolioManagerArgsCodec's
    ///      own MIN_FEE_BPS floor, HIGH_TIER_FEE_BPS a larger value, kept distinct so tests
    ///      comparing "a larger LP fee" against "a smaller one" have two real values to compare.
    uint32 internal constant LOW_TIER_FEE_BPS = 0.5e9 / 100; // 0.5%, the floor
    uint32 internal constant HIGH_TIER_FEE_BPS = 1e9 / 100; // 1%

    /// @dev Both DAO and Trim launch at the same rate, 1/6 (~16.67%), per the business decision
    ///      recorded on BLEUDEV-457.
    uint32 internal constant FEE_RATE_BPS = 166_666_667;
    address internal constant PROTOCOL_TREASURY_TEST = address(0xDA0);
    address internal constant OPERATOR_TREASURY_TEST = address(0x7121);
    address internal constant OPERATOR_TEST = address(0x7120);
    /// @dev 1/60 of the LP fee -- 1inch's revenue share, on top of FEE_RATE_BPS's own 1/6 protocol cut.
    uint32 internal constant REVENUE_SHARE_RATE_BPS = 16_666_667;
    address internal constant REVENUE_SHARE_ADMIN_TEST = address(0x7122);
    address internal constant REVENUE_SHARE_TREASURY_TEST = address(0xDA2);
    address internal constant PROTOCOL_ADMIN_TEST = address(0x7123);

    /// @dev Indexed to match IPortfolioManagerSwap.FeeRole: Protocol, RevenueShare, Operator.
    function _initialFees() internal pure returns (IPortfolioManagerSwap.FeeSlice[3] memory fees) {
        fees[uint256(IPortfolioManagerSwap.FeeRole.Protocol)] =
            IPortfolioManagerSwap.FeeSlice({treasury: PROTOCOL_TREASURY_TEST, rateBps: FEE_RATE_BPS});
        fees[uint256(IPortfolioManagerSwap.FeeRole.RevenueShare)] =
            IPortfolioManagerSwap.FeeSlice({treasury: REVENUE_SHARE_TREASURY_TEST, rateBps: REVENUE_SHARE_RATE_BPS});
        fees[uint256(IPortfolioManagerSwap.FeeRole.Operator)] =
            IPortfolioManagerSwap.FeeSlice({treasury: OPERATOR_TREASURY_TEST, rateBps: FEE_RATE_BPS});
    }

    /// @dev Same treasuries as `_initialFees`, but three distinct rates -- see
    ///      test_EachFeeRecipientReceivesItsOwnDistinctAmountNotASwappedOne.
    function _distinctFees(uint32 protocolBps, uint32 revenueShareBps, uint32 operatorBps)
        internal
        pure
        returns (IPortfolioManagerSwap.FeeSlice[3] memory fees)
    {
        fees[uint256(IPortfolioManagerSwap.FeeRole.Protocol)] =
            IPortfolioManagerSwap.FeeSlice({treasury: PROTOCOL_TREASURY_TEST, rateBps: protocolBps});
        fees[uint256(IPortfolioManagerSwap.FeeRole.RevenueShare)] =
            IPortfolioManagerSwap.FeeSlice({treasury: REVENUE_SHARE_TREASURY_TEST, rateBps: revenueShareBps});
        fees[uint256(IPortfolioManagerSwap.FeeRole.Operator)] =
            IPortfolioManagerSwap.FeeSlice({treasury: OPERATOR_TREASURY_TEST, rateBps: operatorBps});
    }

    Aqua internal aqua;
    PortfolioManagerRouter internal router;
    PortfolioManagerStrategyValidator internal strategyValidator;
    PortfolioManagerTokenRegistry internal tokenRegistry;
    PortfolioManagerFeedRegistry internal feedRegistry;
    TokenMock internal tokenA;
    TokenMock internal tokenB;
    MockAggregatorV3 internal feedA;
    MockAggregatorV3 internal feedB;
    MockTaker internal taker;

    address internal maker;

    PortfolioManagerArgsCodec.Group[] internal groups;

    function setUp() public {
        vm.warp(1_000_000);
        // answer 0 == sequencer up (Chainlink's uptime-feed convention); started long enough ago
        // that OracleAdapter's post-recovery grace period has already elapsed.
        MockAggregatorV3 sequencerFeed = new MockAggregatorV3(0, 0, block.timestamp - 2 hours);

        aqua = new Aqua();
        tokenRegistry = new PortfolioManagerTokenRegistry();
        feedRegistry = new PortfolioManagerFeedRegistry(address(this));
        strategyValidator = new PortfolioManagerStrategyValidator(
            address(sequencerFeed), address(tokenRegistry), address(feedRegistry)
        );
        router = new PortfolioManagerRouter(
            address(aqua),
            address(0),
            address(this),
            "PM",
            "1",
            address(strategyValidator),
            address(sequencerFeed),
            address(tokenRegistry),
            address(feedRegistry),
            PROTOCOL_ADMIN_TEST,
            OPERATOR_TEST,
            REVENUE_SHARE_ADMIN_TEST,
            _initialFees()
        );

        tokenA = new TokenMock("Token A", "TKA");
        tokenB = new TokenMock("Token B", "TKB");
        // Unit prices and 18 decimals make value amounts equal native balances.
        feedA = new MockAggregatorV3(18, 1e18, block.timestamp);
        feedB = new MockAggregatorV3(18, 1e18, block.timestamp);

        maker = vm.addr(0x1234);

        taker = new MockTaker(aqua, router, address(this));

        groups.push(_singleMemberGroup(0.5e18, address(tokenA), address(feedA)));
        groups.push(_singleMemberGroup(0.5e18, address(tokenB), address(feedB)));
    }

    // ===== Helpers =====

    function _singleMemberGroup(uint256 weight, address token, address feed)
        internal
        returns (PortfolioManagerArgsCodec.Group memory)
    {
        PortfolioManagerArgsCodec.Member[] memory members = new PortfolioManagerArgsCodec.Member[](1);
        members[0] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(token), feedIndex: feedRegistry.register(feed, DEFAULT_MAX_STALENESS)
        });
        return PortfolioManagerArgsCodec.Group({weight: weight, members: members});
    }

    /// @dev vm.expectRevert needs an external call boundary to intercept a revert at -- _buildOrder
    ///      and the library calls inside it are all inlined into the caller's own frame otherwise.
    function _externalBuildOrder(uint32 lpFeeBps) external view returns (ISwapVM.Order memory) {
        return _buildOrder(lpFeeBps);
    }

    function _buildOrder(uint32 lpFeeBps) internal view returns (ISwapVM.Order memory) {
        return _orderForProgram(PortfolioManagerProgramBuilder.build(groups, lpFeeBps));
    }

    /// @dev Bypass the program builder to test fee enforcement in the opcode itself.
    function _buildOrderFromHandCraftedProgram(uint32 lpFeeBps) internal view returns (ISwapVM.Order memory) {
        bytes memory args = PortfolioManagerArgsCodec.build(groups, lpFeeBps);
        bytes memory program = abi.encodePacked(uint8(0), uint8(args.length), args);
        return _orderForProgram(program);
    }

    function _orderForProgram(bytes memory program) internal view returns (ISwapVM.Order memory) {
        return MakerTraitsLib.build(
            MakerTraitsLib.Args({
                maker: maker,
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

    /// @param tokenInLedgerAmount Authorized tokenA amount, independent of the funded wallet balance.
    function _shipOrder(ISwapVM.Order memory order, uint256 tokenInLedgerAmount) internal returns (bytes32) {
        tokenA.mint(maker, INITIAL_BALANCE);
        tokenB.mint(maker, INITIAL_BALANCE);

        vm.prank(maker);
        tokenA.approve(address(aqua), type(uint256).max);
        vm.prank(maker);
        tokenB.approve(address(aqua), type(uint256).max);

        address[] memory tokens = new address[](2);
        tokens[0] = address(tokenA);
        tokens[1] = address(tokenB);
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = tokenInLedgerAmount;
        amounts[1] = INITIAL_BALANCE;

        strategyValidator.attestBuildParameters(order, tokens, new string[](0));

        vm.prank(maker);
        bytes32 strategyHash = aqua.ship(address(router), abi.encode(order), tokens, amounts);
        assertEq(strategyHash, router.hash(order), "strategy hash must match order hash");
        return strategyHash;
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

    function _swapExactIn(ISwapVM.Order memory order, uint256 amount) internal returns (uint256, uint256) {
        bytes memory takerData = _exactInTakerData();

        tokenA.mint(address(taker), amount * 2);
        return taker.swap(order, address(tokenA), address(tokenB), amount, takerData);
    }

    function _swapExactOut(ISwapVM.Order memory order, uint256 amountOut) internal returns (uint256, uint256) {
        bytes memory takerData = TakerTraitsLib.build(
            TakerTraitsLib.Args({
                taker: address(taker),
                isExactIn: false,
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

        // Fund enough input to cover both LP and DAO fees for exact-out, plus a small buffer for
        // the dust-safe fee floor (up to 1 extra wei per positive-rate role -- see
        // PortfolioManagerSwap._dustSafeShare), which a tiny amountOut can otherwise exceed.
        tokenA.mint(address(taker), amountOut * 3 + 10);
        return taker.swap(order, address(tokenA), address(tokenB), amountOut, takerData);
    }

    /// @dev Compute expected exact-out DAO, revenue-share, and Trim fees from the curve input,
    ///      mirroring PortfolioManagerSwap._priceExactOut's own independent three-cut formula.
    function _expectedExactOutFees(uint32 lpFeeBps, uint256 amountOut)
        internal
        view
        returns (uint256 protocolAmount, uint256 operatorAmount, uint256 revenueShareAmount)
    {
        PortfolioManagerPricing.PoolState memory quote = PortfolioManagerPricing.PoolState({
            balanceIn: INITIAL_BALANCE,
            balanceOut: INITIAL_BALANCE,
            weightIn: groups[0].weight,
            weightOut: groups[1].weight,
            feeWad: uint256(lpFeeBps) * (1e18 / FEE_BPS_SCALE)
        });
        uint256 cleanAmountIn = PortfolioManagerPricing.exactOut(quote, amountOut);
        uint32 protocolBps = PortfolioManagerFee.shareBps(lpFeeBps, FEE_RATE_BPS);
        uint32 operatorBps = PortfolioManagerFee.shareBps(lpFeeBps, FEE_RATE_BPS);
        uint32 revenueShareBps = PortfolioManagerFee.shareBps(lpFeeBps, REVENUE_SHARE_RATE_BPS);
        uint256 netBps = FEE_BPS_SCALE - protocolBps - operatorBps - revenueShareBps;
        protocolAmount = cleanAmountIn * protocolBps / netBps;
        operatorAmount = cleanAmountIn * operatorBps / netBps;
        revenueShareAmount = cleanAmountIn * revenueShareBps / netBps;
    }

    // ===== Tests =====

    function test_ProtocolFeeLandsInDaoTreasuryAtHighTier() public {
        ISwapVM.Order memory order = _buildOrder(HIGH_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);

        _swapExactIn(order, SWAP_AMOUNT);

        uint256 expectedDaoAmount =
            SWAP_AMOUNT * PortfolioManagerFee.shareBps(HIGH_TIER_FEE_BPS, FEE_RATE_BPS) / FEE_BPS_SCALE;
        uint256 expectedBleuAmount = expectedDaoAmount;
        uint256 expectedRevenueShareAmount =
            SWAP_AMOUNT * PortfolioManagerFee.shareBps(HIGH_TIER_FEE_BPS, REVENUE_SHARE_RATE_BPS) / FEE_BPS_SCALE;
        uint256 protocolAmount = tokenA.balanceOf(router.protocolTreasury());
        uint256 bleuAmount = tokenA.balanceOf(router.operatorTreasury());
        uint256 revenueShareAmount = tokenA.balanceOf(router.revenueShareTreasury());

        assertGt(protocolAmount, 0, "DAO must actually receive a fee");
        assertEq(protocolAmount, expectedDaoAmount, "DAO amount must match its configured rate");
        assertEq(
            bleuAmount,
            expectedBleuAmount,
            "Bleu amount must match its own configured rate, computed independently of the DAO's cut"
        );
        assertEq(
            revenueShareAmount,
            expectedRevenueShareAmount,
            "1inch's revenue share must match its own configured rate, independently of the other two cuts"
        );
    }

    /// @dev Every other test in this file deploys with equal rates for protocol/operator/
    ///      revenue-share, which can't distinguish "amount landed in the right treasury" from
    ///      "amount landed in a treasury, same number either way" -- a swapped rate/treasury
    ///      pairing in the contract would still pass those. Deploys its own router with three
    ///      distinct rates specifically to rule that out.
    function test_EachFeeRecipientReceivesItsOwnDistinctAmountNotASwappedOne() public {
        uint32 distinctProtocolBps = 100_000_000;
        uint32 distinctOperatorBps = 200_000_000;
        uint32 distinctRevenueShareBps = 50_000_000;
        MockAggregatorV3 sequencerFeed = new MockAggregatorV3(0, 0, block.timestamp - 2 hours);

        router = new PortfolioManagerRouter(
            address(aqua),
            address(0),
            address(this),
            "PM",
            "1",
            address(strategyValidator),
            address(sequencerFeed),
            address(tokenRegistry),
            address(feedRegistry),
            PROTOCOL_ADMIN_TEST,
            OPERATOR_TEST,
            REVENUE_SHARE_ADMIN_TEST,
            _distinctFees(distinctProtocolBps, distinctRevenueShareBps, distinctOperatorBps)
        );
        // MockTaker binds its router as an immutable at construction, so swapping the `router`
        // state variable above doesn't retarget an already-built `taker` -- needs a new one too.
        taker = new MockTaker(aqua, router, address(this));

        ISwapVM.Order memory order = _buildOrder(HIGH_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        _swapExactIn(order, SWAP_AMOUNT);

        uint256 expectedProtocolAmount =
            SWAP_AMOUNT * PortfolioManagerFee.shareBps(HIGH_TIER_FEE_BPS, distinctProtocolBps) / FEE_BPS_SCALE;
        uint256 expectedOperatorAmount =
            SWAP_AMOUNT * PortfolioManagerFee.shareBps(HIGH_TIER_FEE_BPS, distinctOperatorBps) / FEE_BPS_SCALE;
        uint256 expectedRevenueShareAmount =
            SWAP_AMOUNT * PortfolioManagerFee.shareBps(HIGH_TIER_FEE_BPS, distinctRevenueShareBps) / FEE_BPS_SCALE;

        // Each expected amount is distinct from the other two, so a destination/rate transposed
        // between any pair of recipients would fail at least one of these three assertions.
        assertEq(tokenA.balanceOf(router.protocolTreasury()), expectedProtocolAmount, "protocol treasury amount");
        assertEq(tokenA.balanceOf(router.operatorTreasury()), expectedOperatorAmount, "operator treasury amount");
        assertEq(
            tokenA.balanceOf(router.revenueShareTreasury()), expectedRevenueShareAmount, "revenue share treasury amount"
        );
    }

    /// @dev A zero LP fee used to be allowed (BLEUDEV-327: "genuinely LP-optional") and this test
    ///      checked it produced zero protocol fee. PortfolioManagerArgsCodec.MIN_FEE_BPS now
    ///      forbids feeBps = 0 entirely, so the meaningful behavior to check is the revert itself.
    function test_ZeroLpFeeNowRevertsAtTheFeeFloor() public {
        vm.expectRevert(abi.encodeWithSelector(PortfolioManagerArgsCodec.PortfolioManagerFeeBpsOutOfRange.selector, 0));
        this._externalBuildOrder(0);
    }

    function test_ProtocolFeeSkipsWhenMakerUnderfunded() public {
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);

        // Ship zero ledger for tokenA -- none of the three fee pulls can be covered at all.
        _shipOrder(order, 0);

        vm.recordLogs();
        (uint256 amountIn,) = _swapExactIn(order, SWAP_AMOUNT);
        assertEq(amountIn, SWAP_AMOUNT, "swap still completes even though all three fee pulls were skipped");
        assertEq(tokenA.balanceOf(router.protocolTreasury()), 0, "DAO gets nothing");
        assertEq(tokenA.balanceOf(router.operatorTreasury()), 0, "Bleu gets nothing");
        assertEq(tokenA.balanceOf(router.revenueShareTreasury()), 0, "1inch's revenue share gets nothing");

        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 protocolSkipped = 0;
        uint256 bleuSkipped = 0;
        uint256 revenueShareSkipped = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == Fee.ProtocolFeeSkipped.selector) {
                (, address token, address to, uint256 skippedAmount) =
                    abi.decode(logs[i].data, (bytes32, address, address, uint256));
                token;
                assertGt(skippedAmount, 0);
                if (to == router.protocolTreasury()) {
                    protocolSkipped++;
                } else if (to == router.operatorTreasury()) {
                    bleuSkipped++;
                } else if (to == router.revenueShareTreasury()) {
                    revenueShareSkipped++;
                }
            }
        }
        assertEq(protocolSkipped, 1, "exactly one ProtocolFeeSkipped for the DAO's cut");
        assertEq(bleuSkipped, 1, "exactly one ProtocolFeeSkipped for Bleu's cut");
        assertEq(revenueShareSkipped, 1, "exactly one ProtocolFeeSkipped for 1inch's revenue-share cut");
    }

    function test_ProtocolFeeLandsInDaoTreasuryAtHighTierExactOut() public {
        ISwapVM.Order memory order = _buildOrder(HIGH_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);

        _swapExactOut(order, SWAP_AMOUNT);

        (uint256 expectedDaoAmount, uint256 expectedBleuAmount, uint256 expectedRevenueShareAmount) =
            _expectedExactOutFees(HIGH_TIER_FEE_BPS, SWAP_AMOUNT);
        uint256 protocolAmount = tokenA.balanceOf(router.protocolTreasury());
        uint256 bleuAmount = tokenA.balanceOf(router.operatorTreasury());
        uint256 revenueShareAmount = tokenA.balanceOf(router.revenueShareTreasury());

        assertGt(protocolAmount, 0, "DAO must actually receive a fee");
        assertEq(protocolAmount, expectedDaoAmount, "DAO amount must match its configured exact-out formula");
        assertEq(
            bleuAmount,
            expectedBleuAmount,
            "Bleu amount must match its own configured exact-out formula, computed independently of the DAO's cut"
        );
        assertEq(
            revenueShareAmount,
            expectedRevenueShareAmount,
            "1inch's revenue share must match its own configured exact-out formula, independently of the other two cuts"
        );
    }

    function test_ExactInPreservesInvariantWithFractionalInputReserve() public {
        feedA.setAnswer(0.5e18, block.timestamp);
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        tokenA.burn(maker, INITIAL_BALANCE - 3);
        tokenB.burn(maker, INITIAL_BALANCE - 100e18);

        _swapExactIn(order, 200);

        // Constant prices cancel from the equal-weight invariant. Flooring the input
        // reserve's value from 1.5 to 1 previously paid 99 B and reduced this product.
        assertGe(tokenA.balanceOf(maker) * tokenB.balanceOf(maker), 300e18);
    }

    function test_ExactOutPreservesInvariantWithFractionalInputReserve() public {
        feedA.setAnswer(0.5e18, block.timestamp);
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        tokenA.burn(maker, INITIAL_BALANCE - 3);
        tokenB.burn(maker, INITIAL_BALANCE - 100e18);

        _swapExactOut(order, 99e18);

        assertGe(tokenA.balanceOf(maker) * tokenB.balanceOf(maker), 300e18);
    }

    /// @dev No longer fuzzes a zero-fee order (withFee=false) alongside a fee-bearing one --
    ///      PortfolioManagerArgsCodec.MIN_FEE_BPS makes zero-fee strategies unbuildable, so that's
    ///      no longer a reachable state worth covering here.
    function testFuzz_FractionalReservesPreserveSettledInvariant(
        uint256 balanceIn,
        uint256 balanceOut,
        uint256 amount,
        bool exactIn
    ) public {
        balanceIn = bound(balanceIn, 3, 1e6);
        balanceOut = bound(balanceOut, 8, INITIAL_BALANCE);
        feedA.setAnswer(0.5e18, block.timestamp);
        feedB.setAnswer(0.75e18, block.timestamp);
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        tokenA.burn(maker, INITIAL_BALANCE - balanceIn);
        tokenB.burn(maker, INITIAL_BALANCE - balanceOut);

        if (exactIn) {
            // Keep output nonzero even at the smallest reserve and after fee rounding.
            amount = bound(amount, balanceIn + 4, 10 * balanceIn);
            _swapExactIn(order, amount);
        } else {
            amount = bound(amount, 1, balanceOut / 2);
            // Small output reserves can require much more native input than output.
            tokenA.mint(address(taker), 10 * balanceIn + 100);
            _swapExactOut(order, amount);
        }

        // Uses settled native balances, independent of rounded oracle values or powers.
        assertGe(tokenA.balanceOf(maker) * tokenB.balanceOf(maker), balanceIn * balanceOut);
        assertGt(tokenB.balanceOf(maker), 0);
    }

    function test_ExactOutRoundsRequestedOutputValueUp() public {
        feedB.setAnswer(0.5e18, block.timestamp);
        // The fee here only affects amountIn, never the requested amountOut, and can only help
        // (not hurt) the >= invariant check below, so a mandatory nonzero fee changes nothing
        // this test actually asserts.
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        tokenA.burn(maker, INITIAL_BALANCE - 100);
        tokenB.burn(maker, INITIAL_BALANCE - 100);

        // Three output units are worth 1.5 value units. Flooring that request to one
        // charges only three input units, violating (100 + input) * (100 - 3) >= 100^2.
        // Constant prices cancel from this equal-weight invariant, so native balances
        // provide an independent integer oracle without using the production pricing math.
        (, uint256 amountOut) = _swapExactOut(order, 3);

        assertEq(amountOut, 3);
        assertGe(
            tokenA.balanceOf(maker) * tokenB.balanceOf(maker),
            100 * 100,
            "rounding output value down must not decrease the settled invariant"
        );
    }

    function test_ExactOutRoundsRequiredNativeInputUp() public {
        feedA.setAnswer(2e18, block.timestamp);
        // Same reasoning as test_ExactOutRoundsRequestedOutputValueUp.
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        tokenA.burn(maker, INITIAL_BALANCE - 100);
        tokenB.burn(maker, INITIAL_BALANCE - 100);

        // The conservative curve quote requires three value units, or 1.5 input units.
        // Paying only one native unit would leave 101 * 99 < 100^2 in the maker's wallet.
        (, uint256 amountOut) = _swapExactOut(order, 1);

        assertEq(amountOut, 1);
        assertGe(
            tokenA.balanceOf(maker) * tokenB.balanceOf(maker),
            100 * 100,
            "rounding native input down must not decrease the settled invariant"
        );
    }

    /// @dev At the minimum LP fee (0.5%), a clean exact-out fill below ~1,200 raw input-token
    ///      units used to floor every role's cut to zero independently, despite both the protocol
    ///      and revenue-share roles having a positive rate.
    function test_DustSafeShareEnsuresSmallExactOutFillStillPaysPositiveRateRoles() public {
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        tokenA.mint(address(taker), 1_000_000); // headroom beyond _swapExactOut's own small top-up

        (, uint256 amountOut) = _swapExactOut(order, 100);

        assertEq(amountOut, 100);
        assertGe(tokenA.balanceOf(router.protocolTreasury()), 1, "protocol must receive at least 1 wei");
        assertGe(tokenA.balanceOf(router.revenueShareTreasury()), 1, "revenue share must receive at least 1 wei");
        assertGe(tokenA.balanceOf(router.operatorTreasury()), 1, "operator must receive at least 1 wei");
    }

    /// @dev _dustSafeShare's per-role floor isn't bounded by fullAmountIn: with 3 positive-rate
    ///      roles each forced to at least 1 wei, a fullAmountIn too small to cover all three must
    ///      revert outright, not underflow netAmountIn or silently settle for a degenerate trade.
    function test_ExactInRevertsWhenAmountTooSmallForTheMandatoryFeeFloor() public {
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);
        tokenA.mint(address(taker), 4); // fund the taker before arming expectRevert

        vm.expectRevert(
            abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapAmountTooSmallForFeeFloor.selector, 2, 3)
        );
        taker.swap(order, address(tokenA), address(tokenB), 2, _exactInTakerData());
    }

    function test_ProtocolFeeSkipsWhenMakerUnderfundedExactOut() public {
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);

        // Ship zero ledger for tokenA -- none of the three fee pulls can be covered at all.
        _shipOrder(order, 0);

        vm.recordLogs();
        (, uint256 amountOut) = _swapExactOut(order, SWAP_AMOUNT);
        assertEq(amountOut, SWAP_AMOUNT, "swap still completes even though all three fee pulls were skipped");
        assertEq(tokenA.balanceOf(router.protocolTreasury()), 0, "DAO gets nothing");
        assertEq(tokenA.balanceOf(router.operatorTreasury()), 0, "Bleu gets nothing");
        assertEq(tokenA.balanceOf(router.revenueShareTreasury()), 0, "1inch's revenue share gets nothing");

        Vm.Log[] memory logs = vm.getRecordedLogs();
        uint256 skippedEvents = 0;
        for (uint256 i = 0; i < logs.length; i++) {
            if (logs[i].topics.length > 0 && logs[i].topics[0] == Fee.ProtocolFeeSkipped.selector) {
                skippedEvents++;
            }
        }
        assertEq(skippedEvents, 3, "one ProtocolFeeSkipped per recipient");
    }

    /// @dev Used to compare a zero-fee order against LOW_TIER_FEE_BPS to prove the LP's own fee
    ///      has a real effect; PortfolioManagerArgsCodec.MIN_FEE_BPS removed the zero-fee baseline
    ///      entirely, so this now compares two nonzero fees instead -- a larger LP fee must still
    ///      reduce quoted output further than a smaller one.
    function test_LpOwnCurveFeeStillAppliesOnTopOfProtocolFee() public {
        uint256 snapshot = vm.snapshotState();

        ISwapVM.Order memory lowFeeOrder = _buildOrder(LOW_TIER_FEE_BPS);
        _shipOrder(lowFeeOrder, INITIAL_BALANCE);
        (, uint256 amountOutLowLpFee) = _swapExactIn(lowFeeOrder, SWAP_AMOUNT);

        vm.revertToState(snapshot);

        ISwapVM.Order memory highFeeOrder = _buildOrder(HIGH_TIER_FEE_BPS);
        _shipOrder(highFeeOrder, INITIAL_BALANCE);
        (, uint256 amountOutHighLpFee) = _swapExactIn(highFeeOrder, SWAP_AMOUNT);

        // Restore identical balances to isolate the effect of the LP fee.
        assertLt(
            amountOutHighLpFee, amountOutLowLpFee, "a larger LP curve fee must strictly reduce quoted output further"
        );
    }

    /// @notice Aqua rejects unshipped tokens before PM dispatch.
    function test_RevertsWhenTakerRequestsTokenOutsideDeclaredUniverse() public {
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);
        bytes32 strategyHash = _shipOrder(order, INITIAL_BALANCE);

        TokenMock outsideToken = new TokenMock("Outside", "OUT");
        bytes memory takerData = _exactInTakerData();

        outsideToken.mint(address(taker), SWAP_AMOUNT * 2);
        vm.expectRevert(
            abi.encodeWithSelector(
                IAqua.SafeBalancesForTokenNotInActiveStrategy.selector,
                maker,
                address(router),
                strategyHash,
                address(outsideToken)
            )
        );
        taker.swap(order, address(outsideToken), address(tokenB), SWAP_AMOUNT, takerData);
    }

    /// @notice Aqua permits a shipped token that the encoded PM universe does not declare.
    /// @dev Attest two tokens, then ship three. Attestation does not bind ship()'s later token list.
    ///      Aqua accepts the token, but PM's _resolve rejects it.
    function test_RevertsWhenShippedTokenIsMissingFromPmsOwnDeclaredUniverse() public {
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);

        TokenMock tokenC = new TokenMock("Token C", "TKC");
        tokenA.mint(maker, INITIAL_BALANCE);
        tokenB.mint(maker, INITIAL_BALANCE);
        tokenC.mint(maker, INITIAL_BALANCE);
        vm.startPrank(maker);
        tokenA.approve(address(aqua), type(uint256).max);
        tokenB.approve(address(aqua), type(uint256).max);
        tokenC.approve(address(aqua), type(uint256).max);
        vm.stopPrank();

        address[] memory declaredTokens = new address[](2);
        declaredTokens[0] = address(tokenA);
        declaredTokens[1] = address(tokenB);
        strategyValidator.attestBuildParameters(order, declaredTokens, new string[](0));

        address[] memory tokens = new address[](3);
        tokens[0] = address(tokenA);
        tokens[1] = address(tokenB);
        tokens[2] = address(tokenC);
        uint256[] memory amounts = new uint256[](3);
        amounts[0] = INITIAL_BALANCE;
        amounts[1] = INITIAL_BALANCE;
        amounts[2] = INITIAL_BALANCE;

        vm.prank(maker);
        aqua.ship(address(router), abi.encode(order), tokens, amounts);

        bytes memory takerData = _exactInTakerData();
        tokenC.mint(address(taker), SWAP_AMOUNT * 2);
        vm.expectRevert(
            abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapTokenNotDeclared.selector, address(tokenC))
        );
        taker.swap(order, address(tokenC), address(tokenB), SWAP_AMOUNT, takerData);
    }

    function test_RevertsWhenStrategyWasNeverAttested() public {
        ISwapVM.Order memory order = _buildOrder(LOW_TIER_FEE_BPS);

        tokenA.mint(maker, INITIAL_BALANCE);
        tokenB.mint(maker, INITIAL_BALANCE);
        vm.startPrank(maker);
        tokenA.approve(address(aqua), type(uint256).max);
        tokenB.approve(address(aqua), type(uint256).max);
        vm.stopPrank();

        address[] memory tokens = new address[](2);
        tokens[0] = address(tokenA);
        tokens[1] = address(tokenB);
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = INITIAL_BALANCE;
        amounts[1] = INITIAL_BALANCE;

        // Ships directly, skipping strategyValidator.attestBuildParameters entirely -- exactly what
        // a caller that never went through the recommended multicall batch would do.
        vm.prank(maker);
        aqua.ship(address(router), abi.encode(order), tokens, amounts);

        bytes memory takerData = _exactInTakerData();
        tokenA.mint(address(taker), SWAP_AMOUNT * 2);
        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapBuildParametersNotAttested.selector, router.hash(order)
            )
        );
        taker.swap(order, address(tokenA), address(tokenB), SWAP_AMOUNT, takerData);
    }

    /// @notice Hand-packed programs still pay the DAO/revenue-share/Bleu split when they execute the PM curve opcode.
    function test_ProtocolFeeIsMandatoryEvenBypassingOurProgramBuilder() public {
        ISwapVM.Order memory order = _buildOrderFromHandCraftedProgram(LOW_TIER_FEE_BPS);
        _shipOrder(order, INITIAL_BALANCE);

        _swapExactIn(order, SWAP_AMOUNT);

        uint256 expectedDaoAmount =
            SWAP_AMOUNT * PortfolioManagerFee.shareBps(LOW_TIER_FEE_BPS, FEE_RATE_BPS) / FEE_BPS_SCALE;
        uint256 expectedBleuAmount = expectedDaoAmount;
        uint256 expectedRevenueShareAmount =
            SWAP_AMOUNT * PortfolioManagerFee.shareBps(LOW_TIER_FEE_BPS, REVENUE_SHARE_RATE_BPS) / FEE_BPS_SCALE;
        assertEq(
            tokenA.balanceOf(router.protocolTreasury()),
            expectedDaoAmount,
            "the DAO still gets its cut even though this order's program bytes were hand-packed, never built by PortfolioManagerProgramBuilder"
        );
        assertEq(
            tokenA.balanceOf(router.operatorTreasury()),
            expectedBleuAmount,
            "Bleu still gets its cut even though this order's program bytes were hand-packed, never built by PortfolioManagerProgramBuilder"
        );
        assertEq(
            tokenA.balanceOf(router.revenueShareTreasury()),
            expectedRevenueShareAmount,
            "1inch's revenue share still gets its cut even though this order's program bytes were hand-packed, never built by PortfolioManagerProgramBuilder"
        );
    }
}
