// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {StdInvariant} from "forge-std/StdInvariant.sol";
import {Fixture} from "./helpers/Fixture.sol";
import {PlaneArtNFT} from "../src/PlaneArtNFT.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";

contract AccountingHandler is Test {
    PlaneArtNFT public immutable art;
    address[5] public actors;
    mapping(uint256 id => bool value) public burned;
    mapping(uint256 id => address value) public recordedBroker;
    uint256 public payments;
    uint256 public withdrawals;
    uint256 public successfulMints;
    uint256 public successfulSales;
    uint256 public successfulTransfers;

    constructor(
        PlaneArtNFT art_,
        address treasury,
        address alice,
        address bob,
        address carol,
        address broker
    ) {
        art = art_;
        actors = [treasury, alice, bob, carol, broker];
    }

    function mint(uint256 seed, uint8 rawSet, bool hasBroker) external {
        address actor = actors[seed % actors.length];
        vm.deal(actor, 100 ether);
        bytes[] memory prototypes = new bytes[](1);
        prototypes[0] = abi.encodePacked(int16(0), int16(0), int16(10), int16(0), int16(0), int16(10));
        PlaneArtData.Art memory a = PlaneArtData.Art(
            uint8(bound(rawSet, 1, 43)),
            0,
            0,
            abi.encodePacked(uint16(0), int16(0), int16(0), uint16(0)),
            prototypes
        );
        address broker = hasBroker ? actors[4] : address(0);
        vm.prank(actor);
        uint256 id = art.mint{value: 0.005 ether}(a, broker);
        recordedBroker[id] = broker;
        payments += 0.005 ether;
        ++successfulMints;
    }

    function move(uint256 seed, uint256 recipient) external {
        uint256 id = _token(seed);
        if (id == 0 || burned[id]) return;
        address holder = art.ownerOf(id);
        if (holder == address(art)) return;
        vm.prank(holder);
        art.transferFrom(holder, actors[recipient % actors.length], id);
        ++successfulTransfers;
    }

    function list(uint256 seed, uint96 rawPrice) external {
        uint256 id = _token(seed);
        if (id == 0 || burned[id]) return;
        address holder = art.ownerOf(id);
        if (holder == address(art)) return;
        vm.prank(holder);
        art.list(id, bound(rawPrice, 1, 1 ether));
    }

    function buy(uint256 seed, uint256 buyer, bool hasBroker) external {
        uint256 id = _token(seed);
        if (id == 0 || burned[id]) return;
        (address seller, uint256 price, uint256 nonce) = art.listings(id);
        if (seller == address(0)) return;
        address actor = actors[buyer % actors.length];
        vm.deal(actor, 100 ether);
        vm.prank(actor);
        art.buy{value: price}(id, nonce, hasBroker ? actors[3] : address(0));
        payments += price;
        ++successfulSales;
    }

    function cancel(uint256 seed) external {
        uint256 id = _token(seed);
        if (id == 0 || burned[id]) return;
        (address seller,,) = art.listings(id);
        if (seller == address(0)) return;
        vm.prank(seller);
        art.cancel(id);
    }

    function burn(uint256 seed) external {
        uint256 id = _token(seed);
        if (id == 0 || burned[id]) return;
        address holder = art.ownerOf(id);
        if (holder == address(art)) return;
        vm.prank(holder);
        art.burn(id);
        burned[id] = true;
    }

    function withdraw(uint256 seed) external {
        address actor = actors[seed % actors.length];
        uint256 amount = art.pendingWithdrawals(actor);
        if (amount == 0) return;
        vm.prank(actor);
        art.withdraw();
        withdrawals += amount;
    }

    function _token(uint256 seed) private view returns (uint256) {
        uint256 count = art.totalMinted();
        return count == 0 ? 0 : (seed % count) + 1;
    }
}

contract AccountingInvariantTest is Fixture {
    AccountingHandler private handler;

    function setUp() public override {
        super.setUp();
        handler = new AccountingHandler(art, treasury, alice, bob, carol, original);
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = handler.mint.selector;
        selectors[1] = handler.move.selector;
        selectors[2] = handler.list.selector;
        selectors[3] = handler.buy.selector;
        selectors[4] = handler.cancel.selector;
        selectors[5] = handler.burn.selector;
        selectors[6] = handler.withdraw.selector;
        targetSelector(FuzzSelector(address(handler), selectors));
        // Seed a meaningful live-token and escrow population before randomized transitions.
        handler.mint(1, 1, true);
        handler.mint(2, 43, false);
        handler.list(0, 1 ether);
    }

    function invariant_everyWeiIsBackedAndAccountedFor() public view {
        uint256 credits;
        for (uint256 i; i < 5; ++i) {
            credits += art.pendingWithdrawals(handler.actors(i));
        }
        assertEq(credits, art.totalPending());
        assertEq(credits, address(art).balance);
        assertEq(handler.payments(), credits + handler.withdrawals());
        assertEq(art.pendingWithdrawals(address(0)), 0);
        assertEq(art.pendingWithdrawals(address(art)), 0);
    }

    function invariant_masksCountsEscrowAndBrokerMatchLiveOwnership() public view {
        address[6] memory holders;
        for (uint256 i; i < 5; ++i) {
            holders[i] = handler.actors(i);
        }
        holders[5] = address(art);
        uint256[44][6] memory counts;
        uint64[6] memory masks;
        uint256[6] memory balances;
        for (uint256 id = 1; id <= art.totalMinted(); ++id) {
            assertEq(art.originalBroker(id), handler.recordedBroker(id));
            (address seller,,) = art.listings(id);
            if (handler.burned(id)) {
                assertEq(seller, address(0));
                continue;
            }
            address holder = art.ownerOf(id);
            assertEq(holder == address(art), seller != address(0));
            uint8 setIndex = art.getArtwork(id).setIndex;
            for (uint256 j; j < 6; ++j) {
                if (holder != holders[j]) continue;
                ++counts[j][setIndex];
                ++balances[j];
                masks[j] |= uint64(1) << (setIndex - 1);
            }
        }
        for (uint256 i; i < 6; ++i) {
            assertEq(art.holderSetMask(holders[i]), masks[i]);
            assertEq(art.balanceOf(holders[i]), balances[i]);
            for (uint8 set = 1; set <= 43; ++set) {
                assertEq(art.holderSetCount(holders[i], set), counts[i][set]);
            }
        }
    }
}
