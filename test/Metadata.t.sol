// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";
import {PlaneEncoding} from "../src/libraries/PlaneEncoding.sol";

contract MetadataTest is Fixture {
    function test_artMetadataSurvivesTransferSaleAndTime() public {
        PlaneArtData.Art memory a = defaultArt(1);
        a.themeId = mintTheme();
        a.levelId = mintLevel(1);
        vm.prank(alice);
        uint256 id = art.mint{value: FEE}(a, original);
        string memory uri = art.tokenURI(id);
        uint256 nonce = listing(id, alice, 1 ether);
        assertEq(art.tokenURI(id), uri);
        vm.prank(bob);
        art.buy{value: 1 ether}(id, nonce, active);
        vm.prank(themeHolder);
        themes.transferFrom(themeHolder, carol, 1);
        vm.prank(levelHolder);
        levels.transferFrom(levelHolder, carol, 1);
        vm.warp(block.timestamp + 1000 days);
        vm.roll(block.number + 1000);
        assertEq(art.tokenURI(id), uri);
    }

    function test_maximumPayloadRendersWithinBlockGasBudget() public {
        PlaneArtData.Art memory a = defaultArt(43);
        a.prototypes = new bytes[](1);
        a.prototypes[0] = perimeter();
        a.poses = new bytes(0);
        for (uint16 i; i < 128; ++i) {
            a.poses = bytes.concat(
                a.poses, abi.encodePacked(uint16(0), int16(i * 5), -int16(i * 3), uint16(i * 2))
            );
        }
        vm.prank(alice);
        uint256 gasBefore = gasleft();
        uint256 id = art.mint{value: FEE}(a, original);
        uint256 mintGas = gasBefore - gasleft();
        assertLt(mintGas, 15_000_000);
        gasBefore = gasleft();
        string memory uri = art.tokenURI(id);
        uint256 renderGas = gasBefore - gasleft();
        assertLt(renderGas, 15_000_000);
        assertGt(bytes(uri).length, 10_000);
        emit log_named_uint("maximum vertex/pose mint gas", mintGas);
        emit log_named_uint("maximum vertex/pose metadata gas", renderGas);
        bytes[] memory excessive = new bytes[](2);
        excessive[0] = a.prototypes[0];
        excessive[1] = square();
        a.prototypes = excessive;
        vm.prank(alice);
        vm.expectRevert(PlaneEncoding.InvalidPrototype.selector);
        art.mint{value: FEE}(a, original);
    }

    function test_denseEdgeBoundsAndMaximumThemeRemainUsable() public {
        PlaneThemeData.Theme memory t = PlaneThemeData.defaultTheme();
        t.palette = new bytes(56 * 3);
        t.paletteSizes = hex"08080808080808";
        t.colorMap = new bytes(64);
        for (uint256 i; i < 64; ++i) {
            t.colorMap[i] = bytes1(uint8(i % 56));
        }
        t.blendMode = 5;
        t.pattern = 3;
        t.strokeWidth = 2000;
        t.epoch = type(uint64).max;
        vm.prank(alice);
        uint256 themeId = themes.mint{value: FEE}(t);
        PlaneArtData.Art memory a = defaultArt(43);
        a.themeId = themeId;
        // A simple ring of long, almost parallel zigzag edges: their bounding boxes overlap heavily.
        bytes memory comb;
        for (int16 i; i < 124; ++i) {
            comb = bytes.concat(
                comb,
                abi.encodePacked(
                    i % 2 == 0 ? int16(0) : int16(10000), (i % 2 == 0 ? int16(0) : int16(10000)) + i * 2
                )
            );
        }
        comb = bytes.concat(
            comb,
            abi.encodePacked(
                int16(10010),
                int16(10248),
                int16(10010),
                int16(-10),
                int16(-10),
                int16(-10),
                int16(-10),
                int16(0)
            )
        );
        a.prototypes = new bytes[](1);
        a.prototypes[0] = comb;
        a.poses = new bytes(128 * 8);
        vm.prank(alice);
        uint256 gasBefore = gasleft();
        uint256 id = art.mint{value: FEE}(a, original);
        uint256 mintGas = gasBefore - gasleft();
        assertLt(mintGas, 15_000_000);
        gasBefore = gasleft();
        string memory uri = art.tokenURI(id);
        uint256 renderGas = gasBefore - gasleft();
        assertLt(renderGas, 15_000_000);
        assertGt(bytes(uri).length, 10_000);
        emit log_named_uint("dense-edge mint gas", mintGas);
        emit log_named_uint("combined maximum metadata gas", renderGas);
    }

    /// @dev scripts/check_metadata.py parses these actual contract outputs with standard JSON/XML parsers.
    function test_exportMetadata() public {
        uint256 levelId = mintLevel(1);
        emit log_named_string("metadata", levels.tokenURI(levelId));
        for (uint8 mode; mode < 6; ++mode) {
            PlaneThemeData.Theme memory t = PlaneThemeData.defaultTheme();
            t.blendMode = mode;
            t.pattern = mode % 5;
            t.driftAngle = -45;
            t.epoch = 123;
            vm.prank(alice);
            uint256 themeId = themes.mint{value: FEE}(t);
            emit log_named_string("metadata", themes.tokenURI(themeId));
            PlaneArtData.Art memory a = defaultArt(1);
            a.themeId = themeId;
            a.levelId = levelId;
            a.poses =
                bytes.concat(a.poses, abi.encodePacked(uint16(0x8000), int16(15), int16(-25), uint16(359)));
            vm.prank(alice);
            uint256 id = art.mint{value: FEE}(a, original);
            emit log_named_string("metadata", art.tokenURI(id));
        }
        assertEq(art.totalMinted(), 6);
    }

    function perimeter() internal pure returns (bytes memory vertices) {
        for (int16 i; i < 32; ++i) {
            vertices = bytes.concat(vertices, abi.encodePacked(i, int16(0)));
        }
        for (int16 i; i < 32; ++i) {
            vertices = bytes.concat(vertices, abi.encodePacked(int16(32), i));
        }
        for (int16 i; i < 32; ++i) {
            vertices = bytes.concat(vertices, abi.encodePacked(int16(32) - i, int16(32)));
        }
        for (int16 i; i < 32; ++i) {
            vertices = bytes.concat(vertices, abi.encodePacked(int16(0), int16(32) - i));
        }
    }
}
