// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {IERC721} from "@openzeppelin/contracts/token/ERC721/IERC721.sol";
import {PullPayments} from "./base/PullPayments.sol";

/// @notice Permissionless, append-only gallery board. Any user can boost any existing project NFT.
contract PlaneSpotlight is PullPayments {
    enum Kind {
        Art,
        Level,
        Theme
    }

    struct Boost {
        Kind kind;
        uint256 tokenId;
        address supporter;
        uint256 amount;
        uint256 timestamp;
    }

    uint256 public constant MIN_BOOST = 0.002 ether;
    address public immutable art;
    address public immutable levels;
    address public immutable themes;
    uint256 public totalBoosts;
    mapping(uint256 boostId => Boost) public boosts;
    mapping(Kind kind => mapping(uint256 tokenId => uint256 amount)) public totalBoosted;
    mapping(Kind kind => mapping(uint256 tokenId => uint256 boostId)) public latestBoost;

    error BoostTooSmall();

    event Spotlighted(
        uint256 indexed boostId, Kind indexed kind, uint256 indexed tokenId, address supporter, uint256 amount
    );

    constructor(address launchOwner_, address art_, address levels_, address themes_)
        PullPayments(launchOwner_)
    {
        if (
            art_ == address(0) || levels_ == address(0) || themes_ == address(0) || art_ == levels_
                || art_ == themes_ || levels_ == themes_ || art_ == address(this) || levels_ == address(this)
                || themes_ == address(this)
        ) revert InvalidAddress();
        art = art_;
        levels = levels_;
        themes = themes_;
    }

    function collection(Kind kind) public view returns (address) {
        if (kind == Kind.Art) return art;
        if (kind == Kind.Level) return levels;
        return themes;
    }

    function boost(Kind kind, uint256 tokenId) external payable nonReentrant returns (uint256 boostId) {
        if (msg.value < MIN_BOOST) revert BoostTooSmall();
        // The fixed ERC-721 collection must be live and the token must exist. Constructors make no calls.
        if (IERC721(collection(kind)).ownerOf(tokenId) == address(0)) revert InvalidAddress();
        boostId = ++totalBoosts;
        boosts[boostId] = Boost(kind, tokenId, msg.sender, msg.value, block.timestamp);
        totalBoosted[kind][tokenId] += msg.value;
        latestBoost[kind][tokenId] = boostId;
        _credit(launchOwner, msg.value);
        emit Spotlighted(boostId, kind, tokenId, msg.sender, msg.value);
    }
}
