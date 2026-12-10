// Luna desktop pet for Windows (WPF, C# 5, .NET Framework 4.x).
// Build with build.bat, which uses the C# compiler that ships with Windows.
// Reads the same runtime.json, behavior.json and sprite sheets as the macOS app.

using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Forms = System.Windows.Forms;
using Drawing = System.Drawing;

namespace LunaDeskmeow
{
    // ------------------------------------------------------------------ JSON

    static class Json
    {
        public static object Parse(string text)
        {
            int i = 0;
            object value = ReadValue(text, ref i);
            return value;
        }

        static void Skip(string s, ref int i)
        {
            while (i < s.Length && char.IsWhiteSpace(s[i])) i++;
        }

        static object ReadValue(string s, ref int i)
        {
            Skip(s, ref i);
            char c = s[i];
            if (c == '{')
            {
                var obj = new Dictionary<string, object>();
                i++;
                Skip(s, ref i);
                if (s[i] == '}') { i++; return obj; }
                while (true)
                {
                    Skip(s, ref i);
                    string key = ReadString(s, ref i);
                    Skip(s, ref i);
                    i++; // ':'
                    obj[key] = ReadValue(s, ref i);
                    Skip(s, ref i);
                    if (s[i] == ',') { i++; continue; }
                    i++; // '}'
                    return obj;
                }
            }
            if (c == '[')
            {
                var list = new List<object>();
                i++;
                Skip(s, ref i);
                if (s[i] == ']') { i++; return list; }
                while (true)
                {
                    list.Add(ReadValue(s, ref i));
                    Skip(s, ref i);
                    if (s[i] == ',') { i++; continue; }
                    i++; // ']'
                    return list;
                }
            }
            if (c == '"') return ReadString(s, ref i);
            if (s.Substring(i).StartsWith("true")) { i += 4; return true; }
            if (s.Substring(i).StartsWith("false")) { i += 5; return false; }
            if (s.Substring(i).StartsWith("null")) { i += 4; return null; }
            int start = i;
            while (i < s.Length && "+-0123456789.eE".IndexOf(s[i]) >= 0) i++;
            return double.Parse(s.Substring(start, i - start), CultureInfo.InvariantCulture);
        }

        static string ReadString(string s, ref int i)
        {
            var sb = new StringBuilder();
            i++; // opening quote
            while (s[i] != '"')
            {
                if (s[i] == '\\')
                {
                    i++;
                    char e = s[i];
                    if (e == 'n') sb.Append('\n');
                    else if (e == 't') sb.Append('\t');
                    else if (e == 'u') { sb.Append((char)Convert.ToInt32(s.Substring(i + 1, 4), 16)); i += 4; }
                    else sb.Append(e);
                }
                else sb.Append(s[i]);
                i++;
            }
            i++;
            return sb.ToString();
        }

        public static Dictionary<string, object> Obj(object o) { return o as Dictionary<string, object>; }
        public static List<object> Arr(object o) { return o as List<object>; }
        public static double Num(object o) { return Convert.ToDouble(o, CultureInfo.InvariantCulture); }

        public static double Get(Dictionary<string, object> d, string key, double fallback)
        {
            object v;
            return d != null && d.TryGetValue(key, out v) && v is double ? (double)v : fallback;
        }

        public static bool GetBool(Dictionary<string, object> d, string key, bool fallback)
        {
            object v;
            return d != null && d.TryGetValue(key, out v) && v is bool ? (bool)v : fallback;
        }

        public static double[] GetRange(Dictionary<string, object> d, string key, double low, double high)
        {
            object v;
            if (d != null && d.TryGetValue(key, out v) && v is List<object> && ((List<object>)v).Count == 2)
            {
                var l = (List<object>)v;
                return new double[] { Num(l[0]), Num(l[1]) };
            }
            return new double[] { low, high };
        }
    }

    // ------------------------------------------------------------------ Sprites

    class Clip
    {
        public string Id;
        public List<BitmapSource> Frames = new List<BitmapSource>();
        public List<double> Durations = new List<double>();
        public bool Loop;
        public double Duration { get { return Durations.Sum(); } }

        public int IndexAt(double t)
        {
            double total = Duration;
            if (Loop || t >= total) t = total > 0 ? t % total : 0;
            if (!Loop && t < 0) t = 0;
            double end = 0;
            for (int i = 0; i < Durations.Count; i++)
            {
                end += Durations[i];
                if (t < end) return i;
            }
            return Frames.Count - 1;
        }

        public BitmapSource FrameAt(double t) { return Frames[IndexAt(t)]; }
    }

    class Library
    {
        public double CanvasW, CanvasH, AnchorX, AnchorY, ReferenceHeight;
        public Dictionary<string, Clip> Clips = new Dictionary<string, Clip>();
        public int IdleNeutral;
        public List<int> IdleBlink = new List<int>();
        public double BlinkMin = 6, BlinkMax = 14;

        public bool Has(string id) { return Clips.ContainsKey(id); }

        public static Library Load(string dir)
        {
            var lib = new Library();
            var meta = Json.Obj(Json.Parse(File.ReadAllText(Path.Combine(dir, "runtime.json"))));
            var canvas = Json.Arr(meta["canvas_size"]);
            var anchor = Json.Arr(meta["anchor"]);
            lib.CanvasW = Json.Num(canvas[0]); lib.CanvasH = Json.Num(canvas[1]);
            lib.AnchorX = Json.Num(anchor[0]); lib.AnchorY = Json.Num(anchor[1]);
            var sheets = new Dictionary<string, BitmapSource>();
            foreach (var pair in Json.Obj(meta["animations"]))
            {
                var a = Json.Obj(pair.Value);
                string path = (string)a["path"];
                BitmapSource sheet;
                if (!sheets.TryGetValue(path, out sheet))
                {
                    var img = new BitmapImage();
                    img.BeginInit();
                    img.CacheOption = BitmapCacheOption.OnLoad;
                    img.UriSource = new Uri(Path.Combine(dir, path.Replace('/', Path.DirectorySeparatorChar)));
                    img.EndInit();
                    img.Freeze();
                    sheet = img;
                    sheets[path] = sheet;
                }
                var clip = new Clip();
                clip.Id = pair.Key;
                clip.Loop = (string)a["playback"] == "loop";
                foreach (var f in Json.Arr(a["frames"]))
                {
                    var fd = Json.Obj(f);
                    var r = Json.Arr(fd["rect"]);
                    int x0 = (int)Json.Num(r[0]), y0 = (int)Json.Num(r[1]);
                    int x1 = (int)Json.Num(r[2]), y1 = (int)Json.Num(r[3]);
                    var crop = new CroppedBitmap(sheet, new Int32Rect(x0, y0, x1 - x0, y1 - y0));
                    crop.Freeze();
                    clip.Frames.Add(crop);
                    clip.Durations.Add(Json.Num(fd["duration_ms"]) / 1000.0);
                }
                lib.Clips[pair.Key] = clip;
                if (pair.Key == "seated-idle" && a.ContainsKey("idle"))
                {
                    var idle = Json.Obj(a["idle"]);
                    lib.IdleNeutral = (int)Json.Num(idle["neutral_frame"]) - 1;
                    foreach (var b in Json.Arr(idle["blink_frames"])) lib.IdleBlink.Add((int)Json.Num(b) - 1);
                    if (lib.IdleBlink.Count > 0 && lib.IdleBlink[lib.IdleBlink.Count - 1] == lib.IdleNeutral)
                        lib.IdleBlink.RemoveAt(lib.IdleBlink.Count - 1);
                    var iv = Json.Arr(idle["blink_interval_ms"]);
                    lib.BlinkMin = Json.Num(iv[0]) / 1000.0; lib.BlinkMax = Json.Num(iv[1]) / 1000.0;
                }
            }
            if (!lib.Has("seated-idle") || !lib.Has("walk-right") || !lib.Has("walk-left"))
                throw new Exception("runtime.json needs seated-idle, walk-right and walk-left.");
            lib.ReferenceHeight = VisibleHeight(lib.Clips["seated-idle"].Frames[lib.IdleNeutral]);
            return lib;
        }

        static double VisibleHeight(BitmapSource frame)
        {
            var bgra = new FormatConvertedBitmap(frame, PixelFormats.Bgra32, null, 0);
            int w = bgra.PixelWidth, h = bgra.PixelHeight;
            var px = new byte[w * h * 4];
            bgra.CopyPixels(px, w * 4, 0);
            int first = -1, last = -1;
            for (int y = 0; y < h; y++)
            {
                for (int x = 0; x < w; x++)
                {
                    if (px[(y * w + x) * 4 + 3] != 0)
                    {
                        if (first < 0) first = y;
                        last = y;
                        break;
                    }
                }
            }
            return first < 0 ? h : last - first + 1;
        }
    }

    class Behavior
    {
        public double[] Seated, Sleep, Loaf;
        public double StretchAfterWake, YawnCooldown, WalkSpeed;
        public double WalkW, LoafW, SleepW, YawnW;
        public bool StartAsleep, Explore;
        public string Name = "Luna";

        public static Behavior Load(string dir)
        {
            var b = new Behavior();
            string path = Path.Combine(dir, "behavior.json");
            var d = File.Exists(path) ? Json.Obj(Json.Parse(File.ReadAllText(path))) : new Dictionary<string, object>();
            b.Seated = Json.GetRange(d, "seatedSeconds", 20, 90);
            b.Sleep = Json.GetRange(d, "sleepSeconds", 60, 300);
            b.Loaf = Json.GetRange(d, "loafSeconds", 60, 240);
            b.StretchAfterWake = Json.Get(d, "stretchAfterWakeChance", 0.6);
            b.YawnCooldown = Json.Get(d, "yawnCooldownSeconds", 240);
            b.WalkSpeed = Json.Get(d, "walkSourcePixelsPerSecond", 180);
            b.WalkW = Json.Get(d, "seatedNextWalkWeight", Json.Get(d, "walkWeight", 50));
            b.LoafW = Json.Get(d, "seatedNextLoafWeight", 0);
            b.SleepW = Json.Get(d, "seatedNextSleepWeight", Json.Get(d, "sleepWeight", 40));
            b.YawnW = Json.Get(d, "yawnWeight", 10);
            b.StartAsleep = Json.GetBool(d, "startAsleep", false);
            b.Explore = Json.GetBool(d, "exploreWindows", false);
            object name;
            if (d.TryGetValue("name", out name) && name is string) b.Name = (string)name;
            return b;
        }
    }

    // ------------------------------------------------------------------ Windows API

    static class Native
    {
        public delegate bool EnumProc(IntPtr hWnd, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        public struct RECT { public int Left, Top, Right, Bottom; }

        [StructLayout(LayoutKind.Sequential)]
        public struct POINT { public int X, Y; }

        [StructLayout(LayoutKind.Sequential)]
        public struct LASTINPUTINFO { public uint cbSize; public uint dwTime; }

        [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc proc, IntPtr lParam);
        [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern bool IsWindow(IntPtr hWnd);
        [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr hWnd, out RECT rect);
        [DllImport("user32.dll")] public static extern int GetWindowTextLength(IntPtr hWnd);
        [DllImport("user32.dll", CharSet = CharSet.Unicode)]
        public static extern int GetClassName(IntPtr hWnd, StringBuilder name, int max);
        [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
        [DllImport("user32.dll")] public static extern bool GetCursorPos(out POINT p);
        [DllImport("user32.dll")] public static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
        [DllImport("user32.dll")] public static extern int GetWindowLong(IntPtr hWnd, int index);
        [DllImport("user32.dll")] public static extern int SetWindowLong(IntPtr hWnd, int index, int value);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hWnd, int attr, out RECT value, int size);
        [DllImport("dwmapi.dll")] public static extern int DwmGetWindowAttribute(IntPtr hWnd, int attr, out int value, int size);

        public const int GWL_EXSTYLE = -20;
        public const int WS_EX_TOOLWINDOW = 0x80;
        public const int WS_EX_NOACTIVATE = 0x08000000;
        public const int DWMWA_EXTENDED_FRAME_BOUNDS = 9;
        public const int DWMWA_CLOAKED = 14;

        public static double SecondsSinceInput()
        {
            var info = new LASTINPUTINFO();
            info.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
            if (!GetLastInputInfo(ref info)) return 999;
            return unchecked((uint)Environment.TickCount - info.dwTime) / 1000.0;
        }
    }

    /// A normal application window, in WPF units (y grows downward).
    class DeskWindow
    {
        public IntPtr Handle;
        public Rect Bounds;
    }

    static class WindowScanner
    {
        /// Visible app windows, front to back.
        public static List<DeskWindow> Windows(IntPtr own, double scale)
        {
            var list = new List<DeskWindow>();
            Native.EnumWindows(delegate (IntPtr h, IntPtr p)
            {
                if (h == own || !Native.IsWindowVisible(h) || Native.IsIconic(h)) return true;
                int cloaked;
                if (Native.DwmGetWindowAttribute(h, Native.DWMWA_CLOAKED, out cloaked, 4) == 0 && cloaked != 0) return true;
                if ((Native.GetWindowLong(h, Native.GWL_EXSTYLE) & Native.WS_EX_TOOLWINDOW) != 0) return true;
                if (Native.GetWindowTextLength(h) == 0) return true;
                var cls = new StringBuilder(64);
                Native.GetClassName(h, cls, 64);
                string name = cls.ToString();
                if (name == "Shell_TrayWnd" || name == "Progman" || name == "WorkerW") return true;
                Native.RECT r;
                if (Native.DwmGetWindowAttribute(h, Native.DWMWA_EXTENDED_FRAME_BOUNDS, out r, Marshal.SizeOf(typeof(Native.RECT))) != 0)
                    Native.GetWindowRect(h, out r);
                var rect = new Rect(r.Left / scale, r.Top / scale, (r.Right - r.Left) / scale, (r.Bottom - r.Top) / scale);
                if (rect.Width < 200 || rect.Height < 120) return true;
                var w = new DeskWindow();
                w.Handle = h;
                w.Bounds = rect;
                list.Add(w);
                return true;
            }, IntPtr.Zero);
            return list;
        }

        public static bool TopVisible(DeskWindow window, double x, List<DeskWindow> windows)
        {
            var point = new Point(x, window.Bounds.Top + 2);
            foreach (var other in windows)
            {
                if (other.Handle == window.Handle) return true;
                if (other.Bounds.Contains(point)) return false;
            }
            return true;
        }
    }

    // ------------------------------------------------------------------ Settings

    class Settings
    {
        static string Folder { get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "DeskPet", App.SafeName); } }
        static string FilePath { get { return Path.Combine(Folder, "settings.txt"); } }
        public int Height = 96;
        public bool Paused;

        public static Settings Load()
        {
            var s = new Settings();
            try
            {
                foreach (var line in File.ReadAllLines(FilePath))
                {
                    var parts = line.Split('=');
                    if (parts.Length != 2) continue;
                    if (parts[0] == "height") s.Height = int.Parse(parts[1]);
                }
            }
            catch (Exception) { }
            if (s.Height != 64 && s.Height != 96 && s.Height != 128) s.Height = 96;
            return s;
        }

        public void Save()
        {
            try
            {
                Directory.CreateDirectory(Folder);
                File.WriteAllText(FilePath, "height=" + Height + "\n");
            }
            catch (Exception) { }
        }
    }

    // ------------------------------------------------------------------ The pet

    enum Rest { Seated, Loaf, Sleep, Busy }

    class Flight
    {
        public bool IsJump;
        public Point Start, End;
        public double Began, Length;
        public string Facing;
        public DeskWindow Landing; // null means the floor

        public double Progress(double now) { return Math.Max(0, Math.Min(1, (now - Began) / Length)); }

        public Point Position(double now)
        {
            double t = Progress(now);
            double x = Start.X + (End.X - Start.X) * t;
            if (!IsJump) return new Point(x, Start.Y + (End.Y - Start.Y) * t * t);
            double arc = Math.Max(40, Math.Abs(End.Y - Start.Y) * 0.35);
            return new Point(x, Start.Y + (End.Y - Start.Y) * t - 4 * arc * t * (1 - t));
        }
    }

    class PetWindow : Window
    {
        readonly Library lib;
        readonly Behavior beh;
        readonly Settings settings;
        readonly Image image = new Image();
        readonly Random rnd = new Random();
        readonly DispatcherTimer timer = new DispatcherTimer();
        readonly System.Diagnostics.Stopwatch clock = System.Diagnostics.Stopwatch.StartNew();
        IntPtr handle;
        double dpi = 1;

        // Where she is.
        double x;                       // feet x, WPF units
        DeskWindow perch;               // null = the floor
        string facing = "right";
        Rest rest = Rest.Seated;

        // What she is doing.
        string clipId = "seated-idle";
        double clipStart;
        double holdUntil;               // for looping holds
        bool holding;
        Action then;
        double walkTarget = double.NaN;
        Action afterWalk;
        Flight flight;
        double nextBlink;

        // Mouse and interaction.
        bool pressed, dragging;
        Point pressPoint, grabOffset;
        Point lastMouse;
        double mouseStillSince, hoverSince = -1, strokeDistance, strokeWindowStart;
        List<double> strokes = new List<double>();
        double trickCooldown, chaseCooldown, nextIdleTrick, nextExplore, lastYawn = -999;
        double attentionCooldown, typingSince = -1, coveredSince = -1, lastPerchCheck;
        DeskWindow pendingJumpWindow;
        bool attentionAfterLanding;

        Forms.NotifyIcon tray;

        double Now { get { return clock.Elapsed.TotalSeconds; } }
        double Scale { get { return settings.Height / lib.ReferenceHeight; } }
        double Rand(double a, double b) { return a + rnd.NextDouble() * (b - a); }
        double Rand(double[] r) { return Rand(r[0], r[1]); }

        public PetWindow(Library lib, Behavior beh, Settings settings)
        {
            this.lib = lib;
            this.beh = beh;
            this.settings = settings;
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
            Topmost = true;
            ShowInTaskbar = false;
            ResizeMode = ResizeMode.NoResize;
            ShowActivated = false;
            Title = beh.Name;
            RenderOptions.SetBitmapScalingMode(image, BitmapScalingMode.NearestNeighbor);
            image.Stretch = Stretch.Fill;
            Content = image;

            MouseLeftButtonDown += OnDown;
            MouseMove += OnMove;
            MouseLeftButtonUp += OnUp;
            SourceInitialized += delegate
            {
                handle = new WindowInteropHelper(this).Handle;
                int ex = Native.GetWindowLong(handle, Native.GWL_EXSTYLE);
                Native.SetWindowLong(handle, Native.GWL_EXSTYLE, ex | Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE);
                var source = PresentationSource.FromVisual(this);
                if (source != null && source.CompositionTarget != null) dpi = source.CompositionTarget.TransformToDevice.M11;
            };

            x = (SystemParameters.WorkArea.Left + SystemParameters.WorkArea.Right) / 2;
            nextIdleTrick = 45; nextExplore = 20; attentionCooldown = 60;
            if (beh.StartAsleep && lib.Has("sleeping-idle")) Hold(Rest.Sleep, "sleeping-idle", Rand(beh.Sleep), WakeUp);
            else Seated();

            timer.Interval = TimeSpan.FromMilliseconds(33);
            timer.Tick += delegate { Tick(); };
            timer.Start();
            SetupTray();
        }

        // ---------------------------------------------------------- geometry

        double Ground
        {
            get { return perch != null ? perch.Bounds.Top + 1 : SystemParameters.WorkArea.Bottom; }
        }

        double MinX { get { return (perch != null ? Math.Max(perch.Bounds.Left, SystemParameters.WorkArea.Left) : SystemParameters.WorkArea.Left) + lib.AnchorX * Scale * 0.5; } }
        double MaxX { get { return (perch != null ? Math.Min(perch.Bounds.Right, SystemParameters.WorkArea.Right) : SystemParameters.WorkArea.Right) - lib.AnchorX * Scale * 0.5; } }
        double Clamp(double v) { return MinX <= MaxX ? Math.Max(MinX, Math.Min(MaxX, v)) : (MinX + MaxX) / 2; }

        void Place(Point feet, BitmapSource frame)
        {
            double w = lib.CanvasW * Scale, h = lib.CanvasH * Scale;
            Width = w; Height = h;
            Left = Math.Round(feet.X - lib.AnchorX * Scale);
            Top = Math.Round(feet.Y - lib.AnchorY * Scale);
            if (image.Source != frame) image.Source = frame;
        }

        // ---------------------------------------------------------- activities

        void PlayClip(string id, Rest pose, Action next)
        {
            if (!lib.Has(id)) { next(); return; }
            rest = pose;
            clipId = id;
            clipStart = Now;
            holding = false;
            walkTarget = double.NaN;
            then = next;
        }

        void PlayLoops(string id, int loops, Action next)
        {
            if (!lib.Has(id)) { next(); return; }
            Hold(Rest.Busy, id, lib.Clips[id].Duration * loops, next);
        }

        void Hold(Rest pose, string id, double seconds, Action next)
        {
            rest = pose;
            clipId = id;
            clipStart = Now;
            holding = true;
            holdUntil = Now + seconds;
            walkTarget = double.NaN;
            then = next;
            if (id == "seated-idle") nextBlink = Now + Rand(lib.BlinkMin, lib.BlinkMax);
        }

        void Seated()
        {
            Hold(Rest.Seated, "seated-idle", Rand(beh.Seated), Decide);
        }

        void WalkTo(double target, Action next)
        {
            target = Clamp(target);
            if (Math.Abs(target - x) < 4) { next(); return; }
            facing = target > x ? "right" : "left";
            rest = Rest.Busy;
            clipId = "walk-" + facing;
            clipStart = Now;
            holding = false;
            walkTarget = target;
            afterWalk = next;
            then = null;
        }

        void WakeUp()
        {
            PlayClip("wake-up", Rest.Busy, delegate
            {
                if (rnd.NextDouble() < beh.StretchAfterWake && lib.Has("stretch")) PlayClip("stretch", Rest.Busy, Seated);
                else Seated();
            });
        }

        void Decide()
        {
            double now = Now;
            if (beh.Explore && TryExplore(now)) return;
            if (TryAttention(now)) return;
            if (TryIdleTrick(now)) return;
            bool loaf = lib.Has("loaf-idle") && lib.Has("seated-to-loaf") && lib.Has("loaf-to-seated");
            bool sleep = lib.Has("sleeping-idle") && lib.Has("lie-down") && lib.Has("wake-up");
            bool yawn = lib.Has("yawn") && now - lastYawn > beh.YawnCooldown;
            double walkW = beh.WalkW, loafW = loaf ? beh.LoafW : 0, sleepW = sleep ? beh.SleepW : 0, yawnW = yawn ? beh.YawnW : 0;
            double total = walkW + loafW + sleepW + yawnW;
            double roll = rnd.NextDouble() * Math.Max(total, 0.0001);
            if (roll < walkW || total <= 0)
            {
                double distance = Rand(120, 520) * (rnd.Next(2) == 0 ? -1 : 1);
                WalkTo(x + distance, Seated);
            }
            else if (roll < walkW + loafW)
            {
                PlayClip("seated-to-loaf", Rest.Busy, delegate
                {
                    Hold(Rest.Loaf, "loaf-idle", Rand(beh.Loaf), delegate { PlayClip("loaf-to-seated", Rest.Busy, Seated); });
                });
            }
            else if (roll < walkW + loafW + sleepW)
            {
                PlayClip("lie-down", Rest.Busy, delegate { Hold(Rest.Sleep, "sleeping-idle", Rand(beh.Sleep), WakeUp); });
            }
            else
            {
                lastYawn = now;
                PlayClip("yawn", Rest.Busy, Seated);
            }
        }

        // ---------------------------------------------------------- frame loop

        void Tick()
        {
            double now = Now;
            var mouse = MousePoint();
            double moved = (mouse - lastMouse).Length;
            lastMouse = mouse;
            if (moved > 1.5) mouseStillSince = now;

            if (dragging)
            {
                Place(new Point(mouse.X - grabOffset.X + lib.AnchorX * Scale, mouse.Y - grabOffset.Y + lib.AnchorY * Scale), HeldFrame(now));
                return;
            }
            if (settings.Paused) return;

            if (flight != null)
            {
                var p = flight.Position(now);
                Place(p, FlightFrame(flight, now));
                if (flight.Progress(now) >= 1) Land();
                return;
            }

            if (perch != null && now - lastPerchCheck > 0.1) { lastPerchCheck = now; CheckPerch(now); if (flight != null) return; }

            BitmapSource frame;
            if (!double.IsNaN(walkTarget))
            {
                double step = beh.WalkSpeed * Scale * 0.033;
                double dir = walkTarget > x ? 1 : -1;
                x += dir * Math.Min(step, Math.Abs(walkTarget - x));
                x = Clamp(x);
                frame = lib.Clips[clipId].FrameAt(now - clipStart);
                if (Math.Abs(walkTarget - x) < 0.5 || x <= MinX || x >= MaxX)
                {
                    walkTarget = double.NaN;
                    var next = afterWalk;
                    afterWalk = null;
                    if (next != null) next(); else Seated();
                    return;
                }
            }
            else if (clipId == "seated-idle" && holding)
            {
                var seated = lib.Clips["seated-idle"];
                frame = seated.Frames[lib.IdleNeutral];
                if (now >= nextBlink && lib.IdleBlink.Count > 0)
                {
                    double t = now - nextBlink, end = 0;
                    bool blinking = false;
                    foreach (int i in lib.IdleBlink)
                    {
                        end += seated.Durations[i];
                        if (t < end) { frame = seated.Frames[i]; blinking = true; break; }
                    }
                    if (!blinking) nextBlink = now + Rand(lib.BlinkMin, lib.BlinkMax);
                }
            }
            else
            {
                frame = lib.Clips[clipId].FrameAt(now - clipStart);
            }
            Place(new Point(x, Ground), frame);

            WatchMouse(now, mouse, moved);

            bool done = holding ? now >= holdUntil : now - clipStart >= lib.Clips[clipId].Duration;
            if (double.IsNaN(walkTarget) && done && then != null)
            {
                var next = then;
                then = null;
                next();
            }
        }

        BitmapSource HeldFrame(double now)
        {
            Clip held;
            if (lib.Clips.TryGetValue("held", out held)) return held.Frames[held.IndexAt(now % held.Duration)];
            return lib.Clips["seated-idle"].Frames[lib.IdleNeutral];
        }

        BitmapSource FlightFrame(Flight f, double now)
        {
            Clip jump;
            if (f.IsJump && lib.Clips.TryGetValue("jump-" + f.Facing, out jump))
                return jump.Frames[Math.Min(jump.Frames.Count - 1, (int)(f.Progress(now) * jump.Frames.Count))];
            if (!f.IsJump && lib.Has("held")) return HeldFrame(now);
            var walk = lib.Clips["walk-" + f.Facing];
            return walk.Frames[Math.Min(2, walk.Frames.Count - 1)];
        }

        Point MousePoint()
        {
            Native.POINT p;
            Native.GetCursorPos(out p);
            return new Point(p.X / dpi, p.Y / dpi);
        }

        // ---------------------------------------------------------- jumping and falling

        void Begin(Flight f)
        {
            flight = f;
            pendingJumpWindow = null;
            then = null;
            walkTarget = double.NaN;
        }

        Flight MakeFlight(bool jump, Point start, Point end, DeskWindow landing)
        {
            var f = new Flight();
            f.IsJump = jump;
            f.Start = start;
            f.End = end;
            f.Began = Now;
            f.Facing = end.X >= start.X ? "right" : "left";
            if (Math.Abs(end.X - start.X) < 2) f.Facing = facing;
            f.Landing = landing;
            double h = Math.Abs(end.Y - start.Y);
            f.Length = jump ? Math.Min(0.9, 0.38 + h / 2200) : Math.Max(0.12, Math.Sqrt(2 * Math.Max(0, end.Y - start.Y) / 2600));
            return f;
        }

        void Land()
        {
            var f = flight;
            flight = null;
            perch = f.Landing;
            coveredSince = -1;
            facing = f.Facing;
            x = Clamp(f.End.X);
            nextExplore = Now + ExploreDelay();
            if (attentionAfterLanding)
            {
                attentionAfterLanding = false;
                PlayLoops("cheek-rub", 2, Seated);
            }
            else Seated();
        }

        void LeaveWindow(bool jump)
        {
            var start = new Point(x, Ground);
            perch = null;
            double target = Clamp(x + (jump ? (facing == "right" ? 90 : -90) : 0));
            Begin(MakeFlight(jump, start, new Point(target, SystemParameters.WorkArea.Bottom), null));
        }

        void CheckPerch(double now)
        {
            var windows = WindowScanner.Windows(handle, dpi);
            var current = windows.FirstOrDefault(w => w.Handle == perch.Handle);
            if (current == null || !Native.IsWindow(perch.Handle)) { LeaveWindow(false); return; }
            if (WindowScanner.TopVisible(current, x, windows)) coveredSince = -1;
            else
            {
                if (coveredSince < 0) coveredSince = now;
                if (now - coveredSince > 1.2) { LeaveWindow(true); return; }
            }
            double dx = current.Bounds.Left - perch.Bounds.Left;
            if (Math.Abs(dx) > 0.01) { x += dx; if (!double.IsNaN(walkTarget)) walkTarget += dx; }
            perch = current;
        }

        bool HasRoom(DeskWindow w) { return w.Bounds.Top - SystemParameters.WorkArea.Top >= 24; }

        double ExploreDelay() { return Rand(25, 70); }

        bool TryExplore(double now)
        {
            if (now < nextExplore) return false;
            nextExplore = now + ExploreDelay();
            if (perch != null)
            {
                if (rnd.NextDouble() < 0.4) { LeaveWindow(true); return true; }
                return false;
            }
            if (rnd.NextDouble() >= 0.6) return false;
            var windows = WindowScanner.Windows(handle, dpi);
            var fg = Native.GetForegroundWindow();
            var window = windows.FirstOrDefault(w => w.Handle == fg) ?? windows.FirstOrDefault();
            if (window == null || !HasRoom(window) || window.Bounds.Top > Ground - 60) return false;
            return JumpOnto(window, x + Rand(-150, 150), windows);
        }

        bool JumpOnto(DeskWindow window, double wanted, List<DeskWindow> windows)
        {
            double inset = lib.CanvasW * Scale * 0.3;
            double low = Math.Max(window.Bounds.Left + inset, MinX), high = Math.Min(window.Bounds.Right - inset, MaxX);
            if (low >= high) return false;
            double target = Math.Max(low, Math.Min(high, wanted));
            if (!WindowScanner.TopVisible(window, target, windows)) return false;
            pendingJumpWindow = window;
            WalkTo(target, delegate
            {
                var now = WindowScanner.Windows(handle, dpi);
                var w = now.FirstOrDefault(v => v.Handle == window.Handle);
                if (w == null || !WindowScanner.TopVisible(w, x, now) || !HasRoom(w)) { attentionAfterLanding = false; Seated(); return; }
                double dir = facing == "right" ? 1 : -1;
                Begin(MakeFlight(true, new Point(x, Ground), new Point(x + dir * 24, w.Bounds.Top + 1), w));
            });
            return true;
        }

        // ---------------------------------------------------------- tricks and attention

        bool TryIdleTrick(double now)
        {
            if (now < nextIdleTrick) return false;
            nextIdleTrick = now + Rand(50, 130);
            double roll = rnd.NextDouble();
            if (roll < 0.5 && lib.Has("groom")) { PlayClip("groom", Rest.Busy, Seated); return true; }
            if (roll < 0.8 && lib.Has("knead-" + facing)) { PlayLoops("knead-" + facing, 4, Seated); return true; }
            if (lib.Has("slow-blink")) { PlayClip("slow-blink", Rest.Busy, Seated); return true; }
            return false;
        }

        bool TryAttention(double now)
        {
            if (typingSince < 0 || now - typingSince < 45 || now < attentionCooldown || !lib.Has("cheek-rub")) return false;
            attentionCooldown = now + Rand(240, 480);
            var mouse = MousePoint();
            var windows = WindowScanner.Windows(handle, dpi);
            var fg = Native.GetForegroundWindow();
            var window = windows.FirstOrDefault(w => w.Handle == fg);
            if (window == null || !HasRoom(window)) { PlayClip("cheek-rub", Rest.Busy, Seated); return true; }
            if (perch != null && perch.Handle == window.Handle)
            {
                WalkTo(mouse.X, delegate { PlayLoops("cheek-rub", 2, Seated); });
                return true;
            }
            if (perch != null) return false;
            attentionAfterLanding = true;
            if (JumpOnto(window, mouse.X, windows)) return true;
            attentionAfterLanding = false;
            return false;
        }

        bool IsSeatedIdle { get { return rest == Rest.Seated && clipId == "seated-idle" && flight == null && double.IsNaN(walkTarget); } }

        void WatchMouse(double now, Point mouse, double moved)
        {
            // Typing: keyboard/mouse input recently, but the pointer itself is still.
            double sinceInput = Native.SecondsSinceInput();
            if (sinceInput < 3 && now - mouseStillSince > 3) { if (typingSince < 0) typingSince = now; }
            else if (sinceInput >= 4 || now - mouseStillSince < 1) typingSince = -1;

            if (IsMouseOver)
            {
                if (hoverSince < 0) { hoverSince = now; strokeDistance = 0; strokeWindowStart = now; }
                if (now - strokeWindowStart > 1.2) { strokeDistance = 0; strokeWindowStart = now; }
                strokeDistance += moved;
                if (!IsSeatedIdle || now < trickCooldown) return;
                if (strokeDistance > 160)
                {
                    strokeDistance = 0;
                    strokes.RemoveAll(t => now - t > 25);
                    strokes.Add(now);
                    trickCooldown = now + 3;
                    if (strokes.Count >= 3 && rnd.NextDouble() < 0.6 && BellyUp()) strokes.Clear();
                    else PlayClip("cheek-rub", Rest.Busy, Seated);
                }
                else if (hoverSince >= 0 && now - hoverSince > 1.6 && now - mouseStillSince > 1.2 && lib.Has("slow-blink"))
                {
                    hoverSince = now + 30;
                    trickCooldown = now + 3;
                    PlayClip("slow-blink", Rest.Busy, Seated);
                }
                return;
            }
            hoverSince = -1;

            // Chasing the pointer when it rests near her ground line.
            if (!IsSeatedIdle || now < chaseCooldown || now - mouseStillSince < 0.5 || now - mouseStillSince > 4 || !lib.Has("hunt-right")) return;
            double dx = mouse.X - x;
            if (Math.Abs(mouse.Y - Ground) > 45 || Math.Abs(dx) < 70 || Math.Abs(dx) > 380 || mouse.X < MinX || mouse.X > MaxX) return;
            chaseCooldown = now + 40;
            facing = dx > 0 ? "right" : "left";
            double targetX = mouse.X;
            PlayLoops("hunt-" + facing, 3, delegate
            {
                Begin(MakeFlight(true, new Point(x, Ground), new Point(Clamp(targetX), Ground), perch));
            });
        }

        bool BellyUp()
        {
            if (!lib.Has("belly-up-right") || !lib.Has("roll-onto-back") || !lib.Has("roll-off-back")) return false;
            PlayClip("roll-onto-back", Rest.Busy, delegate
            {
                PlayLoops("belly-up-right", 4, delegate { PlayClip("roll-off-back", Rest.Busy, Seated); });
            });
            return true;
        }

        // ---------------------------------------------------------- clicking and carrying

        void OnDown(object sender, MouseButtonEventArgs e)
        {
            pressed = true;
            dragging = false;
            pressPoint = MousePoint();
            grabOffset = new Point(pressPoint.X - Left, pressPoint.Y - Top);
            CaptureMouse();
        }

        void OnMove(object sender, MouseEventArgs e)
        {
            if (!pressed || dragging) return;
            var p = MousePoint();
            if ((p - pressPoint).Length >= 4)
            {
                dragging = true;
                flight = null;
                then = null;
                walkTarget = double.NaN;
                pendingJumpWindow = null;
                attentionAfterLanding = false;
            }
        }

        void OnUp(object sender, MouseButtonEventArgs e)
        {
            if (!pressed) return;
            pressed = false;
            ReleaseMouseCapture();
            if (dragging)
            {
                dragging = false;
                Drop();
                return;
            }
            Clicked();
        }

        void Clicked()
        {
            if (flight != null) return;
            pendingJumpWindow = null;
            attentionAfterLanding = false;
            if (rest == Rest.Sleep) { WakeUp(); return; }
            if (rest == Rest.Loaf) { PlayClip("loaf-to-seated", Rest.Busy, Seated); return; }
            if (IsSeatedIdle && lib.Has("pet-reaction")) { PlayClip("pet-reaction", Rest.Busy, Seated); return; }
            Seated();
        }

        void Drop()
        {
            var mouse = MousePoint();
            var feet = new Point(mouse.X - grabOffset.X + lib.AnchorX * Scale, mouse.Y - grabOffset.Y + lib.AnchorY * Scale);
            perch = null;
            double fx = Clamp(feet.X);
            double floor = SystemParameters.WorkArea.Bottom;
            DeskWindow landing = null;
            double targetY = floor;
            double best = Math.Abs(feet.Y - floor);
            var windows = WindowScanner.Windows(handle, dpi);
            foreach (var w in windows)
            {
                if (fx < w.Bounds.Left + 10 || fx > w.Bounds.Right - 10) continue;
                if (w.Bounds.Top < feet.Y - settings.Height * 1.2 || !HasRoom(w)) continue;
                if (!WindowScanner.TopVisible(w, fx, windows)) continue;
                double distance = Math.Abs(feet.Y - w.Bounds.Top);
                if (distance < best) { best = distance; landing = w; targetY = w.Bounds.Top + 1; }
            }
            Begin(MakeFlight(targetY < feet.Y, new Point(fx, feet.Y), new Point(fx, targetY), landing));
        }

        // ---------------------------------------------------------- tray menu

        void SetupTray()
        {
            tray = new Forms.NotifyIcon();
            tray.Text = beh.Name;
            try
            {
                var bmp = new Drawing.Bitmap(Path.Combine(App.DataFolder, "icon.png"));
                tray.Icon = Drawing.Icon.FromHandle(bmp.GetHicon());
            }
            catch (Exception) { tray.Icon = Drawing.SystemIcons.Application; }
            var menu = new Forms.ContextMenuStrip();
            var pause = new Forms.ToolStripMenuItem("Pause");
            pause.Click += delegate { settings.Paused = !settings.Paused; pause.Checked = settings.Paused; };
            menu.Items.Add(pause);
            var hide = new Forms.ToolStripMenuItem("Hide");
            hide.Click += delegate { if (IsVisible) { Hide(); hide.Text = "Show"; } else { Show(); hide.Text = "Hide"; } };
            menu.Items.Add(hide);

            var size = new Forms.ToolStripMenuItem("Size");
            foreach (int h in new int[] { 64, 96, 128 })
            {
                int value = h;
                var item = new Forms.ToolStripMenuItem(h + " pt");
                item.Checked = settings.Height == h;
                item.Click += delegate
                {
                    settings.Height = value;
                    settings.Save();
                    foreach (Forms.ToolStripMenuItem other in size.DropDownItems) other.Checked = other == item;
                };
                size.DropDownItems.Add(item);
            }
            menu.Items.Add(size);

            var tricks = new Forms.ToolStripMenuItem("Tricks");
            AddTrick(tricks, "Sleep", delegate { PlayClip("lie-down", Rest.Busy, delegate { Hold(Rest.Sleep, "sleeping-idle", Rand(beh.Sleep), WakeUp); }); });
            AddTrick(tricks, "Loaf", delegate { PlayClip("seated-to-loaf", Rest.Busy, delegate { Hold(Rest.Loaf, "loaf-idle", Rand(beh.Loaf), delegate { PlayClip("loaf-to-seated", Rest.Busy, Seated); }); }); });
            AddTrick(tricks, "Stretch", delegate { PlayClip("stretch", Rest.Busy, Seated); });
            AddTrick(tricks, "Yawn", delegate { PlayClip("yawn", Rest.Busy, Seated); });
            AddTrick(tricks, "Groom", delegate { PlayClip("groom", Rest.Busy, Seated); });
            AddTrick(tricks, "Knead", delegate { PlayLoops("knead-" + facing, 4, Seated); });
            AddTrick(tricks, "Slow Blink", delegate { PlayClip("slow-blink", Rest.Busy, Seated); });
            AddTrick(tricks, "Cheek Rub", delegate { PlayLoops("cheek-rub", 2, Seated); });
            AddTrick(tricks, "Belly Up", delegate { if (!BellyUp()) Seated(); });
            menu.Items.Add(tricks);

            var startup = new Forms.ToolStripMenuItem("Start with Windows");
            startup.Checked = App.StartsWithWindows();
            startup.Click += delegate { App.SetStartWithWindows(!startup.Checked); startup.Checked = App.StartsWithWindows(); };
            menu.Items.Add(startup);
            menu.Items.Add(new Forms.ToolStripSeparator());
            var quit = new Forms.ToolStripMenuItem("Quit");
            quit.Click += delegate { tray.Visible = false; Application.Current.Shutdown(); };
            menu.Items.Add(quit);
            tray.ContextMenuStrip = menu;
            tray.Visible = true;
        }

        void AddTrick(Forms.ToolStripMenuItem parent, string title, Action action)
        {
            var item = new Forms.ToolStripMenuItem(title);
            item.Click += delegate
            {
                if (flight != null || dragging) return;
                pendingJumpWindow = null;
                attentionAfterLanding = false;
                action();
            };
            parent.DropDownItems.Add(item);
        }

        protected override void OnClosed(EventArgs e)
        {
            if (tray != null) tray.Visible = false;
            base.OnClosed(e);
        }
    }

    // ------------------------------------------------------------------ App

    static class App
    {
        public static string Folder { get { return AppDomain.CurrentDomain.BaseDirectory; } }

        /// The pet's files: a "pet" folder next to the exe, or "luna" for the original package.
        public static string DataFolder
        {
            get
            {
                string pet = Path.Combine(Folder, "pet");
                return Directory.Exists(pet) ? pet : Path.Combine(Folder, "luna");
            }
        }
        const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
        public static string PetName = "Luna";

        /// The pet's name with only letters and digits, for settings and the startup entry.
        public static string SafeName
        {
            get
            {
                var sb = new StringBuilder();
                foreach (char c in PetName) if (char.IsLetterOrDigit(c)) sb.Append(c);
                return sb.Length > 0 ? sb.ToString() : "Pet";
            }
        }

        static string StartupValue { get { return "DeskPet " + SafeName; } }

        public static bool StartsWithWindows()
        {
            using (var key = Microsoft.Win32.Registry.CurrentUser.OpenSubKey(RunKey))
                return key != null && key.GetValue(StartupValue) != null;
        }

        public static void SetStartWithWindows(bool on)
        {
            using (var key = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(RunKey))
            {
                if (on) key.SetValue(StartupValue, "\"" + System.Reflection.Assembly.GetExecutingAssembly().Location + "\"");
                else key.DeleteValue(StartupValue, false);
            }
        }

        [STAThread]
        static void Main()
        {
            var app = new Application();
            app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
            try
            {
                string dir = DataFolder;
                var lib = Library.Load(dir);
                var beh = Behavior.Load(dir);
                PetName = beh.Name;
                var pet = new PetWindow(lib, beh, Settings.Load());
                pet.Show();
                app.Run();
            }
            catch (Exception ex)
            {
                MessageBox.Show("The pet could not start:\n\n" + ex.Message, "Desk pet");
            }
        }
    }
}
