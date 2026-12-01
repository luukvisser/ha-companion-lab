"""apk_package.py <apk>: prints the package name from the APK's AndroidManifest.xml (Android's binary XML),
with Python's standard library only."""
import struct
import sys
import zipfile

d = zipfile.ZipFile(sys.argv[1]).read("AndroidManifest.xml")
strings, pos = [], 8  # chunks follow the file's own 8-byte header
while pos < len(d):
    typ, hsz, size = struct.unpack_from("<HHI", d, pos)
    if typ == 0x0001:  # string pool
        n, _, flags, start = struct.unpack_from("<IIII", d, pos + 8)
        for off in struct.unpack_from(f"<{n}I", d, pos + hsz):
            p = pos + start + off
            if flags & 0x100:  # UTF-8: length in characters, then in bytes (1 or 2 bytes each)
                p += 2 if d[p] & 0x80 else 1
                n8 = d[p]
                if n8 & 0x80:
                    n8 = (n8 & 0x7F) << 8 | d[p + 1]
                    p += 1
                strings.append(d[p + 1:p + 1 + n8].decode("utf-8"))
            else:  # UTF-16
                n16 = struct.unpack_from("<H", d, p)[0]
                if n16 & 0x8000:
                    n16 = (n16 & 0x7FFF) << 16 | struct.unpack_from("<H", d, p + 2)[0]
                    p += 2
                strings.append(d[p + 2:p + 2 + 2 * n16].decode("utf-16-le"))
    elif typ == 0x0102:  # the first start tag is <manifest>
        a_start, a_size, a_count = struct.unpack_from("<HHH", d, pos + hsz + 8)
        for i in range(a_count):
            a = pos + hsz + a_start + i * a_size
            name, raw = struct.unpack_from("<4xII", d, a)
            if strings[name] == "package" and raw != 0xFFFFFFFF:
                print(strings[raw])
                sys.exit(0)
        break
    pos += size
sys.exit("no package in the APK's manifest")
