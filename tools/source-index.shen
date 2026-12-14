\\ make source-index, then shen-jit script tools/source-index.shenmod FILE...
\\ One JSON object per written definition. Never load or expand the source.

(shen.x.namespace source-index
  (use treesitter => ts)
  (use io)
  (use json)
  (import result ok err)
  (externals [*argv* object null input-limit node-limit timeout])

(define parsed
  _ (:ok X) -> X
  Path (:err E) -> (error "~A: ~A" Path (ts.error-message E)))

(define input-bytes
  _ (:ok Bytes) -> Bytes
  Path (:err E) -> (error "~A: ~A" Path (io.error-message E)))

(define position
  T I -> (let P (ts.start-point T I)
           [["line" (+ 1 (hd P))] ["column" (+ 1 (hd (tl P)))]
            ["start" (ts.start-byte T I)] ["end" (ts.end-byte T I)]]))

(define rules
  _ [] -> []
  T [I | Is] -> [[object | (position T I)] | (rules T Is)] where (= "rule" (ts.kind T I))
  T [_ | Is] -> (rules T Is))

(define field-text
  T I Field -> (let J (ts.child-by-field T I Field)
                 (if (= 0 J) null (ts.text T J))))

(define emit
  Path T I Scope ->
    (let Row [object ["file" Path] ["scope" (reverse Scope)]
                     ["kind" (field-text T I "keyword")] ["name" (field-text T I "name")]
                     ["signature" (field-text T I "signature")]
                     ["rules" (rules T (ts.children T I))] | (position T I)]
      (output "~A~%" (json.stringify Row []))))

\\ Descend through containers only. A definition-shaped list inside a macro is data.
(define walk
  Path T I Scope ->
    (let Kind (ts.kind T I)
      (cond ((element? Kind ["namespace" "package"])
             (let S [object ["kind" Kind] ["name" (field-text T I "name")]]
               (shen.for-each (/. J (walk Path T J [S | Scope])) (ts.children T I))))
            ((element? Kind ["function_definition" "macro_definition" "datatype_definition"
                             "prolog_definition" "yacc_definition"])
             (emit Path T I Scope))
            (true []))))

(define syntax-failure
  Path T I -> (let P (ts.start-point T I)
                (error "~A:~A:~A: syntax error" Path (+ 1 (hd P)) (+ 1 (hd (tl P)))))
              where (or (ts.node-error? T I) (ts.missing? T I))
  Path T I -> (syntax-failure Path T (+ I 1)))

(define index-file
  Language Path ->
    (let Input (input-bytes Path (io.read-file Path 16777216))
         T (parsed Path (ts.parse Language Input [[input-limit 16777216] [node-limit 4194304] [timeout 60000]]))
         Root (ts.root T)
      (if (ts.has-error? T Root)
          (syntax-failure Path T Root)
          (shen.for-each (/. I (walk Path T I [])) (ts.children T Root)))))

(define main
  [_ File | Files] ->
    (let Language (parsed "Shen grammar" (ts.load-language "Shen"
                     ["./build/tree-sitter-shen.so" "./build/tree-sitter-shen.dll"] "tree_sitter_shen"))
      (shen.for-each (index-file Language) [File | Files]))
  _ -> (error "usage: shen-jit script tools/source-index.shenmod FILE ..."))

(main (value *argv*))
)
