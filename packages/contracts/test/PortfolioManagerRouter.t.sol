// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {Test} from "forge-std/Test.sol";
import {PortfolioManagerRouter} from "../src/PortfolioManagerRouter.sol";
import {IPortfolioManagerSwap} from "../src/interfaces/IPortfolioManagerSwap.sol";

/// @dev A placeholder address can't stand in for the validator anymore: the Router's constructor
///      now calls back into it to assert they share the same token/feed registries (Cyfrin
///      finding -- see PortfolioManagerSwapRegistryMismatch). This mock answers just those two
///      calls, matching whatever registries this test configures.
contract MockStrategyValidator {
    address public tokenRegistry;
    address public feedRegistry;

    constructor(address tokenRegistry_, address feedRegistry_) {
        tokenRegistry = tokenRegistry_;
        feedRegistry = feedRegistry_;
    }
}

/// @notice Constructor wiring isn't exercised by any opcode-dispatch test elsewhere. `weth`
/// isn't asserted: `OnlyWethReceiver` stores it in a private immutable with no accessor.
contract PortfolioManagerRouterTest is Test {
    address internal aqua = address(0xA11CE00000000000000000000000000000000A);
    address internal weth = address(0xB0B0000000000000000000000000000000000B);
    address internal owner = address(0xC0FFEE0000000000000000000000000000000C);
    address internal strategyValidator;
    address internal sequencerUptimeFeed = address(0x5EC000000000000000000000000000000000AD);
    address internal tokenRegistry = address(0x7071E000000000000000000000000000000000);
    address internal feedRegistry = address(0xFEEDBEEF00000000000000000000000000000);
    address internal protocolTreasury = address(0xDA00000000000000000000000000000000000);
    address internal operatorTreasury = address(0x7121000000000000000000000000000000000);
    address internal operator = address(0x7120000000000000000000000000000000000);
    uint32 internal protocolFeeRateBps = 166_666_667;
    uint32 internal operatorFeeRateBps = 166_666_667;
    address internal revenueShareAdmin = address(0x7122000000000000000000000000000000000);
    address internal revenueShareTreasury = address(0xDA20000000000000000000000000000000000);
    uint32 internal revenueShareRateBps = 16_666_667;
    address internal protocolAdmin = address(0x7123000000000000000000000000000000000);

    function setUp() public {
        strategyValidator = address(new MockStrategyValidator(tokenRegistry, feedRegistry));
    }

    /// @dev Indexed to match IPortfolioManagerSwap.FeeRole: Protocol, RevenueShare, Operator.
    function _initialFees() internal view returns (IPortfolioManagerSwap.FeeSlice[3] memory fees) {
        fees[uint256(IPortfolioManagerSwap.FeeRole.Protocol)] =
            IPortfolioManagerSwap.FeeSlice({treasury: protocolTreasury, rateBps: protocolFeeRateBps});
        fees[uint256(IPortfolioManagerSwap.FeeRole.RevenueShare)] =
            IPortfolioManagerSwap.FeeSlice({treasury: revenueShareTreasury, rateBps: revenueShareRateBps});
        fees[uint256(IPortfolioManagerSwap.FeeRole.Operator)] =
            IPortfolioManagerSwap.FeeSlice({treasury: operatorTreasury, rateBps: operatorFeeRateBps});
    }

    function _deploy() internal returns (PortfolioManagerRouter) {
        return new PortfolioManagerRouter(
            aqua,
            weth,
            owner,
            "PM",
            "1",
            strategyValidator,
            sequencerUptimeFeed,
            tokenRegistry,
            feedRegistry,
            protocolAdmin,
            operator,
            revenueShareAdmin,
            _initialFees()
        );
    }

    /// @dev Cyfrin finding: the validator and the Router each took a token/feed registry address
    ///      independently, with nothing checking they were the same instance -- a deploy that
    ///      wired them to different registries would let an attestation resolve a compact index
    ///      through one mapping while pricing resolved it through another.
    function test_ConstructorRevertsWhenValidatorsTokenRegistryDiffersFromRouters() public {
        address wrongTokenRegistry = address(0x7071BAD0000000000000000000000000000000);
        strategyValidator = address(new MockStrategyValidator(wrongTokenRegistry, feedRegistry));

        vm.expectRevert(IPortfolioManagerSwap.PortfolioManagerSwapRegistryMismatch.selector);
        _deploy();
    }

    function test_ConstructorRevertsWhenValidatorsFeedRegistryDiffersFromRouters() public {
        address wrongFeedRegistry = address(0xfEeDbaD0FEEDBAd0fEEdBaD0FEeDBAD0fEedBad0);
        strategyValidator = address(new MockStrategyValidator(tokenRegistry, wrongFeedRegistry));

        vm.expectRevert(IPortfolioManagerSwap.PortfolioManagerSwapRegistryMismatch.selector);
        _deploy();
    }

    function test_ConstructorWiresAquaAndOwnerCorrectly() public {
        PortfolioManagerRouter router = _deploy();

        assertEq(address(router.AQUA()), aqua, "AQUA must be the address passed to the constructor");
        assertEq(router.owner(), owner, "owner (Rescuable/Ownable) must be the address passed to the constructor");
        assertEq(
            router.protocolTreasury(),
            protocolTreasury,
            "protocolTreasury must be the address passed to the constructor"
        );
        assertEq(
            router.operatorTreasury(),
            operatorTreasury,
            "operatorTreasury must be the address passed to the constructor"
        );
        assertEq(router.OPERATOR(), operator, "OPERATOR must be the address passed to the constructor");
        assertEq(
            router.protocolFeeRateBps(),
            protocolFeeRateBps,
            "protocolFeeRateBps must be the rate passed to the constructor"
        );
        assertEq(
            router.operatorFeeRateBps(),
            operatorFeeRateBps,
            "operatorFeeRateBps must be the rate passed to the constructor"
        );
        assertEq(
            router.REVENUE_SHARE_ADMIN(),
            revenueShareAdmin,
            "REVENUE_SHARE_ADMIN must be the address passed to the constructor"
        );
        assertEq(
            router.revenueShareTreasury(),
            revenueShareTreasury,
            "revenueShareTreasury must be the address passed to the constructor"
        );
        assertEq(
            router.revenueShareRateBps(),
            revenueShareRateBps,
            "revenueShareRateBps must be the rate passed to the constructor"
        );
        assertEq(router.PROTOCOL_ADMIN(), protocolAdmin, "PROTOCOL_ADMIN must be the address passed to the constructor");
    }

    function test_ProtocolAdminCanUpdateProtocolTreasury() public {
        PortfolioManagerRouter router = _deploy();
        address newProtocolTreasury = address(0xBEEF);

        vm.prank(protocolAdmin);
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.Protocol, newProtocolTreasury);

        assertEq(router.protocolTreasury(), newProtocolTreasury);
    }

    function test_SetProtocolTreasuryRevertsOnZeroAddress() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(protocolAdmin);
        vm.expectRevert(IPortfolioManagerSwap.PortfolioManagerSwapZeroAddressDependency.selector);
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.Protocol, address(0));
    }

    function test_ProtocolAdminCanUpdateProtocolFeeRateBps() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(protocolAdmin);
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Protocol, 0);

        assertEq(router.protocolFeeRateBps(), 0, "PROTOCOL_ADMIN can lower its own rate, including to zero");
    }

    function test_NonProtocolAdminCannotUpdateProtocolTreasury() public {
        PortfolioManagerRouter router = _deploy();

        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector, IPortfolioManagerSwap.FeeRole.Protocol
            )
        );
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.Protocol, address(0xBEEF));
    }

    function test_NonProtocolAdminCannotUpdateProtocolFeeRateBps() public {
        PortfolioManagerRouter router = _deploy();

        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector, IPortfolioManagerSwap.FeeRole.Protocol
            )
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Protocol, 0);
    }

    function test_NotEvenOperatorCanUpdateProtocolConfig() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(operator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector, IPortfolioManagerSwap.FeeRole.Protocol
            )
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Protocol, 0);
    }

    function test_SetProtocolFeeRateBpsRevertsAtOrAboveOneHundredPercent() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(protocolAdmin);
        vm.expectRevert(abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapFeeRateTooHigh.selector, 1e9));
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Protocol, 1e9);
    }

    function test_OperatorCanUpdateOperatorTreasury() public {
        PortfolioManagerRouter router = _deploy();
        address newOperatorTreasury = address(0xBEEF);

        vm.prank(operator);
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.Operator, newOperatorTreasury);

        assertEq(router.operatorTreasury(), newOperatorTreasury);
    }

    function test_OperatorCanUpdateOperatorFeeRateBps() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(operator);
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Operator, 0);

        assertEq(router.operatorFeeRateBps(), 0, "OPERATOR can lower its own rate, including to zero");
    }

    function test_NonOperatorCannotUpdateOperatorTreasury() public {
        PortfolioManagerRouter router = _deploy();

        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector, IPortfolioManagerSwap.FeeRole.Operator
            )
        );
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.Operator, address(0xBEEF));
    }

    function test_NonOperatorCannotUpdateOperatorFeeRateBps() public {
        PortfolioManagerRouter router = _deploy();

        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector, IPortfolioManagerSwap.FeeRole.Operator
            )
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Operator, 0);
    }

    function test_NotEvenProtocolCanUpdateOperatorConfig() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(protocolAdmin);
        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector, IPortfolioManagerSwap.FeeRole.Operator
            )
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Operator, 0);
    }

    function test_SetOperatorTreasuryRevertsOnZeroAddress() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(operator);
        vm.expectRevert(IPortfolioManagerSwap.PortfolioManagerSwapZeroAddressDependency.selector);
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.Operator, address(0));
    }

    function test_SetOperatorFeeRateBpsRevertsAtOrAboveOneHundredPercent() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(operator);
        vm.expectRevert(abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapFeeRateTooHigh.selector, 1e9));
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Operator, 1e9);
    }

    function test_RevenueShareAdminCanUpdateRevenueShareTreasury() public {
        PortfolioManagerRouter router = _deploy();
        address newRevenueShareTreasury = address(0xBEEF);

        vm.prank(revenueShareAdmin);
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.RevenueShare, newRevenueShareTreasury);

        assertEq(router.revenueShareTreasury(), newRevenueShareTreasury);
    }

    function test_SetRevenueShareTreasuryRevertsOnZeroAddress() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(revenueShareAdmin);
        vm.expectRevert(IPortfolioManagerSwap.PortfolioManagerSwapZeroAddressDependency.selector);
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.RevenueShare, address(0));
    }

    function test_RevenueShareAdminCanUpdateRevenueShareRateBps() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(revenueShareAdmin);
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.RevenueShare, 0);

        assertEq(router.revenueShareRateBps(), 0, "REVENUE_SHARE_ADMIN can lower its own rate, including to zero");
    }

    function test_NonRevenueShareAdminCannotUpdateRevenueShareTreasury() public {
        PortfolioManagerRouter router = _deploy();

        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector,
                IPortfolioManagerSwap.FeeRole.RevenueShare
            )
        );
        router.setFeeTreasury(IPortfolioManagerSwap.FeeRole.RevenueShare, address(0xBEEF));
    }

    function test_NonRevenueShareAdminCannotUpdateRevenueShareRateBps() public {
        PortfolioManagerRouter router = _deploy();

        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector,
                IPortfolioManagerSwap.FeeRole.RevenueShare
            )
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.RevenueShare, 0);
    }

    function test_NotEvenOperatorCanUpdateRevenueShareConfig() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(operator);
        vm.expectRevert(
            abi.encodeWithSelector(
                IPortfolioManagerSwap.PortfolioManagerSwapOnlyFeeAdmin.selector,
                IPortfolioManagerSwap.FeeRole.RevenueShare
            )
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.RevenueShare, 0);
    }

    function test_SetRevenueShareRateBpsRevertsAtOrAboveOneHundredPercent() public {
        PortfolioManagerRouter router = _deploy();

        vm.prank(revenueShareAdmin);
        vm.expectRevert(abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapFeeRateTooHigh.selector, 1e9));
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.RevenueShare, 1e9);
    }

    /// @dev Sums the other two rates up to exactly PM_BPS once this rate is added.
    function test_SetProtocolFeeRateBpsRevertsWhenCombinedWithOtherRatesReachesOneHundredPercent() public {
        PortfolioManagerRouter router = _deploy();
        uint32 tooHighCombined = 1e9 - operatorFeeRateBps - revenueShareRateBps;

        vm.prank(protocolAdmin);
        vm.expectRevert(
            abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapCombinedFeeRateTooHigh.selector, 1e9)
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Protocol, tooHighCombined);
    }

    /// @dev Sums the other two rates up to exactly PM_BPS once this rate is added.
    function test_SetOperatorFeeRateBpsRevertsWhenCombinedWithOtherRatesReachesOneHundredPercent() public {
        PortfolioManagerRouter router = _deploy();
        uint32 tooHighCombined = 1e9 - protocolFeeRateBps - revenueShareRateBps;

        vm.prank(operator);
        vm.expectRevert(
            abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapCombinedFeeRateTooHigh.selector, 1e9)
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.Operator, tooHighCombined);
    }

    /// @dev Sums the other two rates up to exactly PM_BPS once this rate is added.
    function test_SetRevenueShareRateBpsRevertsWhenCombinedWithOtherRatesReachesOneHundredPercent() public {
        PortfolioManagerRouter router = _deploy();
        uint32 tooHighCombined = 1e9 - protocolFeeRateBps - operatorFeeRateBps;

        vm.prank(revenueShareAdmin);
        vm.expectRevert(
            abi.encodeWithSelector(IPortfolioManagerSwap.PortfolioManagerSwapCombinedFeeRateTooHigh.selector, 1e9)
        );
        router.setFeeRateBps(IPortfolioManagerSwap.FeeRole.RevenueShare, tooHighCombined);
    }
}
