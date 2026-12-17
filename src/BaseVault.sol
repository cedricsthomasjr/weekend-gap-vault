// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {AggregatorV3Interface} from "./interfaces/AggregatorV3Interface.sol";

/// @title BaseVault
/// @notice Users deposit the mock stock and borrow mock USDC.
/// @dev NaiveVault and GuardedVault inherit this contract and differ only in
///      `_loanLimitBps`. Debt does not grow: there is no interest. This contract
///      does not mint USDC. It can lend only the USDC already sitting in it.
abstract contract BaseVault is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice Amount must be greater than zero.
    error ZeroAmount();

    /// @notice A token or feed address was the zero address.
    error ZeroAddress();

    /// @notice The feed returned a price that is zero or negative.
    error NonPositivePrice(int256 price);

    /// @notice `requested` USDC is more than the user can borrow right now.
    error BorrowLimitExceeded(uint256 requested, uint256 available);

    /// @notice `requested` USDC is more than the user owes.
    error RepayExceedsDebt(uint256 requested, uint256 owed);

    /// @notice `requested` stock is more than the user has deposited.
    error WithdrawExceedsCollateral(uint256 requested, uint256 posted);

    /// @notice After this withdrawal the remaining stock would not cover the debt
    ///         at the current loan limit.
    error Undercollateralized(uint256 owed, uint256 borrowingPower);

    /// @notice The vault does not hold enough USDC to lend `requested`.
    error InsufficientLiquidity(uint256 available, uint256 requested);

    event Deposit(address indexed user, uint256 stockAmount);
    event Withdraw(address indexed user, uint256 stockAmount);
    event Borrow(address indexed user, uint256 usdcAmount);
    event Repay(address indexed user, uint256 usdcAmount);

    /// @dev 100% = 10_000 basis points. 75% is 7500 because 7500 / 10_000 = 0.75.
    uint256 internal constant BPS = 10_000;

    IERC20 public immutable stock;
    IERC20 public immutable usdc;
    AggregatorV3Interface public immutable feed;

    /// @notice Stock deposited by each user, in the token's raw 18-decimal units.
    mapping(address => uint256) public collateral;

    /// @notice USDC borrowed by each user and not yet repaid, in 6-decimal units.
    mapping(address => uint256) public debt;

    constructor(IERC20 stock_, IERC20 usdc_, AggregatorV3Interface feed_) {
        if (address(stock_) == address(0) || address(usdc_) == address(0) || address(feed_) == address(0)) {
            revert ZeroAddress();
        }
        stock = stock_;
        usdc = usdc_;
        feed = feed_;
    }

    /// @notice Pull `amount` of stock from the caller and record it as collateral.
    /// @dev Does not read the feed. Depositing does not create a loan.
    function deposit(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();

        collateral[msg.sender] += amount;
        emit Deposit(msg.sender, amount);

        stock.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @notice Return `amount` of the caller's stock.
    /// @dev If the caller has no debt, the feed is not read. A price older than
    ///      4 days must still allow that withdrawal. If the caller does have debt,
    ///      the stock left behind must cover that debt at the current loan limit.
    function withdraw(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();

        uint256 posted = collateral[msg.sender];
        if (amount > posted) revert WithdrawExceedsCollateral(amount, posted);

        uint256 owed = debt[msg.sender];
        if (owed != 0) {
            (uint256 price, uint256 updatedAt) = _readPrice();
            uint256 power = _borrowingPower(posted - amount, price, updatedAt);
            if (owed > power) revert Undercollateralized(owed, power);
        }

        collateral[msg.sender] = posted - amount;
        emit Withdraw(msg.sender, amount);

        stock.safeTransfer(msg.sender, amount);
    }

    /// @notice Send `amount` of USDC to the caller and record it as debt.
    function borrow(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();

        uint256 available = maxBorrow(msg.sender);
        if (amount > available) revert BorrowLimitExceeded(amount, available);

        uint256 cash = usdc.balanceOf(address(this));
        if (cash < amount) revert InsufficientLiquidity(cash, amount);

        debt[msg.sender] += amount;
        emit Borrow(msg.sender, amount);

        usdc.safeTransfer(msg.sender, amount);
    }

    /// @notice Take `amount` of USDC from the caller and reduce their debt.
    /// @dev This function does not read the feed. A borrower must be able to repay
    ///      when the price is older than 4 days, zero, or negative.
    function repay(uint256 amount) external nonReentrant {
        if (amount == 0) revert ZeroAmount();

        uint256 owed = debt[msg.sender];
        if (amount > owed) revert RepayExceedsDebt(amount, owed);

        debt[msg.sender] = owed - amount;
        emit Repay(msg.sender, amount);

        usdc.safeTransferFrom(msg.sender, address(this), amount);
    }

    /// @notice How much more USDC `user` can borrow right now.
    /// @dev This is the room left under the limit, not the limit itself.
    ///      If the debt is already at or above the limit, the result is 0.
    function maxBorrow(address user) public view returns (uint256) {
        (uint256 price, uint256 updatedAt) = _readPrice();
        uint256 power = _borrowingPower(collateral[user], price, updatedAt);
        uint256 owed = debt[user];
        if (owed >= power) return 0;
        return power - owed;
    }

    /// @notice USDC value of `user`'s stock at the current feed price.
    /// @dev The loan limit is not applied. One token at $100 is 100 USDC.
    function collateralValue(address user) public view returns (uint256) {
        (uint256 price,) = _readPrice();
        return _usdcValue(collateral[user], price);
    }

    /// @notice Debt that the stock's full current value does not cover.
    /// @dev max(0, debt - collateral value). A $50 loan on stock worth $70 is 0.
    ///      A $75 loan on stock worth $70 is 5 USDC. The loan limit is not used.
    function badDebt(address user) public view returns (uint256) {
        uint256 value = collateralValue(user);
        uint256 owed = debt[user];
        if (owed <= value) return 0;
        return owed - value;
    }

    /// @dev Loan limit in basis points, chosen from the feed timestamp.
    ///      7500 means the user may borrow 75% of the stock's USDC value.
    function _loanLimitBps(uint256 updatedAt) internal view virtual returns (uint256);

    /// @dev Latest price and the time it was written. Reverts if the price is not positive.
    function _readPrice() internal view returns (uint256 price, uint256 updatedAt) {
        // The interface returns five fields. This vault uses the price and the timestamp.
        // forge-lint: disable-next-line(unused-return)
        (, int256 answer,, uint256 time,) = feed.latestRoundData();
        if (answer <= 0) revert NonPositivePrice(answer);
        // `answer` is positive here, so it fits in uint256.
        // forge-lint: disable-next-line(unsafe-typecast)
        price = uint256(answer);
        updatedAt = time;
    }

    /// @dev USDC the vault would lend against `stockAmount` at this price and timestamp.
    function _borrowingPower(uint256 stockAmount, uint256 price, uint256 updatedAt) internal view returns (uint256) {
        return _usdcValue(stockAmount, price) * _loanLimitBps(updatedAt) / BPS;
    }

    /// @dev Convert a stock amount to USDC units at `price`.
    ///
    ///      The stock uses 18 decimals and the feed uses 8, so `stockAmount * price`
    ///      has 26 decimals. USDC uses 6 decimals. 26 - 6 = 20, so divide by 1e20.
    ///
    ///      1 stock at $100:
    ///        1e18 * (100 * 1e8) / 1e20 = 100e6, which is 100 USDC.
    function _usdcValue(uint256 stockAmount, uint256 price) internal pure returns (uint256) {
        return stockAmount * price / 1e20;
    }
}
