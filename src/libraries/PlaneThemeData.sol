// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {PlaneEncoding} from "./PlaneEncoding.sol";

/// @notice Immutable theme schema and deterministic snapshot rendering shared by Theme and Art.
library PlaneThemeData {
    struct Theme {
        bytes palette; // Consecutive RGB24 stops, big endian.
        bytes paletteSizes; // 1..7 groups, each containing 1..8 stops.
        bytes colorMap; // 1..64 zero-based indices into the flattened palette.
        uint8 blendMode; // Drift, Solid, Overprint, Merged, Radial, Relief.
        uint8 pattern; // None, Inset, Hatch, Cross, Dots.
        int16 driftAngle; // -359..359 degrees.
        uint16 strokeWidth; // Hundredths of an SVG coordinate unit, 0..2000.
        uint64 epoch; // Frozen phase, never derived from block time.
    }

    error InvalidTheme();

    function validate(Theme memory t) internal pure {
        uint256 groups = t.paletteSizes.length;
        if (groups == 0 || groups > 7 || t.colorMap.length == 0 || t.colorMap.length > 64) {
            revert InvalidTheme();
        }
        uint256 stops;
        for (uint256 i; i < groups; ++i) {
            uint256 size = uint8(t.paletteSizes[i]);
            if (size == 0 || size > 8) revert InvalidTheme();
            stops += size;
        }
        if (t.palette.length != stops * 3) revert InvalidTheme();
        for (uint256 i; i < t.colorMap.length; ++i) {
            if (uint8(t.colorMap[i]) >= stops) revert InvalidTheme();
        }
        if (
            t.blendMode > 5 || t.pattern > 4 || t.driftAngle < -359 || t.driftAngle > 359
                || t.strokeWidth > 2000
        ) {
            revert InvalidTheme();
        }
    }

    function defaultTheme() internal pure returns (Theme memory t) {
        t.palette = hex"f5f0e2d4b68a6e7c56";
        t.paletteSizes = hex"03";
        t.colorMap = hex"000102";
        t.strokeWidth = 100;
    }

    function properties(Theme memory t) internal pure returns (string memory) {
        return string.concat(
            '{"palette":"',
            PlaneEncoding.hexData(t.palette),
            '","paletteSizes":"',
            PlaneEncoding.hexData(t.paletteSizes),
            '","colorMap":"',
            PlaneEncoding.hexData(t.colorMap),
            '","blendMode":',
            Strings.toString(t.blendMode),
            ',"pattern":',
            Strings.toString(t.pattern),
            ',"driftAngle":',
            Strings.toStringSigned(t.driftAngle),
            ',"strokeWidth":',
            Strings.toString(t.strokeWidth),
            ',"epoch":"',
            Strings.toString(t.epoch),
            '"}'
        );
    }

    function color(Theme memory t, uint256 index) internal pure returns (string memory) {
        uint256 offset = index * 3;
        bytes16 digits = "0123456789abcdef";
        bytes memory result = new bytes(7);
        result[0] = "#";
        for (uint256 i; i < 3; ++i) {
            uint8 value = uint8(t.palette[offset + i]);
            result[1 + i * 2] = digits[value >> 4];
            result[2 + i * 2] = digits[value & 15];
        }
        return string(result);
    }

    function stroke(Theme memory t) internal pure returns (string memory) {
        uint256 fraction = t.strokeWidth % 100;
        return string.concat(
            Strings.toString(t.strokeWidth / 100), ".", fraction < 10 ? "0" : "", Strings.toString(fraction)
        );
    }

    function fill(Theme memory t, uint256 tile) internal pure returns (string memory) {
        uint256 index = uint8(t.colorMap[(tile + t.epoch % t.colorMap.length) % t.colorMap.length]);
        if (t.blendMode == 1 || t.blendMode == 2) return color(t, index);
        if (t.blendMode == 3) return "url(#merged)";
        uint256 group;
        uint256 end = uint8(t.paletteSizes[0]);
        while (index >= end) {
            ++group;
            end += uint8(t.paletteSizes[group]);
        }
        return string.concat("url(#p", Strings.toString(group), ")");
    }

    function attributes(Theme memory t) internal pure returns (string memory) {
        string memory extra;
        if (t.blendMode == 2) extra = ' style="mix-blend-mode:multiply" opacity="0.8"';
        if (t.blendMode == 5) extra = ' filter="url(#relief)"';
        return
            string.concat(' stroke="#25251f" stroke-linejoin="round" stroke-width="', stroke(t), '"', extra);
    }

    function definitions(Theme memory t) internal pure returns (string memory result) {
        uint256 start;
        for (uint256 i; i < t.paletteSizes.length; ++i) {
            uint256 size = uint8(t.paletteSizes[i]);
            result = string.concat(result, _gradient(t, string.concat("p", Strings.toString(i)), start, size));
            start += size;
        }
        if (t.blendMode == 3) {
            result = string.concat(result, _gradient(t, "merged", 0, t.palette.length / 3));
        }
        if (t.blendMode == 5) {
            result = string.concat(
                result,
                '<filter id="relief" x="-50%" y="-50%" width="200%" height="200%"><feDropShadow dx="1" dy="2" stdDeviation="1" flood-opacity="0.35"/></filter>'
            );
        }
        if (t.pattern >= 2) {
            string memory mark =
                '<path d="M0 0L0 8" stroke="#25251f" stroke-opacity="0.35" stroke-width="1"/>';
            if (t.pattern == 3) {
                mark = '<path d="M0 0L0 8M0 0L8 0" stroke="#25251f" stroke-opacity="0.35" stroke-width="1"/>';
            }
            if (t.pattern == 4) mark = '<circle cx="4" cy="4" r="1" fill="#25251f" fill-opacity="0.35"/>';
            result = string.concat(
                result,
                '<pattern id="overlay" patternUnits="userSpaceOnUse" width="8" height="8" patternTransform="rotate(',
                Strings.toStringSigned(t.driftAngle),
                ')">',
                mark,
                "</pattern>"
            );
        }
    }

    function overlay(Theme memory t, string memory prototypeId) internal pure returns (string memory) {
        if (t.pattern == 0) return "";
        if (t.pattern == 1) {
            return string.concat(
                '<use href="#',
                prototypeId,
                '" transform="scale(0.82)" fill="none" stroke="#25251f" stroke-width="',
                stroke(t),
                '"/>'
            );
        }
        return string.concat('<use href="#', prototypeId, '" fill="url(#overlay)" stroke="none"/>');
    }

    function swatch(Theme memory t) internal pure returns (string memory) {
        string[] memory tiles = new string[](t.colorMap.length);
        for (uint256 i; i < t.colorMap.length; ++i) {
            tiles[i] = string.concat(
                '<g transform="translate(',
                Strings.toString((i % 8) * 40),
                " ",
                Strings.toString((i / 8) * 40),
                ')"><use href="#swatch" fill="',
                fill(t, i),
                '"',
                attributes(t),
                "/>",
                overlay(t, "swatch"),
                "</g>"
            );
        }
        return string.concat(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="-16 -16 ',
            Strings.toString((t.colorMap.length < 8 ? t.colorMap.length : 8) * 40 + 32),
            " ",
            Strings.toString(((t.colorMap.length + 7) / 8) * 40 + 32),
            '"><defs><rect id="swatch" x="2" y="2" width="36" height="36"/>',
            definitions(t),
            "</defs>",
            PlaneEncoding.join(tiles),
            "</svg>"
        );
    }

    function _gradient(Theme memory t, string memory id, uint256 start, uint256 count)
        private
        pure
        returns (string memory)
    {
        string memory stops;
        for (uint256 i; i < count; ++i) {
            stops = string.concat(
                stops,
                '<stop offset="',
                Strings.toString(count == 1 ? 0 : i * 100 / (count - 1)),
                '%" stop-color="',
                color(t, start + i),
                '"/>'
            );
        }
        if (t.blendMode == 4) {
            return string.concat('<radialGradient id="', id, '">', stops, "</radialGradient>");
        }
        return string.concat(
            '<linearGradient id="',
            id,
            '" gradientTransform="rotate(',
            Strings.toStringSigned(int256(t.driftAngle) + int256(uint256(t.epoch % 360))),
            ' .5 .5)">',
            stops,
            "</linearGradient>"
        );
    }
}
