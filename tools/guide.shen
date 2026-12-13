\\ make guide-native. Parse each page once. Add ids to the heading nodes
\\ before the contents, search index, links and sections can disagree.

(define guide.ok
  _ (:result.ok X) -> X
  Path (:result.err E) -> (error "~A: ~A" Path (io.error-message E)))

(define guide.read
  P -> (buffer.string (guide.ok P (io.read-file P 16777216))))

(define guide.write
  Path S -> (guide.ok Path (io.write-file Path (buffer.from-string S))))

(define guide.cat
  Ss -> (markdown.join "" Ss))

(define guide.get
  D K Default -> (trap-error (shen.<-dict D K) (/. E Default)))

(define guide.esc
  S -> (markdown.replace (markdown.replace (markdown.replace S "&" "&amp;") "<" "&lt;") ">" "&gt;"))

(define guide.attr
  S -> (markdown.replace (guide.esc S) "c#34;" "&quot;"))

(define guide.tag
  Name Body -> (guide.cat ["<" Name ">" Body "</" Name ">"]))

(define guide.span
  Class S -> (guide.cat ["<span class=c#34;" Class "c#34;>" (guide.esc S) "</span>"]))

(define guide.slug
  S -> (guide.slug-at (bytes.lower S) 0 "" false))

(define guide.digit?
  C -> (and (>= C 48) (<= C 57)))

(define guide.slug-at
  S I Acc Space ->
    (let C (markdown.byte S I)
      (cases (= C -1) Acc
             (> C 127) (guide.slug-at S (+ I 1) (cn Acc (n->string C)) false)
             (element? C [32 9]) (guide.slug-at S (+ I 1) (if Space Acc (cn Acc "-")) true)
             (or (and (>= C 97) (<= C 122)) (guide.digit? C) (= C 45) (= C 95))
               (guide.slug-at S (+ I 1) (cn Acc (n->string C)) false)
             true (guide.slug-at S (+ I 1) Acc false))))

(define guide.unique
  D Base N -> (let Id (if (= N 0) Base (guide.cat [Base "-" (str N)]))
                (if (guide.get D Id false) (guide.unique D Base (+ N 1))
                    (do (shen.dict-> D Id true) Id))))

(define guide.number
  D [heading N Xs] ->
    (let Slug (guide.slug (markdown.plain Xs))
      (if (= Slug "") (error "guide: empty heading id for ~A" Xs)
          [heading N Xs (guide.unique D Slug 0)]))
  _ Block -> Block)

(define guide.page
  Path -> (let S (markdown.replace (guide.read Path) "c#13;c#10;" "c#10;")
               D (shen.dict 64)
               Blocks (map (guide.number D) (markdown.parse S))
               _ (guide.anchors D Blocks)
            [Path D Blocks S]))

(define guide.blocks
  [_ _ Blocks _] -> Blocks)

(define guide.source
  [_ _ _ S] -> S)

(define guide.base
  Path -> (if (markdown.starts? Path "docs/") (markdown.part Path 5 (- (markdown.size Path) 3))
              (cn "app-" (hd (tl (markdown.split Path "/"))))))

(define guide.file
  "guide" -> "index.html"
  Base -> (cn Base ".html"))

(define guide.catalog
  [[heading 2 Title _] [ul _ Items] | Rest] D ->
    [[(markdown.plain Title) (map (guide.topic D) Items)] | (guide.catalog Rest D)]
  [[heading 2 _ _] | _] _ -> (error "guide: expected topic list")
  [_ | Rest] D -> (guide.catalog Rest D)
  [] _ -> [])

(define guide.topic
  D [[para [[link Label Path] | _]] | _] ->
    (let Full (cn "docs/" Path) Title (markdown.plain Label)
      (if (not (= (guide.get D Full false) false)) (error "guide: duplicate ~A" Path)
          (do (shen.dict-> D Full Title) [(guide.base Full) Title])))
  _ X -> (error "guide: invalid topic ~A" X))

(define guide.nav-item
  Current [Base Title] ->
    (guide.cat ["<li><a href=c#34;" (guide.attr (guide.file Base)) "c#34;"
            (if (= Base Current) " aria-current=c#34;pagec#34;" "") ">" (guide.esc Title) "</a></li>"]))

(define guide.group
  Current [Title Items] ->
    (guide.cat ["<details" (if (element? Current (map (function hd) Items)) " open" "")
            "><summary>" (guide.esc Title) "</summary><ul>"
            (guide.cat (map (guide.nav-item Current) Items)) "</ul></details>"]))

(define guide.repo
  -> "https://github.com/tizoc/shen-jit/blob/main/")

(define guide.resolve
  [] Acc -> (markdown.join "/" (reverse Acc))
  [".." | Rest] [_ | Acc] -> (guide.resolve Rest Acc)
  [".." | _] [] -> (error "guide: path leaves repository")
  ["." | Rest] Acc -> (guide.resolve Rest Acc)
  [""] Acc -> (cn (markdown.join "/" (reverse Acc)) "/")
  ["" | _] _ -> (error "guide: empty path component")
  [X | Rest] Acc -> (guide.resolve Rest [X | Acc]))

(define guide.local
  From Path -> (guide.resolve (markdown.split (markdown.drop Path (markdown.size (guide.repo))) "/") [])
                 where (markdown.starts? Path (guide.repo))
  _ Path -> false where (or (markdown.starts? Path "https://") (markdown.starts? Path "http://")
                            (markdown.starts? Path "mailto:"))
  From "" -> From
  From Path -> (guide.resolve (markdown.split Path "/") (tl (reverse (markdown.split From "/")))))

(define guide.safe
  "" _ -> (error "guide: empty URL")
  S I -> (let C (markdown.byte S I)
           (cases (= C -1) true
                  (or (<= C 32) (element? C [34 60 62 92 127])) (error "guide: unsafe URL ~A" S)
                  true (guide.safe S (+ I 1)))))

(define guide.link
  [From Names Pages] Xs Url ->
    (let I (markdown.find Url 0 "#")
         Path (markdown.part Url 0 I)
         Frag (markdown.drop Url I)
         Full (guide.local From Path)
         Ids (guide.get Pages Full false)
         Title (guide.get Names Full false)
         Label (markdown.plain Xs)
         Target (cases (or (= Full false) (= Path "")) Url
                       (not (= Ids false)) (cn (guide.file (guide.base Full)) Frag)
                       true (guide.cat [(guide.repo) Full Frag]))
         Text (if (and (not (= Title false)) (or (= Label Full) (= Label (markdown.drop Full 5))))
                  (guide.esc Title) (guide.inlines [From Names Pages] false Xs))
      (guide.cat ["<a href=c#34;" (guide.attr Target) "c#34;>" Text "</a>"])))

(define guide.inlines
  C T Xs -> (guide.cat (map (guide.inline C T) Xs)))

(define guide.inline
  _ T [code S] -> (guide.tag "code" (if T (markdown.replace (guide.esc S) "--&gt;" (guide.span "arrow" "-->")) (guide.esc S)))
  C _ [link Xs Url] -> (guide.link C Xs Url)
  _ _ [anchor Id Class] ->
    (guide.cat ["<a id=c#34;" (guide.attr Id) "c#34;" (if (= Class "") "" (guide.cat [" class=c#34;" (guide.attr Class) "c#34;"])) "></a>"])
  C T [Kind Xs] -> (guide.tag (str Kind) (guide.inlines C T Xs))
  _ _ S -> (guide.esc S))

(define guide.comment
  S I -> (if (= I (markdown.size S)) (guide.esc S)
             (cn (guide.esc (markdown.part S 0 I)) (guide.span "c" (markdown.drop S I)))))

(define guide.shell
  S I -> (let J (markdown.find S I "#")
           (if (or (= J (markdown.size S)) (and (> J 0) (element? (markdown.byte S (- J 1)) [32 9])))
               (guide.comment S J) (guide.shell S (+ J 1)))))

(define guide.prompt
  S I -> (let C (markdown.byte S I)
           (cases (guide.digit? C) (guide.prompt S (+ I 1))
                  (and (> I 1) (element? C [43 45]) (= (markdown.byte S (+ I 1)) 41))
                    (cn (guide.span "p" (markdown.part S 0 (+ I 2))) (guide.esc (markdown.drop S (+ I 2))))
                  true (guide.span "o" S))))

(define guide.line
  _ "" -> ""
  "repl" S -> (if (markdown.starts? S "(") (guide.prompt S 1) (guide.span "o" S))
  "shen" S -> (guide.comment S (markdown.find S 0 "c#92;c#92;"))
  "sh" S -> (guide.shell S 0)
  _ S -> (guide.esc S))

(define guide.reference?
  [] -> true
  [[[[code _] | _] | _] | Rows] -> (guide.reference? Rows)
  _ -> false)

(define guide.numeric?
  [] -> true
  [right | As] -> (guide.numeric? As)
  _ -> false)

(define guide.cells
  _ _ [] [] [] -> ""
  C Tag [Label | Labels] [A | As] [Cell | Cells] ->
    (guide.cat ["<" Tag (if (= A right) " style=c#34;text-align: right;c#34;" "")
            (if (= Label "") "" (guide.cat [" data-label=c#34;" (guide.attr Label) "c#34;"]))
            ">" (guide.inlines C true Cell) "</" Tag ">"
            (guide.cells C Tag Labels As Cells)]))

(define guide.row
  C Labels As Cells -> (guide.tag "tr" (guide.cells C "td" Labels As Cells)))

(define guide.table
  C H As Rows ->
    (let N (length H)
         Labelled (and (> N 2) (not (guide.numeric? (tl As))))
         Class (cases Labelled " class=c#34;labelledc#34;"
                      (and (= N 2) (guide.reference? Rows)) " class=c#34;referencec#34;"
                      true "")
         Empty (map (/. X "") H)
         Labels (if Labelled (map (function markdown.plain) H) Empty)
      (guide.cat ["<div class=c#34;widec#34;><table" Class "><thead><tr>"
              (guide.cells C "th" Empty As H) "</tr></thead><tbody>"
              (guide.cat (map (guide.row C Labels As) Rows)) "</tbody></table></div>"])))

(define guide.block
  C Loose [para Xs] -> (let S (guide.inlines C false Xs) (if Loose (guide.tag "p" S) S))
  _ _ [pre Lang Lines] -> (guide.tag "pre" (guide.tag "code" (markdown.join "c#10;" (map (guide.line Lang) Lines))))
  C _ [table H As Rows] -> (guide.table C H As Rows)
  C _ [Kind Loose Items] ->
    (guide.cat [(if (= Kind ol) "<ol type=c#34;1c#34;>" "<ul>")
            (guide.cat (map (/. Blocks (guide.tag "li" (markdown.join "c#10;" (map (guide.block C Loose) Blocks)))) Items))
            "</" (str Kind) ">"]))

(define guide.close
  [N | Ns] Level -> (cn "</section>" (guide.close Ns Level)) where (>= N Level)
  _ _ -> "")

(define guide.open
  [N | Ns] L -> (guide.open Ns L) where (>= N L)
  Ns L -> [L | Ns])

(define guide.body
  _ N [] -> [(guide.close N 2)]
  C N [[heading L Xs Id] | Bs] ->
    [(guide.cat [(guide.close N L) "<section id=c#34;" Id "c#34; class=c#34;level" (str L) "c#34;>"
             (guide.tag (cn "h" (str L)) (guide.inlines C false Xs))]) | (guide.body C (guide.open N L) Bs)]
  C N [B | Bs] -> [(guide.block C true B) | (guide.body C N Bs)])

(define guide.toc
  _ [] -> ""
  C [[heading 2 Xs Id] | Rest] ->
    (guide.cat ["<li><a href=c#34;#" Id "c#34; id=c#34;toc-" Id "c#34;>" (guide.inlines C false Xs)
            "</a></li>" (guide.toc C Rest)])
  C [_ | Rest] -> (guide.toc C Rest))

\\ Interpret the template's substitutions and nested conditionals. Data
\\ inserted here is never reparsed, even if it contains dollar signs.
(define guide.template
  [S] _ [true] -> S
  [S "if(doc)" | Rest] Vars [On | Stack] ->
    (cn (if On S "") (guide.template Rest Vars [(and On (shen.<-dict Vars "doc")) On | Stack]))
  [S "if(table-of-contents)" | Rest] Vars [On | Stack] ->
    (cn (if On S "") (guide.template Rest Vars [(and On (not (= "" (shen.<-dict Vars "table-of-contents")))) On | Stack]))
  [S "else" | Rest] Vars [On Parent | Stack] ->
    (cn (if On S "") (guide.template Rest Vars [(and Parent (not On)) Parent | Stack]))
  [S "endif" | Rest] Vars [On Parent | Stack] ->
    (cn (if On S "") (guide.template Rest Vars [Parent | Stack]))
  [S Key | Rest] Vars [On | Stack] ->
    (cn (if On (cn S (shen.<-dict Vars Key)) "") (guide.template Rest Vars [On | Stack])))

(define guide.render
  Template Groups Names Pages [Path _ [[heading 1 Title _] | Bs] _] ->
    (let Base (guide.base Path)
         Current (if (markdown.starts? Path "example-apps/") "examples" Base)
         C [Path Names Pages]
         Toc (guide.toc C Bs)
         Vars (shen.dict 12)
         _ (shen.dict-> Vars "" "$")
         _ (shen.dict-> Vars "doc" (not (= Base "guide")))
         _ (shen.dict-> Vars "pagetitle" (guide.esc (markdown.plain Title)))
         _ (shen.dict-> Vars "title" (markdown.replace (guide.inlines C false Title) "Shen/JIT" "Shen<i>/</i>JIT"))
         _ (shen.dict-> Vars "table-of-contents" (if (= Toc "") "" (guide.tag "ul" Toc)))
         _ (shen.dict-> Vars "navigation" (markdown.join "c#10;" (map (guide.group Current) Groups)))
         _ (shen.dict-> Vars "body" (markdown.join "c#10;" (guide.body C [] Bs)))
      [(guide.file Base) (guide.template Template Vars [true])])
  _ _ _ _ [Path | _] -> (error "guide: missing title in ~A" Path))

\\ Search intentionally matches the existing raw-backtick scan. If a span
\\ is outside 2..48 characters its closing tick can start the next match.
\\ Work from the same input and numbered headings as the page.
(define guide.strip
  [] -> []
  [X | Xs] -> (guide.strip Xs) where (element? X (explode "()[]{}.,;:'c#34;"))
  Xs -> Xs)

(define guide.token
  S -> (let First (guide.first (explode (markdown.trim S)) [])
         (guide.cat (reverse (guide.strip (reverse (guide.strip First)))))))

(define guide.first
  [] Acc -> (reverse Acc)
  [X | _] Acc -> (reverse Acc) where (element? X [" " "c#9;" "c#10;"])
  [X | Xs] Acc -> (guide.first Xs [X | Acc]))

(define guide.terms
  _ _ 24 Acc -> (reverse Acc)
  [S | Ss] Seen N Acc ->
    (let Word (guide.token S)
         Key (bytes.lower Word)
         Len (markdown.size Word)
      (if (or (< Len 2) (> Len 40) (element? Key Seen))
          (guide.terms (tl Ss) Seen N Acc)
          (guide.terms (tl Ss) [Key | Seen] (+ N 1) [Word | Acc])))
    where (and (cons? Ss) (>= (markdown.size S) 2) (<= (markdown.size S) 48))
  [_ | Ss] Seen N Acc -> (guide.terms Ss Seen N Acc)
  [] _ _ Acc -> (reverse Acc))

(define guide.entry
  Page Url Title Prefix Lines ->
    (let Text (markdown.join "c#10;" (reverse Lines))
         Terms (guide.terms (tl (markdown.split Text "`")) [] 0 [])
         K (markdown.trim (cn Prefix (markdown.join " " Terms)))
         Fields [["u" Url] ["p" Page] ["t" Title]]
      [object | (if (= K "") Fields (append Fields [["k" K]]))]))

(define guide.headings
  [] -> []
  [[heading 1 _ _] | _] -> (error "guide: second level-one heading")
  [[heading N Xs Id] | Rest] -> [[(markdown.plain Xs) Id] | (guide.headings Rest)]
  [_ | Rest] -> (guide.headings Rest))

(define guide.sections
  Page File Url Title Prefix [] [] Lines -> [(guide.entry Page Url Title Prefix Lines)]
  Page File Url Title Prefix [[Next Id] | Hs] [S | Ss] Lines ->
    [(guide.entry Page Url Title Prefix Lines) |
     (guide.sections Page File (guide.cat [File "#" Id]) Next "" Hs Ss [])] where (markdown.starts? S "#")
  Page File Url Title Prefix Hs [S | Ss] Lines ->
    (guide.sections Page File Url Title Prefix Hs Ss [S | Lines]))

(define guide.unfenced
  [S _ | Rest] -> [S | (guide.unfenced Rest)]
  [S] -> [S])

(define guide.index
  [Path _ [[heading 1 Xs _] | Bs] Source] ->
    (let Page (markdown.plain Xs)
         Base (guide.base Path)
         File (guide.file Base)
         Lines (markdown.split (guide.cat (guide.unfenced (markdown.split Source "```"))) "c#10;")
      (guide.sections Page File File Page (cn Base " ") (guide.headings Bs) (tl Lines) [])))

(define guide.concat
  [] -> []
  [Xs | Rest] -> (append Xs (guide.concat Rest)))

(define guide.search
  Docs -> (guide.cat ["window.SHEN_JIT_SEARCH=" (json.stringify (guide.concat (map (function guide.index) Docs)) []) ";c#10;"]))

(define guide.save
  Dir [File S] -> (guide.write (cn Dir File) S))

\\ The title reserves its slug for duplicate numbering but is not a section.
(define guide.register-rendered
  D [Path Ids [[heading 1 _ Id] | _] _] ->
    (do (shen.dict-> Ids Id false) (shen.dict-> D Path Ids))
  _ [Path | _] -> (error "guide: missing title in ~A" Path))

(define guide.register
  D [Path Ids _ _] -> (shen.dict-> D Path Ids))

\\ Checks on the source tree. Keep the independent Python checks as an
\\ oracle while this is experimental. Auxiliary pages are never rendered.
(define guide.anchors
  D [anchor Id _] -> (if (guide.get D Id false) (error "guide: duplicate anchor ~A" Id)
                         (shen.dict-> D Id true))
  D [pre _ _] -> true
  D [X | Xs] -> (do (guide.anchors D X) (guide.anchors D Xs))
  _ _ -> true)

(define guide.aliases
  Ids Path [[anchor Id "section-link"] | Rest] ->
    (if (guide.get Ids Id false) (guide.aliases Ids Path Rest)
        (error "guide: no bookmark ~A in ~A" Id Path))
  Ids Path [_ | Rest] -> (guide.aliases Ids Path Rest)
  _ _ [] -> true)

(define guide.check-topic
  Pages [[para [[link _ Path] | Tail]] | _] ->
    (let Ids (guide.get Pages (cn "docs/" Path) false)
      (if (= Ids false) (error "guide: unknown topic ~A" Path)
          (guide.aliases Ids Path Tail))))

(define guide.check-group
  Pages [ul _ Items] -> (map (guide.check-topic Pages) Items)
  _ _ -> true)

(define guide.check-link
  From Pages Url ->
    (let _ (guide.safe Url 0)
         I (markdown.find Url 0 "#")
         Full (guide.local From (markdown.part Url 0 I))
         Ids (guide.get Pages Full false)
      (cases (= Full false) true
             (< (markdown.find Full 0 ":") (markdown.size Full)) (error "~A: unsupported URL ~A" From Url)
             (= Ids false) (if (guide.ok Full (fs.exists? Full)) true (error "~A: missing ~A" From Url))
             (>= (+ I 1) (markdown.size Url)) true
             (guide.get Ids (markdown.drop Url (+ I 1)) false) true
             true (error "~A: broken fragment ~A" From Url))))

(define guide.links
  P D [link Label Url] -> (do (guide.check-link P D Url) (guide.links P D Label))
  P D [pre _ _] -> true
  P D [X | Xs] -> (do (guide.links P D X) (guide.links P D Xs))
  _ _ _ -> true)

(define guide.contains?
  S P -> (< (markdown.find S 0 P) (markdown.size S)))

(define guide.check-page
  Names Pages [P _ Blocks S] ->
    (let Text (guide.cat (guide.unfenced (markdown.split S "```")))
      (cases (and (markdown.starts? P "docs/") (not (= P "docs/guide.md")) (= (guide.get Names P false) false))
               (error "guide: unlisted topic ~A" P)
             (or (guide.contains? Text "development-log.md") (guide.contains? Text "development-log/")
                 (guide.contains? Text "overrides.md")) (error "guide: private document mentioned in ~A" P)
             true (guide.links P Pages Blocks))))

(define guide.check-extra
  Index Pages [P _ Blocks _] ->
    (if (and (markdown.starts? P "docs/development-log/")
             (not (guide.contains? Index (guide.cat ["](" (markdown.drop P 5) ")"]))))
        (error "guide: log index missing ~A" P) (guide.links P Pages Blocks)))

(define guide.coverage
  [P _ _ S] -> (if (markdown.starts? P "docs/") S ""))

(define guide.module
  Text Info Depth ->
    (let P (fs.path Info)
      (if (= (fs.extension P) ".shenmod")
          (let Source (guide.read P)
               I (+ (markdown.until Source 0 "(name") 5)
               Name (markdown.trim (markdown.part Source I (markdown.until Source I ")")))
            (if (guide.contains? Text Name) continue (error "guide: undocumented module ~A" Name)))
          continue)))

(define guide.check
  Docs Extra Names ->
    (let Pages (shen.dict 128)
         _ (map (guide.register Pages) (append Docs Extra))
         _ (map (guide.check-page Names Pages) Docs)
         _ (map (guide.check-extra (guide.source (hd Extra)) Pages) Extra)
         Text (markdown.join "c#10;" (map (function guide.coverage) Docs))
      (guide.ok "lib" (fs.walk "lib" [] (guide.module Text)))))

(define guide.run
  Dir Paths Other ->
    (let Start (get-time unix)
         Template (markdown.split (guide.read "site/template.html") "$")
         Docs (map (function guide.page) Paths)
         Parsed (get-time unix)
         Pages (shen.dict 128)
         _ (map (guide.register-rendered Pages) Docs)
         Names (shen.dict 128)
         Groups (guide.catalog (guide.blocks (hd Docs)) Names)
         _ (map (guide.check-group Pages) (guide.blocks (hd Docs)))
         _ (guide.check Docs (map (function guide.page) Other) Names)
         Checked (get-time unix)
         Html (map (guide.render Template Groups Names Pages) Docs)
         Rendered (get-time unix)
         Index (guide.search Docs)
         Indexed (get-time unix)
         _ (guide.write (cn Dir "search-index.js") Index)
         _ (map (guide.save Dir) Html)
      (output "~A pages, read/parse ~A, checks ~A, render ~A, index ~A, write ~A s~%"
              (length Docs) (- Parsed Start) (- Checked Parsed) (- Rendered Checked) (- Indexed Rendered) (- (get-time unix) Indexed))))

(define guide.args
  ["--check" | Extra] Paths -> (guide.run "build/guide-native/" (reverse Paths) Extra)
  [P | Rest] Paths -> (guide.args Rest [P | Paths])
  [] _ -> (error "usage: guide-tool docs/guide.md TOPICS... --check docs/development-log.md OTHERS..."))

(define guide.main
  -> (guide.args (tl (value *argv*)) []))
