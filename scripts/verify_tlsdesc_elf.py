#!/usr/bin/env python3
"""Verify AArch64 shared library ELF relocations (TLSDESC vs initial-exec static TLS) and LF_* exports."""

from __future__ import annotations

import argparse
import pathlib
import struct
import sys

ELF_MAGIC = b"\x7fELF"
ELFCLASS64 = 2
ELFDATA2LSB = 1
ET_DYN = 3
EM_AARCH64 = 183

SHT_DYNSYM = 11
SHT_RELA = 4
SHT_DYNAMIC = 6
SHT_NOBITS = 8  # .bss and .tbss have no file payload; sh_offset + sh_size may exceed EOF

DT_FLAGS = 30
DF_STATIC_TLS = 0x10

R_AARCH64_TLS_TPREL64 = 1030  # initial-exec static TLS (breaks musl dlopen!)
R_AARCH64_TLSDESC = 1031      # dynamic TLSDESC relocation (safe on HarmonyOS musl)

REQUIRED_EXPORTS = (
    "LF_Version",
    "LF_RegisterProtector",
    "LF_RegisterExitCallback",
    "LF_CheckConfig",
    "LF_Start",
    "LF_Stop",
    "LF_NotifyNetworkChange",
    "LF_UpdatePowerMode",
    "LF_GetStatusJSON",
    "LF_GetMetricsJSON",
    "LF_FreeString",
)


def read_cstr(blob: bytes, offset: int) -> str:
    if offset < 0 or offset >= len(blob):
        return ""
    end = blob.find(b"\x00", offset)
    if end == -1:
        end = len(blob)
    return blob[offset:end].decode("utf-8", errors="replace")


def verify_elf_bytes(data: bytes, require_ifaddrs_fix: bool = False) -> dict[str, object]:
    if len(data) < 64:
        raise ValueError("File smaller than 64-byte ELF64 header")
    if data[0:4] != ELF_MAGIC:
        raise ValueError("Not an ELF binary")
    if data[4] != ELFCLASS64 or data[5] != ELFDATA2LSB:
        raise ValueError(f"Expected ELF64 little-endian (class={data[4]}, data={data[5]})")

    e_type, e_machine = struct.unpack_from("<HH", data, 16)
    if e_type != ET_DYN:
        raise ValueError(f"Expected ET_DYN (shared object), got e_type={e_type}")
    if e_machine != EM_AARCH64:
        raise ValueError(f"Expected EM_AARCH64 ({EM_AARCH64}), got e_machine={e_machine}")

    e_shoff, _e_flags, _e_ehsize, _e_phentsize, _e_phnum, e_shentsize, e_shnum, e_shstrndx = struct.unpack_from(
        "<QIHHHHHH", data, 40
    )
    if e_shoff == 0 or e_shnum == 0 or e_shentsize < 64:
        raise ValueError("Missing ELF64 section header table")

    sections: list[dict[str, int]] = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        sh_name, sh_type, sh_flags, sh_addr, sh_offset, sh_size, sh_link, sh_info, sh_addralign, sh_entsize = (
            struct.unpack_from("<IIQQQQIIQQ", data, off)
        )
        sections.append(
            {
                "name_off": sh_name,
                "type": sh_type,
                "flags": sh_flags,
                "addr": sh_addr,
                "offset": sh_offset,
                "size": sh_size,
                "link": sh_link,
                "info": sh_info,
                "entsize": sh_entsize,
            }
        )

    static_tls_flagged = False
    tprel64_count = 0
    tlsdesc_count = 0
    exported_symbols: set[str] = set()
    imported_symbols: set[str] = set()

    for sec in sections:
        sh_type = sec["type"]
        sh_offset = sec["offset"]
        sh_size = sec["size"]
        sh_entsize = sec["entsize"]
        if sh_type != SHT_NOBITS and sh_offset + sh_size > len(data):
            raise ValueError("Corrupt ELF section extends past EOF")

        if sh_type == SHT_DYNAMIC and sh_entsize >= 16:
            for pos in range(sh_offset, sh_offset + sh_size, sh_entsize):
                d_tag, d_val = struct.unpack_from("<qQ", data, pos)
                if d_tag == 0:
                    break
                if d_tag == DT_FLAGS and (d_val & DF_STATIC_TLS) != 0:
                    static_tls_flagged = True

        elif sh_type == SHT_RELA and sh_entsize >= 24:
            for pos in range(sh_offset, sh_offset + sh_size, sh_entsize):
                _r_offset, r_info, _r_addend = struct.unpack_from("<QQq", data, pos)
                r_type = r_info & 0xFFFFFFFF
                if r_type == R_AARCH64_TLS_TPREL64:
                    tprel64_count += 1
                elif r_type == R_AARCH64_TLSDESC:
                    tlsdesc_count += 1

        elif sh_type == SHT_DYNSYM and sh_entsize >= 24:
            strtab_idx = sec["link"]
            if strtab_idx < len(sections):
                strsec = sections[strtab_idx]
                str_blob = data[strsec["offset"] : strsec["offset"] + strsec["size"]]
                for pos in range(sh_offset, sh_offset + sh_size, sh_entsize):
                    st_name, _st_info, _st_other, st_shndx, _st_value, _st_size = struct.unpack_from("<IBBHQQ", data, pos)
                    if st_name != 0:
                        sym_name = read_cstr(str_blob, st_name)
                        if st_shndx != 0:
                            exported_symbols.add(sym_name)
                        else:
                            imported_symbols.add(sym_name)

    missing_exports = [sym for sym in REQUIRED_EXPORTS if sym not in exported_symbols]
    if static_tls_flagged:
        raise ValueError("DF_STATIC_TLS flag set in .dynamic — HarmonyOS musl dlopen will fail")
    if tprel64_count > 0:
        raise ValueError(f"Found {tprel64_count} R_AARCH64_TLS_TPREL64 (initial-exec TLS) relocations; must use TLSDESC")
    if missing_exports:
        raise ValueError(f"Missing required C-ABI symbols: {missing_exports}")

    imports_getifaddrs = "getifaddrs" in imported_symbols
    imports_freeifaddrs = "freeifaddrs" in imported_symbols
    if imports_getifaddrs and not imports_freeifaddrs:
        raise ValueError(
            "ELF imports getifaddrs without freeifaddrs: likely compiled with unpatched ohos-go 19667c7 (FD & native memory leak)"
        )
    if require_ifaddrs_fix and not imports_freeifaddrs:
        raise ValueError(
            "ELF is missing dynamic import freeifaddrs (--require-ifaddrs-fix): verify ohos-go overlay patch was applied"
        )

    return {
        "e_machine": "EM_AARCH64",
        "static_tls_flagged": static_tls_flagged,
        "tprel64_count": tprel64_count,
        "tlsdesc_count": tlsdesc_count,
        "exported_required_count": len(REQUIRED_EXPORTS),
        "imports_getifaddrs": imports_getifaddrs,
        "imports_freeifaddrs": imports_freeifaddrs,
    }


def build_synthetic_elf(
    symbols: tuple[str, ...] = REQUIRED_EXPORTS,
    imported_symbols: tuple[str, ...] = (),
    dynamic_flags: int = 0,
    rela_types: tuple[int, ...] = (R_AARCH64_TLSDESC,),
    include_nobits_bss: bool = True,
) -> bytes:
    """Build a minimal synthetic ELF64 AArch64 shared object for unit-testing ELF checks."""
    # Section 0: NULL
    # Section 1: .dynstr
    # Section 2: .dynsym (links to 1)
    # Section 3: .dynamic
    # Section 4: .rela.dyn
    # Section 5 (optional): .bss (SHT_NOBITS with virtual size > EOF)
    header_size = 64
    dynstr = bytearray(b"\x00")
    dynsym = bytearray(24)  # null symbol
    for sym in symbols:
        name_off = len(dynstr)
        dynstr.extend(sym.encode("utf-8") + b"\x00")
        dynsym.extend(struct.pack("<IBBHQQ", name_off, 0x12, 0, 1, 0x1000, 16))
    for sym in imported_symbols:
        name_off = len(dynstr)
        dynstr.extend(sym.encode("utf-8") + b"\x00")
        dynsym.extend(struct.pack("<IBBHQQ", name_off, 0x12, 0, 0, 0, 0))

    dynamic = bytearray()
    if dynamic_flags != 0:
        dynamic.extend(struct.pack("<qQ", DT_FLAGS, dynamic_flags))
    dynamic.extend(struct.pack("<qQ", 0, 0))

    rela = bytearray()
    for rtype in rela_types:
        rela.extend(struct.pack("<QQq", 0x2000, rtype, 0))

    off1 = header_size
    off2 = off1 + len(dynstr)
    off3 = off2 + len(dynsym)
    off4 = off3 + len(dynamic)
    shoff = off4 + len(rela)
    shnum = 6 if include_nobits_bss else 5

    ehdr = bytearray(64)
    ehdr[0:4] = ELF_MAGIC
    ehdr[4] = ELFCLASS64
    ehdr[5] = ELFDATA2LSB
    ehdr[6] = 1
    struct.pack_into("<HHIQQQIHHHHHH", ehdr, 16, ET_DYN, EM_AARCH64, 1, 0, 0, shoff, 0, 64, 0, 0, 64, shnum, 0)

    shdrs = bytearray()
    shdrs.extend(struct.pack("<IIQQQQIIQQ", 0, 0, 0, 0, 0, 0, 0, 0, 1, 0))
    shdrs.extend(struct.pack("<IIQQQQIIQQ", 0, 3, 2, off1, off1, len(dynstr), 0, 0, 1, 0))
    shdrs.extend(struct.pack("<IIQQQQIIQQ", 0, SHT_DYNSYM, 2, off2, off2, len(dynsym), 1, 1, 8, 24))
    shdrs.extend(struct.pack("<IIQQQQIIQQ", 0, SHT_DYNAMIC, 3, off3, off3, len(dynamic), 1, 0, 8, 16))
    shdrs.extend(struct.pack("<IIQQQQIIQQ", 0, SHT_RELA, 2, off4, off4, len(rela), 2, 0, 8, 24))
    if include_nobits_bss:
        # SHT_NOBITS .bss section has virtual size 64 KiB exceeding file length
        shdrs.extend(struct.pack("<IIQQQQIIQQ", 0, SHT_NOBITS, 3, 0x10000, shoff, 65536, 0, 0, 16, 0))

    return bytes(ehdr + dynstr + dynsym + dynamic + rela + shdrs)


def run_self_test() -> int:
    # 1. Valid TLSDESC AArch64 .so with SHT_NOBITS .bss + patched getifaddrs/freeifaddrs should pass
    ok_elf = build_synthetic_elf(imported_symbols=("getifaddrs", "freeifaddrs"), include_nobits_bss=True)
    res = verify_elf_bytes(ok_elf, require_ifaddrs_fix=True)
    assert res["tlsdesc_count"] == 1 and res["tprel64_count"] == 0
    assert res["imports_getifaddrs"] is True and res["imports_freeifaddrs"] is True

    # 2. Unpatched ohos-go binary (imports getifaddrs WITHOUT freeifaddrs) must be rejected!
    leaking_elf = build_synthetic_elf(imported_symbols=("getifaddrs",))
    try:
        verify_elf_bytes(leaking_elf)
        raise AssertionError("Expected unpatched getifaddrs-without-freeifaddrs ELF to fail")
    except ValueError as exc:
        assert "freeifaddrs" in str(exc)

    # 3. Missing freeifaddrs under --require-ifaddrs-fix must be rejected!
    no_ifaddrs_elf = build_synthetic_elf(imported_symbols=())
    try:
        verify_elf_bytes(no_ifaddrs_elf, require_ifaddrs_fix=True)
        raise AssertionError("Expected --require-ifaddrs-fix without freeifaddrs to fail")
    except ValueError as exc:
        assert "freeifaddrs" in str(exc)

    # 4. Static-TLS R_AARCH64_TLS_TPREL64 must be rejected
    bad_tprel = build_synthetic_elf(rela_types=(R_AARCH64_TLS_TPREL64,))
    try:
        verify_elf_bytes(bad_tprel)
        raise AssertionError("Expected R_AARCH64_TLS_TPREL64 ELF to fail")
    except ValueError as exc:
        assert "TPREL64" in str(exc)

    # 5. DF_STATIC_TLS in DT_FLAGS must be rejected
    bad_df = build_synthetic_elf(dynamic_flags=DF_STATIC_TLS)
    try:
        verify_elf_bytes(bad_df)
        raise AssertionError("Expected DF_STATIC_TLS ELF to fail")
    except ValueError as exc:
        assert "DF_STATIC_TLS" in str(exc)

    # 6. Missing LF_Version symbol must be rejected
    bad_sym = build_synthetic_elf(symbols=REQUIRED_EXPORTS[1:])
    try:
        verify_elf_bytes(bad_sym)
        raise AssertionError("Expected missing symbol ELF to fail")
    except ValueError as exc:
        assert "LF_Version" in str(exc)

    print("TLSDESC ELF VERIFIER SELF-TEST PASSED (TLSDESC + SHT_NOBITS .bss, getifaddrs/freeifaddrs check, TPREL64/DF_STATIC_TLS rejection, ABI check).")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("elf_path", nargs="?", help="Path to arm64-v8a libsingbox.so")
    parser.add_argument("--self-test", action="store_true", help="Run built-in ELF TLSDESC verifier self-tests")
    parser.add_argument(
        "--require-ifaddrs-fix",
        action="store_true",
        help="Require dynamic symbol import 'freeifaddrs' proving patched ohos-go 19667c7 was linked",
    )
    args = parser.parse_args()

    if args.self_test:
        return run_self_test()

    if not args.elf_path:
        parser.error("Provide elf_path or --self-test")

    path = pathlib.Path(args.elf_path)
    if not path.is_file():
        print(f"ELF verification failed: missing file {path}", file=sys.stderr)
        return 1

    try:
        summary = verify_elf_bytes(path.read_bytes(), require_ifaddrs_fix=args.require_ifaddrs_fix)
        print(f"ELF TLSDESC VERIFICATION PASSED ({path}): {summary}")
        return 0
    except Exception as exc:
        print(f"ELF TLSDESC VERIFICATION FAILED ({path}): {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
