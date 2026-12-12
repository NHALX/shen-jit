# SQLite

`lib/sqlite.shen` is written over [the FFI](ffi.md), in Shen alone. It needs SQLite's library, which macOS and
Windows 10 have, and most Linux systems do.

## Open a database

Save this as `people.shen`. Each run inserts one row.

```shen
(sqlite.with-database "people.db"
  (/. Db
    (do (sqlite.exec Db "CREATE TABLE IF NOT EXISTS people (name TEXT, age INTEGER)")
        (sqlite.run Db "INSERT INTO people VALUES (?, ?)" ["Ann" 30])
        (output "~S~%" (sqlite.query Db "SELECT name, age FROM people WHERE age > ?" [20])))))
    \\ [["Ann" 30]]
```

```sh
shen-jit eval -m sqlite -l people.shen
```

## Queries and transactions

| Function | What it does |
| --- | --- |
| `(sqlite.with-database Path F)` | Opens a database, gives it to F, and closes it however F ends, with [shen-jit.finally](language.md#cleaning-up) |
| `(sqlite.open Path)`, `(sqlite.close Db)` | `":memory:"` is a database in memory, and a relative path is from the directory `cd` set. Closing raises if a statement is still open |
| `(sqlite.exec Db Sql)` | Runs statements with no parameters or results |
| `(sqlite.run Db Sql Params)` | Runs one, and gives the rows it changed |
| `(sqlite.query Db Sql Params)` | Gives its rows, each a list |
| `(sqlite.each Db Sql Params F)` | Calls F on each row, keeping none |
| `(sqlite.transaction Db (freeze ...))` | Commits, or rolls back on an error |
| `(sqlite.last-insert-id Db)`, `(sqlite.version)` | The last row inserted, and the library's version |

## Prepared statements and values

To use a statement many times: `sqlite.prepare`, `sqlite.bind`, `sqlite.step`, which gives `row` or `done`,
`sqlite.row`, `sqlite.reset` and `sqlite.finalize`. The comments at the top of the file list every function.

Values go in and come out as Shen values: a number is an INTEGER or a REAL, a string is TEXT, a byte buffer is a
BLOB, and `[]` is NULL. `true` and `false` go in as 1 and 0. Errors raise, with SQLite's message. A connection belongs
to the isolate that opened it.

For a complete service with transactions and streaming exports, see the
[SQLite HTTP example](../example-apps/sqlite-http/README.md).
