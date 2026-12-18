using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Principal;
using System.Text;
using System.Threading.Tasks;
using System.Windows.Forms;
using Microsoft.Win32;

internal sealed class PatchSetup : Form {
    private readonly Button install = new Button { Text = "安装或更新" };
    private readonly Button remove = new Button { Text = "卸载补丁" };
    private readonly CheckBox dramIfeo = new CheckBox {
        Text = "启用 IFEO 禁用冲突内存 HAL（仅限非金士顿/3572 内存，防奥创 SMBus 死锁并加速枚举）",
        AutoSize = false
    };
    private bool busy;

    private static bool IsAdmin() {
        using (var id = WindowsIdentity.GetCurrent()) {
            return new WindowsPrincipal(id).IsInRole(WindowsBuiltInRole.Administrator);
        }
    }

    private static bool IsDramIfeoActive() {
        string[] targets = {
            "AacKingstonDramHal_x64.exe", "AacKingstonDramHal_x86.exe",
            "Aac3572DramHal_x64.exe", "Aac3572DramHal_x86.exe"
        };
        foreach (string exe in targets) {
            using (var key = Registry.LocalMachine.OpenSubKey(@"SOFTWARE\Microsoft\Windows NT\CurrentVersion\Image File Execution Options\" + exe)) {
                if (key != null && !string.IsNullOrEmpty(key.GetValue("Debugger") as string)) return true;
            }
        }
        return false;
    }

    private PatchSetup() {
        Text = "Chroma Control · ASUS 全设备增强与热恢复补丁";
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new System.Drawing.Size(490, 198);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        var label = new Label {
            Text = "需要官方 Chroma Control 0.1.4 x64（请先在官方程序中开启 ASUS）。\r\n" +
                   "安装将注册管理员登录任务并以非 MSIX 方式运行补丁模块，解锁内存、主板与 ARGB 多灯珠同步。",
            AutoSize = false
        };
        label.SetBounds(18, 16, 454, 52);
        dramIfeo.SetBounds(18, 76, 454, 42);
        dramIfeo.Checked = IsDramIfeoActive();
        install.SetBounds(18, 134, 150, 38);
        remove.SetBounds(184, 134, 130, 38);
        Controls.AddRange(new Control[] { label, dramIfeo, install, remove });
        install.Click += async delegate {
            string extra = dramIfeo.Checked ? " -ApplyDramIfeo" : (IsDramIfeoActive() ? " -RollbackDramIfeo" : "");
            await Apply("Install", extra);
        };
        remove.Click += async delegate {
            if (MessageBox.Show(this, "卸载恢复程序及其运行日志，并恢复官方 ASUS 模块？", Text,
                MessageBoxButtons.OKCancel) != DialogResult.OK) return;
            string extra = "";
            if (IsDramIfeoActive()) {
                var r = MessageBox.Show(this, "检测到已启用 DRAM HAL IFEO 防死锁规则，卸载时是否一并回滚恢复默认？",
                    Text, MessageBoxButtons.YesNo, MessageBoxIcon.Question);
                if (r == DialogResult.Yes) extra = " -RollbackDramIfeo";
            }
            await Apply("Uninstall", extra);
            dramIfeo.Checked = IsDramIfeoActive();
        };
        FormClosing += delegate(object sender, FormClosingEventArgs e) { if (busy) e.Cancel = true; };
    }

    private async Task Apply(string action, string extraArgs) {
        busy = true;
        install.Enabled = remove.Enabled = dramIfeo.Enabled = false;
        try {
            string result = await Task.Run(() => RunPayload(action, extraArgs, requireElevation: true));
            MessageBox.Show(this, (action == "Install" ? "补丁安装完成。" : "补丁已卸载。") + Environment.NewLine + result, Text);
        } catch (Exception ex) {
            MessageBox.Show(this, ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error);
        } finally {
            busy = false;
            install.Enabled = remove.Enabled = dramIfeo.Enabled = true;
        }
    }

    private static string RunPayload(string action, string extraArgs, bool requireElevation) {
        string temp = Path.Combine(Path.GetTempPath(), "ChromaPatch-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(temp);
        try {
            using (var resource = Assembly.GetExecutingAssembly().GetManifestResourceStream("Patch.zip"))
            using (var zip = new ZipArchive(resource, ZipArchiveMode.Read)) {
                foreach (var entry in zip.Entries) {
                    string path = Path.GetFullPath(Path.Combine(temp, entry.FullName));
                    if (!path.StartsWith(temp + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Invalid archive path");
                    if (entry.Name.Length == 0) continue;
                    Directory.CreateDirectory(Path.GetDirectoryName(path));
                    entry.ExtractToFile(path);
                }
            }
            string ps = Path.Combine(Environment.SystemDirectory, @"WindowsPowerShell\v1.0\powershell.exe");
            string script = Path.Combine(temp, @"tools\AuraRecovery\Manage.ps1");

            if (!requireElevation || IsAdmin()) {
                var start = new ProcessStartInfo(ps, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\" -Action " + action + extraArgs) {
                    UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true
                };
                using (var child = Process.Start(start)) {
                    var output = child.StandardOutput.ReadToEndAsync();
                    var error = child.StandardError.ReadToEndAsync();
                    child.WaitForExit();
                    if (child.ExitCode != 0) throw new InvalidOperationException(error.Result + Environment.NewLine + output.Result);
                    return output.Result.Trim();
                }
            } else {
                // Elevate via UAC when modifying Highest logon tasks / IFEO and capture output via wrapper script.
                string outFile = Path.Combine(temp, "result.txt");
                string wrapper = Path.Combine(temp, "run.ps1");
                string body =
                    "$ErrorActionPreference='Stop'\r\n" +
                    "$code=0\r\n" +
                    "try {\r\n" +
                    "  $res = & '" + script.Replace("'", "''") + "' -Action " + action + extraArgs + " 2>&1 | Out-String\r\n" +
                    "  [IO.File]::WriteAllText('" + outFile.Replace("'", "''") + "', $res, [Text.Encoding]::UTF8)\r\n" +
                    "} catch {\r\n" +
                    "  $code=1\r\n" +
                    "  [IO.File]::WriteAllText('" + outFile.Replace("'", "''") + "', ($_ | Out-String), [Text.Encoding]::UTF8)\r\n" +
                    "}\r\n" +
                    "exit $code\r\n";
                File.WriteAllText(wrapper, body, Encoding.UTF8);
                var start = new ProcessStartInfo(ps, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -WindowStyle Hidden -File \"" + wrapper + "\"") {
                    UseShellExecute = true, Verb = "runas", WindowStyle = ProcessWindowStyle.Hidden
                };
                using (var child = Process.Start(start)) {
                    child.WaitForExit();
                    string text = File.Exists(outFile) ? File.ReadAllText(outFile, Encoding.UTF8).Trim() : "";
                    if (child.ExitCode != 0) throw new InvalidOperationException(string.IsNullOrEmpty(text) ? "提权执行失败（退出码 " + child.ExitCode + "）" : text);
                    return text;
                }
            }
        } finally {
            try { Directory.Delete(temp, true); } catch { }
        }
    }

    [STAThread]
    private static int Main(string[] args) {
        if (args.Length == 1 && args[0] == "--check") {
            try { RunPayload("Status", "", requireElevation: false); return 0; } catch { return 1; }
        }
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new PatchSetup());
        return 0;
    }
}
