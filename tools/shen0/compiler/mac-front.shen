(shen.x.namespace shen0.mac
  (use shen0 => core)
  (externals [args files fn-i32 io linux linux.with-stdin linux.write-prefix macos
              macos.with-stdin macos.write-prefix main paths safe unsafe scope skip stdio])
  (export prepare storage libraries shared)

(define shared
  [Site Form] -> [Site (subst macos.with-stdin linux.with-stdin
                         (subst macos.write-prefix linux.write-prefix Form))])

\\ Use the source dependency walk, with a fixed set of public roots.
\\ Resolve in table order so repeated or reordered requests agree.
(define services
  -> (append [[paths internal [io] ["io" "sys.path"] ["macos-files" "sys.fd-open"]]
              [scope internal [paths] ["files" "sys.file-scope"]]
              [files safe [stdio paths] ["macos-files" "sys.fd-files"]]]
             (core.portable-services true)
             [[args safe [] ["io" "sys.arguments"]]]
             (core.file-services scope)))

(define libraries
  Modules Site AllowUnsafe ->
    (let Rows (services)
         Roots (mapcan (/. Row (if (and (element? (nth 2 Row) [safe unsafe]) (element? (hd Row) Modules))
                                   [(hd Row)]
                                   [])) Rows)
         _ (map (/. M (cases (not (element? M Roots))
                             (error "~S: unknown macOS service ~A" (core.site Site) M)
                           (and (not AllowUnsafe) (= (nth 2 (assoc M Rows)) unsafe))
                             (error "~S: macOS service ~A requires --unsafe" (core.site Site) M)
                           true skip)) Modules)
      (core.service-order Roots Rows)))

(define prepare
  [[_ [linux | _]] | _] _ -> (error "macOS experiment does not support Linux services")
  [[Site [macos | Modules]] | Forms] AllowUnsafe ->
    (let Source (core.source-profile Forms)
         Names (libraries Modules Site AllowUnsafe)
         _ (map (function core.public-form) Source)
         Prepared (core.prepare-layout Source Modules)
         Library (append (map (function shared) (core.library Names)) (hd Prepared))
         Typed (core.typed (append Library (nth 2 Prepared)))
         D (assoc main (hd Typed))
      (if (and (cons? D) (= (nth 2 D) 1))
          [(core.check-library Typed Library Modules) (hd Typed) Library]
          (error "macOS main expects argc")))
  Forms _ -> (core.prepare-plain Forms))

(define storage
  [] -> skip
  [[_ _ fn-i32 | _] | _] -> (error "macOS does not support static function pointers")
  [_ | Rest] -> (storage Rest)))
