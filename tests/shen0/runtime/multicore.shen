\\ Fixed work at every worker count. Process CPU divided by wall time
\\ distinguishes concurrent work from time spent waiting on a mutex.
(define mc.report
  Name K Wall Cpu ->
    (let Elapsed (- (get-time unix) Wall)
         Used (- (get-time run) Cpu)
      (output "MEASURE ~A ~A ~A ~A~%" Name K Elapsed Used)))

(define mc.range
  0 Xs -> Xs
  N Xs -> (mc.range (- N 1) [N | Xs]))

(define mc.sum
  [] S -> S
  [X | Xs] S -> (mc.sum Xs (+ S X)))

\\ Keep a fresh chain live across each collection and read every cell.
(define mc.collect
  0 S -> S
  N S -> (let Items (mc.range 8192 [])
              _ (shen-jit.collect)
           (mc.collect (- N 1) (mc.sum Items S))))

(define mc.worker
  [Go Back] -> (do (channel.send Back (mc.collect 8 0))
                   (channel.send Back (mc.collect (channel.receive Go) 0))))

(define mc.start
  F Back -> (let R (channel.new 1)
                 S (channel.sender R)
                 P (isolate.spawn F [(channel.give R) Back])
              [S (isolate.monitor P)]))

(define mc.send
  [] _ -> done
  [[S _] | Ws] X -> (do (channel.send S X) (mc.send Ws X)))

(define mc.await
  _ 0 _ -> done
  R K X -> (if (= (channel.receive R) X)
               (mc.await R (- K 1) X)
               (simple-error "wrong reply")))

(define mc.join
  [_ M] -> (if (= (hd (tl (tl (channel.receive M)))) normal)
               (channel.close M)
               (simple-error "worker failed")))

(define mc.private
  K ->
    (let R (channel.new K)
         Back (channel.sender R)
         Workers (map (/. I (mc.start mc.worker Back)) (mc.range K []))
         _ (mc.await R K (* 8 33558528))
         N (/ 4096 K)
         Wall (get-time unix)
         Cpu (get-time run)
         _ (mc.send Workers N)
         _ (mc.await R K (* N 33558528))
         _ (mc.report private-gc K Wall Cpu)
         _ (map (function mc.join) Workers)
      (channel.close R)))

\\ Sort a permutation of 1..2048 per input. A stride coprime to 2048
\\ visits every value. Validate all sorted keys as well as map order.
(define mc.keys
  0 _ Xs -> Xs
  N I Xs -> (mc.keys (- N 1) (if (> I 1791) (- I 1791) (+ I 257)) [I | Xs]))

(define mc.merge
  [] Ys -> Ys
  Xs [] -> Xs
  [X | Xs] [Y | Ys] -> (if (< X Y)
                            [X | (mc.merge Xs [Y | Ys])]
                            [Y | (mc.merge [X | Xs] Ys)]))

(define mc.split
  0 Xs Ys -> (mc.merge (mc.sort Ys) (mc.sort Xs))
  N [X | Xs] Ys -> (mc.split (- N 1) Xs [X | Ys]))

(define mc.sort
  [X] -> [X]
  Xs -> (mc.split (/ (length Xs) 2) Xs []))

(define mc.job
  I -> (if (= (mc.sort (mc.keys 2048 I [])) (mc.range 2048 []))
           I (simple-error "wrong sort")))

(define mc.parallel
  K ->
    (let Items (mc.range 1024 [])
         Wall (get-time unix)
         Cpu (get-time run)
         Got (parallel.map K mc.job Items)
      (if (= Items Got) (mc.report parallel-sort K Wall Cpu)
          (simple-error "wrong map order"))))

\\ One message per waiting receiver per round. Wait for all acknowledgments
\\ before advancing so a fast worker cannot consume another worker's share.
(define mc.echo
  [Go Back] -> (do (channel.send Back ready) (mc.answer Go Back)))

(define mc.answer
  Go Back -> (let X (channel.receive Go)
               (if (= X done) done
                   (do (channel.send Back X) (mc.answer Go Back)))))

(define mc.round
  _ _ _ 0 -> done
  R K Ws N -> (do (mc.send Ws N)
                  (mc.await R K N)
                  (mc.round R K Ws (- N 1))))

(define mc.fan
  K ->
    (let R (channel.new K)
         Back (channel.sender R)
         Workers (map (/. I (mc.start mc.echo Back)) (mc.range K []))
         _ (mc.await R K ready)
         _ (mc.round R K Workers 32)
         Wall (get-time unix)
         Cpu (get-time run)
         _ (mc.round R K Workers (/ 8192 K))
         _ (mc.report fan-out K Wall Cpu)
         _ (mc.send Workers done)
         _ (map (function mc.join) Workers)
      (channel.close R)))

\\ Each worker repeatedly sends a standalone half MiB buffer. Mutate the
\\ receiver's copy to check that it does not alias the sender's storage.
(define mc.writer
  [Go Back] -> (let B (shen-jit.bytes 524288)
                    _ (shen-jit.u8! B 0 37)
                    _ (shen-jit.u8! B 524287 123)
                    _ (mc.write Back B 2)
                 (mc.write Back B (channel.receive Go))))

(define mc.write
  _ _ 0 -> done
  Back B N -> (do (shen-jit.u8! B 262144 (shen.mod N 256))
                  (channel.send Back B)
                  (mc.write Back B (- N 1))))

(define mc.read
  _ 0 Sum -> Sum
  R N Sum ->
    (let B (channel.receive R)
      (if (and (= (shen-jit.bytes-length B) 524288)
               (= (shen-jit.u8 B 0) 37)
               (= (shen-jit.u8 B 524287) 123))
          (do (shen-jit.u8! B 0 0)
              (mc.read R (- N 1) (+ Sum (shen-jit.u8 B 262144))))
          (simple-error "corrupt buffer"))))

(define mc.buffers
  K ->
    (let R (channel.new K)
         Back (channel.sender R)
         Workers (map (/. I (mc.start mc.writer Back)) (mc.range K []))
         _ (mc.read R (* K 2) 0)
         Wall (get-time unix)
         Cpu (get-time run)
         _ (mc.send Workers (/ 1024 K))
         Sum (mc.read R 1024 0)
         _ (mc.report buffers K Wall Cpu)
         _ (map (function mc.join) Workers)
         _ (channel.close R)
      (if (= Sum 130560) done (simple-error "wrong buffer checksum"))))

\\ All workers repeatedly probe the same prepublished name. Construct
\\ the text at runtime so the compiler cannot replace intern with a symbol.
(define mc.probe
  0 _ -> ready
  N Text -> (if (= (intern Text) mc.shared)
                (mc.probe (- N 1) Text)
                (simple-error "wrong symbol")))

(define mc.lookup
  [Go Back] -> (let Text (cn "mc." "shared")
                    _ (channel.send Back (mc.probe 1024 Text))
                 (channel.send Back (mc.probe (channel.receive Go) Text))))

(define mc.intern
  K -> (let R (channel.new K)
            Back (channel.sender R)
            Workers (map (/. I (mc.start mc.lookup Back)) (mc.range K []))
            _ (mc.await R K ready)
            Wall (get-time unix)
            Cpu (get-time run)
            _ (mc.send Workers (/ 4194304 K))
            _ (mc.await R K ready)
            _ (mc.report intern K Wall Cpu)
            _ (map (function mc.join) Workers)
         (channel.close R)))

(define mc.run
  K -> (do (mc.private K)
           (parallel.map K mc.job (mc.range (* 4 K) []))
           (mc.parallel K)
           (mc.fan K)
           (mc.buffers K)
           (mc.intern K)
           done))
