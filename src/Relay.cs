namespace CameraRecorder {
    using System;
    using System.IO;
    using System.Diagnostics;
    using System.Net;
    using System.Net.Sockets;
    using System.Threading;

    public sealed class Relay : IDisposable {
        readonly object gate = new object();
        readonly Flv mux = new Flv();
        readonly Stopwatch elapsed = new Stopwatch();
        readonly Stopwatch[] idle = {new Stopwatch(), new Stopwatch()};
        readonly TcpClient[] clients = new TcpClient[2];
        readonly Thread[] readers = new Thread[2];
        readonly long[] last = new long[2];
        Pipe preview, output;
        long origin;
        volatile bool closing;
        string failure;
        public int Width { get; private set; }
        public int Height { get; private set; }

        public string Failure {
            get { lock (gate) {
                if (failure != null) return failure;
                if (preview != null && preview.Error != null) return preview.Error;
                if (idle[0].ElapsedMilliseconds > 10000) return "Video timeout";
                if (idle[1].ElapsedMilliseconds > 10000) return "Audio timeout";
                return null;
            }}
        }
        public bool Ready {
            get { lock (gate) {
                return mux.Ready && idle[0].IsRunning && idle[1].IsRunning;
            }}
        }
        public string RecordingError {
            get { lock (gate) { return output == null ? null : output.Error; } }
        }
        public double Seconds {
            get { lock (gate) { return elapsed.IsRunning ? elapsed.Elapsed.TotalSeconds : -1; } }
        }

        public void Connect(int port) {
            var deadline = Stopwatch.StartNew();
            while (true) {
                var c = new TcpClient();
                try {
                    c.Connect(IPAddress.Loopback, port);
                    c.ReceiveTimeout = 1500;
                    if (c.GetStream().ReadByte() != 0) throw new IOException("No handshake");
                    c.ReceiveTimeout = 0;
                    clients[0] = c;
                    break;
                } catch (Exception) {
                    c.Close();
                    if (deadline.ElapsedMilliseconds > 12000) throw;
                    Thread.Sleep(120);
                }
            }
            clients[1] = new TcpClient();
            clients[1].Connect(IPAddress.Loopback, port);
        }

        public void Start(Stream target) {
            preview = new Pipe(target);
            for (int i = 0; i < 2; i++) {
                int track = i;
                readers[i] = new Thread(new ThreadStart(delegate { Read(track); }));
                readers[i].IsBackground = true;
                readers[i].Start();
            }
        }

        static byte[] Exact(Stream s, int size) {
            byte[] bytes = new byte[size];
            int pos = 0;
            while (pos < size) {
                int n = s.Read(bytes, pos, size - pos);
                if (n <= 0) throw new EndOfStreamException("Device disconnected");
                pos += n;
            }
            return bytes;
        }

        static uint U32(byte[] b, int i) {
            return ((uint)b[i] << 24) | ((uint)b[i+1] << 16) |
                   ((uint)b[i+2] << 8) | b[i+3];
        }

        void Read(int track) {
            bool video = track == 0;
            try {
                var s = clients[track].GetStream();
                uint codec = U32(Exact(s, 4), 0);
                if (codec != (video ? 0x68323634u : 0x00616163u))
                    throw new InvalidDataException("Capture disabled or unexpected codec " + codec);
                while (!closing) {
                    var h = Exact(s, 12);
                    uint flags = U32(h, 0);
                    int size = (int)U32(h, 8);
                    if ((flags & 0x80000000u) != 0) {
                        if (!video) throw new InvalidDataException("Unexpected audio session");
                        lock (gate) {
                            if (output != null && elapsed.IsRunning) output.Error = "Video session changed";
                            Width = (int)U32(h, 4);
                            Height = size;
                        }
                        continue;
                    }
                    if (size < 0 || size > 16777216) throw new InvalidDataException("Invalid packet length");
                    if (size == 0) continue;
                    var bytes = Exact(s, size);
                    long pts = ((long)(flags & 0x1fffffff) << 32) | U32(h, 4);
                    lock (gate) {
                        if (closing) return;
                        if (video) preview.Send(bytes);
                        if ((flags & 0x40000000) != 0) {
                            if (video) mux.Configure(bytes);
                            else mux.AudioConfig = bytes;
                            continue;
                        }
                        idle[track].Restart();
                        if (output != null && output.Error == null)
                            Record(track, bytes, pts, (flags & 0x20000000) != 0);
                    }
                }
            } catch (Exception e) {
                lock (gate) {
                    if (!closing && failure == null)
                        failure = (video ? "Video: " : "Audio: ") + e.Message;
                }
            }
        }

        int videoPackets, audioPackets, earlyAudio;
        long? firstAudioDelta;
        long audioShiftUs;
        public string ClipStats {
            get { lock (gate) {
                return String.Format("[Relay] video={0} audio={1} earlyAudio={2} firstAudioMinusVideoUs={3} audioShiftUs={4}",
                    videoPackets, audioPackets, earlyAudio, firstAudioDelta.HasValue ? firstAudioDelta.Value.ToString() : "n/a", audioShiftUs);
            }}
        }

        void Record(int track, byte[] bytes, long pts, bool key) {
            try {
                if (!elapsed.IsRunning) {
                    if (track != 0 || !key) return;
                    mux.Configure(bytes);
                    output.Send(mux.Header());
                    origin = pts;
                    last[0] = last[1] = -1;
                    elapsed.Restart();
                }
                if (track == 1) {
                    if (!firstAudioDelta.HasValue) {
                        firstAudioDelta = pts - origin;
                        // Different Android clock epochs can put every AAC packet
                        // before the keyframe. Estimate a constant offset once;
                        // keep device intervals and ordinary A/V skew unchanged.
                        long arrivalUs = elapsed.Elapsed.Ticks / 10;
                        long skewUs = arrivalUs - firstAudioDelta.Value;
                        if (Math.Abs(skewUs) > 1000000L) audioShiftUs = skewUs;
                    }
                    pts += audioShiftUs;
                    if (pts < origin) earlyAudio++;
                }
                if (pts < last[track]) throw new InvalidDataException("PTS went backwards");
                if (pts < origin || pts == last[track]) return;
                long ms = (pts - origin) / 1000;
                output.Send(track == 0 ? Flv.Video(bytes, ms, key) : Flv.Audio(bytes, ms, false));
                if (track == 0) videoPackets++; else audioPackets++;
                last[track] = pts;
            } catch (Exception e) { output.Error = e.Message; }
        }

        public void Begin(Stream target) {
            lock (gate) {
                if (output != null || !Ready) throw new InvalidOperationException("Relay not ready");
                videoPackets = audioPackets = earlyAudio = 0;
                firstAudioDelta = null;
                audioShiftUs = 0;
                elapsed.Reset();
                output = new Pipe(target);
            }
        }

        public string End() {
            Pipe pending;
            lock (gate) {
                pending = output;
                output = null;
                elapsed.Stop();
            }
            return pending == null ? null : pending.Finish();
        }

        public void Dispose() {
            closing = true;
            foreach (var c in clients) if (c != null) c.Close();
            foreach (var t in readers) if (t != null) t.Join(1000);
            End();
            if (preview != null) preview.Finish();
        }
    }
}
