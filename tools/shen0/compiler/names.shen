\\ Append function names to a finished executable, for debuggers, crash
\\ reports and profilers. No format loads them, so the code, its
\\ addresses and what it maps stay as they were. Each entry of Names is
\\ [Name At Size], ascending, At relative to the code at file offset Entry.
(shen.x.namespace shen0.machine
  (use shen-jit)
  (externals [macos])
  (export names.append)

(define names.room
  [] -> 0
  [[Name _ _] | Rest] -> (+ 1 (shen-jit.bytes-length Name) (names.room Rest)))

\\ Copy Image into a larger zero-filled one.
(define names.grow
  Image Size -> (shen-jit.copy-bytes (shen-jit.bytes Size) 0 Image 0 (shen-jit.bytes-length Image)))

\\ Write each name at To, in the string table at Strings, and its
\\ record at I. Entry is what the format adds to a code offset.
(define names.write
  _ _ _ _ _ _ [] -> []
  Record B Entry I Strings To [[Name At Size] | Rest] ->
    (let N (shen-jit.bytes-length Name)
         _ (shen-jit.copy-bytes B To Name 0 N)
         Next (Record B I (- To Strings) (+ Entry At) Size)
      (names.write Record B Entry Next Strings (+ To N 1) Rest)))

\\ A section table holds .text, the symbols, their names and its own names.
(define names.elf
  Image Entry Code Names ->
    (let Start (image.align (shen-jit.bytes-length Image) 8)
         Count (+ 1 (length Names))
         Strings (+ Start (* 24 Count))
         Room (+ 1 (names.room Names))
         Titles (+ Strings Room)
         Table (image.align (+ Titles 33) 8)
         B (names.grow Image (+ Table 320))
         _ (names.write (function names.elf-symbol) B Entry
                        (+ Start 24) Strings (+ Strings 1) Names)
         _ (shen-jit.copy-bytes B (+ Titles 1) (shen-jit.string->bytes ".text") 0 5)
         _ (shen-jit.copy-bytes B (+ Titles 7) (shen-jit.string->bytes ".symtab") 0 7)
         _ (shen-jit.copy-bytes B (+ Titles 15) (shen-jit.string->bytes ".strtab") 0 7)
         _ (shen-jit.copy-bytes B (+ Titles 23) (shen-jit.string->bytes ".shstrtab") 0 9)
         _ (names.elf-section B (+ Table 64) 1 1 6 Entry Entry Code [0 0 4 0])
         _ (names.elf-section B (+ Table 128) 7 2 0 0 Start (* 24 Count) [3 Count 8 24])
         _ (names.elf-section B (+ Table 192) 15 3 0 0 Strings Room [0 0 1 0])
         _ (names.elf-section B (+ Table 256) 23 3 0 0 Titles 33 [0 0 1 0])
         _ (image.le B 40 8 Table)
         _ (image.le B 58 2 64)
         _ (image.le B 60 2 5)
         _ (image.le B 62 2 4)
      B))

(define names.elf-symbol
  B I Name At Size ->
    (do (image.pair B I Name (+ 2 65536))
        (image.le B (+ I 8) 8 At)
        (image.le B (+ I 16) 8 Size)))

(define names.elf-section
  B I Name Type Flags Address Offset Size [Link Info Align Each] ->
    (do (image.pair B I Name Type)
        (image.le B (+ I 8) 8 Flags)
        (image.le B (+ I 16) 8 Address)
        (image.le B (+ I 24) 8 Offset)
        (image.le B (+ I 32) 8 Size)
        (image.pair B (+ I 40) Link Info)
        (image.le B (+ I 48) 8 Align)
        (image.le B (+ I 56) 8 Each)))

\\ The writer ends a file with _main, the imports and their strings.
\\ Local symbols go before them, and their names after the old ones.
\\ I is the __LINKEDIT command, which grows with the file.
(define names.macho
  Image Entry Names ->
    (let I (if (= Entry 640) 256 408)
         Link (shen-jit.u32 Image (+ I 40))
         Old (shen-jit.u32 Image (+ I 128))
         Count (shen-jit.u32 Image (+ I 132))
         From (shen-jit.u32 Image (+ I 136))
         Kept (- (shen-jit.bytes-length Image) From)
         Locals (length Names)
         Strings (+ From (* 16 Locals))
         Size (image.align (+ Strings Kept (names.room Names)) 8)
         B (shen-jit.copy-bytes (shen-jit.bytes Size) 0 Image 0 Old)
         _ (shen-jit.copy-bytes B (+ Old (* 16 Locals)) Image Old (* 16 Count))
         _ (shen-jit.copy-bytes B Strings Image From Kept)
         _ (names.write (function names.macho-symbol) B Entry
                        Old Strings (+ Strings Kept) Names)
         _ (image.le B (+ I 32) 8 (image.align (- Size Link) 16384))
         _ (image.le B (+ I 48) 8 (- Size Link))
         _ (image.le B (+ I 132) 4 (+ Count Locals))
         _ (image.pair B (+ I 136) Strings (- Size Strings))
         _ (image.pair B (+ I 152) 0 Locals)
         _ (image.pair B (+ I 160) Locals 1)
         _ (image.pair B (+ I 168) (+ Locals 1) (- Count 1))
      B))

(define names.macho-symbol
  B I Name At _ ->
    (do (image.pair B I Name 270)
        (image.le B (+ I 8) 8 (+ 4294967296 At))))

\\ COFF symbols are static functions in the first section, .text. The
\\ string table starts with its own length.
(define names.pe
  Image Names ->
    (let Start (shen-jit.bytes-length Image)
         Strings (+ Start (* 18 (length Names)))
         Room (+ 4 (names.room Names))
         B (names.grow Image (+ Strings Room))
         _ (names.write (function names.pe-symbol) B 0 Start Strings (+ Strings 4) Names)
         _ (image.le B Strings 4 Room)
         _ (image.pair B 140 Start (length Names))
      B))

(define names.pe-symbol
  B I Name At _ ->
    (do (image.pair B I 0 Name)
        (image.pair B (+ I 8) At (+ 1 (* 32 65536)))
        (image.le B (+ I 16) 2 3)))

\\ Machine is an ELF or COFF machine number, or macos.
(define names.append
  _ Image _ _ [] -> Image
  macos Image Entry _ Names -> (names.macho Image Entry Names)
  34404 Image _ _ Names -> (names.pe Image Names)
  _ Image Entry Code Names -> (names.elf Image Entry Code Names)))

(shen.x.namespace shen0
  (use shen0.machine => machine)
  (use shen-jit)
  (externals [r-save c-entry main macos sys.restorer])
  (export name-functions descending)

\\ Walk backwards through the start table. The synthetic restorer is
\\ emitted last but prepended to it.
(define descending
  [[sys.restorer At] | Rest] -> [[sys.restorer At] | (reverse Rest)]
  Starts -> (reverse Starts))

(define spelling
  [r-save | _] -> "sys.save-registers"
  [c-entry F _] -> (cn (spelling F) ".c-entry")
  F -> (str F) where (symbol? F)
  F -> (make-string "~R" F))

(define spelled
  macos S -> (shen-jit.string->bytes (cn "_" S))
  _ S -> (shen-jit.string->bytes S))

\\ Code before the first body is startup.
(define named
  _ [] 0 Names -> Names
  Machine [] End Names -> [[(spelled Machine "_start") 0 End] | Names]
  Machine [[_ At] | Rest] At Names -> (named Machine Rest At Names)
  Machine [[F At] | Rest] End Names ->
    (named Machine Rest At [[(spelled Machine (spelling F)) At (- End At)] | Names]))

\\ On macOS _main already names the entry point, either startup code
\\ or main itself.
(define bodies-named
  macos [[_ 0] | _] Names -> (remove (assoc (spelled macos "main") Names) Names)
  macos _ Names -> (tl Names)
  _ _ Names -> Names)

(define name-functions
  Options _ _ _ Image _ -> Image where (element? "--strip" Options)
  _ _ _ _ Image [] -> Image
  _ Machine Entry Code Image Starts ->
    (let Names (named Machine (descending Starts) Code [])
      (machine.names.append Machine Image Entry Code (bodies-named Machine Starts Names)))))
