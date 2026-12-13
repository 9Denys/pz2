import hashlib
import json
import re
import sys
from pathlib import Path

# SHA-256 of the creation code without arguments, verified at deployment.
BYTECODE = {
    "CreatorRegistry": "f343ebd54ee9c7128ba35ea1d7bd3a6a98a29f72a0f00657545c896dab9cb07a",
    "RewardToken": "5ea4cf13e694be9a43cd1d370be5b50ad457df983901ce599e1412896fc147b3",
    "CampaignManager": "227411c478d2f33dd1e460804bee5fb9a21e2520fc9ef9409d635dfcc93368e7",
}
SEPOLIA = {
  "chainId": 11155111,
  "contracts": {
    "CreatorRegistry": "0x7254c99D4b048c7cEEc665DE15Ad2969eEd35e37",
    "RewardToken": "0x5D6F7065CB21587D3e7aC768bd4605BA47fB4436",
    "CampaignManager": "0xcafb42a288F921af975F1fd57692EA3A4CE28420"
  },
  "deploymentBlock": 12325328
}


def require(ok, message):
    if not ok:
        raise SystemExit(message)


def check(base):
    dist = Path("frontend/dist")
    index = (dist / "index.html").read_text(encoding="utf-8")
    files = set()
    for path in dist.rglob("*"):
        require(not path.is_symlink(), "Symlink in dist")
        if path.is_file():
            files.add(path.relative_to(dist).as_posix())
    require({"index.html", "licenses.md"} <= files, "Missing index or license notices")
    js = ""
    for file in sorted(files - {"index.html", "licenses.md"}):
        require(re.fullmatch(r"assets/[\w.-]+\.(js|css)", file), f"Unexpected build file: {file}")
        require(f'"{base}{file}"' in index, f"Incorrect base or unused asset: {file}")
        if file.endswith(".js"):
            js += (dist / file).read_text(encoding="utf-8")
    require(any(x.endswith(".css") for x in files) and js, "Missing JS/CSS")
    for route in ("campaigns", "activity", "create", "admin"):
        require(f'href="#{route}"' in index, f"Missing route: {route}")
    require(not re.search(r"(?i)PRIVATE KEY-----|github_pat_|gh[pousr]_[\w]{30,}|"
                          r"(?:etherscan_api_key|private_key|mnemonic)\s*[:=]\s*[\x22\x27]?\w{15,}|"
                          r"https?://[^/\s]+/(?:v2|v3)/[\w-]{16,}", js + index),
            "Possible secret in build")
    for chain in (11155111, 31337):
        config = json.loads(Path(f"deployments/{chain}.json").read_bytes())
        require(config["chainId"] == chain and set(config["contracts"]) == set(BYTECODE),
                f"Invalid deployment {chain}")
        if chain == 11155111:
            require(config == SEPOLIA, "Sepolia deployment changed")
        require(f"{chain}.json" in js and all(a in js for a in config["contracts"].values()),
                f"Deployment absent from JS: {chain}")
    abi = json.loads(Path("frontend/src/abi.json").read_bytes())
    require(list(abi) == list(BYTECODE), "Unexpected ABI set or contract order")
    for name, expected in BYTECODE.items():
        artifact = json.loads(Path(f"out/{name}.sol/{name}.json").read_bytes())
        require(abi[name] == artifact["abi"], f"Stale ABI: {name}")
        bytecode = bytes.fromhex(artifact["bytecode"]["object"].removeprefix("0x"))
        require(hashlib.sha256(bytecode).hexdigest() == expected, f"Creation code changed: {name}")
    print("Pages assets, base, routes, ABI, bytecode, Sepolia and Anvil OK")


if __name__ == "__main__":
    check(sys.argv[1])
