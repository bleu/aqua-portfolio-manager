// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

import {ISwapVM} from "swap-vm/interfaces/ISwapVM.sol";

/// @title IPortfolioManagerStrategyValidator
/// @notice Parameter checks and attestation for PM strategies.
interface IPortfolioManagerStrategyValidator {
    error PortfolioManagerStrategyValidatorNotAPortfolioManagerStrategy();
    /// @dev A second curve instruction appears after the leading, validated one -- its own
    ///      arguments were never checked or bound to the attested curve, but the order-wide
    ///      `buildParamsAttested` flag would still cover it. A non-curve trailing instruction
    ///      (e.g. the resolver KYC gate) is unaffected.
    error PortfolioManagerStrategyValidatorTrailingCurveInstruction();
    error PortfolioManagerStrategyValidatorDeclaredTokenNotShipped(address token);
    error PortfolioManagerStrategyValidatorShippedTokenNotDeclared(address token);
    /// @dev A duplicate entry in the shipped `tokens` array -- downstream Aqua accounting and
    ///      PortfolioManagerSwap's own membership resolution both assume one entry per token.
    error PortfolioManagerStrategyValidatorDuplicateShippedToken(address token);
    /// @dev A trailing instruction's opcode byte has no length byte after it (program ends one
    ///      byte short of a valid instruction) -- malformed, not a second valid instruction to
    ///      walk past.
    error PortfolioManagerStrategyValidatorMalformedTrailingInstruction();
    /// @dev A cross-group pair's spot price exceeds the configured deviation from parity --
    ///      the same pairwise check PortfolioManagerSwap applies before every trade between
    ///      these two groups.
    error PortfolioManagerStrategyValidatorExcessivePriceDeviation(
        uint256 groupInIdx, uint256 groupOutIdx, uint256 spotPriceWad, uint256 maxDeviationBps
    );
    /// @dev Portfolio shares are undefined when the declared tokens have zero total value.
    error PortfolioManagerStrategyValidatorEmptyPortfolio();
    /// @dev `groupNames` must be empty (caller declines to name groups) or exactly one name per
    ///      declared group -- anything else can't be a caller's real intent.
    error PortfolioManagerStrategyValidatorGroupNamesLengthMismatch(uint256 namesLength, uint256 groupsLength);

    /// @dev Emitted on every successful attestation, including repeat calls. `groupNames` is a
    ///      display label per group, in group order, or empty if the caller didn't supply any --
    ///      purely informational (not validated against anything on-chain beyond its length).
    event BuildParametersAttested(bytes32 indexed strategyHash, string[] groupNames);

    /// @notice Requires matching token membership in the order and supplied list, in both directions.
    /// @dev The program must start with CURVE_OPCODE. This check does not read balances or prices.
    function requireUniverseMatches(ISwapVM.Order calldata order, address[] calldata tokens) external view;

    /// @notice Requires every cross-group pair's spot price to stay within maxDeviationBps of parity --
    ///         the same metric PortfolioManagerSwap's pre-trade guard checks, so an attested strategy
    ///         is guaranteed tradeable in every direction immediately after shipping.
    /// @dev Zero disables the check. Reads the supplied maker's current balances.
    function requireBalancedWithinTolerance(ISwapVM.Order calldata order, address maker) external view;

    /// @notice Validates parameters and records attestation required by PM quotes and swaps.
    /// @dev Permissionless and idempotent. Does not bind a later ship() token array or guarantee future balances.
    ///      `groupNames` is optional (pass an empty array to skip naming) -- see BuildParametersAttested.
    function attestBuildParameters(
        ISwapVM.Order calldata order,
        address[] calldata tokens,
        string[] calldata groupNames
    ) external;

    /// @notice Whether `attestBuildParameters` has ever succeeded for this `strategyHash`
    ///         (`keccak256(abi.encode(order))` for Aqua-native orders).
    function buildParamsAttested(bytes32 strategyHash) external view returns (bool);

    /// @notice The token registry this validator resolves compact token indices through.
    /// @dev Exists so `PortfolioManagerSwap` can assert at construction time that it was wired to
    ///      the same registry instance as its validator -- see that constructor's own check.
    function tokenRegistry() external view returns (address);

    /// @notice The feed registry this validator resolves compact feed indices through.
    /// @dev Same reasoning as `tokenRegistry` above.
    function feedRegistry() external view returns (address);
}
