(define rotating.fill
  D [] -> D
  D [K | Ks] -> (do (shen.dict-> D K 1) (rotating.fill D Ks)))

(define rotating.read
  _ _ _ R 0 -> R
  D All [] R N -> (rotating.read D All All R N)
  D All [K | Ks] _ N -> (rotating.read D All Ks (shen.<-dict D K) (- N 1)))

(define rotating.write
  _ _ _ 0 -> done
  D All [] N -> (rotating.write D All All N)
  D All [K | Ks] N ->
    (do (shen.dict-> D K 2) (rotating.write D All Ks (- N 1))))

(define rotating.run
  N -> (let Keys (map (/. X (cn "key-" (str X))) [1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16])
            D (rotating.fill (shen.dict 100) Keys)
            Start (get-time unix)
            Last (rotating.read D Keys Keys 0 N)
            Mid (get-time unix)
            _ (rotating.write D Keys Keys N)
            End (get-time unix)
         (if (and (= Last 1) (= (map (/. K (shen.<-dict D K)) Keys) (map (/. K 2) Keys)))
             (output "DICT ~A ~A~%" (- Mid Start) (- End Mid))
             (simple-error "rotating dictionary mismatch"))))

(define lookup.cycle
  0 _ _ -> done
  Count [] All -> (lookup.cycle (- Count 1) All All)
  Count [[Text Key] | Tail] All ->
    (if (= (intern Text) Key) (lookup.cycle Count Tail All)
        (simple-error "symbol lookup mismatch")))

(define lookup.word
  N -> (let Prefix "example.attribute."
            Text (cn Prefix (str N))
         [Text (intern Text)]))

(define lookup.worker
  [Back K] -> (let Names (map (function lookup.word) (mc.range K []))
                   _ (lookup.cycle 8 Names Names)
                   Start (get-time unix)
                   _ (lookup.cycle (/ 4194304 K) Names Names)
                (channel.send Back (- (get-time unix) Start))))

(define lookup.run
  K -> (let R (channel.new 1)
            _ (isolate.spawn lookup.worker [(channel.sender R) K])
            Elapsed (channel.receive R)
          (do (channel.close R)
              (output "KEYS ~A ~A~%" K Elapsed))))
