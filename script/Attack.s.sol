// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Script} from "forge-std/Script.sol";
import {console2} from "forge-std/console2.sol";
import {GuardedVault} from "../src/GuardedVault.sol";
import {NaiveVault} from "../src/NaiveVault.sol";
import {MockStock} from "../src/mocks/MockStock.sol";
import {MockStockFeed} from "../src/mocks/MockStockFeed.sol";

/// @notice Runs the weekend-gap attack against both vaults.
/// @dev Sepolia's clock cannot be moved, so this script writes a timestamp 48 hours
///      in the past. That age is past 1 hour and inside 4 days, so GuardedVault lends
///      50% and NaiveVault still lends 75%. Send this from the deployer: that account
///      owns the mock price feed.
contract AttackScript is Script {
    uint256 internal constant ONE_STOCK = 1e18;
    int256 internal constant PRICE_100 = 100e8;
    int256 internal constant PRICE_70 = 70e8;

    error MissingDeployment(string path);
    error NotDeployer(address sender, address deployer);

    function run() external {
        string memory path = string.concat("deployments/", vm.toString(block.chainid), ".json");
        if (!vm.exists(path)) revert MissingDeployment(path);

        string memory json = vm.readFile(path);
        MockStock stock = MockStock(vm.parseJsonAddress(json, ".stock"));
        MockStockFeed feed = MockStockFeed(vm.parseJsonAddress(json, ".feed"));
        NaiveVault naive = NaiveVault(vm.parseJsonAddress(json, ".naiveVault"));
        GuardedVault guarded = GuardedVault(vm.parseJsonAddress(json, ".guardedVault"));
        address deployer = vm.parseJsonAddress(json, ".deployer");

        // msg.sender is the account from --sender or --account. It must own the feed.
        if (msg.sender != deployer) revert NotDeployer(msg.sender, deployer);

        vm.startBroadcast();

        // Friday close, then pretend that update is already 48 hours old.
        feed.setPrice(PRICE_100);
        feed.setPriceWithTimestamp(PRICE_100, block.timestamp - 48 hours);

        // One stock in each vault. Open minting is testnet only.
        stock.mint(msg.sender, 2 * ONE_STOCK);
        stock.approve(address(naive), ONE_STOCK);
        stock.approve(address(guarded), ONE_STOCK);

        naive.deposit(ONE_STOCK);
        uint256 naiveBorrowed = naive.maxBorrow(msg.sender);
        naive.borrow(naiveBorrowed);

        guarded.deposit(ONE_STOCK);
        uint256 guardedBorrowed = guarded.maxBorrow(msg.sender);
        guarded.borrow(guardedBorrowed);

        // Monday: the feed updates to $70.
        feed.setPrice(PRICE_70);

        vm.stopBroadcast();

        console2.log("naive borrowed", naiveBorrowed);
        console2.log("guarded borrowed", guardedBorrowed);
        console2.log("naive bad debt", naive.badDebt(msg.sender));
        console2.log("guarded bad debt", guarded.badDebt(msg.sender));
    }
}
