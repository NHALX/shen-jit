\\ make source-index, then shen-jit script tools/source-index.shenmod FILE...
\\ JSON Lines for written definitions and references. Never load or expand the source.

(shen.x.namespace source-index
  (use treesitter => ts)
  (use io)
  (use bytes)
  (use shen-jit)
  (import result ok err)
  (externals [*argv* object null input-limit node-limit timeout])

(define parsed
  _ (:ok X) -> X
  Path (:err E) -> (error "~A: ~A" Path (ts.error-message E)))

(define input-bytes
  _ (:ok Bytes) -> Bytes
  Path (:err E) -> (error "~A: ~A" Path (io.error-message E)))

(define field-text
  T I Field -> (let J (ts.child-by-field T I Field)
                 (if (= 0 J) null (ts.text T J))))

\\ Keep a short first line from the same snapshot as the coordinates.
\\ The trace reader never needs to open paths named in the index.
(define excerpt
  S -> (let End (bytes.find S 0 (shen-jit.bytes-length S) 10)
            N (bytes.find S 0 End 13)
         (if (<= N 120) (shen-jit.bytes->string S 0 N)
             (cn (shen-jit.bytes->string S 0 (boundary S 120)) "..."))))

(define boundary
  S I -> (boundary S (- I 1)) where (and (> I 0) (>= (shen-jit.u8 S I) 128) (< (shen-jit.u8 S I) 192))
  _ I -> I)

(define collect
  T E I Links ->
    (let Kind (field-text T I "keyword")
         Rules (mapcan (/. J (if (= "rule" (ts.kind T J)) [J] [])) (ts.children T I))
      [(:entry context <- E kind <- Kind spelling <- (field-text T I "name")
               location <- (if (value *excerpts*)
                              [["excerpt" (excerpt (ts.text T I))] | (position T I)]
                              (position T I))
               signature <- (if Links null (field-text T I "signature"))
               rules <- (if Links [] (map (/. J [object | (position T J)]) Rules))
               sites <- (if (and Links (= Kind "define")) (mapcan (rule-sites T E) Rules) []))]))

\\ Descend through containers only. A definition-shaped list inside a macro is data.
(define walk
  T E Links I ->
    (let Kind (ts.kind T I)
      (cond ((element? Kind ["namespace" "package"])
             (mapcan (walk T (inner E T I Kind) Links) (parts T I)))
            ((element? Kind ["function_definition" "macro_definition" "datatype_definition"
                             "prolog_definition" "yacc_definition"])
             (collect T E I Links))
            (true []))))

(define syntax-failure
  Path T I -> (let P (ts.start-point T I)
                (error "~A:~A:~A: syntax error" Path (+ 1 (hd P)) (+ 1 (hd (tl P)))))
              where (or (ts.node-error? T I) (ts.missing? T I))
  Path T I -> (syntax-failure Path T (+ I 1)))

(define index-file
  Language Links U ->
    (let Path (source-unit.path U)
         Input (input-bytes Path (io.read-file Path 16777216))
         T (parsed Path (ts.parse Language Input [[input-limit 16777216] [node-limit 4194304] [timeout 60000]]))
         Root (ts.root T)
      (if (ts.has-error? T Root)
          (syntax-failure Path T Root)
          (mapcan (walk T (header U [] "" [] [] [] [] []) Links) (parts T Root)))))

(define usage
  -> (error "usage: source-index [--excerpts | --definition NAME | --xref | --references NAME | --callers NAME] FILE ..."))

(define index-program
  _ _ [] -> (usage)
  Mode Query Files ->
    (let Language (parsed "Shen grammar" (ts.load-language "Shen"
                     ["./build/tree-sitter-shen.so" "./build/tree-sitter-shen.dll"] "tree_sitter_shen"))
         _ (set *excerpts* (= Mode "--excerpts"))
         Links (element? Mode ["--xref" "--references" "--callers"])
         _ (set *interfaces* (shen.dict 128))
         _ (set *targets* (shen.dict 4096))
         Entries (mapcan (index-file Language Links) (units Files))
         _ (if Links (shen.for-each (fn record-definition) Entries) [])
      (shen.for-each (report (if Links Mode "--definition") (query-names Query)) Entries)))

(define main
  [Mode | Files] -> (index-program Mode [] Files) where (element? Mode ["--xref" "--excerpts"])
  [Mode Name | Files] -> (index-program Mode Name Files) where (element? Mode ["--definition" "--references" "--callers"])
  ["--" | Files] -> (index-program "--definition" [] Files)
  [(@s "-" _) | _] -> (usage)
  Files -> (index-program "--definition" [] Files))

(main (tl (value *argv*)))
)
