"""Check the upstream archive without installing it. Python 3 on build host."""
import hashlib
import struct
import sys
import tarfile
from pathlib import Path

digest = "e394e1f447102935a286ab8616970f762a9cd53ee816033e0e151cb7788aca55"
archive = Path(sys.argv[1])
if hashlib.sha256(archive.read_bytes()).hexdigest() != digest:
    sys.exit("Unexpected archive SHA256")
with tarfile.open(archive) as tar:
    for name in ("LICENSE", "THIRD_PARTY_NOTICES.md", "licenses/dependencies.txt"):
        if not tar.getmember(name).size:
            sys.exit("Empty notice " + name)
    elf = tar.extractfile("shoes").read()
if elf[:6] != b"\x7fELF\x02\x01" or struct.unpack_from("<H", elf, 18)[0] != 183:
    sys.exit("Expected ELF64 LE AArch64")
offset, = struct.unpack_from("<Q", elf, 32)
size, count = struct.unpack_from("<HH", elf, 54)
for i in range(count):
    kind, = struct.unpack_from("<I", elf, offset + i * size)
    if kind == 3:
        sys.exit("Requires dynamic interpreter")
print("ELF64 LE AArch64, no PT_INTERP,", len(elf), "bytes")
print(hashlib.sha256(elf).hexdigest(), " shoes")
