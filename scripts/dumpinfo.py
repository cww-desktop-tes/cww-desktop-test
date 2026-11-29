import sys

# Parses a Crashpad/Electron .dmp and prints the exception code/address plus
# the module that contains the faulting address.
# Verified against minidump 0.0.24:
#   MinidumpFile.exception -> ExceptionList.exception_records[]
#     -> MINIDUMP_EXCEPTION_STREAM.ExceptionRecord (MINIDUMP_EXCEPTION)
#     -> ExceptionCode (enum or int), ExceptionAddress
#   MinidumpFile.modules -> MinidumpModuleList.modules[]
#     -> MinidumpModule.name / .baseaddress / .size / .endaddress
#
# Robustness rules (learned from run #6, 2026-11-30):
# - A single bad module name (e.g. lone surrogates from a corrupt UTF-16
#   string) must never kill the whole parse or the CI step: every module
#   is read in its own try/except, stdout is errors='replace', and this
#   script ALWAYS exits 0. A parse failure is reported in the output,
#   never as a process exit code.
# - The faulting module is identified by address range even when its
#   name is unreadable, and printed again at the end.

try:
    sys.stdout.reconfigure(errors="replace")
except Exception:
    pass

try:
    from minidump.minidumpfile import MinidumpFile
except Exception as e:
    print("minidump import failed:", repr(e))
    sys.exit(0)


def safe_str(v):
    try:
        if v is None:
            return "?"
        if isinstance(v, bytes):
            return v.decode("utf-8", "replace")
        s = str(v)
        # Drop lone surrogates / non-printables that break pipe encoding.
        return s.encode("utf-8", "replace").decode("utf-8", "replace")
    except Exception:
        return "?"


def main():
    if len(sys.argv) < 2:
        print("usage: dumpinfo.py <dump-path>")
        return
    path = sys.argv[1]
    try:
        m = MinidumpFile.parse(path)
    except Exception as e:
        print("dump parse failed:", repr(e))
        return

    addr = None
    print("=== exception ===")
    try:
        exlist = m.exception
        if exlist is None:
            print("no exception stream in dump")
        else:
            records = getattr(exlist, "exception_records", None)
            if records is None:
                records = getattr(exlist, "exceptions", None)
            if records is None and hasattr(exlist, "ExceptionRecord"):
                records = [exlist]
            if not records:
                print("exception list empty")
            for rec in records:
                try:
                    er = getattr(rec, "ExceptionRecord", rec)
                    code = getattr(er, "ExceptionCode", None)
                    try:
                        code_int = code.value if hasattr(code, "value") else int(code)
                        code_str = "0x%08x" % code_int
                    except Exception:
                        code_str = safe_str(code)
                    try:
                        code_name = code.name if hasattr(code, "name") else ""
                    except Exception:
                        code_name = ""
                    address = getattr(er, "ExceptionAddress", None)
                    print("thread:", safe_str(getattr(rec, "ThreadId", "?")))
                    print("code:", code_str, safe_str(code_name))
                    print(
                        "address:",
                        hex(address) if isinstance(address, int) else safe_str(address),
                    )
                    if isinstance(address, int):
                        addr = address
                except Exception as e:
                    print("exception record read failed:", repr(e))
    except Exception as e:
        print("exception read failed:", repr(e))

    print("=== modules ===")
    fault_mod = None
    try:
        ml = m.modules
        mods = getattr(ml, "modules", None)
        if mods is None:
            try:
                mods = list(ml)
            except Exception as e:
                print("module list not iterable:", repr(e))
                mods = []
        print("module count:", len(mods))
        for idx, mod in enumerate(mods):
            try:
                name = safe_str(getattr(mod, "name", "?"))
                base = getattr(mod, "baseaddress", getattr(mod, "base_address", None))
                size = getattr(mod, "size", None)
                mark = ""
                if (
                    addr is not None
                    and isinstance(base, int)
                    and isinstance(size, int)
                    and base <= addr < base + size
                ):
                    mark = "  <== FAULT HERE"
                    fault_mod = (idx, name, base, size)
                if isinstance(base, int) and isinstance(size, int):
                    print(hex(base), "-", hex(base + size), name, mark)
                else:
                    print(safe_str(base), "-", safe_str(size), name, mark)
            except Exception as e:
                print("module #%d read failed:" % idx, repr(e))
    except Exception as e:
        print("modules read failed:", repr(e))

    print("=== fault ===")
    if addr is None:
        print("faulting module: no exception address")
    elif fault_mod is not None:
        idx, name, base, size = fault_mod
        print("faulting module: #%d %s" % (idx, name))
        print("faulting module base: %s offset: +%s" % (hex(base), hex(addr - base)))
    else:
        print("faulting module: not identified (address outside all modules)")


try:
    main()
except Exception as e:
    try:
        print("dumpinfo failed:", repr(e))
    except Exception:
        pass
sys.exit(0)
