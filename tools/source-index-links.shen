\\ Only inspect the expression slots of written function rules. Keep the
\\ spelling and coordinates until we have seen all interfaces and definitions.
(shen.x.namespace source-index
  (use treesitter => ts)
  (use json)
  (import struct defstruct)
  (use shen.x.namespaces => ns)
  (externals [object null layout])

(define position
  T I -> (let P (ts.start-point T I)
           [["line" (+ 1 (hd P))] ["column" (+ 1 (hd (tl P)))]
            ["start" (ts.start-byte T I)] ["end" (ts.end-byte T I)]]))

(define sites
  T E Ext Nodes -> (mapcan (expression T E Ext) Nodes))

(define expression
  T E Ext I -> (application T E Ext (parts T I)) where (= "list" (ts.kind T I))
  T E Ext I -> (sites T E Ext (parts T I)) where (element? (ts.kind T I) ["abstraction" "bracket_list"])
  _ _ _ _ -> [])

(define site
  T Ext I Kind -> [[(ts.text T I) Kind Ext (position T I)]])

(define application
  _ _ _ [] -> []
  T E Ext [H | Args] ->
    (let S (atom-text T H)
      (cond ((= S "") (sites T E Ext [H | Args]))
            ((= ":" (pos S 0)) (sites T E Ext Args))
            ((element? S ["if" "let" "lambda" "cases" "do" "and" "or" "freeze" "trap-error"])
             (sites T E Ext Args))
            (true (special T E Ext H S Args)))))

\\ A write-layout field is (label expression). A label like length is
\\ not a call to the kernel's length. Only apply this to layout imports.
(define layout-form
  E S Ext ->
    (let X (intern S) Pair (assoc X (env.imports E))
      (cond ((or (element? X Ext) (element? X (env.outside E))) "")
            ((cons? Pair) (layout-member (tl Pair)))
            (true (layout-use (ns.use-name X (env.uses E)))))))

(define layout-member
  [layout Name] -> (str Name)
  _ -> "")

(define layout-use
  [_ layout | Member] -> Member
  _ -> "")

(define special
  _ _ _ _ "protect" _ -> []
  T E Ext _ "with-externals" [Names Body] ->
    (expression T E (append (literal (raw T Names)) Ext) Body)
  T E Ext _ "cond" Arms -> (mapcan (/. A (sites T E Ext (parts T A))) Arms)
  T E Ext _ "type" [X | _] -> (expression T E Ext X)
  T E Ext _ Op [X] -> (if (= "" (atom-text T X)) (expression T E Ext X) (site T Ext X "function"))
                       where (element? Op ["fn" "function"])
  T E Ext _ Op [_ B I | Fields] ->
    (append (sites T E Ext [B I]) (mapcan (/. F (field-value T E Ext (parts T F))) Fields))
    where (= (layout-form E Op Ext) "write-layout")
  T E Ext _ Op _ -> [] where (= (layout-form E Op Ext) "flag-bits")
  T E Ext H _ Args -> (append (site T Ext H "call") (sites T E Ext Args)))

(define field-value
  T E Ext [_ V] -> (expression T E Ext V)
  _ _ _ _ -> [])

(define rule-sites
  T E I -> (mapcan (/. J (if (element? (ts.field T J) ["result" "guard"])
                              (expression T E [] J) []))
                   (ts.children T I)))

(defstruct entry context kind spelling location signature rules sites)

(define module-name
  U -> (if (empty? (source-unit.owner U)) null (str (source-unit.owner U))))

(define summary
  D Q -> (let U (env.file (entry.context D))
           [object ["file" (source-unit.path U)] ["module" (module-name U)]
                   ["name" (entry.spelling D)] ["qualified" Q] | (entry.location D)]))

(define emit
  Row -> (output "~A~%" (json.stringify Row [])))

(define record-definition
  D -> (let E (entry.context D) Q (qualified E (entry.spelling D) [])
         (if (and (not (= Q null)) (= "define" (entry.kind D)))
             (push (value *targets*) Q [(source-unit.owner (env.file E)) (summary D Q)]) [])))

(define candidates
  U Q -> (mapcan (/. P (if (visible? U (hd P)) (tl P) []))
                 (reverse (lookup (value *targets*) Q))))

(define status
  _ true _ -> "dynamic"
  null _ _ -> "unknown"
  Q _ [] -> (if (shen.sysfunc? (intern Q)) "system" "unresolved")
  _ _ [_] -> "candidate"
  _ _ _ -> "ambiguous")

(define references
  _ _ _ _ [] -> true
  E Caller Mode Query [[Word Kind Extra Pos] | Rest] ->
    (let Dynamic (variable? (intern Word))
         Q (if Dynamic null (qualified E Word Extra))
      (if (and (or (= Query []) (element? Q Query)) (or (not (= Mode "--callers")) (= Kind "call")))
          (let Matches (if (= Q null) [] (candidates (env.file E) Q))
               _ (emit [object ["caller" Caller] ["kind" Kind] ["written" Word] ["qualified" Q]
                               ["status" (status Q Dynamic Matches)] ["candidates" Matches] | Pos])
            (if (= Mode "--callers") true (references E Caller Mode Query Rest)))
          (references E Caller Mode Query Rest))))

(define report
  Mode Query D ->
    (let E (entry.context D)
         Q (qualified E (entry.spelling D) [])
         Info (summary D Q)
      (if (= Mode "--definition")
          (if (or (= Query []) (element? Q Query))
              (emit (append Info [["scope" (reverse (env.scope E))] ["kind" (entry.kind D)]
                                  ["signature" (entry.signature D)] ["rules" (entry.rules D)]])) [])
          (references E Info Mode Query (entry.sites D)))))
)
