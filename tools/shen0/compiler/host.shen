(shen.x.namespace shen0.machine
  (use shen0 => core)
  (use shen-jit)
  (export arm-adr arm-bcond arm-movz arm-ret arm64 branch-le bytes elf.entry elf.literals
          elf.page elf.size elf.write macho.data macho.end macho.entry macho.size macho.write
          x86-64 windows-x86-64 pe)

\\ Hosted interpretation of the primitives used by the shared encoders.
\\ All intermediate values for these requests fit in a Shen fixnum.
(define usize.>= X Y -> (>= X Y))
(define usize.> X Y -> (> X Y))
(define usize.inc X -> (+ X 1))
(define usize.wrap- X Y -> (- X Y))
(define usize.bit-and X Y -> (shen-jit.bit-and X Y))
(define i64.< X Y -> (< X Y))
(define i64.> X Y -> (> X Y))
(define i64.wrap- X Y -> (- X Y))
(define i64.bit-and X Y -> (shen-jit.bit-and X Y))
(define i64.bit-or X Y -> (shen-jit.bit-or X Y))
(define i64.shl X Y -> (shen-jit.shift-left X Y))
(define i64.shr X Y -> (shen-jit.shift-right X Y))
(define i64.from-u8 X -> X)
(define u8.> X Y -> (> X Y))
(define u8.truncate-i64 X -> (shen-jit.bit-and X 255))
(define ok I -> I)
(define err E -> (- 0 E))
(define put-byte B I X -> (do (shen-jit.u8! B I X) B))


(define i64.wrap+ X Y -> (+ X Y))
(define i64.bits-usize X -> X)
(define usize.wrap+ X Y -> (+ X Y))

\\ Only the trusted encoder modules use these shorthands. The collector
\\ reads input unexpanded, independently of the host's macro environment.
(defmacro span-size
  [length [read-only B]] -> [shen-jit.bytes-length B])

(define usize.from-u8 X -> X)
(define usize.<= X Y -> (<= X Y))
(define usize.shr X Y -> (shen-jit.shift-right X Y))
(define usize.wrap* X Y -> (* X Y))
(define u8.truncate-usize X -> (shen-jit.bit-and X 255))

\\ The shared Mach-O writer uses ASCII constants and short import lists.
(define bytes S -> (map (function string->n) (explode S)))
(define at S I -> (nth (+ I 1) S))

(defmacro output-form
  [instruction C F | Args] -> [core.next C [F [core.code.buffer C] [core.position C] | Args]]))
