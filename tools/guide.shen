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

(define lookup-or
  D K Default -> (trap-error (shen.<-dict D K) (/. E Default)))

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
                (if (lookup-or D Id false) (unique D Base (+ N 1))
                    (do (shen.dict-> D Id true) Id))))

(define number-heading
  D [heading N Xs] ->
    (let Slug (slug (md.plain Xs))
      (if (= Slug "") (error "guide: empty heading id for ~A" Xs)
          [heading N Xs (unique D Slug 0)]))
  _ Block -> Block)

(define page
  Path -> (let S (md.replace (read-text Path) "c#13;c#10;" "c#10;")
               D (shen.dict 64)
               Blocks (map (number-heading D) (md.parse S))
               _ (anchors D Blocks)
            [Path D Blocks S]))

(define blocks
  [_ _ Blocks _] -> Blocks)

(define source
  [_ _ _ S] -> S)

(define base
  Path -> (if (md.starts? Path "docs/") (md.part Path 5 (- (md.size Path) 3))
              (cn "app-" (hd (tl (md.split Path "/"))))))

(define page-file
  "guide" -> "index.html"
  Base -> (cn Base ".html"))

(define catalog
  [[heading 2 Title _] [ul _ Items] | Rest] D ->
    [[(md.plain Title) (map (topic D) Items)] | (catalog Rest D)]
  [[heading 2 _ _] | _] _ -> (error "guide: expected topic list")
  [_ | Rest] D -> (catalog Rest D)
  [] _ -> [])

(define topic
  D [[para [[link Label Path] | _]] | _] ->
    (let Full (cn "docs/" Path) Title (md.plain Label)
      (if (not (= (lookup-or D Full false) false)) (error "guide: duplicate ~A" Path)
          (do (shen.dict-> D Full Title) [(base Full) Title])))
  _ X -> (error "guide: invalid topic ~A" X))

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
  [""] Acc -> (cn (md.join "/" (reverse Acc)) "/")
  ["" | _] _ -> (error "guide: empty path component")
  [X | Rest] Acc -> (resolve Rest [X | Acc]))

(define local
  From Path -> (resolve (md.split (md.drop Path (md.size (repo))) "/") [])
                 where (md.starts? Path (repo))
  _ Path -> false where (or (md.starts? Path "https://") (md.starts? Path "http://")
                            (md.starts? Path "mailto:"))
  From "" -> From
  From Path -> (resolve (md.split Path "/") (tl (reverse (md.split From "/")))))

(define safe
  "" _ -> (error "guide: empty URL")
  S I -> (let C (md.byte S I)
           (cases (= C -1) true
                  (or (<= C 32) (element? C [34 60 62 92 127])) (error "guide: unsafe URL ~A" S)
                  true (safe S (+ I 1)))))

(define render-link
  [From Names Pages] Xs Url ->
    (let I (md.find Url 0 "#")
         Path (md.part Url 0 I)
         Frag (md.drop Url I)
         Full (local From Path)
         Ids (lookup-or Pages Full false)
         Title (lookup-or Names Full false)
         Label (md.plain Xs)
         Target (cases (or (= Full false) (= Path "")) Url
                       (not (= Ids false)) (cn (page-file (base Full)) Frag)
                       true (cat [(repo) Full Frag]))
         Text (if (and (not (= Title false)) (or (= Label Full) (= Label (md.drop Full 5))))
                  (esc Title) (inlines [From Names Pages] false Xs))
      (cat ["<a href=c#34;" (attr Target) "c#34;>" Text "</a>"])))

(define inlines
  C T Xs -> (cat (map (render-inline C T) Xs)))

(define render-inline
  _ T [code S] -> (tag "code" (if T (md.replace (esc S) "--&gt;" (span "arrow" "-->")) (esc S)))
  C _ [link Xs Url] -> (render-link C Xs Url)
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
  Template Groups Names Pages [Path _ [[heading 1 Title _] | Bs] _] ->
    (let Base (base Path)
         Current (if (md.starts? Path "example-apps/") "examples" Base)
         C [Path Names Pages]
         Toc (toc C Bs)
         Vars (shen.dict 12)
         _ (shen.dict-> Vars "" "$")
         _ (shen.dict-> Vars "doc" (not (= Base "guide")))
         _ (shen.dict-> Vars "pagetitle" (esc (md.plain Title)))
         _ (shen.dict-> Vars "title" (md.replace (inlines C false Title) "Shen/JIT" "Shen<i>/</i>JIT"))
         _ (shen.dict-> Vars "table-of-contents" (if (= Toc "") "" (tag "ul" Toc)))
         _ (shen.dict-> Vars "navigation" (md.join "c#10;" (map (group Current) Groups)))
         _ (shen.dict-> Vars "body" (md.join "c#10;" (body C [] Bs)))
      [(page-file Base) (template Template Vars [true])])
  _ _ _ _ [Path | _] -> (error "guide: missing title in ~A" Path))

\\ Search intentionally matches the existing raw-backtick scan. If a span
\\ is outside 2..48 characters its closing tick can start the next match.
\\ Work from the same input and numbered headings as the page.
(define strip
  [] -> []
  [X | Xs] -> (strip Xs) where (element? X (explode "()[]{}.,;:'c#34;"))
  Xs -> Xs)

(define token
  S -> (let First (first (explode (md.trim S)) [])
         (cat (reverse (strip (reverse (strip First)))))))

(define first
  [] Acc -> (reverse Acc)
  [X | _] Acc -> (reverse Acc) where (element? X [" " "c#9;" "c#10;"])
  [X | Xs] Acc -> (first Xs [X | Acc]))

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
  Page Url Title Prefix Lines ->
    (let Text (md.join "c#10;" (reverse Lines))
         Terms (terms (tl (md.split Text "`")) [] 0 [])
         K (md.trim (cn Prefix (md.join " " Terms)))
         Fields [["u" Url] ["p" Page] ["t" Title]]
      [object | (if (= K "") Fields (append Fields [["k" K]]))]))

(define headings
  [] -> []
  [[heading 1 _ _] | _] -> (error "guide: second level-one heading")
  [[heading N Xs Id] | Rest] -> [[(md.plain Xs) Id] | (headings Rest)]
  [_ | Rest] -> (headings Rest))

(define sections
  Page File Url Title Prefix [] [] Lines -> [(entry Page Url Title Prefix Lines)]
  Page File Url Title Prefix [[Next Id] | Hs] [S | Ss] Lines ->
    [(entry Page Url Title Prefix Lines) |
     (sections Page File (cat [File "#" Id]) Next "" Hs Ss [])] where (md.starts? S "#")
  Page File Url Title Prefix Hs [S | Ss] Lines ->
    (sections Page File Url Title Prefix Hs Ss [S | Lines]))

(define unfenced
  [S _ | Rest] -> [S | (unfenced Rest)]
  [S] -> [S])

(define index
  [Path _ [[heading 1 Xs _] | Bs] Source] ->
    (let Page (md.plain Xs)
         Base (base Path)
         File (page-file Base)
         Lines (md.split (cat (unfenced (md.split Source "```"))) "c#10;")
      (sections Page File File Page (cn Base " ") (headings Bs) (tl Lines) [])))

(define flatten-entries
  [] -> []
  [Xs | Rest] -> (append Xs (flatten-entries Rest)))

(define search
  Docs -> (cat ["window.SHEN_JIT_SEARCH=" (json.stringify (flatten-entries (map (function index) Docs)) []) ";c#10;"]))

(define save-page
  Dir [File S] -> (write (cn Dir File) S))

\\ The title reserves its slug for duplicate numbering but is not a section.
(define register-rendered
  D [Path Ids [[heading 1 _ Id] | _] _] ->
    (do (shen.dict-> Ids Id false) (shen.dict-> D Path Ids))
  _ [Path | _] -> (error "guide: missing title in ~A" Path))

(define register
  D [Path Ids _ _] -> (shen.dict-> D Path Ids))

\\ Checks on the source tree. Keep the independent Python checks as an
\\ oracle while this is experimental. Auxiliary pages are never rendered.
(define anchors
  D [anchor Id _] -> (if (lookup-or D Id false) (error "guide: duplicate anchor ~A" Id)
                         (shen.dict-> D Id true))
  D [pre _ _] -> true
  D [X | Xs] -> (do (anchors D X) (anchors D Xs))
  _ _ -> true)

(define aliases
  Ids Path [[anchor Id "section-link"] | Rest] ->
    (if (lookup-or Ids Id false) (aliases Ids Path Rest)
        (error "guide: no bookmark ~A in ~A" Id Path))
  Ids Path [_ | Rest] -> (aliases Ids Path Rest)
  _ _ [] -> true)

(define check-topic
  Pages [[para [[link _ Path] | Tail]] | _] ->
    (let Ids (lookup-or Pages (cn "docs/" Path) false)
      (if (= Ids false) (error "guide: unknown topic ~A" Path)
          (aliases Ids Path Tail))))

(define check-group
  Pages [ul _ Items] -> (map (check-topic Pages) Items)
  _ _ -> true)

(define check-link
  From Pages Url ->
    (let _ (safe Url 0)
         I (md.find Url 0 "#")
         Full (local From (md.part Url 0 I))
         Ids (lookup-or Pages Full false)
      (cases (= Full false) true
             (< (md.find Full 0 ":") (md.size Full)) (error "~A: unsupported URL ~A" From Url)
             (= Ids false) (if (ok Full (fs.exists? Full)) true (error "~A: missing ~A" From Url))
             (>= (+ I 1) (md.size Url)) true
             (lookup-or Ids (md.drop Url (+ I 1)) false) true
             true (error "~A: broken fragment ~A" From Url))))

(define links
  P D [link Label Url] -> (do (check-link P D Url) (links P D Label))
  P D [pre _ _] -> true
  P D [X | Xs] -> (do (links P D X) (links P D Xs))
  _ _ _ -> true)

(define contains?
  S P -> (< (md.find S 0 P) (md.size S)))

(define check-page
  Names Pages [P _ Blocks S] ->
    (let Text (cat (unfenced (md.split S "```")))
      (cases (and (md.starts? P "docs/") (not (= P "docs/guide.md")) (= (lookup-or Names P false) false))
               (error "guide: unlisted topic ~A" P)
             (or (contains? Text "development-log.md") (contains? Text "development-log/")
                 (contains? Text "overrides.md")) (error "guide: private document mentioned in ~A" P)
             true (links P Pages Blocks))))

(define check-extra
  Index Pages [P _ Blocks _] ->
    (if (and (md.starts? P "docs/development-log/")
             (not (contains? Index (cat ["](" (md.drop P 5) ")"]))))
        (error "guide: log index missing ~A" P) (links P Pages Blocks)))

(define coverage
  [P _ _ S] -> (if (md.starts? P "docs/") S ""))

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
  Docs Extra Names ->
    (let Pages (shen.dict 128)
         _ (map (register Pages) (append Docs Extra))
         _ (map (check-page Names Pages) Docs)
         _ (map (check-extra (source (hd Extra)) Pages) Extra)
         Text (md.join "c#10;" (map (function coverage) Docs))
      (ok "lib" (fs.walk "lib" [] (check-module Text)))))

(define generate
  Dir Paths Other ->
    (let Start (get-time unix)
         Template (md.split (read-text "site/template.html") "$")
         Docs (map (function page) Paths)
         Parsed (get-time unix)
         Pages (shen.dict 128)
         _ (map (register-rendered Pages) Docs)
         Names (shen.dict 128)
         Groups (catalog (blocks (hd Docs)) Names)
         _ (map (check-group Pages) (blocks (hd Docs)))
         _ (check Docs (map (function page) Other) Names)
         Checked (get-time unix)
         Html (map (render Template Groups Names Pages) Docs)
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
