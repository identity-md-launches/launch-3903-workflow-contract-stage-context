#!/usr/bin/env python3
"""Export or check ABIs using the pinned local Foundry build. No network or wallet configuration."""
import argparse
import json
from pathlib import Path
import subprocess

CONTRACTS = ("LaunchToken", "PlaneLevelCascade", "PlaneThemeNFT", "PlaneArtNFT", "PlaneSpotlight")
ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true", help="compare rather than overwrite exports")
    args = parser.parse_args()
    for contract in CONTRACTS:
        output = subprocess.check_output(
            ["forge", "inspect", f"src/{contract}.sol:{contract}", "abi", "--json"], cwd=ROOT, text=True
        )
        abi = json.loads(output)
        path = ROOT / "docs" / "abi" / f"{contract}.json"
        if args.check:
            if json.loads(path.read_text()) != abi:
                raise SystemExit(f"ABI differs: {path.relative_to(ROOT)}")
        else:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(json.dumps(abi, indent=2) + "\n")
        print(f"{'Checked' if args.check else 'Exported'} {path.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
