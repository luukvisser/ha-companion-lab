"""wssniff.py <ha address> <port>: a passive logger of Home Assistant's websocket connections, for
tools/ha-restart.sh. It runs in lab-proxy's network namespace (AF_PACKET, needs NET_RAW only) and
sees the traffic between the proxy and Home Assistant.

Per TCP connection it logs the upgrade request's path and User-Agent, the 101 answer, every
websocket frame of opcode close, ping or pong with its direction (C->S client to server, S->C
server to client) and close code, and TCP FIN and RST. Data frames are counted, never printed: no
message content, no tokens. One line per event, the host's time first:

    1764590000.123 conn=41234 UPGRADE /api/websocket UA='...'
    1764590010.456 conn=41234 S->C CLOSE code=1000 (data frames so far 12)
"""
import socket
import struct
import sys
import time

HA = socket.inet_aton(sys.argv[1] if len(sys.argv) > 1 else "172.31.240.3")
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8123
OPS = {0x8: "CLOSE", 0x9: "PING", 0xA: "PONG"}


def log(*a):
    print(f"{time.time():.3f}", *a, flush=True)


class Dir:
    def __init__(self):
        self.next_seq = None
        self.buf = b""
        self.ws = False  # False: HTTP head not seen yet; True: websocket frames; None: ignored
        self.data_frames = 0


class Conn:
    def __init__(self, cport):
        self.cport = cport
        self.c2s = Dir()
        self.s2c = Dir()
        self.ua = None
        self.path = None


conns = {}


def parse_frames(conn, d, name):
    while True:
        b = d.buf
        if len(b) < 2:
            return
        op = b[0] & 0x0F
        masked = b[1] & 0x80
        ln = b[1] & 0x7F
        off = 2
        if ln == 126:
            if len(b) < 4:
                return
            ln = struct.unpack("!H", b[2:4])[0]
            off = 4
        elif ln == 127:
            if len(b) < 10:
                return
            ln = struct.unpack("!Q", b[2:10])[0]
            off = 10
        key = b""
        if masked:
            if len(b) < off + 4:
                return
            key = b[off:off + 4]
            off += 4
        if len(b) < off + ln:
            return
        d.buf = b[off + ln:]
        if op in OPS:
            extra = ""
            # Only a close frame's first two bytes (its code) are unmasked and read.
            if op == 0x8 and ln >= 2:
                code = bytes(x ^ key[i % 4] for i, x in enumerate(b[off:off + 2])) if masked else b[off:off + 2]
                extra = f"code={struct.unpack('!H', code)[0]}"
            log(f"conn={conn.cport}", name, OPS[op], extra, f"(data frames so far {d.data_frames})")
        else:
            d.data_frames += 1


def handle_http(conn, d, name):
    if b"\r\n\r\n" not in d.buf:
        return
    head, _, rest = d.buf.partition(b"\r\n\r\n")
    if name == "C->S":
        lines = head.split(b"\r\n")
        parts = lines[0].split(b" ")
        conn.path = parts[1].decode(errors="replace").split("?")[0] if len(parts) > 1 else "?"
        for line in lines[1:]:
            if line.lower().startswith(b"user-agent:"):
                conn.ua = line.split(b":", 1)[1].strip().decode(errors="replace")
        if conn.path.startswith("/api/websocket"):
            log(f"conn={conn.cport}", "UPGRADE", conn.path, f"UA={conn.ua!r}")
            d.ws, d.buf = True, rest
        else:
            d.ws, d.buf = None, b""  # plain HTTP: ignored from here on
    elif head.startswith(b"HTTP/1.1 101"):
        log(f"conn={conn.cport}", "101 Switching Protocols")
        d.ws, d.buf = True, rest
    else:
        d.ws, d.buf = None, b""


def main():
    s = socket.socket(socket.AF_PACKET, socket.SOCK_RAW, socket.ntohs(0x0003))
    log("sniffer up")
    while True:
        pkt, addr = s.recvfrom(262144)
        if addr[2] == socket.PACKET_OUTGOING and addr[0] == "lo":
            continue
        if len(pkt) < 14 + 20 or pkt[12:14] != b"\x08\x00":
            continue
        ip = pkt[14:]
        ihl = (ip[0] & 0x0F) * 4
        if ip[9] != 6:
            continue
        src, dst = ip[12:16], ip[16:20]
        tcp = ip[ihl:]
        sport, dport, seq = struct.unpack("!HHI", tcp[:8])
        flags = tcp[13]
        thl = (tcp[12] >> 4) * 4
        tot = struct.unpack("!H", ip[2:4])[0]
        payload = ip[ihl + thl:tot]
        if dst == HA and dport == PORT:
            cport, name = sport, "C->S"
        elif src == HA and sport == PORT:
            cport, name = dport, "S->C"
        else:
            continue
        if flags & 0x02 and name == "C->S" and not flags & 0x10:  # SYN: a new connection
            conns[cport] = Conn(cport)
            conns[cport].c2s.next_seq = (seq + 1) & 0xFFFFFFFF
            continue
        conn = conns.get(cport)
        if conn is None:
            continue
        d = conn.c2s if name == "C->S" else conn.s2c
        if flags & 0x02:  # SYN-ACK
            d.next_seq = (seq + 1) & 0xFFFFFFFF
            continue
        if payload and d.next_seq is not None and seq == d.next_seq:
            d.next_seq = (seq + len(payload)) & 0xFFFFFFFF
            if d.ws is not None:
                d.buf += payload
                if d.ws:
                    parse_frames(conn, d, name)
                else:
                    handle_http(conn, d, name)
                    if d.ws:
                        parse_frames(conn, d, name)
        if (flags & 0x01 or flags & 0x04) and (conn.c2s.ws or conn.s2c.ws):
            log(f"conn={conn.cport}", name, "FIN" if flags & 0x01 else "RST")


if __name__ == "__main__":
    main()
