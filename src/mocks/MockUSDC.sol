// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title MockUSDC
/// @notice Fake USDC, the asset the vault lends out.
/// @dev This is not Circle's USDC. The 6 decimals match real USDC.
contract MockUSDC is ERC20 {
    constructor() ERC20("Mock USDC", "USDC") {}

    /// @notice Create `amount` tokens and give them to `to`.
    /// @dev Open minting is testnet only. A real token would restrict who can mint.
    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice 6 decimals, matching real USDC. 1 USDC is 1_000_000 units.
    /// @dev This number is for display and for the vault's pricing math. `transfer`
    ///      moves the raw amount and does not scale by `decimals`.
    function decimals() public pure override returns (uint8) {
        return 6;
    }
}
