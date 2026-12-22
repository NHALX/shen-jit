\\ Run the pinned composer sources on Shen/Scheme with the same arguments
\\ as the binary. Only the command's file name changes in *argv*.
(set *hush* true)
(load "build/tools/source-positions.shen")
(define compose-source
  File -> (load (cn (nth 2 (value *argv*)) (cn "/src/" File))))
(map (fn compose-source) ["reindent.shen" "compose.shen" "cli.shen"])
(set *argv* (tl (value *argv*)))
(compose.cli.main)
