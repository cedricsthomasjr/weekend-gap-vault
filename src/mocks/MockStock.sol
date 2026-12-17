// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title MockStock
/// @notice Fake tokenized stock used as collateral in the vault.
/// @dev This is not a real stock and not a claim on a company. 18 decimals.
contract MockStock is ERC20 {
    constructor() ERC20("Mock Stock", "STOCK") {}

    /// @notice Create `amount` tokens and give them to `to`.
    /// @dev Open minting is testnet only. A real token would restrict who can mint.
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice 18 decimals, the ERC-20 default. Written out so it sits next to MockUSDC's 6.
    /// @dev This number is for display and for the vault's pricing math. `transfer`
    ///      moves the raw amount and does not scale by `decimals`.
    function decimals() public pure override returns (uint8) {
        return 18;
    }
}
