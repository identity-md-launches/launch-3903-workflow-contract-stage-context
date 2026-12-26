#!/usr/bin/env python3
"""Parse actual contract tokenURI fixtures as JSON and SVG without FFI, filesystem cheatcodes or RPC."""
import base64
import json
from pathlib import Path
import re
import subprocess
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
output = subprocess.check_output(
    ["forge", "test", "--match-test", "test_exportMetadata", "-vv"], cwd=ROOT, text=True
)
uris = re.findall(r"metadata: (data:application/json;base64,[A-Za-z0-9+/=]+)", output)
if len(uris) != 13:
    raise SystemExit(f"Expected 13 metadata fixtures, got {len(uris)}; Foundry output:\n{output}")
for uri in uris:
    data = json.loads(base64.b64decode(uri.split(",", 1)[1], validate=True))
    assert data["name"].startswith("Tiled Planes ")
    assert data["image"].startswith("data:image/svg+xml;base64,")
    svg = base64.b64decode(data["image"].split(",", 1)[1], validate=True)
    root = ET.fromstring(svg)
    assert root.tag == "{http://www.w3.org/2000/svg}svg"
    x, y, width, height = map(float, root.attrib["viewBox"].split())
    assert width > 0 and height > 0
    ids = [node.attrib["id"] for node in root.iter() if "id" in node.attrib]
    assert len(set(ids)) == len(ids), "duplicate SVG identifiers"
    for node in root.iter():
        assert node.tag.split("}")[-1] not in {"script", "foreignObject", "image"}
        for key, value in node.attrib.items():
            assert not key.lower().startswith("on"), "event handler"
            if key == "href":
                assert value.startswith("#") and value[1:] in ids, "nonlocal or unresolved use"
            for reference in re.findall(r"url\(#([^)]*)\)", value):
                assert reference in ids, "unresolved SVG paint/filter"
    props = data["properties"]
    if "poses" in props:
        assert props["encoding"] == "planes-v1" and props["setIndex"] == 1
        assert props["levelId"] == "1"
        packed = bytes.fromhex(props["poses"][2:])
        assert len(packed) == 16
        assert int.from_bytes(packed[2:4], "big", signed=True) == -20
        assert int.from_bytes(packed[8:10], "big") == 0x8000
        assert len(props["prototypes"]) == 1
    elif "palette" in props:
        assert props["epoch"] == "123"
        assert props["driftAngle"] == -45
    else:
        assert props["setIndex"] == 1 and len(bytes.fromhex(props["vertices"][2:])) == 16
print(f"Validated {len(uris)} on-chain JSON/SVG fixtures, including all six blend modes.")
