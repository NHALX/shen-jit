\\ PE32+ for a position-independent Windows x64 console program.
\\ File offsets equal RVAs. The IAT and import names occupy their
\\ own read-only section between instructions and mutable globals.
(shen.x.namespace shen0.machine
  (use shen0 => core)
  (use shen-jit)

(define dll
  [Library _] -> Library
  _ -> "kernel32.dll")

(define symbol-name
  [_ Name] -> Name
  Name -> Name)

(define group
  Lib Name [] -> [[Lib Name]]
  Lib Name [[Lib | Names] | More] -> [[Lib Name | Names] | More]
  Lib Name [Other | More] -> [Other | (group Lib Name More)])

(define imports
  [] Seen Groups -> Groups
  [[Name _] | Rest] Seen Groups ->
    (imports Rest Seen Groups) where (element? Name Seen)
  [[Name _] | Rest] Seen Groups ->
    (imports Rest [Name | Seen] (group (dll Name) Name Groups)))

(define write-ascii
  _ I [] -> (+ I 1)
  B I [X | Rest] -> (write-ascii B (image.le B I 1 X) Rest))

\\ Each library has a zero-terminated lookup table and a parallel
\\ address table. The loader fills the second one with call targets.
(define symbols
  _ _ _ _ I [] Index -> [I Index]
  B Entry Lookup Slot I [Name | Rest] Index ->
    (let _ (image.le B Lookup 8 I)
         _ (image.le B Slot 8 I)
         Next (write-ascii B (+ I 2) (bytes (symbol-name Name)))
      (symbols B Entry (+ Lookup 8) (+ Slot 8) (image.align Next 2) Rest
               [[Name (- Slot Entry)] | Index])))

(define descriptors
  _ _ _ _ _ I [] Index -> [I Index]
  B Entry Row Lookup Slot I [[Lib | Names] | More] Index ->
    (let _ (image.le B Row 4 Lookup)
         _ (image.pair B (+ Row 12) I Slot)
         Start (image.align (write-ascii B I (bytes Lib)) 2)
         Result (symbols B Entry Lookup Slot Start Names Index)
         Size (* 8 (+ 1 (length Names)))
      (descriptors B Entry (+ Row 20) (+ Lookup Size) (+ Slot Size)
                   (hd Result) More (nth 2 Result))))

(define patch
  _ [] _ -> []
  B [[Name At] | Rest] Index ->
    (do (shen-jit.u32! B (+ At 2) (- (nth 2 (assoc Name Index)) (+ At 6)))
        (patch B Rest Index)))

(define section
  B I Name RVA Used Raw Flags ->
    (do (write-ascii B I (bytes Name))
        (image.pair B (+ I 8) Used RVA)
        (image.pair B (+ I 16) Raw (if (= Raw 0) 0 RVA))
        (image.le B (+ I 36) 4 Flags)))

\\ DOS stub offset 128. The 240-byte optional header starts at
\\ 152, with its sixteen directory entries at 264.
(define headers
  B Entry Text Imports Rows Slot Slots End RW File Mem ->
    (let Data (image.align File 4096)
         Count (if (= Mem 0) 2 3)
         Size (+ RW (image.align Mem 4096))
      (do (image.le B 0 2 23117)
          (image.pair B 60 128 0)
          (image.le B 128 4 17744)
          (image.le B 132 2 34404)
          (image.le B 134 2 Count)
          (image.le B 148 2 240)
          (image.le B 150 2 34)
          (image.le B 152 2 523)
          (image.pair B 156 (- Imports Entry) (+ (- RW Imports) Data))
          (image.le B 164 4 (if (> Mem Data) (- Mem Data) 0))
          (image.pair B 168 Entry Entry)
          (image.le B 176 8 5368709120)
          (image.pair B 184 4096 4096)
          (image.le B 192 2 6)
          (image.le B 200 2 6)
          (image.pair B 208 Size Entry)
          (image.le B 220 2 3)
          (image.le B 222 2 33120)
          (image.le B 224 8 8388608)
          (image.le B 232 8 65536)
          (image.le B 240 8 1048576)
          (image.le B 248 8 4096)
          (image.le B 260 4 16)
          (image.pair B 272 Imports Rows)
          (image.pair B 360 Slot Slots)
          \\ One empty relocation block. All internal references
          \\ are RIP-relative, including calls through the IAT.
          (image.pair B 304 End 8)
          (image.pair B End Entry 8)
          (section B 392 ".text" Entry Text (- Imports Entry) 1610612768)
          (section B 432 ".idata" Imports (- (+ End 8) Imports) (- RW Imports) 1073741888)
          (if (= Mem 0) [] (section B 472 ".data" RW Mem Data 3221225536)))))

(define string-room
  Names -> (sum (map (/. Name (+ 4 (length (bytes (symbol-name Name))))) Names)))

(define pe
  C Lit Layout -> (pe-image C Lit Layout [] []))

(define pe-image
  C Lit [File Mem _] Exports Name ->
    (let Entry 4096
         Code (core.position C)
         Text (+ Code Lit)
         Imports (image.align (+ Entry Text) 4096)
         Calls (core.code.imports C)
         Groups (imports Calls [] [])
         Names (mapcan (/. G G) Groups)
         Rows (* 20 (+ 1 (length Groups)))
         Lookup (image.align (+ Imports Rows) 8)
         Slots (* 8 (length Names))
         Slot (+ Lookup Slots)
         Start (+ Slot Slots)
         \\ Bound padded hint/name entries before allocating the
         \\ file so writable zero-fill need not appear on disk.
         End (image.align (+ Start (string-room Names)) 4)
         Base (+ End 8)
         Limit (if (= Exports []) Base (+ Base (dll-room Exports Name)))
         RW (image.align Limit 4096)
         B (shen-jit.bytes (+ RW (image.align File 4096)))
         Result (descriptors B Entry Imports Lookup Slot Start Groups [])
         _ (patch (core.code.buffer C) Calls (nth 2 Result))
         _ (headers B Entry Text Imports Rows Slot Slots End RW File Mem)
         _ (if (= Exports []) []
               (dll-exports B Base Limit Imports Entry Name Exports))
      (core.fill-image C B Entry RW (+ Entry Code)))))
