#!/usr/bin/env bash
set -euo pipefail
[[ "$(uname -sm)" == 'Linux x86_64' ]]
work=$(mktemp -d)
bin="$work/bin"
mkdir "$bin"

fetch() {
  curl --proto '=https' --proto-redir '=https' --fail --silent --show-error --location --retry 3 "$1" -o "$work/$2"
  printf '%s  %s\n' "$3" "$work/$2" | sha256sum --check
}

fetch https://github.com/foundry-rs/foundry/releases/download/v1.10.1/foundry_v1.10.1_linux_amd64.tar.gz \
  foundry.tar.gz 577ba5548f74748c7e75bd324a98084b8812b1a34001b5c9527c832975ad06bc
tar -xzf "$work/foundry.tar.gz" -C "$bin" forge
fetch https://binaries.soliditylang.org/linux-amd64/solc-linux-amd64-v0.8.35+commit.47b9dedd \
  bin/solc fa8ac9a32d301ad023a36ee5a29f8e291fe3200c60244e43c142539e82a617f4
chmod +x "$bin/solc"

library() {
  local name=$1
  fetch "https://codeload.github.com/$2/tar.gz/$3" "$name.tgz" "$4"
  mkdir -p lib
  mkdir "lib/$name"
  tar -xzf "$work/$name.tgz" --strip-components=1 -C "lib/$name"
}

library forge-std foundry-rs/forge-std f3dae6e6ee381f25eb6a246f7da9b85c91a68219 \
  e1eab5f0891018e368a0417bfe266d93f8b9af9484e5a15b15f87f1f4b7c50aa
library openzeppelin-contracts OpenZeppelin/openzeppelin-contracts cab19933c33c2ad1d4c7a84864a3601dddfd16f3 \
  55d04b52de7ee78e036ec8fcf23f82fd65b05fc18c9f4a2bec825c224a85a178

# Mirror the Windows dependency checkout on disk. Verified Standard JSON uses LF.
find lib/forge-std/src lib/openzeppelin-contracts/contracts -type f -name '*.sol' -exec sed -i 's/\r\?$/\r/' {} +
"$bin/forge" --version
"$bin/solc" --version
python -m pip install -r requirements-dev.txt
python -m pip check
if [[ -n "${GITHUB_PATH:-}" ]]; then
  echo "$bin" >> "$GITHUB_PATH"
  echo "FOUNDRY_SOLC=$bin/solc" >> "$GITHUB_ENV"
else
  printf 'export PATH="%s:$PATH" FOUNDRY_SOLC="%s/solc"\n' "$bin" "$bin"
fi
