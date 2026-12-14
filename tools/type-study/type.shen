\\ A check owns its proof tree. Only the first failing path is retained.
\\ The continuation can be called and then fail in a later premise.
\\ Such a goal succeeded, even when backtracking returns false.
(define source-type.new
  Path -> (address-> (address-> (address-> (absvector 3) 0 Path) 1 false) 2 []))

(define source-type.node
  Parent Edge -> (source-type.new [Edge | (<-address Parent 0)]))

(define source-type.rule
  P N -> (do (address-> P 0 [N]) (address-> P 2 [])))

\\ Snapshot only the failed premise, before its caller unbinds the
\\ hypothesis. A failed operator belongs to its curried application.
(define source-type.evidence
  [Path _ [call F N]] Here _ A _ B ->
    [(shen.deref A B) [call F (+ N 1)]]
    where (let Edge (source-type.tail (+ N 1) Path)
            (and (cons? Edge) (= 1 (hd Edge)) (shen-jit.same? Here (tl Edge))))
  [] _ X A H B ->
    (let T (shen.deref A B)
         Y (shen.lazyderef X B)
      (cond ((shen.freshterm? Y)
             (let Entry (assoc Y (shen.deref H B))
               [T [bound (<-address Y 1) (nth 3 Entry)]]))
            ((or (number? Y) (string? Y) (boolean? Y)) [T [literal Y]])
            ((symbol? Y) [T [call Y 0]])
            ((and (cons? Y) (= lambda (hd Y))) [T partial])
            ((and (cons? Y) (= type (hd Y))) [T [annotation (shen.deref (nth 3 Y) B)]])
            (true [])))
  [_ | Evidence] _ _ _ _ _ -> Evidence)

\\ Retain the first path, but drop its explanation if another
\\ attempt at that occurrence disagrees. Never revive lost evidence.
(define source-type.miss
  Parent P X A H B ->
    (let Prev (<-address Parent 2)
         Child (<-address P 2)
         Path (if (empty? Child) (<-address P 0) (hd Child))
         Fact (trap-error (source-type.evidence Child (<-address P 0) X A H B)
                 (/. Ignore []))
      (cond ((empty? Prev) (address-> Parent 2 [Path | Fact]))
            ((and (= Path (hd Prev)) (not (= Fact (tl Prev))))
             (address-> Parent 2 [Path]))
            (true []))))

(define source-type.check
  X A -> (let Root (source-type.new [])
              Result (trap-error (study.copy.shen.typecheck Root X A)
                       (/. E (source-type.failed X Root (error-to-string E))))
           (do (if (= Result false)
                   (shen.dict-> (value study.table) source-type.rejected [X | (<-address Root 2)]) [])
               Result)))

\\ A non-definition can return false instead of raising. Let work-through
\\ decide whether the around-check accepted it before reporting anything.
(define source-type.reject
  X -> (trap-error (shen.type-error)
         (/. E (let Failure (study.bucket (value study.table) source-type.rejected)
                    Message (error-to-string E)
                    _ (if (cons? Failure) (shen.dict-rm (value study.table) source-type.rejected) [])
                 (simple-error
                   (if (and (cons? Failure) (shen-jit.same? X (hd Failure)))
                       (trap-error (source-type.report X (tl Failure) Message) (/. Ignore Message)) Message))))))

\\ The same atom may occur many times. Identify the cell holding it in
\\ the original list, then look it up by the parent's start and index.
\\ Both tables have the same lifetime as the file's other occurrences.
(define source-type.token
  Start End Cell ->
    (study.remember (study.bucket (value study.table) source-type.tokens)
                           Cell [Start End written]) where (tc?)
  _ _ Cell -> Cell)

(define source-type.tail
  1 X -> X
  N [_ | Xs] -> (source-type.tail (- N 1) Xs)
  _ [] -> [])

(define source-type.atom
  X I [Start _ written] ->
    (let D (value study.table)
         Raw (study.bucket D Start)
         Tokens (study.bucket D source-type.tokens)
         Cell (source-type.tail I Raw)
      (if (and (cons? Cell) (not (empty? Tokens)) (= (length Raw) (length X))
               (= (hd Cell) (nth I X)))
          (study.lookup Cell (study.bucket Tokens Cell)) []))
  _ _ _ -> [])

(define source-type.child
  X I Path Fallback ->
    (let Y (nth I X)
         Site (if (cons? Y) (study.site Y) (source-type.atom X I (study.site X)))
      (if (empty? Site) Fallback (source-type.walk Y Path Site))))

\\ In ((F A) B), edge 1 denotes a prefix without a written span.
\\ A failure to type F itself belongs to the whole application.
(define source-type.prefix
  X N [1 | Rest] Site -> (source-type.prefix X (- N 1) Rest Site) where (> N 2)
  X N [2 | Rest] Site ->
    (let Hit (source-type.child X N Rest Site)
         F (hd X)
      (if (and (= 4 (length Hit)) (shen-jit.same? (nth N X) (nth 4 Hit))
               (symbol? F) (not (variable? F)))
          (append Hit [F (- N 1)]) Hit))
  X 2 [1] Site -> (append Site [X])
  _ _ _ Site -> Site)

(define source-type.walk
  X [] Site -> (append Site [X])
  X [I | Rest] Site ->
    (cond ((= I 0) Site)
          ((shen.special? (hd X)) (if (<= I (length X)) (source-type.child X I Rest Site) Site))
          ((shen.extraspecial? (hd X)) Site)
          (true (source-type.prefix X (length X) [I | Rest] Site)))
    where (and (cons? X) (number? I) (= (nth 3 Site) written))
  _ _ Site -> Site)

\\ Select a written rule before freshening, using the checker's counter.
\\ The rule grammar is part of the reviewed compiler contract.
(define source-type.rules
  X [Arrow Action | More] I First N Role Path Site ->
    (let Guard (and (cons? More) (= where (hd More)) (cons? (tl More)))
         Next (+ I (if Guard 4 2))
      (cond ((> N 1) (source-type.rules X (if Guard (tl (tl More)) More) Next Next (- N 1) Role Path Site))
            ((and (number? Role) (<= Role (- I First)))
             (source-type.child X (+ First (- Role 1)) [] Site))
            ((= Arrow <-) (source-type.child X (+ I 1) [] Site))
            ((and (= Role guard) Guard) (source-type.child X (+ I 3) Path Site))
            ((= Role body) (source-type.child X (+ I 1) Path Site))
            (true Site)))
    where (element? Arrow [-> <-])
  X [_ | More] I First N Role Path Site -> (source-type.rules X More (+ I 1) First N Role Path Site)
  _ [] _ _ _ _ _ Site -> Site)

(define source-type.signature
  X [End | More] I N Role Path Site -> (source-type.rules X More I I N Role Path Site) where (= End (intern "}"))
  X [_ | More] I N Role Path Site -> (source-type.signature X More (+ I 1) N Role Path Site)
  _ [] _ _ _ _ Site -> Site)

(define source-type.position
  X [N Role | Path] Site -> (source-type.signature X X 2 N Role Path Site)
       where (and (number? N) (cons? Site) (= written (nth 3 Site)) (= define (hd X)))
  X [top | Path] Site -> (source-type.walk X Path Site) where (cons? Site)
  _ _ Site -> Site)

(define source-type.failed
  X Root Message ->
    (simple-error (if (and (cons? (<-address Root 0))
                 (= Message (make-string "type error in rule ~A of ~A~%" (hd (<-address Root 0)) (nth 2 X))))
            (trap-error (source-type.report X (<-address Root 2) Message) (/. Ignore Message)) Message)))

(define source-type.report
  X Failure Message ->
    (let Path (if (empty? Failure) [] (reverse (hd Failure)))
         Custom (difference (map (fn hd) (value shen.*datatypes*)) (shen-jit.module.image-rules))
         \\ User rules have no reliable child index. Stop at the
         \\ enclosing body, guard or pattern.
         Safe (cond ((or (empty? Custom) (empty? Path)) Path)
                    ((= top (hd Path)) [top])
                    ((cons? (tl Path)) [(hd Path) (nth 2 Path)])
                    (true []))
         Hit (source-type.position X Safe (study.site X))
      (if (cons? Hit)
          (let Site [(hd Hit) (nth 2 Hit) (nth 3 Hit)]
               Record (study.location Site)
               Hint (if (and (empty? Custom) (= written (nth 3 Site)) (>= (length Hit) 4)
                             (or (= (hd Path) top) (element? (nth 2 Path) [body guard])))
                        (trap-error (source-type.explain Hit (tl Failure)) (/. Ignore "")) "")
            (make-string "~A~%  @ ~A~A" Message Record (if (= Hint "") "" (cn " " Hint)))) Message)))

\\ Restrict display to ground, familiar types. In particular a proof
\\ variable or a fresh rigid type can occur inside a compound type.
(define source-type.ground?
  [list T] -> (source-type.ground? T)
  [A --> B] -> (and (source-type.ground? A) (source-type.ground? B))
  T -> (element? T [number string boolean symbol]))

(define source-type.result
  T 0 -> T
  [_ --> T] N -> (source-type.result T (- N 1))
  _ _ -> [])

\\ The checked loader has the rectified type before any body is
\\ checked, including forward references. Keep one entry per name.
\\ A later declare or destroy outside the loader invalidates it by
\\ identity. Never execute a user signature to explain an error.
(define source-type.declare
  F T -> (let Result (declare F T)
           (do (shen.dict-> (value source-type.declarations) F
                            [(assoc F (value shen.*sigf*)) | T])
               Result)))

(define source-type.destroy
  F -> (let D (value source-type.declarations)
         (do (if (cons? (shen-jit.dict-find D F)) (shen.dict-rm D F) [])
             (destroy F))))

\\ Read a trusted image signature on its own trail only after rejection.
\\ The annotator's function-type would consume inferences and names.
(define source-type.declared
  F N ->
    (let Current (assoc F (value shen.*sigf*))
         Saved (study.bucket (value source-type.declarations) F)
      (cond ((empty? Current) [])
            ((and (cons? Saved) (shen-jit.same? (hd Saved) Current))
             (source-type.result (tl Saved) N))
            ((shen-jit.same? Current (assoc F (value source-type.signatures)))
             (let B (shen-jit.new-prolog-vector) V (shen.newpv B)
               (shen.sigf Current V B (@v true (@v 0 (vector 0))) 0
                 (freeze (source-type.result (shen.deref V B) N)))))
            (true []))))

(define source-type.detail
  X [literal X] -> (cond ((number? X) [number ", found a numeric literal"])
                         ((string? X) [string ", found a string literal"])
                         (true [boolean ", found a boolean literal"]))
  X [bound X T] -> [T (make-string ", but ~A is bound to ~R" X T)]
    where (and (variable? X) (source-type.ground? T))
  [type _ T] [annotation T] -> [T (make-string ", but the annotation specifies ~R" T)]
    where (source-type.ground? T)
  [F | Args] [call F N] ->
    (let T (source-type.declared F N)
      (if (source-type.ground? T) [T (make-string ", but ~A is declared to return ~R" F T)] []))
    where (= N (length Args))
  _ _ -> [])

(define source-type.hint
  [lambda Y [F Arg Y]] [Expected partial] Start ->
    (source-type.hint [F Arg] [Expected [call F 1]] Start)
    where (= [F Arg] (study.bucket (value study.table) Start))
  X [Expected Fact] _ ->
    (let Detail (source-type.detail X Fact)
      (if (and (cons? Detail) (not (= Expected (hd Detail))))
          (make-string "Expected ~R~A." Expected (nth 2 Detail)) ""))
    where (source-type.ground? Expected)
  _ _ _ -> "")

\\ Only explain an argument when its immediate written call declares
\\ that exact type. A polymorphic parameter may be constrained elsewhere.
(define source-type.reason
  [F N] [Expected _] ->
    (let Arrow (source-type.declared F (- N 1))
      (if (and (cons? Arrow) (= (nth 2 Arrow) -->) (= (hd Arrow) Expected))
          (make-string "~%    Argument ~A of ~A requires ~R." N F Expected) ""))
  _ _ -> "")

(define source-type.explain
  [Start _ _ X | Context] Failure ->
    (let Hint (source-type.hint X Failure Start)
      (if (= Hint "") ""
          (cn Hint (trap-error (source-type.reason Context Failure) (/. Ignore ""))))))
