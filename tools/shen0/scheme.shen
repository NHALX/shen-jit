\\ Recovery only. The pinned host already has an older namespace extension.
\\ Use stage 0's private copy for both the compiler and its explicit macros.
(set *hush* true)
(load "build/tools/namespaces.shen")
(stage0.namespaces.initialise)
(load "build/tools/source-positions.shen")
(define shen.x.namespaces.register-syntax X Y -> (stage0.namespaces.register-syntax X Y))
(define shen.x.namespaces.register-definitions X Y -> (stage0.namespaces.register-definitions X Y))
(define shen.x.namespaces.publish X Y -> (stage0.namespaces.publish X Y))
(define shen.x.namespaces.expand X -> (stage0.namespaces.expand X))
(define shen.x.namespaces.interface X -> (stage0.namespaces.interface X))

(define shen-jit.property X P Default -> (trap-error (get X P) (/. E Default)))
(set scheme.kernel-macro (tl (assoc shen.macros (value *macros*))))
(define shen-jit.function
  shen.macros -> (value scheme.kernel-macro)
  F -> (eval [fn F]))
(define shen-jit.tagged? V T -> (and (absvector? V) (= (<-address V 0) T)))
(define shen-jit.struct-ref
  V I N -> (do (<-address V (- N 1)) (<-address V I)))
(define shen-jit.dict-find D K -> (trap-error (cons K (shen.<-dict D K)) (/. E [])))

(define scheme.bind
  [defun F Args Body] ->
    (do (eval-kl [defun F Args Body])
        (shen.initialise-arity-table [F (length Args)])))

(map (fn scheme.bind) (read-from-string-unprocessed (read-file-as-string "tools/shen0/scheme.kl")))
(load "src/port/struct.shen")
(shen-jit.struct.initialise)

(define scheme.sources
  _ [] -> (tc -)
  Dir [tc- | Files] -> (do (tc -) (scheme.sources Dir Files))
  Dir [tc+ | Files] -> (do (tc +) (scheme.sources Dir Files))
  Dir [File | Files] -> (do (load (cn Dir File)) (scheme.sources Dir Files)))

\\ Chez promotes overflowing fixnums to bignums. Keep the solver and its
\\ typed proof checker in the same signed 62-bit domain on both hosts.
(define scheme.checked
  N -> N where (shen-jit.fixnum? N)
  _ -> (simple-error "integer overflow"))

(define scheme.check-operation
  [Name Op] ->
    (let X (intern "X")
         Y (intern "Y")
      (eval-kl [defun Name [X Y] [scheme.checked [Op X Y]]])))

(define scheme.module
  Dir [shen.module [version 1] [name _] [requires M] [sources | Files]] ->
    (do (module.load (cn "lib/" (cn (str M) ".shenmod")))
        (scheme.sources Dir Files))
  Dir [shen.module [version 1] [name Name] [sources | Files]] ->
    (do (scheme.sources Dir Files)
        (if (= Name numbers)
            (map (fn scheme.check-operation)
                 [[fx+ +] [fx- -] [fx* *]
                  [fxquotient shen-jit.quotient] [fxremainder shen-jit.remainder]])
            skip))
  _ Form -> (error "unsupported compiler manifest ~S" Form))

(define scheme.path
  [] S -> S
  [X | Rest] S -> (scheme.path Rest (cn X S)))

(define scheme.directory
  [] -> ""
  ["/" | Parent] -> (scheme.path Parent "/")
  [_ | Rest] -> (scheme.directory Rest))

(define module.load
  Path -> (let Dir (scheme.directory (reverse (explode Path)))
               Forms (read-from-string-unprocessed (read-file-as-string Path))
            (if (= (length Forms) 1)
                (scheme.module Dir (hd Forms))
                (error "expected one compiler manifest in ~A" Path))))

(set *argv* (tl (value *argv*)))
(load (hd (value *argv*)))
