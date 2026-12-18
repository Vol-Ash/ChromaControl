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
    static readonly string trialExe = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
        @"AuraRecovery\ModuleTest014\ChromaControl.Asus.exe");
    static readonly string scanner = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.CommonApplicationData),
        @"ASUS\ARMOURY CRATE Diagnosis\UnifyScanner");
    static readonly string profile = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
        @"LightingService\LastProfile.xml");
    static readonly string log = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"AuraRecovery\recovery.log");
    static readonly AutoResetEvent changed = new AutoResetEvent(false);
    static readonly Regex frames = new Regex(@"\[(?<stamp>[\d-]+ [\d:.]+)\]\[(?<pid>\d+)\] <\?xml(?:(?!<\?xml).)*?</root>", RegexOptions.Singleline);
    static readonly Regex devices = new Regex(@"<unify_dongle_id key=""0b051ad0"">(?<body>.*?)</unify_dongle_id>", RegexOptions.Singleline);
    static readonly Regex keys = new Regex(@"<device_id key=""0b051c12"">(?:(?!</device_id>).)*?<status>(?<status>\d+)</status>", RegexOptions.Singleline);
    static readonly EventWaitHandle stop = new EventWaitHandle(false, EventResetMode.ManualReset, @"Local\ChromaAuraRecoveryStop014");
    static int resume;
    static string cursor, status, lastError;
    static bool initialized;
    static bool lastEnabled;
    static int lastLightingPid;
    static DateTime changeUtc, profileAtOffline, earlyChangeUtc;
    static DateTime missingSince = DateTime.MaxValue;
    static DateTime lightingChangedAt = DateTime.MaxValue;
    static int earlyPid;

    // ASUS prints integer milliseconds, e.g. ".5" means 5 ms.
    static DateTime FrameTime(string stamp) {
        int dot = stamp.LastIndexOf('.');
        DateTime seconds;
        int ms;
        if (dot < 0 || !DateTime.TryParseExact(stamp.Substring(0, dot), "yyyy-MM-dd HH:mm:ss",
            System.Globalization.CultureInfo.InvariantCulture, System.Globalization.DateTimeStyles.AssumeLocal, out seconds)
            || !int.TryParse(stamp.Substring(dot + 1), out ms) || ms < 0 || ms > 999) return DateTime.MinValue;
        return seconds.ToUniversalTime().AddMilliseconds(ms);
    }

    static DateTime ProfileTime() {
        try { return File.GetLastWriteTimeUtc(profile); }
        catch (IOException) { return DateTime.MinValue; }
        catch (UnauthorizedAccessException) { return DateTime.MinValue; }
    }

    static int LightingServicePid() {
        foreach (var p in Process.GetProcessesByName("LightingService")) {
            using (p) {
                try { return p.Id; } catch (InvalidOperationException) { }
            }
        }
        return 0;
    }

    static void CheckProfile() {
        if (changeUtc == DateTime.MinValue) return;
        DateTime now = DateTime.UtcNow;
        if (now > changeUtc.AddSeconds(2)) { changeUtc = DateTime.MinValue; return; }
        var write = ProfileTime();
        if (write <= profileAtOffline || write < changeUtc || now < write.AddMilliseconds(200)) return;
        var candidate = changeUtc;
        changeUtc = DateTime.MinValue;
        int pid = ModuleId();
        if (pid <= 0) return;
        Log("profile recovery PID " + pid + " profile=" + write.ToLocalTime().ToString("HH:mm:ss.fff"));
        if (TryInPlace(pid, 6500)) {
            earlyPid = pid;
            earlyChangeUtc = candidate;
        } else {
            Log("profile request unconfirmed; waiting for keyboard online");
        }
    }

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
            try { if (p.SessionId == session) ids.Add(p.Id); } catch (InvalidOperationException) { }
        }
        if (ids.Count == 0) return 0;
        return ids.Count == 1 ? ids[0] : -1;
    }

    static bool IsTrialModule(int pid) {
        if (pid <= 0) return false;
        try {
            using (var p = Process.GetProcessById(pid)) {
                string path = p.MainModule != null ? p.MainModule.FileName : null;
                return path != null && string.Equals(path, trialExe, StringComparison.OrdinalIgnoreCase);
            }
        } catch { return false; }
    }

    static void StopSessionModules(string reason) {
        int session = Process.GetCurrentProcess().SessionId;
        foreach (var p in Process.GetProcessesByName("ChromaControl.Asus")) using (p) {
            try {
                if (p.SessionId != session) continue;
                int pid = p.Id;
                p.Kill();
                p.WaitForExit(5000);
                Log(reason + " (stopped PID " + pid + ")");
            } catch (Exception e) {
                Log("failed stopping module: " + e.Message);
            }
        }
    }

    static bool AsusEnabled() {
        const string key = @"Software\Classes\Local Settings\Software\Microsoft\Windows\CurrentVersion\AppModel\SystemAppData\ChromaControl_s9a324077yex8\Asus";
        using (var settings = Registry.CurrentUser.OpenSubKey(key)) {
            return settings != null && object.Equals(settings.GetValue("State"), 2);
        }
    }

    static void Schedule(string reason) {
        triedInPlace = false;
        mode = reason == "keyboard online" ? "Wireless" : reason == "system resume" ? "Resume" : "Cold";
        expected = ModuleId();
        if (expected < 0 || (expected == 0 && (mode != "Wireless" || !AsusEnabled()))) {
            due = DateTime.MaxValue;
            return;
        }
        due = DateTime.UtcNow;
        Log("scheduled " + reason + " for PID " + expected);
    }

    static void CheckHealth() {
        bool enabled = AsusEnabled();
        int lsPid = LightingServicePid();

        if (!enabled) {
            if (lastEnabled) Log("ASUS disabled in official Chroma Control GUI");
            lastEnabled = false;
            lastLightingPid = lsPid;
            missingSince = DateTime.MaxValue;
            lightingChangedAt = DateTime.MaxValue;
            if (ModuleId() != 0) StopSessionModules("ASUS disabled in GUI");
            return;
        }

        if (!lastEnabled) {
            lastEnabled = true;
            lastLightingPid = lsPid;
            missingSince = DateTime.MaxValue;
            lightingChangedAt = DateTime.MaxValue;
            Log("ASUS enabled in official Chroma Control GUI; activating patched module");
            // Brief settle so any stock module spawned by Launcher is visible and cleanly replaced.
            Thread.Sleep(400);
            mode = "Replace";
            expected = ModuleId();
            triedInPlace = true;
            due = DateTime.MaxValue;
            Recover(false);
            return;
        }

        if (lastLightingPid > 0 && lsPid > 0 && lsPid != lastLightingPid) {
            Log("LightingService restarted PID " + lastLightingPid + " -> " + lsPid);
            lastLightingPid = lsPid;
            lightingChangedAt = DateTime.UtcNow.AddSeconds(2);
        } else if (lsPid > 0) {
            lastLightingPid = lsPid;
        }

        if (lightingChangedAt != DateTime.MaxValue && DateTime.UtcNow >= lightingChangedAt) {
            lightingChangedAt = DateTime.MaxValue;
            if (due == DateTime.MaxValue && lsPid > 0) {
                mode = "Replace";
                expected = ModuleId();
                triedInPlace = true;
                due = DateTime.UtcNow;
                Log("scheduled recovery after LightingService restart");
            }
            return;
        }

        int current = ModuleId();
        if (current > 0 && !IsTrialModule(current)) {
            missingSince = DateTime.MaxValue;
            if (due == DateTime.MaxValue && lsPid > 0) {
                mode = "Replace";
                expected = current;
                triedInPlace = true;
                due = DateTime.UtcNow;
                Log("stock module PID " + current + " detected; scheduling replacement with patched module");
            }
            return;
        }

        if (current == 0 && lsPid > 0) {
            if (missingSince == DateTime.MaxValue) {
                missingSince = DateTime.UtcNow;
            } else if (DateTime.UtcNow >= missingSince.AddSeconds(3) && due == DateTime.MaxValue) {
                missingSince = DateTime.MaxValue;
                mode = "Missing";
                expected = 0;
                triedInPlace = true;
                due = DateTime.UtcNow;
                Log("module missing while ASUS enabled; scheduling automatic restart");
            }
        } else {
            missingSince = DateTime.MaxValue;
        }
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
        var records = new List<Tuple<string,string,DateTime>>();
        foreach (Match frame in frames.Matches(data)) {
            string value;
            if (frame.Value.Contains("<device_changed>2</device_changed>") && frame.Value.Contains("key=\"Unify dongle\"")) {
                value = "change";
            } else {
                var key = keys.Match(devices.Match(frame.Value).Groups["body"].Value);
                if (!key.Success) continue;
                value = key.Groups["status"].Value;
            }
            string stamp = frame.Groups["stamp"].Value;
            records.Add(Tuple.Create(file + stamp + "/" + frame.Groups["pid"].Value + "/" + value, value, FrameTime(stamp)));
        }
        int index = records.FindLastIndex(r => r.Item1 == cursor);
        for (int i = index + 1; i < records.Count; ++i) {
            var record = records[i];
            cursor = record.Item1;
            // At startup or after losing the cursor, old snapshots only establish a baseline.
            bool live = initialized && (index >= 0 || record.Item3 >= DateTime.UtcNow.AddSeconds(-2));
            if (record.Item2 == "change") {
                if (live && status == "255" && changeUtc == DateTime.MinValue && earlyPid == 0
                    && record.Item3 >= DateTime.UtcNow.AddSeconds(-2)) changeUtc = record.Item3;
                continue;
            }
            bool transition = record.Item2 != status;
            status = record.Item2;
            changeUtc = DateTime.MinValue;
            if (live && transition) Log("keyboard -> " + status);
            if (status != "1") {
                earlyPid = 0;
                due = DateTime.MaxValue;
                if (transition || !initialized) profileAtOffline = ProfileTime();
            } else if (transition) {
                bool handled = earlyPid != 0 && record.Item3 >= earlyChangeUtc &&
                    record.Item3 <= earlyChangeUtc.AddSeconds(2) && ModuleId() == earlyPid;
                if (live && !handled) Schedule("keyboard online");
                else if (live) Log("keyboard online covered by profile request PID " + earlyPid);
                earlyPid = 0;
            }
        }
        initialized = true;
        lastFile = file;
        lastLength = info.Length;
        lastWrite = info.LastWriteTimeUtc;
    }

    static bool TryInPlace(int pid, int timeoutMs = 3500) {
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
                    } while (timer.ElapsedMilliseconds < timeoutMs);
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

    static void Recover(bool countRateLimit = true) {
        due = DateTime.MaxValue;
        if (mode != "Login" && mode != "Replace") {
            int current = ModuleId();
            if (mode == "Wireless" && current == 0 && status == "1" && AsusEnabled()) {
                mode = "Missing";
                expected = 0;
            } else if (current != expected || (current <= 0 && mode != "Missing")) return;
            if (mode == "Missing" && (current != 0 || !AsusEnabled())) return;
        }
        if (mode == "Wireless" && !triedInPlace) {
            triedInPlace = true;
            if (TryInPlace(expected)) return;
            Log("in-place control unconfirmed; checking full restart fallback");
            Scan();
            if (status != "1" || due != DateTime.MaxValue) return;
            int current = ModuleId();
            if (current == 0 && AsusEnabled()) { mode = "Missing"; expected = 0; }
            else if (current != expected) return;
        }
        while (attempts.Count > 0 && DateTime.UtcNow - attempts.Peek() >= TimeSpan.FromMinutes(10)) attempts.Dequeue();
        if (countRateLimit && attempts.Count >= 2) { due = attempts.Peek().AddMinutes(10); Log("rate limit: pending"); return; }
        if (countRateLimit && mode != "Login") attempts.Enqueue(DateTime.UtcNow);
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
            try { if (!mutex.WaitOne(0)) return; } catch (AbandonedMutexException) { }
            Log("monitor started");
            lastEnabled = AsusEnabled();
            lastLightingPid = LightingServicePid();
            if (args.Length == 1 && args[0] == "--login") {
                mode = "Login";
                expected = ModuleId();
                Recover(false);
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
                    CheckProfile();
                    CheckHealth();
                    if (DateTime.UtcNow >= due) Recover();
                    if (Directory.Exists(scanner)) lastError = null;
                } catch (Exception e) {
                    if (lastError != e.Message) { Log(e.Message); lastError = e.Message; }
                }
                int delay = (int)Math.Max(100, Math.Min(2000, Math.Ceiling((due - DateTime.UtcNow).TotalMilliseconds)));
                if (changeUtc != DateTime.MinValue) delay = Math.Min(delay, 15);
                if (WaitHandle.WaitAny(new WaitHandle[] { stop, changed }, delay) == 0) return;
            }
        }
    }
}
