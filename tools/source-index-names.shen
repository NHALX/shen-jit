\\ Static environments for source-index. Read descriptors as data, without
\\ loading the modules, publishing interfaces or evaluating externals.
(shen.x.namespace source-index
  (use shen-jit.module => descriptor)
  (use shen.x.namespaces => ns)
  (use treesitter => ts)
  (use shen-jit)
  (import struct defstruct)
  (externals [object null numbers fx= requires use => import export shadow externals
              read-from-string-unprocessed])

(define lookup
  D Key -> (let P (shen-jit.dict-find D Key) (if (cons? P) (tl P) [])))

(define push
  D K V -> (shen.dict-> D K [V | (lookup D K)]))

\\ A module can see itself and the transitive closure of its requires.
\\ Loose files have no owner and share one search space.
(defstruct source-unit path owner visible)

(define visit
  _ Done _ Name -> [] where (cons? (lookup Done Name))
  Paths Done Stack Name ->
    (let Found (lookup Paths Name)
         Path (if (empty? Found) (descriptor.descriptor-path Name) Found)
      (visit-path Paths Done Stack Path [Name])))

(define reachable
  _ [] -> []
  Done [N | More] -> (union (lookup Done N) (reachable Done More)))

(define visit-path
  Paths Done Stack Path Expected ->
    (let Fields (descriptor.descriptor Path)
         Name (descriptor.the-name Fields Path Expected)
      (cond ((element? Name Stack) (error "source-index: cyclic dependency at ~A" Path))
            ((cons? (lookup Done Name)) [])
            (true
              (let Needs (descriptor.optional requires Fields)
                   Before (mapcan (visit Paths Done [Name | Stack]) Needs)
                   Visible [Name | (reachable Done Needs)]
                   _ (shen.dict-> Done Name Visible)
                (append Before (map (/. F (:source-unit path <- (tl F) owner <- Name visible <- Visible))
                                    (descriptor.sources-of Fields Path))))))))

(define register-path
  Paths File -> (let Name (descriptor.the-name (descriptor.descriptor File) File [])
                     Old (lookup Paths Name)
                  (if (or (empty? Old) (= Old File)) (shen.dict-> Paths Name File)
                      (error "source-index: two descriptors for ~A" Name)))
                where (descriptor.shenmod? File)
  _ _ -> true)

(define units
  Files -> (let Paths (shen.dict 64) Done (shen.dict 64)
                _ (shen.for-each (register-path Paths) Files)
             (mapcan (/. P (if (descriptor.shenmod? P) (visit-path Paths Done [] P [])
                                [(:source-unit path <- P owner <- [] visible <- [])])) Files)))

(define visible?
  U Owner -> (if (empty? (source-unit.owner U)) (empty? Owner) (element? Owner (source-unit.visible U))))

(define parts
  T I -> (mapcan (/. J (if (and (ts.named? T J) (not (ts.extra? T J))) [J] []))
                 (ts.children T I)))

(define atom-text
  T I -> (if (= "symbol" (ts.kind T I)) (ts.text T I) ""))

(define raw
  T I -> (hd (read-from-string-unprocessed (ts.text T I))))

\\ An empty list cannot be an external symbol. Keep it as a marker for
\\ computed lists, even when a literal prefix was present.
(define literal
  [] -> []
  [cons X Xs] -> [X | (literal Xs)] where (symbol? X)
  _ -> [[]])

(define directives
  T [I | Rest] -> [(raw T I) | (directives T Rest)]
    where (and (= "list" (ts.kind T I)) (cons? (parts T I))
               (element? (atom-text T (hd (parts T I))) ["use" "import" "export" "shadow" "externals"]))
  _ _ -> [])

(defstruct env file scope owner uses imports outside)

\\ Imports retain the public member until all blocks have been visited.
(define header
  U Scope N [[use O] | Rest] Uses Imports Ext Exports ->
    (header U Scope N Rest (ns.add-use O O Uses) Imports Ext Exports)
  U Scope N [[use O => A] | Rest] Uses Imports Ext Exports ->
    (header U Scope N Rest (ns.add-use O A Uses) Imports Ext Exports)
  U Scope N [[import O | Names] | Rest] Uses Imports Ext Exports ->
    (let New (map (/. P [(tl P) O (hd P)]) (ns.renames Names))
      (header U Scope N Rest Uses (ns.add-imports New Imports) Ext Exports))
  U Scope N [[shadow | Names] | Rest] Uses Imports Ext Exports ->
    (header U Scope N Rest Uses (ns.add-imports (ns.shadows N Names) Imports) Ext Exports)
  U Scope N [[externals Names] | Rest] Uses Imports Ext Exports ->
    (header U Scope N Rest Uses Imports (append (literal Names) Ext) Exports)
  U Scope N [[export | Names] | Rest] Uses Imports Ext Exports ->
    (header U Scope N Rest Uses Imports Ext (append (ns.renames Names) Exports))
  U Scope N [] Uses Imports Ext Exports ->
    (let E (:env file <- U scope <- Scope owner <- N uses <- Uses imports <- Imports outside <- Ext)
         _ (if (empty? Exports) true (push (value *interfaces*) N [E Exports]))
      E)
  U _ _ _ _ _ _ _ -> (error "source-index: invalid namespace header in ~A" (source-unit.path U)))

(define inner
  Outer T I Kind ->
    (let Name (ts.text T (ts.child-by-field T I "name"))
         Scope [[object ["kind" Kind] ["name" Name]] | (env.scope Outer)]
         U (env.file Outer)
      (if (= Kind "namespace")
          (header U Scope Name (directives T (tl (parts T I))) [] [] [] [])
          (:env file <- U scope <- Scope owner <- (if (= Name "null") "" Name)
                uses <- [] imports <- [] outside <- (literal (raw T (ts.child-by-field T I "exports")))))))

(define member-name
  U Owner Member Seen ->
    (let Key [Owner Member]
         Blocks (mapcan (/. B (if (visible? U (source-unit.owner (env.file (hd B)))) [B] []))
                        (lookup (value *interfaces*) (str Owner)))
      (cond ((empty? Blocks) (shen.intern-in-package (str Owner) Member))
            ((element? Key Seen) [])
            (true (let Names (mapcan (/. B (exported Member B [Key | Seen])) Blocks)
                    (if (and (cons? Names) (empty? (remove (hd Names) Names))) (hd Names) []))))))

(define exported
  Member [E Pairs] Seen ->
    (mapcan (/. P (if (= Member (tl P)) [(resolve E (hd P) [] Seen)] [])) Pairs))

\\ numbers is loaded by the indexer's own dependencies. Its extra system
\\ names should not leak into unrelated descriptor-based programs.
(define internal-name?
  X N U -> (or (shen.internal? X N [])
               (and (not (empty? (source-unit.owner U)))
                    (not (element? numbers (source-unit.visible U)))
                    (shen.sysfunc? X) (or (= X fx=) (element? X (external numbers))))))

(define imported
  U [Owner Name] Seen -> (member-name U Owner Name Seen)
  _ Symbol _ -> Symbol)

(define resolve
  E X Extra Seen ->
    (let N (env.owner E) U (env.file E) Imp (assoc X (env.imports E))
      (cond ((= N "") X)
            ((or (element? [] Extra) (element? [] (env.outside E))) [])
            ((or (element? X Extra) (element? X (env.outside E))) X)
            ((cons? Imp) (imported U (tl Imp) Seen))
            ((internal-name? X N U)
             (let Use (ns.use-name X (env.uses E))
               (if (cons? Use)
                   (member-name U (hd (tl Use)) (intern (tl (tl Use))) Seen)
                   (shen.intern-in-package N X))))
            (true X))))

\\ Search by an exported spelling as well as by the canonical name.
\\ Resolve aliases in the exporting block, before collecting callers.
(define query-names
  [] -> []
  Query -> [Query | (mapcan (aliases Query) (shen.dict-keys (value *interfaces*)))])

(define aliases
  Query Owner -> (let Member (ns.member-after Owner Query)
                   (if (string? Member)
                       (mapcan (/. B (let Q (member-name (env.file (hd B)) (intern Owner) (intern Member) [])
                                       (if (empty? Q) [] [(str Q)])))
                               (lookup (value *interfaces*) Owner)) [])))

(define qualified
  E Word Ext -> (let Q (resolve E (intern Word) Ext []) (if (empty? Q) null (str Q))))

)
