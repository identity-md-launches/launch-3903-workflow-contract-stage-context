// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {PlaneEncoding} from "../../src/libraries/PlaneEncoding.sol";

/// @notice The first accepted validator's pairwise segment test, without its bounding-box shortcut. It is
/// too costly for a 128-vertex ring on Ethereum, and is kept only as the oracle the production validator
/// must match.
contract ReferencePolygon {
    struct Point {
        int256 x;
        int256 y;
    }

    function validate(bytes calldata data) external pure {
        uint256 n = data.length / 4;
        if (data.length % 4 != 0 || n < 3 || n > PlaneEncoding.MAX_VERTICES) {
            revert PlaneEncoding.InvalidPolygon();
        }
        Point[] memory vertices = new Point[](n);
        for (uint256 i; i < n; ++i) {
            (int256 x, int256 y) = PlaneEncoding.point(data, i);
            vertices[i] = Point(x, y);
        }
        int256 area = 0;
        for (uint256 i; i < n; ++i) {
            Point memory a = vertices[i];
            Point memory b = vertices[(i + 1) % n];
            area += a.x * b.y - b.x * a.y;
            if (a.x == b.x && a.y == b.y) revert PlaneEncoding.InvalidPolygon();
            Point memory p = vertices[(i + n - 1) % n];
            if (_cross(p, a, b) == 0 && (p.x - a.x) * (b.x - a.x) + (p.y - a.y) * (b.y - a.y) > 0) {
                revert PlaneEncoding.InvalidPolygon();
            }
            for (uint256 j = i + 1; j < n; ++j) {
                if (j == i + 1 || (i == 0 && j == n - 1)) continue;
                if (_intersects(a, b, vertices[j], vertices[(j + 1) % n])) {
                    revert PlaneEncoding.InvalidPolygon();
                }
            }
        }
        if (area == 0) revert PlaneEncoding.InvalidPolygon();
    }

    function _cross(Point memory a, Point memory b, Point memory c) private pure returns (int256) {
        return (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    }

    function _between(int256 a, int256 b, int256 c) private pure returns (bool) {
        return (a <= c && c <= b) || (b <= c && c <= a);
    }

    function _intersects(Point memory a, Point memory b, Point memory c, Point memory d)
        private
        pure
        returns (bool)
    {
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

/// @notice Exposes the production validator to an external call so a test can observe its revert.
contract ProductionPolygon {
    function validate(bytes calldata data) external pure {
        PlaneEncoding.validatePolygon(data);
    }
}
