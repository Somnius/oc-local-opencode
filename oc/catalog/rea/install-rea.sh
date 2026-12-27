#!/usr/bin/env bash
# install-rea.sh TARGET : put the pinned REA in TARGET (an absolute path that does not exist yet) and write TARGET/mcp-rea.json.
# The files beside this script (package.json, package-lock.json, mcp-rea.template.json) are the pin. No install scripts run.
# Node: yours if it is new enough, else an own copy in TARGET/node (most Linux releases ship one that is too old for REA).
# OC_REA_NODE picks another node. Remove with: rm -rf TARGET
set -euo pipefail
VERSION=7.2.0
INTEGRITY='sha512-cI5q3PhNHIhvpKtY3tqkIDcdfo79S2gcM3xtzzkkz1YYqEyfk7uvu20niLCqvMqyS4Eel03cEfxzg3xj8Ku4pg=='
NODE_VERSION=v24.24.0         # from nodejs.org, with its SHASUMS256.txt
NODE_SHA_x64=e18f625c59096773a08eabc889e41a9b44a265478ca3ad36441b66f8216dde17
NODE_SHA_arm64=1d72b6c0f94bed300f455af7a57c373b1b899cf6768c51176b336a200db5de31
here=$(cd "$(dirname "$0")" && pwd)
die() { echo "install-rea: $*" >&2; exit 1; }
[ $# = 1 ] || die "usage: install-rea.sh TARGET"
target=$1
[[ $target =~ ^/[A-Za-z0-9._/-]+$ ]] || die "TARGET must be an absolute path of letters, digits and . _ - /"
[ ! -e "$target" ] || die "$target already exists; remove it first"

mkdir -p "$(dirname "$target")"
tmp=$(mktemp -d "$target.new.XXXXXX"); trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/app" "$tmp/cache" "$tmp/home"

fits() { "$1" -e 'const [a,b,c]=process.versions.node.split(".").map(Number),ge=(x,y,z)=>a>x||a==x&&(b>y||b==y&&c>=z);
  process.exit(a==22&&ge(22,23,4)||a==24&&ge(24,22,1)||ge(26,12,1)?0:1)' 2>/dev/null; }
own_node() {   # sets node, npm and run_node (its path once installed)
  local arch sum d
  case "$(uname -m)" in x86_64) arch=x64; sum=$NODE_SHA_x64 ;; aarch64|arm64) arch=arm64; sum=$NODE_SHA_arm64 ;;
    *) die "REA $VERSION needs Node.js ^22.23.4, ^24.22.1 or >=26.12.1; install one, then run this again" ;; esac
  d="node-$NODE_VERSION-linux-$arch"
  echo "getting Node.js $NODE_VERSION for REA (about 32 MB); your own Node.js stays as it is"
  curl -fsSL --proto '=https' --retry 3 --connect-timeout 20 -o "$tmp/node.tar.xz" "https://nodejs.org/dist/$NODE_VERSION/$d.tar.xz" || die "could not download Node.js"
  echo "$sum  $tmp/node.tar.xz" | sha256sum -c --quiet - >&2 || die "the Node.js download does not match its checksum"
  tar -xJf "$tmp/node.tar.xz" -C "$tmp" || die "could not unpack Node.js (is xz installed?)"
  node="$tmp/$d/bin/node"; npm="$tmp/$d/bin/npm"; run_node="$target/node/bin/node"
  fits "$node" || die "Node.js $NODE_VERSION does not run here"
  mkdir -p "$tmp/app/node/bin"; cp "$node" "$tmp/app/node/bin/"; cp "$tmp/$d/LICENSE" "$tmp/app/node/"
}
npm=$(command -v npm || true)
if [ -n "${OC_REA_NODE:-}" ]; then
  node=$OC_REA_NODE; fits "$node" || die "$node does not fit REA $VERSION (needs ^22.23.4, ^24.22.1 or >=26.12.1)"
  [ -n "$npm" ] || die "npm not found"
else node=$(command -v node || true); fi
if [ -n "$node" ] && [ -n "$npm" ] && fits "$node"; then
  node=$("$node" -p process.execPath); run_node=$node   # the real program, not a mise or asdf shim
else own_node; fi

"$node" -e 'const l=require(process.argv[1]),p=l.packages["node_modules/rea-agents"],r=l.packages[""].dependencies["rea-agents"];
  if(r!==process.argv[2]||p.version!==process.argv[2]||p.integrity!==process.argv[3]){console.error(r,p.version,p.integrity);process.exit(1)}' \
  "$here/package-lock.json" "$VERSION" "$INTEGRITY" || die "the lockfile does not match the pinned version and checksum"

cp "$here/package.json" "$here/package-lock.json" "$tmp/app/"
# npm checks every download against the lockfile's checksum and stops on a mismatch
(cd "$tmp/app" && env -i PATH="$(dirname "$node"):/usr/bin" HOME="$tmp/home" npm_config_cache="$tmp/cache" npm_config_userconfig=/dev/null \
  npm_config_registry=https://registry.npmjs.org/ nice -n 10 "$npm" ci --ignore-scripts --no-audit --no-fund)
got=$("$node" -p 'require(process.argv[1]).version' "$tmp/app/node_modules/rea-agents/package.json")
[ "$got" = "$VERSION" ] || die "installed $got, wanted $VERSION"
sed -e "s#@NODE@#$run_node#" -e "s#@TARGET@#$target#" "$here/mcp-rea.template.json" > "$tmp/app/mcp-rea.json"
[ ! -e "$target" ] || die "$target appeared meanwhile"
mv "$tmp/app" "$target"
echo "REA $VERSION is in $target (node: $run_node); server entry: $target/mcp-rea.json"
