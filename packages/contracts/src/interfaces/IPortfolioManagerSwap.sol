// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

/// @title IPortfolioManagerSwap
/// @notice Errors, events, and shared types for the internal PM instruction, exposed separately for tooling.
interface IPortfolioManagerSwap {
    /// @notice Which of the three independently-admin'd cuts carved out of the LP's own `feeBps`:
    ///         the DAO's protocol fee, 1inch's separate revenue share, or Bleu/Trim's operator fee.
    ///         Also `fees`'s own index order on `PortfolioManagerSwap`.
    enum FeeRole {
        Protocol,
        RevenueShare,
        Operator
    }

    /// @notice One fee's mutable state: its payout address and its PM_BPS-scaled rate. Every
    ///         FeeRole has exactly one slot; which admin may change it is looked up by role, not
    ///         stored here -- see `PortfolioManagerSwap`'s three admin immutables.
    struct FeeSlice {
        address treasury;
        uint32 rateBps;
    }

    error PortfolioManagerSwapTokenNotDeclared(address token);
    error PortfolioManagerSwapRecomputeDetected();
    /// @dev PM prices only cross-group swaps.
    error PortfolioManagerSwapSameGroupSwap(uint256 groupIndex);
    /// @dev The output token lacks sufficient native units, even if its group has enough aggregate value.
    error PortfolioManagerSwapInsufficientMemberBalance(address token, uint256 requested, uint256 available);
    /// @dev This trade would move the pair's spot price by more than maxDeviationBps in one
    ///      step (ADR-0016), regardless of where the pair started. spotPriceWad is the rejected
    ///      post-trade spot price, not the pre-trade one.
    error PortfolioManagerSwapExcessivePriceDeviation(uint256 spotPriceWad, uint256 maxDeviationBps);
    /// @dev The validator must attest this order before PM can quote or execute it.
    error PortfolioManagerSwapBuildParametersNotAttested(bytes32 strategyHash);
    /// @dev A zero-address critical dependency would brick swaps (or fail with an
    ///      unrelated, unclear revert) and, being immutable, can never be corrected post-deploy.
    error PortfolioManagerSwapZeroAddressDependency();
    /// @dev The validator and this contract each take a token/feed registry address
    ///      independently; nothing previously checked they were the same instance. A deploy that
    ///      wires them to different registries would let an attestation resolve a compact index
    ///      through one mapping while pricing resolves it through another.
    error PortfolioManagerSwapRegistryMismatch();
    /// @dev Only that FeeRole's own admin (PROTOCOL_ADMIN/REVENUE_SHARE_ADMIN/OPERATOR) may update its treasury or rate.
    error PortfolioManagerSwapOnlyFeeAdmin(FeeRole role);
    /// @dev A fee rate at or above 100% (PM_BPS) is nonsensical regardless of how it combines
    ///      with the other two rates.
    error PortfolioManagerSwapFeeRateTooHigh(uint32 rateBps);
    /// @dev Sum of all three rates must stay below feeBps's PM_BPS budget, else exact-out
    ///      underflows netBps -- each rate alone can pass PortfolioManagerSwapFeeRateTooHigh's
    ///      own check and still combine past PM_BPS with the other two.
    error PortfolioManagerSwapCombinedFeeRateTooHigh(uint256 combinedBps);

    event FeeTreasuryUpdated(FeeRole indexed role, address indexed oldTreasury, address indexed newTreasury);
    event FeeRateUpdated(FeeRole indexed role, uint32 oldRateBps, uint32 newRateBps);
}
