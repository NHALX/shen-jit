\\ Build from the repository root. The host reads the manifest and all
\\ selected sources directly. No intermediate source file is written.
(module.load "tools/shen0/compiler.shenmod")
(module.load "tools/shen0/runtime.shenmod")

(shen.x.namespace shen0.runtime
  (use shen-jit)
  (use shen0 => core)
  (use shen0.runtime-input => input)
  (use shen0.machine => machine)
  (use shen0.mac => mac)
  (externals [*argv* embed standalone payload host-macros builder runner dynamic raw-linux raw-workers signals files input linux macos windows jit args file-in
              file-out file-table layout buffer-in file-exact stream branches words decimal
              region ffi vm-memory])

(define read-unit
  "windows-x86-64" "platform/OS" -> (read-file-unit "platform/windows")
  "macos-arm64" "platform/OS" -> (append (read-file-unit "platform/macos") (read-file-unit "platform/posix"))
  _ "platform/OS" -> (append (read-file-unit "platform/linux") (read-file-unit "platform/posix"))
  Target "jit/CPU" -> (read-file-unit "jit/x86-64") where (element? Target ["windows-x86-64" "linux-x86-64"])
  _ "jit/CPU" -> (read-file-unit "jit/arm64")
  _ File -> (read-file-unit File))

(define read-file-unit
  File -> (core.read-source (cn "src/runtime/" (cn File ".shen0"))))

(define block
  [Role Static] _ _ [Site [host-macros | Args]] ->
    (let Selected (if (= Role embed)
                       (subst builder standalone Args)
                       (subst Role builder Args))
      [[Site [host-macros | (if Static (subst builder dynamic Selected) Selected)]]])
  [_ true] Target _ [_ [files | Names]] ->
    (mapcan (read-unit Target) (append Names ["platform/static" "platform/static-threads" "platform/static-io"]))
    where (element? "platform/OS" Names)
  [embed _] _ _ [_ [input "entry"]] -> (read-file-unit "embed")
  _ Target IdFile [Site [input Part]] ->
    (map (/. F [[(hd Site) (nth 2 Site) [] []] F]) (input.forms Part Target IdFile))
  _ Target _ [_ [files | Names]] ->
    (mapcan (read-unit Target) Names)
  _ _ _ [Site Form] -> (error "~S: invalid runtime declaration ~S" (core.site Site) Form))

(define assemble
  Role Static Target IdFile ->
    (let Head (cases (= Target "macos-arm64") [macos] (= Target "windows-x86-64") [windows] true [linux jit])
         Services (append (if Static (append Head [raw-linux raw-workers signals]) Head) [args files file-in file-out file-table layout buffer-in
                                file-exact stream branches words decimal region ffi vm-memory])
         Manifest "src/runtime/launcher.shen0"
      [[[Manifest 0 [] []] Services] | (mapcan (block [Role Static] Target IdFile) (core.read-source Manifest))]))

(define build
  "macos-arm64" Forms Flags ->
    (do (core.load-module "arm.shenmod") (core.load-module "macos.shenmod")
        (mac.build-forms Forms Flags))
  "linux-arm64" Forms Flags ->
    (do (core.load-module "arm.shenmod")
        (core.build-forms Forms Flags 183 65536 (/. C Op (machine.arm64 C Op))))
  "windows-x86-64" Forms Flags ->
    (do (core.load-module "windows.shenmod")
        (core.build-forms Forms Flags 34404 4096 (/. C Op (machine.windows-x86-64 C Op))))
  "linux-x86-64" Forms Flags ->
    (do (core.load-module "x86.shenmod")
        (core.build-forms Forms Flags 62 4096 (/. C Op (machine.x86-64 C Op))))
  Target _ _ -> (error "unsupported runtime target ~A" Target))

(define compile-runtime
  Role Static Target IdFile Out ->
    (if (and Static (not (element? Target ["linux-arm64" "linux-x86-64"])))
        (error "static runtime requires Linux")
        (core.write-image Out (build Target (assemble Role Static Target IdFile)
                                     ["--unsafe" "--smt" "--prune"]))))

(define command
  ["--unsafe" "--smt" "--library" T Id Image Out] ->
    (let _ (core.load-module "shared.shenmod")
         Forms (assemble embed false T Id)
         Flags ["--unsafe" "--smt" "--prune" [payload (shen-jit.read-file Image false)]]
      (core.write-image Out (core.shared-build T Forms Flags (core.basename (reverse (explode Out)) ""))))
  ["--unsafe" "--smt" "--static" "--runner" T I O] -> (compile-runtime runner true T I O)
  ["--unsafe" "--smt" "--static" T I O] -> (compile-runtime builder true T I O)
  ["--unsafe" "--smt" "--runner" T I O] -> (compile-runtime runner false T I O)
  ["--unsafe" "--smt" T I O] -> (compile-runtime builder false T I O)
  ["--unsafe" T I O] -> (core.write-image O (build T (assemble builder false T I) ["--unsafe"]))
  _ -> (error "usage: runtime.shen --unsafe [--smt [--static] [--runner]] TARGET ID-FILE OUTPUT"))

(command (tl (value *argv*))))
