(shen.x.namespace shen0.expansion
  (use shen0 => core)
  (export expand-all)
  (use shen-jit)
  (externals [host-macros forms *macros* shen.macros namespace export import shen.x.namespace])

\\ Only a declared host file can add expanders. Compile ordinary hosted
\\ definitions with the kernel macros and restore the caller on either exit.
(define definition
  [define F | Body] -> (do (eval [define F | Body]) F) where (core.name? F)
  Form -> (error "expected a hosted define, got ~S" Form))

(define bind-macros
  [] _ _ Table -> Table
  [[Key F] | More] Names Public Table ->
    (let Found (assoc F Public)
      (cases (cons? (assoc Key Table)) (error "duplicate host macro ~A" Key)
             (or (= Found []) (not (element? (tl Found) Names))) (error "missing host expander ~A" F)
             (not (= (arity (tl Found)) 1)) (error "expected unary host expander ~A" F)
             true (bind-macros More Names Public [[Key (shen-jit.function (tl Found))] | Table])))
    where (and (core.name? Key) (core.name? F))
  [Key | More] Names Public Table -> (bind-macros [[Key Key] | More] Names Public Table)
    where (core.name? Key)
  [Entry | _] _ _ _ -> (error "invalid host macro binding ~S" Entry))

(define read-expander
  [[shen.x.namespace M | Body]] Keys Table ->
    (let Defs (shen.x.namespaces.expand [shen.x.namespace M | Body])
         Names (map (function definition) Defs)
      (bind-macros Keys Names (shen.x.namespaces.interface M) Table))
  _ _ _ -> (error "expected one shen.x.namespace of hosted definitions"))

(define collect
  [] Table -> Table
  [[Site [namespace M | Body]] | Rest] Table ->
    (collect Rest (collect (core.modules.nested Site Body) Table))
  [[Site [host-macros File Key | More]] | Rest] Table ->
    (let Next (trap-error
                (read-expander (read-from-string-unprocessed (read-file-as-string File)) [Key | More] Table)
                (/. E (error "~S: ~S: ~A" (core.site Site) File (error-to-string E))))
      (collect Rest Next))
    where (string? File)
  [[Site [host-macros | _]] | _] _ -> (error "~S: invalid host-macros declaration" (core.site Site))
  [_ | Rest] Table -> (collect Rest Table))

(define expand
  [K | Args] Table Depth ->
    (let Hit (assoc K Table)
      (cases (= Hit []) [K | (map (/. A (expand A Table Depth)) Args)]
             (= Depth 64) (error "recursive host macro ~A" K)
             true (let Expand (nth 2 Hit)
                    (expand (Expand [K | Args]) Table (+ Depth 1)))))
    where (symbol? K)
  X Table Depth -> (map (/. A (expand A Table Depth)) X) where (cons? X)
  X _ _ -> X)

\\ A changed tree has no one-to-one correspondence with the reader's
\\ child offsets. Attribute generated declarations to the invocation.
(define form
  _ [_ [host-macros | _]] -> []
  _ [Site [K | Args]] -> [[Site [K | Args]]] where (element? K [import export])
  Table [Site [namespace M | Body]] ->
    (let Pairs (core.modules.nested Site Body)
         Out (mapcan (form Table) Pairs)
         Fields (map (/. Pair (nth 2 Pair)) Out)
      [[(if (= Fields Body) Site (core.site Site)) [namespace M | Fields]]])
  Table [Site Form] ->
    (let Out (trap-error (expand Form Table 0)
                         (/. E (error "~S: ~A" (core.site Site) (error-to-string E))))
      (cases (= Out Form) [[Site Form]]
             (and (cons? Out) (= (hd Out) forms)) (map (/. F [(core.site Site) F]) (tl Out))
             true [[(core.site Site) Out]])))

(define declared?
  [] -> false
  [[_ [host-macros | _]] | _] -> true
  [[Site [namespace M | Body]] | More] ->
    (or (declared? (core.modules.nested Site Body)) (declared? More))
  [_ | More] -> (declared? More))

(define expand-all
  Source ->
    (let Old (value *macros*)
         _ (set *macros* [[shen.macros | (shen-jit.function shen.macros)]])
         Result (trap-error
                   (let Table (collect Source [])
                     (mapcan (form Table) Source))
                   (/. E (do (set *macros* Old) (simple-error (error-to-string E)))))
         _ (set *macros* Old)
      Result)
    where (declared? Source)
  Source -> Source))
