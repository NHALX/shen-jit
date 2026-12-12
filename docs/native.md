# Native code by hand

`lib/native.shen` lets a program write a procedure in Shen/JIT's own instructions, choosing its slots, branches and
calls, and the JIT compiles it like any other. It is not in the image, and has to be loaded before the code that uses
it, under `(tc -)`.

```shen
(define-native sum-list (Xs Acc)
  (prim T cons? Xs)
  (jump-if-false T done)
  (prim H hd Xs)
  (prim Acc + Acc H)
  (prim Xs tl Xs)
  (tail-call sum-list Xs Acc)
  (label done)
  (return Acc))

(sum-list [1 2 3] 0)    \\ 6
```

```sh
shen-jit eval -m native -l sum.shen
```

A variable is a slot, a symbol is itself, and `[1 2]` is a list. The code is checked first, by the rules the lowerer's
own output is held to, so wrong code is refused instead of crashing. A program generating code at run time passes
lists to `shen-jit.assemble` and `shen-jit.install-code`. Slots hold tagged values, as in all Shen code, and
[bytes and bits](byte-operations.md) and [memory outside the heap](memory.md) are primitives here as anywhere.

## Numeric loops

For numeric work, `float` keeps doubles unboxed in registers, in code that calls nothing. It reads an expression. `word`
does the same for 64-bit integers, which wrap, for hashes and random numbers, and as an index, which then has no tag to
check. `(loop L)` marks the head of a loop and `(again L)` goes back to it, and loops can nest:

```shen
(define-native dot (A B End)
  (float Acc 0)
  (word I 0)
  (loop terms)
  (jump-unless-word (< I End) done)
  (float Acc (+ Acc (* (f64 A I) (f64 B I))))
  (word I (+ I 8))
  (again terms)
  (label done)
  (return-float Acc))
```

Every read and store is still checked against its memory's length, and nothing in these loops allocates until
`return-float` boxes the result. Machine registers go to what the deepest loops use most, whatever the order of the names.
Nothing is moved out of a loop for you, nor is a repeated expression noticed, so a literal or a conversion that a loop
uses each time round is worth a name before it, and a value a statement uses twice is worth a name too. An FNV-1a hash, say, is a loop of wrapping multiplications:

```shen
(define-native fnv (Bytes End)
  (word Prime 1099511628211)
  (word Hash (+ (* 3421674724 4294967296) 2216829733))
  (word I 0)
  (loop bytes)
  (jump-unless-word (< I End) done)
  (word Hash (* (bit-xor Hash (u8 Bytes I)) Prime))
  (word I (+ I 1))
  (again bytes)
  (label done)
  (return-word (shift-right Hash 8)))
```

`if`, `when`, `unless`, `while`, `for`, `block`, `exit` and `next` write the same loops without labels: they become
them, so the code that runs is the same. The hash again:

```shen
(define-native fnv (Bytes End)
  (word Prime 1099511628211)
  (word Hash (+ (* 3421674724 4294967296) 2216829733))
  (for I 0 End
    (word Hash (* (bit-xor Hash (u8 Bytes I)) Prime)))
  (return-word (shift-right Hash 8)))
```

## Vector operations

`vector` holds 16 bytes at a time, for scanning and comparing: `bytes.find` reads 16 bytes a step, as here, where `v=`
compares each byte, `vmask` makes a word of their top bits, and `ctz` counts the zeros below the first:

```shen
(define-native find16 (B At End Byte)
  (vector Needle (splat Byte))
  (word I At)
  (while (<= (+ I 16) End)
    (word Hits (vmask (v= (v128 B I) Needle)))
    (when (!= Hits 0) (return-word (+ I (ctz Hits))))
    (word I (+ I 16)))
  (return-word I))
```

See [Native code written by hand](bytecode.md#native-code-written-by-hand) for the instruction set.
