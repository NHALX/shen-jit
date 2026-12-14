#!/bin/sh
# From the repository root. Keep both the port input and stage 0
# output separate from the ordinary build.
set -eu
make -j4 build/shen-jit
build/shen-jit script tools/type-study/build.shen .deps/kernel/klambda
work=build/study-work
mkdir -p "$work/src/lowerer" "$work/build/tools" "$work/build/port" "$work/stage0"
cp src/lowerer/host.shen "$work/src/lowerer/"
cp build/tools/lower.shen build/tools/namespaces.shen "$work/build/tools/"
cp build/port/lower.kl "$work/build/port/"
# The generated module source is one definition per line. Refuse a
# changed layout before replacing the guarded load-source definition.
awk '/^\(defun shen-jit\.module\.load-source / { n++; next }
     { print } END { if (n != 1) exit 1 }' build/port/shen-jit.kl > "$work/build/port/shen-jit.kl"
cat build/study-extra.kl >> "$work/build/port/shen-jit.kl"
(cd "$work" && ../../build/shen-jit script ../../src/lowerer/stage0.shen ../../.deps/kernel/klambda/ stage0/)
build/runtime --stage1 "$work/stage0" build/study-base.img
SHEN_JIT_IMAGE=build/study-base.img build/shen-jit --save build/study.img script tools/type-study/image.shen
