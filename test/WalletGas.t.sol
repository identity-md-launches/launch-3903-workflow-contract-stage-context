// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {Fixture} from "./helpers/Fixture.sol";
import {WalletGas} from "./helpers/WalletGas.sol";
import {PullPayments} from "../src/base/PullPayments.sol";
import {PlaneSpotlight} from "../src/PlaneSpotlight.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";

/// @dev Make callback work visible in the event comparison, including the data overload.
contract RecordingWallet is IERC721Receiver {
    uint256 public receipts;

    event NFTReceived(address collection, address operator, address from, uint256 id, bytes data);
    event ETHReceived(address payer, uint256 amount);

    function onERC721Received(address operator, address from, uint256 id, bytes calldata data)
        external
        returns (bytes4)
    {
        ++receipts;
        emit NFTReceived(msg.sender, operator, from, id, data);
        return IERC721Receiver.onERC721Received.selector;
    }

    receive() external payable {
        ++receipts;
        emit ETHReceived(msg.sender, msg.value);
    }
}

contract WalletGasTest is Fixture, WalletGas {
    address payable private wallet;

    function setUp() public override {
        super.setUp();
        wallet = payable(address(new RecordingWallet()));
        vm.deal(wallet, 10 ether);
    }

    function test_walletGasSafeMintsWithRoyalties() public {
        assertSameAtWalletGas(wallet, address(levels), FEE, abi.encodeCall(levels.mint, (43, square())));
        assertSameAtWalletGas(
            wallet, address(themes), FEE, abi.encodeCall(themes.mint, (PlaneThemeData.defaultTheme()))
        );
        PlaneArtData.Art memory a = defaultArt(43);
        a.levelId = mintLevel(43);
        a.themeId = mintTheme();
        assertSameAtWalletGas(wallet, address(art), FEE, abi.encodeCall(art.mint, (a, original)));
    }

    function test_walletGasSafeTransferOverloadsOnEveryCollection() public {
        _checkTransfers(address(art), alice, mintArt(alice, 1, original));
        _checkTransfers(address(levels), levelHolder, mintLevel(1));
        _checkTransfers(address(themes), themeHolder, mintTheme());
    }

    function _checkTransfers(address collection, address holder, uint256 id) private {
        assertSameAtWalletGas(
            holder,
            collection,
            abi.encodeWithSignature("safeTransferFrom(address,address,uint256)", holder, wallet, id)
        );
        assertSameAtWalletGas(
            holder,
            collection,
            abi.encodeWithSignature(
                "safeTransferFrom(address,address,uint256,bytes)", holder, wallet, id, hex"0102ff"
            )
        );
    }

    function test_walletGasEscrowExits() public {
        uint256 id = mintArt(wallet, 43, original);
        uint256 nonce = listing(id, wallet, 1 ether);
        address buyer = address(new RecordingWallet());
        vm.deal(buyer, 1 ether);
        assertSameAtWalletGas(wallet, address(art), abi.encodeCall(art.cancel, (id)));
        assertSameAtWalletGas(wallet, address(art), abi.encodeCall(art.cancelTo, (id, buyer)));
        assertSameAtWalletGas(buyer, address(art), 1 ether, abi.encodeCall(art.buy, (id, nonce, active)));
    }

    function test_walletGasPullPaymentsOnEveryApplication() public {
        mintLevel(1);
        mintTheme();
        uint256 id = mintArt(alice, 1, wallet);
        assertSameAtWalletGas(
            bob,
            address(spotlight),
            0.002 ether,
            abi.encodeCall(spotlight.boost, (PlaneSpotlight.Kind.Art, id))
        );
        vm.prank(bob);
        spotlight.boost{value: 0.002 ether}(PlaneSpotlight.Kind.Art, id);

        _checkPayments(art, wallet);
        _checkPayments(levels, treasury);
        _checkPayments(themes, treasury);
        _checkPayments(spotlight, treasury);
    }

    function _checkPayments(PullPayments target, address account) private {
        assertSameAtWalletGas(account, address(target), abi.encodeCall(target.withdraw, ()));
        assertSameAtWalletGas(treasury, address(target), abi.encodeCall(target.withdrawTo, (wallet)));
    }
}
