(define study.reader
  [cons X [shen-jit.forms S K N Close End]] ->
    (let String (= X (intern "Text"))
         Start (if String [- (intern "Start") 1] (intern "I"))
         Next (if String [+ (intern "I") 1] K)
      [source-type.token Start Next [cons X [study.shen-jit.forms S K N Close End]]])
  [cons [shen.<-out R] [shen-jit.read-atoms Rest S I N Close End]] ->
    [source-type.token [- I [length (intern "Bytes")]] [- I [length Rest]]
      [cons [shen.<-out R] [study.shen-jit.read-atoms Rest S I N Close End]]]
  [shen.add-sexpr B R] -> [shen.add-sexpr [study.record B (intern "I") (intern "Next")] R]
  [shen.cons-form B] -> [study.record [shen.cons-form B] (intern "I") (intern "Next")]
  [X | Xs] -> (map (fn study.reader) [X | Xs])
  F -> (concat study. F) where (element? F [shen-jit.read-source shen-jit.forms shen-jit.read-atoms shen-jit.quoted-token])
  X -> X)

(define study.renamed
  F -> (let P (shen-jit.dict-find (value study.names) F)
         (if (cons? P) (tl P) F)) where (symbol? F)
  X -> X)

(define source-build.forms
  Path -> (mapcan (/. X (if (and (cons? X) (= defun (hd X))) [X] []))
                  (read-from-string-unprocessed (read-file-as-string Path))))

(define source-build.find
  Forms F -> (let Matches (mapcan (/. X (if (= F (nth 2 X)) [X] [])) Forms)
               (if (= 1 (length Matches)) (hd Matches)
                   (error "source compiler: expected one definition of ~A, found ~A" F (length Matches)))))

(define source-build.group
  Dir Port [File Copies] ->
    (let Forms (if (= File port) Port (source-build.forms (make-string "~A/~A.kl" Dir File)))
         Pick (/. F (if (and (not (= File port)) (cons? (mapcan (/. X (if (= F (nth 2 X)) [X] [])) Port)))
                        (error "source compiler: new port override for ~A" F)
                        (source-build.find Forms F)))
      (map (/. F [File copy (Pick F)]) Copies)))


(define source-build.patch
  [F | Args] -> [(source-build.patch F) | (map (fn source-build.patch) Args)]
  X -> (study.renamed X))

(define source-build.copy
  [defun F Params Body] ->
    (let Raw (source-build.patch Body)
         Code (cond ((= F shen-jit.typecheck) (subst source-type.check study.copy.shen.typecheck Raw))
                    ((= F shen.assumetypes) (subst source-type.declare declare Raw))
                    ((= F shen.unwind-types) (subst source-type.destroy destroy Raw))
                    ((= F shen-jit.work-through)
                     (subst [source-type.reject [hd (hd Params)]] [shen.type-error] Raw))
                    ((= F shen.process-applications) [study.link (hd Params) Raw])
                    ((= F shen.x.namespaces.qualify) [study.qualified (hd Params) Raw])
                    (true Raw))
      [defun (study.renamed F) Params Code]))

(define source-build.write
  Out [File Kind Form] ->
    (let _ (source-proof.guard Form)
         X (cond ((= File t-star) (source-proof.instrument Form))
                 ((= Kind reader) (study.reader Form))
                 (true (source-build.copy Form)))
      (study.write Out X)))

(set *maximum-print-sequence-size* 100000)
(shen.x.launcher.quiet-load "tools/type-study/proof.shen")
\\ Preserve the original unchecked route. The typed branch enters
\\ before the ordinary reader, so macros and checks still run once.
(define study.port
  Form ->
    (let _ (source-proof.guard Form)
         S (hd (nth 3 Form))
         Body (nth 4 Form)
      [defun shen-jit.module.load-source [S]
        [if [and [cons? S] [= [hd S] tc+]]
            [do [tc +] [study.module [tl S]]] Body]]))

(define study.helper
  [define F | Rules] -> (shen.shendef->kldef F Rules))

(define study.write
  Out Form -> (let Text (make-string "~R" Form)
                (if (= [Form] (read-from-string-unprocessed Text))
                    (pr (cn Text "c#10;") Out)
                    (error "Cannot print ~A" (nth 2 Form)))))

(define source-build.main
  Dir ->
    (let Port (source-build.forms "build/port/shen-jit.kl")
         Readers (map (/. F [port reader (source-build.find Port F)])
                      [shen-jit.read-source shen-jit.forms shen-jit.read-atoms shen-jit.quoted-token])
         Groups [[reader [shen.process-sexprs shen.unpackage&macroexpand shen.process-applications
                           shen.process-cond-clauses shen.special-case shen.process-after-type]]
                 [macros [macroexpand]]
                 [extension-namespaces [shen.x.namespaces.expand shen.x.namespaces.header
                                        shen.x.namespaces.qualify shen.x.namespaces.qualify-list]]
                 [load [shen.check-eval-and-print shen.assumetypes shen.unwind-types]]
                 [t-star (value source-proof.functions)]
                 [port [shen-jit.typecheck shen.work-through shen-jit.work-through]]]
         Copies (mapcan (source-build.group Dir Port) Groups)
         Names (set study.names (shen.dict 64))
         _ (shen.for-each (/. X (let F (nth 2 (nth 3 X)) (shen.dict-> Names F (concat study.copy. F)))) Copies)
         _ (shen.dict-> Names shen.macroexpand-h study.expand)
         _ (shen.dict-> Names shen.source-form-expansion study.expand-handler)
         Out (open "build/study-extra.kl" out)
         _ (study.write Out (study.port (source-build.find Port shen-jit.module.load-source)))
         _ (shen.for-each (/. File (shen.for-each (/. X (study.write Out (study.helper X))) (read-file File)))
                          ["tools/type-study/read.shen" "tools/type-study/type.shen"])
         _ (shen.for-each (source-build.write Out) (append Readers Copies))
         _ (if (= (value source-proof.edges) []) true (error "missing proof edges ~S" (value source-proof.edges)))
      (close Out)))

(source-build.main (nth 2 (value *argv*)))
