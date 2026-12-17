// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {AggregatorV3Interface} from "./interfaces/AggregatorV3Interface.sol";
import {BaseVault} from "./BaseVault.sol";

/// @title NaiveVault
/// @notice The same vault as GuardedVault, but the loan limit never looks at the feed's age.
contract NaiveVault is BaseVault {
    /// @notice Loan limit for every borrow: 75%.
    uint256 public constant LOAN_LIMIT_BPS = 7500;

    constructor(IERC20 stock_, IERC20 usdc_, AggregatorV3Interface feed_) BaseVault(stock_, usdc_, feed_) {}

    /// @dev `updatedAt` is ignored on purpose. A price frozen at Friday's close
    ///      still gets a 75% loan. This is the vulnerability.
    function _loanLimitBps(uint256) internal pure override returns (uint256) {
        return LOAN_LIMIT_BPS;
    }
}
