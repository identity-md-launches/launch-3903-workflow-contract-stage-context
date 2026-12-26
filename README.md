# Tiled Planes contracts

Implemented contract-stage source for the Ethereum Tiled Planes launch. The project includes `LaunchToken`, `PlaneArtNFT`, `PlaneLevelCascade`, `PlaneThemeNFT`, and `PlaneSpotlight`, their Foundry tests, offline dependencies, and ABI exports. The application contracts are immutable: no administrators, configuration setters, upgrades, pauses, or privileged rescue functions.

## Build and check

Requirements: Foundry with Solidity **0.8.26** installed; Python 3 for ABI/metadata checks; Node.js for the optional browser-codec tests. All Solidity dependencies are vendored as ordinary files under `lib/`; building requires no package installation or network. `foundry.toml` pins the compiler, enables optimization and IR compilation, and sets `bytecode_hash = "none"`. It grants no filesystem cheatcode permissions and does not enable FFI.

```sh
forge build
FOUNDRY_FUZZ_SEED=0xe58e6b5e206c18c23633836bf5ccc902e016d5fcc2c62826f470313cba86a65d forge test
forge fmt --check
python3 scripts/export_abi.py --check
python3 scripts/check_metadata.py
node --test test/codec.test.mjs
```

Use `python3 scripts/export_abi.py` to regenerate the five `docs/abi/<Contract>.json` exports after a source change. Dependency versions, origin URLs and archive checksums are recorded in [docs/dependencies.json](docs/dependencies.json); their licenses are included. No deployment script reads environment variables or needs a wallet key.

The completed checks and bytecode sizes are recorded in [docs/VALIDATION.md](docs/VALIDATION.md).

## What is implemented

| Contract | Behavior |
| --- | --- |
| `LaunchToken` | Ordinary ERC-20, name **Tiled Planes**, symbol **PLANES**, 18 decimals; exactly `10^27` minor units minted once to its constructor caller. No owner, subsequent mint, tax, pause, blocklist or upgrade. |
| `PlaneLevelCascade` | ERC-721 puzzle silhouettes: immutable set index and compact simple polygon, on-chain SVG/JSON. Level ownership determines the beneficiary of future child Art mint royalties. |
| `PlaneThemeNFT` | ERC-721 reusable themes: 1–7 palettes, RGB hex stops, six blend modes, colour map, five pattern choices, drift angle, stroke width and frozen epoch. Theme ownership determines future Art mint royalties. |
| `PlaneArtNFT` | ERC-721 / ERC-4906 / ERC-2981 artwork with immutable pose/prototype payloads, theme and level references, deterministic SVG/JSON, immutable original broker, fixed-price ETH escrow, burn and live holder-set masks. |
| `PlaneSpotlight` | Permissionless append-only gallery boosts for an existing Art, Level or Theme token. Full ETH payment accrues to the launch beneficiary. |

NFT IDs, listing IDs and boost IDs start at **1** and never repeat. The ERC-20 is independent of application fees: minting, resales and boosts use native ETH. No application receives launch tokens or calls a pool.

## Deployment parameters and order

These are instructions for the separate manifest/service stage, **not a generated launch manifest**. Deploy the token, then these four applications in dependency order. Constructors are nonpayable, use only fixed-width address arguments, and neither call nor require code at dependency addresses.

| Contract | Constructor arguments, in order |
| --- | --- |
| `LaunchToken` | None |
| `PlaneLevelCascade` | `launchOwner_ = $owner` |
| `PlaneThemeNFT` | `launchOwner_ = $owner` |
| `PlaneArtNFT` | `launchOwner_ = $owner`, `levels_ = $contract:PlaneLevelCascade`, `themes_ = $contract:PlaneThemeNFT` |
| `PlaneSpotlight` | `launchOwner_ = $owner`, `art_ = $contract:PlaneArtNFT`, `levels_ = $contract:PlaneLevelCascade`, `themes_ = $contract:PlaneThemeNFT` |

The approved `$owner` resolves to **0x293a101c65a367263141e0f354f1c6fcd190cef3**. It is an immutable payment/royalty beneficiary, with exactly the same ability to withdraw its own credits as any other beneficiary. It has **no administrative authority**. Neither the factory nor the transaction origin becomes an application owner. Zero beneficiary/dependency addresses and duplicate collection addresses are rejected. The independent manifest review must check that every dependency points to the corresponding accepted implementation and every beneficiary resolves correctly.

The launch is on Ethereum, chain ID **1**, paired with IMD at **0xd34a99bc0f67ae1bbd63c660e6d0b0dd03e263b7** (18 decimals). The approved pool settings are fee **12500 / 1.25%**, tick spacing **60**, and manifest initial price `79228162514264337593543950336`. Services derive the effective opening price from the policy's **2,500 IMD** opening market cap. The factory distributes **10%** of the fixed token supply through its swarm distributor, **88%** to pool liquidity and **2%** to the payer (or policy treasury when applicable). These contracts do not perform or alter that distribution and do not implement pool fees or a pool initialization guard.

## Payments and custody

All three NFT mint fees are exactly **0.005 ETH**. Underpayment and overpayment revert. Level and Theme mint fees go entirely to `launchOwner`.

Art primary mint proceeds use these immutable shares:

| Recipient | Basis points |
| --- | ---: |
| Current owner of the referenced Level, when `levelId != 0` | 2500 |
| Current owner of the referenced Theme, when `themeId != 0` | 1000 |
| Referring broker, when nonzero | 1500 |
| Launch beneficiary | 200 plus the remainder |

With all three optional recipients, the beneficiary receives **5000 bps total**. Unused shares also go to that beneficiary. IDs of zero mean no Level/Theme reference; a zero broker means no referral. Those are protocol-defined optional values, not missing deployment configuration. Nonzero references must exist; an Art's set index must match its Level's set index. Beneficiaries are snapshotted before the mint receiver callback. A Level or Theme that a plain `transferFrom` has parked at the `PlaneArtNFT` contract itself counts as having no recipient, because that contract can never withdraw: its share goes to the beneficiary, just as a broker equal to the contract's own address is refused. Previously accrued royalties stay with their recipient when a Level or Theme transfers; only future royalties follow the new holder.

Art fixed-price resale proceeds use **9000 bps seller**, **550 bps original broker**, **250 bps buyer broker**, and **200 bps launch beneficiary**. Original and active broker shares that are absent go to the launch beneficiary. Individual non-beneficiary shares round down in wei, and every remaining wei goes to the beneficiary. At very small prices, rounding can materially change the percentages; a 1-wei resale credits the beneficiary 1 wei. Coincident recipients receive the sum of their shares.

All proceeds accrue in `pendingWithdrawals(account)` on **the contract that collected the payment**. In particular, Level/Theme royalties from an Art mint are withdrawn from **PlaneArtNFT**, not from the Level/Theme contracts. `withdraw()` transfers the caller's full credit. `withdrawTo(recipient)` routes only that caller's credit to a chosen recipient, accommodating smart contracts that cannot receive ETH directly. Failed withdrawals revert and preserve the credit. Withdrawals use checks/effects/interactions and a shared reentrancy guard. A beneficiary cannot block other users' minting, trading or spotlighting by rejecting ETH.

Spotlight accepts **at least 0.002 ETH**, records the entire payment as a boost, and accrues it to the beneficiary. Boosts are donations: no expiration, refund, promised ranking, or owner moderation. The board exposes historical entries, totals and the latest entry per collection/token. A later Art burn does not erase its boost history; new boosts require a live token.

## Escrow and holder sets

Only a token's current owner can list it; ERC-721 approval alone does not permit listing. Listing moves the token into `PlaneArtNFT` custody without a separate approval transaction. Buying requires the exact listed ETH amount and the observed `listingId`; cancel/relist creates a new ID so an older pending purchase cannot execute against a replacement listing. The buyer's ERC-721 receiver must accept the token, or payment, credits and custody all roll back.

Only the recorded seller can cancel. `cancelTo` permits that seller to choose a different recipient if their wallet rejects NFTs. There is no admin cancellation, confiscation or expiry. Direct transfers of Art into its own contract are rejected; entry and exit are restricted to the escrow functions. A callback cannot reuse that internal transfer permission. Direct ERC-721 transfers outside escrow remain free and do not pay resale shares. ERC-2981 reports a 2% launch-beneficiary royalty; external marketplaces decide whether to honor it.

`holderSetMask(account)` is a **uint64**, with set `s` represented by bit **`s - 1`**, for indices **1–43**. `holderSetCount(account, s)` counts live tokens and prevents duplicate holdings from clearing a bit prematurely. Updates cover mint, transfer, self-transfer, approved transfer, escrow entry/exit and burn. Listed tokens count toward the escrow contract's mask, not the seller's. The Art owner or an approved operator may burn. Art data and the original broker remain available through `getArtwork`/`originalBroker` after burn; `ownerOf`, `svg` and `tokenURI` require a live token. Level and Theme have no burn function, keeping referenced data permanently available.

## Data and rendering assumptions

The complete ABI and wire format are in [docs/ABI.md](docs/ABI.md). [scripts/codec.mjs](scripts/codec.mjs) provides dependency-free browser codecs and rejects out-of-range or fractional values rather than silently quantizing them.

Artwork stores each 8-byte pose losslessly: unsigned prototype selector (including a reflection flag), signed 16-bit X/Y, and unsigned integer angle in degrees. It also stores a bounded dictionary of prototype polygon outlines, so the SVG can always be reconstructed on-chain without a URL, mutable renderer, external catalog or unprovided geometry. The game supplies its canonical outlines. Set index 1–43 is a catalog label, not a proof that the submitted geometry is the named tile set. The contracts do not prove tessellation, adjacency, overlap freedom, puzzle completion or artistic originality. A custom level is one simple closed polygon; holes and multiple disconnected rings are outside this version's data format. Both polygon windings and concave outlines are supported.

Chosen limits are **128 poses**, **16 prototypes**, **128 total prototype vertices**, **128 vertices per polygon**, **7 palettes**, **8 stops per palette**, and **64 colour-map entries**. Coordinates cover the full signed int16 range. Angles are 0–359 degrees; theme drift is -359–359. Stroke width is in hundredths of an SVG unit, 0–2000. All numbers are fixed constants or validation bounds, with no owner settings.

The vertex limit is sized for Ethereum's per-transaction gas cap of **16,777,216** (EIP-7825). Checking that a ring is simple compares every pair of non-adjacent edges, about 8,000 pairs at 128 vertices. The costliest accepted 128-vertex outlines found (tangent fans whose edges all straddle one another, and rings with one side cut into collinear edges) mint in about **6.1 million gas** as a Level and **7.1 million** as an Art with 128 poses; the tests hold both under half the cap. Ordinary outlines cost less.

Themes are immutable snapshots. Epoch selects a frozen phase; block time never changes the rendered image. Drift/Solid/Overprint/Merged/Radial/Relief and None/Inset/Hatch/Cross/Dots have deterministic SVG interpretations documented in the ABI guide. The default unreferenced theme uses RGB stops `#f5f0e2`, `#d4b68a`, `#6e7c56`, Drift, no overlay, zero drift/epoch, and stroke width 100. User themes can store the approved Citrus, Neon, Magma, Ember or any other palettes directly. These contracts do not define the browser game's 43-entry geometry catalog, interactive modes, sound engine, or live theme animation; those belong to the subsequent frontend assignment.

Metadata is base64 JSON containing a base64 SVG and numeric/hex properties. Large IDs and epochs are decimal strings in JSON to avoid JavaScript precision loss. No arbitrary user string, script, URL, external image or font is interpolated into the SVG. XML/JSON validity and all six blend modes are checked against actual contract output by `scripts/check_metadata.py`.

## After launch

There are **no post-launch setters or initialization calls** and no outside oracle, subscription, signer or registry to configure. The launch services publish and verify accepted source, handle policy and signed-artifact linkage, attest/admit/deploy the launch, and provide actual deployed addresses and the exact pool key. Those later service outcomes are not prerequisites for this source assignment.

The frontend must use the provided deployment handoff and exported ABIs, maintain the canonical tile-set catalog, validate/pack exportable integer coordinates, display the fee and broker recipients before signing, read a fresh listing ID, and simulate transactions to estimate gas. It must page gallery history using `totalBoosts`/`boosts` and events rather than assuming an unbounded on-chain enumeration method. Users claim their own credits; neither IMD nor a keeper must run these applications.

Contracts do not rescue mistaken ERC-20 transfers, unrelated NFTs, or forcibly sent ETH. Accidental assets can be permanently inaccessible; forced ETH is never silently included in a user's earned credit. Sending royalties to a contract that cannot call the withdrawal function likewise makes those credits inaccessible. Choosing reachable recipients is the sender's responsibility.

An **independent adversarial review of accepted source and the later launch manifest remains required before deployment**. [docs/SECURITY.md](docs/SECURITY.md) records the implementation's trust boundaries, test evidence and review handoff. This assignment supplies implementation and tests; it does not claim an independent audit or deploy, publish, sign, or generate `launch.json`.
