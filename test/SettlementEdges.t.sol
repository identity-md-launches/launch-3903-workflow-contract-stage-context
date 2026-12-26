// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {PullPayments} from "../src/base/PullPayments.sol";

contract SettlementEdgesTest is Fixture {
    function test_oneWeiSaleOnlyCreatesOneWithdrawableWei() public {
        _checkSale(1);
        assertEq(art.pendingWithdrawals(treasury), 1);
        vm.prank(alice);
        vm.expectRevert(PullPayments.NothingToWithdraw.selector);
        art.withdraw();
        vm.prank(treasury);
        art.withdraw();
        assertEq(address(art).balance, 0);
        assertEq(art.totalPending(), 0);
    }

    function test_maximumPriceUsesFullPrecisionForEveryRecipient() public {
        _checkSale(type(uint256).max);
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_everySalePaysQuotedRoyaltyPlusAtMostThreeWeiDust(uint256 price) public {
        _checkSale(bound(price, 1, type(uint256).max));
    }

    function _checkSale(uint256 price) private {
        uint256 id = mintArt(alice, 1, original);
        // Isolate the sale so even the maximum uint256 price fits in the escrow's ETH balance.
        vm.prank(original);
        art.withdraw();
        vm.prank(treasury);
        art.withdraw();
        uint256 nonce = listing(id, alice, price);
        (address receiver, uint256 quote) = art.royaltyInfo(id, price);
        assertEq(receiver, treasury);
        assertEq(quote, price / 50);
        vm.deal(bob, price);
        vm.prank(bob);
        art.buy{value: price}(id, nonce, active);
        assertEq(art.ownerOf(id), bob);
        assertEq(bob.balance, 0);

        uint256 seller = art.pendingWithdrawals(alice);
        uint256 firstBroker = art.pendingWithdrawals(original);
        uint256 secondBroker = art.pendingWithdrawals(active);
        uint256 beneficiary = art.pendingWithdrawals(receiver);
        // Divide before multiplying to keep this oracle independent of full-width mulDiv.
        assertEq(seller, price - price / 10 - (price % 10 == 0 ? 0 : 1));
        assertEq(firstBroker, (price / 200) * 11 + (price % 200) * 11 / 200);
        assertEq(secondBroker, price / 40);
        assertGe(beneficiary, quote);
        assertLe(beneficiary, quote + 3);
        assertEq(seller + firstBroker + secondBroker + beneficiary, price);
        assertEq(art.totalPending(), price);
        assertEq(address(art).balance, price);
    }

    function test_rejectedRedirectPreservesBothPayeesAndRetryOnlySpendsCallerCredit() public {
        uint256 id = mintArt(alice, 1, original);
        uint256 nonce = listing(id, alice, 1 ether);
        vm.prank(bob);
        art.buy{value: 1 ether}(id, nonce, active);
        uint256 sellerCredit = 0.9 ether;
        uint256 brokerCredit = 0.025 ether;
        vm.prank(alice);
        vm.expectRevert(PullPayments.WithdrawalFailed.selector);
        art.withdrawTo(payable(address(levels)));
        assertEq(art.pendingWithdrawals(alice), sellerCredit);
        assertEq(art.pendingWithdrawals(active), brokerCredit);
        assertEq(art.totalPending(), FEE + 1 ether);
        assertEq(address(art).balance, FEE + 1 ether);

        uint256 beforeBalance = active.balance;
        vm.expectEmit(address(art));
        emit PullPayments.Withdrawn(alice, active, sellerCredit);
        vm.prank(alice);
        art.withdrawTo(payable(active));
        assertEq(active.balance, beforeBalance + sellerCredit);
        assertEq(art.pendingWithdrawals(active), brokerCredit);
        vm.prank(alice);
        vm.expectRevert(PullPayments.NothingToWithdraw.selector);
        art.withdrawTo(payable(active));
        vm.prank(active);
        art.withdraw();
        assertEq(active.balance, beforeBalance + sellerCredit + brokerCredit);
        assertEq(art.totalPending(), FEE + 0.075 ether);
        assertEq(address(art).balance, art.totalPending());
    }
}
