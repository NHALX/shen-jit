#!/bin/sh
# What building from a checkout, and CI, need from outside the repository, checked against these
# hashes. Usage:
#
#   sh tools/ci-deps.sh kernel DIR            the kernel's release, with klambda/ and tests/, in DIR
#   sh tools/ci-deps.sh shen-jit DIR          the release of Shen/JIT that builds this one, for this
#                                             platform, in DIR
#   sh tools/ci-deps.sh shen-compose DIR      compose port overrides from kernel sources
#   sh tools/ci-deps.sh shen-compose-src DIR   matching sources for independent recovery
#   sh tools/ci-deps.sh shen-scheme DIR       Shen/Scheme's release for this platform, in DIR: it can
#                                             build Shen/JIT too, and make bench compares against it
#   sh tools/ci-deps.sh shen-scheme-src DIR   its sources, whose benchmarks make bench runs
#   sh tools/ci-deps.sh pandoc DIR            pandoc's release for Linux, in DIR: CI renders the guide
#                                             with it, as make PANDOC=... guide
#
# Each prints what to use: DIR, or the executable. make deps runs the first three.
set -e
KERNEL=43.9
KERNEL_SHA256=c1f15da146c3b32e901925eacfba957dc7a2ba9908e1a4cc258a4d9e7374f63d
BOOTSTRAP=0.21
BOOTSTRAP_URL=https://github.com/tizoc/shen-jit/releases/download/v$BOOTSTRAP/shen-jit-$BOOTSTRAP
COMPOSE=0.3.0
COMPOSE_URL=https://github.com/tizoc/shen-compose/releases/download/v$COMPOSE/shen-compose-$COMPOSE
SCHEME=0.54
SCHEME_URL=https://github.com/tizoc/shen-scheme/releases/download/v$SCHEME/shen-scheme-v$SCHEME
PANDOC=3.12.1
PANDOC_URL=https://github.com/jgm/pandoc/releases/download/$PANDOC/pandoc-$PANDOC

fetch() { # url, hash, directory
    mkdir -p "$3"
    name=${1##*/}
    # Cache archives by digest. Verify restored bytes just like a fresh download.
    if [ -n "${CI_DOWNLOAD_CACHE:-}" ] && [ -f "$CI_DOWNLOAD_CACHE/$2" ]; then
        cp "$CI_DOWNLOAD_CACHE/$2" "$3/$name"
    elif [ -n "${CI_OFFLINE:-}" ]; then
        echo "missing offline input $name ($2)" >&2
        exit 1
    else
        curl -fsSL --retry 3 -o "$3/$name" "$1"
    fi
    if command -v sha256sum >/dev/null; then
        digest=$(sha256sum "$3/$name")
    else
        digest=$(shasum -a 256 "$3/$name")
    fi
    if [ "${digest%% *}" != "$2" ]; then
        echo "checksum mismatch for $name" >&2
        exit 1
    fi
    if [ -n "${CI_ARCHIVE_DIR:-}" ]; then
        mkdir -p "$CI_ARCHIVE_DIR"
        cp "$3/$name" "$CI_ARCHIVE_DIR/$2"
    fi
    case "$name" in
    *.zip)
        unzip -q -o -d "$3" "$3/$name"
        for top in "$3"/shen-*/; do
            cp -R "$top". "$3"/
            rm -rf "$top"
        done
        ;;
    *)
        tar -C "$3" --strip-components=1 -xzf "$3/$name"
        ;;
    esac
    if [ -n "${CI_DOWNLOAD_CACHE:-}" ] && [ -z "${CI_OFFLINE:-}" ]; then
        mkdir -p "$CI_DOWNLOAD_CACHE"
        mv "$3/$name" "$CI_DOWNLOAD_CACHE/$2"
    else
        rm "$3/$name"
    fi
}

case "$1" in
kernel)
    fetch "https://github.com/Shen-Language/shen-sources/releases/download/shen-$KERNEL/ShenOSKernel-$KERNEL.tar.gz" \
        "$KERNEL_SHA256" "$2"
    echo "$2"
    ;;
shen-jit)
    # On Linux the static builds, which run on any system, as a host needs no libraries.
    case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)
        fetch "$BOOTSTRAP_URL-linux-x86_64-static.tar.gz" 33636d9c3bbf3033a12a2b90e74a437fc1632bc160fe7bd50d360b7ec91c209a "$2" ;;
    Linux-aarch64)
        fetch "$BOOTSTRAP_URL-linux-arm64-static.tar.gz" 1fd93b16b98b29df3e5da2a11958d0c705df21905142dc10fb5e92c81434c201 "$2" ;;
    Darwin-arm64)
        fetch "$BOOTSTRAP_URL-macos-arm64.tar.gz" 56c33d304b8b105a43663a8c1a6b2df69178b974c78989ac2d2b84bf358f8b81 "$2" ;;
    MINGW*-x86_64 | MSYS*-x86_64)
        fetch "$BOOTSTRAP_URL-windows-x86_64.zip" f134663a9d1617b603a37ebb922cfe352e0592f6dfc46dc246d9f583ecd02b0d "$2"
        echo "$2/shen-jit.exe"
        exit 0 ;;
    *)
        echo "Shen/JIT $BOOTSTRAP has no release for $(uname -s) $(uname -m): set SHEN0_HOST to a compatible launcher or use make bootstrap-scheme" >&2
        exit 1 ;;
    esac
    echo "$2/shen-jit"
    ;;
shen-compose)
    case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)
        fetch "$COMPOSE_URL-linux-x86_64-static.tar.gz" c355e07dacefbbdee1eba670fa9abeea48305639ec9ddb2239ffb2529b737e8e "$2" ;;
    Linux-aarch64)
        fetch "$COMPOSE_URL-linux-arm64-static.tar.gz" 9c23553d0c926ba064371a6bfa27868a554f60605307034858147ef69d63cc7b "$2" ;;
    Darwin-arm64)
        fetch "$COMPOSE_URL-macos-arm64.tar.gz" a4ea8ab1780147b5b103f31134f57eacc0fb9291045dba1a7b70797f145bb5eb "$2" ;;
    MINGW*-x86_64 | MSYS*-x86_64)
        fetch "$COMPOSE_URL-windows-x86_64.zip" 684ed51c69880c7cbe6c3c135bc89eab10489563b3098ecfbce863defd0c04ec "$2"
        echo "$2/shen-compose.exe"
        exit 0 ;;
    *)
        echo "shen-compose $COMPOSE has no release for $(uname -s) $(uname -m): set SHEN_COMPOSE" >&2
        exit 1 ;;
    esac
    echo "$2/shen-compose"
    ;;
shen-compose-src)
    fetch "https://github.com/tizoc/shen-compose/archive/refs/tags/v$COMPOSE.tar.gz" \
        24b9a9aa6d74722e3646afcf3373b5659043ca45da69502f3e10e6ec96d91673 "$2"
    echo "$2"
    ;;
shen-scheme)
    case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)
        fetch "$SCHEME_URL-linux-x64-bin.tar.gz" 4a3805e24ddf7ea1edc8eb78a12ecf80c3ecd7133b9ab98a39e5c015f7f657ef "$2" ;;
    Linux-aarch64)
        fetch "$SCHEME_URL-linux-arm64-bin.tar.gz" 9b87c8fd5a9997e6221893b88f657fe5438fcfde089ec647d469dd5a472afa7d "$2" ;;
    Darwin-arm64)
        fetch "$SCHEME_URL-macOS-arm64-bin.tar.gz" 65cc2d42cbcbf7f8149df1a5bfb9614ca3f278bac70bb475f30252bfee22ab19 "$2" ;;
    MINGW*-x86_64 | MSYS*-x86_64)
        fetch "$SCHEME_URL-windows-x64-bin.zip" eb13a40592b620e766763ec5c10af0b9b8558a92feb59af99569576932591fc2 "$2" ;;
    *)
        echo "Shen/Scheme $SCHEME has no release for $(uname -s) $(uname -m)" >&2
        exit 1 ;;
    esac
    echo "$2/bin/shen-scheme"
    ;;
shen-scheme-src)
    fetch "$SCHEME_URL-src.tar.gz" 1de4a013690e204c5f3d61abd52f8adf1ecb2d2ebfa6bfdda184b312fd9bd007 "$2"
    echo "$2"
    ;;
pandoc)
    case "$(uname -s)-$(uname -m)" in
    Linux-x86_64)
        fetch "$PANDOC_URL-linux-amd64.tar.gz" d0c90410e90204c9ca83b8539fac5c7aed01fd537207e4585849f8abc5df20b8 "$2" ;;
    Linux-aarch64)
        fetch "$PANDOC_URL-linux-arm64.tar.gz" 445d96fd08801fe636cab1158b4f017ee320ac3b7446328b4fe2f902117b19b9 "$2" ;;
    *)
        echo "pandoc $PANDOC is fetched only for Linux: install it from https://pandoc.org elsewhere" >&2
        exit 1 ;;
    esac
    echo "$2/bin/pandoc"
    ;;
*)
    echo "usage: ci-deps.sh kernel|shen-jit|shen-compose|shen-compose-src|shen-scheme|shen-scheme-src|pandoc DIR" >&2
    exit 2
    ;;
esac
