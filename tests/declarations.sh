#!/bin/sh
# Check prior-type warnings with user-defined typing rules.
set -eu
shen=$1
work=$(mktemp -d)
trap 'status=$?; if [ "$status" -ne 0 ]; then cat "$work"/out; fi; rm -rf "$work"' EXIT
if command -v cygpath > /dev/null; then work=$(cygpath -m "$work"); fi

"$shen" eval -l tests/declarations.shen > "$work/out" 2>&1
grep -qx 'declaration checks passed' "$work/out"
awk '/^warning: changing the type of / { print $6 }' "$work/out" > "$work/warnings"
printf '%s\n' decl.target decl.visible decl.also-visible | diff - "$work/warnings"

# Ordinary application can type the bare operator fn, then its argument as
# a symbol. No rule in this scope names the function being declared.
"$shen" eval -e '(define decl.indirect X -> X)' \
    -e '(datatype decl.operator ____ fn : (symbol --> (number --> number));)' \
    -e '(declare decl.indirect [string --> string])' > "$work/out" 2>&1
grep -qx 'warning: changing the type of decl.indirect may create errors' "$work/out"

# If a second widening consumes the type reached from symbol, its result
# can give bare fn an arrow type (B unifies with --> in the kernel query).
"$shen" eval -e '(define decl.chained X -> X)' \
    -e '(datatype decl.calls X : symbol; ____ X : decl.op;
                             X : decl.op; ____ X : (symbol B (number --> number));)' \
    -e '(declare decl.chained [string --> string])' > "$work/out" 2>&1
grep -qx 'warning: changing the type of decl.chained may create errors' "$work/out"

# A cycle has no base proof, but the kernel can exhaust its inference budget.
"$shen" eval -e '(define decl.cyclic X -> X)' \
    -e '(datatype decl.cycle X : decl.a; ____ X : decl.b; X : decl.b; ____ X : decl.a;)' \
    -e '(maxinferences 2000)' \
    -e '(trap-error (declare decl.cyclic [string --> string]) (/. E (output "~A~%" (error-to-string E))))' \
    > "$work/out" 2>&1
grep -qx 'maximum inferences exceeded' "$work/out"

# The parsed guard excludes fn, but a macro can change the predicate actually installed.
"$shen" eval -e '(define decl.macro-target X -> X)' \
    -e '(defmacro decl.rewrite [when [number? X] | Rest] -> [when true | Rest])' \
    -e '(datatype decl.rewritten if (number? X) ____ X : number;)' \
    -e '(undefmacro decl.rewrite)' -e '(declare decl.macro-target [string --> string])' > "$work/out" 2>&1
grep -qx 'warning: changing the type of decl.macro-target may create errors' "$work/out"

# The file and limit belong to the failed check, even after another file
# has loaded and before module loading restores the caller's lower limit.
echo '(define decl.inner {number --> number} X -> X)' > "$work/inner.shen"
cat > "$work/client.shen" <<EOF
(load "$work/inner.shen")
(define decl.bad {(result.t (string * number)) --> boolean}
  (:result.ok X) -> (and (> X 0) (> X 1) (> X 2) (> X 3) (> X 4) (> X 5) (> "bad" 1))
  (:result.err _) -> false)
EOF
cat > "$work/client.shenmod" <<'EOF'
(shen.module (version 1) (name client) (requires result)
  (extension shen-jit (maxinferences 20000)) (sources tc+ "client.shen"))
EOF

check_limit() {
    limit=$1
    shift
    if "$shen" eval "$@" > "$work/out" 2>&1; then exit 1; fi
    grep -Fq "maximum inferences exceeded while checking decl.bad in $work/client.shen (limit $limit)" "$work/out"
}
check_limit 1000000 -m result -e '(tc +)' -l "$work/client.shen"
check_limit 20000 -e '(maxinferences 15000)' -m "$work/client.shenmod"

# After a failed load, checking the same definition in the REPL has no file.
{
    printf '(tc +)\n(load "%s/client.shen")\n' "$work"
    tail -n +2 "$work/client.shen" | tr '\n' ' '
    echo
} | "$shen" eval -m result --repl > "$work/out" 2>&1
grep -Fq 'maximum inferences exceeded while checking decl.bad (limit 1000000)' "$work/out"

# A check that a checked file's form runs as it evaluates is not that file's:
# here an unchecked load in it checks a definition read from a string.
cat > "$work/dynamic.shen" <<'EOF'
(datatype decl.loop X : decl.loop; ____ X : decl.loop;)
(shen.work-through (read-from-string-unprocessed "(define decl.dyn {number --> decl.loop} X -> X)"))
EOF
printf '(define decl.outer {number --> number} X -> X)\n(tc -)\n(load "%s/dynamic.shen")\n' "$work" > "$work/outer.shen"
if "$shen" eval -e '(maxinferences 2000)' -e '(tc +)' -l "$work/outer.shen" > "$work/out" 2>&1; then exit 1; fi
grep -Fq 'maximum inferences exceeded while checking decl.dyn (limit 2000)' "$work/out"

# Ordinary errors still identify the rule. Errors from running a checked
# form are not diagnostics from the checker, even with the same text.
echo '(define decl.bad {number --> number} X -> "bad")' > "$work/client.shen"
if "$shen" eval -m "$work/client.shenmod" > "$work/out" 2>&1; then exit 1; fi
grep -q 'type error in rule 1 of decl.bad' "$work/out"
echo '(simple-error "maximum inferences exceeded")' > "$work/client.shen"
if "$shen" eval -m "$work/client.shenmod" > "$work/out" 2>&1; then exit 1; fi
grep -q 'maximum inferences exceeded$' "$work/out"
