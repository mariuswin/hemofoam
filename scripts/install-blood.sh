#!/bin/sh
# Install the Blood toolchain into ~/.blood (or $BLOOD_HOME), also on NixOS.
#
# The release binary is a generic glibc ELF (interpreter /lib64/ld-linux-x86-64.so.2),
# which NixOS cannot start. On NixOS this script
#   1. downloads and verifies the release archive (SHA256SUMS.txt),
#   2. sets the ELF interpreter and RPATH of blood and blood-dev to the glibc from nixpkgs
#      (kept alive as a GC root at $BLOOD_HOME/glibc),
#   3. rebuilds the std-store with the patched compiler from the matching source tag,
#      because the shipped std-store is keyed to the unpatched binary and is refused
#      ("standard library backing refused"),
#   4. links clang from nixpkgs to $BLOOD_HOME/clang (Blood needs clang >= 16 as BLOOD_CC).
# On other Linux systems it uses the upstream installer unchanged.
#
# Nothing is installed system-wide. Usage: scripts/install-blood.sh [VERSION]
set -eu

ver="${1:-0.0.22}"
root="${BLOOD_HOME:-$HOME/.blood}"
host=linux-x86_64
base="https://github.com/anomalyco/blood/releases/download/v$ver"

if [ ! -e /etc/NIXOS ]; then
    tmp=$(mktemp -d)
    curl -fsSL -o "$tmp/install.sh" https://raw.githubusercontent.com/anomalyco/blood/HEAD/tools/install/install.sh
    sh "$tmp/install.sh" --version "$ver" --root "$root"
    rm -rf "$tmp"
    exit 0
fi

command -v nix >/dev/null || { echo "nix not found" >&2; exit 1; }

mkdir -p "$root/toolchains" "$root/bin" "$root/src"
tc="$root/toolchains/v$ver"
if [ -e "$tc" ]; then
    echo "$tc exists; remove it to reinstall" >&2
    exit 1
fi

tmp=$(mktemp -d "$root/install.XXXXXX")
trap 'rm -rf "$tmp"' EXIT

echo "downloading blood $ver"
curl -fsSL -o "$tmp/blood.tar.gz" "$base/blood-$ver-$host.tar.gz"
curl -fsSL -o "$tmp/SHA256SUMS.txt" "$base/SHA256SUMS.txt"
want=$(grep "  blood-$ver-$host.tar.gz\$" "$tmp/SHA256SUMS.txt" | cut -d' ' -f1)
have=$(sha256sum "$tmp/blood.tar.gz" | cut -d' ' -f1)
[ -n "$want" ] && [ "$want" = "$have" ] || { echo "checksum mismatch" >&2; exit 1; }

mkdir "$tmp/x"
tar -xzf "$tmp/blood.tar.gz" -C "$tmp/x"

echo "pinning glibc and clang from nixpkgs"
nix build 'nixpkgs#glibc.out' --out-link "$root/glibc"
nix build 'nixpkgs#clang' --out-link "$root/clang"
glibc=$(readlink -f "$root/glibc")

for b in blood blood-dev; do
    [ -f "$tmp/x/$b" ] || continue
    nix shell nixpkgs#patchelf -c patchelf \
        --set-interpreter "$glibc/lib/ld-linux-x86-64.so.2" \
        --set-rpath "$glibc/lib" "$tmp/x/$b"
done
"$tmp/x/blood" --version

echo "rebuilding std-store with the patched compiler"
src="$root/src/blood-v$ver"
if [ ! -d "$src" ]; then
    git -c advice.detachedHead=false clone --quiet --depth 1 --branch "v$ver" https://github.com/anomalyco/blood.git "$src"
fi
mv "$tmp/x/std-store" "$tmp/std-store.shipped"
(cd "$src" && PATH="$root/clang/bin:$PATH" BLOOD_STD_STORE=0 "$tmp/x/blood" build --std-store "$tmp/x/std-store")

mv "$tmp/x" "$tc"
ln -sfn "toolchains/v$ver" "$root/default"
ln -sfn ../default/blood "$root/bin/blood"
[ -f "$tc/blood-dev" ] && ln -sfn ../default/blood-dev "$root/bin/blood-dev"

echo
echo "installed: $("$root/bin/blood" --version)"
echo "use:  export PATH=\"$root/bin:$root/clang/bin:\$PATH\""
