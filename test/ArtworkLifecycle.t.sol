// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {Fixture} from "./helpers/Fixture.sol";
import {PlaneSpotlight} from "../src/PlaneSpotlight.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";
import {PlaneEncoding} from "../src/libraries/PlaneEncoding.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";

contract ArtworkLifecycleTest is Fixture {
    function _twoShapes() private pure returns (PlaneArtData.Art memory a) {
        a = defaultArt(43);
        a.prototypes = new bytes[](2);
        a.prototypes[0] = square();
        a.prototypes[1] = hex"00000000000a00000000000a";
        a.poses = bytes.concat(hex"800180007fff0167", a.poses);
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_svgPreservesPoseOrderAndUsesFrozenColorMap(int16 x, int16 y, uint64 epoch) public {
        PlaneThemeData.Theme memory theme = PlaneThemeData.Theme({
            palette: hex"73ed1dd5f122f4c12a",
            paletteSizes: hex"0102",
            colorMap: hex"020001",
            blendMode: 1,
            pattern: 0,
            driftAngle: -359,
            strokeWidth: 1,
            epoch: epoch
        });
        PlaneArtData.Art memory a = _twoShapes();
        vm.prank(themeHolder);
        a.themeId = themes.mint{value: FEE}(theme);
        a.poses = bytes.concat(a.poses, abi.encodePacked(uint16(1), x, y, uint16(0)));
        vm.prank(alice);
        uint256 id = art.mint{value: FEE}(a, original);
        assertEq(abi.encode(art.getArtwork(id)), abi.encode(a));

        string memory svg = art.svg(id);
        string[3] memory colors = ["#f4c12a", "#73ed1d", "#d5f122"];
        uint256 phase = epoch % 3;
        uint256 first = vm.indexOf(
            svg,
            string.concat(
                'translate(-32768 32767) rotate(359) scale(-1 1)"><use href="#tile1" fill="',
                colors[phase],
                '"'
            )
        );
        uint256 second = vm.indexOf(
            svg,
            string.concat(
                'translate(-20 30) rotate(45)"><use href="#tile0" fill="', colors[(phase + 1) % 3], '"'
            )
        );
        uint256 third = vm.indexOf(
            svg,
            string.concat(
                "translate(",
                vm.toString(int256(x)),
                " ",
                vm.toString(int256(y)),
                ') rotate(0)"><use href="#tile1" fill="',
                colors[(phase + 2) % 3],
                '"'
            )
        );
        assertLt(first, second);
        assertLt(second, third);
        assertLt(third, type(uint256).max);
        assertContains(svg, 'stroke-width="0.01"');
    }

    function test_lateInvalidPoseOrShapeRejectsEntireMint() public {
        PlaneArtData.Art memory a = _twoShapes();
        a.levelId = mintLevel(43);
        a.themeId = mintTheme();
        uint256 beforeBalance = alice.balance;
        bytes memory prefix = a.poses;
        vm.startPrank(alice);
        a.poses = bytes.concat(prefix, hex"8002000000000000");
        vm.expectRevert(PlaneEncoding.InvalidPoses.selector);
        art.mint{value: FEE}(a, original);
        a.poses = bytes.concat(prefix, hex"0001000000000168");
        vm.expectRevert(PlaneEncoding.InvalidPoses.selector);
        art.mint{value: FEE}(a, original);
        a.poses = bytes.concat(prefix, hex"ff");
        vm.expectRevert(PlaneEncoding.InvalidPoses.selector);
        art.mint{value: FEE}(a, original);
        a.poses = prefix;
        a.prototypes[1] = hex"000000000001000100020002";
        vm.expectRevert(PlaneEncoding.InvalidPolygon.selector);
        art.mint{value: FEE}(a, original);
        vm.stopPrank();
        assertEq(alice.balance, beforeBalance);
        assertEq(art.totalMinted(), 0);
        assertEq(art.totalPending(), 0);
        assertEq(art.holderSetMask(alice), 0);
        assertEq(address(art).balance, 0);
    }

    function test_burnPreservesArchiveAndEscrowBoostButClosesLiveEndpoints() public {
        PlaneArtData.Art memory a = _twoShapes();
        a.themeId = mintTheme();
        a.levelId = mintLevel(43);
        vm.prank(alice);
        uint256 id = art.mint{value: FEE}(a, original);
        uint256 nonce = listing(id, alice, 1 ether);
        PlaneSpotlight.Kind kind = PlaneSpotlight.Kind.Art;
        vm.expectEmit(address(spotlight));
        emit PlaneSpotlight.Spotlighted(1, kind, id, carol, 0.002 ether);
        vm.prank(carol);
        spotlight.boost{value: 0.002 ether}(kind, id);
        vm.startPrank(bob);
        art.buy{value: 1 ether}(id, nonce, active);
        art.burn(id);
        vm.stopPrank();

        bytes memory missing = abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, id);
        vm.expectRevert(missing);
        art.ownerOf(id);
        vm.expectRevert(missing);
        art.svg(id);
        vm.expectRevert(missing);
        art.tokenURI(id);
        vm.startPrank(bob);
        vm.expectRevert(missing);
        art.burn(id);
        vm.expectRevert(missing);
        art.list(id, 1);
        vm.expectRevert(missing);
        spotlight.boost{value: 0.002 ether}(kind, id);
        vm.stopPrank();
        assertEq(art.holderSetMask(bob), 0);
        assertEq(art.totalPending(), FEE + 1 ether);
        assertEq(spotlight.totalBoosts(), 1);
        assertEq(spotlight.latestBoost(kind, id), 1);
        assertEq(spotlight.totalBoosted(kind, id), 0.002 ether);
        assertEq(spotlight.pendingWithdrawals(treasury), 0.002 ether);

        uint256 next = mintArt(alice, 1, active);
        assertEq(next, id + 1);
        assertEq(art.originalBroker(id), original);
        assertEq(abi.encode(art.getArtwork(id)), abi.encode(a));
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, 0));
        art.getArtwork(0);
        vm.expectRevert(abi.encodeWithSelector(IERC721Errors.ERC721NonexistentToken.selector, next + 1));
        art.getArtwork(next + 1);
    }
}
