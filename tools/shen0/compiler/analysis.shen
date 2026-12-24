(shen.x.namespace shen0.flow
  (use shen0 => core)
  (use shen0.mac => mac)
  (use datalog)
  (export analyze)
  (externals [address blocked defdatalog direct edge effect entry fn-i32 forbidden functions
              i32 indirect install integer invoke literal live local-effect main pointer
              reachable relation root rule skip synthetic sys sys.restorer sys.sample
              sys.sigreturn target unreachable])

\\ Checked body IDs follow definition order. Keep the full specialization
\\ key outside Datalog. In particular, a callback name is not a call.
(defdatalog graph
  (relation entry [integer])
  (relation pointer [integer])
  (relation target [integer integer])
  (relation invoke [integer integer])
  (relation direct [integer integer])
  (relation local-effect [integer symbol])
  (relation forbidden [symbol])
  (relation root [integer])
  (relation edge [integer integer])
  (relation live [integer])
  (relation effect [integer symbol])
  (relation blocked [integer])
  (rule (root F) <-- (entry F))
  (rule (root F) <-- (pointer F))
  (rule (root F) <-- (target _ F))
  (rule (edge F G) <-- (direct F G))
  (rule (edge F G) <-- (invoke F Slot) (target Slot G))
  (rule (live F) <-- (root F))
  (rule (live G) <-- (live F) (edge F G))
  (rule (effect F Op) <-- (local-effect F Op))
  (rule (effect F Op) <-- (edge F G) (effect G Op))
  (rule (blocked F) <-- (effect F Op) (forbidden Op)))

\\ The offset identifies one static fn-i32 slot. Include installations
\\ anywhere, even unreachable ones, as in the conservative pruning walk.
(define initial
  Names [_ _ fn-i32 Offset F] -> [[target Offset (core.index-of F Names)]]
  _ _ -> [])

(define event-facts
  I Names [call F] -> [[direct I (core.index-of F Names)]]
  _ Names [address F] -> [[pointer (core.index-of F Names)]]
  I Names [install Offset F] -> [[target Offset (core.index-of F Names)] [local-effect I install]]
  I _ [indirect Offset] -> [[invoke I Offset] [local-effect I indirect]]
  I _ [sys Op] -> [[local-effect I sys] [local-effect I Op]]
  I _ [Op] -> [[local-effect I Op]])

(define body-facts
  Names [F _ Body] ->
    (let I (core.index-of F Names)
      (mapcan (/. E (event-facts I Names E)) (core.body-events Body))))

(define defs
  [return i32 N] -> [[[main [] [literal N]]] []]
  [_ Ds [_ _ Slots]] ->
    [(if (cons? (assoc sys.sample Ds))
         (append Ds [[sys.restorer [] [sys sys.sigreturn []]]])
         Ds)
     Slots])

(define facts
  Ds Slots Names ->
    (let Roots (core.entry-keys Ds)
         Entries (map (/. F [entry (core.index-of F Names)]) Roots)
         Bans (map (/. Op [forbidden Op]) (core.worker-bans))
         Initial (mapcan (/. S (initial Names S)) Slots)
         Bodies (mapcan (/. D (body-facts Names D)) Ds)
      (append Entries (append Bans (append Initial Bodies)))))

(define solve
  Checked ->
    (let Parts (defs Checked)
         Ds (hd Parts)
         Names (map (function hd) Ds)
         Db (datalog.run graph (facts Ds (nth 2 Parts) Names))
      [Names Db]))

\\ Point a specialization at its template declaration, with the actual
\\ callback in the key. The signal restorer has no source declaration.
(define site
  sys.restorer _ -> synthetic
  F Defs -> (core.site (nth 4 (assoc (core.source-name F) Defs))))

(define body
  I F Db Defs ->
    (let Mark (cases (datalog.holds? Db [root I]) root
                     (datalog.holds? Db [live I]) reachable
                     true unreachable)
      (output "body ~A ~A ~S ~S~%" I Mark F (site F Defs))))

(define report
  [Names Db] Defs ->
    (do (map (/. F (body (core.index-of F Names) F Db Defs)) Names)
        (map (/. R (map (/. Row (output "~A ~S~%" R Row)) (datalog.sorted Db R)))
             [entry pointer direct target invoke edge local-effect effect blocked])
        skip))

(define prepare
  "linux-arm64" Source Program Unsafe -> (core.prepare (core.read-input Source Program) 183 Unsafe)
  "linux-x86-64" Source Program Unsafe -> (core.prepare (core.read-input Source Program) 62 Unsafe)
  "windows-x86-64" Source Program Unsafe ->
    (do (core.load-module "windows.shenmod")
        (core.prepare (core.read-input Source Program) 34404 Unsafe))
  "macos-arm64" Source Program Unsafe ->
    (let Pair (mac.prepare (core.read-input Source Program) Unsafe)
         Checked (hd Pair)
         _ (if (= (hd Checked) functions) (mac.storage (nth 3 (nth 3 Checked))) skip)
      Pair)
  _ _ _ _ -> (error "expected linux-arm64, linux-x86-64, windows-x86-64 or macos-arm64"))

(define analyze
  [Option | Rest] Options ->
    (analyze Rest [Option | Options])
    where (and (element? Option ["--program" "--unsafe"])
               (not (element? Option Options)))
  [Target Source] Options ->
    (let Program (element? "--program" Options)
         Unsafe (element? "--unsafe" Options)
         Prepared (prepare Target Source Program Unsafe)
         Checked (hd Prepared)
         Declarations (nth 2 Prepared)
      (report (solve Checked) Declarations))
  _ _ -> (error "usage: analyze.shen [--program] [--unsafe] TARGET SOURCE")))
