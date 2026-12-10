// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {Aqua} from "aqua/Aqua.sol";
import {ISwapVM} from "swap-vm/interfaces/ISwapVM.sol";
import {SwapVM} from "swap-vm/SwapVM.sol";
import {MakerTraitsLib} from "swap-vm/libs/MakerTraits.sol";
import {TakerTraitsLib} from "swap-vm/libs/TakerTraits.sol";
import {MockTaker} from "../lib/swap-vm/test/mocks/MockTaker.sol";
import {PortfolioManagerSwapMultiTokenGroupsTest} from "./PortfolioManagerSwapMultiTokenGroups.t.sol";
import {PortfolioManagerProgramBuilder} from "../src/utils/PortfolioManagerProgramBuilder.sol";
import {IPortfolioManagerSwap} from "../src/interfaces/IPortfolioManagerSwap.sol";

/// @dev A taker whose preTransferInCallback, instead of just delivering the swap's input token
///      like MockTaker's own, tries to execute a second, independently shipped order for the
///      same maker mid-settlement -- the exact nested-order attack ADR-0019's lock closes.
contract MaliciousNestedTaker is MockTaker {
    ISwapVM.Order private nestedOrder;
    address private nestedTokenIn;
    address private nestedTokenOut;
    uint256 private nestedAmount;
    bytes private nestedTakerData;
    bool private nestingArmed;

    constructor(Aqua aqua, SwapVM swapVM, address owner_) MockTaker(aqua, swapVM, owner_) {}

    function armNestedSwap(
        ISwapVM.Order calldata order,
        address tokenIn,
        address tokenOut,
        uint256 amount,
        bytes calldata takerData
    ) external onlyOwner {
        nestedOrder = order;
        nestedTokenIn = tokenIn;
        nestedTokenOut = tokenOut;
        nestedAmount = amount;
        nestedTakerData = takerData;
        nestingArmed = true;
    }

    function preTransferInCallback(
        address maker,
        address taker,
        address tokenIn,
        address tokenOut,
        uint256 amountIn,
        uint256 amountOut,
        bytes32 orderHash,
        bytes calldata takerData
    ) public override onlySwapVM {
        if (nestingArmed) {
            nestingArmed = false;
            SWAPVM.swap(nestedOrder, nestedTokenIn, nestedTokenOut, nestedAmount, nestedTakerData);
        }
        super.preTransferInCallback(maker, taker, tokenIn, tokenOut, amountIn, amountOut, orderHash, takerData);
    }
}

/// @notice Proves the per-maker cross-order lock (PortfolioManagerSwap's IMakerHooks
///         implementation, see ADR-0019) closes the nested-order exploit: a taker-controlled
///         callback running a second, independently shipped order for the same maker before the
///         first order's settlement finishes, pricing that second leg against balances the first
///         leg has already stale-priced against.
contract PortfolioManagerSwapCrossOrderLockTest is PortfolioManagerSwapMultiTokenGroupsTest {
    /// @dev Same shape as the base file's _buildOrderWithGroups, but with all four IMakerHooks
    ///      callbacks enabled and targeted at `router` -- the real production order shape this
    ///      app's own buildOrder() (apps/web/src/lib/portfolioManagerEncoding.ts) produces, and
    ///      the only shape that actually arms the cross-order lock.
    function _hookedOrder(uint32 lpFeeBps, uint32 maxDeviationBps) internal view returns (ISwapVM.Order memory) {
        bytes memory program = PortfolioManagerProgramBuilder.build(groups, lpFeeBps, maxDeviationBps);
        return MakerTraitsLib.build(
            MakerTraitsLib.Args({
                maker: maker,
                shouldUnwrapWeth: false,
                useAquaInsteadOfSignature: true,
                allowZeroAmountIn: false,
                receiver: address(0),
                hasPreTransferInHook: true,
                hasPostTransferInHook: true,
                hasPreTransferOutHook: true,
                hasPostTransferOutHook: true,
                preTransferInTarget: address(router),
                preTransferInData: "",
                postTransferInTarget: address(router),
                postTransferInData: "",
                preTransferOutTarget: address(router),
                preTransferOutData: "",
                postTransferOutTarget: address(router),
                postTransferOutData: "",
                program: program
            })
        );
    }

    function _takerData(address takerAddress, bool hasPreTransferInCallback) internal pure returns (bytes memory) {
        return TakerTraitsLib.build(
            TakerTraitsLib.Args({
                taker: takerAddress,
                isExactIn: true,
                shouldUnwrapWeth: false,
                isStrictThresholdAmount: false,
                isFirstTransferFromTaker: false,
                useTransferFromAndAquaPush: false,
                threshold: "",
                to: address(0),
                deadline: 0,
                hasPreTransferInCallback: hasPreTransferInCallback,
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

    function test_NestedSecondOrderForSameMakerRevertsInsteadOfPricingAgainstAStaleFirstLeg() public {
        // Two distinct strategies (distinct maxDeviationBps -> distinct strategyHash) for the
        // same maker -- exactly the "maker running 2+ same-basket strategies" exposure the
        // Cyfrin finding describes. Each gets its own independent Aqua ledger allocation.
        ISwapVM.Order memory order1 = _hookedOrder(5e6, 0);
        ISwapVM.Order memory order2 = _hookedOrder(5e6, 50_000_000); // 5% cap, irrelevant to this tiny nested trade

        // group0 (tokenA+tokenB) must equal group1 (tokenC) at ship time for the validator's own
        // attestation check to pass under order2's nonzero cap -- INITIAL_BALANCE applied evenly
        // to all three tokens is NOT balanced for this fixture's 2-member/1-member group split.
        _shipOrder(order1, 50_000e18, 50_000e18, 100_000e18);
        _shipOrder(order2, 50_000e18, 50_000e18, 100_000e18);

        MaliciousNestedTaker nestedTaker = new MaliciousNestedTaker(aqua, router, address(this));

        // Armed to fire from inside order1's own preTransferInCallback: attempts order2's swap
        // (same maker) while order1's settlement is still mid-flight.
        bytes memory nestedTakerData = _takerData(address(nestedTaker), false);
        nestedTaker.armNestedSwap(order2, address(tokenC), address(tokenA), 10e18, nestedTakerData);

        bytes memory outerTakerData = _takerData(address(nestedTaker), true);

        vm.expectRevert(
            abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapCrossOrderLocked.selector, maker)
        );
        nestedTaker.swap(order1, address(tokenC), address(tokenA), 1_000e18, outerTakerData);
    }

    /// @notice A hooked order's own sequential transfer phases must never self-block, and a
    ///         second, independent hooked order for the same maker must still settle normally in
    ///         a later, non-nested call -- the lock only ever blocks a callback that nests a swap
    ///         while another one for the same maker is still mid-settlement.
    function test_HookedOrdersSettleNormallyWithNoFalseSelfBlock() public {
        ISwapVM.Order memory order1 = _hookedOrder(5e6, 0);
        ISwapVM.Order memory order2 = _hookedOrder(5e6, 50_000_000);

        _shipOrder(order1, 50_000e18, 50_000e18, 100_000e18);
        _shipOrder(order2, 50_000e18, 50_000e18, 100_000e18);

        MockTaker plainTaker = new MockTaker(aqua, router, address(this));

        bytes memory takerData1 = _takerData(address(plainTaker), true);
        tokenC.mint(address(plainTaker), 1_000e18);
        (, uint256 out1) = plainTaker.swap(order1, address(tokenC), address(tokenA), 1_000e18, takerData1);
        assertGt(out1, 0, "a hooked order's own IN/OUT phases must settle normally");

        bytes memory takerData2 = _takerData(address(plainTaker), true);
        tokenC.mint(address(plainTaker), 1_000e18);
        (, uint256 out2) = plainTaker.swap(order2, address(tokenC), address(tokenA), 1_000e18, takerData2);
        assertGt(out2, 0, "a second, independent hooked order for the same maker must also settle normally");
    }
}
