"""apk_signer.py <apk>: prints the SHA-256 of the signer certificate listed in the APK's APK
Signature Scheme v3 block (v2 when it has no v3), with Python's standard library only. It reads the
certificate, it does not verify the signature: Android does that at install, and an update to a
preinstalled app must be signed by the same key as the installed one. Exits 1 when the APK has
no v2 or v3 signature (a v1-only APK), more than one signer, or a v3.1 block: Android 13 and later
use that block's signer instead of v3's, and this script does not read it.
  --self-test   checks the choice of block and the refusals on synthetic APKs"""
import hashlib
import os
import struct
import sys
import tempfile

V31, V3, V2 = 0x1B93AD61, 0xF05368C0, 0x7109871A


def blocks(b, count=None):
    """The first count (default: all) length-prefixed (uint32) items of b."""
    pos, out = 0, []
    while pos < len(b) and (count is None or len(out) < count):
        (n,) = struct.unpack_from("<I", b, pos)
        out.append(b[pos + 4:pos + 4 + n])
        pos += 4 + n
    return out


def signer_cert(path):
    with open(path, "rb") as f:
        f.seek(0, 2)
        end = f.tell()
        f.seek(max(0, end - 65557))  # the End of Central Directory: 22 bytes plus a comment of up to 64 KiB
        tail = f.read()
        eocd = tail.rfind(b"PK\x05\x06")
        if eocd < 0:
            sys.exit("not a zip file")
        (cd_offset,) = struct.unpack_from("<I", tail, eocd + 16)
        # The APK Signing Block sits right before the central directory and ends with its own size
        # (uint64) and the magic "APK Sig Block 42".
        f.seek(cd_offset - 24)
        size, magic = struct.unpack("<Q16s", f.read(24))
        if magic != b"APK Sig Block 42":
            sys.exit("no APK Signing Block (v1-only signature?)")
        f.seek(cd_offset - size - 8)
        block = f.read(size - 16)  # after the leading size field: the id-value pairs

    pairs, pos = {}, 8
    while pos < len(block):
        n, pid = struct.unpack_from("<QI", block, pos)
        pairs[pid] = block[pos + 12:pos + 8 + n]
        pos += 8 + n
    if V31 in pairs:
        sys.exit("a v3.1 signature block: not read here; check the APK with apksigner")
    scheme = V3 if V3 in pairs else V2 if V2 in pairs else None
    if scheme is None:
        sys.exit("no v2 or v3 signature in the APK Signing Block")
    signers = blocks(blocks(pairs[scheme], 1)[0])
    if len(signers) != 1:
        sys.exit(f"{len(signers)} signers; expected one")
    # signer: signed data, then (v3) SDK range, signatures, public key; signed data: digests,
    # certificates (X.509 DER, the signer's first), then other fields
    signed_data = blocks(signers[0], 1)[0]
    certs = blocks(blocks(signed_data, 2)[1])
    return hashlib.sha256(certs[0]).hexdigest()


def self_test():
    def lp(b):
        return struct.pack("<I", len(b)) + b

    def scheme_block(*certs):  # one signer per certificate; its signed data: no digests, the certificate
        return lp(b"".join(lp(lp(lp(b"") + lp(lp(c)))) for c in certs))

    def apk(pairs):  # a signing block, an empty central directory, the End of Central Directory
        body = b"".join(struct.pack("<QI", len(v) + 4, pid) + v for pid, v in pairs)
        size = struct.pack("<Q", len(body) + 24)
        sig = size + body + size + b"APK Sig Block 42"
        return sig + b"PK\x05\x06" + bytes(12) + struct.pack("<IH", len(sig), 0)

    a, b = b"certificate a", b"certificate b"
    cases = [
        ("v3 before v2", [(V2, scheme_block(b)), (V3, scheme_block(a))], a),
        ("v2 alone", [(V2, scheme_block(a))], a),
        ("v3.1 refused", [(V31, scheme_block(b)), (V3, scheme_block(a)), (V2, scheme_block(a))], None),
        ("two signers refused", [(V3, scheme_block(a, b))], None),
        ("no v2 or v3 refused", [(0x42726577, bytes(4))], None),
    ]
    with tempfile.TemporaryDirectory() as d:
        path = os.path.join(d, "t.apk")
        for name, pairs, want in cases:
            with open(path, "wb") as f:
                f.write(apk(pairs))
            try:
                got = signer_cert(path)
            except SystemExit:
                got = None
            if got != (want and hashlib.sha256(want).hexdigest()):
                sys.exit(f"self-test failed: {name}")
    print("self-test ok:", len(cases), "cases")


if __name__ == "__main__":
    if sys.argv[1:] == ["--self-test"]:
        self_test()
    else:
        print(signer_cert(sys.argv[1]))
