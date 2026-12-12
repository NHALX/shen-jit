# Bytes and bits

Primitives for raw bytes, with every access checked. The collector frees the buffers, and saved executables keep
them.

```shen
(define fnv1a
  _ I I H -> H
  B I N H -> (fnv1a B (+ I 1) N
               (shen-jit.bit-and (* (shen-jit.bit-xor H (shen-jit.u8 B I)) 16777619) 4294967295)))

(let B (shen-jit.string->bytes "a")
  (fnv1a B 0 (shen-jit.bytes-length B) 2166136261))    \\ 3826002220
```

| Function | What it does |
| --- | --- |
| `(shen-jit.bytes N)` | A new buffer of N zero bytes |
| `(shen-jit.bytes? X)`, `(shen-jit.bytes-length B)` | Whether X is a buffer, and B's length |
| `(shen-jit.u8 B I)`, `u16`, `u32` | The unsigned value at byte offset I, little-endian, at any alignment |
| `(shen-jit.s32 B I)`, `s64` | The signed value there. An `s64` that does not fit a fixnum raises |
| `(shen-jit.f32 B I)`, `f64` | The floating-point value there, as a new float |
| `(shen-jit.u8! B I X)`, `u16!`, `u32!`, `s32!`, `s64!` | Stores X at I and returns B. X must fit |
| `(shen-jit.f32! B I X)`, `f64!` | Stores a number at I, rounded to fit, and returns B |
| `(shen-jit.string->bytes S)` | A new buffer with S's bytes |
| `(shen-jit.bytes->string B I N)` | A new string of the N bytes from I |
| `(shen-jit.copy-bytes To I From J N)` | Copies N bytes from J in From to I in To, which may overlap, and returns To |
| `(shen-jit.write-bytes B I N S)` | Writes the N bytes from I to the output stream S at once, and returns N |
| `(shen-jit.xxh64 To From J N K)` | Stores the XXH64 hashes, seed 0, of K keys of N bytes, one after another from J in From, as 64-bit words from the start of To, and returns To |

On a fixnum's 62 bits: `shen-jit.bit-and`, `bit-or`, `bit-xor`, `bit-not`, `shift-left`, `shift-right`, `rotate32`,
`bswap32`, `popcount`, `clz` and `ctz`, which raise for a float. `(shen-jit.fixnum? X)` says whether X is a fixnum: false
for a float, even `(shen-jit.float 1)`, which `integer?` accepts. The literal `1.0` reads as the integer 1.

See [Byte buffers and bit operations](bytecode.md#byte-buffers-and-bit-operations) for details.
