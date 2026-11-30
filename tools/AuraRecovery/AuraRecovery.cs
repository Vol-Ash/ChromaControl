using System;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;
using System.Threading;
using System.Collections.Generic;
using Microsoft.Win32;

class AuraRecovery {
    static readonly string home = AppDomain.CurrentDomain.BaseDirectory;
    static readonly string scanner = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
        @"ASUS\ARMOURY CRATE Diagnosis\UnifyScanner");
    static readonly string log = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"AuraRecovery\recovery.log");
    static readonly AutoResetEvent changed = new AutoResetEvent(false);
    static readonly Regex frames = new Regex(@"\[(?<stamp>[\d-]+ [\d:.]+)\]\[\d+\] <\?xml(?:(?!<\?xml).)*?</root>", RegexOptions.Singleline);
    static readonly Regex devices = new Regex(@"<unify_dongle_id key=""0b051ad0"">(?<body>.*?)</unify_dongle_id>", RegexOptions.Singleline);
    static readonly Regex keys = new Regex(@"<device_id key=""0b051c12"">(?:(?!</device_id>).)*?<status>(?<status>\d+)</status>", RegexOptions.Singleline);
    static readonly EventWaitHandle stop = new EventWaitHandle(false, EventResetMode.ManualReset, @"Local\ChromaAuraRecoveryStop014");
    static int resume;
    static string cursor, status, lastError;
    static bool initialized;
    static string lastFile;
    static long lastLength = -1;
    static DateTime lastWrite;
    static DateTime due = DateTime.MaxValue;
    static int expected;
    static string mode;
    static bool triedInPlace;
    static readonly Queue<DateTime> attempts = new Queue<DateTime>();
    static void Log(string message) {
        Directory.CreateDirectory(Path.GetDirectoryName(log));
        if (File.Exists(log) && new FileInfo(log).Length > 262144) {
            if (File.Exists(log + ".1")) File.Delete(log + ".1");
            File.Move(log, log + ".1");
        }
        File.AppendAllText(log, DateTimeOffset.Now.ToString("o") + " " + message.Trim() + Environment.NewLine);
    }
    static int ModuleId() {
        int session = Process.GetCurrentProcess().SessionId;
        var ids = new List<int>();
        foreach (var p in Process.GetProcessesByName("ChromaControl.Asus")) using (p) {
            try { if (p.SessionId == session) ids.Add(p.Id); } catch (InvalidOperationException) {}
        }
        return ids.Count == 1 ? ids[0] : 0;
    }
    static void Schedule(string reason) {
        triedInPlace = false;
        mode = reason == "keyboard online" ? "Wireless" : reason == "system resume" ? "Resume" : "Cold";
        expected = ModuleId();
        if (expected == 0) { due = DateTime.MaxValue; return; }
        due = DateTime.UtcNow;
        Log("scheduled " + reason + " for PID " + expected);
    }
    static void Scan() {
        string file = Directory.EnumerateFiles(scanner, "*.log").OrderByDescending(Path.GetFileName).FirstOrDefault();
        if (file == null) return;
        var info = new FileInfo(file);
        if (file == lastFile && info.Length == lastLength && info.LastWriteTimeUtc == lastWrite) return;
        string data;
        using (var f = new FileStream(file, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete)) {
            f.Position = Math.Max(0, f.Length - 131072) & ~1L;
            using (var reader = new StreamReader(f, Encoding.Unicode)) data = reader.ReadToEnd();
        }
        var records = new List<KeyValuePair<string,string>>();
        foreach (Match frame in frames.Matches(data)) {
            var dongle = devices.Match(frame.Value);
            var key = keys.Match(dongle.Groups["body"].Value);
            if (key.Success) records.Add(new KeyValuePair<string,string>(file + frame.Groups["stamp"].Value, key.Groups["status"].Value));
        }
        int index = records.FindLastIndex(r => r.Key == cursor);
        for (int i = index + 1; i < records.Count; ++i) {
            var record = records[i];
            if (initialized && record.Value != status) {
                Log("keyboard " + status + " -> " + record.Value);
                if (record.Value == "1") Schedule("keyboard online");
                else due = DateTime.MaxValue;
            }
            status = record.Value;
            cursor = record.Key;
        }
        initialized = true;
        lastFile = file;
        lastLength = info.Length;
        lastWrite = info.LastWriteTimeUtc;
    }
    static bool TryInPlace(int pid) {
        string path = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
            @"ASUS\ARMOURY CRATE Diagnosis\LightingService\AuraSDK.log");
        try {
            using (var request = EventWaitHandle.OpenExisting(@"Local\ChromaAuraReclaim014-" + pid))
            using (var file = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete))
            using (var reader = new StreamReader(file)) {
                file.Seek(0, SeekOrigin.End);
                var window = new StringBuilder();
                var timer = Stopwatch.StartNew();
                request.Set();
                try {
                    do {
                        window.Append(reader.ReadToEnd());
                        if (Regex.IsMatch(window.ToString(), "-" + pid + @"_\d+ - \[AuraToken::switchToken\] setGUID - done\.")) {
                            Log("in-place token confirmed PID " + pid + " after " + timer.ElapsedMilliseconds + " ms");
                            return true;
                        }
                        if (window.Length > 32768) window.Remove(0, window.Length - 1024);
                        if (stop.WaitOne(100)) return true;
                    } while (timer.ElapsedMilliseconds < 3500);
                } finally { request.Reset(); }
            }
        } catch (WaitHandleCannotBeOpenedException) {
            Log("module has no in-place control endpoint");
        } catch (IOException e) {
            Log("SDK confirmation unavailable: " + e.Message);
        } catch (UnauthorizedAccessException e) {
            Log("in-place request unavailable: " + e.Message);
        }
        return false;
    }
    static void Recover() {
        due = DateTime.MaxValue;
        if (mode != "Login" && (expected == 0 || ModuleId() != expected)) return;
        if (mode == "Wireless" && !triedInPlace) {
            triedInPlace = true;
            if (TryInPlace(expected)) return;
            Log("in-place control unconfirmed; checking full restart fallback");
            Scan();
            if (status != "1" || due != DateTime.MaxValue || ModuleId() != expected) return;
        }
        while (attempts.Count > 0 && DateTime.UtcNow - attempts.Peek() >= TimeSpan.FromMinutes(10)) attempts.Dequeue();
        if (attempts.Count >= 2) { due = attempts.Peek().AddMinutes(10); Log("rate limit: pending"); return; }
        if (mode != "Login") attempts.Enqueue(DateTime.UtcNow);
        string ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
        var start = new ProcessStartInfo(ps, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" +
            Path.Combine(home, "Recover.ps1") + "\" -ExpectedId " + expected + " -Mode " + mode);
        start.CreateNoWindow = true; start.UseShellExecute = false; start.RedirectStandardOutput = true;
        using (var child = Process.Start(start)) {
            if (!child.WaitForExit(190000)) {
                child.Kill();
                Log("worker timeout; check module and SDK log");
                return;
            }
            Log(child.StandardOutput.ReadToEnd() + " exit=" + child.ExitCode);
        }
    }
    static void Main(string[] args) {
        using (var mutex = new Mutex(false, @"Local\ChromaAuraRecovery014")) {
            try { if (!mutex.WaitOne(0)) return; } catch (AbandonedMutexException) {}
            Log("monitor started");
            if (args.Length == 1 && args[0] == "--login") {
                mode = "Login";
                expected = ModuleId();
                Recover();
            }
            FileSystemWatcher watcher = null;
            SystemEvents.PowerModeChanged += delegate(object s, PowerModeChangedEventArgs e) {
                if (e.Mode == PowerModes.Resume) { Interlocked.Exchange(ref resume, 1); changed.Set(); }
            };
            for (;;) {
                try {
                    if (watcher == null && Directory.Exists(scanner)) {
                        watcher = new FileSystemWatcher(scanner, "*.log");
                        watcher.Changed += delegate { changed.Set(); };
                        watcher.Created += delegate { changed.Set(); };
                        watcher.Renamed += delegate { changed.Set(); };
                        watcher.Error += delegate { changed.Set(); };
                        watcher.EnableRaisingEvents = true;
                    }
                    if (Directory.Exists(scanner)) Scan();
                    else if (lastError != "scanner directory missing") {
                        Log("scanner directory missing"); lastError = "scanner directory missing";
                    }
                    if (Interlocked.Exchange(ref resume, 0) != 0 && status != "255") Schedule("system resume");
                    if (args.Length == 1 && args[0] == "--recover") { Schedule("manual verification"); args = new string[0]; }
                    if (stop.WaitOne(0)) return;
                    if (DateTime.UtcNow >= due) Recover();
                    if (Directory.Exists(scanner)) lastError = null;
                } catch (Exception e) {
                    if (lastError != e.Message) { Log(e.Message); lastError = e.Message; }
                }
                int delay = (int)Math.Max(100, Math.Min(60000, Math.Ceiling((due - DateTime.UtcNow).TotalMilliseconds)));
                if (WaitHandle.WaitAny(new WaitHandle[] { stop, changed }, delay) == 0) return;
            }
        }
    }
}
