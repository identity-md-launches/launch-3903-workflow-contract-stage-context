// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {LaunchToken} from "../../src/LaunchToken.sol";
import {PlaneArtNFT} from "../../src/PlaneArtNFT.sol";
import {PlaneLevelCascade} from "../../src/PlaneLevelCascade.sol";
import {PlaneThemeNFT} from "../../src/PlaneThemeNFT.sol";
import {PlaneSpotlight} from "../../src/PlaneSpotlight.sol";
import {PullPayments} from "../../src/base/PullPayments.sol";
import {PlaneEncoding} from "../../src/libraries/PlaneEncoding.sol";
import {PlaneArtData} from "../../src/libraries/PlaneArtData.sol";
import {PlaneThemeData} from "../../src/libraries/PlaneThemeData.sol";

abstract contract Fixture is Test {
    uint256 internal constant FEE = 0.005 ether;
    address internal treasury;
    address internal alice;
    address internal bob;
    address internal carol;
    address internal levelHolder;
    address internal themeHolder;
    address internal original;
    address internal active;
    LaunchToken internal token;
    PlaneArtNFT internal art;
    PlaneLevelCascade internal levels;
    PlaneThemeNFT internal themes;
    PlaneSpotlight internal spotlight;

    function setUp() public virtual {
        treasury = makeAddr("launch owner");
        alice = makeAddr("alice");
        bob = makeAddr("bob");
        carol = makeAddr("carol");
        levelHolder = makeAddr("level holder");
        themeHolder = makeAddr("theme holder");
        original = makeAddr("original broker");
        active = makeAddr("buyer broker");
        token = new LaunchToken();
        levels = new PlaneLevelCascade(treasury);
        themes = new PlaneThemeNFT(treasury);
        art = new PlaneArtNFT(treasury, address(levels), address(themes));
        spotlight = new PlaneSpotlight(treasury, address(art), address(levels), address(themes));
        vm.deal(alice, 100 ether);
        vm.deal(bob, 100 ether);
        vm.deal(carol, 100 ether);
        vm.deal(levelHolder, 100 ether);
        vm.deal(themeHolder, 100 ether);
    }

    function square() internal pure returns (bytes memory) {
        return abi.encodePacked(
            int16(-10), int16(-10), int16(10), int16(-10), int16(10), int16(10), int16(-10), int16(10)
        );
    }

    function defaultArt(uint8 setIndex) internal pure returns (PlaneArtData.Art memory a) {
        a.setIndex = setIndex;
        a.poses = abi.encodePacked(uint16(0), int16(-20), int16(30), uint16(45));
        a.prototypes = new bytes[](1);
        a.prototypes[0] = square();
    }

    function mintArt(address recipient, uint8 setIndex, address broker) internal returns (uint256) {
        PlaneArtData.Art memory a = defaultArt(setIndex);
        vm.prank(recipient);
        return art.mint{value: FEE}(a, broker);
    }

    function mintLevel(uint8 setIndex) internal returns (uint256) {
        vm.prank(levelHolder);
        return levels.mint{value: FEE}(setIndex, square());
    }

    function mintTheme() internal returns (uint256) {
        PlaneThemeData.Theme memory t = PlaneThemeData.defaultTheme();
        vm.prank(themeHolder);
        return themes.mint{value: FEE}(t);
    }

    function listing(uint256 id, address seller, uint256 price) internal returns (uint256) {
        vm.prank(seller);
        return art.list(id, price);
    }

    function assertContains(string memory haystack, string memory needle) internal pure {
        bytes memory h = bytes(haystack);
        bytes memory n = bytes(needle);
        bool found;
        for (uint256 i; i + n.length <= h.length; ++i) {
            bool matches = true;
            for (uint256 j; j < n.length; ++j) {
                if (h[i + j] != n[j]) {
                    matches = false;
                    break;
                }
            }
            if (matches) {
                found = true;
                break;
            }
        }
        assertTrue(found, string.concat("missing substring: ", needle));
    }
}
