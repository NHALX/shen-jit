#!/bin/sh
# The dependency analyser, built as an executable and run on a fixture whose answers are written by
# hand, and on the kernel's KL, whose functions, by name, it must all find. Usage: test.sh SHEN_JIT [KLAMBDA_DIR] [--closed]
SHEN=$1
KLAMBDA=$2
mode=$3
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
if command -v cygpath > /dev/null; then dir=$(cygpath -m "$dir"); fi # a path Windows programs can open
here=$(dirname "$0")
"$SHEN" build "$here/depends.shenmod" ${mode:+"$mode"} -o "$dir/depends" < /dev/null > "$dir/build.log" 2>&1
if [ ! -x "$dir/depends" ]; then
    tail -5 "$dir/build.log"
    exit 1
fi
failed=0
check() { # label, expected, actual
    if [ "$2" != "$3" ]; then
        echo "FAIL depends $1:"
        echo "$3" | diff - "$2" | head -20
        failed=$((failed + 1))
    fi
}
cat > "$dir/package.shen" <<'EOF'
(package app [outside]
  (define start X -> (inside X))
  (define inside X -> (outside X)))
EOF
check package "app.start reaches 2 functions
  app.inside
  outside" "$("$dir/depends" --reach app.start "$dir/package.shen")"
cat > "$dir/namespace.shen" <<'EOF'
(shen.x.namespace app
  (define start X -> (inside X)))
EOF
check namespace "app.start reaches 1 functions
  app.inside" "$("$dir/depends" --reach app.start "$dir/namespace.shen")"
cat > "$dir/names.shen" <<'EOF'
(shen.x.namespace one (export actual => pub)
  (define actual X -> X))
(shen.x.namespace two
  (use one => lib) (import one pub => alias) (externals [outside]) (shadow reverse)
  (define start X -> (do (alias X) (lib.pub X) (outside X) (reverse X)))
  (define reverse X -> (with-externals [extra] (extra X))))
EOF
check imports "two.start reaches 4 functions
  extra
  one.actual
  outside
  two.reverse" "$("$dir/depends" --reach two.start "$dir/names.shen")"
echo '(define demo X -> (cases (= X 1) (output "hello ~A" X) true (error "oops")))' > "$dir/macro.shen"
check macros "demo reaches 6 functions
  =
  cn
  pr
  shen.app
  simple-error
  stoutput" "$("$dir/depends" --reach demo "$dir/macro.shen")"
echo '(define wrap X -> (:result.ok X))' > "$dir/result.shen"
check constructor "wrap reaches 1 functions
  result.ok.%make" "$("$dir/depends" --reach wrap "$dir/result.shen")"
# A struct's field names, which a namespace protects, are not calls.
cat > "$dir/fields.shen" <<'EOF'
(shen.x.namespace t (use struct) (import struct defstruct)
  (defstruct sb (source : string))
  (define src (:sb source <- S ...) -> S _ -> []))
EOF
check fields "" "$("$dir/depends" --reach t.src "$dir/fields.shen" | grep protect)"
if [ "$mode" = --closed ]; then
    for form in '(package app (append [] []))' '(shen.x.namespace app (externals (append [] [])))'; do
        echo "$form" > "$dir/computed.shen"
        "$dir/depends" "$dir/computed.shen" > "$dir/err" 2>&1
        check "computed externals" "2 depends: computed externals need a regular build" "$? $(cat "$dir/err")"
    done
fi
cd "$here/fixture"
check report "3 files, 8 functions, 16 calls, 7 to 6 external functions
3 file dependencies, 2 files in cycles
  cycle: b.shen, c.kl
4 recursive functions
most called: b.step (2), b.stop (2), helper (2), c.alone (1), c.back (1)
from main: 6 live, 2 dead, 1 deepest at 3 calls
  dead: c.alone
  dead: unused" "$("$dir/depends" --root main a.shen b.shen c.kl)"
check reach "run reaches 6 functions
  -
  =
  >
  b.step
  b.stop
  c.back" "$("$dir/depends" --reach run a.shen b.shen c.kl)"
check why "main reaches b.stop, as
  main calls run
  run reaches b.stop, as
    run calls b.stop" "$("$dir/depends" --why main b.stop a.shen b.shen c.kl)"
check "why not" "c.alone does not reach main" "$("$dir/depends" --why c.alone main a.shen b.shen c.kl)"
check "self call" "c.alone reaches c.alone, as
  c.alone calls c.alone" "$("$dir/depends" --why c.alone c.alone c.kl)"
# Equal length paths, a cycle and a function named like the proof's target relation.
cat > "$dir/ties.kl" << 'EOF'
(defun alpha (X) (if X (left X) (right X)))
(defun beta (X) (if X (right X) (left X)))
(defun left (X) (if X (target X) (alpha X)))
(defun right (X) (if X (target X) (beta X)))
(defun target (X) (if X (left X) (right X)))
EOF
check "which path" "alpha reaches target, as
  alpha calls right
  right reaches target, as
    right calls target" "$("$dir/depends" --why alpha target --reach left --root beta "$dir/ties.kl")"
"$dir/depends" --root main --out "$dir" a.shen b.shen c.kl > "$dir/out.log" 2>&1
if ! grep -q 'this static build cannot load libraries' "$dir/out.log"; then # files need the FFI
    check out "c.alone
unused" "$(sort "$dir/dead.tsv")"
    check "file uses" "a.shen	b.shen
b.shen	c.kl
c.kl	b.shen" "$(sort "$dir/file-uses.tsv")"
    check "out failure" "2 depends: cannot write nowhere/at/all/defines.tsv" \
        "$("$dir/depends" --out nowhere/at/all a.shen > "$dir/err" 2>&1; echo $? $(cut -d: -f1,2 "$dir/err"))"
fi
"$dir/depends" --nope a.shen > "$dir/err" 2>&1
status=$?
check "bad option" "2 depends: unknown option --nope; usage: depends [--root F]... [--why F G] [--reach F] [--out DIR] FILE..." "$status $(cat "$dir/err")"
cd - > /dev/null
if [ -n "$KLAMBDA" ] && [ -d "$KLAMBDA" ]; then
    defuns=$(cat "$KLAMBDA"/*.kl | grep -o '(defun [^ ]*' | sort -u | wc -l | tr -d ' ')
    line=$("$dir/depends" "$KLAMBDA"/*.kl | head -1)
    case "$line" in
        *" files, $defuns functions,"*) ;;
        *) echo "FAIL depends kernel: $line, where the files have $defuns defuns"; failed=$((failed + 1)) ;;
    esac
fi
echo "depends${mode:+ $mode}: $failed failed"
[ "$failed" = 0 ]
