#!/usr/bin/env python3
"""Check the arm64 and versioned arm64e slices of staged Mach-O binaries."""

import struct
import sys
from pathlib import Path


# mach/machine.h & mach-o/loader.h: CPU_SUBTYPE_ARM64E (2) alone denotes the pre-iOS 14 ABI.
CPU_TYPE_ARM64 = 0x0100000C
ARM64E = 2
PTRAUTH_ABI = 0x80000000
MH_DYLIB = 6
MH_BUNDLE = 8
VALID_FILETYPES = {MH_DYLIB, MH_BUNDLE}


def check_abi(path: Path) -> None:
    data = path.read_bytes()
    magic, count = struct.unpack_from(">II", data)
    if magic != 0xCAFEBABE or count != 2:
        raise ValueError(f"{path.name}: expected a universal arm64 + arm64e binary")

    subtypes = set()
    for i in range(count):
        cpu, subtype, offset, size, _ = struct.unpack_from(">5I", data, 8 + i * 20)
        if size < 32 or offset + size > len(data):
            raise ValueError(f"{path.name}: invalid Mach-O slice bounds")
        mh_magic, mh_cpu, mh_subtype, mh_filetype = struct.unpack_from("<4I", data, offset)
        if (
            cpu != CPU_TYPE_ARM64
            or mh_magic != 0xFEEDFACF
            or mh_cpu != cpu
            or mh_subtype != subtype
            or mh_filetype not in VALID_FILETYPES
        ):
            raise ValueError(f"{path.name}: invalid or mismatched ARM64 Mach-O header")
        if subtype == ARM64E:
            raise ValueError(
                f"{path.name}: arm64e.old detected; clean and rebuild with a modern iOS "
                "toolchain (https://theos.dev/docs/arm64e-deployment)"
            )
        subtypes.add(subtype)

    if subtypes != {0, PTRAUTH_ABI | ARM64E}:
        raise ValueError(f"{path.name}: expected arm64 and arm64e userspace ABI v0")


if __name__ == "__main__":
    if len(sys.argv) < 2:
        sys.exit("YarimasuneSugi: usage: check_abi.py <binary> [<binary> ...]")
    try:
        for arg in sys.argv[1:]:
            check_abi(Path(arg))
    except (OSError, ValueError, struct.error) as error:
        sys.exit(f"YarimasuneSugi: {error}")
    names = ", ".join(Path(arg).name for arg in sys.argv[1:])
    print(f"YarimasuneSugi: {names} arm64 + arm64e userspace ABI v0 OK")
