\\ Save is terminal. Finish the header and checked wrappers before
\\ handing the same set of roots to the closed-program analysis.
(shen.x.namespace shen0.library
  (use shen-jit)
  (externals [*argv* fixnum])

(define entry -> 0)

(define name?
  [] -> true
  [C | Rest] ->
    (let N (string->n C)
      (and (or (and (>= N 97) (<= N 122)) (and (>= N 65) (<= N 90))
               (and (>= N 48) (<= N 57)) (= N 95))
           (name? Rest))))

(define valid-args?
  [] -> true
  [fixnum | More] -> (valid-args? More)
  _ -> false)

(define arguments
  0 _ -> []
  N [A | More] -> [A | (arguments (- N 1) More)])

(define check
  File [Name F Args fixnum] ->
    (let N (length Args)
         _ (shen-jit.function F)
      (if (and (<= N 4) (= (arity F) N))
          [Name F N]
          (error "~A: expected zero to four fixnums matching the arity of ~A" File F)))
    where (and (string? Name) (not (= Name "")) (name? (explode Name))
               (symbol? F) (valid-args? Args))
  File X -> (error "~A: invalid library export ~S" File X))

(define unique
  [] _ -> true
  [[Name | _] | Rest] Seen ->
    (if (element? Name Seen) (error "duplicate library export ~A" Name)
        (unique Rest [Name | Seen])))

(define write-entry
  H S [Name F N] ->
    (let Args (arguments N ["A" "B" "C" "D"])
         Values (append Args (arguments (- 4 N) ["0" "0" "0" "0"]))
         _ (pr (make-string "uintptr_t shen_export_~A(void *" Name) H)
         _ (map (/. A (pr ", int64_t" H)) Args)
         _ (pr ", int64_t *);c#10;" H)
         _ (pr (make-string "(c-export c#34;shen_export_~Ac#34; export-~A)~%(define export-~A {usize" Name Name Name) S)
         _ (map (/. A (pr " --> usize" S)) Args)
         _ (pr " --> usize --> usize}c#10;  Base " S)
         _ (map (/. A (pr (cn A " ") S)) Args)
         _ (pr (make-string "Out -> (invoke Base Out (bytes ~S) ~A" (str F) N) S)
         _ (map (/. A (pr (cn " " A) S)) Values)
      (pr "))c#10;" S)))

(define produce
  [Source Manifest Output Header Wrappers] ->
    (let _ (load Source)
         Rows (map (check Manifest) (read-from-string-unprocessed (read-file-as-string Manifest)))
         _ (if (= Rows []) (error "~A: no exports" Manifest) true)
         _ (unique Rows [])
         H (open Header out)
         S (open Wrappers out)
         _ (pr "#include <stdint.h>c#10;" H)
         _ (pr "uintptr_t shen_library_open(void **);c#10;" H)
         _ (pr "uintptr_t shen_library_close(void *);c#10;" H)
         _ (pr "(namespace interface (import (library invoke)))c#10;" S)
         _ (map (write-entry H S) Rows)
         _ (close H)
         _ (close S)
         _ (shen-jit.element-initialise)
      (shen-jit.save-closed Output entry [(map (/. R (nth 2 R)) Rows) []]))
  _ -> (error "usage: save-library.shen SOURCE EXPORTS OUTPUT HEADER WRAPPERS"))

(produce (tl (value *argv*))))
