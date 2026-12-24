#!/bin/sh
# Build the Shen/Scheme host from the three digest-named source archives.
set -eu
export CI_OFFLINE=1 CI_DOWNLOAD_CACHE=$1
chez=$2
root=$3
for name in kernel shen-compose-src shen-scheme-src; do
    sh tools/ci-deps.sh "$name" "$root/$name" >/dev/null
done

# The upstream build script produces a single Chez object containing the
# library and launcher. Chez supplies argv[0] in place of the C launcher.
cd "$root/shen-scheme-src"
mkdir -p out/shen-scheme
cp shen-scheme.scm driver.scm
echo '(apply (scheme-start) (command-line))' >>driver.scm
PATH="" "$chez" --script scripts/build-runtime.ss driver.scm out/driver.so \
    shen-scheme-runtime.ss out/shen-scheme/runtime.so out/host.so 2 0 false false
