(module.load "tools/shen0/compiler.shenmod")
(shen0.load-module "arm.shenmod")
(shen0.load-module "macos.shenmod")

(shen.x.namespace shen0
  (import shen0.mac command)
  (externals [*argv*])

(command (tl (value *argv*)) []))
