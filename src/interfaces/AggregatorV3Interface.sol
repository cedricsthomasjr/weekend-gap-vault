// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title AggregatorV3Interface
/// @notice The functions a Chainlink price feed exposes to readers.
/// @dev Defined in this repo on purpose. We do not install the Chainlink package.
///      Names and types match Chainlink's AggregatorV3Interface.
interface AggregatorV3Interface {
    /// @notice Decimal places used by the price. USD feeds use 8.
    function decimals() external view returns (uint8);

    /// @notice Human-readable feed name, such as "Mock Stock / USD".
    function description() external view returns (string memory);

    /// @notice Feed contract version.
    function version() external view returns (uint256);

    /// @notice Read one stored price round.
    /// @param _roundId The round to read.
    /// @return roundId The round that was returned.
    /// @return answer The price. Signed, because Chainlink uses int256.
    /// @return startedAt When this round began, as a Unix timestamp.
    /// @return updatedAt When the price was written, as a Unix timestamp.
    /// @return answeredInRound The round that produced `answer`.
    function getRoundData(uint80 _roundId)
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);

    /// @notice Read the newest round. The vault will use `answer` and `updatedAt`.
    /// @return roundId The newest round id.
    /// @return answer The newest price.
    /// @return startedAt When the newest round began.
    /// @return updatedAt When the newest price was written.
    /// @return answeredInRound The round that produced `answer`.
    function latestRoundData()
        external
        view
        returns (uint80 roundId, int256 answer, uint256 startedAt, uint256 updatedAt, uint80 answeredInRound);
}
