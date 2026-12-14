# Tree-sitter Shen

Imported 2026-12-14 from [luizdemilon/tree-sitter-shen at 6730d68](https://github.com/luizdemilon/tree-sitter-shen/tree/6730d68dd22c8727deb7e81320c995d3f83f1a7f).
The grammar, queries and corpus are under the [MIT license](LICENSE).
The generated headers in `src/tree_sitter` come from
[Tree-sitter](https://github.com/tree-sitter/tree-sitter/tree/v0.26.9)
and carry its [MIT license](LICENSE-tree-sitter).

This directory corresponds to upstream's `grammar/`. It includes the
grammar source, configuration, generated parser (ABI 15), queries and
tree tests. It omits the npm project, scripts and editor integrations.

Local changes in the grammar, queries and tests

- Recognise `shen.x.namespace` as a container for definitions, including
  highlighting and folding. Directives remain ordinary lists.
- Allow loose patterns only at the end of an unfinished definition, so
  comments between rules cannot separate patterns from their arrow.
- Read a literal bar in the first element or tail slot of a bracket list.
  In `[| |RS]` only the second bar is a cons separator.

To regenerate from this directory with Node and Tree-sitter CLI 0.26.9,
run `tree-sitter generate` and `tree-sitter test`. Keep the generated
files in sync. Building the parser from C needs neither tool.
