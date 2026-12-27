param([switch]$Remover, [switch]$Tudo, [switch]$Atualizar)
# Instala o Destrava. A pessoa escolhe o idioma e a pasta. Com -Remover, desinstala. Com -Atualizar, troca os arquivos sem perguntar nada.
$ErrorActionPreference='Stop'
$aqui=$PSScriptRoot; $reg='HKLM:\SOFTWARE\Destrava'; $regDesinst='HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Destrava'; $antiga=Join-Path $env:ProgramFiles 'Turbo PC'
Add-Type -AssemblyName PresentationFramework, System.Windows.Forms
if ($Atualizar) { Start-Sleep -Seconds 2 }   # espera a janela antiga fechar
# onde ja esta instalado, se estiver
$atual="$((Get-ItemProperty -Path $reg -ErrorAction SilentlyContinue).Pasta)"
if (-not $atual -or -not (Test-Path -LiteralPath (Join-Path $atual 'turbo.ps1'))) { $atual=$(if (Test-Path -LiteralPath (Join-Path $antiga 'turbo.ps1')) {$antiga} else {''}) }
# ---- idioma ----
$lingua="$(if ($atual) { Get-Content -LiteralPath (Join-Path $atual 'idioma.txt') -TotalCount 1 -ErrorAction SilentlyContinue })".Trim([char]0xFEFF,' ')
if ($lingua -notin 'pt','en','es') { $lingua="$((Get-UICulture).TwoLetterISOLanguageName)"; if ($lingua -notin 'pt','en','es') { $lingua='en' } }
$textos=@{}
function Ler-Lingua([string]$c) {
    $script:lingua=$c; $script:textos=@{}; if ($c -eq 'pt') { return }
    foreach ($a in (Join-Path $aqui "app\idiomas\$c.txt"),(Join-Path $aqui "idiomas\$c.txt")) { if (Test-Path -LiteralPath $a) { foreach ($x in [IO.File]::ReadAllLines($a)) { $q=$x.Split("`t"); if ($q.Count -eq 2) { $script:textos[$q[0]]=$q[1] } }; return } }
}
function T([string]$t,$um='',$dois='') { $v=$(if ($script:textos.ContainsKey($t)) {$script:textos[$t]} else {$t}); $v.Replace('\n',"`n").Replace('{1}',"$um").Replace('{2}',"$dois") }
function Aviso([string]$t,$b='OK',$i='None') { [Windows.MessageBox]::Show($t,'Destrava',$b,$i) }
Ler-Lingua $lingua
# ---- pasta ----
# O programa roda como administrador. Se outro programa pudesse trocar os arquivos dele, ganharia o PC. Por isso a pasta fica trancada,
# e so vale dentro de Arquivos de Programas ou direto na raiz de um disco (numa pasta comum, a pasta de cima inteira poderia ser trocada).
function Disco-Aberto([string]$raiz) {
    foreach ($r in (New-Object IO.DirectoryInfo $raiz).GetAccessControl().GetAccessRules($true,$true,[Security.Principal.SecurityIdentifier])) {
        if ("$($r.AccessControlType)" -ne 'Allow' -or $r.PropagationFlags -band [Security.AccessControl.PropagationFlags]::InheritOnly -or "$($r.IdentityReference)" -match '^S-1-5-(18|32-544)$|^S-1-3-0$|^S-1-5-80-') { continue }
        if ([int]$r.FileSystemRights -band 0x100C0040) { return $true }   # apagar o que tem dentro, trocar permissao ou virar dono
    }
    $false
}
function Ajeitar-Pasta([string]$p) {
    $p=[IO.Path]::GetFullPath($p).TrimEnd('\'); $raiz=[IO.Path]::GetPathRoot($p+'\'); if ($raiz -notmatch '^[A-Za-z]:\\$') { throw (T 'Escolhe uma pasta num disco deste PC.') }
    $d=New-Object IO.DriveInfo $raiz; if ("$($d.DriveType)" -ne 'Fixed') { throw (T 'Esse disco sai do PC. Escolhe um que fica sempre ligado.') }
    if ("$($d.DriveFormat)" -ne 'NTFS') { throw (T 'Esse disco não aceita proteção de pasta. Escolhe outro.') }
    if ($atual -and $p -eq $atual) { return $p }
    foreach ($pf in $env:ProgramFiles,${env:ProgramFiles(x86)}) { if ($pf -and ($p -eq $pf -or $p -like "$pf\*")) { return (Join-Path $pf 'Destrava') } }
    if (Disco-Aberto $raiz) { throw (T 'Nesse disco qualquer programa pode mexer em tudo. Escolhe outro, ou deixa na pasta normal.') }
    Join-Path $raiz 'Destrava'
}
function Trancar-Pasta([string]$p) {
    if (@($env:ProgramFiles,${env:ProgramFiles(x86)} | Where-Object { $_ -and $p -like "$_\*" }).Count) { return }
    $s=New-Object Security.AccessControl.DirectorySecurity; $s.SetAccessRuleProtection($true,$false); $s.SetOwner((New-Object Security.Principal.SecurityIdentifier 'S-1-5-32-544'))
    foreach ($x in @('S-1-5-32-544','FullControl'),@('S-1-5-18','FullControl'),@('S-1-5-32-545','ReadAndExecute')) { $s.AddAccessRule((New-Object Security.AccessControl.FileSystemAccessRule (New-Object Security.Principal.SecurityIdentifier $x[0]),$x[1],'ContainerInherit,ObjectInherit','None','Allow')) }
    (New-Object IO.DirectoryInfo $p).SetAccessControl($s)
}
function Escolher {
    $x=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Destrava" Width="620" SizeToContent="Height" WindowStartupLocation="CenterScreen" WindowStyle="None" AllowsTransparency="True" Background="Transparent" FontFamily="Segoe UI" FontSize="14" Foreground="#F1F3F2">
  <Window.Resources><Style TargetType="Button"><Setter Property="Foreground" Value="#F1F3F2"/><Setter Property="Background" Value="#34383C"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="16,8"/>
    <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="F" Background="{TemplateBinding Background}" BorderBrush="Transparent" BorderThickness="1.5" CornerRadius="10" Padding="{TemplateBinding Padding}"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border>
      <ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="F" Property="Opacity" Value="0.85"/></Trigger><Trigger Property="IsKeyboardFocused" Value="True"><Setter TargetName="F" Property="BorderBrush" Value="#C9DAD3"/></Trigger><Trigger Property="IsEnabled" Value="False"><Setter TargetName="F" Property="BorderBrush" Value="#8DB5A5"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style></Window.Resources>
  <Border Background="#1C1E20" CornerRadius="16" BorderBrush="#34383C" BorderThickness="1" Padding="30,26"><StackPanel>
    <DockPanel x:Name="Topo" Background="Transparent"><Path Data="M 12,0 L 0,14 L 7.6,14 L 4.6,24 L 18.4,9 L 10.4,9 Z" Fill="#8FE0BE" Width="26" Height="32" Stretch="Uniform" Margin="0,0,14,0"/><StackPanel><TextBlock Text="Destrava" FontSize="25" FontWeight="Bold"/><TextBlock x:Name="Sub" Foreground="#A3A9AD" FontSize="13"/></StackPanel></DockPanel>
    <TextBlock x:Name="TI" FontWeight="SemiBold" Margin="0,24,0,8"/><StackPanel Orientation="Horizontal"><Button x:Name="Lpt" Content="Português"/><Button x:Name="Len" Content="English" Margin="8,0,0,0"/><Button x:Name="Les" Content="Español" Margin="8,0,0,0"/></StackPanel>
    <TextBlock x:Name="TP" FontWeight="SemiBold" Margin="0,22,0,8"/><DockPanel><Button x:Name="Procurar" DockPanel.Dock="Right" Margin="8,0,0,0"/><Border Background="#25282B" CornerRadius="10" Padding="14,9"><TextBlock x:Name="Pasta" TextTrimming="CharacterEllipsis" VerticalAlignment="Center"/></Border></DockPanel>
    <TextBlock x:Name="Nota" Foreground="#A3A9AD" FontSize="12.5" TextWrapping="Wrap" Margin="0,8,0,0" MinHeight="34"/>
    <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,18,0,0"><Button x:Name="Sair"/><Button x:Name="Ir" Background="#4E7668" FontWeight="SemiBold" Padding="26,8" Margin="8,0,0,0"/></StackPanel>
  </StackPanel></Border></Window>
'@
    $w=[Windows.Markup.XamlReader]::Parse($x); $e=@{}; foreach ($n in 'Topo','Sub','TI','Lpt','Len','Les','TP','Procurar','Pasta','Nota','Sair','Ir') { $e[$n]=$w.FindName($n) }
    $script:pastaEsc=$(if ($atual) {$atual} else {Join-Path $env:ProgramFiles 'Destrava'}); $script:foi=$false; $script:notaErro=''
    $cor={ param($h) (New-Object Windows.Media.BrushConverter).ConvertFromString($h) }
    $pinta={
        $e.Sub.Text=$(if ($atual) { T 'Atualizar ou mudar de pasta' } else { T 'Instalação' }); $e.TI.Text=T 'Idioma'; $e.TP.Text=T 'Onde instalar'; $e.Procurar.Content=T 'Escolher pasta'; $e.Sair.Content=T 'Cancelar'; $e.Ir.Content=T 'Instalar'; $e.Pasta.Text=$script:pastaEsc
        $e.Nota.Text=$(if ($script:notaErro) {$script:notaErro} else { T 'A pasta fica trancada: só você, como administrador, consegue mexer nela.' }); $e.Nota.Foreground=& $cor $(if ($script:notaErro) {'#DDBE7C'} else {'#A3A9AD'})
        foreach ($c in 'pt','en','es') { $e["L$c"].IsEnabled=($c -ne $script:lingua) }
    }
    foreach ($c in 'pt','en','es') { $e["L$c"].Tag=$c; $e["L$c"].Add_Click({ Ler-Lingua "$($this.Tag)"; $script:notaErro=''; & $pinta }) }
    $e.Topo.Add_MouseLeftButtonDown({ $w.DragMove() }); $e.Sair.Add_Click({ $w.Close() }); $e.Ir.Add_Click({ $script:foi=$true; $w.Close() })
    $e.Procurar.Add_Click({ $d=New-Object Windows.Forms.FolderBrowserDialog; $d.Description=T 'Onde instalar'; $d.SelectedPath=$(if (Test-Path -LiteralPath $script:pastaEsc) {$script:pastaEsc} else {Split-Path $script:pastaEsc})
        if ("$($d.ShowDialog())" -eq 'OK') { try { $n=Ajeitar-Pasta $d.SelectedPath; $script:notaErro=$(if ($n -ne $d.SelectedPath.TrimEnd('\') -and (Split-Path $n) -ne $d.SelectedPath) { T 'Nesse disco ele precisa ficar em {1}, pra nenhum outro programa trocar os arquivos dele.' $n } else {''}); $script:pastaEsc=$n } catch { $script:notaErro=$_.Exception.Message }; & $pinta } })
    & $pinta; if ($script:RoboInst) { & $script:RoboInst $w $e }; [void]$w.ShowDialog(); if ($script:foi) { $script:pastaEsc }
}
function Fechar-Aberto { foreach ($p in @(Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -in 'Destrava','Turbo PC' -and $_.Id -ne $PID })) { [void]$p.CloseMainWindow(); [void]$p.WaitForExit(5000) } }
function Parar-DaPasta([string]$p) { Get-Process -Name vigia,medidor -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$p\*" } | ForEach-Object { try { $_.Kill(); [void]$_.WaitForExit(5000) } catch {} } }
if ($SoFuncoes) { return }

# se a senha digitada foi a de OUTRO usuario, os ajustes iriam pra conta errada
$dono=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue | ForEach-Object { (Invoke-CimMethod -InputObject $_ -MethodName GetOwner).User } | Where-Object { $_ })
if ($dono.Count -and $dono -notcontains $env:USERNAME) { [void](Aviso (T 'Entra no Windows com uma conta de administrador e faz por ela.\n\nAqui o administrador é {1} e quem está usando é {2}.' $env:USERNAME $dono[0])); return }
if ($Remover) {
    try {
        $dest=$(if ($atual) {$atual} else {$aqui})
        if ((Aviso (T 'Tirar o Destrava e voltar os ajustes do Windows como eram?\n\nProgramas removidos e arquivos apagados não voltam.') 'YesNo' 'Question') -ne 'Yes') { return }
        Fechar-Aberto; $sobrou=$false
        if (Test-Path -LiteralPath (Join-Path $dest 'turbo.ps1')) {
            . (Join-Path $dest 'turbo.ps1') -SemTela
            Com-Trava { Definir-Vigia $false; Energia-Normal; [void](Desfazer-Ajustes) }; $sobrou = Test-Path -LiteralPath $script:Backup
        }
        foreach ($t in 'Turbo PC - Limpeza automatica','Turbo PC - Modo jogo automatico','Turbo PC - Medidor') { Unregister-ScheduledTask -TaskName $t -Confirm:$false -ErrorAction SilentlyContinue }
        foreach ($p in [Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs')) { Remove-Item -LiteralPath (Join-Path $p 'Destrava.lnk') -Force -ErrorAction SilentlyContinue }
        if ($sobrou) { [void](Aviso (T 'Alguns ajustes não voltaram. Deixei a pasta {1} com a lista deles.' $dest)); return }
        Parar-DaPasta $dest; Set-Location $env:SystemRoot; [Environment]::CurrentDirectory=$env:SystemRoot
        if (Test-Path -LiteralPath (Join-Path $dest 'turbo.ps1')) { Remove-Item -LiteralPath $dest -Recurse -Force }
        foreach ($k in $reg,$regDesinst) { Remove-Item -Path $k -Recurse -Force -ErrorAction SilentlyContinue }
        [void](Aviso (T 'Destrava removido. Reinicia o PC pra terminar.'))
    } catch { [void](Aviso (T 'Não consegui remover tudo.\n\n{1}' $_.Exception.Message)) }
    return
}
try {
    if ([Environment]::OSVersion.Version.Major -lt 10) { throw (T 'Precisa do Windows 10 ou 11.') }
    if (-not (Test-Path -LiteralPath (Join-Path $aqui 'app\turbo.ps1'))) { throw (T 'Extrai o arquivo zip inteiro antes de instalar.') }
    if ($Atualizar -and $atual) { $dest=$atual } else { $dest=Escolher; if (-not $dest) { return } }
    if ($dest -ne $atual -and (Test-Path -LiteralPath $dest) -and @(Get-ChildItem -LiteralPath $dest -Force).Count) { throw (T 'A pasta {1} já existe e tem outras coisas dentro. Escolhe outra ou esvazia ela.' $dest) }
    Fechar-Aberto; Parar-DaPasta $dest; if ($atual) { Parar-DaPasta $atual }
    [void](New-Item -ItemType Directory -Path $dest -Force); Trancar-Pasta $dest
    $doPrograma='turbo.ps1','tela.xaml','abrir.vbs','automatico.vbs','turbo.ico','vigia.cs','medidor.cs','Destrava.fx','sinais.txt','clique.wav','comeco.wav','item.wav','pronto.wav','alerta.wav'
    # mudou de pasta: leva junto preferencias, capas, copias dos jogos, quarentena e o que serve pra desfazer
    if ($atual -and $dest -ne $atual) {
        foreach ($i in @(Get-ChildItem -LiteralPath $atual -Force | Where-Object { $doPrograma -notcontains $_.Name -and $_.Name -notin 'vigia.exe','medidor.exe','destrava.ico','idiomas','baixados','instalar.ps1','DESINSTALAR.bat' })) { Copy-Item -LiteralPath $i.FullName -Destination $dest -Recurse -Force }
        foreach ($a in @(Get-ChildItem -LiteralPath $dest -Filter *.json -Recurse -Force)) { $t=[IO.File]::ReadAllText($a.FullName); $n=$t.Replace("$atual\".Replace('\','\\'),"$dest\".Replace('\','\\')); if ($n -cne $t) { [IO.File]::WriteAllText($a.FullName,$n) } }
    }
    foreach ($n in 'sem_inicio.txt','deste_pc.txt','repo.txt') { if (Test-Path -LiteralPath (Join-Path $aqui $n)) { Copy-Item -LiteralPath (Join-Path $aqui $n) -Destination $dest -Force } }
    foreach ($n in $doPrograma) { Copy-Item -LiteralPath (Join-Path $aqui "app\$n") -Destination (Join-Path $dest $n) -Force }
    Copy-Item -LiteralPath (Join-Path $dest 'turbo.ico') -Destination (Join-Path $dest 'destrava.ico') -Force   # nome novo: o Windows guarda o desenho pelo caminho
    [void](New-Item -ItemType Directory -Path (Join-Path $dest 'idiomas') -Force); foreach ($f in @(Get-ChildItem -LiteralPath (Join-Path $aqui 'app\idiomas') -Filter *.txt)) { Copy-Item -LiteralPath $f.FullName -Destination (Join-Path $dest "idiomas\$($f.Name)") -Force }
    if (-not $Atualizar -or -not (Test-Path -LiteralPath (Join-Path $dest 'idioma.txt'))) { Set-Content -LiteralPath (Join-Path $dest 'idioma.txt') -Value $script:lingua -Encoding ASCII }
    foreach ($n in 'backup_ajustes.json','plano_anterior.txt') {
        $o=Join-Path $aqui $n; $d=Join-Path $dest $n
        if (-not (Test-Path -LiteralPath $o)) { $o=Join-Path $env:LOCALAPPDATA "Programs\Turbo_PC\$n" }
        if ((Test-Path -LiteralPath $o) -and -not (Test-Path -LiteralPath $d)) { Move-Item -LiteralPath $o -Destination $d }
    }
    foreach ($n in 'instalar.ps1','DESINSTALAR.bat') { Copy-Item -LiteralPath (Join-Path $aqui $n) -Destination $dest -Force }
    [void](New-Item -Path $reg -Force); Set-ItemProperty -Path $reg -Name Pasta -Value $dest
    $w=New-Object -ComObject WScript.Shell
    foreach ($p in [Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs')) { Remove-Item -LiteralPath (Join-Path $p ('Turbo'+' PC.lnk')) -Force -ErrorAction SilentlyContinue }
    foreach ($p in [Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs')) { try {
        $k=$w.CreateShortcut((Join-Path $p 'Destrava.lnk'))
        $k.TargetPath="$env:SystemRoot\System32\wscript.exe"; $k.Arguments="`"$(Join-Path $dest 'abrir.vbs')`""
        $k.WorkingDirectory=$dest; $k.IconLocation="$(Join-Path $dest 'destrava.ico'),0"; $k.Description='Destrava'; $k.Save()
    } catch {} }
    # o Windows guarda o desenho antigo do icone: pede pra ele olhar de novo
    try { Start-Process "$env:SystemRoot\System32\ie4uinit.exe" '-show' -WindowStyle Hidden } catch {}
    . (Join-Path $dest 'turbo.ps1') -SemTela
    try {
        [void](New-Item -Path $regDesinst -Force); $cmd="powershell.exe -NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$(Join-Path $dest 'instalar.ps1')`" -Remover"
        foreach ($v in @('DisplayName','Destrava'),@('DisplayVersion',"$script:Versao"),@('DisplayIcon',(Join-Path $dest 'destrava.ico')),@('InstallLocation',$dest),@('Publisher','Destrava'),@('UninstallString',$cmd)) { Set-ItemProperty -Path $regDesinst -Name $v[0] -Value $v[1] }
        foreach ($v in 'NoModify','NoRepair') { New-ItemProperty -Path $regDesinst -Name $v -Value 1 -PropertyType DWord -Force | Out-Null }
    } catch {}
    if (-not (Test-Path -LiteralPath $script:Freq)) { Definir-Automatico 7 } else { Definir-Automatico (Frequencia) }
    # o vigia e montado aqui mesmo, a partir do codigo aberto em vigia.cs
    try {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $dest 'vigia.cs'))) -OutputAssembly (Join-Path $dest 'vigia.exe') -OutputType WindowsApplication -IgnoreWarnings
    if (-not (Get-ScheduledTask -TaskName $script:TarefaJogo -ErrorAction SilentlyContinue) -or (Vigia-Ligado)) { Definir-Vigia $true }
    try {
        Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $dest 'medidor.cs'))) -ReferencedAssemblies System.Windows.Forms,System.Drawing -OutputAssembly (Join-Path $dest 'medidor.exe') -OutputType WindowsApplication -IgnoreWarnings
        $script:IdiomaAtual=$null; $script:Frases=$null; Guardar-Medidor (Ler-Medidor); Criar-Tarefa-Medidor
    } catch { Registrar "Medidor indisponível neste PC: $($_.Exception.Message)" }
    } catch { Registrar "Modo jogo automático indisponível neste PC: $($_.Exception.Message)" }
    Unregister-ScheduledTask -TaskName 'Turbo PC - Limpeza mensal' -Confirm:$false -ErrorAction SilentlyContinue
    Voltar-Antigos
    Registrar "Destrava $script:Versao instalado em $dest."
    # a pasta antiga so sai depois que a nova esta pronta
    if ($atual -and $dest -ne $atual -and $aqui -notlike "$atual*") { try { Set-Location $env:SystemRoot; [Environment]::CurrentDirectory=$env:SystemRoot; Remove-Item -LiteralPath $atual -Recurse -Force } catch { Registrar "Pasta antiga não saiu inteira: $($_.Exception.Message)" } }
    # limpa so a versao antiga do proprio programa, e so na pasta dela
    if ($aqui -eq (Join-Path $env:LOCALAPPDATA 'Programs\Turbo_PC')) { foreach ($n in 'TURBO_PC.bat','turbo.ps1') { Remove-Item -LiteralPath (Join-Path $aqui $n) -Force -ErrorAction SilentlyContinue } }
    if ($Atualizar) { Start-Process "$env:SystemRoot\System32\wscript.exe" "`"$(Join-Path $dest 'abrir.vbs')`""; return }
    if ($Tudo) { Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$(Join-Path $dest 'turbo.ps1')`" -JaLimpar"; return }
    Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $dest 'turbo.ps1')`" -Testar"
    Start-Process "$env:SystemRoot\System32\wscript.exe" "`"$(Join-Path $dest 'abrir.vbs')`""
} catch {
    try { Add-Content -LiteralPath (Join-Path $aqui 'erro_instalacao.txt') -Value "$($_.Exception.ToString()) $($_.ScriptStackTrace)" -Encoding UTF8 } catch {}
    [void](Aviso (T 'A instalação falhou.\n\n{1}' $_.Exception.Message))
}
