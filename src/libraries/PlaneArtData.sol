// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {PlaneEncoding} from "./PlaneEncoding.sol";
import {PlaneThemeData} from "./PlaneThemeData.sol";

library PlaneArtData {
    struct Art {
        uint8 setIndex;
        uint256 themeId;
        uint256 levelId;
        bytes poses;
        bytes[] prototypes;
    }

    function properties(Art memory art) internal pure returns (string memory) {
        string memory geometry;
        for (uint256 i; i < art.prototypes.length; ++i) {
            geometry = string.concat(
                geometry, i == 0 ? "" : ",", '"', PlaneEncoding.hexData(art.prototypes[i]), '"'
            );
        }
        return string.concat(
            '{"encoding":"planes-v1","setIndex":',
            Strings.toString(art.setIndex),
            ',"themeId":"',
            Strings.toString(art.themeId),
            '","levelId":"',
            Strings.toString(art.levelId),
            '","poses":"',
            PlaneEncoding.hexData(art.poses),
            '","prototypes":[',
            geometry,
            "]}"
        );
    }

    function svg(Art memory art, PlaneThemeData.Theme memory theme) internal pure returns (string memory) {
        string memory defs = PlaneThemeData.definitions(theme);
        int256 radius;
        for (uint256 i; i < art.prototypes.length; ++i) {
            bytes memory vertices = art.prototypes[i];
            defs = string.concat(
                defs,
                '<polygon id="tile',
                Strings.toString(i),
                '" points="',
                PlaneEncoding.points(vertices),
                '"/>'
            );
            for (uint256 j; j < vertices.length / 4; ++j) {
                (int256 x, int256 y) = PlaneEncoding.point(vertices, j);
                int256 bound = (x < 0 ? -x : x) + (y < 0 ? -y : y);
                if (bound > radius) radius = bound;
            }
        }
        radius += 40; // Rotation-safe L1 bound, plus stroke/filter margin.
        string[] memory tiles = new string[](art.poses.length / 8);
        int256 minX = type(int16).max;
        int256 minY = type(int16).max;
        int256 maxX = type(int16).min;
        int256 maxY = type(int16).min;
        for (uint256 i; i < art.poses.length; i += 8) {
            uint16 proto = PlaneEncoding.u16(art.poses, i);
            int256 x = PlaneEncoding.i16(art.poses, i + 2);
            int256 y = PlaneEncoding.i16(art.poses, i + 4);
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
            string memory id = string.concat("tile", Strings.toString(proto & 0x7fff));
            tiles[i / 8] = string.concat(
                '<g transform="translate(',
                Strings.toStringSigned(x),
                " ",
                Strings.toStringSigned(y),
                ") rotate(",
                Strings.toString(PlaneEncoding.u16(art.poses, i + 6)),
                ")",
                (proto & 0x8000) != 0 ? " scale(-1 1)" : "",
                '"><use href="#',
                id,
                '" fill="',
                PlaneThemeData.fill(theme, i / 8),
                '"',
                PlaneThemeData.attributes(theme),
                "/>",
                PlaneThemeData.overlay(theme, id),
                "</g>"
            );
        }
        return string.concat(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="',
            PlaneEncoding.box(
                minX - radius, minY - radius, maxX - minX + 2 * radius, maxY - minY + 2 * radius
            ),
            '"><defs>',
            defs,
            "</defs>",
            PlaneEncoding.join(tiles),
            "</svg>"
        );
    }
}
