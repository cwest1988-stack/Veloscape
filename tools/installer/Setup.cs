// Veloscape-Setup.exe: a self-extracting installer (owner, 6 Dec 2026: "package as an .exe to install on another pc").
// Built by tools/make_installer.py with the .NET Framework's own csc.exe; the game's zip is appended to this program,
// followed by 8 bytes = where the zip starts. Installs into %LOCALAPPDATA%\Programs\Veloscape (no admin rights needed),
// never overwrites a route's records (segments.json / climb_bests.json), makes desktop + Start menu shortcuts and an
// entry in Settings > Apps whose uninstaller is uninstall.ps1.
using System;
using System.IO;
using System.IO.Compression;
using System.Reflection;

class Window : Stream {
    readonly Stream s; readonly long start, len; long pos;
    public Window(Stream s, long start, long len) { this.s = s; this.start = start; this.len = len; }
    public override bool CanRead { get { return true; } }
    public override bool CanSeek { get { return true; } }
    public override bool CanWrite { get { return false; } }
    public override long Length { get { return len; } }
    public override long Position { get { return pos; } set { pos = value; } }
    public override void Flush() { }
    public override int Read(byte[] b, int o, int c) {
        if (pos >= len) return 0;
        if (c > len - pos) c = (int)(len - pos);
        s.Position = start + pos;
        int n = s.Read(b, o, c); pos += n; return n;
    }
    public override long Seek(long off, SeekOrigin or) {
        pos = or == SeekOrigin.Begin ? off : (or == SeekOrigin.Current ? pos + off : len + off); return pos;
    }
    public override void SetLength(long v) { throw new NotSupportedException(); }
    public override void Write(byte[] b, int o, int c) { throw new NotSupportedException(); }
}

static class Setup {
    static void Shortcut(string lnk, string target, string dir) {
        Type t = Type.GetTypeFromProgID("WScript.Shell");
        object sh = Activator.CreateInstance(t);
        object l = t.InvokeMember("CreateShortcut", BindingFlags.InvokeMethod, null, sh, new object[] { lnk });
        Type lt = l.GetType();
        lt.InvokeMember("TargetPath", BindingFlags.SetProperty, null, l, new object[] { target });
        lt.InvokeMember("WorkingDirectory", BindingFlags.SetProperty, null, l, new object[] { dir });
        lt.InvokeMember("Save", BindingFlags.InvokeMethod, null, l, null);
    }

    static int Main(string[] args) {
        // testing: --dest <folder> installs there, --quiet makes no shortcuts / Apps entry and asks nothing
        bool quiet = Array.IndexOf(args, "--quiet") >= 0;
        int di = Array.IndexOf(args, "--dest");
        Console.Title = "Veloscape setup";
        string dst = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Veloscape");
        if (di >= 0 && di + 1 < args.Length) dst = Path.GetFullPath(args[di + 1]);
        Console.WriteLine("Veloscape setup\n\nInstalling to " + dst + "\n");
        if (System.Diagnostics.Process.GetProcessesByName("Veloscape").Length > 0) {
            Console.WriteLine("Please close Veloscape first, then run setup again."); Console.ReadKey(); return 1;
        }
        try {
            string me = Assembly.GetExecutingAssembly().Location;
            using (FileStream fs = new FileStream(me, FileMode.Open, FileAccess.Read, FileShare.Read)) {
                byte[] tail = new byte[8];
                fs.Position = fs.Length - 8; fs.Read(tail, 0, 8);
                long zstart = BitConverter.ToInt64(tail, 0);
                using (ZipArchive z = new ZipArchive(new Window(fs, zstart, fs.Length - 8 - zstart), ZipArchiveMode.Read)) {
                    int n = 0, total = z.Entries.Count;
                    foreach (ZipArchiveEntry e in z.Entries) {
                        n++;
                        string path = Path.GetFullPath(Path.Combine(dst, e.FullName.Replace('/', '\\')));
                        if (!path.StartsWith(dst, StringComparison.OrdinalIgnoreCase)) continue;
                        if (e.FullName.EndsWith("/")) { Directory.CreateDirectory(path); continue; }
                        if ((e.Name == "segments.json" || e.Name == "climb_bests.json") && File.Exists(path)) continue;  // keep records
                        Directory.CreateDirectory(Path.GetDirectoryName(path));
                        using (Stream i = e.Open()) using (FileStream o = File.Create(path)) { i.CopyTo(o); }
                        if (n % 200 == 0 || n == total) Console.Write("\r  {0} of {1} files ({2}%)   ", n, total, n * 100 / total);
                    }
                }
            }
            Console.WriteLine("\n");
            string exe = Path.Combine(dst, "Veloscape.exe");
            if (quiet) { Console.WriteLine("Installed (test)."); return 0; }
            Shortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Veloscape.lnk"), exe, dst);
            Shortcut(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Veloscape.lnk"), exe, dst);
            using (Microsoft.Win32.RegistryKey k = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(
                    @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Veloscape")) {
                k.SetValue("DisplayName", "Veloscape");
                k.SetValue("Publisher", "Veloscape");
                k.SetValue("DisplayIcon", exe);
                k.SetValue("InstallLocation", dst);
                k.SetValue("UninstallString", "powershell.exe -NoProfile -ExecutionPolicy Bypass -File \"" + Path.Combine(dst, "uninstall.ps1") + "\"");
                k.SetValue("NoModify", 1); k.SetValue("NoRepair", 1);
            }
            Console.WriteLine("Done. Veloscape is on the desktop and in the Start menu.");
            Console.Write("Start it now? (Y/N) ");
            ConsoleKeyInfo key = Console.ReadKey();
            if (key.Key == ConsoleKey.Y) System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(exe) { WorkingDirectory = dst });
            return 0;
        } catch (Exception ex) {
            Console.WriteLine("\n\nSetup failed: " + ex.Message);
            Console.WriteLine("Press any key to close."); Console.ReadKey(); return 1;
        }
    }
}
