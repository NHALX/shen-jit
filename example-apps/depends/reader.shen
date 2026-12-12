\\ Closed builds cannot evaluate externals or invoke the full macro registry.
\\ Use the kernel's namespace tables and name resolution with literal externals.
(shen.x.namespace depends
  (use shen)
  (use shen.x.namespaces => ns)
  (externals [datalog.macro numbers.fixnum-literal result.let-ok-macro
              shen-jit.struct.schema shen-jit.struct.anonymous? shen-jit.struct.member shen-jit.struct.struct-syntax?
              %make => export externals import null protect read-from-string-unprocessed shadow
              shen.x.namespace use with-externals])

(define literal-names
  [] -> []
  [cons S Rest] -> [S | (literal-names Rest)] where (symbol? S)
  _ -> (error "computed externals need a regular build"))

(define qualify
  [protect X] _ _ _ -> [protect X]
  [with-externals Names Form] Owner Scope Ext ->
    (qualify Form Owner Scope (union (literal-names Names) Ext))
  [H | T] Owner Scope Ext ->
    (let Head (qualify H Owner Scope Ext)
         _ (ns.check-introduced Head T Owner Scope)
      [Head | (map (/. X (qualify X Owner Scope Ext)) (ns.syntax-arguments Head T))])
  X _ (@p _ Imports) Ext -> (tl (assoc X Imports))
    where (and (cons? (assoc X Imports)) (not (element? X Ext)))
  X Owner (@p Uses _) Ext ->
    (let Found (ns.use-name X Uses)
      (if (cons? Found)
          (ns.exported (hd (tl Found)) (intern (tl (tl Found))))
          (shen.intern-in-package Owner X)))
    where (shen.internal? X Owner Ext)
  X _ _ _ -> X)

(define namespace-forms
  N [[use M] | Fs] U I E X -> (namespace-forms N Fs (ns.add-use M M U) I E X)
  N [[use M => A] | Fs] U I E X -> (namespace-forms N Fs (ns.add-use M A U) I E X)
  N [[import M | Names] | Fs] U I E X ->
    (namespace-forms N Fs U (ns.add-imports (ns.imports M (ns.renames Names)) I) E X)
  N [[shadow | Names] | Fs] U I E X ->
    (namespace-forms N Fs U (ns.add-imports (ns.shadows (str N) Names) I) E X)
  N [[export | Names] | Fs] U I E X ->
    (namespace-forms N Fs U I (append E (ns.renames Names)) X)
  N [[externals Names] | Fs] U I E X ->
    (namespace-forms N Fs U I E (union (ns.external-symbols (literal-names Names)) X))
  N Fs U I E X ->
    (let Owner (str N) Scope (@p U I)
         Body (ns.body-forms Fs)
         _ (ns.check-imports I X)
         _ (ns.check-definitions Body Owner I X)
         Table (map (/. Pair [(tl Pair) | (qualify (hd Pair) Owner Scope X)]) E)
         _ (ns.publish N Table)
      (map (/. Form (qualify Form Owner Scope X)) Body)))

\\ Expand common expression forms with the kernel's own helpers. Declaration
\\ macros can evaluate code and are outside the closed reader.
(define expression
  [output S | Args] -> [pr (shen.mkstr S Args) [stoutput]]
  [error S | Args] -> [simple-error (shen.mkstr S Args)]
  [make-string S | Args] -> (shen.mkstr S Args)
  [pr S] -> [pr S [stoutput]]
  [read] -> [read [stinput]]
  [input] -> [input [stinput]]
  [lineread] -> [lineread [stinput]]
  [read-byte] -> (shen.process-read-byte)
  [nl] -> [nl 1]
  [let | Args] -> (shen.process-let [let | Args])
  [/. | Args] -> (shen.process-lambda [/. | Args])
  [cases | Args] -> (shen.process-cases [cases | Args])
  X -> X)

\\ Read only the schema attribute. Unknown constructors in input files remain as written.
(define constructor
  [Head Name | Args] ->
    (let Schema (trap-error (get Name shen-jit.struct.schema) (/. E []))
      (if (and (cons? Schema) (shen-jit.struct.anonymous? (hd (tl Schema))))
          [(shen-jit.struct.member Name %make) | Args] [Head Name | Args]))
    where (shen-jit.struct.struct-syntax? Head)
  Form -> Form)

(set *expressions* [(function expression) (function constructor) (function datalog.macro)
                    (function numbers.fixnum-literal) (function result.let-ok-macro)])

(define source-form
  [package null _ | Forms] -> (mapcan (function source-form) Forms)
  [package Name Names | Forms] ->
    (mapcan (function source-form) (shen.package-symbols (str Name) (literal-names Names) Forms))
  [shen.x.namespace Name | Forms] ->
    (mapcan (function source-form) (namespace-forms Name Forms [] [] [] []))
  Form -> (let Fs (value *expressions*) [(shen.macroexpand-h Form Fs Fs [])]))

(define closed-forms
  File -> (mapcan (function source-form) (read-from-string-unprocessed (read-file-as-string File))))
)
