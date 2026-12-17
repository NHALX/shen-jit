\\ One builder per code object and emission attempt. Fields 0..2 hold
\\ name, arity and sealed names. Each reversed list has its count beside it:
\\ 3 instructions, 5 constants, 8 capture operands, 10 nested code. Counting
\\ instructions keeps mark from walking all the preceding code at every inline.
\\ 7 is the frame size, 15 the next label and 16 the optional constant index.
\\ Register emission uses 12 and 14 for the next float and word registers
\\ (a non-number in 12 disables registers) and 13 for the enclosing loops.

(shen.x.namespace shen-jit.lower
  (use shen-jit)
  (externals [code l n var])

(define builder
  Name Arity Sealed
  -> (let B (absvector 17)
       (do (address-> B 0 Name) (address-> B 1 Arity) (address-> B 2 Sealed)
           (address-> B 3 []) (address-> B 4 0)
           (address-> B 5 []) (address-> B 6 0)
           (address-> B 7 (+ Arity 2))
           (address-> B 8 []) (address-> B 9 0)
           (address-> B 10 []) (address-> B 11 0)
           (address-> B 12 false) (address-> B 13 []) (address-> B 14 0)
           (address-> B 15 0) (address-> B 16 []))))

\\ Lower Body with Params in slots 2.. and keep the builder for inline selection.
(define boxed-builder
  Name Params Body Sealed
  -> (emit-body (builder Name (length Params) Sealed) Params Body))

(define emit-body
  B Params Body
  -> (do (expr B (shen-jit.lower.bind Params 2) Body tail (<-address B 7))
         B))

(define code-form
  B -> (finish-code B []))

\\ Only a definition adds a final field for its inline form.
(define finish-code
  B Extra
  -> [code (<-address B 0) (<-address B 1) (<-address B 7) (reverse (<-address B 5))
           (reverse (<-address B 3)) (reverse (<-address B 10)) | Extra])

(define shen-jit.lower.bind
  [] _ -> []
  [X | Xs] S -> [[X | S] | (shen-jit.lower.bind Xs (+ S 1))])

\\ Number in encounter order, then reverse once when closing the builder.
(define add-numbered
  B Items X -> (let Count (+ Items 1)
                    I (<-address B Count)
                 (do (address-> B Items [X | (<-address B Items)])
                     (address-> B Count (+ I 1))
                     I)))

\\ Keep the instruction push direct so the lowerer can inline it.
(define emit
  B Instruction -> (do (address-> B 4 (+ (<-address B 4) 1))
                       (address-> B 3 [Instruction | (<-address B 3)])))

\\ The code an inlined body of F lowers to, marked as F's for backtraces:
\\ (inline F N) before its N instructions, which compiled code keeps as a
\\ table of names by return address, at no cost when it runs. Not at stage 0,
\\ whose backtraces stay as they were.
(define mark
  B F Lower -> (if (cons? (<-address B 2))
                   (thaw Lower)
                   (let Saved (<-address B 3)
                        Before (<-address B 4)
                        Clear (address-> B 3 [])
                        Done (thaw Lower)
                        N (- (<-address B 4) Before)
                        Body (<-address B 3)
                        Restore (address-> B 3 Saved)
                     (do (if (> N 0)
                             (do (emit B [inline F N])
                                 (address-> B 3 (append Body (<-address B 3))))
                             B)
                         Done))))

(define new-label
  B -> (let L (<-address B 15) (do (address-> B 15 (+ L 1)) L)))

(define reserve
  B S -> (if (> (+ S 1) (<-address B 7)) (address-> B 7 (+ S 1)) B))

\\ Constants are shared only when identical: numbers must also print the
\\ same, because Shen's = equates 8 and 8.0, and NaN, which is ordered against
\\ nothing, is never shared. A dictionary indexes them by a key that is = only for
\\ constants that are shared. A value with no literal syntax has no key.
(define constant
  B X -> (let Key (constant-key X)
           (if (cons? Key)
               (indexed-constant B X (hd Key) (<-address B 16))
               (add-numbered B 5 X))))

(define indexed-constant
  B X K [] -> (let D (shen.dict 8)
                (do (address-> B 16 D) (index-new B X K D)))
  B X K D -> (trap-error (shen.<-dict D K) (/. E (index-new B X K D))))

(define index-new
  B X K D -> (let I (add-numbered B 5 X)
               (do (shen.dict-> D K I) I)))

\\ [K] for X's key K, or [] when X is never shared.
(define constant-key
  X -> (if (or (< X 1) (>= X 1)) [[n (str X)]] []) where (number? X)
  [X | Y] -> (list-key [X | Y] [])
  X -> [X] where (literal? X)
  _ -> [])

(define list-key
  [X | Y] Keys -> (let K (constant-key X)
                    (if (cons? K) (list-key Y [(hd K) | Keys]) []))
  X Keys -> (let K (constant-key X)
              (if (cons? K) [[l (hd K) | Keys]] [])))

(define add-code
  B Code -> (add-numbered B 10 Code))

(define capture-index
  B X -> (find-capture B X (<-address B 8) (<-address B 9)))

(define find-capture
  B X [] _ -> (add-numbered B 8 [var X])
  _ X [[var X] | _] N -> (- N 1)
  B X [_ | Rest] N -> (find-capture B X Rest (- N 1))))
