\\ Source positions for the standalone checker experiment.
\\ A location is [Start End Origin], using half-open UTF-8 byte ranges.
\\ Root the nodes in Shen so a collection preserves their identity.
\\ A structural dictionary narrows the search. Only identity selects an
\\ occurrence, since two equal calls can have different byte offsets.

(define study.bucket
  D X -> (let P (shen-jit.dict-find D X)
         (if (cons? P) (tl P) [])))

(define study.remember
  D Form Site -> (do (shen.dict-> D Form [[Form | Site] | (study.bucket D Form)]) Form))

(define study.note
  Form Site -> (study.remember (value study.table) Form Site))

(define study.record
  Form Start End -> (do (if (tc?) (shen.dict-> (value study.table) Start Form) [])
                        (study.note Form [Start End written])))
(define study.lookup
  X [[Y | Site] | _] -> Site where (shen-jit.same? X Y)
  X [_ | More] -> (study.lookup X More)
  _ [] -> [])
(define study.site
  X -> (study.lookup X (study.bucket (value study.table) X))
       where (cons? X)
  _ -> [])

\\ Give each macro ordinary values. Remember which input subtrees it used
\\ by identity. A fresh result gets the invocation as a less precise origin.
(define study.apply
  F X H -> X where (cons? (shen.source-form-handler X H))
  F X H -> (let Site (study.site X)
                Input (study.note (map (/. Z (study.apply F Z H)) X) Site)
                Y (F Input)
                _ (study.generated (study.via Site) Y)
             Y) where (cons? X)
  F X _ -> (F X))
(define study.via
  [] -> []
  [Start End _] -> [Start End expansion])
(define study.generated
  Site X -> (do (study.note X Site) (map (study.generated Site) X))
             where (and (cons? X) (= [] (study.site X)))
  _ _ -> [])
(define study.expand
  X [] _ _ -> X
  X [F | Fs] All H -> (let Y (study.apply F X H)
                        (if (= X Y) (study.expand X Fs All H) (study.expand Y All All H))))

\\ An existing association on a reused result is more precise than the
\\ enclosing expression. Eliminated expressions need no position.
(define study.link
  X Y -> (let Site (study.site X)
           (if (or (= Site []) (not (= (study.site Y) []))) Y (study.note Y Site)))
         where (and (cons? X) (cons? Y))
  _ Y -> Y)

(define study.read
  Text -> (let _ (set study.table (shen.dict 1024))
               _ (if (tc?) (shen.dict-> (value study.table) source-type.tokens (shen.dict 256)) [])
               N (shen-jit.bytes-length Text)
               Start (if (and (>= N 2) (= (shen-jit.u8 Text 0) 35) (= (shen-jit.u8 Text 1) 33))
                         (shen-jit.skip-line Text 2 N) 0)
            (study.shen-jit.read-source Text Start N (absvector 1))))
(define study.starts
  _ I I Acc -> (study.fill (vector (length Acc)) (length Acc) Acc)
  Text I N Acc -> (study.starts Text (+ I 1) N (if (= 10 (shen-jit.u8 Text I)) [(+ I 1) | Acc] Acc)))

(define study.fill
  V _ [] -> V
  V I [X | Xs] -> (study.fill (vector-> V I X) (- I 1) Xs))

(define study.line
  V Start Low High -> Low where (= (+ Low 1) High)
  V Start Low High -> (let Mid (shen-jit.shift-right (+ Low High) 1)
                        (if (> (<-vector V Mid) Start)
                            (study.line V Start Low Mid)
                            (study.line V Start Mid High))))


(define study.location
  [Start End Origin] ->
    (let V (value study.lines)
         Line (study.line V Start 1 (+ (limit V) 1))
         Column (+ 1 (- Start (<-vector V Line)))
      (make-string "~A:~A:~A [~A,~A)~A" (value study.file) Line Column Start End
                   (if (= Origin written) "" " (expansion)"))))

(define study.check-file
  File Text ->
    (let _ (tc +)
         _ (set study.file File)
         _ (set study.lines (study.starts Text 0 (shen-jit.bytes-length Text) [0]))
         Forms (study.copy.shen.process-sexprs (study.read Text))
         _ (set shen-jit.module.*checking-file* File)
      (study.copy.shen.check-eval-and-print Forms)))

(define study.run
  File Text ->
    (let Mode (tc?)
         Outer (value shen-jit.module.*checking-file*)
         Lines (value study.lines)
         Path (value study.file)
         Table (value study.table)
      (shen-jit.finally (freeze (study.check-file File Text))
        (freeze (do (set shen-jit.module.*checking-file* Outer)
                    (set study.lines Lines) (set study.file Path)
                    (set study.table Table) (set shen.*tc* Mode))))))

(define study.load
  File -> (study.run File (read-file-as-string File)))

(define study.module
  File -> (study.run File (shen-jit.module.without-home-directory (freeze (read-file-as-string File)))))

\\ A user replacement for the namespace handler must still run.
(define study.expand-handler
  X H -> (study.copy.shen.x.namespaces.expand X)
          where (and (= (hd H) shen.x.namespace)
                     (shen-jit.same? (tl H) (value study.namespace)))
  X H -> (shen.source-form-expansion X H))

(define study.qualified
  X Result -> (do (study.link X (fst Result)) Result))
