// SPDX-License-Identifier: LicenseRef-Degensoft-Aqua-Source-1.1
pragma solidity 0.8.30;

/// @custom:license-url https://github.com/1inch/aqua/blob/main/LICENSES/Aqua-Source-1.1.txt

/// @title IBasketScopeGuard
/// @notice PM-specific Guard interface. Safe interfaces declare the transaction and module hooks.
interface IBasketScopeGuard {
    error TokenBasketLengthMismatch();
    error BasketIdZeroReserved();
    /// @dev The constructor used to let a later entry for the same token silently overwrite an
    ///      earlier one, so `tokens=[A,B,A]`/`basketIds=[1,2,2]` left A and B in the same basket
    ///      despite the caller's own input declaring A as basket 1 first.
    error ConflictingBasketAssignment(address token, uint256 existingBasketId, uint256 newBasketId);
    /// @dev Nothing previously checked that Safe hook calls (checkTransaction/
    ///      checkModuleTransaction) actually came from the `SAFE` this Guard was configured for --
    ///      a Guard accidentally installed on a different Safe would still evaluate using the
    ///      wrong strategy hash/basket mapping.
    error UnauthorizedCaller(address caller);
    error EmptyTokenList();
    error TokenNotInAnyBasket(address token);
    error CrossBasketStrategyForbidden(address tokenA, address tokenB);

    /// @notice The Aqua core contract this guard watches `ship()` calls to.
    function AQUA() external view returns (address);

    /// @notice The Safe this guard is installed on.
    function SAFE() external view returns (address);

    /// @notice The exact `keccak256(strategy)` of this LP's already-parameterized PM strategy,
    ///         computed off-chain before this guard is deployed.
    function TRUSTED_PM_STRATEGY_HASH() external view returns (bytes32);

    /// @notice The PM router app address a `ship()` call must target to use the cross-basket
    ///         exemption. The strategy hash alone does not identify which app will run it.
    function TRUSTED_PM_ROUTER() external view returns (address);

    /// @notice `basketOf[token] == 0` means the token is outside the declared universe.
    function basketOf(address token) external view returns (uint256);

    /// @notice Reverts unless called by this Guard's own configured SAFE -- meant to run as the
    ///         step immediately before `Safe.setGuard(address(this))` in the same atomic batch,
    ///         so a Guard built for the wrong Safe address can never actually be installed.
    function requireBoundToCaller() external view;
}
