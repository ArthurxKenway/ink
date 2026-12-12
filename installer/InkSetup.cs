// Ink's installer and uninstaller: one source, built twice by build_installer.ps1.
// Compiled with the C# compiler that ships with Windows (.NET Framework 4.x), so
// it sticks to C# 5: no string interpolation, no ?. and no expression bodies.
//
// The installer carries Ink as an embedded zip (payload.zip) plus the uninstaller
// (uninstall.exe). It installs for the current user only, under
// %LOCALAPPDATA%\Programs\Ink by default, so it never asks for admin rights.
//
// Testing switches: --silent [--dir=PATH] installs or removes without a window;
// --snapshot=FILE.png --page=NAME [--progress=0.6] saves a picture of a page.
//
// Ink's own updater runs: --update [--silent] [--relaunch] [--dir=PATH]. It keeps the
// shortcuts as they are, shows only the progress page (none with --silent) and
// opens Ink again afterwards when --relaunch is given.

using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Reflection;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using System.Windows.Threading;
using Microsoft.Win32;
using IOPath = System.IO.Path;

namespace InkSetup
{
    static class C
    {
        // Ink's paper look: warm paper, lamp-black ink, one vermilion seal.
        public static readonly Color Paper = Rgb(0xF1EBDD), Panel = Rgb(0xE6DDC9), Field = Rgb(0xF8F4EA),
            Rule = Rgb(0xD3C6A8), RuleStrong = Rgb(0xB3A383), Ink = Rgb(0x1C1814), InkHover = Rgb(0x352E26),
            Muted = Rgb(0x5B5246), Faint = Rgb(0x8E836E), Seal = Rgb(0xB83A24);

        public static Color Rgb(int v) { return Color.FromRgb((byte)(v >> 16), (byte)(v >> 8), (byte)v); }
        public static Color A(Color c, double a) { return Color.FromArgb((byte)Math.Round(Math.Max(0, Math.Min(1, a)) * 255), c.R, c.G, c.B); }
        public static SolidColorBrush B(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }
        public static SolidColorBrush B(Color c, double a) { return B(A(c, a)); }
    }

    static class Fonts
    {
        public static FontFamily Ui = new FontFamily("Segoe UI");
        public static FontFamily Mono = new FontFamily("Cascadia Mono, Consolas");
        public static FontFamily Glyph = new FontFamily("Segoe MDL2 Assets");
        public static FontFamily Seal = new FontFamily("Yu Mincho, MS Mincho, SimSun");
        public static FontFamily Serif = new FontFamily("Georgia");

        /// Geist (Ink's own face) is carried inside the exe; WPF loads fonts from files.
        public static void Load()
        {
            try
            {
                var dir = IOPath.Combine(IOPath.GetTempPath(), "ink-setup-fonts");
                Directory.CreateDirectory(dir);
                var file = IOPath.Combine(dir, "Geist.ttf");
                if (!File.Exists(file)) Program.SaveResource("Geist.ttf", file);
                if (File.Exists(file)) Ui = new FontFamily(new Uri(dir + "\\"), "./#Geist, Segoe UI");
                var serif = IOPath.Combine(dir, "Newsreader.ttf");
                if (!File.Exists(serif)) Program.SaveResource("Newsreader.ttf", serif);
                if (File.Exists(serif)) Serif = new FontFamily(new Uri(dir + "\\"), "./#Newsreader, Georgia");
            }
            catch { }
        }
    }

    enum Page { Welcome, Installing, Done, Failed, Confirm, Removing, Removed }

    static class Program
    {
        public const string AppName = "Ink";
        public const string Marker = ".ink-install";
        public const string UninstallerName = "Uninstall Ink.exe";
        public const string UninstallKey = @"Software\Microsoft\Windows\CurrentVersion\Uninstall\Ink";

#if UNINSTALLER
        public const bool IsUninstaller = true;
#else
        public const bool IsUninstaller = false;
#endif

        public static Dictionary<string, string> Args = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        public static string SelfDeleteOnExit;

        [STAThread]
        static int Main(string[] argv)
        {
            foreach (var a in argv)
            {
                var s = a.TrimStart('-', '/');
                var i = s.IndexOf('=');
                if (i < 0) Args[s] = "";
                else Args[s.Substring(0, i)] = s.Substring(i + 1).Trim('"');
            }
            var code = IsUninstaller ? RunUninstaller() : RunInstaller();
            if (SelfDeleteOnExit != null)
            {
                // A copy of the uninstaller can't delete itself while it runs: cmd waits a moment, then does.
                try
                {
                    Process.Start(new ProcessStartInfo("cmd.exe", "/c ping 127.0.0.1 -n 3 >nul & del /f /q \"" + SelfDeleteOnExit + "\"")
                    { CreateNoWindow = true, WindowStyle = ProcessWindowStyle.Hidden, UseShellExecute = false });
                }
                catch { }
            }
            return code;
        }

        static int RunInstaller()
        {
            string dir;
            if (Args.TryGetValue("dir", out dir) && dir.Length > 0) dir = Installer.Resolve(dir);
            else dir = Installer.ExistingDir() ?? Installer.DefaultDir;
            var update = Args.ContainsKey("update") && Installer.IsInstalled(dir);
            if (Args.ContainsKey("silent") && !Args.ContainsKey("snapshot"))
            {
                try
                {
                    if (update) Installer.Install(dir, File.Exists(Installer.DesktopLink), File.Exists(Installer.StartMenuLink), null);
                    else Installer.Install(dir, true, true, null);
                    if (Args.ContainsKey("relaunch")) Installer.Launch(dir);
                    return 0;
                }
                catch (Exception e) { Console.Error.WriteLine(e.Message); return 1; }
            }
            return Show(new SetupWindow(false, dir) { AutoUpdate = update });
        }

        static int RunUninstaller()
        {
            var self = Assembly.GetExecutingAssembly().Location;
            string dir;
            if (!Args.TryGetValue("uninstall-dir", out dir) || dir.Length == 0)
            {
                dir = IOPath.GetDirectoryName(self);
                // Run from a copy in Temp, so every file here (this one too) can go.
                if (File.Exists(IOPath.Combine(dir, Marker)) && !Args.ContainsKey("snapshot"))
                {
                    var tmp = IOPath.Combine(IOPath.GetTempPath(), "ink-uninstall-" + Guid.NewGuid().ToString("N").Substring(0, 8) + ".exe");
                    File.Copy(self, tmp, true);
                    var pass = "--uninstall-dir=\"" + dir + "\"" + (Args.ContainsKey("silent") ? " --silent" : "") + (Args.ContainsKey("delete-data") ? " --delete-data" : "") + (Args.ContainsKey("auto") ? " --auto=\"" + Args["auto"] + "\"" : "");
                    Process.Start(new ProcessStartInfo(tmp, pass) { UseShellExecute = false });
                    return 0;
                }
            }
            else
            {
                SelfDeleteOnExit = self;
            }
            if (Args.ContainsKey("silent") && !Args.ContainsKey("snapshot"))
            {
                try { Installer.Uninstall(dir, Args.ContainsKey("delete-data"), null); return 0; }
                catch (Exception e) { Console.Error.WriteLine(e.Message); return 1; }
            }
            return Show(new SetupWindow(true, dir));
        }

        static int Show(SetupWindow w)
        {
            var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
            Fonts.Load();
            w.Build();
            return app.Run(w);
        }

        public static Stream Resource(string name)
        {
            return Assembly.GetExecutingAssembly().GetManifestResourceStream(name);
        }

        public static void SaveResource(string name, string file)
        {
            using (var s = Resource(name))
            {
                if (s == null) return;
                using (var f = File.Create(file)) s.CopyTo(f);
            }
        }
    }

    // ------------------------------------------------------------------ the work

    static class Installer
    {
        public static string DefaultDir
        {
            get { return IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Programs", "Ink"); }
        }

        public static string StartMenuLink
        {
            get { return IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.Programs), "Ink.lnk"); }
        }

        public static string DesktopLink
        {
            get { return IOPath.Combine(Environment.GetFolderPath(Environment.SpecialFolder.DesktopDirectory), "Ink.lnk"); }
        }

        /// Where an earlier install is, if there is one.
        public static string ExistingDir()
        {
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(Program.UninstallKey))
                {
                    var d = k == null ? null : k.GetValue("InstallLocation") as string;
                    if (d != null && File.Exists(IOPath.Combine(d, Program.Marker))) return d;
                }
            }
            catch { }
            return File.Exists(IOPath.Combine(DefaultDir, Program.Marker)) ? DefaultDir : null;
        }

        /// A folder you picked: used as is when it's empty, new or an Ink install;
        /// otherwise Ink goes in an "Ink" folder inside it, so nothing of yours is touched.
        public static string Resolve(string picked)
        {
            try
            {
                picked = IOPath.GetFullPath(picked);
                if (!Directory.Exists(picked) || File.Exists(IOPath.Combine(picked, Program.Marker)) || !Directory.EnumerateFileSystemEntries(picked).Any()) return picked;
            }
            catch { }
            return IOPath.Combine(picked, "Ink");
        }

        public static void Launch(string dir)
        {
            try { Process.Start(new ProcessStartInfo(IOPath.Combine(dir, "ink.exe")) { WorkingDirectory = dir, UseShellExecute = true }); }
            catch { }
        }

        public static bool IsInstalled(string dir) { return File.Exists(IOPath.Combine(dir, Program.Marker)); }

        static List<string> ListedFiles(string dir)
        {
            var m = IOPath.Combine(dir, Program.Marker);
            if (!File.Exists(m)) return new List<string>();
            return File.ReadAllLines(m).Skip(1).Where(l => l.Trim().Length > 0).ToList();
        }

        /// Closes Ink if it's running from [dir]; its engines stop with it.
        public static void CloseRunning(string dir)
        {
            var root = dir.TrimEnd('\\') + "\\";
            Func<Process, bool> inDir = p =>
            {
                try { return p.MainModule.FileName.StartsWith(root, StringComparison.OrdinalIgnoreCase); }
                catch { return false; }
            };
            foreach (var p in Process.GetProcessesByName("ink").Where(inDir))
            {
                try
                {
                    p.CloseMainWindow();
                    if (!p.WaitForExit(6000)) { p.Kill(); p.WaitForExit(3000); }
                }
                catch { }
            }
            foreach (var name in new[] { "aria2c", "TorrServer", "TorrServer-windows-amd64", "java", "javaw" })
            {
                foreach (var p in Process.GetProcessesByName(name).Where(inDir))
                {
                    try { p.Kill(); p.WaitForExit(3000); } catch { }
                }
            }
        }

        public static void Install(string dir, bool desktop, bool startMenu, Action<double, string> progress)
        {
            if (progress == null) progress = (a, b) => { };
            progress(0, "Preparing…");
            CloseRunning(dir);
            Directory.CreateDirectory(dir);
            var root = IOPath.GetFullPath(dir).TrimEnd('\\') + "\\";

            // An update: clear out the files the last version put here.
            foreach (var f in ListedFiles(dir)) TryDelete(IOPath.Combine(dir, f));

            var written = new List<string>();
            long totalBytes = 0;
            using (var payload = Program.Resource("payload.zip"))
            {
                if (payload == null) throw new InvalidOperationException("This installer doesn't contain Ink. Build it with build_installer.ps1.");
                using (var zip = new ZipArchive(payload, ZipArchiveMode.Read))
                {
                    var entries = zip.Entries.Where(e => !e.FullName.EndsWith("/") && !e.FullName.EndsWith("\\")).ToList();
                    long total = Math.Max(1, entries.Sum(e => e.Length)), done = 0;
                    var buffer = new byte[1 << 16];
                    var lastReport = Stopwatch.StartNew();
                    foreach (var e in entries)
                    {
                        var rel = e.FullName.Replace('/', '\\');
                        var dest = IOPath.GetFullPath(IOPath.Combine(dir, rel));
                        if (!dest.StartsWith(root, StringComparison.OrdinalIgnoreCase)) continue; // Never outside the folder.
                        Directory.CreateDirectory(IOPath.GetDirectoryName(dest));
                        using (var src = e.Open())
                        using (var dst = new FileStream(dest, FileMode.Create, FileAccess.Write, FileShare.None, 1 << 16))
                        {
                            int n;
                            while ((n = src.Read(buffer, 0, buffer.Length)) > 0)
                            {
                                dst.Write(buffer, 0, n);
                                done += n;
                                if (lastReport.ElapsedMilliseconds > 30)
                                {
                                    progress(.96 * done / total, rel);
                                    lastReport.Restart();
                                }
                            }
                        }
                        written.Add(rel);
                    }
                    totalBytes = total;
                }
            }

            progress(.97, "Writing the uninstaller");
            var uninstaller = IOPath.Combine(dir, Program.UninstallerName);
            Program.SaveResource("uninstall.exe", uninstaller);
            if (File.Exists(uninstaller)) written.Add(Program.UninstallerName);
            File.WriteAllLines(IOPath.Combine(dir, Program.Marker), new[] { "ink-install " + BuildInfo.Version }.Concat(written));

            progress(.98, "Creating shortcuts");
            var exe = IOPath.Combine(dir, "ink.exe");
            if (startMenu) Shortcut(StartMenuLink, exe, dir); else TryDelete(StartMenuLink);
            if (desktop) Shortcut(DesktopLink, exe, dir); else TryDelete(DesktopLink);

            using (var k = Registry.CurrentUser.CreateSubKey(Program.UninstallKey))
            {
                k.SetValue("DisplayName", "Ink");
                k.SetValue("DisplayVersion", BuildInfo.Version);
                k.SetValue("Publisher", "Ink");
                k.SetValue("DisplayIcon", "\"" + exe + "\",0");
                k.SetValue("InstallLocation", dir);
                k.SetValue("UninstallString", "\"" + uninstaller + "\"");
                k.SetValue("QuietUninstallString", "\"" + uninstaller + "\" --silent");
                k.SetValue("EstimatedSize", (int)(totalBytes / 1024), RegistryValueKind.DWord);
                k.SetValue("NoModify", 1, RegistryValueKind.DWord);
                k.SetValue("NoRepair", 1, RegistryValueKind.DWord);
                k.SetValue("InstallDate", DateTime.Now.ToString("yyyyMMdd"));
            }
            progress(1, "Done");
        }

        public static void Uninstall(string dir, bool deleteData, Action<double, string> progress)
        {
            if (progress == null) progress = (a, b) => { };
            progress(0, "Closing Ink");
            CloseRunning(dir);
            var files = ListedFiles(dir);
            for (var i = 0; i < files.Count; i++)
            {
                var f = IOPath.Combine(dir, files[i]);
                if (files[i] == Program.UninstallerName) continue;
                TryDelete(f);
                if (i % 8 == 0) progress(.9 * i / Math.Max(1, files.Count), files[i]);
            }
            // The uninstaller that started this copy may still be closing.
            var un = IOPath.Combine(dir, Program.UninstallerName);
            for (var tries = 0; tries < 25 && File.Exists(un); tries++)
            {
                TryDelete(un);
                if (File.Exists(un)) Thread.Sleep(200);
            }
            TryDelete(IOPath.Combine(dir, Program.Marker));
            RemoveEmptyFolders(dir);

            progress(.93, "Removing shortcuts");
            foreach (var l in new[] { StartMenuLink, DesktopLink }) TryDelete(l);
            try { Registry.CurrentUser.DeleteSubKeyTree(Program.UninstallKey, false); } catch { }
            ForgetLinks(dir);

            if (deleteData)
            {
                progress(.96, "Deleting your library and settings");
                var roaming = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
                var local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
                TryDeleteDir(IOPath.Combine(roaming, "app.ink", "ink"));
                TryDeleteDir(IOPath.Combine(local, "flutter_webview_windows", "ink"));
                RemoveEmptyFolders(IOPath.Combine(roaming, "app.ink"));
            }
            progress(1, "Done");
        }

        /// Ink can make magnet: and ink:// links open it (Settings → Downloads). Undo that, for this install only.
        static void ForgetLinks(string dir)
        {
            Func<string, bool> ours = key =>
            {
                try
                {
                    using (var k = Registry.CurrentUser.OpenSubKey(key))
                    {
                        var v = k == null ? null : k.GetValue("") as string;
                        return v != null && v.IndexOf(dir, StringComparison.OrdinalIgnoreCase) >= 0;
                    }
                }
                catch { return false; }
            };
            var classes = @"Software\Classes\";
            foreach (var name in new[] { "ink", "Ink.Magnet", "magnet" })
            {
                if (ours(classes + name + @"\shell\open\command"))
                {
                    try { Registry.CurrentUser.DeleteSubKeyTree(classes + name, false); } catch { }
                }
            }
            try
            {
                using (var k = Registry.CurrentUser.OpenSubKey(@"Software\RegisteredApplications", true))
                    if (k != null && k.GetValue("Ink") != null) k.DeleteValue("Ink", false);
                Registry.CurrentUser.DeleteSubKeyTree(@"Software\Ink", false);
            }
            catch { }
        }

        static void Shortcut(string link, string target, string dir)
        {
            try
            {
                Directory.CreateDirectory(IOPath.GetDirectoryName(link));
                var shell = Activator.CreateInstance(Type.GetTypeFromProgID("WScript.Shell"));
                dynamic lnk = ((dynamic)shell).CreateShortcut(link);
                lnk.TargetPath = target;
                lnk.WorkingDirectory = dir;
                lnk.IconLocation = target + ",0";
                lnk.Description = "Anime, novels, movies, news and your games";
                lnk.Save();
            }
            catch { }
        }

        static void TryDelete(string f)
        {
            try { if (File.Exists(f)) { File.SetAttributes(f, FileAttributes.Normal); File.Delete(f); } } catch { }
        }

        static void TryDeleteDir(string d)
        {
            try { if (Directory.Exists(d)) Directory.Delete(d, true); } catch { }
        }

        static void RemoveEmptyFolders(string dir)
        {
            try
            {
                if (!Directory.Exists(dir)) return;
                foreach (var d in Directory.GetDirectories(dir, "*", SearchOption.AllDirectories).OrderByDescending(x => x.Length))
                {
                    try { if (!Directory.EnumerateFileSystemEntries(d).Any()) Directory.Delete(d); } catch { }
                }
                if (!Directory.EnumerateFileSystemEntries(dir).Any()) Directory.Delete(dir);
            }
            catch { }
        }
    }

    // ------------------------------------------------------------------ the art

    /// The left panel's picture: a single ensō in black ink, painted as the work
    /// goes, with Ink's seal stamped beside it like a signature.
    class EnsoArt : FrameworkElement
    {
        public double Drawn;          // 0..1 of the stroke on the paper
        public double Target = -1;    // eased towards when >= 0
        public double IntroClock = -1;
        public double Seal;           // seal opacity
        public double SealTarget;

        public void Intro() { Drawn = 0; IntroClock = 0; Target = -1; Seal = 0; SealTarget = 0; }

        public void Tick(double dt)
        {
            var before = Drawn + Seal;
            if (IntroClock >= 0)
            {
                IntroClock += dt;
                Drawn = Ease.InOutCubic(Math.Min(1, IntroClock / 1.4));
                if (IntroClock >= 1.4) { IntroClock = -1; SealTarget = 1; }
            }
            else if (Target >= 0)
            {
                Drawn += (Target - Drawn) * Math.Min(1, dt * 6);
                if (Math.Abs(Target - Drawn) < .0005) Drawn = Target;
            }
            if (Seal != SealTarget)
            {
                var step = dt / .25;
                Seal = SealTarget > Seal ? Math.Min(SealTarget, Seal + step) : Math.Max(SealTarget, Seal - step);
            }
            if (Drawn + Seal != before) InvalidateVisual();
        }

        protected override void OnRender(DrawingContext dc)
        {
            double w = ActualWidth, h = ActualHeight;
            if (w <= 0 || h <= 0) return;
            var c = new Point(w / 2, h * .44);
            var R = Math.Min(w, h * .8) * .3;
            var maxW = R * .2;

            const int N = 420;
            var n = (int)Math.Round(N * Math.Max(0, Math.Min(1, Drawn)));
            if (n >= 2)
            {
                double a0 = -118 * Math.PI / 180, sweep = 330 * Math.PI / 180;
                var outer = new Point[n + 1];
                var inner = new Point[n + 1];
                var mid = new Point[n + 1];
                var width = new double[n + 1];
                for (var i = 0; i <= n; i++)
                {
                    var t = (double)i / N;
                    var th = a0 + sweep * t;
                    var r = R * (1 + .022 * Math.Sin(2.3 * th + .6) + .01 * Math.Sin(5.1 * th + 2));
                    var head = .7 + .3 * Math.Min(1, t / .08);
                    var tail = t < .55 ? 1 : 1 - Math.Pow((t - .55) / .45, 1.4) * .9;
                    var ww = maxW * head * tail * (1 + .06 * Math.Sin(t * 41) + .04 * Math.Sin(t * 97 + 1));
                    width[i] = ww;
                    double cs = Math.Cos(th), sn = Math.Sin(th);
                    outer[i] = new Point(c.X + (r + ww * .55) * cs, c.Y + (r + ww * .55) * sn);
                    inner[i] = new Point(c.X + (r - ww * .45) * cs, c.Y + (r - ww * .45) * sn);
                    mid[i] = new Point(c.X + r * cs, c.Y + r * sn);
                }
                var g = new StreamGeometry();
                using (var ctx = g.Open())
                {
                    ctx.BeginFigure(outer[0], true, true);
                    ctx.PolyLineTo(outer.Skip(1).ToList(), true, true);
                    ctx.PolyLineTo(inner.Reverse().ToList(), true, true);
                }
                g.Freeze();
                // Ink pools a little darker where the brush first lands.
                var ink = new LinearGradientBrush(C.A(C.Ink, .96), C.A(C.Ink, .84), 50);
                dc.DrawGeometry(ink, null, g);
                dc.DrawEllipse(C.B(C.Ink, .96), null, mid[0], width[0] * .52, width[0] * .5);
                if (Drawn < .995) dc.DrawEllipse(C.B(C.Ink, .86), null, mid[n], width[n] * .5, width[n] * .5);

                // Dry brush: the bristles part as the ink runs out.
                var offsets = new[] { -.3, -.1, .1, .28 };
                for (var k = 0; k < offsets.Length; k++)
                {
                    var rnd = new Random(5 + k * 13);
                    var pen = new Pen(C.B(C.Panel, .55 + rnd.NextDouble() * .3), Math.Max(.6, maxW * (.03 + rnd.NextDouble() * .035)));
                    pen.StartLineCap = pen.EndLineCap = PenLineCap.Round;
                    var i0 = (int)(N * (.66 + rnd.NextDouble() * .1));
                    while (i0 < n - 2)
                    {
                        var i1 = Math.Min(n, i0 + 10 + rnd.Next(45));
                        var pts = new List<Point>();
                        for (var i = i0; i <= i1; i++)
                        {
                            var dx = outer[i].X - inner[i].X;
                            var dy = outer[i].Y - inner[i].Y;
                            pts.Add(new Point(mid[i].X + dx * offsets[k], mid[i].Y + dy * offsets[k]));
                        }
                        var sg = new StreamGeometry();
                        using (var ctx = sg.Open())
                        {
                            ctx.BeginFigure(pts[0], false, false);
                            ctx.PolyLineTo(pts.Skip(1).ToList(), true, true);
                        }
                        sg.Freeze();
                        dc.DrawGeometry(null, pen, sg);
                        i0 = i1 + 6 + rnd.Next(30);
                    }
                }
            }

            if (Seal > 0)
            {
                // Stamped low on the right, the way a painter signs a scroll.
                var S = R * .3;
                var p = new Point(c.X + R * .95, c.Y + R * 1.08);
                dc.PushOpacity(Seal);
                dc.PushTransform(new RotateTransform(-3, p.X, p.Y));
                var rect = new Rect(p.X - S / 2, p.Y - S / 2, S, S);
                dc.DrawRoundedRectangle(C.B(C.Seal), null, rect, S * .08, S * .08);
                var dpi = VisualTreeHelper.GetDpi(this).PixelsPerDip;
                var glyph = new FormattedText("印", System.Globalization.CultureInfo.InvariantCulture, FlowDirection.LeftToRight,
                    new Typeface(Fonts.Seal, FontStyles.Normal, FontWeights.Bold, FontStretches.Normal), S * .66, C.B(C.Paper), dpi);
                dc.DrawText(glyph, new Point(p.X - glyph.Width / 2, p.Y - glyph.Height / 2 + S * .02));
                dc.Pop();
                dc.Pop();
            }
        }
    }

    static class Ease
    {
        public static double InOutCubic(double t) { return t < .5 ? 4 * t * t * t : 1 - Math.Pow(-2 * t + 2, 3) / 2; }
    }

    // ------------------------------------------------------------------ controls

    static class UI
    {
        public static TextBlock T(string text, double size, Color color, FontWeight weight)
        {
            return new TextBlock { Text = text, FontSize = size, Foreground = C.B(color), FontWeight = weight, FontFamily = Fonts.Ui, TextWrapping = TextWrapping.Wrap };
        }

        public static TextBlock Title(string text)
        {
            return new TextBlock
            {
                Text = text, FontFamily = Fonts.Serif, FontSize = 30, Foreground = C.B(C.Ink),
                TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 0, 0, 10),
            };
        }

        public static TextBlock Body(string text)
        {
            var t = T(text, 13.5, C.Muted, FontWeights.Normal);
            t.LineHeight = 21;
            t.LineStackingStrategy = LineStackingStrategy.BlockLineHeight;
            return t;
        }

        public static TextBlock Label(string text)
        {
            var t = T(text, 12.5, C.Ink, FontWeights.SemiBold);
            t.Margin = new Thickness(0, 26, 0, 8);
            return t;
        }

        public static void OnClick(FrameworkElement el, Action a)
        {
            el.Cursor = Cursors.Hand;
            el.MouseLeftButtonDown += (s, e) => { if (el.IsEnabled) el.CaptureMouse(); e.Handled = true; };
            el.MouseLeftButtonUp += (s, e) =>
            {
                if (!el.IsMouseCaptured) return;
                el.ReleaseMouseCapture();
                var p = e.GetPosition(el);
                if (el.IsEnabled && p.X >= 0 && p.Y >= 0 && p.X <= el.ActualWidth && p.Y <= el.ActualHeight) a();
                e.Handled = true;
            };
        }

        /// A plain button: solid ink for the main action, outlined for the rest.
        public static Border Button(string label, bool primary, Action onClick)
        {
            var t = T(label, 13, primary ? C.Paper : C.Ink, FontWeights.SemiBold);
            t.TextWrapping = TextWrapping.NoWrap;
            t.HorizontalAlignment = HorizontalAlignment.Center;
            t.VerticalAlignment = VerticalAlignment.Center;
            Brush rest = primary ? C.B(C.Ink) : C.B(C.Paper, 0), hover = primary ? C.B(C.InkHover) : C.B(C.Panel);
            var b = new Border
            {
                MinWidth = 92, Height = 34, Padding = new Thickness(18, 0, 18, 0),
                CornerRadius = new CornerRadius(6),
                Background = rest,
                BorderBrush = primary ? C.B(C.Ink) : C.B(C.RuleStrong),
                BorderThickness = new Thickness(1),
                Child = t,
            };
            b.MouseEnter += (s, e) => { if (b.IsEnabled) b.Background = hover; };
            b.MouseLeave += (s, e) => b.Background = rest;
            b.IsEnabledChanged += (s, e) => b.Opacity = b.IsEnabled ? 1 : .4;
            OnClick(b, onClick);
            return b;
        }
    }

    /// A square checkbox with a label.
    class Check : StackPanel
    {
        public bool Value;
        readonly Border box;
        readonly TextBlock tick;

        public Check(string label, bool value)
        {
            Value = value;
            Orientation = Orientation.Horizontal;
            Margin = new Thickness(0, 0, 0, 10);
            Background = Brushes.Transparent;
            tick = new TextBlock { Text = "\uE73E", FontFamily = Fonts.Glyph, FontSize = 10, Foreground = C.B(C.Paper), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
            box = new Border { Width = 16, Height = 16, CornerRadius = new CornerRadius(3), BorderThickness = new Thickness(1.5), Child = tick, VerticalAlignment = VerticalAlignment.Center };
            Children.Add(box);
            var t = UI.T(label, 13.5, C.Ink, FontWeights.Normal);
            t.Margin = new Thickness(10, 0, 0, 0);
            t.VerticalAlignment = VerticalAlignment.Center;
            Children.Add(t);
            Paint();
            UI.OnClick(this, () => { Value = !Value; Paint(); });
        }

        void Paint()
        {
            box.Background = Value ? C.B(C.Ink) : C.B(C.Field);
            box.BorderBrush = C.B(Value ? C.Ink : C.RuleStrong);
            tick.Visibility = Value ? Visibility.Visible : Visibility.Hidden;
        }
    }

    // ------------------------------------------------------------------ the window

    class SetupWindow : Window
    {
        readonly bool uninstall;
        string dir;
        bool isUpdate, busy;
        Page page;

        Grid root;
        EnsoArt art;
        ContentControl host;
        StackPanel footer;
        TextBlock status, amount, detail, pathText;
        Border bar;
        FrameworkElement barTrack;
        Check desktop, startMenu, deleteData, openNow;
        Action primary, secondary;
        string error;
        double actual;
        readonly Stopwatch clock = Stopwatch.StartNew();
        double last;
        /// Started by Ink's updater: skip the welcome page, then reopen Ink.
        public bool AutoUpdate;

        public SetupWindow(bool uninstall, string dir)
        {
            this.uninstall = uninstall;
            this.dir = dir;
            isUpdate = !uninstall && Installer.IsInstalled(dir);
        }

        public void Build()
        {
            Title = uninstall ? "Uninstall Ink" : "Ink Setup";
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            ResizeMode = ResizeMode.NoResize;
            Width = 820; Height = 520;
            WindowStartupLocation = WindowStartupLocation.CenterScreen;
            UseLayoutRounding = true;
            TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);
            try
            {
                using (var s = Program.Resource("app_icon.ico"))
                    if (s != null) Icon = BitmapFrame.Create(s, BitmapCreateOptions.None, BitmapCacheOption.OnLoad);
            }
            catch { }

            root = new Grid { Margin = new Thickness(16) };
            root.Children.Add(new Border
            {
                CornerRadius = new CornerRadius(10),
                Background = C.B(C.Paper),
                Effect = new DropShadowEffect { BlurRadius = 18, ShadowDepth = 3, Opacity = .28, Color = Colors.Black },
            });
            var layout = new Grid();
            var card = new Border { CornerRadius = new CornerRadius(10), Background = C.B(C.Paper), BorderBrush = C.B(C.RuleStrong), BorderThickness = new Thickness(1), Child = layout };
            card.SizeChanged += (s, e) => layout.Clip = new RectangleGeometry(new Rect(0, 0, card.ActualWidth - 2, card.ActualHeight - 2), 9, 9);
            root.Children.Add(card);

            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(272) });
            layout.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            // Left: the picture and a colophon.
            var left = new Grid { Background = C.B(C.Panel) };
            art = new EnsoArt();
            left.Children.Add(art);
            var colophon = new StackPanel { VerticalAlignment = VerticalAlignment.Bottom, Margin = new Thickness(28, 0, 28, 24) };
            colophon.Children.Add(new TextBlock { Text = "Ink", FontFamily = Fonts.Serif, FontSize = 22, Foreground = C.B(C.Ink) });
            var ver = UI.T("Version " + BuildInfo.Version + " for Windows", 11.5, C.Faint, FontWeights.Normal);
            ver.Margin = new Thickness(0, 2, 0, 0);
            colophon.Children.Add(ver);
            left.Children.Add(colophon);
            left.Children.Add(new Rectangle { Width = 1, HorizontalAlignment = HorizontalAlignment.Right, Fill = C.B(C.Rule) });
            layout.Children.Add(left);

            // Right: title bar, page, and the button bar.
            var right = new Grid();
            right.RowDefinitions.Add(new RowDefinition { Height = new GridLength(40) });
            right.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
            right.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetColumn(right, 1);
            layout.Children.Add(right);

            var caption = UI.T(Title, 12, C.Faint, FontWeights.Normal);
            caption.VerticalAlignment = VerticalAlignment.Center;
            caption.Margin = new Thickness(40, 0, 0, 0);
            right.Children.Add(caption);
            right.Children.Add(WindowButtons());

            host = new ContentControl { Margin = new Thickness(40, 18, 44, 18), Focusable = false };
            Grid.SetRow(host, 1);
            right.Children.Add(host);

            footer = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Margin = new Thickness(0, 14, 20, 14) };
            var footerBox = new Border { BorderBrush = C.B(C.Rule), BorderThickness = new Thickness(0, 1, 0, 0), Background = C.B(C.Panel, .35), Child = footer };
            Grid.SetRow(footerBox, 2);
            right.Children.Add(footerBox);

            Content = root;
            MouseLeftButtonDown += (s, e) => { try { DragMove(); } catch { } };
            KeyDown += (s, e) =>
            {
                if (e.Key == Key.Enter && primary != null) primary();
                else if (e.Key == Key.Escape && secondary != null) secondary();
            };
            Closing += (s, e) => { if (busy) e.Cancel = true; };
            CompositionTarget.Rendering += Frame;

            if (uninstall) { art.Drawn = 1; art.Seal = art.SealTarget = 1; Go(Page.Confirm); }
            else if (AutoUpdate)
            {
                // Ink just closed itself for this: come to the front so the progress is seen.
                Loaded += (s0, e0) => { Topmost = true; Activate(); Topmost = false; };
                Go(Page.Welcome); StartInstall(File.Exists(Installer.DesktopLink), File.Exists(Installer.StartMenuLink));
            }
            else { art.Intro(); Go(Page.Welcome); }

            string snap;
            if (Program.Args.TryGetValue("snapshot", out snap)) Snapshot(snap);
            // Test switch: press the main button, picture the last page, close.
            string auto;
            if (Program.Args.TryGetValue("auto", out auto))
            {
                var t = new DispatcherTimer { Interval = TimeSpan.FromSeconds(2) };
                t.Tick += (s, e) =>
                {
                    if (page == Page.Welcome || page == Page.Confirm) { if (primary != null) primary(); return; }
                    if (page == Page.Done || page == Page.Removed || page == Page.Failed)
                    {
                        t.Stop();
                        if (openNow != null) openNow.Value = false;
                        SavePicture(auto);
                        Close();
                    }
                };
                t.Start();
            }
        }

        FrameworkElement WindowButtons()
        {
            var row = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, VerticalAlignment = VerticalAlignment.Top };
            Func<string, bool, Action, Border> btn = (glyph, danger, act) =>
            {
                var t = new TextBlock { Text = glyph, FontFamily = Fonts.Glyph, FontSize = 9.5, Foreground = C.B(C.Muted), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
                var b = new Border { Width = 44, Height = 34, Background = Brushes.Transparent, Child = t };
                if (danger) b.CornerRadius = new CornerRadius(0, 9, 0, 0);
                b.MouseEnter += (s, e) => { b.Background = danger ? C.B(Color.FromRgb(0xC4, 0x2B, 0x1C)) : C.B(C.Panel); t.Foreground = danger ? Brushes.White : C.B(C.Ink); };
                b.MouseLeave += (s, e) => { b.Background = Brushes.Transparent; t.Foreground = C.B(C.Muted); };
                UI.OnClick(b, act);
                return b;
            };
            row.Children.Add(btn("\uE921", false, () => WindowState = WindowState.Minimized));
            row.Children.Add(btn("\uE8BB", true, () => { if (!busy) Close(); }));
            return row;
        }

        void Frame(object sender, EventArgs e)
        {
            var now = clock.Elapsed.TotalSeconds;
            var dt = Math.Min(.05, now - last);
            last = now;
            if (page == Page.Installing || page == Page.Removing)
            {
                art.Target = uninstall ? 1 - actual : actual;
                if (bar != null && barTrack != null && barTrack.ActualWidth > 0)
                    bar.Width = barTrack.ActualWidth * Math.Max(0, Math.Min(1, uninstall ? 1 - art.Drawn : art.Drawn));
            }
            art.Tick(dt);
        }

        // -------------------------------------------------------------- pages

        void Go(Page p)
        {
            page = p;
            primary = null;
            secondary = null;
            footer.Children.Clear();
            UIElement content;
            switch (p)
            {
                case Page.Welcome: content = WelcomePage(); break;
                case Page.Installing: content = WorkPage(false); break;
                case Page.Done: content = DonePage(); break;
                case Page.Failed: content = FailedPage(); break;
                case Page.Confirm: content = ConfirmPage(); break;
                case Page.Removing: content = WorkPage(true); break;
                default: content = RemovedPage(); break;
            }
            var fe = (FrameworkElement)content;
            fe.Opacity = 0;
            host.Content = fe;
            fe.BeginAnimation(OpacityProperty, new DoubleAnimation(1, TimeSpan.FromMilliseconds(160)));
        }

        /// The button bar: [secondary] [primary], right-aligned. Enter and Esc press them.
        void Buttons(string secondaryLabel, Action secondaryAction, string primaryLabel, Action primaryAction)
        {
            if (secondaryLabel != null)
            {
                var b = UI.Button(secondaryLabel, false, secondaryAction);
                b.Margin = new Thickness(0, 0, 10, 0);
                footer.Children.Add(b);
                secondary = secondaryAction;
            }
            footer.Children.Add(UI.Button(primaryLabel, true, primaryAction));
            primary = primaryAction;
        }

        static StackPanel Stack() { return new StackPanel { VerticalAlignment = VerticalAlignment.Top }; }

        UIElement WelcomePage()
        {
            var s = Stack();
            s.Children.Add(UI.Title(isUpdate ? "Update Ink" : "Install Ink"));
            s.Children.Add(UI.Body(isUpdate
                ? "Version " + BuildInfo.Version + " will replace the copy of Ink installed here. Your library, progress and settings are kept."
                : "Anime, novels, movies and TV, news and your games, kept in one library. Ink comes with its sources already set up."));

            s.Children.Add(UI.Label("Location"));
            var loc = new Grid();
            loc.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            loc.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            pathText = new TextBlock { Text = dir, FontFamily = Fonts.Mono, FontSize = 12, Foreground = C.B(C.Ink), VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, ToolTip = dir };
            loc.Children.Add(new Border { Height = 34, Background = C.B(C.Field), BorderBrush = C.B(C.RuleStrong), BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(6), Padding = new Thickness(12, 0, 12, 0), Child = pathText });
            var browse = UI.Button("Browse…", false, PickFolder);
            browse.Margin = new Thickness(8, 0, 0, 0);
            browse.IsEnabled = !isUpdate;
            Grid.SetColumn(browse, 1);
            loc.Children.Add(browse);
            s.Children.Add(loc);

            var opts = Stack();
            opts.Margin = new Thickness(0, 20, 0, 0);
            desktop = new Check("Create a desktop shortcut", true);
            startMenu = new Check("Add Ink to the Start menu", true);
            opts.Children.Add(desktop);
            opts.Children.Add(startMenu);
            s.Children.Add(opts);

            var note = UI.T("Needs " + BuildInfo.SizeMB + " MB. No administrator access required.", 12, C.Faint, FontWeights.Normal);
            note.Margin = new Thickness(0, 14, 0, 0);
            s.Children.Add(note);

            Buttons("Cancel", Close, isUpdate ? "Update" : "Install", () => StartInstall(desktop.Value, startMenu.Value));
            return s;
        }

        void PickFolder()
        {
            using (var d = new System.Windows.Forms.FolderBrowserDialog { Description = "Choose where to install Ink", SelectedPath = Directory.Exists(dir) ? dir : IOPath.GetDirectoryName(dir), ShowNewFolderButton = true })
            {
                if (d.ShowDialog() != System.Windows.Forms.DialogResult.OK) return;
                dir = Installer.Resolve(d.SelectedPath);
                pathText.Text = dir;
                pathText.ToolTip = dir;
            }
        }

        UIElement WorkPage(bool removing)
        {
            var s = Stack();
            s.Children.Add(UI.Title(removing ? "Uninstalling Ink" : isUpdate ? "Updating Ink" : "Installing Ink"));
            s.Children.Add(UI.Body(removing ? "Removing Ink and its shortcuts. This takes a few seconds." : "Copying Ink to your computer. This takes a few seconds."));

            var track = new Grid { Height = 3, Margin = new Thickness(0, 34, 0, 0) };
            track.Children.Add(new Border { CornerRadius = new CornerRadius(1.5), Background = C.B(C.Rule) });
            bar = new Border { CornerRadius = new CornerRadius(1.5), HorizontalAlignment = HorizontalAlignment.Left, Width = 0, Background = C.B(C.Ink) };
            track.Children.Add(bar);
            barTrack = track;
            s.Children.Add(track);

            var row = new Grid { Margin = new Thickness(0, 10, 0, 0) };
            status = UI.T("Preparing…", 12.5, C.Ink, FontWeights.Normal);
            status.TextWrapping = TextWrapping.NoWrap;
            row.Children.Add(status);
            amount = UI.T("", 12.5, C.Muted, FontWeights.Normal);
            amount.HorizontalAlignment = HorizontalAlignment.Right;
            row.Children.Add(amount);
            s.Children.Add(row);
            detail = new TextBlock { FontFamily = Fonts.Mono, FontSize = 11, Foreground = C.B(C.Faint), TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 4, 0, 0) };
            s.Children.Add(detail);

            var cancel = UI.Button("Cancel", false, () => { });
            cancel.IsEnabled = false;
            footer.Children.Add(cancel);
            return s;
        }

        UIElement DonePage()
        {
            var s = Stack();
            s.Children.Add(UI.Title(isUpdate ? "Ink is up to date" : "Ink is installed"));
            s.Children.Add(UI.Body(isUpdate
                ? "Version " + BuildInfo.Version + " is ready. Everything you had is where you left it."
                : "You'll find Ink in the Start menu" + (desktop != null && desktop.Value ? " and on your desktop" : "") + ". The first time it opens, it asks what to call you; everything else is ready."));
            openNow = new Check("Open Ink now", true);
            openNow.Margin = new Thickness(0, 24, 0, 0);
            s.Children.Add(openNow);
            Buttons(null, null, "Finish", Finish);
            secondary = Finish;
            return s;
        }

        UIElement FailedPage()
        {
            var s = Stack();
            s.Children.Add(UI.Title(uninstall ? "Ink wasn't fully removed" : "Ink couldn't be installed"));
            s.Children.Add(UI.Body("Close any open copies of Ink and try again. If it keeps failing, try another location."));
            var m = new Border
            {
                Margin = new Thickness(0, 18, 0, 0), Padding = new Thickness(12, 10, 12, 10), Background = C.B(C.Field),
                BorderBrush = C.B(C.Rule), BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(6),
                Child = new TextBlock { Text = error ?? "", FontFamily = Fonts.Mono, FontSize = 11.5, Foreground = C.B(C.Muted), TextWrapping = TextWrapping.Wrap, MaxHeight = 90 },
            };
            s.Children.Add(m);
            Action retry = () => { if (uninstall) StartUninstall(); else Go(Page.Welcome); };
            Buttons("Close", Close, "Try again", retry);
            return s;
        }

        UIElement ConfirmPage()
        {
            var s = Stack();
            s.Children.Add(UI.Title("Uninstall Ink"));
            s.Children.Add(UI.Body("Ink " + BuildInfo.Version + " and its shortcuts will be removed from this computer. Your library, progress and settings stay, in case you install it again."));
            var where = new TextBlock { Text = dir, FontFamily = Fonts.Mono, FontSize = 11.5, Foreground = C.B(C.Faint), TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 12, 0, 0) };
            s.Children.Add(where);
            deleteData = new Check("Also delete my library, progress and settings", false);
            deleteData.Margin = new Thickness(0, 24, 0, 0);
            s.Children.Add(deleteData);
            Buttons("Cancel", Close, "Uninstall", StartUninstall);
            return s;
        }

        UIElement RemovedPage()
        {
            var s = Stack();
            s.Children.Add(UI.Title("Ink has been uninstalled"));
            s.Children.Add(UI.Body(deleteData != null && deleteData.Value
                ? "Ink, its shortcuts, and your library and settings have been removed."
                : "Your library, progress and settings are still on this computer. Install Ink again and it picks up where you left off."));
            Buttons(null, null, "Close", Close);
            secondary = Close;
            return s;
        }

        // -------------------------------------------------------------- actions

        void Report(double p, string what)
        {
            Dispatcher.BeginInvoke(new Action(() =>
            {
                actual = p;
                if (status == null) return;
                if (uninstall) status.Text = p < .9 ? "Removing files" : what;
                else if (p > 0 && p < .96) status.Text = "Copying files";
                else status.Text = what;
                if (amount != null) amount.Text = !uninstall && p > 0 && p < .96 ? string.Format("{0} of {1} MB", (int)Math.Round(BuildInfo.SizeMB * p / .96), BuildInfo.SizeMB) : "";
                if (detail != null) detail.Text = (p > 0 && p < .9) ? what : "";
            }));
        }

        void StartInstall(bool d, bool sm)
        {
            if (busy) return;
            busy = true;
            var target = dir;
            actual = 0;
            art.IntroClock = -1;
            art.Drawn = 0;
            art.SealTarget = 0; art.Seal = 0;
            Go(Page.Installing);
            var started = clock.Elapsed.TotalSeconds;
            var th = new Thread(() =>
            {
                Exception fail = null;
                try { Installer.Install(target, d, sm, Report); }
                catch (Exception e) { fail = e; }
                Dispatcher.BeginInvoke(new Action(() => Finished(fail, Page.Done, started)));
            }) { IsBackground = true };
            th.Start();
        }

        void StartUninstall()
        {
            if (busy) return;
            busy = true;
            var del = deleteData != null && deleteData.Value;
            actual = 0;
            art.SealTarget = 0;
            Go(Page.Removing);
            var started = clock.Elapsed.TotalSeconds;
            var target = dir;
            var th = new Thread(() =>
            {
                Exception fail = null;
                try { Installer.Uninstall(target, del, Report); }
                catch (Exception e) { fail = e; }
                Dispatcher.BeginInvoke(new Action(() => Finished(fail, Page.Removed, started)));
            }) { IsBackground = true };
            th.Start();
        }

        /// Lets the stroke finish before moving on.
        void Finished(Exception fail, Page next, double started)
        {
            if (fail != null)
            {
                busy = false;
                error = fail.Message;
                Go(Page.Failed);
                return;
            }
            actual = 1;
            var wait = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(50) };
            wait.Tick += (s, e) =>
            {
                var target = uninstall ? 0.0 : 1.0;
                if (Math.Abs(art.Drawn - target) > .002 || clock.Elapsed.TotalSeconds - started < 1.2) return;
                wait.Stop();
                busy = false;
                if (!uninstall) art.SealTarget = 1;
                Go(next);
                if (AutoUpdate && next == Page.Done)
                {
                    // Let the seal land, then hand back to Ink.
                    var close = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(900) };
                    close.Tick += (s2, e2) => { close.Stop(); Finish(); };
                    close.Start();
                }
            };
            wait.Start();
        }

        void Finish()
        {
            if (openNow != null && openNow.Value) Installer.Launch(dir);
            Close();
        }

        // -------------------------------------------------------------- pictures (for testing)

        void Snapshot(string file)
        {
            string pageName, prog;
            Program.Args.TryGetValue("page", out pageName);
            Program.Args.TryGetValue("progress", out prog);
            double pr;
            if (!double.TryParse(prog, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out pr)) pr = .62;
            WindowStartupLocation = WindowStartupLocation.Manual;
            Left = -4000; Top = 0;
            ShowInTaskbar = false;
            Loaded += (s, e) =>
            {
                art.IntroClock = -1;
                switch ((pageName ?? "").ToLowerInvariant())
                {
                    case "installing":
                    case "removing":
                        Go(uninstall ? Page.Removing : Page.Installing);
                        art.Seal = art.SealTarget = 0;
                        Report(pr, @"data\flutter_assets\assets\fonts\Geist.ttf");
                        art.Drawn = uninstall ? 1 - pr : pr;
                        break;
                    case "done": art.Drawn = 1; art.Seal = art.SealTarget = 1; Go(Page.Done); break;
                    case "failed": error = "Access to the path 'C:\\Program Files\\Ink\\ink.exe' is denied."; art.Drawn = 1; Go(Page.Failed); break;
                    case "removed": art.Drawn = 0; art.Seal = art.SealTarget = 0; Go(Page.Removed); break;
                    default: art.Drawn = 1; art.Seal = art.SealTarget = 1; break;
                }
                var t = new DispatcherTimer { Interval = TimeSpan.FromMilliseconds(700) };
                t.Tick += (a, b) =>
                {
                    t.Stop();
                    if (page == Page.Installing || page == Page.Removing) { art.Drawn = uninstall ? 1 - pr : pr; }
                    art.InvalidateVisual();
                    SavePicture(file);
                    busy = false;
                    Close();
                };
                t.Start();
            };
        }

        void SavePicture(string file)
        {
            UpdateLayout();
            var dpi = VisualTreeHelper.GetDpi(this);
            double w = root.ActualWidth + 32, h = root.ActualHeight + 32;
            var rtb = new RenderTargetBitmap((int)(w * dpi.DpiScaleX), (int)(h * dpi.DpiScaleY), dpi.PixelsPerInchX, dpi.PixelsPerInchY, PixelFormats.Pbgra32);
            var dv = new DrawingVisual();
            using (var dc = dv.RenderOpen())
            {
                dc.DrawRectangle(new SolidColorBrush(Color.FromRgb(0x5A, 0x60, 0x68)), null, new Rect(0, 0, w, h));
                dc.DrawRectangle(new VisualBrush(root), null, new Rect(0, 0, w, h));
            }
            rtb.Render(dv);
            var enc = new PngBitmapEncoder();
            enc.Frames.Add(BitmapFrame.Create(rtb));
            using (var f = File.Create(file)) enc.Save(f);
        }
    }
}
