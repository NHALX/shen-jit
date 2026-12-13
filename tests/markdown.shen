\\ Exercise the public parser without the guide or a filesystem adapter.
(shen.x.namespace markdown-test
  (use markdown)
  (externals [heading para pre ul ol table em strong code link anchor default right])

(define check
  Got Got -> true
  Expected Got -> (error "markdown: expected ~S, got ~S" Expected Got))

(check [[heading 2 ["A " [code "b"]]] [para [[strong ["C"]] " " [link ["D"] "page.md"]]]]
       (markdown.parse "## A `b`c#13;c#10;c#13;c#10;**C** [D](page.md)"))

(check "a b c" (markdown.plain (markdown.inlines "a *b* [`c`](page.md)")))

(check [[ul false [[[para ["first"]] [ul false [[[para ["inner"]]]]]]
                   [[para ["second"]]]]]]
       (markdown.parse "- first
  - inner
- second"))

(check [[ul true [[[para ["one"]] [pre "sh" ["# literal" "" "end"]]]
                  [[para ["two"]]]]]]
       (markdown.parse "- one

  ```sh
  # literal

  end
  ```

- two"))

(check [[table [["Name"] ["Value"]] [default right] [[[[code "x|y"]] ["2"]]]]]
       (markdown.parse "| Name | Value |
| --- | ---: |
| `xc#92;|y` | 2 |"))

(check [[para ["<script>alert(1)</script>"]]]
       (markdown.parse "<script>alert(1)</script>"))

)
