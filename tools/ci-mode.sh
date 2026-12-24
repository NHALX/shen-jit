#!/bin/sh
# Compare the entire push or the proposed merge with its base. Missing history,
# new branches and unknown files always get the platform tests.
set -eu
case "$GITHUB_EVENT_NAME:$GITHUB_REF_TYPE" in
    schedule:*|workflow_dispatch:*|*:tag) echo full; exit ;;
esac
base=${1:-}
# Pages whose examples a suite runs: a change to them is not documentation alone.
examples='docs/refine.md docs/processes.md docs/fs.md docs/tree-sitter.md docs/curl.md docs/shen0.md'
if [ -n "$base" ] && [ "$base" != 0000000000000000000000000000000000000000 ]; then
    if git cat-file -e "$base^{commit}" 2>/dev/null || git fetch -q --depth=1 origin "$base"; then
        if git diff --quiet --no-renames "$base" HEAD -- . \
            ':(exclude)docs/*.md' ':(exclude)docs/architecture.html' ':(exclude)example-apps/*/README.md' \
            ':(exclude)README.md' ':(exclude)CHANGELOG.md' ':(exclude)AGENTS.md' \
            ':(exclude)site/*' ':(exclude)assets/*.png' ':(exclude)tools/check-docs.py' \
            ':(exclude)tools/guide-index.py' ':(exclude)tools/guide_headings.py' \
            ':(exclude)tests/guide-layout.cjs' ':(exclude)tools/perf_history.py' \
            ':(exclude)perf-history/*' &&
            git diff --quiet --no-renames "$base" HEAD -- $examples; then
            echo docs
            exit
        fi
    fi
fi
echo regular
