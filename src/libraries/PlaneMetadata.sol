// SPDX-License-Identifier: MIT
pragma solidity 0.8.26;

import {Base64} from "@openzeppelin/contracts/utils/Base64.sol";
import {Strings} from "@openzeppelin/contracts/utils/Strings.sol";

library PlaneMetadata {
    function uri(string memory collection, uint256 id, string memory svg, string memory properties)
        internal
        pure
        returns (string memory)
    {
        return string.concat(
            "data:application/json;base64,",
            Base64.encode(
                bytes(
                    string.concat(
                        '{"name":"',
                        collection,
                        " #",
                        Strings.toString(id),
                        '","description":"Immutable Tiled Planes on-chain creation.","image":"data:image/svg+xml;base64,',
                        Base64.encode(bytes(svg)),
                        '","properties":',
                        properties,
                        "}"
                    )
                )
            )
        );
    }
}
