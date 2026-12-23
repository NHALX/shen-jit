(shen.x.namespace shen0.proof
  (import shen0 put?)
  (use smt)
  (externals [add array-view binary eq ge gt i l le local lt mul n pair shadow
              size sub usize wide widen])
  (export safe?)

\\ Pass --smt to compile.shen or macos.shen for additional bounds
\\ proofs during lowering. Source admission and access order stay fixed.
\\ Scope is one body, with at most 24 enclosing guards and bindings
\\ and a solver budget of 256 per query. No byte contents are assumed.
\\ Treat unsigned inputs and view lengths as unbounded natural numbers.
\\ Only a checked refutation of the exact counterexample permits elision.
(define valid?
  Query Result -> (and (smt.unsat? Result) (smt.check-proof Query (smt.proof Result))))

(define prove?
  Budget Facts Goal ->
    (let Query (append Facts [[not Goal]])
      (valid? Query (smt.check-within Budget Query))))

\\ Names refer to immutable values. Give each lexical binding a distinct
\\ identity even when its initializer is a call or a mutable read.
(define local-id
  X Env -> (let Row (assoc X Env)
             (if (= Row []) (cn "arg." (str X)) (nth 2 Row))))

(define view-length
  [local pair X] Env -> (local-id X Env)
  [array-view _ N] _ -> N
  [Op B _ _] Env -> (view-length B Env) where (put? Op)
  _ _ -> [])

(define atom
  [local usize X] Env -> (local-id X Env)
  [size B] Env -> (view-length B Env)
  [wide 0 K] _ -> K
  _ _ -> [])

\\ One operation on an atom and a low literal. A wrapped result need
\\ not equal its integer expression. Outside the exact interval leave
\\ the fresh word unconstrained. This also covers unsigned underflow.
(define operator
  add -> +
  sub -> -
  mul -> *
  lt -> <
  le -> <=
  gt -> >
  ge -> >=
  eq -> =)

(define term
  [binary usize Op A [wide 0 K]] Env ->
    (let X (atom A Env)
      (if (= X []) [] [(operator Op) X K]))
    where (element? Op [add sub mul])
  E Env -> (atom E Env))

(define term-value
  [] Name Facts -> [Name Facts]
  [Op A K] Name Facts ->
    (let T [Op A K]
      [Name [[<= 0 A] [or [< T 0] [> T 4294967295] [= Name T]] | Facts]])
  Atom _ Facts -> [Atom Facts])

(define guard
  Truth [binary usize Op A B] Env Facts ->
    (let X (atom A Env)
         Y (atom B Env)
         Test [(operator Op) X Y]
      (if (or (= X []) (= Y []))
          Facts
          [[<= 0 X] [<= 0 Y] (if Truth Test [not Test]) | Facts]))
    where (element? Op [lt le gt ge eq])
  _ _ _ Facts -> Facts)

\\ Decode outermost first. A let initializer still sees the old name.
(define binding-term
  usize V Env -> (term V Env)
  pair V Env -> (view-length V Env)
  _ _ _ -> [])

(define path
  [] Env Facts -> [Env Facts]
  [[shadow X T V] | More] Env Facts ->
    (let Term (binding-term T V Env)
         Val (term-value Term (cn "let." (str (length Env))) Facts)
      (path More [[X (hd Val)] | Env] (nth 2 Val)))
  [[shadow X] | More] Env Facts ->
    (path More [[X (cn "let." (str (length Env)))] | Env] Facts)
  [[Truth Test] | More] Env Facts ->
    (path More Env (guard Truth Test Env Facts))
    where (boolean? Truth))

(define index?
  Budget Limit Index [Env Facts] ->
    (let L (atom Limit Env)
         T (term Index Env)
      (if (or (= L []) (= T []))
          false
          (let Value (term-value T "index" Facts)
               I (hd Value)
            (prove? Budget [[<= 0 I] [<= 0 L] | (nth 2 Value)] [< I L])))))

\\ widen-loop matches the complete byte loop. On its success path I < L
\\ makes the subtraction exact. The end fits in L, itself a machine word.
(define check
  Budget widen _ _ ->
    (prove? Budget [[<= 0 i] [< i l] [< 0 n] [<= n [- l i]]]
                  [and [<= [+ i n] l] [< [- [+ i n] 1] l]])
  Budget Limit Index Path ->
    (if (> (length Path) 24)
        false
        (index? Budget Limit Index (path (reverse Path) [] []))))

(define safe?
  Limit Index Path -> (check 256 Limit Index Path)))
