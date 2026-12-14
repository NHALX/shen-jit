\\ Read a source index once, then annotate printed frames on standard input.
\\ No access to the program, Tree-sitter or paths supplied in the index.
(shen.x.namespace source-trace
  (use shen-jit)
  (use bytes)
  (use buffer)
  (use io)
  (use json)
  (import result ok err)
  (externals [*argv* null object])

(define checked-input
  _ (:ok B) -> B
  Path (:err E) -> (error "~A: ~A" Path (io.error-message E)))

(define field
  Pairs Key -> (let P (assoc Key Pairs) (if (cons? P) (hd (tl P)) null)))

\\ Do not introduce control characters from a filename or source string.
(define printable
  S -> (= (bytes.span S 0 (shen-jit.bytes-length S) (value *printable*)) (shen-jit.bytes-length S))
       where (string? S)
  _ -> false)

(define remember
  Table [object | Pairs] ->
    (let Kind (field Pairs "kind")
         Name (field Pairs "qualified")
         File (field Pairs "file")
         Line (json.integer (field Pairs "line"))
         Text (field Pairs "excerpt")
      (cond ((or (not (string? Kind)) (not (string? File)) (< Line 1))
             (error "source-trace: expected a definition index"))
            ((or (not (= Kind "define")) (= Name null)) [])
            ((not (string? Name)) (error "source-trace: expected a qualified name"))
            (true (let Old (shen-jit.dict-find Table Name)
                       (shen.dict-> Table Name [[File Line Text] | (if (cons? Old) (tl Old) [])])))))
  _ _ -> (error "source-trace: expected a definition index"))

(define rows
  _ _ End End -> true
  Table B Start End ->
    (let Stop (bytes.find (buffer.owner B) Start End 10)
         _ (remember Table (json.decode (buffer.slice B (- Start (buffer.offset B)) (- Stop Start)) []))
      (if (= Stop End) true (rows Table B (+ Stop 1) End))))

\\ sj_trace_text prints up to 64 bytes of the name, then an optional
\\ repetition count. Even an exact 64-byte match may be a truncated name.
(define suffix
  (@s " (" Rest) -> (let N (shen-jit.bytes-length Rest)
                         I (bytes.span Rest 0 N (value *digits*))
                       (if (> I 0) (after-count (shen-jit.bytes->string Rest I (- N I))) false))
  S -> (origin S))

(define after-count
  (@s " times)" More) -> (origin More)
  _ -> false)

(define origin
  "" -> []
  (@s " @ " File) -> File where (not (= "" File))
  _ -> false)

\\ An explicit origin must match exactly, even with just one candidate.
(define candidates
  [] _ -> []
  _ false -> []
  [_ | Entries] [] -> Entries
  [_ | Entries] File -> (mapcan (/. E (if (= (hd E) File) [E] [])) Entries))

(define frame
  Table (@s "  in " Rest) ->
    (let N (shen-jit.bytes-length Rest)
         I (bytes.find Rest 0 N 32)
         Name (shen-jit.bytes->string Rest 0 I)
      (if (and (> I 0) (< I 64) (not (= Name "?")))
          (let File (suffix (shen-jit.bytes->string Rest I (- N I)))
            [(string? File) | (candidates (shen-jit.dict-find Table Name) File)]) []))
  _ _ -> [])

(define annotation
  [Tracked [File Line Text]] Newline ->
    (if (printable File)
        (do (if Tracked (output ":~A" Line) (output " @ ~A:~A" File Line))
            (if (and (printable Text) (not (= Text "")))
                (output "~A    ~A" Newline Text) []))
        [])
  [_ _ _ | _] _ -> (pr " (ambiguous definition)" (stoutput))
  _ _ -> [])

(define finish-line
  Table B N Ending ->
    (let Line (shen-jit.bytes->string B 0 N)
         _ (pr Line (stoutput))
         _ (annotation (frame Table Line) (if (= Ending "") "c#10;" Ending))
      (pr Ending (stoutput))))

\\ A trace frame fits in 608 bytes. Stream longer lines unchanged.
(define copy-rest
  -1 -> false
  C -> (do (write-byte C (stoutput))
           (if (= C 10) true (copy-rest (read-byte (stinput))))))

(define trace-loop
  Table B N ->
    (let C (read-byte (stinput))
      (cond ((= C -1) (finish-line Table B N ""))
            ((= C 10) (do (if (and (> N 0) (= (shen-jit.u8 B (- N 1)) 13))
                              (finish-line Table B (- N 1) "c#13;c#10;")
                              (finish-line Table B N "c#10;"))
                          (trace-loop Table B 0)))
            ((= N 608) (do (shen-jit.write-bytes B 0 N (stoutput))
                          (if (copy-rest C) (trace-loop Table B 0) [])))
            (true (do (shen-jit.u8! B N C) (trace-loop Table B (+ N 1)))))))

(define main
  [_ Path] ->
    (let Table (shen.dict 4096)
         _ (set *printable* (bytes.class [[32 126] [128 255]]))
         _ (set *digits* (bytes.class [[48 57]]))
         B (checked-input Path (io.read-file Path 67108864))
         _ (rows Table B (buffer.offset B) (buffer.end B))
      (trace-loop Table (shen-jit.bytes 608) 0))
  _ -> (error "usage: shen-jit script tools/source-trace.shenmod DEFINITIONS.jsonl"))

(main (value *argv*))
)
