// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Ownable} from "@openzeppelin/contracts/access/Ownable.sol";
import {AggregatorV3Interface} from "../interfaces/AggregatorV3Interface.sol";

/// @title MockStockFeed
/// @notice Fake Chainlink feed for the mock stock's USD price.
/// @dev Not a real Chainlink oracle. The owner types the price in.
///      Prices use 8 decimals, same as Chainlink USD feeds.
///      Example: $100 is stored as 100 * 10^8 = 10_000_000_000.
contract MockStockFeed is AggregatorV3Interface, Ownable {
    /// @notice No timestamp was supplied. Chainlink uses 0 to mean "no answer yet".
    error ZeroTimestamp();

    /// @notice `updatedAt` is later than the current block. A future timestamp
    ///         would make an old price look freshly updated.
    error FutureTimestamp(uint256 updatedAt, uint256 blockTimestamp);

    /// @notice This mock only stores the latest round, and this id is not it.
    error UnknownRound(uint80 requestedRoundId);

    // Latest price, 8 decimals. Zero and negative values are allowed here on
    // purpose. The vault is what rejects them, and the tests need a way to
    // publish a bad price.
    int256 private price;

    // Unix time of the last published price. Stays 0 until the first update.
    uint256 private updatedAt;

    // Counts updates: 1, 2, 3, ... Real Chainlink ids also contain a phase
    // number. We only count, because readers of this mock use the latest round.
    uint80 private roundId;

    /// @notice Deployer becomes the owner and is the only account that can set prices.
    constructor() Ownable(msg.sender) {}

    // `pure` because the feed name, version, and decimals are fixed. They never read storage.
    function decimals() external pure returns (uint8) {
        return 8;
    }

    function description() external pure returns (string memory) {
        return "Mock Stock / USD";
    }

    function version() external pure returns (uint256) {
        return 1;
    }

    function getRoundData(uint80 requestedRoundId) external view returns (uint80, int256, uint256, uint256, uint80) {
        // Older rounds are not kept. Round 0 means "nothing published yet".
        if (requestedRoundId == 0 || requestedRoundId != roundId) {
            revert UnknownRound(requestedRoundId);
        }
        return _latestRound();
    }

    function latestRoundData() external view returns (uint80, int256, uint256, uint256, uint80) {
        return _latestRound();
    }

    /// @notice Publish `newPrice` and stamp it with the current block time.
    function setPrice(int256 newPrice) external onlyOwner {
        _publish(newPrice, block.timestamp);
    }

    /// @notice Publish `newPrice` with a timestamp you choose.
    /// @dev Local tests can move time with vm.warp. Sepolia cannot, so the
    ///      attack script uses this to mark a price as already 48 hours old.
    ///      Zero and future timestamps are rejected. An old timestamp is allowed,
    ///      because "this price is stale" is the situation the vault has to handle.
    function setPriceWithTimestamp(int256 newPrice, uint256 newUpdatedAt) external onlyOwner {
        if (newUpdatedAt == 0) revert ZeroTimestamp();
        // The owner picked this timestamp, and the check is "is it in the future?"
        // A validator nudging block time by a few seconds does not change that question.
        // forge-lint: disable-next-line(block-timestamp)
        if (newUpdatedAt > block.timestamp) revert FutureTimestamp(newUpdatedAt, block.timestamp);
        _publish(newPrice, newUpdatedAt);
    }

    function _publish(int256 newPrice, uint256 newUpdatedAt) private {
        price = newPrice;
        updatedAt = newUpdatedAt;
        roundId += 1;
    }

    function _latestRound() private view returns (uint80, int256, uint256, uint256, uint80) {
        // startedAt equals updatedAt: the mock finishes a round in one write.
        // answeredInRound equals roundId: the answer comes from this round.
        return (roundId, price, updatedAt, updatedAt, roundId);
    }
}
