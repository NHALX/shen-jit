# Type error locations

When a checked file fails to typecheck, Shen/JIT shows where in the file the error is, under the checker's
message. Take `bad.shen`:

```shen
(define fine
  {number --> number}
  X -> (+ X 1))

(define bad
  {number --> number}
  X -> (+ X "oops"))
```

Loading it with typechecking on gives:

```
$ shen-jit eval -e '(tc +)' -l bad.shen
true
(fn fine) : (number --> number)
shen-jit: uncaught error: type error in rule 1 of bad
  @ bad.shen:7:13 [98,104) Expected number, found a string literal.
    Argument 2 of + requires number.
```

The place is a line and a column, then the bytes it covers, from the start of the file. A place inside
what a macro wrote is marked `(expansion)`. An explanation follows where what was expected and what is there
instead are both plain: `number`, `string`, `boolean`, `symbol` and lists and functions of those. Other
types, such as `fixnum` or a struct, get the place alone.

This works for `load` under `(tc +)`, in the REPL or in a script, for `eval -l`, and for the `tc+` sources of
a module loaded with `-m`, `module.use` or `module.load`. Where the error cannot be placed, the message is
the checker's alone, as it is for an expression entered at the REPL, which has no file.

## What it changes

Nothing for code that typechecks: the checker only does more after it fails. While the checker checks a
form that `load` or the REPL read, and only then, Shen/JIT sets the kernel's `shen.*type-failure-hook*`, so
that the checker checks a definition or an expression that failed a second time and gives the hook what it
tried. If that error reaches the top, the REPL or the launcher loads the `type-errors` module and reads the
file again to place it. The file must not have changed in between. A `typecheck` that running code calls,
such as `refine`'s or `input+`'s, is checked once, as before.

The error itself is the checker's: a program that catches it with `trap-error` sees the same message as
before, and nothing is printed. A hook you set yourself stays set, and then Shen/JIT places nothing. With
`(spy +)`, the checker shows its goals as before and nothing is placed.
