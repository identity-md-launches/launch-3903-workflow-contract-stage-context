// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {PlaneSpotlight} from "../src/PlaneSpotlight.sol";

contract SpotlightTest is Fixture {
    function test_anyUserCanBoostAllThreeKinds() public {
        uint256 artId = mintArt(alice, 1, original);
        mintLevel(1);
        mintTheme();
        vm.warp(123456);
        for (uint8 i; i < 3; ++i) {
            PlaneSpotlight.Kind kind = PlaneSpotlight.Kind(i);
            vm.prank(bob);
            uint256 id = spotlight.boost{value: 0.002 ether}(kind, 1);
            assertEq(id, i + 1);
            (
                PlaneSpotlight.Kind savedKind,
                uint256 tokenId,
                address supporter,
                uint256 amount,
                uint256 timestamp
            ) = spotlight.boosts(id);
            assertEq(uint8(savedKind), i);
            assertEq(tokenId, 1);
            assertEq(supporter, bob);
            assertEq(amount, 0.002 ether);
            assertEq(timestamp, 123456);
            assertEq(spotlight.totalBoosted(kind, 1), 0.002 ether);
            assertEq(spotlight.latestBoost(kind, 1), id);
        }
        assertEq(spotlight.pendingWithdrawals(treasury), 0.006 ether);
        assertEq(spotlight.collection(PlaneSpotlight.Kind.Art), address(art));
        assertEq(spotlight.collection(PlaneSpotlight.Kind.Level), address(levels));
        assertEq(spotlight.collection(PlaneSpotlight.Kind.Theme), address(themes));
        vm.prank(alice);
        art.burn(artId);
        assertEq(spotlight.totalBoosted(PlaneSpotlight.Kind.Art, artId), 0.002 ether);
        vm.prank(bob);
        vm.expectRevert();
        spotlight.boost{value: 0.002 ether}(PlaneSpotlight.Kind.Art, artId);
    }

    function testFuzz_boostOverMinimumAndRepeatedEntries(uint96 amount) public {
        uint256 value = bound(amount, 0.002 ether, 10 ether);
        mintArt(alice, 1, address(0));
        vm.prank(bob);
        spotlight.boost{value: value}(PlaneSpotlight.Kind.Art, 1);
        vm.prank(carol);
        spotlight.boost{value: value}(PlaneSpotlight.Kind.Art, 1);
        assertEq(spotlight.totalBoosts(), 2);
        assertEq(spotlight.totalBoosted(PlaneSpotlight.Kind.Art, 1), value * 2);
        assertEq(spotlight.totalPending(), value * 2);
        assertEq(address(spotlight).balance, value * 2);
        vm.prank(treasury);
        spotlight.withdraw();
        assertEq(treasury.balance, value * 2);
    }

    function test_smallBoostMissingTokensAndInvalidKindsFail() public {
        vm.prank(alice);
        vm.expectRevert(PlaneSpotlight.BoostTooSmall.selector);
        spotlight.boost{value: 0.002 ether - 1}(PlaneSpotlight.Kind.Art, 1);
        vm.prank(alice);
        vm.expectRevert();
        spotlight.boost{value: 0.002 ether}(PlaneSpotlight.Kind.Art, 1);
        vm.deal(address(this), 1 ether);
        (bool ok,) = address(spotlight).call{value: 0.002 ether}(
            abi.encodeWithSignature("boost(uint8,uint256)", uint8(3), uint256(1))
        );
        assertFalse(ok);
        assertEq(spotlight.totalBoosts(), 0);
        assertEq(spotlight.totalPending(), 0);
    }
}
