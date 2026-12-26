// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {IERC4906} from "@openzeppelin/contracts/interfaces/IERC4906.sol";
import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Fixture} from "./helpers/Fixture.sol";
import {PlaneArtNFT} from "../src/PlaneArtNFT.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";
import {PullPayments} from "../src/base/PullPayments.sol";

contract WrongReceipt is IERC721Receiver {
    function onERC721Received(address, address, uint256, bytes calldata) external pure returns (bytes4) {
        return bytes4(0);
    }
}

contract CallbackSettlementTest is Fixture, IERC721Receiver {
    function test_parentTransfersDuringArtReceiptOnlyAffectFutureRoyalties() public {
        PlaneArtData.Art memory a = defaultArt(43);
        a.levelId = mintLevel(43);
        mintTheme();
        a.themeId = mintTheme();
        vm.prank(levelHolder);
        levels.approve(address(this), a.levelId);
        vm.prank(themeHolder);
        themes.approve(address(this), a.themeId);

        vm.expectEmit(address(art));
        emit PlaneArtNFT.ArtMinted(1, address(this), 43, a.themeId, a.levelId, original);
        vm.expectEmit(address(art));
        emit IERC721.Transfer(address(0), address(this), 1);
        vm.expectEmit(address(art));
        emit IERC4906.MetadataUpdate(1);
        uint256 first = art.mint{value: FEE}(a, original);

        assertEq(art.ownerOf(first), address(this));
        assertEq(levels.ownerOf(a.levelId), alice);
        assertEq(themes.ownerOf(a.themeId), bob);
        assertEq(art.pendingWithdrawals(alice), 0);
        assertEq(art.pendingWithdrawals(bob), 0);
        vm.prank(carol);
        art.mint{value: FEE}(a, original);
        assertEq(art.pendingWithdrawals(levelHolder), 0.00125 ether);
        assertEq(art.pendingWithdrawals(themeHolder), 0.0005 ether);
        assertEq(art.pendingWithdrawals(alice), 0.00125 ether);
        assertEq(art.pendingWithdrawals(bob), 0.0005 ether);
        assertEq(art.pendingWithdrawals(original), 0.0015 ether);
        assertEq(art.pendingWithdrawals(treasury), FEE);
        assertEq(art.totalPending(), 2 * FEE);
    }

    function onERC721Received(address, address, uint256 id, bytes calldata) external returns (bytes4) {
        assertEq(msg.sender, address(art));
        assertEq(art.pendingWithdrawals(levelHolder), 0.00125 ether);
        assertEq(art.pendingWithdrawals(themeHolder), 0.0005 ether);
        PlaneArtData.Art memory a = art.getArtwork(id);
        levels.transferFrom(levelHolder, alice, a.levelId);
        themes.transferFrom(themeHolder, bob, a.themeId);
        return IERC721Receiver.onERC721Received.selector;
    }

    function test_wrongReceiptRollsBackAllThreeMintsAndFees() public {
        address recipient = address(new WrongReceipt());
        vm.deal(recipient, FEE);
        bytes memory errorData =
            abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, recipient);
        vm.startPrank(recipient);
        vm.expectRevert(errorData);
        levels.mint{value: FEE}(43, square());
        vm.expectRevert(errorData);
        themes.mint{value: FEE}(PlaneThemeData.defaultTheme());
        vm.expectRevert(errorData);
        art.mint{value: FEE}(defaultArt(43), original);
        vm.stopPrank();

        assertEq(recipient.balance, FEE);
        assertEq(levels.totalMinted(), 0);
        assertEq(themes.totalMinted(), 0);
        assertEq(art.totalMinted(), 0);
        assertEq(art.originalBroker(1), address(0));
        assertEq(art.holderSetMask(recipient), 0);
        assertEq(art.pendingWithdrawals(original), 0);
        PullPayments[3] memory targets = [PullPayments(levels), PullPayments(themes), PullPayments(art)];
        for (uint256 i; i < targets.length; ++i) {
            assertEq(targets[i].totalPending(), 0);
            assertEq(targets[i].pendingWithdrawals(treasury), 0);
            assertEq(address(targets[i]).balance, 0);
        }
    }

    function test_rejectedSafeTransferRestoresApprovalAndDuplicateSetCount() public {
        address recipient = address(new WrongReceipt());
        uint256 id = mintArt(alice, 43, original);
        mintArt(alice, 43, original);
        vm.prank(alice);
        art.approve(bob, id);
        vm.prank(bob);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, recipient));
        art.safeTransferFrom(alice, recipient, id, hex"1234");
        assertEq(art.ownerOf(id), alice);
        assertEq(art.getApproved(id), bob);
        assertEq(art.holderSetCount(alice, 43), 2);
        assertEq(art.holderSetMask(recipient), 0);
        assertEq(art.holderSetCount(recipient, 43), 0);

        vm.prank(bob);
        art.safeTransferFrom(alice, carol, id);
        assertEq(art.getApproved(id), address(0));
        assertEq(art.holderSetCount(alice, 43), 1);
        assertEq(art.holderSetMask(carol), uint64(1) << 42);
    }

    function test_failedEscrowExitsLeaveBothSamePriceListingsIntact() public {
        uint256 id = mintArt(alice, 1, original);
        uint256 other = mintArt(alice, 1, original);
        vm.prank(alice);
        art.setApprovalForAll(bob, true);
        uint256 first = listing(id, alice, 1 ether);
        uint256 second = listing(other, alice, 1 ether);
        assertGt(second, first);
        uint256 beforeBalance = bob.balance;
        vm.startPrank(bob);
        vm.expectRevert(PlaneArtNFT.NotSeller.selector);
        art.cancelTo(id, bob);
        vm.expectRevert(PlaneArtNFT.StaleListing.selector);
        art.buy{value: 1 ether}(id, second, active);
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        art.buy{value: 1 ether}(id, first, address(art));
        vm.stopPrank();
        address recipient = address(new WrongReceipt());
        vm.startPrank(alice);
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        art.cancelTo(id, address(0));
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        art.cancelTo(id, address(art));
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721InvalidReceiver.selector, recipient));
        art.cancelTo(id, recipient);
        vm.stopPrank();

        assertEq(bob.balance, beforeBalance);
        assertEq(art.totalPending(), 2 * FEE);
        assertEq(art.holderSetCount(address(art), 1), 2);
        _assertListed(id, first);
        _assertListed(other, second);
        vm.expectEmit(address(art));
        emit PlaneArtNFT.ListingCancelled(id, first, carol);
        vm.prank(alice);
        art.cancelTo(id, carol);
        vm.expectEmit(address(art));
        emit PlaneArtNFT.ArtSold(other, second, bob, alice, 1 ether, active);
        vm.prank(bob);
        art.buy{value: 1 ether}(other, second, active);
        assertEq(art.ownerOf(id), carol);
        assertEq(art.ownerOf(other), bob);
        assertEq(art.holderSetMask(address(art)), 0);
        assertEq(art.pendingWithdrawals(alice), 0.9 ether);
    }

    function _assertListed(uint256 id, uint256 nonce) private view {
        (address seller, uint256 price, uint256 listingId) = art.listings(id);
        assertEq(seller, alice);
        assertEq(price, 1 ether);
        assertEq(listingId, nonce);
        assertEq(art.ownerOf(id), address(art));
    }
}
