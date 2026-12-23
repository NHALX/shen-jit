\\ Each level goes through C and back into Shen. call_in_c gives [X | (F X)].
(shen-jit.library embedded-adapter ["ffi_test.so" "ffi_test.dll"])
(define-foreign-procedure embedded.through-c embedded-adapter "call_in_c" 2)
(define embedded.down 0 -> 0 N -> (+ 1 (tl (embedded.through-c (fn embedded.down) (- N 1)))))
