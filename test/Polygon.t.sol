// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {ReferencePolygon, ProductionPolygon} from "./helpers/ReferencePolygon.sol";
import {PlaneEncoding} from "../src/libraries/PlaneEncoding.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";

/// @notice The polygon validator must agree with the plain pairwise oracle on every input, and its most
/// expensive accepted inputs must be mintable in a single Ethereum transaction.
contract PolygonTest is Fixture {
    /// EIP-7825 per-transaction limit on Ethereum. Mints are held to half of it, leaving room for the
    /// 21,000 base cost, calldata, wallet overhead and gas-estimation margins.
    uint256 internal constant TRANSACTION_GAS_CAP = 16_777_216;
    uint256 internal constant MINT_GAS_BUDGET = TRANSACTION_GAS_CAP / 2;

    ReferencePolygon internal oracle;
    ProductionPolygon internal production;

    function setUp() public override {
        super.setUp();
        oracle = new ReferencePolygon();
        production = new ProductionPolygon();
    }

    function accepts(bytes memory polygon) internal view returns (bool) {
        try production.validate(polygon) {
            return true;
        } catch (bytes memory reason) {
            assertEq(bytes4(reason), PlaneEncoding.InvalidPolygon.selector, "unexpected revert");
            assertEq(reason.length, 4);
            return false;
        }
    }

    function referenceAccepts(bytes memory polygon) internal view returns (bool) {
        try oracle.validate(polygon) {
            return true;
        } catch {
            return false;
        }
    }

    /// @dev `pairs` tangents of the parabola y = x^2 / 6000 fanning out from the line x = -4000, joined
    /// by connectors and closed over the top. No two edges touch, yet every later edge straddles the
    /// line through every earlier one and all bounds are nested, so no pair is dismissed early.
    function fan(uint256 pairs) internal pure returns (bytes memory data) {
        for (uint256 k; k < pairs; ++k) {
            int256 x = int256(k) * 150;
            data = bytes.concat(
                data,
                abi.encodePacked(
                    int16(-4000), int16((-8000 * x - x * x) / 6000), int16(x), int16(x * x / 6000)
                )
            );
        }
        int256 last = int256(pairs - 1) * 150;
        data = bytes.concat(data, abi.encodePacked(int16(last), int16(15000), int16(-4000), int16(15000)));
    }

    /// @dev A triangle whose vertical side is cut into `count - 2` collinear edges. Every pair of
    /// those edges lies on one line without touching, the longest path for collinear arrangements.
    function subdivided(uint256 count) internal pure returns (bytes memory data) {
        for (uint256 k; k + 1 < count; ++k) {
            data = bytes.concat(data, abi.encodePacked(int16(0), int16(int256(k) * 7)));
        }
        data = bytes.concat(data, abi.encodePacked(int16(500), int16(300)));
    }

    function test_worstCaseLevelsMintWithinTransactionGasCap() public {
        bytes[] memory shapes = new bytes[](2);
        shapes[0] = fan(63);
        shapes[1] = subdivided(128);
        for (uint256 i; i < shapes.length; ++i) {
            assertEq(shapes[i].length, PlaneEncoding.MAX_VERTICES * 4);
            vm.prank(alice);
            uint256 gasBefore = gasleft();
            uint256 id = levels.mint{value: FEE, gas: MINT_GAS_BUDGET}(1, shapes[i]);
            uint256 mintGas = gasBefore - gasleft();
            assertLt(mintGas, MINT_GAS_BUDGET);
            assertEq(levels.ownerOf(id), alice);
            assertEq(levels.getLevel(id).vertices, shapes[i]);
            emit log_named_uint(i == 0 ? "fan level mint gas" : "subdivided level mint gas", mintGas);
        }
    }

    function test_worstCaseArtMintsWithinTransactionGasCap() public {
        PlaneArtData.Art memory a = defaultArt(1);
        a.poses = new bytes(0);
        for (uint16 i; i < PlaneEncoding.MAX_POSES; ++i) {
            a.poses = bytes.concat(
                a.poses, abi.encodePacked(uint16(0), int16(i * 5), -int16(i * 3), uint16(i * 2))
            );
        }
        a.levelId = mintLevel(1);
        a.themeId = mintTheme();
        bytes[] memory shapes = new bytes[](2);
        shapes[0] = fan(63);
        shapes[1] = subdivided(128);
        for (uint256 i; i < shapes.length; ++i) {
            a.prototypes[0] = shapes[i];
            vm.prank(alice);
            uint256 gasBefore = gasleft();
            uint256 id = art.mint{value: FEE, gas: MINT_GAS_BUDGET}(a, original);
            uint256 mintGas = gasBefore - gasleft();
            assertLt(mintGas, MINT_GAS_BUDGET);
            assertEq(art.ownerOf(id), alice);
            assertEq(abi.encode(art.getArtwork(id)), abi.encode(a));
            emit log_named_uint(i == 0 ? "fan art mint gas" : "subdivided art mint gas", mintGas);
        }
    }

    function test_worstCaseShapesMatchReferenceAndRejectOneMovedVertex() public view {
        bytes memory shape = fan(63);
        assertTrue(accepts(shape));
        assertTrue(referenceAccepts(shape));
        // Pull the last tangent's tip across its neighbours: only the full pairwise check can see it.
        shape[4 * 125] = bytes1(uint8(0xf0));
        assertFalse(accepts(shape));
        assertFalse(referenceAccepts(shape));

        shape = subdivided(128);
        assertTrue(accepts(shape));
        assertTrue(referenceAccepts(shape));
        // Push one vertex of the side out to x = 600, a spike through the far edge of the triangle.
        shape[4 * 100] = bytes1(uint8(0x02));
        shape[4 * 100 + 1] = bytes1(uint8(0x58));
        assertFalse(accepts(shape));
        assertFalse(referenceAccepts(shape));
    }

    /// @dev Vertex `v` of a `side` x `side` lattice centred on the origin, scaled by `scale`.
    function lattice(uint256 v, uint256 side, int256 scale) internal pure returns (bytes memory) {
        int256 half = int256(side / 2);
        return
            abi.encodePacked(
                int16((int256(v % side) - half) * scale), int16((int256(v / side) - half) * scale)
            );
    }

    /// Every triangle and quadrilateral on a 3 x 3 lattice, where almost every arrangement is
    /// degenerate: repeated vertices, collinear runs, doubling back, touching and crossing edges.
    function test_everySmallLatticePolygonMatchesReference() public view {
        uint256 accepted;
        uint256 rejected;
        // Codes below 729 spell a triangle; codes from 729 up to 729 + 6561 a quadrilateral.
        for (uint256 code; code < 729 + 6561; ++code) {
            uint256 digits = code < 729 ? code : code - 729;
            bytes memory polygon = bytes.concat(
                lattice(digits % 9, 3, 1), lattice(digits / 9 % 9, 3, 1), lattice(digits / 81 % 9, 3, 1)
            );
            if (code >= 729) polygon = bytes.concat(polygon, lattice(digits / 729, 3, 1));
            bool expected = referenceAccepts(polygon);
            assertEq(accepts(polygon), expected, vm.toString(polygon));
            if (expected) ++accepted;
            else ++rejected;
        }
        assertGt(accepted, 500);
        assertGt(rejected, 500);
    }

    function testFuzz_latticePolygonsMatchReference(uint256 seed, uint8 count, uint8 side, int16 scale)
        public
        view
    {
        uint256 n = bound(uint256(count), 3, 12);
        uint256 width = bound(uint256(side), 2, 7);
        int256 step = bound(int256(scale), -4000, 4000);
        bytes memory polygon;
        for (uint256 i; i < n; ++i) {
            seed = uint256(keccak256(abi.encode(seed)));
            polygon = bytes.concat(polygon, lattice(seed % (width * width), width, step));
        }
        assertEq(accepts(polygon), referenceAccepts(polygon), vm.toString(polygon));
    }

    /// Rings that are simple by construction, an upper chain running right over a lower chain running
    /// back left, both full of collinear runs; then the same ring with one vertex moved elsewhere on
    /// the grid, which leaves it valid or makes far-apart edges touch, overlap or cross.
    function testFuzz_monotoneRingsAndOneMovedVertexMatchReference(uint256 seed, uint8 half, int16 scale)
        public
        view
    {
        uint256 m = bound(uint256(half), 2, 12);
        int256 step = bound(int256(scale), 1, 1000);
        bytes memory polygon;
        for (uint256 k; k < 2 * m; ++k) {
            seed = uint256(keccak256(abi.encode(seed)));
            int256 x = int256(k < m ? k : 2 * m - 1 - k);
            int256 y = int256(1 + seed % 3);
            polygon = bytes.concat(polygon, abi.encodePacked(int16(x * step), int16((k < m ? y : -y) * step)));
        }
        assertTrue(accepts(polygon), vm.toString(polygon));
        assertTrue(referenceAccepts(polygon), vm.toString(polygon));
        seed = uint256(keccak256(abi.encode(seed)));
        bytes memory vertex = abi.encodePacked(
            int16(int256((seed >> 8) % m) * step), int16((int256((seed >> 16) % 7) - 3) * step)
        );
        uint256 moved = seed % (2 * m);
        for (uint256 i; i < 4; ++i) {
            polygon[moved * 4 + i] = vertex[i];
        }
        assertEq(accepts(polygon), referenceAccepts(polygon), vm.toString(polygon));
    }

    function testFuzz_arbitraryPolygonsMatchReference(bytes memory raw, uint8 count) public view {
        uint256 n = bound(uint256(count), 0, raw.length / 4);
        if (n > 24) n = 24;
        bytes memory polygon = new bytes(n * 4);
        for (uint256 i; i < polygon.length; ++i) {
            polygon[i] = raw[i];
        }
        assertEq(accepts(polygon), referenceAccepts(polygon), vm.toString(polygon));
        // A length that is not a whole number of vertices is refused by both.
        if (raw.length % 4 != 0) {
            assertFalse(accepts(raw));
            assertFalse(referenceAccepts(raw));
        }
    }
}
