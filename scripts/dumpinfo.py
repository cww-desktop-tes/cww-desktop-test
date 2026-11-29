import sys

from minidump.minidumpfile import MinidumpFile

path = sys.argv[1]
m = MinidumpFile.parse(path)

addr = None
print("=== exception ===")
try:
    ex = m.exception
    if ex is None:
        print("no exception stream in dump")
    else:
        er = ex.exception_record
        print("code:", hex(er.ExceptionCode))
        print("address:", hex(er.ExceptionAddress))
        addr = er.ExceptionAddress
except Exception as e:
    print("exception read failed:", repr(e))
    try:
        print("exception object:", repr(m.exception)[:500])
    except Exception:
        pass

print("=== modules ===")
try:
    mods = m.modules
    if isinstance(mods, dict):
        mods = list(mods.values())
    print("module count:", len(mods))
    for mod in mods:
        name = mod.name
        if isinstance(name, bytes):
            name = name.decode("utf-8", "replace")
        base = mod.base_address
        size = mod.size
        mark = ""
        if addr is not None and base <= addr < base + size:
            mark = "  <== FAULT HERE"
        print(hex(base), "-", hex(base + size), name, mark)
except Exception as e:
    print("modules read failed:", repr(e))
    try:
        print(
            "MinidumpFile attrs:",
            [a for a in dir(m) if not a.startswith("_")],
        )
    except Exception:
        pass
