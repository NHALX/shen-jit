\\ Run from build after test-ffi. A worker resolves the library first.
\\ The binding and library outlive it, but its global value does not.
(shen-jit.library worker-test ["./ffi_test.so" "./ffi_test.dll"])
(define-foreign-procedure worker-global worker-test "global_named" 1)
(define-foreign-procedure worker-call worker-test "call_named" 2)
(define worker-double X -> (* 2 X))
(define worker-lookup
  S -> (do (set worker-private 9)
           (channel.send S [(worker-global "worker-private")
                            (worker-call "worker-double" 21)])))
(set worker-private 7)
(let R (channel.new 1)
     M (isolate.monitor (isolate.spawn worker-lookup (channel.sender R)))
     D (channel.receive M)
  (if (and (= (hd (tl (tl D))) normal)
           (= (channel.receive R) [9 42])
           (= (worker-global "worker-private") 7)
           (= (worker-call "worker-double" 3) 6))
      (output "worker lookup passed~%")
      (simple-error "worker lookup failed")))

\\ A short-lived worker may reuse the previous worker's mappings.
\\ Each new VM must start with an unbound private global, even after
\\ a foreign callback and a stack unwind in its predecessor.
(define worker-fresh
  S -> (let Old (trap-error (value worker-private) (/. E fresh))
            _ (set worker-private 17)
         (channel.send S [Old (worker-call "worker-double" 11)])))

(define worker-repeat
  0 -> done
  N -> (let R (channel.new 1)
            M (isolate.monitor (isolate.spawn worker-fresh (channel.sender R)))
            D (channel.receive M)
         (if (and (= (hd (tl (tl D))) normal)
                  (= (channel.receive R) [fresh 22]))
             (do (channel.close R) (worker-repeat (- N 1)))
             (simple-error "worker state leaked across spawns"))))

(do (worker-repeat 20) (shen-jit.trim-heap) (worker-repeat 3))
