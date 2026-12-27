namespace CameraRecorder {
    using System;
    using System.IO;
    using System.Threading;
    using System.Collections.Concurrent;

    // One bounded writer per consumer. Never block a TCP reader on FFmpeg.
    internal sealed class Pipe {
        readonly BlockingCollection<byte[]> queue = new BlockingCollection<byte[]>(180);
        readonly Thread worker;
        readonly Stream stream;
        public volatile string Error;

        public Pipe(Stream target) {
            stream = target;
            worker = new Thread(Drain) { IsBackground = true };
            worker.Start();
        }

        public void Send(byte[] bytes) {
            if (Error == null && !queue.TryAdd(bytes))
                Error = "Output queue full";
        }

        void Drain() {
            try {
                foreach (var bytes in queue.GetConsumingEnumerable())
                    stream.Write(bytes, 0, bytes.Length);
            } catch (Exception e) { Error = e.Message; }
            finally {
                try { stream.Dispose(); } catch (Exception e) { Error = e.Message; }
            }
        }

        public string Finish() {
            try { queue.CompleteAdding(); } catch (ObjectDisposedException) {}
            if (!worker.Join(5000)) return "Output drain timeout";
            queue.Dispose();
            return Error;
        }
    }
}
