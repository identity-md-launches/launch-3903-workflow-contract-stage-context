// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";
import {PullPayments} from "./base/PullPayments.sol";
import {PlaneEncoding} from "./libraries/PlaneEncoding.sol";
import {PlaneMetadata} from "./libraries/PlaneMetadata.sol";

/// @notice Immutable simple-polygon puzzle levels. Art royalties follow the level's current owner.
contract PlaneLevelCascade is ERC721, PullPayments {
    struct Level {
        uint8 setIndex;
        bytes vertices;
    }

    uint256 public constant MINT_FEE = 0.005 ether;
    uint256 public totalMinted;
    mapping(uint256 tokenId => Level) private _levels;

    event LevelMinted(uint256 indexed tokenId, address indexed creator, uint8 indexed setIndex);

    constructor(address launchOwner_)
        ERC721("Tiled Planes Levels", "PLANES-LEVEL")
        PullPayments(launchOwner_)
    {}

    function mint(uint8 setIndex, bytes calldata vertices)
        external
        payable
        nonReentrant
        returns (uint256 tokenId)
    {
        _requirePayment(MINT_FEE);
        PlaneEncoding.validateSet(setIndex);
        PlaneEncoding.validatePolygon(vertices);
        tokenId = ++totalMinted;
        _levels[tokenId] = Level(setIndex, vertices);
        _credit(launchOwner, msg.value);
        emit LevelMinted(tokenId, msg.sender, setIndex);
        _safeMint(msg.sender, tokenId);
    }

    function getLevel(uint256 tokenId) external view returns (Level memory) {
        _requireOwned(tokenId);
        return _levels[tokenId];
    }

    function setIndexOf(uint256 tokenId) external view returns (uint8) {
        _requireOwned(tokenId);
        return _levels[tokenId].setIndex;
    }

    function svg(uint256 tokenId) public view returns (string memory) {
        _requireOwned(tokenId);
        bytes memory vertices = _levels[tokenId].vertices;
        return string.concat(
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="',
            PlaneEncoding.viewBox(vertices),
            '"><polygon points="',
            PlaneEncoding.points(vertices),
            '" fill="#d4b68a" stroke="#25251f" stroke-width="1" stroke-linejoin="round"/></svg>'
        );
    }

    function tokenURI(uint256 tokenId) public view override returns (string memory) {
        string memory image = svg(tokenId);
        Level storage level = _levels[tokenId];
        return PlaneMetadata.uri(
            "Tiled Planes Level",
            tokenId,
            image,
            string.concat(
                '{"setIndex":',
                Strings.toString(level.setIndex),
                ',"vertices":"',
                PlaneEncoding.hexData(level.vertices),
                '"}'
            )
        );
    }
}
