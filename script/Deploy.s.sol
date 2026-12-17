// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {GuardedVault} from "../src/GuardedVault.sol";
import {NaiveVault} from "../src/NaiveVault.sol";
import {MockStock} from "../src/mocks/MockStock.sol";
import {MockStockFeed} from "../src/mocks/MockStockFeed.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";

/// @notice Deploys the mock stock, mock USDC, mock price feed, and both vaults.
/// @dev The stock, USDC, and price feed are mocks. This script gives each vault
///      10,000 mock USDC so it has something to lend. The feed starts with no price.
///      script/Attack.s.sol publishes the prices.
contract DeployScript is Script {
    /// @dev 10,000 USDC, with USDC's 6 decimals.
    uint256 internal constant VAULT_USDC = 10_000e6;

    function run() external {
        vm.startBroadcast();

        MockStock stock = new MockStock();
        MockUSDC usdc = new MockUSDC();
        MockStockFeed feed = new MockStockFeed();
        NaiveVault naive = new NaiveVault(stock, usdc, feed);
        GuardedVault guarded = new GuardedVault(stock, usdc, feed);

        // Open minting is testnet only. The vaults lend this balance; they do not mint.
        usdc.mint(address(naive), VAULT_USDC);
        usdc.mint(address(guarded), VAULT_USDC);

        vm.stopBroadcast();

        console2.log("stock", address(stock));
        console2.log("usdc", address(usdc));
        console2.log("feed", address(feed));
        console2.log("naiveVault", address(naive));
        console2.log("guardedVault", address(guarded));
        console2.log("deployer", msg.sender);

        // The object name stays "deployment" on every call. The returned string is the
        // whole JSON object. The attack script reads this file. The chain id in the
        // filename keeps an Anvil deploy from being used on Sepolia.
        string memory json = "deployment";
        vm.serializeAddress(json, "stock", address(stock));
        vm.serializeAddress(json, "usdc", address(usdc));
        vm.serializeAddress(json, "feed", address(feed));
        vm.serializeAddress(json, "naiveVault", address(naive));
        vm.serializeAddress(json, "guardedVault", address(guarded));
        string memory finalJson = vm.serializeAddress(json, "deployer", msg.sender);

        if (!vm.exists("deployments")) {
            vm.createDir("deployments", false);
        }
        string memory path = string.concat("deployments/", vm.toString(block.chainid), ".json");
        vm.writeJson(finalJson, path);
        console2.log("wrote", path);
    }
}
