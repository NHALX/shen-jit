(shen.x.namespace shen0
  (use shen-jit)
  (use shen0.lower => lower)
  (externals [r-save c-entry functions i32 linux main reachable root skip startup sys.restorer unreachable])

\\ clone enters sys.worker outside the IR. The restorer is synthesized
\\ by the emitter whenever sys.sample exists.
(define program-calls
  [return i32 _] -> [[main] [[main]]]
  [_ Ds [_ _ Slots]] -> (call-info Ds Slots))

\\ A definition and its outgoing edges have the same key. When
\\ pruning, omit dead callers from the inlining report as well.
(define live-rows
  Rows Live -> (mapcan (/. Row (if (element? (hd Row) Live) [Row] [])) Rows))

(define prune
  [Kind Ds Layout] Live -> [Kind (live-rows Ds Live) Layout]
    where (element? Kind [functions linux])
  Constant _ -> Constant)

\\ Walk backwards through both lists. Literals belong to the function
\\ containing their reference. The synthetic restorer is emitted last
\\ but prepended to the patch table.
(define descending
  [[sys.restorer At] | Rest] -> [[sys.restorer At] | (reverse Rest)]
  Starts -> (reverse Starts))

(define spans
  [] [] _ _ Rows -> Rows
  [[F At] | Rest] [[Ref S] | More] End N Rows ->
    (spans [[F At] | Rest] More End (+ N (shen-jit.bytes-length S)) Rows)
    where (>= Ref At)
  [[F At] | Rest] Strings End N Rows ->
    (spans Rest Strings At 0 [[F At (- End At) N] | Rows]))

(define report-key
  [r-save _ _] -> [startup]
  [c-entry F _] -> F
  F -> F)

(define report-rows
  [] _ _ Code Lit -> (output "unreachable code ~A literals ~A~%" Code Lit)
  [[F At Bytes N] | Rest] Roots Live Code Lit ->
    (let Key (report-key F)
         Mark (cases (element? Key Roots) root (element? Key Live) reachable true unreachable)
         _ (output "body ~A ~A ~A ~A ~S~%" At Bytes N Mark F)
      (if (= Mark unreachable)
          (report-rows Rest Roots Live (+ Code Bytes) (+ Lit N))
          (report-rows Rest Roots Live Code Lit))))

(define bodies
  _ [] C -> (report-rows [[main 0 (position C) 0]] [main] [] 0 0)
  [Roots Live] Starts C ->
    (let Order (append (descending Starts) [[[startup] 0]])
         Rows (spans Order (code.literals C) (position C) 0 [])
      (report-rows Rows [[startup] | Roots] Live 0 0)))

(define report
  Machine C Analysis Starts Image [File Mem Slots] ->
    (let Size (shen-jit.bytes-length Image)
         Code (position C)
         Lit (literal-size C)
         Budget (+ Code Lit)
         Header (cases (= Machine 34404) 4096
                       (cons? (code.imports C)) 544
                       (= Slots []) 176
                       true 288)
         Pad (- Size (+ Header Budget File))
         Label (if (cons? (code.imports C)) "linkage+padding" "padding")
         _ (output "file ~A headers ~A code ~A literals ~A ~A ~A initialized ~A zero-fill ~A~%"
                   Size Header Code Lit Label Pad File (- Mem File))
         _ (output "budget ~A remaining ~A~%" Budget (- (code-space C) Lit))
      (bodies Analysis Starts C)))

\\ Byte spans belong to emitted bodies. Attribute each eliminated
\\ function to its immediate caller, even in a chain of expansions.
(define inlined
  [Caller | Callees] Starts ->
    (map (/. F (if (= [] (assoc F Starts))
                   (output "inlined ~S into ~S~%" F Caller)
                   skip))
         Callees))

(define reachable-program
  Checked ->
    (let Calls (program-calls Checked)
      (prune Checked (reachable-bodies (hd Calls) (nth 2 Calls) []))))

(define finish
  Machine Align C Checked Report Prune ->
    (let Calls (program-calls Checked)
         Roots (hd Calls)
         Graph (nth 2 Calls)
         Live (reachable-bodies Roots Graph [])
         Selected (if Prune (prune Checked Live) Checked)
         Starts (lower.emit-selected C Selected Roots)
         Image (elf Machine Align C)
         _ (if Report
               (do (report Machine C [Roots Live] Starts Image (code.layout C))
                   (map (/. Row (inlined Row Starts)) (if Prune (live-rows Graph Live) Graph)))
               skip)
      Image)))
