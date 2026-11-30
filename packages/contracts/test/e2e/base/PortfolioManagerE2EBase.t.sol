// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {Aqua} from "aqua/Aqua.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {Safe} from "safe-smart-account/contracts/Safe.sol";
import {Enum} from "safe-smart-account/contracts/libraries/Enum.sol";
import {MultiSendCallOnly} from "safe-smart-account/contracts/libraries/MultiSendCallOnly.sol";
import {ISwapVM} from "swap-vm/interfaces/ISwapVM.sol";
import {MakerTraitsLib} from "swap-vm/libs/MakerTraits.sol";
import {TakerTraitsLib} from "swap-vm/libs/TakerTraits.sol";

import {AquaE2EBase} from "./AquaE2EBase.t.sol";
import {PortfolioManagerRouter} from "../../../src/PortfolioManagerRouter.sol";
import {PortfolioManagerArgsCodec} from "../../../src/utils/PortfolioManagerArgsCodec.sol";
import {PortfolioManagerProgramBuilder} from "../../../src/utils/PortfolioManagerProgramBuilder.sol";
import {PortfolioManagerStrategyValidator} from "../../../src/PortfolioManagerStrategyValidator.sol";
import {PortfolioManagerTokenRegistry} from "../../../src/utils/PortfolioManagerTokenRegistry.sol";
import {PortfolioManagerFeedRegistry} from "../../../src/utils/PortfolioManagerFeedRegistry.sol";
import {IPortfolioManagerSwap} from "../../../src/interfaces/IPortfolioManagerSwap.sol";
import {MockTaker} from "../../../lib/swap-vm/test/mocks/MockTaker.sol";

/// @notice Deploys PM contracts and a WETH/DAI Safe with two single-member groups on the Base fork.
/// @dev This fixture omits the Guard to isolate pricing and fees. BasketScopeGuardE2E tests Guard behavior.
abstract contract PortfolioManagerE2EBase is AquaE2EBase {
    uint256 internal constant INITIAL_BALANCE = 100_000e18;
    uint256 internal constant FEE_BPS_SCALE = 1e9;

    /// @dev Real Chainlink Base heartbeats, confirmed on-chain (BLEUDEV-412/ADR-0018 and
    ///      packages/addresses/base-mainnet-feeds.json): ETH/USD updates every 1200s; DAI/USD,
    ///      a stablecoin feed, almost never moves enough to trigger an early update, so it
    ///      waits out its full 86400s heartbeat round after round in practice.
    uint32 internal constant MAJOR_MAX_STALENESS = 1200;
    uint32 internal constant STABLE_MAX_STALENESS = 86400;

    /// @dev PortfolioManagerArgsCodec.MIN_FEE_BPS's own floor -- used here as "a baseline valid
    ///      fee", not to exercise any tier math (the DAO's and Bleu/Trim's rates are each a flat
    ///      share of feeBps, configured at construction, no tiering).
    uint32 internal constant LOW_TIER_FEE_BPS = 0.5e9 / 100; // 0.5%, the floor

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

    /// @dev WETH predeploy address, standard across every OP-stack chain (Base included).
    address internal constant WETH_BASE = 0x4200000000000000000000000000000000000006;
    /// @dev DAI on Base — https://basescan.org/token/0x50c5725949a6f0c72e6c4a641f24049a917db0cb
    address internal constant DAI_BASE = 0x50c5725949A6F0c72E6C4a641F24049A917DB0Cb;
    /// @dev Chainlink ETH/USD on Base — https://basescan.org/address/0x71041dddad3595f9ced3dccfbe3d1f4b0a16bb70
    address internal constant ETH_USD_FEED_BASE = 0x71041dddad3595F9CEd3DcCFBe3D1F4b0a16Bb70;
    /// @dev Chainlink DAI/USD on Base — https://basescan.org/address/0x591e79239a7d679378ec8c847e5038150364c78f
    address internal constant DAI_USD_FEED_BASE = 0x591e79239a7d679378eC8c847e5038150364C78F;

    PortfolioManagerRouter internal router;
    Safe internal pmSafe;
    IERC20 internal pmTokenA;
    IERC20 internal pmTokenB;
    MockTaker internal taker;
    PortfolioManagerStrategyValidator internal strategyValidator;
    PortfolioManagerTokenRegistry internal tokenRegistry;
    PortfolioManagerFeedRegistry internal feedRegistry;
    MultiSendCallOnly internal multiSendCallOnly;

    PortfolioManagerArgsCodec.Group[] internal groups;

    function setUp() public virtual override {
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
        pmSafe = _newSafe(1); // distinct salt nonce from BasketScopeGuardE2E's/the multi-token fixture's Safes

        pmTokenA = IERC20(WETH_BASE);
        pmTokenB = IERC20(DAI_BASE);
        taker = new MockTaker(aqua, router, address(this));

        groups.push(_singleMemberGroup(0.5e18, address(pmTokenA), ETH_USD_FEED_BASE, MAJOR_MAX_STALENESS));
        groups.push(_singleMemberGroup(0.5e18, address(pmTokenB), DAI_USD_FEED_BASE, STABLE_MAX_STALENESS));
    }

    function _singleMemberGroup(uint256 weight, address token, address feed, uint32 maxStaleness)
        internal
        returns (PortfolioManagerArgsCodec.Group memory)
    {
        PortfolioManagerArgsCodec.Member[] memory members = new PortfolioManagerArgsCodec.Member[](1);
        members[0] = PortfolioManagerArgsCodec.Member({
            tokenIndex: tokenRegistry.register(token), feedIndex: feedRegistry.register(feed, maxStaleness)
        });
        return PortfolioManagerArgsCodec.Group({weight: weight, members: members});
    }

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

    /// @dev Fund the Safe with deal(), approve Aqua, then ship from the Safe.
    /// @param tokenInLedgerAmount TokenA authorization, independent of its INITIAL_BALANCE real funding.
    function _fundAndShip(ISwapVM.Order memory order, uint256 tokenInLedgerAmount) internal returns (bytes32) {
        deal(address(pmTokenA), address(pmSafe), INITIAL_BALANCE);
        deal(address(pmTokenB), address(pmSafe), INITIAL_BALANCE);

        vm.prank(address(pmSafe));
        pmTokenA.approve(address(aqua), type(uint256).max);
        vm.prank(address(pmSafe));
        pmTokenB.approve(address(aqua), type(uint256).max);

        address[] memory tokens = new address[](2);
        tokens[0] = address(pmTokenA);
        tokens[1] = address(pmTokenB);
        uint256[] memory amounts = new uint256[](2);
        amounts[0] = tokenInLedgerAmount;
        amounts[1] = INITIAL_BALANCE;

        bool ok = _shipOnly(order, tokens, amounts);
        require(ok, "ship through PM Safe failed");

        bytes32 strategyHash = keccak256(abi.encode(order));
        assertEq(strategyHash, router.hash(order), "strategy hash must match order hash");
        return strategyHash;
    }

    /// @dev Atomically attest and ship from pmSafe through MultiSendCallOnly, preserving the maker as Aqua's caller.
    ///      Makes one external call so callers can target it with expectRevert. Does not fund or approve.
    function _shipOnly(ISwapVM.Order memory order, address[] memory tokens, uint256[] memory amounts)
        internal
        returns (bool)
    {
        bytes memory attestData = abi.encodeCall(
            PortfolioManagerStrategyValidator.attestBuildParameters, (order, tokens, new string[](0))
        );
        bytes memory shipData = abi.encodeCall(Aqua.ship, (address(router), abi.encode(order), tokens, amounts));

        bytes memory batch = abi.encodePacked(
            _encodeMultiSendTx(address(strategyValidator), attestData), _encodeMultiSendTx(address(aqua), shipData)
        );
        bytes memory multiSendData = abi.encodeCall(MultiSendCallOnly.multiSend, (batch));

        vm.prank(deployer);
        return pmSafe.execTransaction(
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

    /// @dev Packed MultiSendCallOnly entry: operation(1), to(20), value(32), dataLength(32), data.
    function _encodeMultiSendTx(address to, bytes memory data) internal pure returns (bytes memory) {
        return abi.encodePacked(uint8(0), to, uint256(0), data.length, data);
    }

    /// @dev Docks a shipped strategy. Aqua.dock() keys its ledger entry on msg.sender as the
    ///      maker, so this must run as pmSafe directly -- no Safe execTransaction needed, since
    ///      dock has no other access-control dependency on the Safe's own code.
    function _dock(bytes32 strategyHash, address[] memory tokens) internal {
        vm.prank(address(pmSafe));
        aqua.dock(address(router), strategyHash, tokens);
    }

    function _swapExactIn(ISwapVM.Order memory order, address tokenIn, address tokenOut, uint256 amount)
        internal
        returns (uint256, uint256)
    {
        bytes memory takerData = TakerTraitsLib.build(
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

        deal(tokenIn, address(taker), amount * 2);
        return taker.swap(order, tokenIn, tokenOut, amount, takerData);
    }
}
