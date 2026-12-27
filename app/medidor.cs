#pragma warning disable
// Destrava - medidor na tela do jogo. Conta os quadros pelo proprio Windows (ETW). Nao entra no jogo, nao injeta nada e nao usa internet.
// Fica por cima da imagem como uma janela que nao recebe clique. So vive enquanto o jogo esta aberto.
using System; using System.Collections.Generic; using System.Diagnostics; using System.Drawing; using System.Drawing.Drawing2D; using System.Drawing.Imaging; using System.Drawing.Text;
using System.Globalization; using System.IO; using System.Reflection; using System.Runtime.InteropServices; using System.Text; using System.Threading; using System.Windows.Forms;

public static class Quadros {   // conta os quadros que o jogo entrega
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] static extern uint StartTraceW(out ulong h, string nome, IntPtr p);
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode)] static extern uint ControlTraceW(ulong h, string nome, IntPtr p, uint c);
  [DllImport("advapi32.dll")] static extern uint EnableTraceEx2(ulong h, ref Guid g, uint c, byte nivel, ulong q, ulong t, uint espera, IntPtr par);
  [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern ulong OpenTraceW(IntPtr l);
  [DllImport("advapi32.dll")] static extern uint ProcessTrace(ulong[] h, uint n, IntPtr a, IntPtr b);
  [DllImport("advapi32.dll")] static extern uint CloseTrace(ulong h);
  delegate void AoChegar(IntPtr r);
  const string Nome = "DestravaQuadros";
  static readonly Guid Dxgi = new Guid("CA11C036-0102-4A2D-A6AD-F03CFED5D3C9"), D3d9 = new Guid("783ACA0A-790E-4D7F-8451-AA850511C6B9"), Kernel = new Guid("802EC45A-1E99-4B83-9920-87C98277BA9D");
  static ulong sessao, leitura; static AoChegar fun; static IntPtr nomePtr = IntPtr.Zero;
  static readonly object trava = new object(); static readonly List<long> direto = new List<long>(), nucleo = new List<long>();
  public static volatile int Pid; public static string Erro = ""; public static long Eventos;

  static IntPtr Prop() {
    int t = 120 + 512; IntPtr p = Marshal.AllocHGlobal(t); for (int i = 0; i < t; i += 4) Marshal.WriteInt32(p, i, 0);
    Marshal.WriteInt32(p, 0, t); Marshal.WriteInt32(p, 40, 1); Marshal.WriteInt32(p, 44, 0x20000); Marshal.WriteInt32(p, 48, 64); Marshal.WriteInt32(p, 52, 8); Marshal.WriteInt32(p, 56, 32);
    Marshal.WriteInt32(p, 64, 0x100); Marshal.WriteInt32(p, 68, 1); Marshal.WriteInt32(p, 116, 120); return p; }
  static uint Ligar(Guid g, params ushort[] ids) {   // so os eventos de "quadro pronto": quase nao custa nada
    IntPtr f = Marshal.AllocHGlobal(4 + 2 * ids.Length); Marshal.WriteByte(f, 0, 1); Marshal.WriteByte(f, 1, 0); Marshal.WriteInt16(f, 2, (short)ids.Length); for (int i = 0; i < ids.Length; i++) Marshal.WriteInt16(f, 4 + 2 * i, (short)ids[i]);
    IntPtr d = Marshal.AllocHGlobal(16); Marshal.WriteInt64(d, 0, f.ToInt64()); Marshal.WriteInt32(d, 8, 4 + 2 * ids.Length); Marshal.WriteInt32(d, 12, unchecked((int)0x80000200));
    IntPtr e = Marshal.AllocHGlobal(48); for (int i = 0; i < 48; i += 4) Marshal.WriteInt32(e, i, 0); Marshal.WriteInt32(e, 0, 2); Marshal.WriteInt64(e, 32, d.ToInt64()); Marshal.WriteInt32(e, 40, 1);
    uint r = EnableTraceEx2(sessao, ref g, 1, 5, 0, 0, 0, e); Marshal.FreeHGlobal(e); Marshal.FreeHGlobal(d); Marshal.FreeHGlobal(f); return r; }
  public static void Comecar() {
    try {
      if (IntPtr.Size != 8) { Erro = "precisa de Windows 64 bits"; return; }
      IntPtr p = Prop(); ControlTraceW(0, Nome, p, 1); Marshal.FreeHGlobal(p); p = Prop(); uint r = StartTraceW(out sessao, Nome, p); Marshal.FreeHGlobal(p);
      if (r != 0) { Erro = "StartTrace " + r; return; }
      uint a = Ligar(Dxgi, 42, 55), b = Ligar(D3d9, 1), c = Ligar(Kernel, 184); if (a != 0 || b != 0 || c != 0) Erro = "EnableTrace " + a + "/" + b + "/" + c;
      Thread t = new Thread(Ler); t.IsBackground = true; t.Priority = ThreadPriority.BelowNormal; t.Start();
    } catch (Exception x) { Erro = x.Message; } }
  static void Ler() {
    try {
      IntPtr l = Marshal.AllocHGlobal(448); for (int i = 0; i < 448; i += 4) Marshal.WriteInt32(l, i, 0);
      nomePtr = Marshal.StringToHGlobalUni(Nome); fun = Chegou; Marshal.WriteIntPtr(l, 8, nomePtr); Marshal.WriteInt32(l, 28, 0x10000100); Marshal.WriteIntPtr(l, 424, Marshal.GetFunctionPointerForDelegate(fun));
      leitura = OpenTraceW(l); if (leitura == ulong.MaxValue) { Erro = "OpenTrace " + Marshal.GetLastWin32Error(); return; }
      uint r = ProcessTrace(new ulong[] { leitura }, 1, IntPtr.Zero, IntPtr.Zero); if (r != 0) Erro = "ProcessTrace " + r;
    } catch (Exception x) { Erro = x.Message; } }
  static void Chegou(IntPtr r) {
    try {
      if (Marshal.ReadInt32(r, 12) != Pid) return; int g = Marshal.ReadInt32(r, 24); long t = Marshal.ReadInt64(r, 16); Eventos++;
      if (g == unchecked((int)0xCA11C036)) { int o = (Marshal.ReadInt16(r, 4) & 0x20) != 0 ? 4 : 8; if ((ushort)Marshal.ReadInt16(r, 86) >= o + 4 && (Marshal.ReadInt32(Marshal.ReadIntPtr(r, 96), o) & 1) != 0) return; }   // so um teste, nao e quadro
      lock (trava) { List<long> q = g == unchecked((int)0x802EC45A) ? nucleo : direto; q.Add(t); if (q.Count > 40000) q.RemoveRange(0, 20000); }
    } catch { } }
  // devolve os tempos (ms) dos quadros que chegaram desde a ultima vez
  public static double[] Pegar() {
    lock (trava) { List<long> q = direto.Count > 1 ? direto : nucleo; double[] d = new double[Math.Max(0, q.Count - 1)]; for (int i = 1; i < q.Count; i++) d[i - 1] = (q[i] - q[i - 1]) / 10000.0;
      if (direto.Count > 0) direto.RemoveRange(0, direto.Count - 1); if (nucleo.Count > 0) nucleo.RemoveRange(0, nucleo.Count - 1); return d; } }
  public static void Parar() { try { IntPtr p = Prop(); ControlTraceW(sessao, Nome, p, 1); Marshal.FreeHGlobal(p); if (leitura != 0 && leitura != ulong.MaxValue) CloseTrace(leitura); } catch { } }
}

public class Leitura { public double Fps = -1, Quedas = -1, Cpu = -1, Ram = -1, Gpu = -1, Temp = -1, Vram = -1, VramT = -1; }

public static class Pecas {   // uso e temperatura
  [StructLayout(LayoutKind.Sequential)] struct Uso { public uint Gpu, Mem; } [StructLayout(LayoutKind.Sequential)] struct Mem { public ulong Total, Livre, Usada; }
  [DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] static extern int nvmlInit_v2();
  [DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] static extern int nvmlDeviceGetHandleByIndex_v2(uint i, out IntPtr d);
  [DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] static extern int nvmlDeviceGetUtilizationRates(IntPtr d, out Uso u);
  [DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] static extern int nvmlDeviceGetMemoryInfo(IntPtr d, out Mem m);
  [DllImport("nvml.dll"), DefaultDllImportSearchPaths(DllImportSearchPath.System32)] static extern int nvmlDeviceGetTemperature(IntPtr d, int s, out uint t);
  [DllImport("pdh.dll", CharSet=CharSet.Unicode)] static extern uint PdhOpenQueryW(string f, IntPtr u, out IntPtr q);
  [DllImport("pdh.dll", CharSet=CharSet.Unicode)] static extern uint PdhAddEnglishCounterW(IntPtr q, string c, IntPtr u, out IntPtr k);
  [DllImport("pdh.dll")] static extern uint PdhCollectQueryData(IntPtr q);
  [DllImport("pdh.dll", CharSet=CharSet.Unicode)] static extern uint PdhGetFormattedCounterArrayW(IntPtr k, uint f, ref uint t, out uint n, IntPtr b);
  [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long i, out long k, out long u);
  [StructLayout(LayoutKind.Sequential)] class MemEx { public uint cb = 64; public uint uso; public ulong total, livre, tp, lp, tv, lv, le; }
  [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx([In, Out] MemEx m);
  static IntPtr placa, cons, cont, contMem; static long ai, ak, au;
  public static void Abrir() {
    try { if (nvmlInit_v2() == 0 && nvmlDeviceGetHandleByIndex_v2(0, out placa) != 0) placa = IntPtr.Zero; } catch { placa = IntPtr.Zero; }
    if (placa == IntPtr.Zero) try { if (PdhOpenQueryW(null, IntPtr.Zero, out cons) == 0) { PdhAddEnglishCounterW(cons, @"\GPU Engine(*engtype_3D)\Utilization Percentage", IntPtr.Zero, out cont); PdhAddEnglishCounterW(cons, @"\GPU Adapter Memory(*)\Dedicated Usage", IntPtr.Zero, out contMem); PdhCollectQueryData(cons); } } catch { cons = IntPtr.Zero; } }
  static double Soma(IntPtr k, bool maior) {
    if (k == IntPtr.Zero) return -1; uint t = 0, n; PdhGetFormattedCounterArrayW(k, 0x200, ref t, out n, IntPtr.Zero); if (t == 0) return -1; IntPtr b = Marshal.AllocHGlobal((int)t);
    try { if (PdhGetFormattedCounterArrayW(k, 0x200, ref t, out n, b) != 0) return -1; double s = 0; for (int i = 0; i < n; i++) { double v = BitConverter.Int64BitsToDouble(Marshal.ReadInt64(b, i * 24 + 16)); if (maior) s = Math.Max(s, v); else s += v; } return s; } finally { Marshal.FreeHGlobal(b); } }
  public static void Ler(Leitura l) {
    long i, k, u; if (GetSystemTimes(out i, out k, out u)) { long t = (k - ak) + (u - au), o = i - ai; if (ak != 0 && t > 0) l.Cpu = Math.Max(0, Math.Min(100, 100.0 * (t - o) / t)); ai = i; ak = k; au = u; }
    MemEx m = new MemEx(); if (GlobalMemoryStatusEx(m)) l.Ram = m.uso;
    if (placa != IntPtr.Zero) { Uso x; Mem y; uint c; if (nvmlDeviceGetUtilizationRates(placa, out x) == 0) l.Gpu = x.Gpu; if (nvmlDeviceGetTemperature(placa, 0, out c) == 0) l.Temp = c; if (nvmlDeviceGetMemoryInfo(placa, out y) == 0) { l.Vram = y.Usada / 1073741824.0; l.VramT = y.Total / 1073741824.0; } }
    else if (cons != IntPtr.Zero && PdhCollectQueryData(cons) == 0) { double g = Soma(cont, false); if (g >= 0) l.Gpu = Math.Min(100, g); double v = Soma(contMem, true); if (v >= 0) l.Vram = v / 1073741824.0; } }
}

public static class Desenho {
  static Color Tom(double v, double a, double b) { return v >= b ? Color.FromArgb(240, 128, 116) : v >= a ? Color.FromArgb(236, 200, 120) : Color.FromArgb(241, 243, 242); }
  static GraphicsPath Caixa(float x, float y, float w, float h, float r) { GraphicsPath p = new GraphicsPath(); r *= 2; p.AddArc(x, y, r, r, 180, 90); p.AddArc(x + w - r, y, r, r, 270, 90); p.AddArc(x + w - r, y + h - r, r, r, 0, 90); p.AddArc(x, y + h - r, r, r, 90, 90); p.CloseFigure(); return p; }
  static string N(double v, string f) { return v.ToString(f, CultureInfo.CurrentCulture); }
  // e = escala, aviso = linha de baixo (pode ser vazia), so = mostra so o aviso
  public static Bitmap Fazer(Leitura l, float e, string aviso, bool so, Dictionary<string,string> t) {
    Func<string,string,string> T = (k, d) => t.ContainsKey(k) ? t[k] : d;
    List<string[]> q = new List<string[]>(); List<Color> c = new List<Color>(); Color quente = Color.White; bool esquentou = false; bool temPlaca = l.Gpu >= 0;
    if (!so) {
      if (l.Gpu >= 0) { q.Add(new string[] { T("placa", "Placa"), N(l.Gpu, "0") + "%", l.Temp > 0 ? N(l.Temp, "0") + "°" : "" }); c.Add(Tom(0, 1, 1)); quente = Tom(l.Temp, 80, 87); esquentou = l.Temp >= 80; }
      if (l.Vram >= 0) { q.Add(new string[] { "VRAM", N(l.Vram, "0.0") + (l.VramT > 0 ? "" : " GB"), l.VramT > 0 ? T("de", "de") + " " + N(l.VramT, "0") : "" }); c.Add(l.VramT > 0 ? Tom(100 * l.Vram / l.VramT, 88, 95) : Tom(0, 1, 1)); }
      if (l.Cpu >= 0) { q.Add(new string[] { T("cpu", "Processador"), N(l.Cpu, "0") + "%", "" }); c.Add(Tom(l.Cpu, 85, 95)); }
      if (l.Ram >= 0) { q.Add(new string[] { T("ram", "Memória"), N(l.Ram, "0") + "%", "" }); c.Add(Tom(l.Ram, 85, 93)); }
    }
    using (Font grande = new Font("Segoe UI Semibold", 30 * e, GraphicsUnit.Pixel)) using (Font meio = new Font("Segoe UI Semibold", 13 * e, GraphicsUnit.Pixel)) using (Font leve = new Font("Segoe UI", 12.5f * e, GraphicsUnit.Pixel)) using (Bitmap r = new Bitmap(1, 1)) using (Graphics gr = Graphics.FromImage(r)) {
      StringFormat sf = StringFormat.GenericTypographic; Func<string,Font,float> L = (s, f) => String.IsNullOrEmpty(s) ? 0 : gr.MeasureString(s, f, 4000, sf).Width;
      float m = 13 * e, linha = 19 * e; string fps = l.Fps >= 0 ? N(l.Fps, "0") : "--", qd = l.Quedas >= 0 ? T("quedas", "Quedas") + " " + N(l.Quedas, "0") : "";
      float a = 0, b = 0, d = 0; foreach (string[] x in q) { a = Math.Max(a, L(x[0], leve)); b = Math.Max(b, L(x[1], meio)); d = Math.Max(d, L(x[2], leve)); }
      b = Math.Max(b, L("100%", meio)); if (d > 0) d = Math.Max(d, L("100°", leve));   // largura firme: nao fica dancando
      float corpo = a + 16 * e + b + (d > 0 ? 7 * e + d : 0), topo = Math.Max(L(fps, grande), L("000", grande)) + 6 * e + L("FPS", meio) + 18 * e + Math.Max(L(qd, leve), L(T("quedas", "Quedas") + " 000", leve)), av = L(aviso, leve);
      float w = Math.Max(so ? 0 : Math.Max(corpo, topo), av) + 2 * m, h = m * 0.7f + (so ? 0 : 38 * e + q.Count * linha) + (av > 0 ? (so ? 0 : 7 * e) + linha : 0) + m * 0.8f;
      Bitmap o = new Bitmap((int)Math.Ceiling(w) + 1, (int)Math.Ceiling(h) + 1, PixelFormat.Format32bppPArgb);
      using (Graphics g = Graphics.FromImage(o)) {
        g.SmoothingMode = SmoothingMode.AntiAlias; g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit; g.Clear(Color.Transparent);
        using (GraphicsPath p = Caixa(0.5f, 0.5f, w - 1, h - 1, 11 * e)) { using (Brush f = new SolidBrush(Color.FromArgb(196, 18, 21, 21))) g.FillPath(f, p); using (Pen k = new Pen(Color.FromArgb(70, 143, 224, 190), Math.Max(1, e))) g.DrawPath(k, p); }
        using (Brush verde = new SolidBrush(Color.FromArgb(143, 224, 190))) using (Brush branco = new SolidBrush(Color.FromArgb(241, 243, 242))) using (Brush cinza = new SolidBrush(Color.FromArgb(178, 185, 183))) {
          float y = m * 0.7f;
          if (!so) {
            float lf = L(fps, grande); g.DrawString(fps, grande, verde, m, y - 5 * e, sf); g.DrawString("FPS", meio, cinza, m + lf + 6 * e, y + 14 * e, sf); if (qd != "") g.DrawString(qd, leve, cinza, w - m - L(qd, leve), y + 14.5f * e, sf); y += 38 * e;
            for (int i = 0; i < q.Count; i++) { using (Brush v = new SolidBrush(c[i])) { float dir = w - m; g.DrawString(q[i][0], leve, cinza, m, y, sf); if (d > 0) { using (Brush qt = new SolidBrush(quente)) g.DrawString(q[i][2], leve, esquentou && temPlaca && i == 0 ? qt : cinza, dir - d, y, sf); dir -= d + 7 * e; } g.DrawString(q[i][1], meio, v, dir - L(q[i][1], meio), y - 0.5f * e, sf); } y += linha; }
            if (av > 0) { using (Pen k = new Pen(Color.FromArgb(50, 255, 255, 255))) g.DrawLine(k, m, y + 3 * e, w - m, y + 3 * e); y += 7 * e; }
          }
          if (av > 0) g.DrawString(aviso, leve, branco, m, y, sf);
        } }
      return o; } }
}

public class Janela : Form {
  [StructLayout(LayoutKind.Sequential)] struct P { public int X, Y; public P(int x, int y) { X = x; Y = y; } }
  [StructLayout(LayoutKind.Sequential, Pack=1)] struct Mix { public byte Op, Fl, Al, Fm; }
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [DllImport("user32.dll", SetLastError=true)] static extern bool UpdateLayeredWindow(IntPtr h, IntPtr d, ref P pos, ref P tam, IntPtr s, ref P or, int cor, ref Mix m, int f);
  [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr h); [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr h, IntPtr d);
  [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr d); [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr d); [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr d, IntPtr o); [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr o);
  [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr a, int x, int y, int w, int t, uint f);
  [DllImport("user32.dll")] static extern short GetAsyncKeyState(int k);
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow(); [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint p);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r); [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  protected override CreateParams CreateParams { get { CreateParams c = base.CreateParams; c.ExStyle |= 0x80000 | 0x20 | 0x8 | 0x80 | 0x08000000; return c; } }
  protected override bool ShowWithoutActivation { get { return true; } }

  readonly Dictionary<string,string> cfg; readonly int pid, eu = Process.GetCurrentProcess().Id; readonly string nome, dados; readonly DateTime nasceu = DateTime.Now; DateTime avisoAte, ultimo = DateTime.MinValue; bool ligado = true, apertada, visivel; Leitura atual = new Leitura();
  readonly List<double> jan = new List<double>(); double janSoma; readonly List<int> hist = new List<int>(new int[2001]); long quadros; double tempo; readonly System.Windows.Forms.Timer rel = new System.Windows.Forms.Timer();
  string C(string k, string d) { return cfg.ContainsKey(k) ? cfg[k] : d; }
  public Janela(Dictionary<string,string> c, int p, string n, string d) {
    cfg = c; pid = p; nome = n; dados = d; FormBorderStyle = FormBorderStyle.None; ShowInTaskbar = false; StartPosition = FormStartPosition.Manual; Text = "Destrava medidor"; TopMost = true;
    ligado = C("comeca", "1") != "0"; avisoAte = DateTime.Now.AddSeconds(10); rel.Interval = 50; rel.Tick += Passo; rel.Start(); }
  void Passo(object s, EventArgs e) {
    try {
      int tecla; if (!Int32.TryParse(C("tecla", "120"), out tecla)) tecla = 120; int est = GetAsyncKeyState(tecla); bool ap = (est & 0x8000) != 0;   // o bit 1 pega o toque mais curto que a espera
      if ((ap || (est & 1) != 0) && !apertada) { ligado = !ligado; avisoAte = DateTime.Now.AddSeconds(ligado ? 4 : 3); ultimo = DateTime.MinValue; } apertada = ap;
      if ((DateTime.Now - ultimo).TotalMilliseconds < 1000) return; ultimo = DateTime.Now;
      try { using (Process q = Process.GetProcessById(pid)) if (q.HasExited || !String.Equals(q.ProcessName, nome, StringComparison.OrdinalIgnoreCase)) { Close(); return; } } catch { Close(); return; }
      Contar(); IntPtr f = GetForegroundWindow(); uint pf; GetWindowThreadProcessId(f, out pf); if (pf == (uint)eu) { using (Process q = Process.GetProcessById(pid)) f = q.MainWindowHandle; pf = (uint)pid; } bool aviso = DateTime.Now < avisoAte;
      if (pf != (uint)pid || (!ligado && !aviso)) { if (visivel) { visivel = false; Hide(); } return; }
      if (ligado) Pecas.Ler(atual); RECT r; if (!GetWindowRect(f, out r)) return; Mostrar(r, aviso);
    } catch (Exception x) { Janela.Anotar(dados, "Medidor: " + x.Message); Close(); } }
  void Contar() {
    double[] d = Quadros.Pegar(); double soma = 0; int n = 0; foreach (double v in d) { if (v <= 0 || v > 5000) continue; soma += v; n++; jan.Add(v); janSoma += v; quadros++; tempo += v; int fp = (int)Math.Min(2000, 1000 / v); hist[fp]++; }
    atual.Fps = n > 0 ? 1000 * n / soma : (atual.Fps >= 0 ? 0 : -1);
    int tira = 0; while (janSoma > 30000 && tira < jan.Count) { janSoma -= jan[tira]; tira++; } if (tira > 0) jan.RemoveRange(0, tira);
    if (jan.Count > 100) { double[] o = jan.ToArray(); Array.Sort(o); atual.Quedas = 1000 / o[(int)(o.Length * 0.99)]; } }
  void Mostrar(RECT r, bool aviso) {
    float e; if (!Single.TryParse(C("tamanho", "1"), NumberStyles.Float, CultureInfo.InvariantCulture, out e)) e = 1; int alt = r.B - r.T; e *= Math.Max(0.75f, alt / 1080f);
    string t = aviso ? (ligado ? C("liga", "F9 liga e desliga o medidor") : C("desligou", "Medidor desligado. F9 liga de novo")) : "";
    using (Bitmap b = Desenho.Fazer(atual, e, t, !ligado, cfg)) {
      int m = (int)(16 * e), canto; if (!Int32.TryParse(C("canto", "0"), out canto)) canto = 0; int x = canto % 2 == 0 ? r.L + m : r.R - b.Width - m, y = canto < 2 ? r.T + m : r.B - b.Height - m;
      if (!visivel) { visivel = true; Show(); }
      IntPtr dc = GetDC(IntPtr.Zero), md = CreateCompatibleDC(dc), hb = b.GetHbitmap(Color.FromArgb(0)), ant = SelectObject(md, hb);
      P pos = new P(x, y), tam = new P(b.Width, b.Height), or = new P(0, 0); Mix mx = new Mix(); mx.Al = 255; mx.Fm = 1; UpdateLayeredWindow(Handle, dc, ref pos, ref tam, md, ref or, 0, ref mx, 2);
      SelectObject(md, ant); DeleteObject(hb); DeleteDC(md); ReleaseDC(IntPtr.Zero, dc); SetWindowPos(Handle, new IntPtr(-1), 0, 0, 0, 0, 0x1 | 0x2 | 0x10); } }
  public static void Anotar(string pasta, string t) { try { File.AppendAllText(Path.Combine(pasta, "historico.txt"), DateTime.Now.ToString("dd'/'MM'/'yyyy HH':'mm':'ss") + "  " + t + "\r\n", Encoding.UTF8); } catch { } }
  void Guardar() {   // media da partida, pra comparar antes e depois
    double min = (DateTime.Now - nasceu).TotalMinutes; string i = String.Format(CultureInfo.InvariantCulture, "{0:0.0} min, {1} quadros, {2} eventos{3}", min, quadros, Quadros.Eventos, Quadros.Erro == "" ? "" : ", erro: " + Quadros.Erro);
    if (quadros > 1500 && tempo > 0) { long alvo = quadros / 100, s = 0; int baixo = 0; for (int k = 0; k < hist.Count; k++) { s += hist[k]; if (s >= alvo) { baixo = k; break; } }
      double med = 1000.0 * quadros / tempo; Anotar(dados, String.Format(CultureInfo.InvariantCulture, "FPS {0}: média {1:0}, quedas {2} ({3})", nome, med, baixo, i));
      try { File.AppendAllText(Path.Combine(dados, "fps.txt"), String.Format(CultureInfo.InvariantCulture, "{0:yyyy-MM-dd HH:mm}|{1}|{2:0}|{3}|{4:0.0}\r\n", DateTime.Now, nome, med, baixo, min), Encoding.UTF8); } catch { }
    } else Anotar(dados, "Medidor em " + nome + ": sem quadros suficientes (" + i + ")"); }

  static Dictionary<string,string> Ler(string a) { Dictionary<string,string> d = new Dictionary<string,string>(); try { foreach (string x in File.ReadAllLines(a, Encoding.UTF8)) { int i = x.IndexOf('='); if (i > 0) d[x.Substring(0, i).Trim('\uFEFF')] = x.Substring(i + 1); } } catch { } return d; }
  [STAThread] public static void Main() {
    bool novo; using (Mutex mx = new Mutex(true, @"Local\DestravaMedidor", out novo)) {
      if (!novo) return; SetProcessDPIAware(); string aqui = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
      string dados = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Turbo_PC");
      Dictionary<string,string> c = Ler(Path.Combine(aqui, "medidor.txt")); if (c.ContainsKey("usar") && c["usar"] == "0") return;
      // o vigia escreve qual jogo abriu; espera ate 3 minutos por ele
      int pid = 0; string nome = null;
      for (int i = 0; i < 90 && pid == 0; i++) {
        try { string[] l = File.ReadAllLines(Path.Combine(dados, "jogo_ativo.txt"), Encoding.UTF8); int n; if (l.Length > 1 && Int32.TryParse(l[1], out n)) using (Process p = Process.GetProcessById(n)) if (String.Equals(p.ProcessName, l[0].Trim('\uFEFF'), StringComparison.OrdinalIgnoreCase)) { pid = n; nome = p.ProcessName; } } catch { }
        if (pid == 0) Thread.Sleep(2000); }
      if (pid == 0) return;
      Quadros.Pid = pid; Quadros.Comecar(); Pecas.Abrir(); try { Process.GetCurrentProcess().PriorityClass = ProcessPriorityClass.AboveNormal; } catch { }
      Janela j = new Janela(c, pid, nome, dados); IntPtr h = j.Handle; try { ApplicationContext a = new ApplicationContext(); j.FormClosed += delegate { a.ExitThread(); }; Application.Run(a); } finally { Quadros.Parar(); j.Guardar(); } } }
}
