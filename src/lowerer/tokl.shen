\\ Compiles the lowerer, as one source (build/port/lower.shen, which the Makefile makes
\\ from the lowerer's files), or a port source such as src/port/struct.shen, to KLambda,
\\ as the kernel's make.shen does for kernel sources, so stage 0 can lower it with the
\\ kernel:
\\
\\   HOST script src/lowerer/tokl.shen OUT-FILE SOURCE-FILE

\\ The arities of the port primitives the lowerer calls, so calls to them compile
\\ as direct calls whatever the host knows of them.
\\ Older hosts read the arity property. Newer Shen/JIT hosts keep a
\\ separate table, so update it when the property had no effect.
(define shen-jit.tokl.arity
  F N -> (do (put F arity N)
             (if (= (arity F) N) N (shen-jit.set-arity F N))))

(shen-jit.tokl.arity shen-jit.track 2)
(shen-jit.tokl.arity shen-jit.install 1)
(shen-jit.tokl.arity shen-jit.symbol? 1)
(shen-jit.tokl.arity shen-jit.sealed? 1)
(shen-jit.tokl.arity shen-jit.inline-body 1)
(shen-jit.tokl.arity shen-jit.function 1)
(shen-jit.tokl.arity shen-jit.same? 2)
(shen-jit.tokl.arity shen-jit.fixnum? 1)
(shen-jit.tokl.arity shen-jit.float 1)
\\ And those the module loader's build calls, and the struct port's typed helpers.
(shen-jit.tokl.arity shen-jit.seal 1)
(shen-jit.tokl.arity shen-jit.sealing 1)
(shen-jit.tokl.arity shen-jit.finally 2)
(shen-jit.tokl.arity shen-jit.trap-interrupt 2)
(shen-jit.tokl.arity shen-jit.trap-all 2)
(shen-jit.tokl.arity shen-jit.trap-cleanup 2)
(shen-jit.tokl.arity shen-jit.interrupt? 1)
(shen-jit.tokl.arity shen-jit.interrupt-id 1)
(shen-jit.tokl.arity shen-jit.rethrow 1)
(shen-jit.tokl.arity shen-jit.not-builder 1)
(shen-jit.tokl.arity shen-jit.tagged? 2)
(shen-jit.tokl.arity shen-jit.struct-ref 3)
(shen-jit.tokl.arity shen-jit.property 3)
(shen-jit.tokl.arity shen-jit.save-executable 2)
(shen-jit.tokl.arity shen-jit.save-closed 3)
(shen-jit.tokl.arity shen-jit.run-before-save 0)
\\ The composed overrides call across the module boundary. The bootstrap hosts
\\ have different arities for these names, or none at all.
(shen-jit.tokl.arity shen-jit.exit 1)
(shen-jit.tokl.arity shen-jit.module.command 1)
(shen-jit.tokl.arity shen-jit.module.build-command 1)
(shen-jit.tokl.arity shen-jit.module.shenmod? 1)
(shen-jit.tokl.arity shen-jit.module.quiet-load 1)
(shen-jit.tokl.arity module.load 1)
(shen-jit.tokl.arity shen-jit.module.load-forms 3)
(shen-jit.tokl.arity shen-jit.module.note-datatype 1)
\\ Runtime helpers and primitives used by the kernel layer.
(shen-jit.tokl.arity shen-jit.absvector3 3)
(shen-jit.tokl.arity shen-jit.absvector-length 1)
(shen-jit.tokl.arity shen-jit.append 2)
(shen-jit.tokl.arity shen-jit.arity 1)
(shen-jit.tokl.arity shen-jit.beta-parts 4)
(shen-jit.tokl.arity shen-jit.buffer->list 4)
(shen-jit.tokl.arity shen-jit.builder? 0)
(shen-jit.tokl.arity shen-jit.bytes 1)
(shen-jit.tokl.arity shen-jit.compiled-kl 3)
(shen-jit.tokl.arity shen-jit.decimal 2)
(shen-jit.tokl.arity shen-jit.deref 3)
(shen-jit.tokl.arity shen-jit.deref-pair 2)
(shen-jit.tokl.arity shen-jit.destroy-types 1)
(shen-jit.tokl.arity shen-jit.dict-entries 1)
(shen-jit.tokl.arity shen-jit.dict-find 2)
(shen-jit.tokl.arity shen-jit.dict-put 3)
(shen-jit.tokl.arity shen-jit.dict-remove 2)
(shen-jit.tokl.arity shen-jit.digits 1)
(shen-jit.tokl.arity shen-jit.digits-text 2)
(shen-jit.tokl.arity shen-jit.element? 3)
(shen-jit.tokl.arity shen-jit.filled-vector 2)
(shen-jit.tokl.arity shen-jit.fold-entries 3)
(shen-jit.tokl.arity shen-jit.gc 2)
(shen-jit.tokl.arity shen-jit.hash 2)
(shen-jit.tokl.arity shen-jit.horner 2)
(shen-jit.tokl.arity shen-jit.insert-at 5)
(shen-jit.tokl.arity shen-jit.integer? 1)
(shen-jit.tokl.arity shen-jit.isolate 3)
(shen-jit.tokl.arity shen-jit.lower.toplevel 2)
(shen-jit.tokl.arity shen-jit.make-form 2)
(shen-jit.tokl.arity shen-jit.map-prefix 3)
(shen-jit.tokl.arity shen-jit.mark-toplevel 0)
(shen-jit.tokl.arity shen-jit.module.loading-list 0)
(shen-jit.tokl.arity shen-jit.module.repl-input 0)
(shen-jit.tokl.arity shen-jit.module.report-failure 2)
(shen-jit.tokl.arity shen-jit.new-prolog-vector 0)
(shen-jit.tokl.arity shen-jit.newlines 6)
(shen-jit.tokl.arity shen-jit.newpv 2)
(shen-jit.tokl.arity shen-jit.nonempty-vector? 1)
(shen-jit.tokl.arity shen-jit.number-start? 1)
(shen-jit.tokl.arity shen-jit.on-error 2)
(shen-jit.tokl.arity shen-jit.pvar 1)
(shen-jit.tokl.arity shen-jit.pvar-offset 1)
(shen-jit.tokl.arity shen-jit.pvar? 1)
(shen-jit.tokl.arity shen-jit.quiet? 0)
(shen-jit.tokl.arity shen-jit.read-file 2)
(shen-jit.tokl.arity shen-jit.read-source 4)
(shen-jit.tokl.arity shen-jit.recorded? 1)
(shen-jit.tokl.arity shen-jit.remove-prefix 3)
(shen-jit.tokl.arity shen-jit.repl-read 1)
(shen-jit.tokl.arity shen-jit.reuse-prolog-vector 2)
(shen-jit.tokl.arity shen-jit.set-arity 2)
(shen-jit.tokl.arity shen-jit.skip-line 3)
(shen-jit.tokl.arity shen-jit.skip-whitespace 1)
(shen-jit.tokl.arity shen-jit.string-contents 3)
(shen-jit.tokl.arity shen-jit.symbol-kind 1)
(shen-jit.tokl.arity shen-jit.symbol-run 3)
(shen-jit.tokl.arity shen-jit.symbol-value 1)
(shen-jit.tokl.arity shen-jit.to-return 1)
(shen-jit.tokl.arity shen-jit.trace-text 1)
(shen-jit.tokl.arity shen-jit.typecheck 4)
(shen-jit.tokl.arity shen-jit.u8 2)
(shen-jit.tokl.arity shen-jit.unified 3)
(shen-jit.tokl.arity shen-jit.unify= 4)
(shen-jit.tokl.arity shen-jit.unify=! 4)
(shen-jit.tokl.arity shen-jit.vector-element 1)
(shen-jit.tokl.arity shen-jit.vector? 1)
(shen-jit.tokl.arity shen-jit.walk-parts 4)
(shen-jit.tokl.arity shen-jit.work-through 3)
(shen-jit.tokl.arity shen-jit.write-bytes 4)
\\ And the byte primitives the module loader's paths use.
(shen-jit.tokl.arity shen-jit.bytes-length 1)
(shen-jit.tokl.arity shen-jit.bytes->string 3)
\\ The struct expander calls these from the pinned namespace extension. Older bootstrap
\\ hosts do not know their arities yet; compilation must still make the same direct calls.
(shen-jit.tokl.arity shen.x.namespaces.register-syntax 2)
(shen-jit.tokl.arity shen.x.namespaces.register-definitions 2)
(shen-jit.tokl.arity shen.x.namespaces.publish 2)

\\ Some port sources use namespaces, which the bootstrap hosts' own extension is too old to read.
\\ The kernel's, renamed as check.shen loads it (build/tools/namespaces.shen, from the Makefile),
\\ expands them as read-file reads them.
(set *hush* true)
(load "build/tools/namespaces.shen")
(stage0.namespaces.initialise)
(set *hush* false)

\\ The KLambda is printed with ~R, which would cut lists longer than this to
\\ "... etc": a function with more than 20 clauses would be lost.
(set *maximum-print-sequence-size* 100000)

(define shen-jit.tokl.main
  [_ Out Source] -> (shen-jit.tokl.run Source Out)
  _ -> (simple-error "usage: HOST script src/lowerer/tokl.shen OUT-FILE SOURCE-FILE"))

\\ Reading defprolog also generates variables, before the per-definition reset.
(define shen-jit.tokl.run
  Source Out -> (let _ (set shen.*gensym* 0)
                     Code (map (fn shen-jit.tokl.kl) (read-file Source))
                     Text (shen-jit.tokl.text Code)
                     Write (write-to-file Out Text)
                  (output "~A definitions written to ~A~%" (length Code) Out)))

\\ The compiler names variables with gensym, whose count differs by host. From
\\ zero in each definition, every host names them alike, so that the output does
\\ not depend on it, and a change to one function does not rename the rest.
(define shen-jit.tokl.kl
  [define F | Rules] -> (do (set shen.*gensym* 0) (shen.shendef->kldef F Rules))
  X -> (simple-error (make-string "tokl: unexpected top-level form ~R" X)))

(define shen-jit.tokl.text
  [] -> ""
  [X | Y] -> (@s (make-string "~R~%~%" X) (shen-jit.tokl.text Y)))

(shen-jit.tokl.main (value *argv*))
