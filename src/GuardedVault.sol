// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AggregatorV3Interface} from "./interfaces/AggregatorV3Interface.sol";
import {BaseVault} from "./BaseVault.sol";

/// @title GuardedVault
/// @notice The same vault as NaiveVault, but an old price lowers the loan limit
///         and a very old price cannot be used to borrow.
contract GuardedVault is BaseVault {
    /// @notice `updatedAt` is too old to borrow against, or to withdraw stock while a loan is open.
    error StalePrice(uint256 updatedAt);

    /// @notice Loan limit while the price is at most 1 hour old: 75%.
    /// @dev Same cap as the naive vault, so a live price lends the same amount.
    ///      The cost is the first hour after the market closes: the feed has
    ///      already stopped, and this vault still lends 75%.
    uint256 public constant FRESH_LIMIT_BPS = 7500;

    /// @notice A price this old, or newer, is treated as fresh.
    /// @dev One hour allows a feed that updates during the trading day to miss
    ///      a heartbeat without cutting the loan. Shorter would haircut normal
    ///      delays. Longer would leave the full 75% loan in place deeper into Friday night.
    uint256 public constant FRESH_PRICE_PERIOD = 1 hours;

    /// @notice Loan limit while the price is older than 1 hour and at most 4 days old: 50%.
    /// @dev A weekend sits in this band, so the vault still lends against a frozen
    ///      Friday close, but only at half. 50% of $100 survives a fall to $50.
    ///      An open at $40 still leaves bad debt. A lower cap would shut lending
    ///      off for every weekend, including ones where the stock barely moved.
    uint256 public constant STALE_LIMIT_BPS = 5000;

    /// @notice Past this age the price is rejected by `_loanLimitBps`.
    /// @dev Four days covers a long weekend, then stops. After that the feed is
    ///      treated as dead: new loans, and withdrawals that still have debt, revert.
    ///      Repay does not use this limit. A withdrawal with no debt does not read the feed.
    uint256 public constant MAX_PRICE_AGE = 4 days;

    constructor(IERC20 stock_, IERC20 usdc_, AggregatorV3Interface feed_) BaseVault(stock_, usdc_, feed_) {}

    /// @dev Age is `block.timestamp - updatedAt`.
    ///      age <= 1 hour            -> 75%
    ///      age <= 4 days            -> 50%
    ///      older than 4 days        -> revert
    ///      Exactly 1 hour is still fresh. Exactly 4 days is still the 50% band.
    function _loanLimitBps(uint256 updatedAt) internal view override returns (uint256) {
        uint256 age = block.timestamp - updatedAt;
        // These comparisons are the loan rule. A validator can nudge the clock by
        // seconds, not across a one-hour or four-day boundary.
        // forge-lint: disable-next-line(block-timestamp)
        if (age <= FRESH_PRICE_PERIOD) {
            return FRESH_LIMIT_BPS;
        }
        // forge-lint: disable-next-line(block-timestamp)
        if (age <= MAX_PRICE_AGE) {
            return STALE_LIMIT_BPS;
        }
        revert StalePrice(updatedAt);
    }
}
