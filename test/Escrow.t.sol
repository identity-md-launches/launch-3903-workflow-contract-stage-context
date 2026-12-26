// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {PlaneArtNFT} from "../src/PlaneArtNFT.sol";
import {PullPayments} from "../src/base/PullPayments.sol";

contract EscrowTest is Fixture {
    function test_saleEscrowsThenPaysAllFourRecipients() public {
        uint256 id = mintArt(alice, 2, original);
        uint256 nonce = listing(id, alice, 1 ether);
        assertEq(art.ownerOf(id), address(art));
        assertEq(art.holderSetMask(alice), 0);
        assertEq(art.holderSetMask(address(art)), 2);
        uint256 treasuryBefore = art.pendingWithdrawals(treasury);
        uint256 originalBefore = art.pendingWithdrawals(original);
        vm.prank(bob);
        art.buy{value: 1 ether}(id, nonce, active);
        assertEq(art.ownerOf(id), bob);
        assertEq(art.holderSetMask(bob), 2);
        assertEq(art.holderSetMask(address(art)), 0);
        assertEq(art.pendingWithdrawals(alice), 0.9 ether);
        assertEq(art.pendingWithdrawals(original) - originalBefore, 0.055 ether);
        assertEq(art.pendingWithdrawals(active), 0.025 ether);
        assertEq(art.pendingWithdrawals(treasury) - treasuryBefore, 0.02 ether);
        assertEq(art.totalPending(), FEE + 1 ether);
        (address seller,,) = art.listings(id);
        assertEq(seller, address(0));
        vm.prank(carol);
        vm.expectRevert(PlaneArtNFT.NotListed.selector);
        art.buy{value: 1 ether}(id, nonce, active);
    }

    function testFuzz_resaleConservesEveryWei(uint128 price, bool hasOriginal, bool hasActive) public {
        uint256 p = bound(price, 1, 10 ether);
        uint256 id = mintArt(alice, 1, hasOriginal ? original : address(0));
        uint256 nonce = listing(id, alice, p);
        uint256 oldOwner = art.pendingWithdrawals(treasury);
        uint256 oldOriginal = art.pendingWithdrawals(original);
        vm.prank(bob);
        art.buy{value: p}(id, nonce, hasActive ? active : address(0));
        uint256 a = p * 9000 / 10000;
        uint256 b = hasOriginal ? p * 550 / 10000 : 0;
        uint256 c = hasActive ? p * 250 / 10000 : 0;
        assertEq(art.pendingWithdrawals(alice), a);
        assertEq(art.pendingWithdrawals(original) - oldOriginal, b);
        assertEq(art.pendingWithdrawals(active), c);
        assertEq(art.pendingWithdrawals(treasury) - oldOwner, p - a - b - c);
        assertEq(art.totalPending(), p + FEE);
        assertEq(address(art).balance, art.totalPending());
    }

    function test_originalBrokerPersistsAcrossTransfersAndResales() public {
        uint256 id = mintArt(alice, 1, original);
        vm.prank(alice);
        art.transferFrom(alice, bob, id);
        uint256 nonce = listing(id, bob, 1 ether);
        vm.prank(carol);
        art.buy{value: 1 ether}(id, nonce, active);
        nonce = listing(id, carol, 2 ether);
        vm.prank(alice);
        art.buy{value: 2 ether}(id, nonce, bob);
        assertEq(art.originalBroker(id), original);
        assertEq(art.pendingWithdrawals(original), 0.00075 ether + 0.165 ether);
    }

    function test_onlyOwnerCanListOnlySellerCanCancelAndNoEscrowTheft() public {
        uint256 id = mintArt(alice, 1, address(0));
        vm.prank(alice);
        art.approve(bob, id);
        vm.prank(bob);
        vm.expectRevert(PlaneArtNFT.NotTokenOwner.selector);
        art.list(id, 1 ether);
        listing(id, alice, 1 ether);
        assertEq(art.getApproved(id), address(0));
        vm.prank(bob);
        vm.expectRevert(PlaneArtNFT.NotSeller.selector);
        art.cancel(id);
        vm.prank(alice);
        vm.expectRevert();
        art.transferFrom(address(art), alice, id);
        vm.prank(alice);
        vm.expectRevert();
        art.burn(id);
        vm.prank(alice);
        art.cancel(id);
        assertEq(art.ownerOf(id), alice);
        assertEq(art.totalPending(), FEE);
        vm.prank(alice);
        vm.expectRevert(PlaneArtNFT.NotListed.selector);
        art.cancel(id);
    }

    function test_cancellationAndRelistingProtectsPendingBuy() public {
        uint256 id = mintArt(alice, 1, original);
        uint256 oldNonce = listing(id, alice, 1 ether);
        vm.prank(alice);
        art.cancel(id);
        uint256 newNonce = listing(id, alice, 1 ether);
        assertGt(newNonce, oldNonce);
        vm.prank(bob);
        vm.expectRevert(PlaneArtNFT.StaleListing.selector);
        art.buy{value: 1 ether}(id, oldNonce, active);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(PullPayments.IncorrectPayment.selector, 1 ether, 1 ether - 1));
        art.buy{value: 1 ether - 1}(id, newNonce, active);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(PullPayments.IncorrectPayment.selector, 1 ether, 1 ether + 1));
        art.buy{value: 1 ether + 1}(id, newNonce, active);
        assertEq(art.ownerOf(id), address(art));
    }

    function test_noDirectCustodyDepositAndZeroPrice() public {
        uint256 id = mintArt(alice, 1, address(0));
        vm.prank(alice);
        vm.expectRevert(PlaneArtNFT.EscrowTransferOnly.selector);
        art.transferFrom(alice, address(art), id);
        vm.prank(alice);
        vm.expectRevert(PlaneArtNFT.EscrowTransferOnly.selector);
        art.safeTransferFrom(alice, address(art), id);
        vm.prank(alice);
        vm.expectRevert(PlaneArtNFT.InvalidPrice.selector);
        art.list(id, 0);
        assertEq(art.ownerOf(id), alice);
    }

    function test_masksCountDuplicatesSelfTransferBurnAndApprovals() public {
        uint256 first = mintArt(alice, 43, address(0));
        uint256 second = mintArt(alice, 43, address(0));
        uint256 third = mintArt(alice, 1, address(0));
        vm.prank(alice);
        art.transferFrom(alice, alice, first);
        assertEq(art.holderSetCount(alice, 43), 2);
        vm.prank(alice);
        art.approve(bob, first);
        vm.prank(bob);
        art.transferFrom(alice, bob, first);
        assertEq(art.holderSetMask(alice), (uint64(1) << 42) | 1);
        vm.prank(alice);
        art.setApprovalForAll(carol, true);
        vm.prank(carol);
        art.burn(second);
        assertEq(art.holderSetMask(alice), 1);
        assertEq(art.holderSetCount(alice, 43), 0);
        assertEq(art.getArtwork(second).setIndex, 43);
        vm.expectRevert();
        art.tokenURI(second);
        vm.prank(alice);
        art.burn(third);
        assertEq(art.holderSetMask(alice), 0);
        vm.prank(alice);
        vm.expectRevert();
        art.burn(first);
        assertEq(art.holderSetMask(bob), uint64(1) << 42);
    }

    function test_coincidentRecipientsAggregateCredits() public {
        uint256 id = mintArt(alice, 1, alice);
        uint256 nonce = listing(id, alice, 10001);
        vm.prank(alice);
        art.buy{value: 10001}(id, nonce, alice);
        assertEq(art.pendingWithdrawals(alice), 0.00075 ether + 9000 + 550 + 250);
        assertEq(art.pendingWithdrawals(treasury), 0.00425 ether + 201);
        assertEq(art.ownerOf(id), alice);
    }
}
