(module.load "tools/shen0/compiler.shenmod")
(shen0.load-module "analysis.shenmod")

(shen.x.namespace shen0
  (import shen0.flow analyze)
  (externals [*argv*])

(analyze (tl (value *argv*)) []))
