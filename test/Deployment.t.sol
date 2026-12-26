// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Fixture} from "./helpers/Fixture.sol";
import {LaunchToken} from "../src/LaunchToken.sol";
import {PlaneArtNFT} from "../src/PlaneArtNFT.sol";
import {PlaneLevelCascade} from "../src/PlaneLevelCascade.sol";
import {PlaneThemeNFT} from "../src/PlaneThemeNFT.sol";
import {PlaneSpotlight} from "../src/PlaneSpotlight.sol";
import {PullPayments} from "../src/base/PullPayments.sol";

contract DeploymentTest is Fixture {
    function test_constructorsDoNotCallDependenciesOrMoveLaunchSupply() public {
        address futureLevel = makeAddr("undeployed level");
        address futureTheme = makeAddr("undeployed theme");
        address futureArt = makeAddr("undeployed art");
        assertEq(futureLevel.code.length, 0);
        PlaneArtNFT a = new PlaneArtNFT(treasury, futureLevel, futureTheme);
        PlaneSpotlight s = new PlaneSpotlight(treasury, futureArt, futureLevel, futureTheme);
        assertEq(a.launchOwner(), treasury);
        assertEq(address(a.levels()), futureLevel);
        assertEq(address(a.themes()), futureTheme);
        assertEq(s.launchOwner(), treasury);
        assertEq(s.art(), futureArt);
        assertEq(token.balanceOf(address(this)), 1e27);
        assertEq(token.totalSupply(), 1e27);
    }

    function test_badDeploymentArgumentsFail() public {
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        new PlaneLevelCascade(address(0));
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        new PlaneThemeNFT(address(0));
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        new PlaneArtNFT(address(0), address(levels), address(themes));
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        new PlaneArtNFT(treasury, address(0), address(themes));
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        new PlaneArtNFT(treasury, address(levels), address(levels));
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        new PlaneSpotlight(treasury, address(art), address(levels), address(0));
        vm.expectRevert(PullPayments.InvalidAddress.selector);
        new PlaneSpotlight(treasury, address(art), address(art), address(themes));
    }

    function test_beneficiaryIsExplicitAndHasNoAdminFunctions() public {
        PullPayments[4] memory applications =
            [PullPayments(art), PullPayments(levels), PullPayments(themes), PullPayments(spotlight)];
        bytes4[7] memory selectors = [
            bytes4(keccak256("owner()")),
            bytes4(keccak256("pause()")),
            bytes4(keccak256("transferOwnership(address)")),
            bytes4(keccak256("initialize(address)")),
            bytes4(keccak256("upgradeTo(address)")),
            bytes4(keccak256("setMintFee(uint256)")),
            bytes4(keccak256("setRoyalty(address,uint96)"))
        ];
        for (uint256 i; i < applications.length; ++i) {
            assertEq(applications[i].launchOwner(), treasury);
            assertTrue(applications[i].launchOwner() != address(this));
            for (uint256 j; j < selectors.length; ++j) {
                vm.prank(treasury);
                (bool ok,) =
                    address(applications[i]).call(abi.encodeWithSelector(selectors[j], treasury, 100));
                assertFalse(ok);
            }
        }
    }

    function test_runtimeSizesAndReachableOpcodes() public view {
        address[5] memory contracts =
            [address(token), address(art), address(levels), address(themes), address(spotlight)];
        for (uint256 i; i < contracts.length; ++i) {
            bytes memory code = contracts[i].code;
            assertGt(code.length, 0);
            assertLe(code.length, 24576);
            bool reachable = true;
            for (uint256 j; j < code.length; ++j) {
                uint8 op = uint8(code[j]);
                if (op == 0x5b) reachable = true;
                if (op >= 0x60 && op <= 0x7f) {
                    j += op - 0x5f;
                    continue;
                }
                if (reachable) assertTrue(op != 0xf4 && op != 0xf2 && op != 0xff, "forbidden opcode");
                if (op == 0 || op == 0x56 || op == 0xf3 || op == 0xfd || op == 0xfe || op == 0xff) {
                    reachable = false;
                }
            }
        }
    }
}
