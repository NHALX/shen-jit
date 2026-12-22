#!/bin/sh
# Provision Chez on a disposable CI runner, then test the offline archive.
# Users with Chez already installed need only make bootstrap-offline.
set -eu
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
mkdir "$tmp/kit"
tar -xzf "$1" -C "$tmp/kit" --strip-components=1
case $(uname -s) in
    MINGW*|MSYS*)
        url=https://github.com/cisco/ChezScheme/releases/download/v10.3.0
        curl -fsSL --retry 3 "$url/ChezScheme10.3.0.exe" -o "$tmp/chez.exe"
        echo "3cbb49061e01bcc7305642dbd3ebc2d10ca923a1ec66359140fafafea60809d1  $tmp/chez.exe" | sha256sum -c -
        MSYS2_ARG_CONV_EXCL='*' "$tmp/chez.exe" /quiet /norestart
        root='/c/Program Files/Chez Scheme 10.3.0'
        export CHEZ="$root/bin/ta6nt/scheme.exe"
        export SCHEMEHEAPDIRS="$(cygpath -m "$root/boot/ta6nt")"
        ;;
    Darwin)
        if ! brew list --versions chezscheme >/dev/null; then
            HOMEBREW_NO_BOTTLE_SOURCE_FALLBACK=1 brew install --force-bottle chezscheme
        fi
        export CHEZ="$(brew --prefix chezscheme)/bin/chez"
        ;;
esac
sh tests/shen0/runtime/offline.sh "$tmp/kit"
