#!/bin/sh
# A release archive of the built executables, the libraries, the guide, the example applications and
# the tests, with every license they carry. Usage:
#
#   sh tools/package.sh PLATFORM [--shen0]
#
# Writes shen-jit-VERSION-PLATFORM.zip on Windows and .tar.gz elsewhere beside the binaries.
set -e
platform=$1
out=build
if [ "${2:-}" = --shen0 ]; then out=build/shen0-release; fi
guide=guide
if [ ! -f "$guide/index.html" ]; then guide=build/guide; fi
name=shen-jit-$(cat VERSION)-$platform
rm -rf "$out/$name"
mkdir "$out/$name"
if [ -f "$out"/shen-jit.exe ]; then
    cp "$out"/shen-jit.exe "$out"/shen-jit-stlib.exe "$out/$name/"
else
    cp "$out"/shen-jit "$out"/shen-jit-stlib "$out/$name/"
fi
# What programs load, what C written for Shen includes, the rendered guide, which make dist put
# in the tarball, and the example applications and tests, to run or read beside them.
cp -R lib include "$guide" example-apps tests "$out/$name/"
# Only the binary archive lacks docs/. Point its README links at the matching rendered pages,
# where the guide's own page is index.html.
for readme in example-apps/*/README.md; do
    sed -e 's|\(](\.\./\.\./\)docs/guide\.md|\1guide/index.html|g' \
        -e 's|\(](\.\./\.\./\)docs/\([a-zA-Z0-9-]*\)\.md|\1guide/\2.html|g' "$readme" > "$out/$name/$readme"
done
mkdir "$out/$name/tools"
cp tools/curl-fetch.shen tools/curl-fetch.shenmod "$out/$name/tools/"
cp tools/fs-copy.shen tools/fs-copy.shenmod "$out/$name/tools/"
cp tools/process-filter.shen tools/process-filter.shenmod "$out/$name/tools/"
cp tools/tree-sitter-deps.sh "$out/$name/tools/"
cp LICENSE "$out/$name/LICENSE.txt"
cp LICENSE-shen-kernel.txt "$out/$name/LICENSE-shen-kernel.txt"
cp src/runtime/LICENSE-xxhash.txt "$out/$name/LICENSE-xxhash.txt"
cd "$out"
if [ -f shen-jit.exe ]; then
    rm -f "$name.zip"
    zip -q -r "$name.zip" "$name"
    echo "$out/$name.zip"
else
    COPYFILE_DISABLE=1 tar -czf "$name.tar.gz" "$name"
    echo "$out/$name.tar.gz"
fi
rm -rf "$name"
