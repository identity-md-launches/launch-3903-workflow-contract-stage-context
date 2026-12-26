// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {IERC165} from "@openzeppelin/contracts/utils/introspection/IERC165.sol";
import {IERC4906} from "@openzeppelin/contracts/interfaces/IERC4906.sol";
import {IERC2981} from "@openzeppelin/contracts/interfaces/IERC2981.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";
import {PullPayments} from "./base/PullPayments.sol";
import {PlaneLevelCascade} from "./PlaneLevelCascade.sol";
import {PlaneThemeNFT} from "./PlaneThemeNFT.sol";
import {PlaneEncoding} from "./libraries/PlaneEncoding.sol";
import {PlaneThemeData} from "./libraries/PlaneThemeData.sol";
import {PlaneArtData} from "./libraries/PlaneArtData.sol";
import {PlaneMetadata} from "./libraries/PlaneMetadata.sol";

/// @notice Immutable player art, live holder sets and fixed-price ETH escrow. No administrator exists.
contract PlaneArtNFT is ERC721, IERC4906, IERC2981, PullPayments {
    uint256 public constant MINT_FEE = 0.005 ether;
    uint256 public constant BPS = 10_000;
    uint256 public constant OWNER_ROYALTY_BPS = 200;
    uint256 public constant LEVEL_BPS = 2500;
    uint256 public constant THEME_BPS = 1000;
    uint256 public constant REFERRAL_BPS = 1500;
    uint256 public constant SELLER_BPS = 9000;
    uint256 public constant ORIGINAL_BROKER_BPS = 550;
    uint256 public constant BUYER_BROKER_BPS = 250;
    uint256 public constant MAX_POSES = PlaneEncoding.MAX_POSES;
    uint256 public constant MAX_PROTOTYPES = PlaneEncoding.MAX_PROTOTYPES;
    uint256 public constant MAX_TOTAL_PROTOTYPE_VERTICES = PlaneEncoding.MAX_TOTAL_PROTOTYPE_VERTICES;

    PlaneLevelCascade public immutable levels;
    PlaneThemeNFT public immutable themes;
    uint256 public totalMinted;
    uint256 public totalListings;

    struct Listing {
        address seller;
        uint256 price;
        uint256 listingId;
    }

    mapping(uint256 tokenId => PlaneArtData.Art) private _artworks;
    mapping(uint256 tokenId => address broker) public originalBroker;
    mapping(uint256 tokenId => Listing) public listings;
    mapping(address holder => uint64 mask) public holderSetMask;
    mapping(address holder => mapping(uint8 setIndex => uint256 count)) public holderSetCount;
    bool private _escrowMove;

    error LevelSetMismatch();
    error NotTokenOwner();
    error InvalidPrice();
    error NotListed();
    error StaleListing();
    error NotSeller();
    error EscrowTransferOnly();

    event ArtMinted(
        uint256 indexed tokenId,
        address indexed creator,
        uint8 indexed setIndex,
        uint256 themeId,
        uint256 levelId,
        address broker
    );
    event ArtListed(
        uint256 indexed tokenId, uint256 indexed listingId, address indexed seller, uint256 price
    );
    event ListingCancelled(uint256 indexed tokenId, uint256 indexed listingId, address indexed recipient);
    event ArtSold(
        uint256 indexed tokenId,
        uint256 indexed listingId,
        address indexed buyer,
        address seller,
        uint256 price,
        address buyerBroker
    );

    constructor(address launchOwner_, address levels_, address themes_)
        ERC721("Tiled Planes Art", "PLANES-ART")
        PullPayments(launchOwner_)
    {
        if (
            levels_ == address(0) || themes_ == address(0) || levels_ == themes_ || levels_ == address(this)
                || themes_ == address(this)
        ) revert InvalidAddress();
        levels = PlaneLevelCascade(levels_);
        themes = PlaneThemeNFT(themes_);
    }

    function mint(PlaneArtData.Art calldata artwork, address broker)
        external
        payable
        nonReentrant
        returns (uint256 tokenId)
    {
        _requirePayment(MINT_FEE);
        if (broker == address(this)) revert InvalidAddress();
        PlaneEncoding.validateArt(artwork.setIndex, artwork.poses, artwork.prototypes);
        // Snapshot holders before any ERC-721 receiver callback can transfer a royalty-bearing token.
        address levelHolder;
        address themeHolder;
        if (artwork.levelId != 0) {
            levelHolder = levels.ownerOf(artwork.levelId);
            if (levels.setIndexOf(artwork.levelId) != artwork.setIndex) revert LevelSetMismatch();
        }
        if (artwork.themeId != 0) themeHolder = themes.ownerOf(artwork.themeId);
        // This contract can never withdraw, so a Level or Theme parked here counts as an absent recipient.
        if (levelHolder == address(this)) levelHolder = address(0);
        if (themeHolder == address(this)) themeHolder = address(0);
        tokenId = ++totalMinted;
        _artworks[tokenId] = artwork;
        originalBroker[tokenId] = broker;
        _splitMint(levelHolder, themeHolder, broker);
        emit ArtMinted(tokenId, msg.sender, artwork.setIndex, artwork.themeId, artwork.levelId, broker);
        _safeMint(msg.sender, tokenId);
        emit MetadataUpdate(tokenId);
    }

    /// @notice Data remains readable after burning; tokenURI and ownership queries require a live token.
    function getArtwork(uint256 tokenId) external view returns (PlaneArtData.Art memory) {
        if (tokenId == 0 || tokenId > totalMinted) revert ERC721NonexistentToken(tokenId);
        return _artworks[tokenId];
    }

    function svg(uint256 tokenId) public view returns (string memory) {
        _requireOwned(tokenId);
        PlaneArtData.Art memory artwork = _artworks[tokenId];
        PlaneThemeData.Theme memory theme =
            artwork.themeId == 0 ? PlaneThemeData.defaultTheme() : themes.getTheme(artwork.themeId);
        return PlaneArtData.svg(artwork, theme);
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        return PlaneMetadata.uri(
            "Tiled Planes Art", tokenId, svg(tokenId), PlaneArtData.properties(_artworks[tokenId])
        );
    }

    /// @notice Approvals permit normal ERC-721 transfers and burning, but only the holder can list.
    function list(uint256 tokenId, uint256 price) external nonReentrant returns (uint256 listingId) {
        if (ownerOf(tokenId) != msg.sender) revert NotTokenOwner();
        if (price == 0) revert InvalidPrice();
        listingId = ++totalListings;
        listings[tokenId] = Listing(msg.sender, price, listingId);
        _escrowMove = true;
        _transfer(msg.sender, address(this), tokenId);
        emit ArtListed(tokenId, listingId, msg.sender, price);
    }

    function cancel(uint256 tokenId) external nonReentrant {
        _cancel(tokenId, msg.sender);
    }

    /// @notice Only the seller can choose a recovery recipient if their own wallet rejects ERC-721s.
    function cancelTo(uint256 tokenId, address recipient) external nonReentrant {
        if (recipient == address(0) || recipient == address(this)) revert InvalidAddress();
        _cancel(tokenId, recipient);
    }

    /// @param expectedListingId The observed listing's nonce; a cancellation/relisting invalidates an old buy.
    function buy(uint256 tokenId, uint256 expectedListingId, address buyerBroker)
        external
        payable
        nonReentrant
    {
        Listing memory listing = listings[tokenId];
        if (listing.seller == address(0)) revert NotListed();
        if (listing.listingId != expectedListingId) revert StaleListing();
        _requirePayment(listing.price);
        if (buyerBroker == address(this)) revert InvalidAddress();
        delete listings[tokenId];
        _splitSale(listing.seller, originalBroker[tokenId], buyerBroker, listing.price);
        emit ArtSold(tokenId, listing.listingId, msg.sender, listing.seller, listing.price, buyerBroker);
        _escrowMove = true;
        _safeTransfer(address(this), msg.sender, tokenId);
    }

    function burn(uint256 tokenId) external nonReentrant {
        _checkAuthorized(_requireOwned(tokenId), msg.sender, tokenId);
        _burn(tokenId);
    }

    function royaltyInfo(uint256, uint256 salePrice)
        external
        view
        returns (address receiver, uint256 royaltyAmount)
    {
        return (launchOwner, Math.mulDiv(salePrice, OWNER_ROYALTY_BPS, BPS));
    }

    function supportsInterface(bytes4 interfaceId) public view override(ERC721, IERC165) returns (bool) {
        return interfaceId == 0x49064906 || interfaceId == type(IERC2981).interfaceId
            || super.supportsInterface(interfaceId);
    }

    function _cancel(uint256 tokenId, address recipient) private {
        Listing memory listing = listings[tokenId];
        if (listing.seller == address(0)) revert NotListed();
        if (listing.seller != msg.sender) revert NotSeller();
        delete listings[tokenId];
        emit ListingCancelled(tokenId, listing.listingId, recipient);
        _escrowMove = true;
        _safeTransfer(address(this), recipient, tokenId);
    }

    function _splitMint(address levelHolder, address themeHolder, address broker) private {
        uint256 remaining = MINT_FEE;
        if (levelHolder != address(0)) {
            uint256 amount = MINT_FEE * LEVEL_BPS / BPS;
            remaining -= amount;
            _credit(levelHolder, amount);
        }
        if (themeHolder != address(0)) {
            uint256 amount = MINT_FEE * THEME_BPS / BPS;
            remaining -= amount;
            _credit(themeHolder, amount);
        }
        if (broker != address(0)) {
            uint256 amount = MINT_FEE * REFERRAL_BPS / BPS;
            remaining -= amount;
            _credit(broker, amount);
        }
        // Includes the mandatory 200 bps, the residual share, and every absent optional recipient's share.
        _credit(launchOwner, remaining);
    }

    function _splitSale(address seller, address original, address active, uint256 price) private {
        uint256 sellerAmount = Math.mulDiv(price, SELLER_BPS, BPS);
        uint256 remaining = price - sellerAmount;
        _credit(seller, sellerAmount);
        if (original != address(0)) {
            uint256 amount = Math.mulDiv(price, ORIGINAL_BROKER_BPS, BPS);
            remaining -= amount;
            _credit(original, amount);
        }
        if (active != address(0)) {
            uint256 amount = Math.mulDiv(price, BUYER_BROKER_BPS, BPS);
            remaining -= amount;
            _credit(active, amount);
        }
        // 200 bps plus rounding dust and absent broker shares. Every wei is assigned exactly once.
        _credit(launchOwner, remaining);
    }

    function _update(address to, uint256 tokenId, address auth) internal override returns (address from) {
        from = _ownerOf(tokenId);
        if (from == address(this) || to == address(this)) {
            if (!_escrowMove) revert EscrowTransferOnly();
            // Consume permission before the receiver callback; it cannot send a token back into escrow.
            _escrowMove = false;
        }
        from = super._update(to, tokenId, auth);
        if (from == to) return from;
        uint8 setIndex = _artworks[tokenId].setIndex;
        uint64 bit = uint64(1) << (setIndex - 1);
        if (from != address(0)) {
            uint256 remaining = --holderSetCount[from][setIndex];
            if (remaining == 0) holderSetMask[from] &= ~bit;
        }
        if (to != address(0)) {
            ++holderSetCount[to][setIndex];
            holderSetMask[to] |= bit;
        }
    }
}
