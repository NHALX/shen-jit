(shen.x.namespace shen0
  (use module)
  (externals [*argv*])

\\ Resolve the core beside this script, even from another working directory.
(define prefix
  [] File -> File
  [Char | Rest] File -> (prefix Rest (cn Char File)))

(define core-path
  [] -> "compiler.shenmod"
  ["/" | Parent] -> (prefix Parent "/compiler.shenmod")
  [_ | Rest] -> (core-path Rest))

(module.load (core-path (reverse (explode (hd (value *argv*)))))))

(shen.x.namespace shen0
  (use shen0.machine => machine)
  (externals [*argv*])

(define build
  Source Options Machine Align Emit ->
    (trap-error
      (build-forms (read-input Source (element? "--program" Options)) Options Machine Align Emit)
      (/. E (error "~A: ~A" Source (error-to-string E)))))

(define command
  [Flag | Rest] Options ->
    (command Rest [Flag | Options])
    where (and (element? Flag ["--smt" "--program" "--unsafe" "--report" "--prune"])
               (not (element? Flag Options)))
  ["linux-arm64" Source Dest] Options ->
    (do (load-module "arm.shenmod")
        (write-image Dest (build Source Options 183 65536 (/. C Op (machine.arm64 C Op)))))
  ["windows-x86-64" Source Dest] Options ->
    (do (load-module "windows.shenmod")
        (write-image Dest (build Source Options 34404 4096 (/. C Op (machine.windows-x86-64 C Op)))))
  ["linux-x86-64" Source Dest] Options ->
    (do (load-module "x86.shenmod")
        (write-image Dest (build Source Options 62 4096 (/. C Op (machine.x86-64 C Op)))))
  [Target Source _] _ -> (error "~A: unsupported target ~A" Source Target)
  _ _ -> (error "usage: shen-jit script tools/shen0/compile.shen [--smt] [--program] [--unsafe] [--report] [--prune] TARGET SOURCE OUTPUT"))

(command (tl (value *argv*)) []))
