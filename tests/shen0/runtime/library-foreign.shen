\\ define-foreign is a macro, so ffi must be loaded before this file.
(shen-jit.library demo-libc ["libc.so.6" "libSystem.B.dylib" "ucrtbase.dll"])
(define-foreign demo.magnitude demo-libc "llabs" (int64) --> int64)
(shen-jit.library demo-adapter ["ffi_test.so" "ffi_test.dll"])
(define-foreign-procedure demo.answer demo-adapter "forty_two" 0 no-lookup)
