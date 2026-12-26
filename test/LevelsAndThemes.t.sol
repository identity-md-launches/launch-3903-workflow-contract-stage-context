// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {PlaneLevelCascade} from "../src/PlaneLevelCascade.sol";
import {PlaneEncoding} from "../src/libraries/PlaneEncoding.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";

contract LevelsAndThemesTest is Fixture {
    function test_levelPayloadAndMetadataAreImmutable() public {
        uint256 id = mintLevel(4);
        PlaneLevelCascade.Level memory level = levels.getLevel(id);
        assertEq(level.setIndex, 4);
        assertEq(level.vertices, square());
        string memory uri = levels.tokenURI(id);
        assertContains(uri, "data:application/json;base64,");
        assertContains(levels.svg(id), '<polygon points="-10,-10 10,-10 10,10 -10,10 ');
        vm.prank(levelHolder);
        levels.transferFrom(levelHolder, bob, id);
        vm.warp(block.timestamp + 100 days);
        assertEq(levels.tokenURI(id), uri);
        assertTrue(levels.supportsInterface(0x80ac58cd));
        vm.expectRevert();
        levels.tokenURI(id + 1);
    }

    function test_invalidPolygons() public {
        bytes[] memory bad = new bytes[](7);
        bad[0] = hex"";
        bad[1] = hex"010203";
        bad[2] = abi.encodePacked(int16(0), int16(0), int16(1), int16(1), int16(2), int16(2));
        bad[3] = abi.encodePacked(
            int16(0), int16(0), int16(10), int16(10), int16(0), int16(10), int16(10), int16(0)
        );
        bad[4] = bytes.concat(square(), abi.encodePacked(int16(-10), int16(-10)));
        bad[5] = abi.encodePacked(
            int16(0),
            int16(0),
            int16(10),
            int16(0),
            int16(5),
            int16(0),
            int16(5),
            int16(10),
            int16(0),
            int16(10)
        );
        bad[6] = new bytes(129 * 4);
        for (uint256 i; i < bad.length; ++i) {
            vm.prank(alice);
            vm.expectRevert(PlaneEncoding.InvalidPolygon.selector);
            levels.mint{value: FEE}(1, bad[i]);
        }
        assertEq(levels.totalMinted(), 0);
        assertEq(address(levels).balance, 0);
    }

    function test_concaveAndClockwisePolygonsAccepted() public {
        bytes memory concave = abi.encodePacked(
            int16(0),
            int16(0),
            int16(10),
            int16(0),
            int16(5),
            int16(5),
            int16(10),
            int16(10),
            int16(0),
            int16(10)
        );
        vm.prank(alice);
        levels.mint{value: FEE}(43, concave);
        bytes memory reverse = abi.encodePacked(
            int16(0),
            int16(10),
            int16(10),
            int16(10),
            int16(5),
            int16(5),
            int16(10),
            int16(0),
            int16(0),
            int16(0)
        );
        vm.prank(alice);
        levels.mint{value: FEE}(43, reverse);
        assertEq(levels.totalMinted(), 2);
    }

    function testFuzz_nonzeroAreaCrossingsStillFail(uint16 rawWidth, uint16 rawHeight) public {
        int16 w = int16(uint16(bound(rawWidth, 1, 2000)));
        int16 h = int16(uint16(bound(rawHeight, 1, 2000)));
        // The extra lower-right vertex gives nonzero signed area despite the crossing diagonals.
        bytes memory crossing = abi.encodePacked(int16(0), int16(0), w, h, int16(0), h, w, int16(0), w, -h);
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidPolygon.selector);
        levels.mint{value: FEE}(1, crossing);
    }

    function test_nonAdjacentVertexTouchingEdgeFails() public {
        bytes memory touching = abi.encodePacked(
            int16(0),
            int16(0),
            int16(10),
            int16(0),
            int16(10),
            int16(10),
            int16(5),
            int16(0),
            int16(0),
            int16(10)
        );
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidPolygon.selector);
        levels.mint{value: FEE}(1, touching);
    }

    function testFuzz_validRectangles(int16 x, int16 y, uint16 width, uint16 height) public {
        int16 left = int16(bound(int256(x), -30000, 30000));
        int16 top = int16(bound(int256(y), -30000, 30000));
        int16 w = int16(uint16(bound(width, 1, 2000)));
        int16 h = int16(uint16(bound(height, 1, 2000)));
        bytes memory vertices = abi.encodePacked(left, top, left + w, top, left + w, top + h, left, top + h);
        vm.prank(alice);
        uint256 id = levels.mint{value: FEE}(1, vertices);
        assertEq(levels.getLevel(id).vertices, vertices);
    }

    function test_themeAllFieldsRoundTripAndFrozenEpoch() public {
        PlaneThemeData.Theme memory t = PlaneThemeData.Theme({
            palette: hex"73ed1dd5f122f4c12af019a9ed511df0de195adc18",
            paletteSizes: hex"0304",
            colorMap: hex"0003060201",
            blendMode: 3,
            pattern: 4,
            driftAngle: -123,
            strokeWidth: 250,
            epoch: type(uint64).max
        });
        vm.prank(alice);
        uint256 id = themes.mint{value: FEE}(t);
        assertEq(abi.encode(themes.getTheme(id)), abi.encode(t));
        string memory uri = themes.tokenURI(id);
        assertContains(themes.svg(id), 'id="merged"');
        assertContains(themes.svg(id), 'stroke-width="2.50"');
        assertContains(themes.svg(id), "<circle");
        vm.warp(36500 days);
        vm.prank(alice);
        themes.transferFrom(alice, bob, id);
        assertEq(themes.tokenURI(id), uri);
        assertEq(themes.pendingWithdrawals(treasury), FEE);
    }

    function test_everyBlendAndPatternRenders() public {
        for (uint8 blend; blend < 6; ++blend) {
            for (uint8 pattern; pattern < 5; ++pattern) {
                PlaneThemeData.Theme memory t = PlaneThemeData.defaultTheme();
                t.blendMode = blend;
                t.pattern = pattern;
                vm.prank(alice);
                uint256 id = themes.mint{value: FEE}(t);
                assertContains(themes.svg(id), "<svg ");
                assertContains(themes.tokenURI(id), "data:application/json;base64,");
            }
        }
    }

    function test_badThemeBounds() public {
        for (uint256 i; i < 13; ++i) {
            PlaneThemeData.Theme memory t = PlaneThemeData.defaultTheme();
            if (i == 0) t.paletteSizes = hex"";
            if (i == 1) t.paletteSizes = hex"00";
            if (i == 2) t.paletteSizes = hex"09";
            if (i == 3) t.paletteSizes = hex"0101010101010101";
            if (i == 4) t.palette = hex"ff00";
            if (i == 5) t.colorMap = hex"";
            if (i == 6) t.colorMap = hex"03";
            if (i == 7) t.colorMap = new bytes(65);
            if (i == 8) t.blendMode = 6;
            if (i == 9) t.pattern = 5;
            if (i == 10) t.driftAngle = 360;
            if (i == 11) t.driftAngle = -360;
            if (i == 12) t.strokeWidth = 2001;
            vm.prank(alice);
            vm.expectRevert(PlaneThemeData.InvalidTheme.selector);
            themes.mint{value: FEE}(t);
        }
        assertEq(themes.totalMinted(), 0);
        assertEq(themes.totalPending(), 0);
    }

    function test_maximumTheme() public {
        PlaneThemeData.Theme memory t = PlaneThemeData.defaultTheme();
        t.paletteSizes = hex"08080808080808";
        t.palette = new bytes(56 * 3);
        t.colorMap = new bytes(64);
        for (uint256 i; i < 64; ++i) {
            t.colorMap[i] = bytes1(uint8(i % 56));
        }
        t.strokeWidth = 2000;
        t.driftAngle = 359;
        vm.prank(alice);
        uint256 id = themes.mint{value: FEE}(t);
        assertContains(themes.svg(id), 'id="p6"');
        assertGt(bytes(themes.tokenURI(id)).length, 1000);
    }
}
