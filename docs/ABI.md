# Contract ABI and client integration

Canonical machine-readable exports are in `abi/LaunchToken.json`, `abi/PlaneLevelCascade.json`, `abi/PlaneThemeNFT.json`, `abi/PlaneArtNFT.json`, and `abi/PlaneSpotlight.json`. They are generated from the pinned compiler build by `scripts/export_abi.py`. All amounts below are in wei unless stated otherwise. Addresses and IDs come from the deployment handoff and mint events; no placeholder deployment addresses are distributed.

## Common ETH ledger

All four applications expose:

| Method | Meaning |
| --- | --- |
| `launchOwner() -> address` | Immutable beneficiary, no admin role |
| `pendingWithdrawals(address) -> uint256` | That address's accrued credit in this contract |
| `totalPending() -> uint256` | Sum of all unwithdrawn credits |
| `withdraw()` | Pull the caller's whole credit to itself |
| `withdrawTo(address payable)` | Pull the caller's whole credit to a nonzero recipient other than this contract |

`PaymentAccrued(account, amount)` records allocations. `Withdrawn(account, recipient, amount)` records withdrawals. Never infer a user's entitlement from the contract's raw ETH balance: forced ETH can exceed `totalPending`.

Each NFT implements ordinary ERC-721 ownership, balances, approvals, transfers, safe transfers, `name`, `symbol`, `supportsInterface` and `tokenURI`. They do not implement ERC-721 Enumerable. Index `Transfer` events for holdings. Minted IDs are monotonic; `totalMinted` is historical and does not decrease on Art burn.

## Packed polygons and poses (`planes-v1`)

Every integer occupies two bytes, **big endian**. Signed integers use int16 two's complement. The first point is not repeated at the end of a polygon: closure is implicit. One coordinate unit is one SVG unit. No floating-point scaling, rounding or angle normalization occurs in the contract or provided codecs.

| Payload | Field offsets within each record | Bounds |
| --- | --- | --- |
| Polygon `bytes` | `x:int16` at 0; `y:int16` at 2; **4 bytes/vertex** | 3–128 vertices, simple nonzero-area ring |
| Pose `bytes` | `proto:uint16` at 0; `x:int16` at 2; `y:int16` at 4; `angleDeg:uint16` at 6; **8 bytes/pose** | 1–128 poses; angle 0–359 |

`proto & 0x7fff` indexes the token's prototype array from zero; `proto & 0x8000` reflects the prototype's local X coordinate (reflection about its Y axis). The prototype is reflected first, then rotated, then translated. Painter order is payload order. Only 0–15 are valid prototype indices, and each referenced index must exist. Repeated poses are permitted. Rendering uses a conservative bounding box that includes all rotated geometry rather than clipping poses outside a fixed canvas.

Example square: `0xfff6fff6000afff6000a000afff6000a` encodes `(-10,-10), (10,-10), (10,10), (-10,10)`. Example pose: `0x0000ffec001e002d` selects prototype 0 at `(-20,30)` rotated 45 degrees. `0x800080007fff0167` selects reflected prototype 0 at `(-32768,32767)` rotated 359 degrees.

Validation rejects malformed lengths, empty arrays, missing prototypes, coordinates outside the ABI type's range, duplicate polygon vertices, adjacent backtracking, intersecting nonadjacent edges, and zero area. Collinear intermediate vertices are permitted if they do not overlap an edge. Geometry is validated as a polygon, not certified as a canonical tile or valid solution.

## PlaneLevelCascade

- `mint(uint8 setIndex, bytes vertices) payable -> uint256 tokenId`: exactly `5000000000000000` wei; set 1–43; safe-mints to the caller. Emits `LevelMinted(tokenId, creator, setIndex)`.
- `getLevel(uint256) -> (uint8 setIndex, bytes vertices)`: lossless payload for a live token.
- `setIndexOf(uint256) -> uint8`: used by Art to enforce level/set compatibility.
- `svg(uint256) -> string` and `tokenURI(uint256) -> string`: entirely on-chain metadata.

There is no burn or update endpoint. Owning a Level causes future Art primary mint credits to accrue **in PlaneArtNFT** when that level ID is referenced.

## PlaneThemeNFT

`mint(Theme theme) payable -> uint256 tokenId` costs exactly `5000000000000000` wei and safe-mints to the caller. The ABI tuple fields are in this exact order:

| Field | ABI type | Meaning |
| --- | --- | --- |
| `palette` | `bytes` | Flattened RGB24 stops: `#73ED1D` becomes `73ed1d`, with no separators |
| `paletteSizes` | `bytes` | One byte per palette, 1–7 palettes; each size 1–8. Sum must equal `palette.length / 3` |
| `colorMap` | `bytes` | 1–64 zero-based indices into the flattened stop array |
| `blendMode` | `uint8` | 0 Drift, 1 Solid, 2 Overprint, 3 Merged, 4 Radial, 5 Relief |
| `pattern` | `uint8` | 0 None, 1 Inset, 2 Hatch, 3 Cross, 4 Dots |
| `driftAngle` | `int16` | -359–359 degrees |
| `strokeWidth` | `uint16` | Hundredths of an SVG unit; 0–2000 |
| `epoch` | `uint64` | Immutable phase, not a timestamp or duration |

`getTheme(uint256)` returns that tuple exactly. `ThemeMinted(tokenId, creator)` identifies new themes. `svg` displays a swatch grid; `tokenURI` includes all fields as properties. There is no burn, clock-driven mutation, or theme editor endpoint. To save another epoch or palette, mint another theme.

For tile `i`, the colour map is selected at `(i + epoch % colorMap.length) % colorMap.length`. Solid uses the mapped stop. Overprint uses that stop at opacity 0.8 with multiply blending. Drift uses the gradient of the palette containing the mapped stop. Merged uses a gradient over all flattened stops. Radial uses the selected palette's radial gradient. Relief uses the palette's linear gradient and an SVG drop shadow. Linear gradients rotate by `driftAngle + epoch % 360`. Stops are evenly spaced within their gradient. Inset adds an 82%-scale outline about the prototype's origin; Hatch/Cross/Dots add an 8-unit overlay, rotated by `driftAngle`. Stroke width applies to the outline. These are deterministic metadata snapshots of the theme parameters.

## PlaneArtNFT

`mint(Art artwork, address broker) payable -> uint256 tokenId` costs exactly `5000000000000000` wei. `Art` fields, in order:

| Field | ABI type | Meaning |
| --- | --- | --- |
| `setIndex` | `uint8` | 1–43 |
| `themeId` | `uint256` | 0 for default theme, otherwise existing Theme ID |
| `levelId` | `uint256` | 0 for no Level, otherwise existing Level ID with matching set |
| `poses` | `bytes` | Packed poses as above |
| `prototypes` | `bytes[]` | 1–16 polygon outlines; at most 128 vertices combined |

Safe-mints to the caller. `broker` is permanently recorded, including an explicit zero for no broker. It cannot be the Art contract itself. `ArtMinted(tokenId, creator, setIndex, themeId, levelId, broker)` and ERC-721 `Transfer` identify the mint. ERC-4906 `MetadataUpdate` is emitted for initial metadata; no later metadata-edit path exists.

| Method | Meaning |
| --- | --- |
| `getArtwork(uint256) -> Art` | Full archived payload, including after burn; unknown IDs revert |
| `originalBroker(uint256) -> address` | Original referral, never replaced during resale or transfer |
| `svg(uint256)`, `tokenURI(uint256)` | Deterministic metadata for a live token |
| `holderSetMask(address) -> uint64` | Bit `setIndex - 1` for each currently held set |
| `holderSetCount(address,uint8) -> uint256` | Current per-set count |
| `burn(uint256)` | Owner or ERC-721 approved operator burns a token; escrowed tokens cannot be burned |
| `royaltyInfo(uint256,uint256 salePrice) -> (address,uint256)` | Launch beneficiary and floor(`salePrice * 200 / 10000`), overflow-safe even at maximum uint256 |
| `list(uint256 tokenId,uint256 price) -> uint256 listingId` | Current owner only; moves token into escrow; price must be positive |
| `listings(uint256) -> (address seller,uint256 price,uint256 listingId)` | Active listing; all-zero fields mean none |
| `buy(uint256 tokenId,uint256 expectedListingId,address buyerBroker)` | Pay exact price; safe-deliver to caller; split to withdrawal credits |
| `cancel(uint256)` | Recorded seller only; safe-return token to seller |
| `cancelTo(uint256,address recipient)` | Recorded seller only; safe-return to another accepting address |

`ArtListed`, `ArtSold` and `ListingCancelled` carry the token ID and globally unique listing ID. A client must re-read the listing before submitting a purchase. `buyerBroker` is chosen by the buyer and may be zero; it cannot be the Art contract. Buying your own listing is allowed and pays the same shares. Direct transfer, gift or a sale on another marketplace does not execute this escrow's split.

Interface IDs: ERC-165 `0x01ffc9a7`, ERC-721 `0x80ac58cd`, ERC-721 Metadata `0x5b5e139f`, ERC-4906 **`0x49064906`**, ERC-2981 `0x2a55205a`.

## PlaneSpotlight

`Kind` is ABI `uint8`: **0 Art**, **1 Level**, **2 Theme**. Other values are rejected by Solidity's enum decoder. `collection(Kind)` returns the corresponding fixed collection.

`boost(Kind kind,uint256 tokenId) payable -> uint256 boostId` accepts at least `2000000000000000` wei and requires an existing token. The caller need not own it. Emits `Spotlighted(boostId, kind, tokenId, supporter, amount)`.

`boosts(boostId)` returns `(Kind kind, uint256 tokenId, address supporter, uint256 amount, uint256 timestamp)`. `totalBoosts()` is the last assigned boost ID; IDs outside 1–`totalBoosts` have zero/default mapping entries. Read desired pages by ID or index events. `totalBoosted(kind, tokenId)` is cumulative ETH, and `latestBoost(kind, tokenId)` is the latest associated entry. Multiple boosts are allowed. A historical record does not imply the NFT still exists or retains the same owner.

## Errors and transactions

The ABI exports include all custom errors. Common failures include `IncorrectPayment`, `InvalidAddress`, `NothingToWithdraw`, `WithdrawalFailed`, polygon/pose/theme validation errors, `LevelSetMismatch`, `NotTokenOwner`, `NotListed`, `StaleListing`, `NotSeller`, `EscrowTransferOnly`, `BoostTooSmall`, ERC-721 ownership/receiver errors, and OpenZeppelin's `ReentrancyGuardReentrantCall`. Reverts leave accounting and custody unchanged. Do not retry a reverted buy against a different listing without showing the user the new listing.

Mint/buy recipients must implement `onERC721Received` when they have contract code. Standard receiver callbacks may transfer newly received tokens onward; holder masks reflect the final live owner. Mint, burn, list, buy, cancel and withdrawals cannot be reentered. Rendering and ownership queries do not require ETH or a connected wallet.
