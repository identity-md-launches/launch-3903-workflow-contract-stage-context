// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {LaunchToken} from "../src/LaunchToken.sol";

contract LaunchTokenTest is Test {
    LaunchToken private token;
    address private alice;
    address private bob;

    function setUp() public {
        token = new LaunchToken();
        alice = makeAddr("alice");
        bob = makeAddr("bob");
    }

    function test_launchSupplyAndMetadata() public view {
        assertEq(token.name(), "Tiled Planes");
        assertEq(token.symbol(), "PLANES");
        assertEq(token.decimals(), 18);
        assertEq(token.totalSupply(), 1e27);
        assertEq(token.balanceOf(address(this)), 1e27);
    }

    function testFuzz_transfersAreExact(uint256 amount) public {
        amount = bound(amount, 0, 1e27);
        assertTrue(token.transfer(alice, amount));
        assertEq(token.balanceOf(alice), amount);
        assertEq(token.balanceOf(address(this)), 1e27 - amount);
        assertEq(token.totalSupply(), 1e27);
    }

    function test_approvalAndTransferFrom() public {
        token.approve(alice, 100);
        vm.prank(alice);
        token.transferFrom(address(this), bob, 60);
        assertEq(token.allowance(address(this), alice), 40);
        assertEq(token.balanceOf(bob), 60);
        vm.prank(alice);
        vm.expectRevert();
        token.transferFrom(address(this), bob, 41);
    }

    function test_invalidTransfersAndNoPrivilegedMint() public {
        vm.expectRevert();
        token.transfer(address(0), 1);
        vm.prank(alice);
        vm.expectRevert();
        token.transfer(bob, 1);
        bytes4[7] memory selectors = [
            bytes4(keccak256("mint(address,uint256)")),
            bytes4(keccak256("pause()")),
            bytes4(keccak256("transferOwnership(address)")),
            bytes4(keccak256("initialize(address)")),
            bytes4(keccak256("upgradeTo(address)")),
            bytes4(keccak256("setMinter(address)")),
            bytes4(keccak256("burn(uint256)"))
        ];
        for (uint256 i; i < selectors.length; ++i) {
            (bool ok,) = address(token).call(abi.encodeWithSelector(selectors[i], alice, 100));
            assertFalse(ok);
        }
        assertEq(token.totalSupply(), 1e27);
    }
}
