(shen.x.namespace shen0.inventory
  (externals [forms enums widths opcodes primitives roles enum op prim count jump-table one-of])
  (export expand role)

\\ Image order. Each opcode gives its operand roles (ops.h) and, only
\\ where different from the enum member, the installer's spelling.
(define ops
  -> [
    ["move" "ds"]                  ["const" "dk"]                 ["capture" "di"]
    ["closure" "dc"]               ["prim" "dp"]                  ["label" "L"]
    ["jump" "l"]                   ["jump-if-false" "ol"]         ["call" "dafn"]
    ["call-sealed" "daFn"]         ["call-value" "dan"]           ["tail-call" "afn"]
    ["tail-call-sealed" "aFn"]     ["tail-call-value" "an"]       ["return" "o"]
    ["push-handler" "l"]           ["push-interrupt-handler" "l"] ["push-all-handler" "l"]
    ["push-cleanup-handler" "l"]   ["pop-handler" ""]             ["exception" "d"]
    ["entry" "nl"]                 ["jump-unless-entry" "snl"]    ["inline" "fu"]
    ["loop" "h"]                   ["again" "b"]                  ["float-number" "ro"]
    ["float-box" "dr"]             ["float-move" "rr"]            ["float-neg" "rr"]
    ["float-abs" "rr"]             ["float-sqrt" "rr"]            ["float-add" "rrr" "float+"]
    ["float-sub" "rrr" "float-"]   ["float-mul" "rrr" "float*"]   ["float-div" "rrr" "float/"]
    ["float-unless-lt" "rrl" "float-unless<"]      ["float-unless-gt" "rrl" "float-unless>"]
    ["float-unless-le" "rrl" "float-unless<="]     ["float-unless-ge" "rrl" "float-unless>="]
    ["float-unless-eq" "rrl" "float-unless="]      ["float-load" "roo"]
    ["float-store" "oor"]          ["float-load-at" "roW"]        ["float-store-at" "oWr"]
    ["float-from-word" "rW"]       ["word-from-float" "wr"]       ["word-number" "wo"]
    ["word-box" "dW"]              ["word-move" "wW"]             ["word-add" "wWW" "word+"]
    ["word-sub" "wWW" "word-"]     ["word-mul" "wWW" "word*"]     ["word-and" "wWW"]
    ["word-or" "wWW"]              ["word-xor" "wWW"]             ["word-shl" "wWW"]
    ["word-shr" "wWW"]             ["word-sar" "wWW"]             ["word-rotl" "wWW"]
    ["word-rotr" "wWW"]                            ["word-unless-lt" "WWl" "word-unless<"]
    ["word-unless-gt" "WWl" "word-unless>"]        ["word-unless-le" "WWl" "word-unless<="]
    ["word-unless-ge" "WWl" "word-unless>="]       ["word-unless-eq" "WWl" "word-unless="]
    ["word-unless-ult" "WWl" "word-unless-u<"]     ["word-unless-ugt" "WWl" "word-unless-u>"]
    ["word-unless-ule" "WWl" "word-unless-u<="]    ["word-unless-uge" "WWl" "word-unless-u>="]
    ["word-load8" "woW"]           ["word-load16" "woW"]          ["word-load32" "woW"]
    ["word-load-s32" "woW"]        ["word-load64" "woW"]          ["word-store8" "oWW"]
    ["word-store16" "oWW"]         ["word-store32" "oWW"]         ["word-store64" "oWW"]
    ["fix-add" "wWW" "fix+"]       ["fix-sub" "wWW" "fix-"]       ["fix-mul" "wWW" "fix*"]
    ["float-call1" "rfr"]          ["float-call2" "rfrr"]         ["float-call3" "rfrrr"]
    ["float-divide" "rrr"]         ["float-load-index" "roW"]     ["float-store-index" "oWr"]
    ["fix-store8" "oWW"]           ["fix-store16" "oWW"]          ["fix-store32" "oWW"]
    ["fix-store-s32" "oWW"]        ["fix-from-float" "wr"]        ["word-load-index" "woW"]
    ["word-store-index" "oWW"]     ["fix-shl" "wWW"]              ["fix-sar" "wWW"]
    ["fix-clz" "wW"]               ["fix-ctz" "wW"]               ["fix-popcount" "wW"]
    ["vec-load" "voW"]             ["vec-store" "oWV"]            ["vec-splat" "vW"]
    ["vec-move" "vV"]              ["vec-eq" "vVV" "vec="]        ["vec-and" "vVV"]
    ["vec-or" "vVV"]               ["vec-xor" "vVV"]              ["vec-mask" "wV"]
    ["word-ctz" "wW"]              ["word-clz" "wW"]              ["vec-shr" "vVW"]
    ["vec-lookup" "vVV"]           ["vec-max" "vVV"]              ["vec-min" "vVV"]
    ["vec-add" "vVV" "vec+"]       ["vec-sub" "vVV" "vec-"]       ["vec-andnot" "vVV"]
    ["fix-bswap32" "wW"]])

\\ Primitive tokens include the arity digit used by install.search.
(define prims
  -> [
    ["add" "2+"]                                   ["sub" "2-"]
    ["mul" "2*"]                                   ["div" "2/"]
    ["lt" "2<"]                                    ["gt" "2>"]
    ["le" "2<="]                                   ["ge" "2>="]
    ["eq" "2="]                                    ["numberp" "1number?"]
    ["cons" "2cons"]                               ["hd" "1hd"]
    ["tl" "1tl"]                                   ["consp" "1cons?"]
    ["cn" "2cn"]                                   ["pos" "2pos"]
    ["tlstr" "1tlstr"]                             ["str" "1str"]
    ["stringp" "1string?"]                         ["n-string" "1n->string"]
    ["string-n" "1string->n"]                      ["intern" "1intern"]
    ["absvector" "1absvector"]                     ["absvectorp" "1absvector?"]
    ["get-address" "2<-address"]                   ["set-address" "3address->"]
    ["set" "2set"]                                 ["value" "1value"]
    ["simple-error" "1simple-error"]               ["error-to-string" "1error-to-string"]
    ["eval-kl" "1eval-kl"]                         ["get-time" "1get-time"]
    ["open" "2open"]                               ["close" "1close"]
    ["read-byte" "1read-byte"]                     ["write-byte" "2write-byte"]
    ["char-streamp" "1char-stream?"]               ["read-unit-string" "1read-unit-string"]
    ["write-string" "2write-string"]               ["install" "1shen-jit.install"]
    ["fixnump" "1shen-jit.fixnum?"]                ["symbolp" "1shen-jit.symbol?"]
    ["hash" "2shen-jit.hash"]                      ["exit" "1shen-jit.exit"]
    ["symbol-kind" "1shen-jit.symbol-kind"]        ["filled-vector" "2shen-jit.filled-vector"]
    ["dict-find" "2shen-jit.dict-find"]            ["dict-put" "3shen-jit.dict-put"]
    ["dict-remove" "2shen-jit.dict-remove"]        ["dict-entries" "1shen-jit.dict-entries"]
    ["taggedp" "2shen-jit.tagged?"]                ["sealedp" "1shen-jit.sealed?"]
    ["sealing" "1shen-jit.sealing"]                ["inline-body" "1shen-jit.inline-body"]
    ["vectorp" "1shen-jit.vector?"]                ["absvector3" "3shen-jit.absvector3"]
    ["quietp" "0shen-jit.quiet?"]                  ["mark-toplevel" "0shen-jit.mark-toplevel"]
    ["trace-text" "1shen-jit.trace-text"]          ["backtrace" "0shen-jit.backtrace"]
    ["read-file" "2shen-jit.read-file"]            ["integerp" "1shen-jit.integer?"]
    ["append" "2shen-jit.append"]                  ["arityp" "2shen-jit.arity?"]
    ["inlinedp" "2shen-jit.inlined?"]              ["save-executable" "2shen-jit.save-executable"]
    ["bytes" "1shen-jit.bytes"]                    ["bytesp" "1shen-jit.bytes?"]
    ["bytes-length" "1shen-jit.bytes-length"]      ["u8" "2shen-jit.u8"]
    ["u16" "2shen-jit.u16"]                        ["u32" "2shen-jit.u32"]
    ["set-u8" "3shen-jit.u8!"]                     ["set-u16" "3shen-jit.u16!"]
    ["set-u32" "3shen-jit.u32!"]                   ["s32" "2shen-jit.s32"]
    ["s64" "2shen-jit.s64"]                        ["f32" "2shen-jit.f32"]
    ["f64" "2shen-jit.f64"]                        ["set-s32" "3shen-jit.s32!"]
    ["set-s64" "3shen-jit.s64!"]                   ["set-f32" "3shen-jit.f32!"]
    ["set-f64" "3shen-jit.f64!"]                   ["string-bytes" "1shen-jit.string->bytes"]
    ["bytes-string" "3shen-jit.bytes->string"]     ["copy-bytes" "5shen-jit.copy-bytes"]
    ["bit-and" "2shen-jit.bit-and"]                ["bit-or" "2shen-jit.bit-or"]
    ["bit-xor" "2shen-jit.bit-xor"]                ["bit-not" "1shen-jit.bit-not"]
    ["shift-left" "2shen-jit.shift-left"]          ["shift-right" "2shen-jit.shift-right"]
    ["rotate32" "2shen-jit.rotate32"]              ["bswap32" "1shen-jit.bswap32"]
    ["popcount" "1shen-jit.popcount"]              ["clz" "1shen-jit.clz"]
    ["ctz" "1shen-jit.ctz"]                        ["decimal" "2shen-jit.decimal"]
    ["pvar" "1shen-jit.pvar"]                      ["pvarp" "1shen-jit.pvar?"]
    ["pvar-offset" "1shen-jit.pvar-offset"]        ["deref" "3shen-jit.deref"]
    ["samep" "2shen-jit.same?"]                    ["newpv" "2shen-jit.newpv"]
    ["gc" "2shen-jit.gc"]                          ["foreign" "2shen-jit.foreign"]
    ["pointerp" "1shen-jit.pointer?"]              ["pointer-kind" "1shen-jit.pointer-kind"]
    ["pointer-address" "1shen-jit.pointer-address"] ["bytes-pointer" "3shen-jit.bytes->pointer"]
    ["pointer-string" "1shen-jit.pointer->string"] ["pointer-bytes" "3shen-jit.pointer->bytes"]
    ["errno" "0shen-jit.errno"]                    ["c-errno" "0shen-jit.c-errno"]
    ["pointer-kill" "1shen-jit.pointer-kill"]      ["pointer-sized" "2shen-jit.pointer-sized"]
    ["set-pointer" "3shen-jit.pointer!"]           ["pointer-guard" "2shen-jit.pointer-guard"]
    ["pointer-owner" "1shen-jit.pointer-owner"]    ["pointers-dead" "0shen-jit.pointers-dead"]
    ["pointer-read-only" "1shen-jit.pointer-read-only"] ["collect" "0shen-jit.collect"]
    ["write-bytes" "4shen-jit.write-bytes"]        ["arity" "1shen-jit.arity"]
    ["set-arity" "2shen-jit.set-arity"]            ["function" "1shen-jit.function"]
    ["apply" "2shen-jit.apply"]                    ["isolate" "3shen-jit.isolate"]
    ["float" "1shen-jit.float"]                    ["sqrt" "1shen-jit.sqrt"]
    ["quotient" "2shen-jit.quotient"]              ["remainder" "2shen-jit.remainder"]
    ["word-op" "3shen-jit.word-op"]                ["truncate" "1shen-jit.truncate"]
    ["struct-ref" "3shen-jit.struct-ref"]          ["xxh64" "5shen-jit.xxh64"]
    ["save-closed" "3shen-jit.save-closed"]        ["printer" "1shen-jit.printer"]
    ["reserve-pvars" "3shen-jit.reserve-pvars"]    ["gc-pvars" "3shen-jit.gc-pvars"]
    ["trim-heap" "0shen-jit.trim-heap"]            ["track" "2shen-jit.track"]
    ["track-body" "1shen-jit.track-body"]          ["track-depth" "0shen-jit.track-depth"]
    ["track-exit" "3shen-jit.track-exit"]          ["trace-through" "0shen-jit.trace-through"]
    ["trace-restore" "1shen-jit.trace-restore"]    ["interruptp" "1shen-jit.interrupt?"]
    ["interrupt-id" "1shen-jit.interrupt-id"]      ["rethrow-with" "2shen-jit.rethrow-with"]
    ["absvector-length" "1shen-jit.absvector-length"] ["raise-cond" "0raise-cond"]
    ["field" "2shen-jit.field"]])

(define members Rows -> (map (/. Row (intern (hd Row))) Rows))

(define role
  [_ Letter] -> (string->n Letter)
    where (and (string? Letter) (not (= Letter "")) (= (tlstr Letter) "")))

(define expand
  [_ enums] -> [forms [enum op | (append (members (ops)) [count])]
                      [enum prim | (append (members (prims)) [count])]]
  [_ widths] -> (operand-counts (ops))
  [_ opcodes] -> (names (map (function spelling) (ops)))
  [_ primitives] -> (names (map (/. Row (hd (tl Row))) (prims)))
  [_ roles Op] -> [jump-table Op | (clauses (raw (ops)) [])]
  X -> (error "unknown inventory table ~S" X))

(define spelling
  [Name _] -> Name
  [_ _ Spelling] -> Spelling)

(define names
  [Name] -> Name
  [Name | Rest] -> (cn Name (cn " " (names Rest))))

\\ Closure and primitive instructions carry a counted operand tail.
(define operand-counts
  [] -> ""
  [[_ Roles | _] | Rest] ->
    (cn (if (or (= Roles "dc") (= Roles "dp")) "c" (str (length (explode Roles))))
        (operand-counts Rest)))

(define raw
  [["loop" | X] | Rest] -> [["loop" | X] | Rest]
  [Row | Rest] -> (raw Rest))

\\ Pack the first ASCII role in the low byte. Share a jump-table body
\\ across all raw instructions with the same operand signature.
(define pack
  "" -> 0
  Roles -> (+ (string->n (pos Roles 0)) (* 256 (pack (tlstr Roles)))))

(define clauses
  [] _ -> [(intern "_") (intern "->") 0]
  [[_ R | _] | Rest] Seen -> (clauses Rest Seen) where (element? R Seen)
  [Row | Rest] Seen ->
    (let R (hd (tl Row))
         Keys (mapcan (/. Op (if (= (hd (tl Op)) R)
                                 [(intern (cn "#op." (hd Op)))] [])) [Row | Rest])
         K (intern "K")
      [K (intern "->") (pack R) where [one-of K | Keys]
       | (clauses Rest [R | Seen])])))
