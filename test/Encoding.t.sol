// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {PlaneEncoding} from "../src/libraries/PlaneEncoding.sol";

contract EncodingTest is Test {
    function testFuzz_fragmentJoinPreservesBytes(bytes memory a, bytes memory b, bytes memory c) public pure {
        string[] memory parts = new string[](3);
        parts[0] = string(a);
        parts[1] = string(b);
        parts[2] = string(c);
        assertEq(bytes(PlaneEncoding.join(parts)), bytes.concat(a, b, c));
    }

    function test_emptyJoinAndWordBoundaries() public pure {
        assertEq(PlaneEncoding.join(new string[](0)), "");
        string[] memory parts = new string[](4);
        parts[0] = "123456789012345678901234567890123";
        parts[1] = "";
        parts[2] = "45678901234567890123456789012345678";
        parts[3] = "9";
        assertEq(
            PlaneEncoding.join(parts), "123456789012345678901234567890123456789012345678901234567890123456789"
        );
    }
}
