#!/bin/sh
# Compare the same prepared program with and without runtime replanning.
# Usage: sh tests/bench/datalog-closed.sh build/shen-jit
set -eu
shen=$1
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT
if command -v cygpath > /dev/null; then dir=$(cygpath -m "$dir"); fi
cp tests/bench/datalog.shen tests/bench/datalog-orders.shen "$dir/"
cat > "$dir/orders.shenmod" <<'END'
(shen.module (version 1) (name orders) (requires datalog) (main orders.main)
  (sources tc- "datalog.shen" "datalog-orders.shen" "orders.shen"))
END

compare() {
    label=$1 rules=$2 facts=$3 rel=$4
    cat > "$dir/orders.shen" <<END
(datalog.define orders.program (do.$rules))
(datalog.prepare-program orders.program)

(define orders.time
  Facts -> (db.seconds (freeze (datalog.run orders.program Facts))))

(define orders.write
  [] -> true
  [Row | Rest] -> (do (output "~S~%" Row) (orders.write Rest)))

(define orders.main
  -> (let Facts (do.$facts)
          First (orders.time Facts)
          Times (map (/. I (db.ms (fst (orders.time Facts)))) [1 2 3 4 5])
          Rows (datalog.sorted (snd First) $rel)
       (do (output "$label ~A ~A ~S~%" (length Rows) (db.ms (fst First)) Times)
           (orders.write Rows))))
END
    for mode in regular closed; do
        set --
        if [ "$mode" = closed ]; then set -- --closed; fi
        "$shen" build "$dir/orders.shenmod" "$@" -o "$dir/$mode"
        "$dir/$mode" > "$dir/$mode.out"
        printf '%-8s ' "$mode"
        head -1 "$dir/$mode.out"
        tail -n +2 "$dir/$mode.out" > "$dir/$mode.rows"
        awk 'NR == 1 { n = $2 } END { exit !(n > 0 && NR == n + 1) }' "$dir/$mode.out"
    done
    cmp "$dir/regular.rows" "$dir/closed.rows"
}
echo 'mode     workload rows first-ms [five warm runs in ms]'
compare chain-a chain-a chain-facts out
compare chain-b chain-b chain-facts out
# Same rule, with the tiny input at an endpoint instead of in the middle.
compare chain-leaf chain-b leaf-facts out
compare small-b points-to-b small vpt
compare small-c points-to-c small vpt
compare large-b points-to-b large vpt
