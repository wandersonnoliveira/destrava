param([switch]$Remover, [switch]$Tudo, [switch]$Atualizar)
# Instala o Destrava em Arquivos de Programas (so administrador consegue apagar de la). Com -Remover, desinstala.
$ErrorActionPreference='Stop'
$aqui=$PSScriptRoot; $dest=Join-Path $env:ProgramFiles 'Turbo PC'
Add-Type -AssemblyName PresentationFramework
if ($Atualizar) { Start-Sleep -Seconds 2 }   # espera a janela antiga fechar
# se a senha digitada foi a de OUTRO usuario, os ajustes iriam pra conta errada
$dono=@(Get-CimInstance Win32_Process -Filter "Name='explorer.exe'" -ErrorAction SilentlyContinue | ForEach-Object { (Invoke-CimMethod -InputObject $_ -MethodName GetOwner).User } | Where-Object { $_ })
if ($dono.Count -and $dono -notcontains $env:USERNAME) {
    [void][Windows.MessageBox]::Show("Entra no Windows com uma conta de administrador e faz por ela.`n`nAqui o administrador é $env:USERNAME e quem está usando é $($dono[0]).",'Destrava'); return
}
if ($Remover) {
    try {
        if ([Windows.MessageBox]::Show("Tirar o Destrava e voltar os ajustes do Windows como eram?`n`nProgramas removidos e arquivos apagados não voltam.",'Destrava','YesNo','Question') -ne 'Yes') { return }
        foreach ($p in @(Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -in 'Destrava','Turbo PC' })) { [void]$p.CloseMainWindow(); [void]$p.WaitForExit(5000) }
        $sobrou=$false
        if (Test-Path -LiteralPath (Join-Path $dest 'turbo.ps1')) {
            . (Join-Path $dest 'turbo.ps1') -SemTela
            Com-Trava { Definir-Vigia $false; Energia-Normal; [void](Desfazer-Ajustes) }; $sobrou = Test-Path -LiteralPath $script:Backup
        }
        foreach ($t in 'Turbo PC - Limpeza automatica','Turbo PC - Modo jogo automatico') { Unregister-ScheduledTask -TaskName $t -Confirm:$false -ErrorAction SilentlyContinue }
        foreach ($p in [Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs')) { Remove-Item -LiteralPath (Join-Path $p 'Destrava.lnk') -Force -ErrorAction SilentlyContinue }
        if ($sobrou) { [void][Windows.MessageBox]::Show("Alguns ajustes não voltaram. Deixei a pasta $dest com a lista deles.",'Destrava'); return }
        Set-Location $env:SystemRoot; [Environment]::CurrentDirectory=$env:SystemRoot
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        [void][Windows.MessageBox]::Show('Destrava removido. Reinicia o PC pra terminar.','Destrava')
    } catch { [void][Windows.MessageBox]::Show("Não consegui remover tudo.`n`n$($_.Exception.Message)",'Destrava') }
    return
}
try {
    foreach ($p in @(Get-Process -Name powershell -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -in 'Destrava','Turbo PC' })) { [void]$p.CloseMainWindow(); [void]$p.WaitForExit(5000) }
    if ([Environment]::OSVersion.Version.Major -lt 10) { throw 'Precisa do Windows 10 ou 11.' }
    if (-not (Test-Path -LiteralPath (Join-Path $aqui 'app\turbo.ps1'))) { throw 'Extrai o arquivo zip inteiro antes de instalar.' }
    [void](New-Item -ItemType Directory -Path $dest -Force)
    Get-Process -Name vigia -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$dest\*" } | ForEach-Object { $_.Kill(); [void]$_.WaitForExit(5000) }
    foreach ($n in 'sem_inicio.txt','deste_pc.txt','repo.txt') { if (Test-Path -LiteralPath (Join-Path $aqui $n)) { Copy-Item -LiteralPath (Join-Path $aqui $n) -Destination $dest -Force } }
    foreach ($n in 'turbo.ps1','tela.xaml','abrir.vbs','automatico.vbs','turbo.ico','vigia.cs','sinais.txt','clique.wav','comeco.wav','item.wav','pronto.wav','alerta.wav') { Copy-Item -LiteralPath (Join-Path $aqui "app\$n") -Destination (Join-Path $dest $n) -Force }
    foreach ($n in 'backup_ajustes.json','plano_anterior.txt') {
        $o=Join-Path $aqui $n; $d=Join-Path $dest $n
        if (-not (Test-Path -LiteralPath $o)) { $o=Join-Path $env:LOCALAPPDATA "Programs\Turbo_PC\$n" }
        if ((Test-Path -LiteralPath $o) -and -not (Test-Path -LiteralPath $d)) { Move-Item -LiteralPath $o -Destination $d }
    }
    foreach ($n in 'instalar.ps1','DESINSTALAR.bat') { Copy-Item -LiteralPath (Join-Path $aqui $n) -Destination $dest -Force }
    $w=New-Object -ComObject WScript.Shell
    foreach ($p in [Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs')) { Remove-Item -LiteralPath (Join-Path $p ('Turbo'+' PC.lnk')) -Force -ErrorAction SilentlyContinue }
    foreach ($p in [Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('Programs')) { try {
        $k=$w.CreateShortcut((Join-Path $p 'Destrava.lnk'))
        $k.TargetPath="$env:SystemRoot\System32\wscript.exe"; $k.Arguments="`"$(Join-Path $dest 'abrir.vbs')`""
        $k.WorkingDirectory=$dest; $k.IconLocation="$(Join-Path $dest 'turbo.ico'),0"; $k.Description='Otimiza e limpa o PC'; $k.Save()
    } catch {} }
    . (Join-Path $dest 'turbo.ps1') -SemTela
    if (-not (Test-Path -LiteralPath $script:Freq)) { Definir-Automatico 7 } else { Definir-Automatico (Frequencia) }
    # o vigia e montado aqui mesmo, a partir do codigo aberto em vigia.cs
    try {
    Add-Type -TypeDefinition ([IO.File]::ReadAllText((Join-Path $dest 'vigia.cs'))) -OutputAssembly (Join-Path $dest 'vigia.exe') -OutputType WindowsApplication
    if (-not (Get-ScheduledTask -TaskName $script:TarefaJogo -ErrorAction SilentlyContinue) -or (Vigia-Ligado)) { Definir-Vigia $true }
    } catch { Registrar "Modo jogo automático indisponível neste PC: $($_.Exception.Message)" }
    Unregister-ScheduledTask -TaskName 'Turbo PC - Limpeza mensal' -Confirm:$false -ErrorAction SilentlyContinue
    Voltar-Antigos
    Registrar 'Destrava instalado.'
    # limpa so a versao antiga do proprio programa, e so na pasta dela
    if ($aqui -eq (Join-Path $env:LOCALAPPDATA 'Programs\Turbo_PC')) { foreach ($n in 'TURBO_PC.bat','turbo.ps1') { Remove-Item -LiteralPath (Join-Path $aqui $n) -Force -ErrorAction SilentlyContinue } }
    if ($Atualizar) { Start-Process "$env:SystemRoot\System32\wscript.exe" "`"$(Join-Path $dest 'abrir.vbs')`""; return }
    if ($Tudo) { Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$(Join-Path $dest 'turbo.ps1')`" -JaLimpar"; return }
    Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$(Join-Path $dest 'turbo.ps1')`" -Testar"
    Start-Process "$env:SystemRoot\System32\wscript.exe" "`"$(Join-Path $dest 'abrir.vbs')`""
} catch {
    try { Add-Content -LiteralPath (Join-Path $aqui 'erro_instalacao.txt') -Value "$($_.Exception.ToString())" -Encoding UTF8 } catch {}
    [void][Windows.MessageBox]::Show("A instalação falhou.`n`n$($_.Exception.Message)",'Destrava')
}
