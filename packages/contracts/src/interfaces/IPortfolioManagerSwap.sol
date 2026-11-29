// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

/// @title IPortfolioManagerSwap
/// @notice Errors and events for the internal PM instruction, exposed separately for tooling.
interface IPortfolioManagerSwap {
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
    /// @dev Only PROTOCOL_ADMIN may update the DAO's own fee rate or treasury.
    error PortfolioManagerSwapOnlyProtocolAdmin();
    /// @dev Only OPERATOR may update Bleu/Trim's own fee rate or treasury.
    error PortfolioManagerSwapOnlyOperator();
    /// @dev Only REVENUE_SHARE_ADMIN may update 1inch's revenue-share rate or treasury.
    error PortfolioManagerSwapOnlyRevenueShareAdmin();
    /// @dev A fee rate at or above 100% (PM_BPS) is nonsensical regardless of how it combines
    ///      with the other two rates.
    error PortfolioManagerSwapFeeRateTooHigh(uint32 rateBps);
    /// @dev Sum of all three rates must stay below feeBps's PM_BPS budget, else exact-out
    ///      underflows netBps -- each rate alone can pass PortfolioManagerSwapFeeRateTooHigh's
    ///      own check and still combine past PM_BPS with the other two.
    error PortfolioManagerSwapCombinedFeeRateTooHigh(uint256 combinedBps);

    event ProtocolTreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event ProtocolFeeRateUpdated(uint32 oldRateBps, uint32 newRateBps);
    event OperatorTreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event OperatorFeeRateUpdated(uint32 oldRateBps, uint32 newRateBps);
    event RevenueShareTreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event RevenueShareRateUpdated(uint32 oldRateBps, uint32 newRateBps);
}
