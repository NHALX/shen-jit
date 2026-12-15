# The Shen language

## Shen in brief

Everything in this section is standard Shen, and the [Shen site](https://shenlanguage.org) teaches the language. A
short taste, starting with functions defined by pattern matching:

```shen
(define total
  [] -> 0
  [X | Xs] -> (+ X (total Xs)))

(total [1 2 3])    \\ 6
```

Static typing is optional, and `(tc +)` turns it on:

```repl
(0-) (tc +)
true

(1+) (define inc {number --> number} X -> (+ X 1))
(fn inc) : (number --> number)

(2+) (inc 1)
2 : number

(3+) (inc "a")
type error
```

The module `numbers` adds two kinds of number for typed code, `fixnum` and `float`, each with its own operators,
`fx+` and `fl+` and the rest, and conversions to and from `number` ([Numbers by kind](numbers.md)). The module
`floats` adds arrays of doubles, unboxed, which typed code reads and writes in registers by element
([Arrays of doubles](floats.md)), `word` 64-bit words, whose arithmetic wraps, which typed code keeps in
registers too ([64-bit words](word.md)), and `words` arrays of them, read by element ([Arrays of words](words.md)).
The module `bignum` adds bignums, integers of any size, for typed code and untyped code alike ([Bignums](bignum.md)).
`refine` adds conditions on what functions are given, such as an index being inside its buffer or a list being sorted,
that are proved as typed code is checked; it is experimental ([Conditions, proved](refine.md)).

Prolog and a compiler-compiler are built in:

```shen
(defprolog parent
  ann bob <--;
  bob cid <--;)

(defprolog grandparent
  X Z <-- (parent X Y) (parent Y Z);)

(prolog? (grandparent ann cid))    \\ true

(defcc <digits>
  0 <digits> := [0 | <digits>];
  1 <digits> := [1 | <digits>];
  <e> := [];)

(compile (fn <digits>) [1 0 1])    \\ [1 0 1]
```

## Managed structs

Use [`defstruct`](structs.md) to give a record named fields, constructors and patterns.
It is available at startup. The [struct reference](structs.md) shows how to declare fields,
update mutable ones and match only the fields you need.

## Cleaning up

`(shen-jit.finally Body Cleanup)` thaws Body, then Cleanup however Body ended, and gives Body's value.
`(shen-jit.on-error Body Cleanup)` thaws Cleanup only if Body raised, for something its caller keeps once Body
returns, as a function that opens one does. Either way the error raised is Body's, after Cleanup, and one that
Cleanup raises too is added to its message, as in `"body; cleanup: close"`, so that it is neither lost nor put in
Body's place. An uncaught error keeps the backtrace of where Body raised it.

```shen
(define first-byte
  Path -> (let S (open Path in)
            (shen-jit.finally (freeze (read-byte S)) (freeze (close S)))))
```

Their type is `(lazy A) --> (lazy B) --> A`. The libraries' scopes, such as `sqlite.with-database`, are built on
them.

## Sealing

Kernel and port functions are sealed, and so are the definitions of the [libraries](modules.md) that come with
Shen/JIT, wherever they load: calls to them are direct, and redefining one raises an error:
`F is sealed and cannot be redefined`, or for the names the kernel exports, `F is a system function`. Your definitions are open: you can redefine them at any time, and their
callers see the new definition.

With `--seal`, `SHEN_JIT_SEAL=1` or `(shen-jit.seal +)`, new definitions are sealed too, so calls to them are
direct, and they cannot be redefined. `(shen-jit.seal -)` turns that off. This gains little, as open calls are
inlined too, and patched when a function is redefined.

## Differences from Shen/Scheme

- **Code holds only what the reader makes.** A definition whose code holds a value with no syntax, such as a vector
  put into a form given to `eval`, is refused, where Shen/Scheme keeps the value as a constant.
- **No stlib in the default image.** Only the kernel and its extensions for features, programmable pattern matching, namespaces and the launcher are in use: see
  [The standard library](programs.md#the-standard-library).
- **Integers are 62-bit, without bignums.** An integer result outside that range raises `integer overflow`, where
  Shen/Scheme goes on in bignums. Floats are IEEE doubles, as there. The module `bignum` gives
  [bignums](bignum.md), with operations of their own.
- **Sealing.** Internal kernel functions cannot be redefined, where Shen/Scheme accepts such definitions.
- **Numbers hash by value.** A float and an integer that are `=` have the same `hash`, where Shen/Scheme's tells them apart.
- **No `thread`.** Shen/Scheme's `(thread Frozen)` is not provided. [Isolates](isolates.md) run in parallel, each
  with a heap of its own.
- **Definitions are factorised,** as with `(factorise +)`: a guard that consecutive clauses share runs once, so
  guards should have no effects, and a vector pattern may read its first element before a clause that does not
  need it, which raises if that element was never set.
- **On Windows,** a few things differ: see [On Windows](getting-started.md#on-windows).

[docs/semantics.md](semantics.md) defines the behaviour in full, and
marks each difference with *Deviation*.
