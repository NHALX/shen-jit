\\ make guide-native. Parse each page once. Add ids to the heading nodes
\\ before the contents, search index, links and sections can disagree.

(shen.x.namespace guide
  (use markdown => md)
  (use bytes)
  (use buffer)
  (use io)
  (use fs)
  (use json)
  (use result)
  (externals [*argv* heading para pre ul ol table code link anchor right object continue])
  (export main)

(define ok
  _ (:result.ok X) -> X
  Path (:result.err E) -> (error "~A: ~A" Path (io.error-message E)))

(define read-text
  P -> (buffer.string (ok P (io.read-file P 16777216))))

(define write
  Path S -> (ok Path (io.write-file Path (buffer.from-string S))))

(define cat
  Ss -> (md.join "" Ss))

(define lookup
  D K -> (trap-error (shen.<-dict D K) (/. E false)))

(define esc
  S -> (md.replace (md.replace (md.replace S "&" "&amp;") "<" "&lt;") ">" "&gt;"))

(define attr
  S -> (md.replace (esc S) "c#34;" "&quot;"))

(define tag
  Name Body -> (cat ["<" Name ">" Body "</" Name ">"]))

(define span
  Class S -> (cat ["<span class=c#34;" Class "c#34;>" (esc S) "</span>"]))

(define slug
  S -> (slug-at (bytes.lower S) 0 "" false))

(define digit?
  C -> (and (>= C 48) (<= C 57)))

(define slug-at
  S I Acc Space ->
    (let C (md.byte S I)
      (cases (= C -1) Acc
             (> C 127) (slug-at S (+ I 1) (cn Acc (n->string C)) false)
             (element? C [32 9]) (slug-at S (+ I 1) (if Space Acc (cn Acc "-")) true)
             (or (and (>= C 97) (<= C 122)) (digit? C) (= C 45) (= C 95))
               (slug-at S (+ I 1) (cn Acc (n->string C)) false)
             true (slug-at S (+ I 1) Acc false))))

(define unique
  D Base N -> (let Id (if (= N 0) Base (cat [Base "-" (str N)]))
                (if (lookup D Id) (unique D Base (+ N 1))
                    (do (shen.dict-> D Id true) Id))))

(define number-heading
  D [heading N Xs] ->
    (let Slug (slug (md.plain Xs))
      (if (= Slug "") (error "guide: empty heading id for ~A" Xs)
          [heading N Xs (unique D Slug 0)]))
  _ Block -> Block)

\\ A block marked include names Markdown that tools/perf_history.py writes into build/: its
\\ blocks take its place, numbered with the page's. The search index, like the Python one,
\\ reads the page's source, so it pairs that with the page's own blocks, which leave them out.
(define number-part
  Ids [pre "include" [Path]] -> [included (map (number-heading Ids) (md.parse (unix-lines (read-text Path))))]
  Ids Block -> (number-heading Ids Block))

(define part-blocks
  [included Blocks] -> Blocks
  Block -> [Block])

(define own-blocks
  [included _] -> []
  Block -> [Block])

(define unix-lines
  S -> (md.replace S "c#13;c#10;" "c#10;"))

(define page
  Pages Published Path ->
    (let S (unix-lines (read-text Path))
         Ids (shen.dict 64)
         Parts (map (number-part Ids) (md.parse S))
         Blocks (mapcan (function part-blocks) Parts)
         _ (anchors Ids Blocks)
         _ (if Published (hide-title Path Ids Blocks) true)
         _ (shen.dict-> Pages Path Ids)
      [Path Blocks S (mapcan (function own-blocks) Parts)]))

\\ The title reserves its slug for duplicate numbering but is not a section.
(define hide-title
  _ Ids [[heading 1 _ Id] | _] -> (shen.dict-> Ids Id false)
  Path _ _ -> (error "guide: missing title in ~A" Path))

(define blocks
  [_ Blocks _ _] -> Blocks)

(define source
  [_ _ S _] -> S)

(define base
  Path -> (if (md.starts? Path "docs/") (md.part Path 5 (- (md.size Path) 3))
              (cn "app-" (hd (tl (md.split Path "/"))))))

(define page-file
  "guide" -> "index.html"
  Base -> (cn Base ".html"))

(define catalog
  [[heading 2 Title _] [ul _ Items] | Rest] Names Pages ->
    [[(md.plain Title) (map (topic Names Pages) Items)] | (catalog Rest Names Pages)]
  [[heading 2 _ _] | _] _ _ -> (error "guide: expected topic list")
  [[ul | _] | _] _ _ -> (error "guide: expected topic group heading")
  [_ | Rest] Names Pages -> (catalog Rest Names Pages)
  [] _ _ -> [])

(define topic
  Names Pages [[para [[link Label Path] | Tail]] | _] ->
    (let Full (cn "docs/" Path) Title (md.plain Label) Ids (lookup Pages Full)
      (cases (= Ids false) (error "guide: unknown topic ~A" Path)
             (= (lookup Names Full) false)
               (do (aliases Ids Path Tail) (shen.dict-> Names Full Title) [(base Full) Title])
             true (error "guide: duplicate ~A" Path)))
  _ _ X -> (error "guide: invalid topic ~A" X))

(define nav-item
  Current [Base Title] ->
    (cat ["<li><a href=c#34;" (attr (page-file Base)) "c#34;"
            (if (= Base Current) " aria-current=c#34;pagec#34;" "") ">" (esc Title) "</a></li>"]))

(define group
  Current [Title Items] ->
    (cat ["<details" (if (element? Current (map (function hd) Items)) " open" "")
            "><summary>" (esc Title) "</summary><ul>"
            (cat (map (nav-item Current) Items)) "</ul></details>"]))

(define repo
  -> "https://github.com/tizoc/shen-jit/blob/main/")

(define resolve
  [] Acc -> (md.join "/" (reverse Acc))
  [".." | Rest] [_ | Acc] -> (resolve Rest Acc)
  [".." | _] [] -> (error "guide: path leaves repository")
  ["." | Rest] Acc -> (resolve Rest Acc)
  [""] [] -> ""
  [""] Acc -> (cn (md.join "/" (reverse Acc)) "/")
  ["" | _] _ -> (error "guide: empty path component")
  [X | Rest] Acc -> (resolve Rest [X | Acc]))

(define local
  From Path -> (resolve (md.split (md.drop Path (md.size (repo))) "/") [])
                 where (md.starts? Path (repo))
  _ Path -> false where (or (md.starts? Path "https://") (md.starts? Path "http://")
                            (md.starts? Path "mailto:"))
  _ Path -> (error "guide: unsupported URL ~A" Path) where (contains? (hd (md.split Path "/")) ":")
  From "" -> From
  From Path -> (resolve (md.split Path "/") (tl (reverse (md.split From "/")))))

(define safe
  "" _ -> (error "guide: empty URL")
  S I -> (let C (md.byte S I)
           (cases (= C -1) true
                  (or (<= C 32) (element? C [34 60 62 92 127])) (error "guide: unsafe URL ~A" S)
                  true (safe S (+ I 1)))))

(define render-link
  [From Names Published] T Xs Url ->
    (let I (md.find Url 0 "#")
         Path (md.part Url 0 I)
         Frag (md.drop Url I)
         Full (local From Path)
         Title (lookup Names Full)
         Label (md.plain Xs)
         Target (cases (or (= Full false) (= Path "")) Url
                       (= Full "docs/architecture.html") (cn "architecture.html" Frag)
                       (lookup Published Full) (cn (page-file (base Full)) Frag)
                       true (cat [(repo) Full Frag]))
         Text (if (and (not (= Title false)) (or (= Label Full) (= Label (md.drop Full 5))))
                  (esc Title) (inlines [From Names Published] T Xs))
      (cat ["<a href=c#34;" (attr Target) "c#34;>" Text "</a>"])))

(define inlines
  C T Xs -> (cat (map (render-inline C T) Xs)))

\\ The slash in the name takes the logo's colour in a title's text, as site/guide.lua gives it,
\\ but not in its code or a link's address.
(define title
  C Xs -> (cat (map (/. X (if (string? X)
                              (md.replace (esc X) "Shen/JIT" "Shen<i>/</i>JIT")
                              (render-inline C false X)))
                    Xs)))

(define render-inline
  _ T [code S] -> (tag "code" (if T (md.replace (esc S) "--&gt;" (span "arrow" "-->")) (esc S)))
  C T [link Xs Url] -> (render-link C T Xs Url)
  _ _ [anchor Id Class] ->
    (cat ["<a id=c#34;" (attr Id) "c#34;" (if (= Class "") "" (cat [" class=c#34;" (attr Class) "c#34;"])) "></a>"])
  C T [Kind Xs] -> (tag (str Kind) (inlines C T Xs))
  _ _ S -> (esc S))

(define comment
  S I -> (if (= I (md.size S)) (esc S)
             (cn (esc (md.part S 0 I)) (span "c" (md.drop S I)))))

(define shell
  S I -> (let J (md.find S I "#")
           (if (or (= J (md.size S)) (and (> J 0) (element? (md.byte S (- J 1)) [32 9])))
               (comment S J) (shell S (+ J 1)))))

(define prompt
  S I -> (let C (md.byte S I)
           (cases (digit? C) (prompt S (+ I 1))
                  (and (> I 1) (element? C [43 45]) (= (md.byte S (+ I 1)) 41))
                    (cn (span "p" (md.part S 0 (+ I 2))) (esc (md.drop S (+ I 2))))
                  true (span "o" S))))

(define line
  _ "" -> ""
  "repl" S -> (if (md.starts? S "(") (prompt S 1) (span "o" S))
  "shen" S -> (comment S (md.find S 0 "c#92;c#92;"))
  "sh" S -> (shell S 0)
  _ S -> (esc S))

(define reference?
  [] -> true
  [[[[code _] | _] | _] | Rows] -> (reference? Rows)
  _ -> false)

(define numeric?
  [] -> true
  [right | As] -> (numeric? As)
  _ -> false)

(define cells
  _ _ [] [] [] -> ""
  C Tag [Label | Labels] [A | As] [Cell | Cells] ->
    (cat ["<" Tag (if (= A right) " style=c#34;text-align: right;c#34;" "")
            (if (= Label "") "" (cat [" data-label=c#34;" (attr Label) "c#34;"]))
            ">" (inlines C true Cell) "</" Tag ">"
            (cells C Tag Labels As Cells)]))

(define row
  C Labels As Cells -> (tag "tr" (cells C "td" Labels As Cells)))

(define render-table
  C H As Rows ->
    (let N (length H)
         Labelled (and (> N 2) (not (numeric? (tl As))))
         Class (cases Labelled " class=c#34;labelledc#34;"
                      (and (= N 2) (reference? Rows)) " class=c#34;referencec#34;"
                      true "")
         Empty (map (/. X "") H)
         Labels (if Labelled (map (function md.plain) H) Empty)
      (cat ["<div class=c#34;widec#34;><table" Class "><thead><tr>"
              (cells C "th" Empty As H) "</tr></thead><tbody>"
              (cat (map (row C Labels As) Rows)) "</tbody></table></div>"])))

(define block
  C Loose [para Xs] -> (let S (inlines C false Xs) (if Loose (tag "p" S) S))
  \\ A block marked chart names an SVG file, made by tools/perf_history.py, to put in the page.
  _ _ [pre "chart" [Path]] -> (read-text Path)
  _ _ [pre Lang Lines] -> (tag "pre" (tag "code" (md.join "c#10;" (map (line Lang) Lines))))
  C _ [table H As Rows] -> (render-table C H As Rows)
  C _ [Kind Loose Items] ->
    (cat [(if (= Kind ol) "<ol type=c#34;1c#34;>" "<ul>")
            (cat (map (/. Blocks (tag "li" (md.join "c#10;" (map (block C Loose) Blocks)))) Items))
            "</" (str Kind) ">"]))

(define close-sections
  [N | Ns] Level -> (cn "</section>" (close-sections Ns Level)) where (>= N Level)
  _ _ -> "")

(define open-section
  [N | Ns] L -> (open-section Ns L) where (>= N L)
  Ns L -> [L | Ns])

(define body
  _ N [] -> [(close-sections N 2)]
  C N [[heading L Xs Id] | Bs] ->
    [(cat [(close-sections N L) "<section id=c#34;" Id "c#34; class=c#34;level" (str L) "c#34;>"
             (tag (cn "h" (str L)) (inlines C false Xs))]) | (body C (open-section N L) Bs)]
  C N [B | Bs] -> [(block C true B) | (body C N Bs)])

(define toc
  _ [] -> ""
  C [[heading 2 Xs Id] | Rest] ->
    (cat ["<li><a href=c#34;#" Id "c#34; id=c#34;toc-" Id "c#34;>" (inlines C false Xs)
            "</a></li>" (toc C Rest)])
  C [_ | Rest] -> (toc C Rest))

\\ Interpret the template's substitutions and nested conditionals. Data
\\ inserted here is never reparsed, even if it contains dollar signs.
(define template
  [S] _ [true] -> S
  [S "if(doc)" | Rest] Vars [On | Stack] ->
    (cn (if On S "") (template Rest Vars [(and On (shen.<-dict Vars "doc")) On | Stack]))
  [S "if(table-of-contents)" | Rest] Vars [On | Stack] ->
    (cn (if On S "") (template Rest Vars [(and On (not (= "" (shen.<-dict Vars "table-of-contents")))) On | Stack]))
  [S "else" | Rest] Vars [On Parent | Stack] ->
    (cn (if On S "") (template Rest Vars [(and Parent (not On)) Parent | Stack]))
  [S "endif" | Rest] Vars [On Parent | Stack] ->
    (cn (if On S "") (template Rest Vars [Parent | Stack]))
  [S Key | Rest] Vars [On | Stack] ->
    (cn (if On (cn S (shen.<-dict Vars Key)) "") (template Rest Vars [On | Stack])))

(define render
  Template Groups Names Published [Path [[heading 1 Title _] | Bs] _ _] ->
    (let Base (base Path)
         Current (if (md.starts? Path "example-apps/") "examples" Base)
         C [Path Names Published]
         Toc (toc C Bs)
         Vars (shen.dict 12)
         _ (shen.dict-> Vars "" "$")
         _ (shen.dict-> Vars "doc" (not (= Base "guide")))
         _ (shen.dict-> Vars "pagetitle" (esc (md.plain Title)))
         _ (shen.dict-> Vars "title" (title C Title))
         _ (shen.dict-> Vars "table-of-contents" (if (= Toc "") "" (tag "ul" Toc)))
         _ (shen.dict-> Vars "navigation" (md.join "c#10;" (map (group Current) Groups)))
         _ (shen.dict-> Vars "body" (md.join "c#10;" (body C [] Bs)))
      [(page-file Base) (template Template Vars [true])]))

\\ Match the Python indexer's raw backtick pairs. After a rejected span,
\\ its closing tick may open the next match, even in ordinary prose.
\\ The first token ends at a space, tab or newline. Strip punctuation at both ends.
(define token
  Text -> (let S (md.trim Text)
               End (bytes.span S 0 (md.size S) (bytes.class [[0 8] [11 31] [33 255]]))
               Punctuation (bytes.class ["()[]{}.,;:'c#34;"])
               I (bytes.span S 0 End Punctuation)
            (md.part S I (bytes.span-back S I End Punctuation))))

(define terms
  _ _ 24 Acc -> (reverse Acc)
  [S | Ss] Seen N Acc ->
    (let Word (token S)
         Key (bytes.lower Word)
         Len (md.size Word)
      (if (or (< Len 2) (> Len 40) (element? Key Seen))
          (terms (tl Ss) Seen N Acc)
          (terms (tl Ss) [Key | Seen] (+ N 1) [Word | Acc])))
    where (and (cons? Ss) (>= (md.size S) 2) (<= (md.size S) 48))
  [_ | Ss] Seen N Acc -> (terms Ss Seen N Acc)
  [] _ _ Acc -> (reverse Acc))

(define entry
  Page Url Title Prefix Section ->
    (let Text (md.drop Section (md.find Section 0 "c#10;"))
         Terms (terms (tl (md.split Text "`")) [] 0 [])
         K (md.trim (cn Prefix (md.join " " Terms)))
         Fields [["u" Url] ["p" Page] ["t" Title]]
      [object | (if (= K "") Fields (append Fields [["k" K]]))]))

\\ Pair raw sections with the numbered headings that supply their targets.
(define sections
  _ _ [] [] -> []
  _ _ [[heading 1 _ _] | _] _ -> (error "guide: second level-one heading")
  Page File [[heading _ Xs Id] | Bs] [S | Ss] ->
    [(entry Page (cat [File "#" Id]) (md.plain Xs) "" S) | (sections Page File Bs Ss)]
  _ _ [[heading | _] | _] [] -> (error "guide: missing search section")
  _ _ [] _ -> (error "guide: extra search section")
  Page File [_ | Bs] Ss -> (sections Page File Bs Ss))

\\ Drop the text between pairs of fences, as the Python checks' pattern does:
\\ an unpaired last fence stays, with what follows it.
(define unfenced
  [S T] -> [S "```" T]
  [S _ | Rest] -> [S | (unfenced Rest)]
  Ss -> Ss)

(define index
  [Path _ Text [[heading 1 Xs _] | Bs]] ->
    (let Page (md.plain Xs)
         Base (base Path)
         File (page-file Base)
         Parts (md.split (md.trim Text) "c#10;#")
      [(entry Page File Page (cn Base " ") (hd Parts)) | (sections Page File Bs (tl Parts))]))

(define search
  Docs -> (cat ["window.SHEN_JIT_SEARCH=" (json.stringify (mapcan (function index) Docs) []) ";c#10;"]))

(define save-page
  Dir [File S] -> (write (cn Dir File) S))

\\ Checks on the source tree. Keep the independent Python checks as an
\\ oracle while this is experimental. Auxiliary pages are never rendered.
(define anchors
  D [anchor Id _] -> (if (lookup D Id) (error "guide: duplicate anchor ~A" Id)
                         (shen.dict-> D Id true))
  D [pre _ _] -> true
  D [X | Xs] -> (do (anchors D X) (anchors D Xs))
  _ _ -> true)

(define aliases
  Ids Path [[anchor Id "section-link"] | Rest] ->
    (if (lookup Ids Id) (aliases Ids Path Rest)
        (error "guide: no bookmark ~A in ~A" Id Path))
  Ids Path [_ | Rest] -> (aliases Ids Path Rest)
  _ _ [] -> true)

(define check-link
  From Pages Url ->
    (let _ (safe Url 0)
         I (md.find Url 0 "#")
         Full (local From (md.part Url 0 I))
         Ids (lookup Pages Full)
      (cases (= Full false) true
             (< (md.find Full 0 ":") (md.size Full)) (error "~A: unsupported URL ~A" From Url)
             (= Ids false) (if (or (= Full "") (ok Full (fs.exists? Full))) true (error "~A: missing ~A" From Url))
             (>= (+ I 1) (md.size Url)) true
             (lookup Ids (md.drop Url (+ I 1))) true
             true (error "~A: broken fragment ~A" From Url))))

(define links
  P D [link Label Url] -> (do (check-link P D Url) (links P D Label))
  P D [pre _ _] -> true
  P D [X | Xs] -> (do (links P D X) (links P D Xs))
  _ _ _ -> true)

(define contains?
  S P -> (< (md.find S 0 P) (md.size S)))

(define check-page
  Names Pages [P Blocks S Own] ->
    (let Text (cat (unfenced (md.split S "```")))
      (cases (and (md.starts? P "docs/") (not (= P "docs/guide.md")) (= (lookup Names P) false))
               (error "guide: unlisted topic ~A" P)
             (or (contains? Text "development-log.md") (contains? Text "development-log/")
                 (contains? Text "overrides.md")) (error "guide: private document mentioned in ~A" P)
             true (do (links P Pages Blocks) [P Blocks Text Own]))))

(define check-extra
  Index Pages [P Blocks _ _] ->
    (if (and (md.starts? P "docs/development-log/")
             (not (contains? Index (cat ["](" (md.drop P 5) ")"]))))
        (error "guide: log index missing ~A" P) (links P Pages Blocks)))

(define coverage
  [P _ S _] -> (if (md.starts? P "docs/") S ""))

(define check-module
  Text Info Depth ->
    (let P (fs.path Info)
      (if (= (fs.extension P) ".shenmod")
          (let Source (read-text P)
               I (+ (md.until Source 0 "(name") 5)
               Name (md.trim (md.part Source I (md.until Source I ")")))
            (if (contains? Text Name) continue (error "guide: undocumented module ~A" Name)))
          continue)))

(define check
  Docs Extra Names Pages ->
    (let _ (map (check-extra (source (hd Extra)) Pages) Extra)
         Text (md.join "c#10;" (map (function coverage) Docs))
         _ (ok "lib" (fs.walk "lib" [] (check-module Text)))
      (map (check-page Names Pages) Docs)))

(define generate
  Dir Paths Other ->
    (let Start (get-time unix)
         Template (md.split (read-text "site/template.html") "$")
         Pages (shen.dict 128)
         Sources (map (page Pages true) Paths)
         Parsed (get-time unix)
         Names (shen.dict 128)
         Groups (catalog (blocks (hd Sources)) Names Pages)
         Extra (map (page Pages false) Other)
         Docs (check Sources Extra Names Pages)
         Checked (get-time unix)
         Published (shen.dict 128)
         _ (map (/. Path (shen.dict-> Published Path true)) Paths)
         Html (map (render Template Groups Names Published) Docs)
         Rendered (get-time unix)
         Index (search Docs)
         Indexed (get-time unix)
         _ (write (cn Dir "search-index.js") Index)
         _ (map (save-page Dir) Html)
      (output "~A pages, read/parse ~A, checks ~A, render ~A, index ~A, write ~A s~%"
              (length Docs) (- Parsed Start) (- Checked Parsed) (- Rendered Checked)
              (- Indexed Rendered) (- (get-time unix) Indexed))))

(define args
  ["--check" | Extra] Paths -> (generate "build/guide-native/" (reverse Paths) Extra)
  [P | Rest] Paths -> (args Rest [P | Paths])
  [] _ -> (error "usage: guide-tool docs/guide.md TOPICS... --check docs/development-log.md OTHERS..."))

(define main
  -> (args (tl (value *argv*)) []))

)
