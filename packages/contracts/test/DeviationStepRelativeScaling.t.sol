// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {ISwapVM} from "swap-vm/interfaces/ISwapVM.sol";
import {MakerTraitsLib} from "swap-vm/libs/MakerTraits.sol";
import {PortfolioManagerSwapMultiTokenGroupsTest} from "./PortfolioManagerSwapMultiTokenGroups.t.sol";
import {PortfolioManagerArgsCodec} from "../src/utils/PortfolioManagerArgsCodec.sol";
import {PortfolioManagerProgramBuilder} from "../src/utils/PortfolioManagerProgramBuilder.sol";
import {IPortfolioManagerSwap} from "../src/interfaces/IPortfolioManagerSwap.sol";
import {MockAggregatorV3} from "./OracleAdapter.t.sol";

/// @notice Cyfrin finding: the deviation-step cap scaled its delta by a fixed WAD instead of by
///         the pair's own starting spot price, so the same cap read as wildly different real
///         economic tolerances depending on trade direction when the two groups don't share a
///         numeraire (ADR-0017). Confirms the fix (scale by spBefore instead) restores a cap that
///         reads the same real tolerance in both directions.
contract DeviationStepRelativeScalingTest is PortfolioManagerSwapMultiTokenGroupsTest {
    function _crossNumeraireOrder(uint32 maxDeviationBps) internal returns (ISwapVM.Order memory order) {
        PortfolioManagerArgsCodec.Group[] memory g = new PortfolioManagerArgsCodec.Group[](2);
        PortfolioManagerArgsCodec.Member[] memory a = new PortfolioManagerArgsCodec.Member[](1);
        a[0] = PortfolioManagerArgsCodec.Member({tokenIndex: tokenRegistry.register(address(tokenA)), feedIndex: 0});
        g[0] = PortfolioManagerArgsCodec.Group({weight: 0.5e18, members: a});
        PortfolioManagerArgsCodec.Member[] memory c = new PortfolioManagerArgsCodec.Member[](1);
        c[0] = PortfolioManagerArgsCodec.Member({tokenIndex: tokenRegistry.register(address(tokenC)), feedIndex: 0});
        g[1] = PortfolioManagerArgsCodec.Group({weight: 0.5e18, members: c});
        MockAggregatorV3 bridge = new MockAggregatorV3(18, 2_000e18, block.timestamp);
        PortfolioManagerArgsCodec.Bridge[] memory bridges = new PortfolioManagerArgsCodec.Bridge[](1);
        bridges[0] = PortfolioManagerArgsCodec.Bridge({groupA: 0, groupB: 1, feed: address(bridge), maxStaleness: 1 hours});
        bytes memory program = PortfolioManagerProgramBuilder.build(g, 5_000_000, maxDeviationBps, bridges);
        order = MakerTraitsLib.build(MakerTraitsLib.Args({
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
        }));
    }

    function swapExactInExternal(ISwapVM.Order memory order, address tokenIn, address tokenOut, uint256 amount)
        external
        returns (uint256, uint256)
    {
        return _swapExactIn(order, tokenIn, tokenOut, amount);
    }

    function _shipCrossNumeraireOrder(ISwapVM.Order memory order) internal {
        tokenA.mint(maker, 1e18);
        tokenC.mint(maker, 2_000e18);
        vm.startPrank(maker);
        tokenA.approve(address(aqua), type(uint256).max);
        tokenC.approve(address(aqua), type(uint256).max);
        vm.stopPrank();
        address[] memory tokens = new address[](2);
        tokens[0] = address(tokenA);
        tokens[1] = address(tokenC);
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = 1e18;
        amounts[1] = 2_000e18;
        strategyValidator.requireBalancedWithinTolerance(order, maker);
        strategyValidator.attestBuildParameters(order, tokens, new string[](0));
        vm.prank(maker);
        aqua.ship(address(router), abi.encode(order), tokens, amounts);
    }

    /// @dev This reverse trade moves the real economic price by ~0.1% of the pair's starting
    ///      value -- well under a 1% cap, so it must pass. Under the old absolute-WAD scaling,
    ///      the raw spot-price delta in this direction looked far larger than 1% on its own
    ///      unrelated scale, so this exact trade used to revert.
    function test_SmallReverseTradeNowPassesTheSameRelativeCapInBothDirections() public {
        ISwapVM.Order memory order = _crossNumeraireOrder(10_000_000); // 1%
        _shipCrossNumeraireOrder(order);

        (, uint256 out) = _swapExactIn(order, address(tokenC), address(tokenA), 1e18);
        assertGt(out, 0, "a ~0.1% real price move must pass a 1% relative cap");
    }

    /// @dev The cap must still block a trade that genuinely exceeds it. This forward trade moves
    ///      the real economic price by ~20.9% of the pair's starting value -- well over a 1% cap.
    ///      Under the old absolute-WAD scaling, this direction's raw spot-price delta looked
    ///      small on its own unrelated scale, so this exact trade used to pass incorrectly.
    function test_LargeForwardTradeStillBlockedByTheSameRelativeCap() public {
        ISwapVM.Order memory order = _crossNumeraireOrder(10_000_000); // 1%
        _shipCrossNumeraireOrder(order);

        vm.expectPartialRevert(IPortfolioManagerSwap.PortfolioManagerSwapExcessivePriceDeviation.selector);
        this.swapExactInExternal(order, address(tokenA), address(tokenC), 0.1e18);
    }
}
