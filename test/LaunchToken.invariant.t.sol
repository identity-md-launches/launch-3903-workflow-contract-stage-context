// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC20Errors} from "@openzeppelin/contracts/interfaces/draft-IERC6093.sol";
import {LaunchToken} from "../src/LaunchToken.sol";

contract LaunchTokenHandler is Test {
    LaunchToken private immutable token;
    address[3] private actors;
    mapping(address => uint256) public balance;
    mapping(address => mapping(address => uint256)) public approved;

    constructor(LaunchToken token_, address[3] memory actors_) {
        token = token_;
        actors = actors_;
        balance[actors[0]] = 1e27;
    }

    function send(uint256 source, uint256 destination, uint256 rawAmount) external {
        address from = actors[source % actors.length];
        address to = actors[destination % actors.length];
        uint256 amount = bound(rawAmount, 0, balance[from]);
        vm.prank(from);
        assertTrue(token.transfer(to, amount));
        balance[from] -= amount;
        balance[to] += amount;
    }

    function authorize(uint256 source, uint256 operator, uint256 rawAmount, bool unlimited) external {
        address owner = actors[source % actors.length];
        address spender = actors[operator % actors.length];
        uint256 amount = unlimited ? type(uint256).max : bound(rawAmount, 0, 1e27);
        vm.prank(owner);
        assertTrue(token.approve(spender, amount));
        approved[owner][spender] = amount;
    }

    function spend(uint256 source, uint256 operator, uint256 destination, uint256 rawAmount) external {
        address from = actors[source % actors.length];
        address spender = actors[operator % actors.length];
        address to = actors[destination % actors.length];
        uint256 limit = approved[from][spender];
        uint256 available = balance[from] < limit ? balance[from] : limit;
        uint256 amount = bound(rawAmount, 0, available);
        vm.prank(spender);
        assertTrue(token.transferFrom(from, to, amount));
        balance[from] -= amount;
        balance[to] += amount;
        if (limit != type(uint256).max) approved[from][spender] -= amount;
    }
}

/// forge-config: default.invariant.runs = 256
contract LaunchTokenInvariantTest is Test {
    LaunchToken private token;
    LaunchTokenHandler private handler;
    address[3] private actors;

    function setUp() public {
        token = new LaunchToken();
        actors = [address(this), makeAddr("holder"), makeAddr("spender")];
        handler = new LaunchTokenHandler(token, actors);
        handler.send(0, 1, 3e26);
        handler.send(0, 2, 1e26);
        handler.authorize(0, 1, 2e26, false);
        handler.authorize(1, 2, 0, true);
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](3);
        selectors[0] = handler.send.selector;
        selectors[1] = handler.authorize.selector;
        selectors[2] = handler.spend.selector;
        targetSelector(FuzzSelector(address(handler), selectors));
    }

    function invariant_fixedSupplyAndExactBalancesAndAllowances() public view {
        uint256 accounted;
        for (uint256 i; i < actors.length; ++i) {
            address holder = actors[i];
            uint256 actual = token.balanceOf(holder);
            assertEq(actual, handler.balance(holder));
            accounted += actual;
            for (uint256 j; j < actors.length; ++j) {
                assertEq(token.allowance(holder, actors[j]), handler.approved(holder, actors[j]));
            }
        }
        assertEq(accounted, 1e27);
        assertEq(token.totalSupply(), accounted);
        assertEq(token.balanceOf(address(0)), 0);
    }

    function test_failedDelegatedTransfersPreserveFiniteApprovalUntilRevoked() public {
        address holder = actors[1];
        address spender = actors[2];
        uint256 funds = token.balanceOf(holder);
        vm.prank(holder);
        token.approve(spender, funds + 1);
        vm.startPrank(spender);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientBalance.selector, holder, funds, funds + 1)
        );
        token.transferFrom(holder, spender, funds + 1);
        vm.expectRevert(abi.encodeWithSelector(IERC20Errors.ERC20InvalidReceiver.selector, address(0)));
        token.transferFrom(holder, address(0), 1);
        vm.stopPrank();
        assertEq(token.allowance(holder, spender), funds + 1);
        vm.prank(holder);
        token.approve(spender, 0);
        vm.prank(spender);
        vm.expectRevert(
            abi.encodeWithSelector(IERC20Errors.ERC20InsufficientAllowance.selector, spender, 0, 1)
        );
        token.transferFrom(holder, spender, 1);
        assertEq(token.balanceOf(holder), funds);
        assertEq(token.balanceOf(spender), 1e26);
    }

    function test_fullSupplyRoundTripAndDelegatedSelfTransfer() public {
        handler.send(0, 1, 6e26);
        handler.send(2, 1, 1e26);
        handler.spend(1, 2, 2, 1e27);
        assertEq(token.balanceOf(actors[2]), 1e27);
        assertEq(token.allowance(actors[1], actors[2]), type(uint256).max);
        handler.send(2, 0, 1e27);
        handler.spend(0, 1, 0, 1);
        handler.spend(0, 1, 2, 0);
        assertEq(token.allowance(actors[0], actors[1]), 2e26 - 1);
        assertEq(token.balanceOf(actors[0]), 1e27);
        invariant_fixedSupplyAndExactBalancesAndAllowances();
    }
}
