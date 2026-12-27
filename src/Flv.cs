namespace CameraRecorder {
    using System;
    using System.IO;
    using System.Collections.Generic;

    // Thin FLV muxer. Both tracks use the same device clock.
    internal sealed class Flv {
        byte[] sps, pps;
        public byte[] AudioConfig;
        public bool Ready { get { return sps != null && pps != null && AudioConfig != null; } }

        static void Number(Stream s, long value, int bytes) {
            while (bytes > 0) s.WriteByte((byte)(value >> (8 * --bytes)));
        }

        static void Write(Stream s, byte[] data) {
            s.Write(data, 0, data.Length);
        }

        static IEnumerable<ArraySegment<byte>> Units(byte[] b) {
            int start = -1, zeros = 0;
            for (int i = 0; i < b.Length; i++) {
                if (b[i] == 0) { zeros++; continue; }
                if (b[i] == 1 && zeros >= 2) {
                    if (start >= 0 && i - zeros > start)
                        yield return new ArraySegment<byte>(b, start, i - zeros - start);
                    start = i + 1;
                }
                zeros = 0;
            }
            if (start < 0) throw new InvalidDataException("Expected Annex-B H.264");
            if (start < b.Length)
                yield return new ArraySegment<byte>(b, start, b.Length - start);
        }

        public void Configure(byte[] b) {
            foreach (var u in Units(b)) {
                int type = b[u.Offset] & 31;
                if (type != 7 && type != 8) continue;
                if (u.Count > 65535 || (type == 7 && u.Count < 4))
                    throw new InvalidDataException("Invalid parameter set");
                byte[] copy = new byte[u.Count];
                Buffer.BlockCopy(b, u.Offset, copy, 0, u.Count);
                if (type == 7) sps = copy;
                else pps = copy;
            }
        }

        static byte[] Tag(byte type, long ms, MemoryStream data) {
            if (data.Length > 0xffffff) throw new InvalidDataException("FLV packet too large");
            using (var s = new MemoryStream()) {
                s.WriteByte(type);
                Number(s, data.Length, 3);
                Number(s, ms, 3);
                Number(s, ms >> 24, 1);
                Number(s, 0, 3);
                data.WriteTo(s);
                Number(s, data.Length + 11, 4);
                return s.ToArray();
            }
        }

        public byte[] Header() {
            using (var s = new MemoryStream())
            using (var config = new MemoryStream()) {
                Write(s, new byte[] {70,76,86,1,5,0,0,0,9,0,0,0,0});
                Write(config, new byte[] {0x17,0,0,0,0,1,sps[1],sps[2],sps[3],255,225});
                Number(config, sps.Length, 2);
                Write(config, sps);
                config.WriteByte(1);
                Number(config, pps.Length, 2);
                Write(config, pps);
                Write(s, Tag(9, 0, config));
                Write(s, Audio(AudioConfig, 0, true));
                return s.ToArray();
            }
        }

        public static byte[] Audio(byte[] b, long ms, bool config) {
            using (var s = new MemoryStream()) {
                s.WriteByte(0xaf);
                s.WriteByte((byte)(config ? 0 : 1));
                Write(s, b);
                return Tag(8, ms, s);
            }
        }

        public static byte[] Video(byte[] b, long ms, bool key) {
            using (var s = new MemoryStream()) {
                // Zero composition offset requires an encoder without B-frames.
                s.WriteByte((byte)(key ? 0x17 : 0x27));
                Write(s, new byte[] {1,0,0,0});
                foreach (var u in Units(b)) {
                    int type = b[u.Offset] & 31;
                    if (type == 7 || type == 8 || type == 9) continue;
                    Number(s, u.Count, 4);
                    s.Write(b, u.Offset, u.Count);
                }
                return Tag(9, ms, s);
            }
        }
    }
}
