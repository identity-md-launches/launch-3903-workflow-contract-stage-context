// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721Receiver} from "@openzeppelin/contracts/token/ERC721/IERC721Receiver.sol";
import {PlaneArtNFT} from "../../src/PlaneArtNFT.sol";
import {PullPayments} from "../../src/base/PullPayments.sol";
import {PlaneArtData} from "../../src/libraries/PlaneArtData.sol";

contract AdversarialWallet is IERC721Receiver {
    PlaneArtNFT public immutable art;
    PullPayments public paymentTarget;
    uint8 public mode;
    bool public attackSucceeded;
    bool public rejectETH;
    bool public reenterWithdrawal;
    address public forwardTo;

    constructor(PlaneArtNFT art_) {
        art = art_;
    }

    function configureNFT(uint8 mode_, address forwardTo_) external {
        mode = mode_;
        forwardTo = forwardTo_;
        attackSucceeded = false;
    }

    function configureETH(PullPayments target, bool reject, bool reenter) external {
        paymentTarget = target;
        rejectETH = reject;
        reenterWithdrawal = reenter;
        attackSucceeded = false;
    }

    function mint(PlaneArtData.Art calldata a, address broker) external payable returns (uint256) {
        return art.mint{value: msg.value}(a, broker);
    }

    function list(uint256 id, uint256 price) external returns (uint256) {
        return art.list(id, price);
    }

    function cancel(uint256 id) external {
        art.cancel(id);
    }

    function cancelTo(uint256 id, address to) external {
        art.cancelTo(id, to);
    }

    function buy(uint256 id, uint256 listingId, address broker) external payable {
        art.buy{value: msg.value}(id, listingId, broker);
    }

    function withdraw() external {
        paymentTarget.withdraw();
    }

    function withdrawTo(address payable to) external {
        paymentTarget.withdrawTo(to);
    }

    function onERC721Received(address, address, uint256 id, bytes calldata) external returns (bytes4) {
        require(msg.sender == address(art), "unexpected collection");
        if (mode == 1) (attackSucceeded,) = address(art).call(abi.encodeCall(art.burn, (id)));
        if (mode == 2) (attackSucceeded,) = address(art).call(abi.encodeCall(art.list, (id, 1 ether)));
        if (mode == 3) {
            (attackSucceeded,) =
                address(art).call(abi.encodeCall(art.transferFrom, (address(this), address(art), id)));
        }
        if (mode == 4) {
            art.transferFrom(address(this), forwardTo, id);
            attackSucceeded = true;
        }
        if (mode == 5) revert("reject NFT");
        if (mode == 6) {
            (attackSucceeded,) =
                address(art).call{value: 1 ether}(abi.encodeCall(art.buy, (id, 1, address(0))));
        }
        return IERC721Receiver.onERC721Received.selector;
    }

    receive() external payable {
        if (rejectETH) revert("reject ETH");
        if (reenterWithdrawal) {
            (attackSucceeded,) = address(paymentTarget).call(abi.encodeCall(paymentTarget.withdraw, ()));
        }
    }
}
