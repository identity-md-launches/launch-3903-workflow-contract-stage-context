// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {ProductionPolygon} from "./helpers/ReferencePolygon.sol";
import {PlaneEncoding} from "../src/libraries/PlaneEncoding.sol";

/// @notice Whether an outline is simple cannot depend on its first vertex, its direction, or how it is
/// mirrored or turned. The validator treats the closing edge and vertical lines specially, so check
/// verdicts known from the drawing in every presentation, up to the limits of int16.
contract PolygonSymmetryTest is Test {
    int16 private constant LOW = type(int16).min;
    int16 private constant HIGH = type(int16).max;
    ProductionPolygon private production;

    function setUp() public {
        production = new ProductionPolygon();
    }

    function _accepts(bytes memory polygon) private view returns (bool) {
        try production.validate(polygon) {
            return true;
        } catch (bytes memory reason) {
            assertEq(reason, abi.encodePacked(PlaneEncoding.InvalidPolygon.selector));
            return false;
        }
    }

    /// @dev Bits 0..2 mirror x, mirror y and swap the axes; bit 3 reverses the ring. `~v` is -1 - v,
    /// an exact mirror of the whole int16 range, unlike negation.
    function _present(bytes memory polygon, uint256 first, uint256 symmetry)
        private
        pure
        returns (bytes memory result)
    {
        uint256 n = polygon.length / 4;
        result = new bytes(polygon.length);
        for (uint256 i; i < n; ++i) {
            uint256 source = (first + (symmetry & 8 == 0 ? i : n - i)) % n;
            int16 x = PlaneEncoding.i16(polygon, source * 4);
            int16 y = PlaneEncoding.i16(polygon, source * 4 + 2);
            if (symmetry & 1 != 0) x = ~x;
            if (symmetry & 2 != 0) y = ~y;
            if (symmetry & 4 != 0) (x, y) = (y, x);
            bytes memory vertex = abi.encodePacked(x, y);
            for (uint256 j; j < 4; ++j) {
                result[i * 4 + j] = vertex[j];
            }
        }
    }

    function _checkAll(bytes memory polygon, bool expected, string memory drawing) private view {
        for (uint256 first; first < polygon.length / 4; ++first) {
            for (uint256 symmetry; symmetry < 16; ++symmetry) {
                bytes memory shown = _present(polygon, first, symmetry);
                assertEq(_accepts(shown), expected, string.concat(drawing, ": ", vm.toString(shown)));
            }
        }
    }

    function test_simpleOutlinesAcceptedInEveryPresentation() public view {
        _checkAll(abi.encodePacked(LOW, LOW, HIGH, LOW, HIGH, HIGH, LOW, HIGH), true, "whole plane");
        _checkAll(abi.encodePacked(LOW, LOW, HIGH, HIGH, HIGH, HIGH - 1), true, "thinnest sliver");
        _checkAll(
            abi.encodePacked(
                LOW, LOW, HIGH, LOW, HIGH, int16(0), int16(0), int16(0), int16(0), HIGH, LOW, HIGH
            ),
            true,
            "L"
        );
        // One side holds four edges on the same line, reaching both ends of the range.
        _checkAll(
            abi.encodePacked(
                LOW, LOW, int16(-7), LOW, int16(0), LOW, int16(9), LOW, HIGH, LOW, int16(3), HIGH
            ),
            true,
            "subdivided side"
        );
        // Two separate feet stand on one line, one unit apart.
        _checkAll(
            abi.encodePacked(
                LOW,
                LOW,
                int16(0),
                LOW,
                int16(0),
                int16(0),
                int16(1),
                int16(0),
                int16(1),
                LOW,
                HIGH,
                LOW,
                HIGH,
                HIGH,
                LOW,
                HIGH
            ),
            true,
            "feet on one line"
        );
    }

    function test_touchingOverlappingAndCrossingOutlinesRejectedInEveryPresentation() public view {
        _checkAll(abi.encodePacked(LOW, LOW, HIGH, HIGH, HIGH, LOW, LOW, HIGH), false, "bow tie");
        _checkAll(
            abi.encodePacked(LOW, LOW, HIGH, LOW, HIGH, HIGH, int16(0), LOW, LOW, HIGH),
            false,
            "corner on side"
        );
        _checkAll(
            abi.encodePacked(
                LOW, LOW, int16(0), int16(0), HIGH, LOW, HIGH, HIGH, int16(0), int16(0), LOW, HIGH
            ),
            false,
            "shared corner"
        );
        // The slot between the feet closes: the second foot stands partly on the first.
        _checkAll(
            abi.encodePacked(
                LOW,
                LOW,
                int16(5),
                LOW,
                int16(5),
                int16(0),
                int16(1),
                int16(0),
                int16(1),
                LOW,
                HIGH,
                LOW,
                HIGH,
                HIGH,
                LOW,
                HIGH
            ),
            false,
            "overlapping feet"
        );
        _checkAll(
            abi.encodePacked(LOW, LOW, HIGH, LOW, int16(0), LOW, int16(0), HIGH), false, "side doubles back"
        );
        _checkAll(abi.encodePacked(LOW, LOW, int16(0), int16(0), HIGH - 1, HIGH - 1), false, "straight line");
        _checkAll(
            abi.encodePacked(LOW, LOW, HIGH, LOW, HIGH, LOW, HIGH, HIGH), false, "vertex repeated in place"
        );
    }

    /// forge-config: default.fuzz.runs = 1000
    function testFuzz_verdictDoesNotDependOnPresentation(
        uint256 seed,
        uint8 count,
        uint256 first,
        uint8 symmetry
    ) public view {
        uint256 half = bound(count, 2, 10);
        bytes memory polygon;
        // An upper chain walks right and a lower chain walks back: always simple, spanning all of int16.
        for (uint256 i; i < 2 * half; ++i) {
            seed = uint256(keccak256(abi.encode(seed)));
            uint256 column = i < half ? i : 2 * half - 1 - i;
            int256 x = int256(LOW) + int256(column * 65535 / (half - 1));
            int256 y = int256(1 + seed % 3) * 10922;
            polygon = bytes.concat(polygon, abi.encodePacked(int16(x), int16(i < half ? y : -y)));
        }
        first = bound(first, 0, 2 * half - 1);
        assertTrue(_accepts(polygon));
        assertTrue(_accepts(_present(polygon, first, symmetry % 16)));
        // Drop one vertex onto another column or row; the outline may survive, touch itself or cross.
        seed = uint256(keccak256(abi.encode(seed)));
        uint256 moved = seed % (2 * half);
        uint256 column_ = ((seed >> 8) % (2 * half)) * 4;
        uint256 row = ((seed >> 16) % (2 * half)) * 4 + 2;
        for (uint256 i; i < 2; ++i) {
            polygon[moved * 4 + i] = polygon[column_ + i];
            polygon[moved * 4 + 2 + i] = polygon[row + i];
        }
        assertEq(_accepts(_present(polygon, first, symmetry % 16)), _accepts(polygon), vm.toString(polygon));
    }
}
