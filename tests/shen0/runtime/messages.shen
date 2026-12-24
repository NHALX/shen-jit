\\ With a 16 MiB heap, each 8 MiB graph fits alone but not twice.
(define fg.check
  true -> []
  false -> (simple-error "fragment check failed"))

(define fg.double
  0 S -> S
  N S -> (fg.double (- N 1) (cn S S)))

(define fg.take
  R -> (let B (shen-jit.bytes 262136)
            T (fg.double 18 "q")
            S (channel.sender R)
            _ (shen-jit.u8! B 0 19)
            _ (channel.send S [B [T B] T])
            _ (shen-jit.u8! B 0 44)
            Got (channel.receive R)
            A (hd Got)
            U (hd (nth 2 Got))
            C (nth 2 (nth 2 Got))
            V (nth 3 Got)
            _ (shen-jit.collect)
            _ (shen-jit.u8! C 1 22)
            _ (fg.check (and (shen-jit.same? A C) (shen-jit.same? U V)))
            _ (fg.check (and (= (shen-jit.u8 A 0) 19) (= (shen-jit.u8 A 1) 22)))
            _ (fg.check (and (= (shen-jit.u8 B 0) 44) (= T U)))
         [A U]))

(define fg.rollback
  R -> (let S (channel.sender R)
            B (shen-jit.bytes 8388608)
            _ (channel.send S [B B])
            _ (channel.send S after)
            _ (fg.check (= "out of memory" (trap-error (channel.receive R) (/. E (error-to-string E)))))
            _ (fg.check (= after (channel.receive R)))
            _ (channel.send S B)
            _ (channel.close R)
            _ (fg.check (= "channel closed" (trap-error (channel.send S B) (/. E (error-to-string E)))))
         (fg.check (= 8388608 (shen-jit.bytes-length B)))))

(define fg.supply
  R -> (let B (shen-jit.bytes 2097152)
            _ (shen-jit.u8! B 2097151 23)
         (channel.send (channel.sender R) B)))

(define fg.standalone
  R -> (let _ (fg.supply R)
            _ (shen-jit.collect)
            B (channel.receive R)
            _ (shen-jit.collect)
         (fg.check (= 23 (shen-jit.u8 B 2097151)))))

(define fg.reclaim
  _ 0 -> []
  R N -> (let _ (fg.take R)
              _ (shen-jit.collect)
           (fg.reclaim R (- N 1))))

(define fg.immediates
  R -> (let S (channel.sender R)
            _ (channel.send S 0)
            _ (channel.send S -17)
            _ (channel.send S [tail])
            _ (fg.check (= 0 (channel.receive R)))
            _ (fg.check (= [R -17] (channel.receive-any [R])))
            _ (fg.check (= [tail] (channel.receive R)))
            _ (channel.send S 1)
            _ (channel.close R)
         (fg.check (= "channel closed" (trap-error (channel.send S 0) (/. E (error-to-string E)))))))

(fg.immediates (channel.new 3))
(fg.rollback (channel.new 2))
(fg.standalone (channel.new 1))
(fg.reclaim (channel.new 1) 40)
(do (set *fg.saved* (fg.take (channel.new 1))) [])
(output "fragment ownership passed~%")
