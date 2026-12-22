#!/bin/sh
# From a normal release build, check a separately extracted, pristine kit.
set -eu
reference=$PWD/build
packed=${2:-}
cd "$1"
test ! -e generated && test ! -e legacy && test ! -e build || exit 1
chez=$(command -v "${CHEZ:-scheme}")

# Allow only build utilities. Host processes themselves get an empty PATH.
mkdir bin
for cmd in awk basename cat chmod cmp codesign cp cut diff dirname gzip make mkdir mktemp \
           mv rm sed sh sha256sum shasum sort tar touch tr uname; do
    path=$(command -v "$cmd") || continue
    printf '#!/bin/sh\nexec "%s" "$@"\n' "$path" > "bin/$cmd"
    chmod +x "bin/$cmd"
done
export PATH="$PWD/bin" CHEZ="$chez"
set -- .deps/sources/*
test "$#" = 3
mv "$1" original
reject() {
    if make -s bootstrap-offline >diagnostic 2>&1; then
        echo "accepted $1 input" >&2
        exit 1
    fi
    case $(cat diagnostic) in
        *"$2"*) ;;
        *) cat diagnostic >&2; exit 1 ;;
    esac
}
reject missing 'missing offline input'
echo damaged > "$1"
reject corrupt 'checksum mismatch'
mv original "$1"
make -s bootstrap-offline
exe=
if [ "${OS:-}" = Windows_NT ]; then exe=.exe; fi
# Linux release archives carry the image and runner inside the launcher.
cmp "$reference/shen-jit$exe" "build/shen-jit$exe"
echo "offline launcher matches the release build"
if [ "$packed" = --packed ]; then exit 0; fi
for file in shen0-runtime$exe shen0-runner$exe shen0-jit.img; do
    cmp "$reference/$file" "build/$file"
done
echo "offline runtime, runner, and image match the release build"
