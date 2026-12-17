// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {Test} from "forge-std/Test.sol";
import {Vm} from "forge-std/Vm.sol";
import {console2} from "forge-std/console2.sol";
import {BaseVault} from "../src/BaseVault.sol";
import {GuardedVault} from "../src/GuardedVault.sol";
import {NaiveVault} from "../src/NaiveVault.sol";
import {MockStock} from "../src/mocks/MockStock.sol";
import {MockStockFeed} from "../src/mocks/MockStockFeed.sol";
import {MockUSDC} from "../src/mocks/MockUSDC.sol";

/// @notice Weekend Gap Vault tests.
/// @dev Units used below:
///      1 stock  = 1e18  (18 decimals)
///      $1 USDC  = 1e6   (6 decimals). $75 is 75e6. $5 of bad debt is 5e6.
///      $1 price = 1e8   (Chainlink-style 8 decimals). $100 is 100e8.
contract VaultTest is Test {
    uint256 internal constant ONE_STOCK = 1e18;

    int256 internal constant PRICE_100 = 100e8;
    int256 internal constant PRICE_70 = 70e8;
    int256 internal constant PRICE_40 = 40e8;

    // Older than 1 hour, younger than 4 days. GuardedVault lends 50% here.
    uint256 internal constant WEEKEND = 48 hours;

    MockStock internal stock;
    MockUSDC internal usdc;
    MockStockFeed internal feed;
    NaiveVault internal naive;
    GuardedVault internal guarded;
    address internal user;

    function setUp() public {
        user = makeAddr("user");
        stock = new MockStock();
        usdc = new MockUSDC();
        feed = new MockStockFeed();
        naive = new NaiveVault(stock, usdc, feed);
        guarded = new GuardedVault(stock, usdc, feed);

        // The vault can lend only USDC it already holds.
        usdc.mint(address(naive), 10_000e6);
        usdc.mint(address(guarded), 10_000e6);

        stock.mint(user, 10e18);
        usdc.mint(user, 10_000e6);

        vm.startPrank(user);
        stock.approve(address(naive), type(uint256).max);
        stock.approve(address(guarded), type(uint256).max);
        usdc.approve(address(naive), type(uint256).max);
        usdc.approve(address(guarded), type(uint256).max);
        vm.stopPrank();

        // A fresh $100. Age is zero until a test warps the clock.
        feed.setPrice(PRICE_100);
    }

    function test_DepositBorrowRepayWithdraw() public {
        _roundTrip(naive);
        _roundTrip(guarded);
    }

    function test_BorrowingOneDollarOverTheLimitReverts() public {
        _deposit(naive);
        _deposit(guarded);
        _borrowOneDollarOver(naive);
        _borrowOneDollarOver(guarded);
    }

    function test_FreshPrice_BothVaultsAllowTheSameMaximumBorrow() public {
        _deposit(naive);
        _deposit(guarded);

        uint256 naiveMax = naive.maxBorrow(user);
        uint256 guardedMax = guarded.maxBorrow(user);
        assertEq(naiveMax, 75e6);
        assertEq(guardedMax, 75e6);
        assertEq(naiveMax, guardedMax);
    }

    function test_Attack_NaiveVault_BadDebtIs5e6() public {
        uint256 borrowed = _borrowMaxAfterWeekend(naive);
        assertEq(borrowed, 75e6);

        feed.setPrice(PRICE_70);
        assertEq(naive.collateralValue(user), 70e6);
        assertEq(naive.debt(user), 75e6);
        assertEq(naive.badDebt(user), 5e6);
    }

    function test_Attack_GuardedVault_BadDebtIsZero() public {
        uint256 borrowed = _borrowMaxAfterWeekend(guarded);
        assertEq(borrowed, 50e6);

        feed.setPrice(PRICE_70);
        assertEq(guarded.collateralValue(user), 70e6);
        assertEq(guarded.debt(user), 50e6);
        assertEq(guarded.badDebt(user), 0);
    }

    function test_Boundary_ExactlyOneHour_Still75Percent() public {
        uint256 updatedAt = _depositGuardedAt100();
        vm.warp(updatedAt + 1 hours);
        assertEq(guarded.maxBorrow(user), 75e6);
    }

    function test_Boundary_OneHourPlusOneSecond_DropsTo50Percent() public {
        uint256 updatedAt = _depositGuardedAt100();
        vm.warp(updatedAt + 1 hours + 1 seconds);
        assertEq(guarded.maxBorrow(user), 50e6);
    }

    function test_Boundary_ExactlyFourDays_Still50Percent() public {
        uint256 updatedAt = _depositGuardedAt100();
        vm.warp(updatedAt + 4 days);
        assertEq(guarded.maxBorrow(user), 50e6);
    }

    function test_Boundary_FourDaysPlusOneSecond_Reverts() public {
        uint256 updatedAt = _depositGuardedAt100();
        vm.warp(updatedAt + 4 days + 1 seconds);
        vm.expectRevert(abi.encodeWithSelector(GuardedVault.StalePrice.selector, updatedAt));
        guarded.maxBorrow(user);
    }

    function test_ZeroAndNegativePricesRevert() public {
        _expectNonPositivePrice(0);
        _expectNonPositivePrice(-1);
    }

    function test_RepayWorksWhenPriceIsOlderThanFourDays() public {
        feed.setPrice(PRICE_100);
        // Save the feed time before warping. StalePrice reports this old timestamp.
        uint256 updatedAt = vm.getBlockTimestamp();

        vm.startPrank(user);
        naive.deposit(ONE_STOCK);
        naive.borrow(75e6);
        guarded.deposit(ONE_STOCK);
        guarded.borrow(75e6);
        vm.stopPrank();

        vm.warp(updatedAt + 4 days + 1 seconds);

        // The guarded vault will not lend against this price. Repay does not read it.
        vm.expectRevert(abi.encodeWithSelector(GuardedVault.StalePrice.selector, updatedAt));
        guarded.maxBorrow(user);

        vm.startPrank(user);
        naive.repay(75e6);
        guarded.repay(75e6);
        vm.stopPrank();

        assertEq(naive.debt(user), 0);
        assertEq(guarded.debt(user), 0);
    }

    function test_WithdrawWithNoDebtWorksWhenPriceIsOlderThanFourDays() public {
        feed.setPrice(PRICE_100);
        // Save the feed time before warping. StalePrice reports this old timestamp.
        uint256 updatedAt = vm.getBlockTimestamp();
        uint256 stockBefore = stock.balanceOf(user);

        vm.startPrank(user);
        naive.deposit(ONE_STOCK);
        guarded.deposit(ONE_STOCK);
        vm.stopPrank();

        vm.warp(updatedAt + 4 days + 1 seconds);

        vm.expectRevert(abi.encodeWithSelector(GuardedVault.StalePrice.selector, updatedAt));
        guarded.maxBorrow(user);

        vm.startPrank(user);
        naive.withdraw(ONE_STOCK);
        guarded.withdraw(ONE_STOCK);
        vm.stopPrank();

        assertEq(naive.collateral(user), 0);
        assertEq(guarded.collateral(user), 0);
        assertEq(stock.balanceOf(user), stockBefore);
    }

    /// @dev The loan is opened at 50% of a frozen $100, so the debt is $50.
    ///      Every Monday price from $50 through $100 covers that $50.
    function testFuzz_Guarded_NoBadDebtWhenMondayPriceIsBetween50And100(int256 mondayPrice) public {
        mondayPrice = bound(mondayPrice, 50e8, 100e8);

        uint256 borrowed = _borrowMaxAfterWeekend(guarded);
        assertEq(borrowed, 50e6);

        feed.setPrice(mondayPrice);
        assertEq(guarded.badDebt(user), 0);
    }

    /// @notice The guard's 50% cap still loses money when the stock opens at $40.
    /// @dev This passes by showing the loss. The vault borrowed $50 against the
    ///      frozen $100. The stock is then worth $40, so bad debt is $10.
    function test_Limitation_GapBiggerThan50Percent() public {
        uint256 borrowed = _borrowMaxAfterWeekend(guarded);
        assertEq(borrowed, 50e6);

        feed.setPrice(PRICE_40);
        assertEq(guarded.collateralValue(user), 40e6);
        assertEq(guarded.badDebt(user), 10e6);
    }

    /// @notice A loan taken while the price is fresh is not rewritten when the price falls.
    /// @dev This passes by showing the loss. The user borrows $75 at a fresh $100.
    ///      The open at $70 leaves $5 of bad debt on the guarded vault too.
    function test_Limitation_LoanOpenedBeforeClose() public {
        feed.setPrice(PRICE_100);

        vm.startPrank(user);
        guarded.deposit(ONE_STOCK);
        guarded.borrow(75e6);
        vm.stopPrank();

        feed.setPrice(PRICE_70);
        assertEq(guarded.debt(user), 75e6);
        assertEq(guarded.badDebt(user), 5e6);
    }

    /// @notice Thirty minutes after the last update, the guarded vault still lends 75%.
    /// @dev This passes by showing the hole. The feed has stopped, but the age is
    ///      still inside the one-hour fresh band.
    function test_Limitation_FirstHourAfterClose() public {
        feed.setPrice(PRICE_100);
        vm.warp(block.timestamp + 30 minutes);

        vm.prank(user);
        guarded.deposit(ONE_STOCK);
        assertEq(guarded.maxBorrow(user), 75e6);

        vm.prank(user);
        guarded.borrow(75e6);
        assertEq(guarded.debt(user), 75e6);
    }

    /// @notice Gas for one fresh-price borrow of $75 on each vault.
    /// @dev Same deposit, same price, same amount. Optimizer is off.
    ///      Each `borrow` runs as its own transaction. `gasTotalUsed` is the gas
    ///      that transaction spends before the refund. The refund is logged beside it.
    function test_Measure_BorrowGas() public {
        _deposit(naive);
        _deposit(guarded);

        vm.prank(user);
        naive.borrow(75e6);
        Vm.Gas memory naiveGas = vm.lastFrameGas();
        console2.log("NAIVE_BORROW_GAS", uint256(naiveGas.gasTotalUsed));
        console2.log("NAIVE_BORROW_REFUND", int256(naiveGas.gasRefunded));

        vm.prank(user);
        guarded.borrow(75e6);
        Vm.Gas memory guardedGas = vm.lastFrameGas();
        console2.log("GUARDED_BORROW_GAS", uint256(guardedGas.gasTotalUsed));
        console2.log("GUARDED_BORROW_REFUND", int256(guardedGas.gasRefunded));
    }

    /// @notice Bad debt per 1 stock after the stale-price attack, at seven Monday prices.
    /// @dev Each vault gets its own 48-hour gap: publish $100, wait, borrow the max.
    ///      The second call publishes a new $100 and waits again. The first loan stays put.
    ///      Monday's price is one new update. The asserts match the numbers this test logs.
    function test_Measure_BadDebtAfterStaleAttack() public {
        uint256 naiveBorrowed = _borrowMaxAfterWeekend(naive);
        uint256 guardedBorrowed = _borrowMaxAfterWeekend(guarded);
        console2.log("NAIVE_BORROWED", naiveBorrowed);
        console2.log("GUARDED_BORROWED", guardedBorrowed);
        assertEq(naiveBorrowed, 75e6);
        assertEq(guardedBorrowed, 50e6);

        int256[7] memory prices =
            [int256(100e8), int256(90e8), int256(80e8), int256(70e8), int256(60e8), int256(50e8), int256(40e8)];
        uint256[7] memory naiveBad = [uint256(0), 0, 0, 5e6, 15e6, 25e6, 35e6];
        uint256[7] memory guardedBad = [uint256(0), 0, 0, 0, 0, 0, 10e6];

        for (uint256 i = 0; i < prices.length; ++i) {
            feed.setPrice(prices[i]);
            uint256 naiveBadDebt = naive.badDebt(user);
            uint256 guardedBadDebt = guarded.badDebt(user);
            // The feed price is positive and fits in uint256. 100e8 is $100.
            // forge-lint: disable-next-line(unsafe-typecast)
            console2.log("PRICE", uint256(prices[i]));
            console2.log("NAIVE_VALUE", naive.collateralValue(user));
            console2.log("NAIVE_BAD", naiveBadDebt);
            console2.log("GUARDED_VALUE", guarded.collateralValue(user));
            console2.log("GUARDED_BAD", guardedBadDebt);
            assertEq(naiveBadDebt, naiveBad[i]);
            assertEq(guardedBadDebt, guardedBad[i]);
        }
    }

    function _roundTrip(BaseVault vault) internal {
        uint256 userStock = stock.balanceOf(user);
        uint256 userUsdc = usdc.balanceOf(user);
        uint256 vaultStock = stock.balanceOf(address(vault));
        uint256 vaultUsdc = usdc.balanceOf(address(vault));

        vm.startPrank(user);
        vault.deposit(ONE_STOCK);
        assertEq(vault.collateral(user), ONE_STOCK);
        assertEq(stock.balanceOf(address(vault)), vaultStock + ONE_STOCK);
        assertEq(stock.balanceOf(user), userStock - ONE_STOCK);

        assertEq(vault.maxBorrow(user), 75e6);
        vault.borrow(75e6);
        assertEq(vault.debt(user), 75e6);
        assertEq(usdc.balanceOf(user), userUsdc + 75e6);
        assertEq(usdc.balanceOf(address(vault)), vaultUsdc - 75e6);

        vault.repay(75e6);
        assertEq(vault.debt(user), 0);
        assertEq(usdc.balanceOf(user), userUsdc);

        vault.withdraw(ONE_STOCK);
        assertEq(vault.collateral(user), 0);
        assertEq(stock.balanceOf(user), userStock);
        assertEq(stock.balanceOf(address(vault)), vaultStock);
        vm.stopPrank();
    }

    function _deposit(BaseVault vault) internal {
        vm.prank(user);
        vault.deposit(ONE_STOCK);
    }

    /// @dev $1 of USDC is 1e6. The next whole dollar above the limit must revert,
    ///      and the failed borrow must not create debt.
    function _borrowOneDollarOver(BaseVault vault) internal {
        uint256 max = vault.maxBorrow(user);
        vm.startPrank(user);
        vm.expectRevert(abi.encodeWithSelector(BaseVault.BorrowLimitExceeded.selector, max + 1e6, max));
        vault.borrow(max + 1e6);
        vm.stopPrank();
        assertEq(vault.debt(user), 0);
    }

    /// @dev Publish $100, let 48 hours pass without a new price, deposit 1 stock,
    ///      and borrow the maximum the vault will allow.
    function _borrowMaxAfterWeekend(BaseVault vault) internal returns (uint256 borrowed) {
        feed.setPrice(PRICE_100);
        uint256 openedAt = vm.getBlockTimestamp();
        vm.warp(openedAt + WEEKEND);

        vm.prank(user);
        vault.deposit(ONE_STOCK);
        borrowed = vault.maxBorrow(user);
        vm.prank(user);
        vault.borrow(borrowed);
    }

    function _depositGuardedAt100() internal returns (uint256 updatedAt) {
        feed.setPrice(PRICE_100);
        // Save the feed time before the caller warps. StalePrice reports this old timestamp.
        updatedAt = vm.getBlockTimestamp();
        vm.prank(user);
        guarded.deposit(ONE_STOCK);
    }

    function _expectNonPositivePrice(int256 price) internal {
        feed.setPrice(price);
        vm.expectRevert(abi.encodeWithSelector(BaseVault.NonPositivePrice.selector, price));
        naive.collateralValue(user);
        vm.expectRevert(abi.encodeWithSelector(BaseVault.NonPositivePrice.selector, price));
        guarded.collateralValue(user);
    }
}
