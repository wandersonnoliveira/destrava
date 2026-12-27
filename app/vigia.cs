// Turbo PC - vigia do modo jogo. Sem janela, sem administrador, sem internet.
// A cada 5 s olha qual janela esta na frente. Se for jogo, baixa a prioridade dos programas de fundo.
// Quando o jogo fecha, devolve tudo. Nunca encosta no processo do jogo.
using System; using System.Collections.Generic; using System.Diagnostics; using System.IO; using System.Runtime.InteropServices; using System.Text; using System.Text.RegularExpressions; using System.Threading;
public static class Vigia {
  [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr h, uint f);
  [DllImport("user32.dll")] static extern bool GetMonitorInfo(IntPtr m, ref MONITORINFO i);
  [DllImport("user32.dll")] static extern bool SetProcessDPIAware();
  [DllImport("user32.dll")] static extern int GetWindowLong(IntPtr h, int i);
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint a, bool b, uint pid);
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode)] static extern bool QueryFullProcessImageName(IntPtr h, uint f, StringBuilder s, ref uint n);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }
  [StructLayout(LayoutKind.Sequential)] public struct MONITORINFO { public int cb; public RECT mon; public RECT work; public uint f; }

  static readonly Regex Biblioteca = new Regex(@"\\(steamapps\\common|Epic Games|EA Games|XboxGames|Rockstar Games|Riot Games|Ubisoft Game Launcher\\games|GOG Galaxy\\Games|World of Warcraft|Overwatch|Diablo [IV]+|Hearthstone|StarCraft II)\\", RegexOptions.IgnoreCase);
  static readonly Regex NaoEJogo = new Regex(@"^(explorer|chrome|msedge|firefox|opera|brave|vivaldi|obs64|obs32|discord|spotify|vlc|mpc-hc.*|mpv|potplayer.*|video\.ui|microsoft\.media.*|applicationframehost|searchapp|shellexperiencehost|startmenuexperiencehost|lockapp|logonui|textinputhost|powershell|pwsh|cmd|windowsterminal|mstsc|teamviewer.*|anydesk|parsec.*|claude|code|winword|excel|powerpnt|acrobat.*|photos|capcut.*|jianying.*|premiere.*|afterfx.*|resolve|photoshop|tikfinity.*|rainmeter|wallpaper.*|steam|steamwebhelper|.*launcher.*|.*crash.*|riotclient.*|eadesktop|socialclubhelper|galaxyclient|battle\.net|nvidia.*|steelseries.*|fifine.*|aula.*|youtube.*music.*|taskmgr|vigia|idle|telegram.*|whatsapp.*|slack|notion.*|zoom|ms-teams.*|teams|skype.*|devenv|unrealeditor|unity|blender|snippingtool|screenclippinghost|sumatrapdf|foxit.*|onenote.*|outlook.*|olk|thunderbird|vscodium|notepad.*|calculator.*|kodi|plex.*|stremio|netflix.*|disney.*|primevideo.*|amazon.*)$", RegexOptions.IgnoreCase);
  static readonly string[] Fundo = { "chrome","msedge","firefox","opera","brave","OneDrive","Teams","ms-teams","WINWORD","EXCEL","steamwebhelper","PhoneExperienceHost","AdobeARM","CCleaner64" };

  // pastas dos jogos que o programa achou neste PC (uma por linha)
  static string[] minhas = new string[0]; static DateTime minhasEm;
  static void Pastas(string pasta) { try { string a = Path.Combine(pasta, "jogos_pastas.txt"); DateTime d = File.GetLastWriteTimeUtc(a); if (d != minhasEm) { minhasEm = d; minhas = File.Exists(a) ? File.ReadAllLines(a, Encoding.UTF8) : new string[0]; } } catch { } }
  static bool Minha(string c) { if (c != null) foreach (string p in minhas) if (p.Trim().Length > 3 && c.StartsWith(p.Trim().TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase)) return true; return false; }
  // o medidor precisa de permissao do Windows pra contar quadros: roda por uma tarefa agendada propria
  static void Medidor() { try { string a = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "medidor.txt"); if (!File.Exists(a) || File.ReadAllText(a).IndexOf("usar=1") < 0) return;
    ProcessStartInfo i = new ProcessStartInfo(Path.Combine(Environment.SystemDirectory, "schtasks.exe"), "/run /tn \"Turbo PC - Medidor\""); i.UseShellExecute = false; i.CreateNoWindow = true; using (Process p = Process.Start(i)) { } } catch { } }

  public static bool EhJogo(string nome, string caminho, bool telaCheia, int larg, int alt) {
    if (String.IsNullOrEmpty(nome) || NaoEJogo.IsMatch(nome)) return false;
    if (caminho != null && caminho.IndexOf(@"\Windows\", StringComparison.OrdinalIgnoreCase) == 2) return false;
    if (caminho != null && (Biblioteca.IsMatch(caminho) || Minha(caminho))) return larg >= 800 && alt >= 600;
    return telaCheia;
  }
  static string Caminho(uint pid) {
    IntPtr h = OpenProcess(0x1000, false, pid); if (h == IntPtr.Zero) return null;
    try { StringBuilder s = new StringBuilder(1024); uint n = 1024; return QueryFullProcessImageName(h, 0, s, ref n) ? s.ToString() : null; } finally { CloseHandle(h); }
  }
  static bool Vivo(int pid, string nome) { try { using (Process p = Process.GetProcessById(pid)) return String.Equals(p.ProcessName, nome, StringComparison.OrdinalIgnoreCase); } catch { return false; } }
  static readonly Dictionary<int,string> Mudados = new Dictionary<int,string>();
  static void Baixar() {
    foreach (string n in Fundo) foreach (Process p in Process.GetProcessesByName(n)) using (p) try {
      if (p.PriorityClass == ProcessPriorityClass.Normal) { p.PriorityClass = ProcessPriorityClass.BelowNormal; Mudados[p.Id] = p.ProcessName; }
    } catch { }
  }
  static void Voltar() {
    foreach (KeyValuePair<int,string> k in Mudados) try { using (Process p = Process.GetProcessById(k.Key)) if (p.ProcessName == k.Value && p.PriorityClass == ProcessPriorityClass.BelowNormal) p.PriorityClass = ProcessPriorityClass.Normal; } catch { }
    Mudados.Clear();
  }
  static void Estado(string pasta, string t) { try { File.WriteAllText(Path.Combine(pasta, "jogo_ativo.txt"), t, Encoding.UTF8); } catch { } }
  static void Log(string pasta, string t) { try { File.AppendAllText(Path.Combine(pasta, "historico.txt"), DateTime.Now.ToString("dd'/'MM'/'yyyy HH':'mm':'ss") + "  " + t + "\r\n", Encoding.UTF8); } catch { } }

  [STAThread] public static void Main() {
    bool novo; using (Mutex m = new Mutex(true, @"Local\TurboPCVigia", out novo)) {
      if (!novo) return;
      SetProcessDPIAware();
      string pasta = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Turbo_PC");
      Directory.CreateDirectory(pasta); Estado(pasta, "");
      int jogo = 0; string nomeJogo = null; uint suspeito = 0; int volta = 0; DateTime vistoEm = DateTime.Now; bool daBiblioteca = false;
      while (true) {
        try {
          if (jogo == 0) {
            Pastas(pasta);
            uint pid; IntPtr h = GetForegroundWindow(); GetWindowThreadProcessId(h, out pid); bool sim = false; string nome = null;
            if (h != IntPtr.Zero && pid != 0) {
              using (Process p = Process.GetProcessById((int)pid)) nome = p.ProcessName;
              RECT r; MONITORINFO i = new MONITORINFO(); i.cb = Marshal.SizeOf(typeof(MONITORINFO));
              if (GetWindowRect(h, out r) && GetMonitorInfo(MonitorFromWindow(h, 2), ref i))
                sim = EhJogo(nome, Caminho(pid), (GetWindowLong(h, -16) & 0x00C00000) != 0x00C00000 && r.L <= i.mon.L && r.T <= i.mon.T && r.R >= i.mon.R && r.B >= i.mon.B, r.R - r.L, r.B - r.T);
            }
            if (sim && suspeito == pid) { jogo = (int)pid; nomeJogo = nome; volta = 0; vistoEm = DateTime.Now; string cam = Caminho(pid); daBiblioteca = cam != null && (Biblioteca.IsMatch(cam) || Minha(cam)); Baixar(); Estado(pasta, nome + "\r\n" + jogo); Medidor(); Log(pasta, "Jogo detectado: " + nome + ". Modo jogo ligado sozinho."); }
            suspeito = sim ? pid : 0;
          } else if (!Vivo(jogo, nomeJogo)) { Voltar(); Estado(pasta, ""); Log(pasta, nomeJogo + " fechou. Tudo voltou ao normal."); jogo = 0; suspeito = 0; }
          else {
            uint pf; GetWindowThreadProcessId(GetForegroundWindow(), out pf); if (pf == (uint)jogo) vistoEm = DateTime.Now;
            // fora de pasta de jogo e sumido ha 5 minutos: provavelmente nao era jogo, ou voce parou
            if (!daBiblioteca && (DateTime.Now - vistoEm).TotalMinutes >= 5) { Voltar(); Estado(pasta, ""); jogo = 0; suspeito = 0; }
            else if (++volta % 6 == 0) Baixar();
          }
        } catch { suspeito = 0; }
        Thread.Sleep(jogo == 0 ? 3000 : 5000);
      }
    }
  }
}
