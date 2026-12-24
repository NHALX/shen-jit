"""Linux static release probes, also used against the C recovery launcher."""
import os
from pathlib import Path
import signal
import subprocess
import time
from tempfile import TemporaryDirectory


def elf(path):
    # Inspect the loadable file, including saved and closed executables.
    # A static PIE can have a dynamic section for its own relocations.
    info = subprocess.check_output(["readelf", "-W", "-l", "-d", path],
                                   env=dict(os.environ, LC_ALL="C"), text=True, timeout=10)
    if "LOAD " not in info or "INTERP " in info or "(NEEDED)" in info:
        raise ValueError(f"{path} is not a standalone ELF executable")


def launcher(path):
    elf(path)
    # Probe a real library and symbol. A miss on an invented library could
    # hide a working resolver even when feature publication is disabled.
    env = dict(os.environ, SHEN_JIT_MAX_HEAP="1G", SHEN_JIT_PATH="lib")
    env.pop("SHEN_JIT_IMAGE", None)
    result = subprocess.check_output([
        path, "eval", "-m", "ffi",
        "-e", '(shen-jit.library static-probe ["libc.so.6"])',
        "-e", '(define-foreign static-strlen static-probe "strlen" (string) --> int64)',
        "-e", '(element? shen-jit/ffi (shen.x.features.current))',
        "-e", '(trap-error (static-strlen "abc") (/. E (error-to-string E)))',
    ], text=True, timeout=30, env=env)
    if result.splitlines()[-2:] != ["false", "foreign: this static build cannot load libraries"]:
        raise ValueError((path, result))
    print(path, "static ELF, feature and foreign call checks passed", flush=True)


def stops(host, rounds):
    # fault-proxy requires sockets through the FFI. Park a static worker
    # on a channel instead, and wait for it to signal before stopping.
    with TemporaryDirectory() as tmp:
        ready = Path(tmp) / "ready"
        code = f"""(define wait-on-channel C ->
                      (do (close (open "{ready}" out)) (channel.receive C)))"""
        start = """(let P (isolate.spawn wait-on-channel (channel.give (channel.new 1)))
                     (channel.receive (isolate.monitor P)))"""
        env = dict(os.environ, SHEN_JIT_MAX_HEAP="1G")
        env.pop("SHEN_JIT_IMAGE", None)
        for _ in range(rounds):
            for sig in (signal.SIGINT, signal.SIGTERM):
                with subprocess.Popen([host, "eval", "-e", code, "-e", start],
                                      stdout=subprocess.DEVNULL, env=env) as child:
                    try:
                        deadline = time.monotonic() + 5
                        while not ready.exists():
                            if child.poll() is not None or time.monotonic() >= deadline:
                                raise ValueError(f"{host} worker never started")
                            time.sleep(0.01)
                        child.send_signal(sig)
                        if child.wait(timeout=5) != -sig:
                            raise ValueError((host, sig, child.returncode))
                    finally:
                        if child.poll() is None:
                            child.kill()
                ready.unlink()
    print(host, rounds, "rounds of static worker SIGINT and SIGTERM passed", flush=True)
