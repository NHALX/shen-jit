# Memory outside the heap

A byte buffer lives in the Shen heap, where the collector may move it. Memory outside the heap stays where it is, so C
can keep its address, a `blocking` call needs no copy, and the collector never copies or scans it, however large.

It is a pointer with a length. A pointer from C has none, and cannot be read until you state how many bytes it reaches.
Then it works with what works on a byte buffer, in place, each access checked against that length:

```shen
\\ struct point { double x, y; int32_t id; };   /* 24 bytes */
(define-foreign make-points mine "make_points" (int32) --> pointer)
(define-foreign free-points mine "free_points" (pointer) --> void)

(let P (make-points 1000)
     M (shen-jit.pointer-sized P 24000)
  (do (shen-jit.f64! M 72 1.5)                                     \\ x of point 3
      (output "~A ~A~%" (shen-jit.f64 M 72) (shen-jit.s32 M 88))   \\ and its id
      (shen-jit.pointer-kill M)
      (free-points P)))
```

`lib/memory.shen` allocates it, in Shen alone. Give it to C as a `pointer`:

```shen
(define-foreign c-read libc "read" (int32 pointer int64) --> int64 blocking)

(let M (memory.alloc 1073741824)    \\ 1 GB, all zero
  (do (c-read Fd M 1073741824)
      (output "~A~%" (shen-jit.u32 M 0))
      (memory.free M)))
```

```sh
shen-jit eval -m memory -l program.shen
```

- **Nothing frees it for you,** unless you ask for that below. `memory.free` frees and kills it, and forgetting to leaks,
  as in C.
- **The length you state is trusted,** and it is the one thing not checked. A wrong one, or memory C has freed, can
  crash. Kill a pointer once its memory is gone, so that using it raises.
- **Each sized pointer stands alone.** Killing one kills no other, nor the pointer it came from.
- **A saved image holds it dead,** and the memory itself is not saved: a byte buffer is what lasts in an image.
- **The same code works on both.** `u8`, `u16`, `u32`, `s32` and `f64`, and the stores `u8!`, `u16!`, `u32!` and `f64!`,
  compile inline for a buffer and for a pointer. The others call a runtime helper for both.

## Files as memory

`lib/mmap.shen` gives all of a file as such a pointer, on each system, in Shen alone. Nothing is read until it is touched:

```shen
(let M (mmap.read "data.bin")
  (do (output "~A bytes, starting ~A~%" (shen-jit.bytes-length M) (shen-jit.u8 M 0))
      (mmap.close M)))
```

```sh
shen-jit eval -m mmap -l program.shen
```

| Function | What it does |
| --- | --- |
| `(mmap.read Path)` | All of a file, read only |
| `(mmap.read-write Path)` | All of a file, where what is written reaches the file |
| `(mmap.create Path N)` | A new file of N zero bytes, replacing any there, as `mmap.read-write` |
| `(mmap.close M)` | Unmaps it and kills M |

A relative path is taken from the directory `cd` sets, as `open` takes it, and an absolute one as it is. An empty file cannot be mapped, and raises, and so does a store into what `mmap.read` gives. One thing no check can catch
ends the process: an access past the end of a file that something has since made shorter.

## Memory that releases itself

`lib/handle.shen` wraps such memory in a handle, which reads and writes the same bytes, and releases it once nothing
reaches the handle:

```shen
(define buffer
  N -> (handle.wrap (memory.alloc N) (/. M (memory.free M))))

(define mapped
  Path -> (handle.wrap (mmap.read Path) (/. M (mmap.close M))))
```

```sh
shen-jit eval -m memory -m mmap -m handle -l program.shen
```

- **It is released some time later:** in the next `handle.wrap` or `(handle.sweep)` after a collection finds it dead, or
  as the isolate that holds it ends, unless one of the isolate's globals holds it then; and not at all if the program
  ends first, which leaves it to the system. Handles count what they hold, so that memory
  outside the heap brings collections too.
- **`(handle.close H)` releases it now,** for what should not wait: on Windows, a mapped file cannot be deleted. H then
  raises when used, and closing it again does nothing.
- **A copy from `shen-jit.pointer-sized` keeps its handle alive,** until the handle is closed, after which it must not be
  used.
- **The function that releases it must not refer to the handle,** or the handle will never die.
