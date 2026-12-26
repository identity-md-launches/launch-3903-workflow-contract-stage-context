// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {PullPayments} from "../src/base/PullPayments.sol";
import {PlaneArtNFT} from "../src/PlaneArtNFT.sol";
import {PlaneEncoding} from "../src/libraries/PlaneEncoding.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";

contract CreationTest is Fixture {
    function test_artMintWithEveryRoyalty() public {
        PlaneArtData.Art memory a = defaultArt(43);
        a.levelId = mintLevel(43);
        a.themeId = mintTheme();
        vm.prank(alice);
        uint256 id = art.mint{value: FEE}(a, original);
        assertEq(art.ownerOf(id), alice);
        assertEq(art.originalBroker(id), original);
        assertEq(art.pendingWithdrawals(levelHolder), 0.00125 ether);
        assertEq(art.pendingWithdrawals(themeHolder), 0.0005 ether);
        assertEq(art.pendingWithdrawals(original), 0.00075 ether);
        assertEq(art.pendingWithdrawals(treasury), 0.0025 ether);
        assertEq(art.totalPending(), FEE);
        assertEq(address(art).balance, FEE);
        assertEq(levels.pendingWithdrawals(treasury), FEE);
        assertEq(themes.pendingWithdrawals(treasury), FEE);
        assertEq(art.holderSetMask(alice), uint64(1) << 42);
        PlaneArtData.Art memory saved = art.getArtwork(id);
        assertEq(abi.encode(saved), abi.encode(a));
    }

    function testFuzz_optionalRoyaltyRecipients(bool withLevel, bool withTheme, bool withBroker) public {
        PlaneArtData.Art memory a = defaultArt(1);
        if (withLevel) a.levelId = mintLevel(1);
        if (withTheme) a.themeId = mintTheme();
        vm.prank(alice);
        art.mint{value: FEE}(a, withBroker ? original : address(0));
        uint256 allocated = (withLevel ? 0.00125 ether : 0) + (withTheme ? 0.0005 ether : 0)
            + (withBroker ? 0.00075 ether : 0);
        assertEq(art.pendingWithdrawals(treasury), FEE - allocated);
        assertEq(art.pendingWithdrawals(levelHolder), withLevel ? 0.00125 ether : 0);
        assertEq(art.pendingWithdrawals(themeHolder), withTheme ? 0.0005 ether : 0);
        assertEq(art.pendingWithdrawals(original), withBroker ? 0.00075 ether : 0);
        assertEq(art.pendingWithdrawals(address(0)), 0);
        assertEq(art.totalPending(), FEE);
    }

    function test_royaltiesFollowCurrentOwnersWithoutMovingOldCredits() public {
        PlaneArtData.Art memory a = defaultArt(7);
        a.levelId = mintLevel(7);
        a.themeId = mintTheme();
        vm.prank(alice);
        art.mint{value: FEE}(a, original);
        vm.prank(levelHolder);
        levels.transferFrom(levelHolder, bob, a.levelId);
        vm.prank(themeHolder);
        themes.transferFrom(themeHolder, bob, a.themeId);
        vm.prank(alice);
        art.mint{value: FEE}(a, original);
        assertEq(art.pendingWithdrawals(bob), 0.00175 ether);
        assertEq(art.pendingWithdrawals(levelHolder), 0.00125 ether);
        assertEq(art.pendingWithdrawals(themeHolder), 0.0005 ether);
    }

    /// A plain transferFrom can park a Level or Theme at the Art contract, which can never withdraw.
    function test_levelOrThemeHeldByArtContractPaysLaunchOwner() public {
        PlaneArtData.Art memory a = defaultArt(5);
        a.levelId = mintLevel(5);
        a.themeId = mintTheme();
        vm.prank(levelHolder);
        levels.transferFrom(levelHolder, address(art), a.levelId);
        vm.prank(themeHolder);
        themes.transferFrom(themeHolder, address(art), a.themeId);
        vm.prank(alice);
        art.mint{value: FEE}(a, address(0));
        assertEq(art.pendingWithdrawals(address(art)), 0);
        assertEq(art.pendingWithdrawals(treasury), FEE);
        vm.prank(alice);
        art.mint{value: FEE}(a, original);
        assertEq(art.pendingWithdrawals(address(art)), 0);
        assertEq(art.pendingWithdrawals(original), 0.00075 ether);
        assertEq(art.pendingWithdrawals(treasury), 2 * FEE - 0.00075 ether);
        assertEq(art.totalPending(), 2 * FEE);
    }

    function test_allFortyThreeSetsAndZeroInvalid() public {
        for (uint8 i = 1; i <= 43; ++i) {
            mintArt(alice, i, address(0));
        }
        assertEq(art.holderSetMask(alice), (uint64(1) << 43) - 1);
        PlaneArtData.Art memory a = defaultArt(0);
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidSetIndex.selector);
        art.mint{value: FEE}(a, address(0));
        a.setIndex = 44;
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidSetIndex.selector);
        art.mint{value: FEE}(a, address(0));
    }

    function test_missingReferencesAndWrongLevelSetRevertAtomically() public {
        PlaneArtData.Art memory a = defaultArt(1);
        a.themeId = 1;
        vm.prank(alice);
        vm.expectRevert();
        art.mint{value: FEE}(a, original);
        a.themeId = 0;
        a.levelId = 1;
        vm.prank(alice);
        vm.expectRevert();
        art.mint{value: FEE}(a, original);
        mintLevel(2);
        vm.prank(alice);
        vm.expectRevert(PlaneArtNFT.LevelSetMismatch.selector);
        art.mint{value: FEE}(a, original);
        assertEq(art.totalMinted(), 0);
        assertEq(art.totalPending(), 0);
        assertEq(address(art).balance, 0);
    }

    function test_exactFeesAllMints() public {
        PlaneArtData.Art memory a = defaultArt(1);
        PlaneThemeData.Theme memory t = PlaneThemeData.defaultTheme();
        for (uint256 i; i < 2; ++i) {
            uint256 amount = i == 0 ? FEE - 1 : FEE + 1;
            vm.prank(alice);
            vm.expectRevert(abi.encodeWithSelector(PullPayments.IncorrectPayment.selector, FEE, amount));
            art.mint{value: amount}(a, address(0));
            vm.prank(alice);
            vm.expectRevert(abi.encodeWithSelector(PullPayments.IncorrectPayment.selector, FEE, amount));
            levels.mint{value: amount}(1, square());
            vm.prank(alice);
            vm.expectRevert(abi.encodeWithSelector(PullPayments.IncorrectPayment.selector, FEE, amount));
            themes.mint{value: amount}(t);
        }
    }

    function test_packedPayloadBoundsAndReflection() public {
        PlaneArtData.Art memory a = defaultArt(43);
        a.poses = abi.encodePacked(uint16(0x8000), type(int16).min, type(int16).max, uint16(359));
        vm.prank(alice);
        uint256 id = art.mint{value: FEE}(a, address(0));
        assertEq(art.getArtwork(id).poses, a.poses);
        assertContains(art.svg(id), "translate(-32768 32767) rotate(359) scale(-1 1)");
        bytes[4] memory invalid = [
            bytes(hex""),
            bytes(hex"0000"),
            abi.encodePacked(uint16(1), int16(0), int16(0), uint16(0)),
            abi.encodePacked(uint16(0), int16(0), int16(0), uint16(360))
        ];
        for (uint256 i; i < invalid.length; ++i) {
            a.poses = invalid[i];
            vm.prank(alice);
            vm.expectRevert(PlaneEncoding.InvalidPoses.selector);
            art.mint{value: FEE}(a, address(0));
        }
        a.poses = new bytes(129 * 8);
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidPoses.selector);
        art.mint{value: FEE}(a, address(0));
    }

    function test_invalidPrototypeCountsAndSelfBroker() public {
        PlaneArtData.Art memory a = defaultArt(1);
        vm.prank(alice);
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        art.mint{value: FEE}(a, address(art));
        a.prototypes = new bytes[](0);
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidPrototype.selector);
        art.mint{value: FEE}(a, address(0));
        a.prototypes = new bytes[](17);
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidPrototype.selector);
        art.mint{value: FEE}(a, address(0));
    }

    function test_multiplePrototypesRoundTripAtDictionaryLimit() public {
        PlaneArtData.Art memory a = defaultArt(17);
        a.prototypes = new bytes[](16);
        a.poses = new bytes(0);
        for (uint16 i; i < 16; ++i) {
            a.prototypes[i] =
                abi.encodePacked(int16(0), int16(0), int16(i + 1), int16(0), int16(0), int16(i + 1));
            a.poses = bytes.concat(
                a.poses, abi.encodePacked(i | uint16(0x8000), int16(i * 3), -int16(i * 2), uint16(90))
            );
        }
        vm.prank(alice);
        uint256 id = art.mint{value: FEE}(a, original);
        assertEq(abi.encode(art.getArtwork(id)), abi.encode(a));
        assertContains(art.svg(id), 'id="tile15"');
        assertContains(art.svg(id), 'href="#tile15"');
    }

    function testFuzz_poseRoundTrip(int16 x, int16 y, uint16 angle, bool reflected) public {
        PlaneArtData.Art memory a = defaultArt(3);
        a.poses = abi.encodePacked(uint16(reflected ? 0x8000 : 0), x, y, uint16(bound(angle, 0, 359)));
        vm.prank(alice);
        uint256 id = art.mint{value: FEE}(a, original);
        bytes memory saved = art.getArtwork(id).poses;
        assertEq(saved, a.poses);
        assertEq(PlaneEncoding.i16(saved, 2), x);
        assertEq(PlaneEncoding.i16(saved, 4), y);
    }

    function test_interfacesAndRoyaltyExtreme() public view {
        assertTrue(art.supportsInterface(0x80ac58cd));
        assertTrue(art.supportsInterface(0x5b5e139f));
        assertTrue(art.supportsInterface(0x01ffc9a7));
        assertTrue(art.supportsInterface(0x49064906));
        assertTrue(art.supportsInterface(0x2a55205a));
        assertFalse(art.supportsInterface(0xffffffff));
        (address receiver, uint256 amount) = art.royaltyInfo(1, 1 ether);
        assertEq(receiver, treasury);
        assertEq(amount, 0.02 ether);
        (, amount) = art.royaltyInfo(1, type(uint256).max);
        assertEq(amount, type(uint256).max / 50);
    }
}
