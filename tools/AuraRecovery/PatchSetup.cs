using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Threading.Tasks;
using System.Windows.Forms;

internal sealed class PatchSetup : Form {
    private readonly Button install = new Button { Text = "安装或更新" };
    private readonly Button remove = new Button { Text = "卸载补丁" };
    private bool busy;

    private PatchSetup() {
        Text = "Chroma Control · ASUS 灯光恢复补丁";
        AutoScaleMode = AutoScaleMode.Dpi;
        ClientSize = new System.Drawing.Size(430, 138);
        FormBorderStyle = FormBorderStyle.FixedDialog;
        MaximizeBox = false;
        StartPosition = FormStartPosition.CenterScreen;
        var label = new Label { Text = "需要官方 Chroma Control 0.1.4 x64。请先在官方程序中开启 ASUS 模块。", AutoSize = false };
        label.SetBounds(18, 18, 394, 45);
        install.SetBounds(18, 80, 144, 36);
        remove.SetBounds(178, 80, 120, 36);
        Controls.AddRange(new Control[] { label, install, remove });
        install.Click += async delegate { await Apply("Install"); };
        remove.Click += async delegate {
            if (MessageBox.Show(this, "卸载恢复程序及其运行日志，并恢复官方 ASUS 模块？", Text,
                MessageBoxButtons.OKCancel) == DialogResult.OK) await Apply("Uninstall");
        };
        FormClosing += delegate(object sender, FormClosingEventArgs e) { if (busy) e.Cancel = true; };
    }
    private async Task Apply(string action) {
        busy = true;
        install.Enabled = remove.Enabled = false;
        try {
            string result = await Task.Run(() => RunPayload(action));
            MessageBox.Show(this, (action == "Install" ? "补丁安装完成。" : "补丁已卸载。") + Environment.NewLine + result, Text);
        } catch (Exception ex) { MessageBox.Show(this, ex.Message, Text, MessageBoxButtons.OK, MessageBoxIcon.Error); }
        finally { busy = false; install.Enabled = remove.Enabled = true; }
    }
    private static string RunPayload(string action) {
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
            var start = new ProcessStartInfo(ps, "-NoProfile -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\" " + action) {
                UseShellExecute = false, CreateNoWindow = true, RedirectStandardOutput = true, RedirectStandardError = true
            };
            using (var child = Process.Start(start)) {
                var output = child.StandardOutput.ReadToEndAsync();
                var error = child.StandardError.ReadToEndAsync();
                child.WaitForExit();
                if (child.ExitCode != 0) throw new InvalidOperationException(error.Result + Environment.NewLine + output.Result);
                return output.Result.Trim();
            }
        } finally { Directory.Delete(temp, true); }
    }
    [STAThread]
    private static int Main(string[] args) {
        if (args.Length == 1 && args[0] == "--check") {
            try { RunPayload("Status"); return 0; } catch { return 1; }
        }
        Application.EnableVisualStyles();
        Application.SetCompatibleTextRenderingDefault(false);
        Application.Run(new PatchSetup());
        return 0;
    }
}
