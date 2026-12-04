# blink

Prebuilt [blink](https://github.com/jart/blink) binaries, a userspace x86-64 Linux emulator with a JIT.

The Titanium SDK build uses them on macOS to run the 64-bit Linux `mksnapshot` executables that ship with the
V8 library archive, so that the Android V8 startup snapshot can be generated locally for the arm64 and x86_64
ABIs without Docker or a remote snapshot server. See `build/lib/v8-snapshot-emulation.js`.

| File | Host |
|---|---|
| `darwin-arm64/blink` | macOS on Apple Silicon |
| `darwin-x64/blink` | macOS on Intel |

## Provenance

Built from blink commit `f006a4f` with `blink-x86-fidelity.patch` applied. The patch fixes x86 semantics that
`mksnapshot` depends on to reproduce V8's embedded builtins byte for byte on a non-x86 host:

- `cmpsd`/`cmpss` wrote truncated comparison masks, and the NLT/NLE predicates mishandled NaN.
- `cvttsd2si`, `cvtsd2si` and the float variants returned a truncated value instead of the x86
  "integer indefinite" on overflow or NaN.
- Invalid `add`/`sub`/`mul`/`div`/`sqrt` produced the host's positive default NaN instead of x86's negative one
  (interpreter and JIT kernels).
- The x87 control word started as 0 instead of 0x037F.
- `brk` used the host page size, which corrupts glibc's heap on 16 KB-page hosts.
- `sqrtpd` only moved 32 bits per lane.

To rebuild (needs GNU make 4 and clang):

```bash
git clone https://github.com/jart/blink && cd blink && git checkout f006a4f
git apply /path/to/blink-x86-fidelity.patch
make -j8 o//blink/blink                                   # native
make -j8 MODE=x64 CC="cc -arch x86_64" o/x64/blink/blink  # Intel macOS from Apple Silicon
strip -x o//blink/blink
```

The SDK invokes blink as `blink -m <ld-linux-x86-64.so.2> --library-path <libdir> mksnapshot ...`; `-m` is the
memory-safety mode needed on hosts whose page size is not 4 KB.

## License

blink is licensed under the ISC license, see `LICENSE`.
