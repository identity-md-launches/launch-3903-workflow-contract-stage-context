// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @notice Big-endian, signed-two's-complement codecs. No raw user text is ever inserted in SVG/JSON.
library PlaneEncoding {
    struct Point {
        int256 x;
        int256 y;
    }

    uint256 internal constant MAX_VERTICES = 128;
    uint256 internal constant MAX_POSES = 128;
    uint256 internal constant MAX_PROTOTYPES = 16;
    uint256 internal constant MAX_TOTAL_PROTOTYPE_VERTICES = 128;

    error InvalidSetIndex();
    error InvalidPolygon();
    error InvalidPoses();
    error InvalidPrototype();

    function validateSet(uint8 setIndex) internal pure {
        if (setIndex == 0 || setIndex > 43) revert InvalidSetIndex();
    }

    function u16(bytes memory data, uint256 offset) internal pure returns (uint16) {
        return (uint16(uint8(data[offset])) << 8) | uint16(uint8(data[offset + 1]));
    }

    function i16(bytes memory data, uint256 offset) internal pure returns (int16) {
        return int16(u16(data, offset));
    }

    function point(bytes memory data, uint256 vertex) internal pure returns (int256 x, int256 y) {
        x = i16(data, vertex * 4);
        y = i16(data, vertex * 4 + 2);
    }

    /// @dev A single simple ring, at least three vertices, no repeated vertices, edges or intersections.
    function validatePolygon(bytes memory data) internal pure {
        uint256 n = data.length / 4;
        if (data.length % 4 != 0 || n < 3 || n > MAX_VERTICES) revert InvalidPolygon();
        // Decode once rather than repeatedly indexing packed bytes inside the quadratic edge check.
        Point[] memory vertices = new Point[](n);
        for (uint256 i; i < n; ++i) {
            (int256 x, int256 y) = point(data, i);
            vertices[i] = Point(x, y);
        }
        int256 area = 0;
        for (uint256 i; i < n; ++i) {
            Point memory a = vertices[i];
            Point memory b = vertices[(i + 1) % n];
            area += a.x * b.y - b.x * a.y;
            if (a.x == b.x && a.y == b.y) revert InvalidPolygon();
            // Adjacent edges may meet, but cannot double back over one another.
            Point memory p = vertices[(i + n - 1) % n];
            if (_cross(p, a, b) == 0 && (p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y) > 0) {
                revert InvalidPolygon();
            }
            for (uint256 j = i + 1; j < n; ++j) {
                if (j == i + 1 || (i == 0 && j == n - 1)) continue;
                // Nonadjacent duplicate vertices are also detected as endpoint intersections.
                if (_intersects(a, b, vertices[j], vertices[(j + 1) % n])) revert InvalidPolygon();
            }
        }
        if (area == 0) revert InvalidPolygon();
    }

    function validateArt(uint8 setIndex, bytes memory poses, bytes[] memory prototypes) internal pure {
        validateSet(setIndex);
        uint256 count = prototypes.length;
        if (count == 0 || count > MAX_PROTOTYPES) revert InvalidPrototype();
        uint256 vertices;
        for (uint256 i; i < count; ++i) {
            vertices += prototypes[i].length / 4;
            if (vertices > MAX_TOTAL_PROTOTYPE_VERTICES) revert InvalidPrototype();
            validatePolygon(prototypes[i]);
        }
        if (poses.length == 0 || poses.length % 8 != 0 || poses.length / 8 > MAX_POSES) {
            revert InvalidPoses();
        }
        for (uint256 i; i < poses.length; i += 8) {
            // Bit 15 reflects across the local Y axis; lower 15 bits select a prototype.
            if ((u16(poses, i) & 0x7fff) >= count || u16(poses, i + 6) >= 360) revert InvalidPoses();
        }
    }

    function points(bytes memory data) internal pure returns (string memory result) {
        for (uint256 i; i < data.length; i += 4) {
            result = string.concat(
                result,
                Strings.toStringSigned(i16(data, i)),
                ",",
                Strings.toStringSigned(i16(data, i + 2)),
                " "
            );
        }
    }

    /// @dev Bounds the raw polygon, with a small margin. Art uses a conservative rotation-safe bound.
    function viewBox(bytes memory data) internal pure returns (string memory) {
        int256 minX = type(int16).max;
        int256 minY = type(int16).max;
        int256 maxX = type(int16).min;
        int256 maxY = type(int16).min;
        for (uint256 i; i < data.length / 4; ++i) {
            (int256 x, int256 y) = point(data, i);
            if (x < minX) minX = x;
            if (y < minY) minY = y;
            if (x > maxX) maxX = x;
            if (y > maxY) maxY = y;
        }
        return box(minX - 4, minY - 4, maxX - minX + 8, maxY - minY + 8);
    }

    function box(int256 x, int256 y, int256 width, int256 height) internal pure returns (string memory) {
        return string.concat(
            Strings.toStringSigned(x),
            " ",
            Strings.toStringSigned(y),
            " ",
            Strings.toStringSigned(width),
            " ",
            Strings.toStringSigned(height)
        );
    }

    function hexData(bytes memory data) internal pure returns (string memory) {
        bytes16 digits = "0123456789abcdef";
        bytes memory result = new bytes(data.length * 2 + 2);
        result[0] = "0";
        result[1] = "x";
        for (uint256 i; i < data.length; ++i) {
            result[2 + 2 * i] = digits[uint8(data[i]) >> 4];
            result[3 + 2 * i] = digits[uint8(data[i]) & 15];
        }
        return string(result);
    }

    /// @dev Assemble bounded SVG fragments in one allocation instead of repeatedly copying the growing SVG.
    function join(string[] memory parts) internal pure returns (string memory) {
        uint256 length = 0;
        for (uint256 i; i < parts.length; ++i) {
            length += bytes(parts[i]).length;
        }
        bytes memory result = new bytes(length);
        uint256 offset = 0;
        for (uint256 i; i < parts.length; ++i) {
            bytes memory part = bytes(parts[i]);
            // Cancun MCOPY reads exactly this fragment and writes within the allocated output buffer.
            assembly ("memory-safe") {
                mcopy(add(add(result, 32), offset), add(part, 32), mload(part))
            }
            offset += part.length;
        }
        return string(result);
    }

    function _cross(Point memory a, Point memory b, Point memory c) private pure returns (int256) {
        // All coordinates were decoded from int16. Differences are at most 65535, so even
        // the difference of products fits in int64, far inside int256's range.
        unchecked {
            return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
        }
    }

    function _between(int256 a, int256 b, int256 c) private pure returns (bool) {
        return (a <= c && c <= b) || (b <= c && c <= a);
    }

    function _intersects(Point memory a, Point memory b, Point memory c, Point memory d)
        private
        pure
        returns (bool)
    {
        // Disjoint axis-aligned bounds cannot intersect. This also keeps long silhouette rings affordable.
        if (
            (a.x > b.x ? a.x : b.x) < (c.x < d.x ? c.x : d.x)
                || (c.x > d.x ? c.x : d.x) < (a.x < b.x ? a.x : b.x)
                || (a.y > b.y ? a.y : b.y) < (c.y < d.y ? c.y : d.y)
                || (c.y > d.y ? c.y : d.y) < (a.y < b.y ? a.y : b.y)
        ) return false;
        int256 c1 = _cross(a, b, c);
        int256 c2 = _cross(a, b, d);
        if ((c1 < 0 && c2 < 0) || (c1 > 0 && c2 > 0)) return false;
        int256 c3 = _cross(c, d, a);
        int256 c4 = _cross(c, d, b);
        if (c1 == 0 && _between(a.x, b.x, c.x) && _between(a.y, b.y, c.y)) return true;
        if (c2 == 0 && _between(a.x, b.x, d.x) && _between(a.y, b.y, d.y)) return true;
        if (c3 == 0 && _between(c.x, d.x, a.x) && _between(c.y, d.y, a.y)) return true;
        if (c4 == 0 && _between(c.x, d.x, b.x) && _between(c.y, d.y, b.y)) return true;
        return ((c1 < 0 && c2 > 0) || (c1 > 0 && c2 < 0)) && ((c3 < 0 && c4 > 0) || (c3 > 0 && c4 < 0));
    }
}
