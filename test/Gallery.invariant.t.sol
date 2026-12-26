// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Test} from "forge-std/Test.sol";
import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {Fixture} from "./helpers/Fixture.sol";
import {PlaneArtNFT} from "../src/PlaneArtNFT.sol";
import {PlaneLevelCascade} from "../src/PlaneLevelCascade.sol";
import {PlaneThemeNFT} from "../src/PlaneThemeNFT.sol";
import {PlaneSpotlight} from "../src/PlaneSpotlight.sol";
import {PullPayments} from "../src/base/PullPayments.sol";
import {PlaneArtData} from "../src/libraries/PlaneArtData.sol";
import {PlaneThemeData} from "../src/libraries/PlaneThemeData.sol";

/// @dev Track entitlements from the actors and inputs of successful calls. A balanced ledger
/// alone cannot detect a royalty paid to a former holder or credited on the wrong application.
contract GalleryHandler is Test {
    uint256 private constant FEE = 0.005 ether;
    bytes private constant TRIANGLE = hex"00000000000a00000000000a";
    PlaneArtNFT private immutable art;
    PlaneLevelCascade private immutable levels;
    PlaneThemeNFT private immutable themes;
    PlaneSpotlight private immutable board;
    // The beneficiary is also a player. The first three applications follow Spotlight's Kind order.
    address[4] private actors;
    PullPayments[4] private applications;

    mapping(PullPayments => mapping(address => uint256)) private owed;
    mapping(PullPayments => uint256) private surplus;
    mapping(PlaneSpotlight.Kind => uint256) private issued;
    mapping(PlaneSpotlight.Kind => mapping(uint256 => address)) private holder;
    mapping(uint256 => uint8) private levelSet;
    mapping(uint256 => address) private referral;
    mapping(PlaneSpotlight.Kind => mapping(uint256 => uint256)) private boosted;
    mapping(PlaneSpotlight.Kind => mapping(uint256 => uint256)) private latest;
    bytes32[] private history;

    constructor(PlaneArtNFT art_, PlaneSpotlight board_, address[4] memory players) {
        art = art_;
        levels = art.levels();
        themes = art.themes();
        board = board_;
        actors = players;
        applications = [PullPayments(art), PullPayments(levels), PullPayments(themes), PullPayments(board)];
    }

    function _actor(uint256 seed) private view returns (address) {
        return actors[seed % actors.length];
    }

    function _id(PlaneSpotlight.Kind kind, uint256 seed) private view returns (uint256) {
        return 1 + seed % issued[kind];
    }

    function mintParent(bool level, uint256 player, uint8 rawSet) external {
        address creator = _actor(player);
        PlaneSpotlight.Kind kind = level ? PlaneSpotlight.Kind.Level : PlaneSpotlight.Kind.Theme;
        uint256 id;
        if (level) {
            uint8 setIndex = uint8(bound(rawSet, 1, 43));
            vm.prank(creator);
            id = levels.mint{value: FEE}(setIndex, TRIANGLE);
            levelSet[id] = setIndex;
        } else {
            vm.prank(creator);
            id = themes.mint{value: FEE}(PlaneThemeData.defaultTheme());
        }
        ++issued[kind];
        assertEq(id, issued[kind]);
        holder[kind][id] = creator;
        owed[applications[uint8(kind)]][actors[0]] += FEE;
    }

    function moveParent(bool level, uint256 seed, uint256 next) external {
        PlaneSpotlight.Kind kind = level ? PlaneSpotlight.Kind.Level : PlaneSpotlight.Kind.Theme;
        uint256 id = _id(kind, seed);
        address from = holder[kind][id];
        // A parent parked at the Art contract can never move again.
        if (from == address(art)) return;
        IERC721 collection = IERC721(address(applications[uint8(kind)]));
        address recipient = next % 8 == 0 ? address(art) : _actor(next);
        vm.prank(from);
        if (recipient == address(art)) collection.transferFrom(from, recipient, id);
        else collection.safeTransferFrom(from, recipient, id);
        holder[kind][id] = recipient;
    }

    /// @dev Art cannot withdraw, so the beneficiary earns the share of a parent parked there.
    function _royaltyPayee(PlaneSpotlight.Kind kind, uint256 id) private view returns (address) {
        address owner = holder[kind][id];
        return owner == address(art) ? actors[0] : owner;
    }

    function mintChild(uint256 player, uint256 levelSeed, uint256 themeSeed, uint256 brokerSeed) external {
        uint256 level = _id(PlaneSpotlight.Kind.Level, levelSeed);
        uint256 theme = _id(PlaneSpotlight.Kind.Theme, themeSeed);
        address creator = _actor(player);
        address broker = _actor(brokerSeed);
        bytes[] memory shapes = new bytes[](1);
        shapes[0] = TRIANGLE;
        PlaneArtData.Art memory a = PlaneArtData.Art(levelSet[level], theme, level, new bytes(8), shapes);
        vm.prank(creator);
        uint256 id = art.mint{value: FEE}(a, broker);
        ++issued[PlaneSpotlight.Kind.Art];
        assertEq(id, issued[PlaneSpotlight.Kind.Art]);
        holder[PlaneSpotlight.Kind.Art][id] = creator;
        referral[id] = broker;
        owed[art][_royaltyPayee(PlaneSpotlight.Kind.Level, level)] += 0.00125 ether;
        owed[art][_royaltyPayee(PlaneSpotlight.Kind.Theme, theme)] += 0.0005 ether;
        owed[art][broker] += 0.00075 ether;
        owed[art][actors[0]] += 0.0025 ether;
    }

    function resell(uint256 seed, uint256 player, uint256 brokerSeed, uint256 rawLots) external {
        uint256 id = _id(PlaneSpotlight.Kind.Art, seed);
        address seller = holder[PlaneSpotlight.Kind.Art][id];
        address buyer = _actor(player);
        address broker = _actor(brokerSeed);
        // In a 200 wei lot every share is integral, including the two different broker cuts.
        uint256 lots = bound(rawLots, 1, 1 ether / 200);
        vm.prank(seller);
        uint256 nonce = art.list(id, lots * 200);
        vm.prank(buyer);
        art.buy{value: lots * 200}(id, nonce, broker);
        holder[PlaneSpotlight.Kind.Art][id] = buyer;
        owed[art][seller] += lots * 180;
        owed[art][referral[id]] += lots * 11;
        owed[art][broker] += lots * 5;
        owed[art][actors[0]] += lots * 4;
    }

    function boost(uint8 collection, uint256 seed, uint256 player, uint256 rawAmount) external {
        PlaneSpotlight.Kind kind = PlaneSpotlight.Kind(collection % 3);
        uint256 id = _id(kind, seed);
        address supporter = _actor(player);
        uint256 amount = bound(rawAmount, 0.002 ether, 1 ether);
        uint256 timestamp = vm.getBlockTimestamp() + 1;
        vm.warp(timestamp);
        vm.prank(supporter);
        uint256 entry = board.boost{value: amount}(kind, id);
        history.push(keccak256(abi.encode(kind, id, supporter, amount, timestamp)));
        assertEq(entry, history.length);
        boosted[kind][id] += amount;
        latest[kind][id] = entry;
        owed[board][actors[0]] += amount;
    }

    function forceSurplus(uint256 app, uint96 rawAmount) external {
        PullPayments target = applications[app % applications.length];
        uint256 amount = bound(rawAmount, 1, 1 ether);
        vm.deal(address(target), address(target).balance + amount);
        surplus[target] += amount;
    }

    function claim(uint256 app, uint256 player, bool redirect, uint256 next) external {
        PullPayments target = applications[app % applications.length];
        address account = target == art ? _actor(player) : actors[0];
        _claim(target, account, redirect ? _actor(next) : account);
    }

    function _claim(PullPayments target, address account, address to) private {
        uint256 amount = owed[target][account];
        uint256 beforeBalance = to.balance;
        if (amount == 0) vm.expectRevert(PullPayments.NothingToWithdraw.selector);
        vm.prank(account);
        if (account == to) target.withdraw();
        else target.withdrawTo(payable(to));
        assertEq(to.balance, beforeBalance + amount);
        owed[target][account] = 0;
    }

    function checkCredits() external view {
        for (uint256 i; i < applications.length; ++i) {
            PullPayments target = applications[i];
            uint256 sum;
            for (uint256 j; j < actors.length; ++j) {
                address account = actors[j];
                assertEq(target.pendingWithdrawals(account), owed[target][account]);
                sum += owed[target][account];
            }
            assertEq(target.totalPending(), sum);
            assertEq(address(target).balance, sum + surplus[target]);
        }
    }

    function checkCollectionsAndBoard() external view {
        assertEq(art.totalMinted(), issued[PlaneSpotlight.Kind.Art]);
        assertEq(levels.totalMinted(), issued[PlaneSpotlight.Kind.Level]);
        assertEq(themes.totalMinted(), issued[PlaneSpotlight.Kind.Theme]);
        assertEq(board.totalBoosts(), history.length);
        for (uint8 i; i < 3; ++i) {
            PlaneSpotlight.Kind kind = PlaneSpotlight.Kind(i);
            IERC721 collection = IERC721(address(applications[i]));
            uint256[4] memory balances;
            for (uint256 id = 1; id <= issued[kind]; ++id) {
                address owner = holder[kind][id];
                assertEq(collection.ownerOf(id), owner);
                for (uint256 j; j < actors.length; ++j) {
                    if (actors[j] == owner) ++balances[j];
                }
                assertEq(board.totalBoosted(kind, id), boosted[kind][id]);
                assertEq(board.latestBoost(kind, id), latest[kind][id]);
            }
            for (uint256 j; j < actors.length; ++j) {
                assertEq(collection.balanceOf(actors[j]), balances[j]);
            }
        }
        for (uint256 i; i < history.length; ++i) {
            (PlaneSpotlight.Kind kind, uint256 id, address supporter, uint256 amount, uint256 time) =
                board.boosts(i + 1);
            assertEq(keccak256(abi.encode(kind, id, supporter, amount, time)), history[i]);
        }
    }

    function settle() external {
        for (uint256 i; i < applications.length; ++i) {
            PullPayments target = applications[i];
            for (uint256 j; j < actors.length; ++j) {
                address account = actors[j];
                if (owed[target][account] != 0) _claim(target, account, account);
            }
            assertEq(target.totalPending(), 0);
            assertEq(address(target).balance, surplus[target]);
        }
    }
}

/// forge-config: default.invariant.runs = 256
contract GalleryInvariantTest is Fixture {
    GalleryHandler private handler;

    function setUp() public override {
        super.setUp();
        vm.deal(treasury, 100 ether);
        handler = new GalleryHandler(art, spotlight, [treasury, alice, bob, carol]);
        handler.mintParent(true, 1, 43);
        handler.mintParent(false, 2, 1);
        handler.mintChild(3, 0, 0, 3);
        handler.boost(0, 0, 2, 0.002 ether);
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](7);
        selectors[0] = handler.mintParent.selector;
        selectors[1] = handler.moveParent.selector;
        selectors[2] = handler.mintChild.selector;
        selectors[3] = handler.resell.selector;
        selectors[4] = handler.boost.selector;
        selectors[5] = handler.claim.selector;
        selectors[6] = handler.forceSurplus.selector;
        targetSelector(FuzzSelector(address(handler), selectors));
    }

    function invariant_onlyEarnedCreditsAreWithdrawable() public view {
        handler.checkCredits();
    }

    function invariant_ownersAndBoostHistoryMatchEveryAction() public view {
        handler.checkCollectionsAndBoard();
    }

    function afterInvariant() public {
        handler.settle();
        handler.checkCredits();
        handler.checkCollectionsAndBoard();
    }
}
