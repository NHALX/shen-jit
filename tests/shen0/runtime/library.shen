(module.load "lib/ffi.shenmod")
(load "tests/shen0/runtime/library-foreign.shen")
(define demo.plus X Y -> (+ X Y))
(define demo.next X -> (set demo.counter (+ (trap-error (value demo.counter) (/. E 0)) X)))
(define demo.check X -> (if (< X 0) (simple-error "negative") (do (shen-jit.collect) X)))
(define demo.symbol -> hello)
\\ Must disappear unless explicitly requested as a root.
(define demo.dynamic X -> (eval X))
