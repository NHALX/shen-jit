(target "core.shen")

\\ All parameters of a fixed-arity lambda are in scope in its body.
(prepend-rules find-free-vars
  Bound [shen-jit.lambda Params Body] -> (find-free-vars (append Params Bound) Body))

\\ A matching lambda shadows X. A matching let still evaluates its value
\\ outside the binding. A pattern can be replaced as a whole, so check
\\ its variables too when crossing a fixed-arity lambda.
(override beta)

(define beta
  X W X -> W
  _ _ Form -> Form where (not (cons? Form))
  X _ [lambda X Body] -> [lambda X Body]
  X W [let X Value Body] -> [let X (beta X W Value) Body]
  X W [shen-jit.lambda Params Body] ->
    [shen-jit.lambda Params
      (if (or (element? X Params) (and (cons? X) (cons? (intersection Params (extract-vars X)))))
          Body
          (beta X W Body))]
  X W Form -> (shen-jit.beta-parts X W Form 32))

(target "macros.shen")

\\ Walk children in source order, leaving registered source forms intact.
(override source-macro-walk)

(define source-macro-walk
  F X [] -> (walk F X)
  F X _ -> (F X) where (not (cons? X))
  _ X H -> X where (cons? (source-form-handler X H))
  F X H -> (F (shen-jit.walk-parts F X H 32)))
