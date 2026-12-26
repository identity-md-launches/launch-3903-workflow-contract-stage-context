// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {AdversarialWallet} from "./helpers/Adversaries.sol";
import {PullPayments} from "../src/base/PullPayments.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";
import {PlaneLevelCascade} from "../src/PlaneLevelCascade.sol";
import {PlaneThemeNFT} from "../src/PlaneThemeNFT.sol";
import {PlaneSpotlight} from "../src/PlaneSpotlight.sol";

contract AdversarialTest is Fixture {
    function test_withdrawalReentryCannotDoubleSpend() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        mintArt(alice, 1, address(wallet));
        wallet.configureETH(art, false, true);
        uint256 beforeBalance = address(wallet).balance;
        wallet.withdraw();
        assertFalse(wallet.attackSucceeded());
        assertEq(address(wallet).balance - beforeBalance, 0.00075 ether);
        assertEq(art.pendingWithdrawals(address(wallet)), 0);
        assertEq(art.totalPending(), FEE - 0.00075 ether);
        assertEq(address(art).balance, art.totalPending());
        vm.expectRevert(PullPayments.NothingToWithdraw.selector);
        wallet.withdraw();
    }

    function test_rejectingBeneficiaryCannotBlockMintOrSaleAndCanRedirect() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        wallet.configureETH(art, true, false);
        uint256 id = mintArt(alice, 1, address(wallet));
        uint256 nonce = listing(id, alice, 1 ether);
        vm.prank(bob);
        art.buy{value: 1 ether}(id, nonce, address(wallet));
        uint256 amount = 0.00075 ether + 0.055 ether + 0.025 ether;
        assertEq(art.pendingWithdrawals(address(wallet)), amount);
        vm.expectRevert(PullPayments.WithdrawalFailed.selector);
        wallet.withdraw();
        assertEq(art.pendingWithdrawals(address(wallet)), amount);
        assertEq(address(art).balance, art.totalPending());
        uint256 beforeBalance = carol.balance;
        wallet.withdrawTo(payable(carol));
        assertEq(carol.balance - beforeBalance, amount);
        assertEq(art.pendingWithdrawals(address(wallet)), 0);
    }

    function test_receiverReentryAndReturningIntoEscrowAreBlocked() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        vm.deal(address(this), 10 ether);
        vm.deal(address(wallet), 10 ether);
        for (uint8 mode = 1; mode <= 6; ++mode) {
            if (mode == 4 || mode == 5) continue;
            uint256 id = mintArt(alice, mode, original);
            uint256 nonce = listing(id, alice, 1 ether);
            wallet.configureNFT(mode, bob);
            wallet.buy{value: 1 ether}(id, nonce, active);
            assertFalse(wallet.attackSucceeded());
            assertEq(art.ownerOf(id), address(wallet));
            assertEq(art.holderSetCount(address(wallet), mode), 1);
            (address seller,,) = art.listings(id);
            assertEq(seller, address(0));
        }
    }

    function test_receiverCanForwardWithConsistentLiveMasks() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        wallet.configureNFT(4, bob);
        PlaneArtData.Art memory a = defaultArt(43);
        vm.deal(address(this), FEE);
        uint256 id = wallet.mint{value: FEE}(a, original);
        assertEq(art.ownerOf(id), bob);
        assertEq(art.holderSetMask(address(wallet)), 0);
        assertEq(art.holderSetMask(bob), uint64(1) << 42);
        assertEq(art.holderSetCount(bob, 43), 1);
    }

    function test_rejectedSaleRollsBackEscrowCreditsAndPayment() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        wallet.configureNFT(5, bob);
        uint256 id = mintArt(alice, 1, original);
        uint256 nonce = listing(id, alice, 1 ether);
        vm.deal(address(this), 1 ether);
        vm.expectRevert(bytes("reject NFT"));
        wallet.buy{value: 1 ether}(id, nonce, active);
        assertEq(address(this).balance, 1 ether);
        assertEq(art.ownerOf(id), address(art));
        (address seller, uint256 price, uint256 savedNonce) = art.listings(id);
        assertEq(seller, alice);
        assertEq(price, 1 ether);
        assertEq(savedNonce, nonce);
        assertEq(art.pendingWithdrawals(alice), 0);
        assertEq(art.pendingWithdrawals(active), 0);
        assertEq(art.totalPending(), FEE);
    }

    function test_rejectedMintLeavesNoTokenOrCredits() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        wallet.configureNFT(5, bob);
        vm.deal(address(this), FEE);
        PlaneArtData.Art memory a = defaultArt(1);
        vm.expectRevert(bytes("reject NFT"));
        wallet.mint{value: FEE}(a, original);
        assertEq(art.totalMinted(), 0);
        assertEq(art.totalPending(), 0);
        assertEq(art.holderSetMask(address(wallet)), 0);
    }

    function test_contractSellerMayCancelToAnAcceptingRecipient() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        vm.deal(address(this), FEE);
        uint256 id = wallet.mint{value: FEE}(defaultArt(1), original);
        wallet.list(id, 1 ether);
        wallet.configureNFT(5, bob);
        vm.expectRevert(bytes("reject NFT"));
        wallet.cancel(id);
        assertEq(art.ownerOf(id), address(art));
        wallet.cancelTo(id, bob);
        assertEq(art.ownerOf(id), bob);
        assertEq(art.holderSetMask(address(art)), 0);
    }

    function test_onlyOwnCreditCanBeWithdrawnAndInvalidDestinationsFail() public {
        mintArt(alice, 1, original);
        vm.prank(alice);
        vm.expectRevert(PullPayments.NothingToWithdraw.selector);
        art.withdrawTo(payable(alice));
        vm.prank(original);
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        art.withdrawTo(payable(address(0)));
        vm.prank(original);
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        art.withdrawTo(payable(address(art)));
        assertEq(art.pendingWithdrawals(original), 0.00075 ether);
        vm.prank(treasury);
        art.withdraw();
        assertEq(treasury.balance, 0.00425 ether);
    }

    function test_sharedPaymentProtectionOnOtherApplications() public {
        AdversarialWallet wallet = new AdversarialWallet(art);
        PlaneLevelCascade l = new PlaneLevelCascade(address(wallet));
        PlaneThemeNFT t = new PlaneThemeNFT(address(wallet));
        PlaneSpotlight s = new PlaneSpotlight(address(wallet), address(art), address(l), address(t));
        vm.prank(alice);
        l.mint{value: FEE}(1, square());
        PlaneThemeData.Theme memory data = PlaneThemeData.defaultTheme();
        vm.prank(alice);
        t.mint{value: FEE}(data);
        vm.prank(alice);
        s.boost{value: 0.002 ether}(PlaneSpotlight.Kind.Level, 1);
        PullPayments[3] memory applications = [PullPayments(l), PullPayments(t), PullPayments(s)];
        for (uint256 i; i < applications.length; ++i) {
            wallet.configureETH(applications[i], true, false);
            uint256 pending = applications[i].totalPending();
            vm.expectRevert(PullPayments.WithdrawalFailed.selector);
            wallet.withdraw();
            assertEq(applications[i].totalPending(), pending);
            wallet.configureETH(applications[i], false, true);
            wallet.withdraw();
            assertFalse(wallet.attackSucceeded());
            assertEq(applications[i].totalPending(), 0);
            assertEq(address(applications[i]).balance, 0);
        }
    }

    function test_unrequestedETHRejectedAndForcedSurplusCannotStealCredits() public {
        vm.deal(address(this), 1 ether);
        (bool ok,) = address(art).call{value: 1}("");
        assertFalse(ok);
        mintArt(alice, 1, address(0));
        vm.deal(address(art), FEE + 1 ether);
        vm.prank(treasury);
        art.withdraw();
        assertEq(treasury.balance, FEE);
        assertEq(address(art).balance, 1 ether);
        assertEq(art.totalPending(), 0);
    }
}
