(set source-proof.reviewed
  [[shen-jit.module.load-source | 1780035907]
   [shen-jit.read-source | 1545217494]
   [shen-jit.forms | 1798149571]
   [shen-jit.read-atoms | 648816094]
   [shen-jit.quoted-token | 1341942096]
   [shen.process-sexprs | 1333322675]
   [shen.unpackage&macroexpand | 1129073210]
   [shen.process-applications | 999171939]
   [shen.process-cond-clauses | 1432858219]
   [shen.special-case | 563256910]
   [shen.process-after-type | 684157964]
   [shen.x.namespaces.expand | 139539620]
   [shen.x.namespaces.header | 1647468736]
   [shen.x.namespaces.qualify | 1650481807]
   [shen.x.namespaces.qualify-list | 1663106647]
   [macroexpand | 1807405433]
   [shen.check-eval-and-print | 1971538866]
   [shen.assumetypes | 953019565]
   [shen.unwind-types | 392220179]
   [shen.typecheck | 699385268]
   [shen.toplevel-forms | 648381625]
   [shen.system-S | 366524494]
   [shen.system-S-h | 1453000500]
   [shen.t* | 400738132]
   [shen.t*-rules | 1859861560]
   [shen.t*-rule | 1415482777]
   [shen.t*-rule-h | 1659520660]
   [shen.t*-correct | 2054380965]
   [shen.t*-integrity | 1602724520]
   [shen-jit.typecheck | 417243532]
   [shen.work-through | 795608829]
   [shen-jit.work-through | 1555566066]])

(set source-proof.functions
  [shen.typecheck shen.toplevel-forms shen.system-S shen.system-S-h shen.t* shen.t*-rules
   shen.t*-rule shen.t*-rule-h shen.t*-correct shen.t*-integrity])

\\ Index into the curried expression. Zero is a synthetic goal or retry.
\\ Keys are alpha-normalized expression operands. Review changes to the binding structure.
(set source-proof.edges
  [[shen.system-S "slot11" top]
   [shen.t*-correct "slot17" guard] [shen.t*-correct "(shen.curry slot1)" body]
   [shen.t*-integrity "slot12" pattern]
   [shen.system-S-h "(cons slot20 ())" 0]
   [shen.system-S-h "slot32" 2] [shen.system-S-h "slot37" 1] [shen.system-S-h "slot39" 2]
   [shen.system-S-h "slot46" 2] [shen.system-S-h "slot48" 3]
   [shen.system-S-h "slot67" 2] [shen.system-S-h "slot69" 3]
   [shen.system-S-h "slot95" 2] [shen.system-S-h "slot97" 3]
   [shen.system-S-h "slot116" 2] [shen.system-S-h "slot118" 3]
   [shen.system-S-h "slot134" 3] [shen.system-S-h "slot158" 3] [shen.system-S-h "slot162" 4]
   [shen.system-S-h "slot169" 2] [shen.system-S-h "slot190" 2] [shen.system-S-h "slot200" 3]
   [shen.system-S-h "slot206" 2] [shen.system-S-h "(cons value (cons slot206 ()))" 0]
   [shen.system-S-h "slot208" 3] [shen.system-S-h "slot1" 0]])


\\ Number binders by their position in the enclosing definition.
(define source-proof.bind
  X -> (let N (+ 1 (value source-proof.count))
          (do (set source-proof.count N) (shen.dict-> (value source-proof.names) X (concat slot N)))))

(define source-proof.normal
  [F X | More] -> (do (source-proof.bind X) [F (source-proof.normal X) | (map (fn source-proof.normal) More)])
                       where (element? F [let lambda])
  [X | Xs] -> (map (fn source-proof.normal) [X | Xs])
  X -> (let P (shen-jit.dict-find (value source-proof.names) X)
         (if (cons? P) (tl P) X)) where (symbol? X)
  X -> X)

(define source-proof.edge
  F X ->
    (let Key (make-string "~R" (source-proof.normal X))
         Edges (value source-proof.edges)
         Matches (mapcan (/. E (if (and (= F (hd E)) (= Key (nth 2 E))) [E] [])) Edges)
         Entry (if (= (length Matches) 1) (hd Matches)
                   (error "source compiler: review proof edge in ~A for ~A" F Key))
         _ (set source-proof.edges (remove Entry Edges))
         Edge (nth 3 Entry)
      (if (= Edge pattern) (intern "PatternIndex") Edge)))

(define source-proof.patch
  F [shen.system-S-h X A Hyp P Trail Level K] ->
    (let Child (source-proof.edge F X)
      [(study.renamed shen.system-S-h) (intern "Proof") Child |
        (map (source-proof.patch F) [X A Hyp P Trail Level K])])
  F [shen.t*-integrity | Args] ->
    (let Next (if (= F shen.t*-integrity) [+ (intern "PatternIndex") 1] 1)
      [(study.renamed shen.t*-integrity) (intern "Proof") Next | (map (source-proof.patch F) Args)])
  F [G | Args] -> [(study.renamed G) (intern "Proof") | (map (source-proof.patch F) Args)]
                  where (element? G (value source-proof.functions))
  F [X | Xs] -> (map (source-proof.patch F) [X | Xs])
  _ X -> X)

\\ The handwritten reader matches local names as well as shapes.
(define source-proof.guard
  [defun F Args Body] ->
    (let _ (set source-proof.names (shen.dict 256))
         _ (set source-proof.count 0)
         _ (shen.for-each (fn source-proof.bind) Args)
         Normal (source-proof.normal Body)
         Shape (if (element? F [shen-jit.read-source shen-jit.forms shen-jit.read-atoms shen-jit.quoted-token])
                   [Args Body] [(length Args) Normal])
         Digest (hash (make-string "~R" Shape) 2147483647)
      (if (element? [F | Digest] (value source-proof.reviewed)) []
          (error "Review changed checker structure in ~A (digest ~A)" F Digest))))

\\ Proof is lexical. In a frozen next premise it still denotes the
\\ enclosing goal, never the preceding sibling on the dynamic stack.
(define source-proof.instrument
  [defun F Args Body] ->
    (let P (intern "Proof") Parent (intern "Parent") Edge (intern "Edge")
         Name (study.renamed F)
         Code (source-proof.patch F Body)
      (cond ((= F shen.system-S-h)
             (let K (nth 7 Args) Success (intern "Success") R (intern "ProofResult")
               [defun Name [Parent Edge | Args]
                 [let P [source-type.node Parent Edge]
                   [let Success [freeze [do [address-> P 1 true] [thaw K]]]
                     [let R (subst Success K Code)
                       [if [<-address P 1] R
                         [do [source-type.miss Parent P (hd Args) (nth 2 Args)
                                               (nth 3 Args) (nth 4 Args)] R]]]]]]))
            ((= F shen.t*-integrity) [defun Name [P (intern "PatternIndex") | Args] Code])
            ((= F shen.t*-rule)
             [defun Name [P | Args] [do [source-type.rule P (nth 2 Args)] Code]])
            (true [defun Name [P | Args] Code]))))
