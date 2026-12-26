// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

/// @notice Big-endian, signed-two's-complement codecs. No raw user text is ever inserted in SVG/JSON.
library PlaneEncoding {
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
        // Decode once rather than repeatedly indexing packed bytes inside the quadratic edge check. The
        // first vertex is repeated after the last, so edge k always runs from entry k to entry k + 1.
        int256[] memory xs = new int256[](n + 1);
        int256[] memory ys = new int256[](n + 1);
        for (uint256 i; i < n; ++i) {
            (xs[i], ys[i]) = point(data, i);
        }
        xs[n] = xs[0];
        ys[n] = ys[0];
        int256 area = 0;
        for (uint256 i; i < n; ++i) {
            int256 ax = xs[i];
            int256 ay = ys[i];
            int256 abx = xs[i + 1] - ax;
            int256 aby = ys[i + 1] - ay;
            area += _cross(ax, ay, abx, aby);
            if (abx == 0 && aby == 0) revert InvalidPolygon();
            // Adjacent edges may meet, but cannot double back over one another.
            uint256 previous = (i == 0 ? n : i) - 1;
            int256 px = xs[previous] - ax;
            int256 py = ys[previous] - ay;
            if (_cross(px, py, abx, aby) == 0 && px * abx + py * aby > 0) revert InvalidPolygon();
            // Edge 0 is also adjacent to the closing edge n - 1.
            // Nonadjacent duplicate vertices are also detected as endpoint intersections.
            if (_meetsLaterEdge(xs, ys, i, i == 0 ? n - 1 : n)) revert InvalidPolygon();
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

    /// @dev The cross product u x v of two vectors.
    function _cross(int256 ux, int256 uy, int256 vx, int256 vy) private pure returns (int256) {
        // All coordinates were decoded from int16. Differences are at most 65535, so even
        // the difference of products fits in int64, far inside int256's range.
        unchecked {
            return ux * vy - uy * vx;
        }
    }

    /// @dev Whether edge `i` meets any of the edges i + 2 .. end - 1. Works on stack values: the worst
    /// 128-vertex ring makes about 8,000 of these checks and must fit in one Ethereum transaction.
    function _meetsLaterEdge(int256[] memory xs, int256[] memory ys, uint256 i, uint256 end)
        private
        pure
        returns (bool)
    {
        // Indices are bounded by MAX_VERTICES. Every vertex is taken relative to the start of edge i, so
        // each term is at most 65535, each cross product fits in int64 and a product of two in int128.
        unchecked {
            uint256 j = i + 2;
            if (j >= end) return false;
            int256 ax = xs[i];
            int256 ay = ys[i];
            int256 bx = xs[i + 1] - ax;
            int256 by = ys[i + 1] - ay;
            int256 cx = xs[j] - ax;
            int256 cy = ys[j] - ay;
            // Side of edge i's line on which each later vertex lies. An edge ends where the next one
            // starts, so every vertex is classified once and carried into the next iteration.
            int256 c1 = bx * cy - by * cx;
            while (j < end) {
                ++j;
                int256 dx = xs[j] - ax;
                int256 dy = ys[j] - ay;
                int256 c2 = bx * dy - by * dx;
                // A positive product means both ends are strictly on one side: no contact with edge i.
                if (c1 * c2 <= 0) {
                    if (c1 == 0 && c2 == 0) {
                        // Collinear edges meet exactly when their spans along the shared line overlap.
                        if (bx != 0 ? _overlaps(bx, cx, dx) : _overlaps(by, cy, dy)) return true;
                    } else if ((cx * dy - cy * dx) * ((dx - cx) * (by - cy) - (dy - cy) * (bx - cx)) <= 0) {
                        // The later edge touches or crosses edge i's line, and edge i's two ends are not
                        // strictly on one side of the later edge's line either: the edges meet.
                        return true;
                    }
                }
                cx = dx;
                cy = dy;
                c1 = c2;
            }
            return false;
        }
    }

    /// @dev Whether the span between `c` and `d` shares a point with the span between 0 and `b`.
    function _overlaps(int256 b, int256 c, int256 d) private pure returns (bool) {
        // Disjoint only when c and d both lie outside the span and on the same side of it.
        unchecked {
            return !(c * (c - b) > 0 && d * (d - b) > 0 && c * d > 0);
        }
    }
}
