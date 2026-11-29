import sys

from minidump.minidumpfile import MinidumpFile

# Parses a Crashpad/Electron .dmp and prints the exception code/address plus
# the module that contains the faulting address.
# Verified against minidump 0.0.24:
#   MinidumpFile.exception -> ExceptionList.exception_records[]
#     -> MINIDUMP_EXCEPTION_STREAM.ExceptionRecord (MINIDUMP_EXCEPTION)
#     -> ExceptionCode (enum or int), ExceptionAddress
#   MinidumpFile.modules -> MinidumpModuleList.modules[]
#     -> MinidumpModule.name / .baseaddress / .size / .endaddress

path = sys.argv[1]
m = MinidumpFile.parse(path)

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
            print("exception list empty; raw:", repr(exlist)[:500])
        for rec in records:
            er = getattr(rec, "ExceptionRecord", rec)
            code = getattr(er, "ExceptionCode", None)
            try:
                code_int = code.value if hasattr(code, "value") else int(code)
                code_str = "0x%08x" % code_int
            except Exception:
                code_str = repr(code)
            try:
                code_name = code.name if hasattr(code, "name") else ""
            except Exception:
                code_name = ""
            address = getattr(er, "ExceptionAddress", None)
            print("thread:", getattr(rec, "ThreadId", "?"))
            print("code:", code_str, code_name)
            print(
                "address:",
                hex(address) if isinstance(address, int) else repr(address),
            )
            if isinstance(address, int):
                addr = address
except Exception as e:
    print("exception read failed:", repr(e))
    try:
        print("exception object:", repr(m.exception)[:500])
    except Exception:
        pass

print("=== modules ===")
try:
    ml = m.modules
    mods = getattr(ml, "modules", None)
    if mods is None:
        mods = list(ml)
    print("module count:", len(mods))
    for mod in mods:
        name = getattr(mod, "name", "?")
        if isinstance(name, bytes):
            name = name.decode("utf-8", "replace")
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
        if isinstance(base, int) and isinstance(size, int):
            print(hex(base), "-", hex(base + size), name, mark)
        else:
            print(repr(base), "-", repr(size), name, mark)
except Exception as e:
    print("modules read failed:", repr(e))
    try:
        print(
            "MinidumpFile attrs:",
            [a for a in dir(m) if not a.startswith("_")],
        )
    except Exception:
        pass
