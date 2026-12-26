// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {PullPayments} from "./base/PullPayments.sol";
import {PlaneThemeData} from "./libraries/PlaneThemeData.sol";
import {PlaneMetadata} from "./libraries/PlaneMetadata.sol";

/// @notice Transferable, immutable themes. Art-mint royalties accrue to the current holder in PlaneArtNFT.
contract PlaneThemeNFT is ERC721, PullPayments {
    uint256 public constant MINT_FEE = 0.005 ether;
    uint256 public totalMinted;
    mapping(uint256 tokenId => PlaneThemeData.Theme) private _themes;

    event ThemeMinted(uint256 indexed tokenId, address indexed creator);

    constructor(address launchOwner_)
        ERC721("Tiled Planes Themes", "PLANES-THEME")
        PullPayments(launchOwner_)
    {}

    function mint(PlaneThemeData.Theme calldata theme)
        external
        payable
        nonReentrant
        returns (uint256 tokenId)
    {
        _requirePayment(MINT_FEE);
        PlaneThemeData.validate(theme);
        tokenId = ++totalMinted;
        _themes[tokenId] = theme;
        _credit(launchOwner, msg.value);
        emit ThemeMinted(tokenId, msg.sender);
        _safeMint(msg.sender, tokenId);
    }

    function getTheme(uint256 tokenId) external view returns (PlaneThemeData.Theme memory) {
        _requireOwned(tokenId);
        return _themes[tokenId];
    }

    function svg(uint256 tokenId) public view returns (string memory) {
        _requireOwned(tokenId);
        return PlaneThemeData.swatch(_themes[tokenId]);
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        return PlaneMetadata.uri(
            "Tiled Planes Theme", tokenId, svg(tokenId), PlaneThemeData.properties(_themes[tokenId])
        );
    }
}
