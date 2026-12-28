# Destrava - Windows 10 / PowerShell 5.1
# Nao mexe em: antivirus, firewall, Windows Update, drivers, OBS e jogos.
param([switch]$SemTela, [switch]$Automatico, [switch]$Testar, [switch]$JaLimpar)
$ErrorActionPreference = 'Stop'
$env:LIB = $null   # resto de Visual Studio antigo quebra a compilacao
$script:Pasta  = $PSScriptRoot
$script:Backup = Join-Path $script:Pasta 'backup_ajustes.json'
$script:Plano  = Join-Path $script:Pasta 'plano_anterior.txt'
$script:Freq = Join-Path $script:Pasta 'frequencia.txt'
$script:NaoRefazer = Join-Path $script:Pasta 'nao_refazer.txt'
$script:Ultima = Join-Path $script:Pasta 'ultima_limpeza.txt'
$script:Dados  = Join-Path $env:LOCALAPPDATA 'Programs\Turbo_PC'   # so relatorios, pro Claude ler
if (-not (Test-Path -LiteralPath $script:Dados)) { [void](New-Item -ItemType Directory -Path $script:Dados -Force) }
$script:Log    = Join-Path $script:Dados 'historico.txt'
$script:Ana    = Join-Path $script:Dados 'analise_windows.txt'
$script:Var    = Join-Path $script:Dados 'varredura_discos.txt'
$script:Drv    = Join-Path $script:Dados 'drivers.txt'

function Registrar([string]$t) {
    $l = '{0:dd/MM/yyyy HH:mm:ss}  {1}' -f (Get-Date), $t
    try { Add-Content -LiteralPath $script:Log -Value $l -Encoding UTF8 } catch {}
    if ($global:Sync) { $global:Sync.Msgs.Enqueue(@{ Texto=$t }) }
}
function Gravar([string]$t) { try { Add-Content -LiteralPath $script:Log -Value ('{0:dd/MM/yyyy HH:mm:ss}  {1}' -f (Get-Date), $t) -Encoding UTF8 } catch {} }
function Tamanho([double]$b) {
    if ($b -ge 1GB) { '{0:N1} GB' -f ($b/1GB) } else { '{0:N0} MB' -f ($b/1MB) }
}

# ---------- LIMPEZA ----------
# Nao entra em atalhos de pasta (junction/symlink) e ignora tudo com menos de 2 dias.
# Cache de shader NUNCA e apagado: sem ele todo jogo remonta tudo na proxima abertura. Vale pra NVIDIA, AMD, Intel, DirectX, Steam e Vodka,
# em qualquer lugar do disco, inclusive o antigo da NVIDIA que ficava dentro dos temporarios (Temp\NVIDIA Corporation\NV_Cache).
$script:SoShader = '(?i)\\(DX(9|11|12)?Cache|DxcCache|GLCache|OglCache|VkCache|VulkanCache|NV_Cache|PerDriverVersion|D3DSCache|OptixCache|ComputeCache|app\.skuza\.vodka|[^\\]*(shader|pipeline|pso)[ _.-]?(pre)?cache[^\\]*)(\\|$)'
function Eh-Shader([string]$c) { $c -match $script:SoShader }
function Arquivos-Velhos([string]$raiz, [int]$dias = 2) {
    if (-not $raiz -or (Eh-Shader $raiz) -or -not (Test-Path -LiteralPath $raiz)) { return }
    $corte = (Get-Date).AddDays(-$dias)
    $fila = New-Object System.Collections.Queue
    $fila.Enqueue($raiz)
    while ($fila.Count -gt 0) {
        $dir = $fila.Dequeue()
        foreach ($i in @(Get-ChildItem -LiteralPath $dir -Force -ErrorAction SilentlyContinue)) {
            if ($i.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if (Eh-Shader $i.FullName) { continue }
            if ($i.PSIsContainer) { $fila.Enqueue($i.FullName) }
            elseif ($i.LastWriteTime -lt $corte -and $i.CreationTime -lt $corte) { $i }
        }
    }
}
function Alvos-Limpeza {
    $w=$env:SystemRoot
    @(
        [pscustomobject]@{ Nome='Temporários do seu usuário'; Dias=2; Caminho=(Join-Path $env:LOCALAPPDATA 'Temp') }
        [pscustomobject]@{ Nome='Temporários do Windows'; Dias=2; Caminho=(Join-Path $w 'Temp') }
        [pscustomobject]@{ Nome='Restos de programas que travaram'; Dias=2; Caminho=(Join-Path $env:LOCALAPPDATA 'CrashDumps') }
        [pscustomobject]@{ Nome='Relatórios de erro do Windows'; Dias=2; Caminho=(Join-Path $env:ProgramData 'Microsoft\Windows\WER') }
        [pscustomobject]@{ Nome='Registros de travamento da placa de vídeo'; Dias=2; Caminho=(Join-Path $w 'LiveKernelReports') }
        [pscustomobject]@{ Nome='Registros de tela azul'; Dias=2; Caminho=(Join-Path $w 'Minidump') }
        [pscustomobject]@{ Nome='Instaladores velhos de driver NVIDIA'; Dias=2; Caminho=(Join-Path $env:SystemDrive '\NVIDIA\DisplayDriver') }
    )
}
function Limpar-Alvo($alvo) {
    $lib = 0.0
    foreach ($f in @(Arquivos-Velhos $alvo.Caminho $alvo.Dias)) {
        $t = $f.Length
        try { Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop; $lib += $t } catch {}
    }
    $lib
}

# ---------- INICIALIZACAO (mesmo metodo do Gerenciador de Tarefas) ----------
$script:Aprov = 'Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved'
# Ficam instalados, mas so abrem quando o dono quiser.
$script:SemAutoInicio = 'Wise ?Memory|ClearStandby|EmptyStandby'
$x = Join-Path $PSScriptRoot 'sem_inicio.txt'   # preferencia de cada PC, uma expressao por linha
if (Test-Path -LiteralPath $x) { foreach ($l in @(Get-Content -LiteralPath $x -Encoding UTF8)) { if ($l.Trim()) { try { [void][regex]$l.Trim(); $script:SemAutoInicio += '|' + $l.Trim() } catch {} } } }
function Itens-Inicio {
    $fontes = @(
        @{ H='HKEY_CURRENT_USER';  K='Software\Microsoft\Windows\CurrentVersion\Run'; A='Run' }
        @{ H='HKEY_LOCAL_MACHINE'; K='Software\Microsoft\Windows\CurrentVersion\Run'; A='Run' }
        @{ H='HKEY_LOCAL_MACHINE'; K='Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'; A='Run32' }
    )
    foreach ($f in $fontes) {
        $k = Get-Item -LiteralPath "Registry::$($f.H)\$($f.K)" -ErrorAction SilentlyContinue
        if (-not $k) { continue }
        foreach ($n in $k.GetValueNames()) {
            if ($n) { Novo-Item $n "$($k.GetValue($n))" "$($f.H)\$script:Aprov\$($f.A)" }
        }
    }
    $pastas = @(
        @{ H='HKEY_CURRENT_USER';  P=[Environment]::GetFolderPath('Startup') }
        @{ H='HKEY_LOCAL_MACHINE'; P=[Environment]::GetFolderPath('CommonStartup') }
    )
    foreach ($p in $pastas) {
        if (-not $p.P -or -not (Test-Path -LiteralPath $p.P)) { continue }
        foreach ($a in @(Get-ChildItem -LiteralPath $p.P -File | Where-Object Name -ne 'desktop.ini')) {
            Novo-Item $a.Name $a.FullName "$($p.H)\$script:Aprov\StartupFolder"
        }
    }
    # Programas que abrem por tarefa agendada nao aparecem no Gerenciador de Tarefas.
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object { $_.TaskPath -notlike '\Microsoft\*' })) {
        $noLogon = @($t.Triggers | Where-Object { $_ -and $_.CimClass.CimClassName -in 'MSFT_TaskLogonTrigger','MSFT_TaskBootTrigger' }).Count
        if ($noLogon -or $t.TaskName -match $script:SemAutoInicio) {
            [pscustomobject]@{ Nome=$t.TaskName; Comando="tarefa agendada: $(@($t.Actions | ForEach-Object { $_.Execute }) -join ' ')"; Chave="TAREFA|$($t.TaskPath)"; Ligado=("$($t.State)" -ne 'Disabled') }
        }
    }
}
function Novo-Item($nome, $cmd, $chave) {
    $v = [Microsoft.Win32.Registry]::GetValue($chave, $nome, $null)
    [pscustomobject]@{ Nome=$nome; Comando=$cmd; Chave=$chave; Ligado=(Esta-Ligado $v) }
}
function Esta-Ligado($v) { ($null -eq $v) -or (@($v).Count -eq 0) -or ((@($v)[0] -band 1) -eq 0) }
function Definir-Inicio($item, [bool]$ligar) {
    if ($item.Chave -like 'TAREFA|*') {
        $c = $item.Chave.Substring(7)
        if ($ligar) { [void](Enable-ScheduledTask -TaskPath $c -TaskName $item.Nome) } else {
            # programa aberto religa a propria tarefa: fecha o ajudante antes
            $exe="$($item.Comando)" -replace '^tarefa agendada: ','' -replace '"',''
            if ($exe -match '^(.+?\.exe)' -and $exe -notlike "$env:SystemRoot*") { $q=$Matches[1]; Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $q } | Stop-Process -Force -ErrorAction SilentlyContinue }
             [void](Disable-ScheduledTask -TaskPath $c -TaskName $item.Nome) }
        return
    }
    $b = New-Object byte[] 12
    $b[0] = $(if ($ligar) { 2 } else { 3 })
    [Microsoft.Win32.Registry]::SetValue($item.Chave, $item.Nome, $b, [Microsoft.Win32.RegistryValueKind]::Binary)
}

# ---------- APPS QUE VEM COM O WINDOWS ----------
$script:Extras = [ordered]@{
    'Microsoft.BingNews'='Notícias'; 'Microsoft.BingWeather'='Clima'; 'Microsoft.GetHelp'='Obter Ajuda'
    'Microsoft.Getstarted'='Dicas'; 'Microsoft.MicrosoftSolitaireCollection'='Paciência (Solitaire)'
    'Microsoft.MixedReality.Portal'='Portal de Realidade Misturada'; 'Microsoft.Microsoft3DViewer'='Visualizador 3D'
    'Microsoft.Print3D'='Print 3D'; 'Microsoft.MSPaint'='Paint 3D (o Paint normal fica)'
    'Microsoft.People'='Pessoas'; 'Microsoft.WindowsMaps'='Mapas'; 'Microsoft.WindowsFeedbackHub'='Hub de Comentários'
    'Microsoft.549981C3F5F10'='Cortana'; 'Microsoft.SkypeApp'='Skype'; 'Microsoft.MicrosoftOfficeHub'='Propaganda do Office'
    'Microsoft.Messaging'='Mensagens'; 'Microsoft.OneConnect'='Planos Móveis'; 'Microsoft.Wallet'='Carteira'
    'Microsoft.ZuneVideo'='Filmes e TV'; 
    'Microsoft.Office.OneNote'='OneNote'; 'microsoft.windowscommunicationsapps'='Email e Calendário'; 'Microsoft.ZuneMusic'='Groove Música'
    'Microsoft.PowerAutomateDesktop'='Power Automate'; 'Clipchamp.Clipchamp'='Clipchamp'; 'Microsoft.WindowsSoundRecorder'='Gravador de Voz'
    'Microsoft.XboxApp'='Xbox antigo'; 'Microsoft.XboxGameOverlay'='Resto da barra do Xbox'; 'Microsoft.XboxSpeechToTextOverlay'='Legendas do Xbox'; 'Microsoft.Copilot'='Copilot'; 'Microsoft.Windows.DevHome'='Dev Home'; 'Microsoft.BingSearch'='Busca do Bing'
    'king.com.CandyCrushSaga'='Candy Crush'; 'king.com.CandyCrushSodaSaga'='Candy Crush Soda'
}
function Apps-Instalados {
    foreach ($id in $script:Extras.Keys) {
        if ($id -eq 'Microsoft.XboxGameOverlay' -and -not (Cpu-Sem-Barra)) { continue }
        if (Get-AppxPackage -Name $id -ErrorAction SilentlyContinue) {
            [pscustomobject]@{ Id=$id; Nome=$script:Extras[$id] }
        }
    }
}

# ---------- AJUSTES ----------
$cv = 'HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion'
$sv = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services'
$po = 'HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Microsoft'
$script:Ajustes = @(
    @{ Nome='Desligar a telemetria (Windows mandando dados de uso pra Microsoft)'; Marcado=$true
       MinBuild=22000   # no Windows 10 as atualizacoes estendidas de seguranca dependem deste servico
       V=@(,@("$sv\DiagTrack",'Start',4))
       T=@('\Microsoft\Windows\Application Experience\|Microsoft Compatibility Appraiser') }
    @{ Nome='Desligar tarefas que mandam dados de uso'; Marcado=$true
       V=@(,@("$sv\dmwappushservice",'Start',4))
       T=@('\Microsoft\Windows\Application Experience\|ProgramDataUpdater',
           '\Microsoft\Windows\Customer Experience Improvement Program\|Consolidator',
           '\Microsoft\Windows\Customer Experience Improvement Program\|UsbCeip',
           '\Microsoft\Windows\DiskDiagnostic\|Microsoft-Windows-DiskDiagnosticDataCollector',
           '\Microsoft\Windows\Feedback\Siuf\|DmClient',
           '\Microsoft\Windows\Feedback\Siuf\|DmClientOnScenarioDownload',
           '\Microsoft\Windows\Maps\|MapsUpdateTask', '\Microsoft\Windows\Maps\|MapsToastTask') }
    @{ Nome='Desligar serviços que quase ninguém usa: carteira, telefonia, testes do Windows'; Marcado=$true
       V=@(@("$sv\WalletService",'Start',4), @("$sv\PhoneSvc",'Start',4), @("$sv\wisvc",'Start',4), @("$sv\AJRouter",'Start',4),
           @("$sv\WMPNetworkSvc",'Start',4), @("$sv\RemoteRegistry",'Start',4)) }
    @{ Nome='Juntar os processos svchost do Windows (de uns 70 pra uns 20)'; Marcado=$true
       Se={ -not (Get-AppxPackage -Name 'Microsoft.GamingApp' -ErrorAction SilentlyContinue) }   # pode atrapalhar os servicos do app Xbox
       V=@(,@('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control','SvcHostSplitThresholdInKB',2147483647)) }
    @{ Nome='Dar mais processador pra jogo, som e vídeo (reserva do Windows cai de 20% pra 10%)'; Marcado=$true
       V=@(,@('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion\Multimedia\SystemProfile','SystemResponsiveness',10)) }
    @{ Nome='Não deixar o Windows pôr freio em programa que trava'; Marcado=$true
       V=@(,@('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\FTH','Enabled',0)) }
    @{ Nome='Desligar o assistente de compatibilidade e os relatórios de erro'; Marcado=$true
       V=@(@("$sv\PcaSvc",'Start',4), @("$po\Windows\AppCompat",'DisablePCA',1), @('HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows\Windows Error Reporting','Disabled',1))
       T=@('\Microsoft\Windows\Autochk\|Proxy','\Microsoft\Windows\Windows Error Reporting\|QueueReporting') }
    @{ Nome='Não deixar a manutenção do Windows ligar o PC sozinha'; Marcado=$true
       V=@(,@("$po\Windows\Task Scheduler\Maintenance",'WakeUp',0)) }
    @{ Nome='Desligar a barra de jogos do Xbox'; Marcado=$true
       Se={ Cpu-Sem-Barra }   # em Intel com nucleos mistos e Ryzen X3D de dois blocos ela ajuda: la fica ligada
       V=@(@('HKEY_CURRENT_USER\Software\Microsoft\GameBar','UseNexusForGameBarEnabled',0), @('HKEY_CURRENT_USER\System\GameConfigStore','GameDVR_Enabled',0), @("$cv\GameDVR",'AppCaptureEnabled',0), @('HKEY_CURRENT_USER\Software\Microsoft\GameBar','ShowStartupPanel',0), @("$po\Windows\GameDVR",'AllowGameDVR',0)) }
    @{ Nome='Desligar servidores que PC comum não usa (site IIS, filas MSMQ, compartilhamento .NET)'; Marcado=$true
       Se={ $s=Get-Service -Name W3SVC -ErrorAction SilentlyContinue; -not ($s -and "$($s.Status)" -eq 'Running') -and -not (Get-Command Get-IscsiTarget -ErrorAction SilentlyContinue | ForEach-Object { try { @(Get-IscsiTarget -ErrorAction Stop).Count } catch { 0 } } | Where-Object { $_ }) }   # quem hospeda site nao perde nada
       V=@(@("$sv\AppHostSvc",'Start',4), @("$sv\WAS",'Start',4), @("$sv\MSMQ",'Start',4), @("$sv\MSMQTriggers",'Start',4),
           @("$sv\NetMsmqActivator",'Start',4), @("$sv\NetPipeActivator",'Start',4), @("$sv\NetTcpActivator",'Start',4), @("$sv\NetTcpPortSharing",'Start',4), @("$sv\MSiSCSI",'Start',3)) }
    @{ Nome='Desligar a sincronização de contatos, email e calendário do Windows (você não tem o app Email)'; Marcado=$true
       Se={ -not (Get-AppxPackage -Name 'microsoft.windowscommunicationsapps' -ErrorAction SilentlyContinue) }
       V=@(@("$sv\OneSyncSvc",'Start',4), @("$sv\PimIndexMaintenanceSvc",'Start',4), @("$sv\UserDataSvc",'Start',4), @("$sv\UnistoreSvc",'Start',4), @("$sv\MessagingService",'Start',4)) }
    @{ Nome='Desligar tarefas escondidas de diagnóstico, instalação remota e assistência'; Marcado=$true; V=@()
       T=@('\Microsoft\Windows\Application Experience\|MareBackup', '\Microsoft\Windows\Application Experience\|PcaPatchDbTask', '\Microsoft\Windows\Application Experience\|PcaWallpaperAppDetect',
           '\Microsoft\Windows\DiskFootprint\|Diagnostics', '\Microsoft\Windows\Flighting\FeatureConfig\|UsageDataFlushing', '\Microsoft\Windows\Flighting\FeatureConfig\|UsageDataReporting',
           '\Microsoft\Windows\PI\|Sqm-Tasks', '\Microsoft\Windows\PushToInstall\|LoginCheck', '\Microsoft\Windows\PushToInstall\|Registration',
           '\Microsoft\Windows\RemoteAssistance\|RemoteAssistanceTask', '\Microsoft\Windows\Speech\|SpeechModelDownloadTask') }
    @{ Nome='Desligar a sincronização de jogos do Xbox (só sem o app Xbox)'; Marcado=$true; V=@()
       Se={ -not (Get-AppxPackage -Name 'Microsoft.GamingApp' -ErrorAction SilentlyContinue) }
       T=@('\Microsoft\XblGameSave\|XblGameSaveTask') }
    @{ Nome='Desligar localização e NFC (só em PC de mesa)'; Marcado=$true; SoMesa=$true
       V=@(@("$sv\lfsvc",'Start',4), @("$sv\SEMgrSvc",'Start',4)) }
    @{ Nome='Tirar Cortana, Bing e notícias do menu Iniciar e da barra'; Marcado=$true
       V=@(@('HKEY_CURRENT_USER\Software\Policies\Microsoft\Windows\Explorer','DisableSearchBoxSuggestions',1),
           @("$cv\Search",'BingSearchEnabled',0),
           @("$po\Windows\Windows Search",'AllowCortana',0), @("$po\Windows\Windows Feeds",'EnableFeeds',0), @("$po\Dsh",'AllowNewsAndInterests',0)) }
    @{ Nome='Windows Update não usa mais tua internet pra enviar atualização pra outros PCs'; Marcado=$true
       V=@(,@("$po\Windows\DeliveryOptimization",'DODownloadMode',0)) }
    @{ Nome='Edge e Chrome param de rodar escondidos depois de fechados'; Marcado=$true
       V=@(@("$po\Edge",'StartupBoostEnabled',0), @("$po\Edge",'BackgroundModeEnabled',0),
           @('HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Google\Chrome','BackgroundModeEnabled',0)) }
    @{ Nome='Parar o histórico de atividades do Windows'; Marcado=$true
       V=@(@("$po\Windows\System",'PublishUserActivities',0), @("$po\Windows\System",'UploadUserActivities',0)) }
    @{ Nome='Tirar a IA de 4 GB que o Chrome e o Edge baixam escondido'; Marcado=$true
       V=@(@('HKEY_LOCAL_MACHINE\SOFTWARE\Policies\Google\Chrome','GenAILocalFoundationalModelSettings',1), @("$po\Edge",'GenAILocalFoundationalModelSettings',1)) }
    @{ Nome='Desligar Copilot, Recall e a barra lateral do Edge'; Marcado=$true
       V=@(@('HKEY_CURRENT_USER\Software\Policies\Microsoft\Windows\WindowsCopilot','TurnOffWindowsCopilot',1), @("$po\Windows\WindowsCopilot",'TurnOffWindowsCopilot',1),
           @("$po\Windows\WindowsAI",'DisableAIDataAnalysis',1), @("$po\Windows\WindowsAI",'TurnOffSavingSnapshots',1), @("$po\Edge",'HubsSidebarEnabled',0)) }
    @{ Nome='Tirar o resto das propagandas: tela de bloqueio, Configurações, Explorador e avisos sugeridos'; Marcado=$true
       V=@(@("$cv\ContentDeliveryManager",'SubscribedContent-310093Enabled',0), @("$cv\ContentDeliveryManager",'SubscribedContent-338387Enabled',0), @("$cv\ContentDeliveryManager",'SubscribedContent-338388Enabled',0),
           @("$cv\ContentDeliveryManager",'SubscribedContent-338393Enabled',0), @("$cv\ContentDeliveryManager",'SubscribedContent-353694Enabled',0), @("$cv\ContentDeliveryManager",'SubscribedContent-353696Enabled',0),
           @("$cv\ContentDeliveryManager",'PreInstalledAppsEnabled',0), @("$cv\ContentDeliveryManager",'OemPreInstalledAppsEnabled',0), @("$cv\Explorer\Advanced",'ShowSyncProviderNotifications',0), @("$cv\Explorer\Advanced",'Start_IrisRecommendations',0),
           @("$cv\UserProfileEngagement",'ScoobeSystemSettingEnabled',0), @("$cv\Notifications\Settings\Windows.SystemToast.Suggested",'Enabled',0)) }
    @{ Nome='Não deixar a placa-mãe e os acessórios instalarem programa sozinhos'; Marcado=$true
       V=@(@('HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Session Manager','DisableWpbtExecution',1), @("$po\Windows\Device Metadata",'PreventDeviceMetadataFromNetwork',1)) }
    @{ Nome='Desligar a impressora (só marca se não imprime nem salva em PDF)'; Marcado=$false
       V=@(,@("$sv\Spooler",'Start',4)) }
    @{ Nome='Desligar serviços inúteis: mapas offline, modo vitrine de loja, fax'; Marcado=$true
       V=@(@("$sv\MapsBroker",'Start',4), @("$sv\RetailDemo",'Start',4), @("$sv\Fax",'Start',4)) }
    @{ Nome='Desligar a indexação de arquivos (a busca do Windows fica mais lenta)'; Marcado=$false
       V=@(,@("$sv\WSearch",'Start',4)) }
    @{ Nome='Desligar a gravação escondida do Xbox'; Marcado=$true; V=@(
        ,@("$cv\GameDVR",'HistoricalCaptureEnabled',0)) }
    @{ Nome='Tirar propagandas, dicas e apps instalados sozinhos'; Marcado=$true; V=@(
        @("$po\Windows\CloudContent",'DisableWindowsConsumerFeatures',1),
        @("$cv\ContentDeliveryManager",'SilentInstalledAppsEnabled',0),
        @("$cv\ContentDeliveryManager",'SystemPaneSuggestionsEnabled',0),
        @("$cv\ContentDeliveryManager",'SoftLandingEnabled',0),
        @("$cv\ContentDeliveryManager",'SubscribedContent-338389Enabled',0)) }
    @{ Nome='Tirar a transparência das janelas (deixa a GPU mais livre)'; Marcado=$false; V=@(
        ,@("$cv\Themes\Personalize",'EnableTransparency',0)) }
    @{ Nome='Impedir apps da Loja de rodar escondidos (pode cortar notificações deles)'; Marcado=$false; V=@(
        ,@("$cv\BackgroundAccessApplications",'GlobalUserDisabled',1)) }
)
function Vale-Aqui($a) { if (-not $a.Se) { return $true }; try { [bool](& $a.Se) } catch { $false } }
# a limpeza automatica so refaz o que o dono ja mandou fazer com um clique
function Ja-Aprovado($a) {
    $k=@{}; foreach ($b in @(Ler-Backup)) { $k["$($b.Chave)|$($b.Nome)"]=1 }
    foreach ($v in $a.V) { if ($k["$($v[0])|$($v[1])"]) { return $true } }; foreach ($t in @($a.T | Where-Object { $_ })) { if ($k["TAREFA|$t"]) { return $true } }
    $false
}
function Cpu-Sem-Barra([string]$n="$((Get-CimInstance Win32_Processor | Select-Object -First 1).Name)") {
    if ($n -match 'Ryzen') { return ($n -notmatch '(7900|7950|9900|9950)X3D|HX3D|AI \d') }
    $n -match 'i[3579]-([2-9]\d{3}[A-Z]*\b|1[01]\d{3})'
}
function Ler-Backup {
    if (Test-Path -LiteralPath $script:Backup) {
        $j = Get-Content -LiteralPath $script:Backup -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($x in $j) { $x }
    }
}
# Servico que nao existe neste Windows e pulado, nunca criado.
function Valores($aj) {
    foreach ($v in $aj.V) {
        if ($v[0] -like '*\Services\*' -and $null -eq [Microsoft.Win32.Registry]::GetValue($v[0], 'Start', $null)) { continue }
        [pscustomobject]@{ K=$v[0]; N=$v[1]; D=$v[2] }
    }
}
function Tarefas-Ligadas($aj) {
    foreach ($t in @($aj.T | Where-Object { $_ })) {
        $c, $n = $t -split '\|'
        $x = Get-ScheduledTask -TaskPath $c -TaskName $n -ErrorAction SilentlyContinue
        if ($x -and "$($x.State)" -ne 'Disabled') { $t }
    }
}
function Aplicado($aj) {
    if (@(Tarefas-Ligadas $aj).Count) { return $false }
    foreach ($v in (Valores $aj)) { if ([Microsoft.Win32.Registry]::GetValue($v.K, $v.N, $null) -ne $v.D) { return $false } }
    $true
}
function Aplicar-Ajuste($aj) {
    $bk = @(Ler-Backup)
    $tar = @(Tarefas-Ligadas $aj)
    foreach ($t in $tar) { if (-not ($bk | Where-Object { $_.Chave -eq 'TAREFA' -and $_.Nome -eq $t })) { $bk += [pscustomobject]@{ Chave='TAREFA'; Nome=$t; Antes=1 } } }
    foreach ($v in (Valores $aj)) {
        # guarda so o valor ORIGINAL; clicar duas vezes nao estraga o desfazer
        if (-not ($bk | Where-Object { $_.Chave -eq $v.K -and $_.Nome -eq $v.N })) {
            $bk += [pscustomobject]@{ Chave=$v.K; Nome=$v.N; Antes=[Microsoft.Win32.Registry]::GetValue($v.K, $v.N, $null) }
        }
    }
    ConvertTo-Json -InputObject @($bk) -Depth 4 | Set-Content -LiteralPath $script:Backup -Encoding UTF8
    foreach ($t in $tar) { $c, $n = $t -split '\|'; [void](Disable-ScheduledTask -TaskPath $c -TaskName $n) }
    foreach ($v in (Valores $aj)) {
        [Microsoft.Win32.Registry]::SetValue($v.K, $v.N, [int]$v.D, [Microsoft.Win32.RegistryValueKind]::DWord)
    }
}
# Cada item e desfeito sozinho: se um falhar, os outros voltam e so o que falhou fica guardado.
function Salvar-Backup($l) {
    if (@($l).Count) { ConvertTo-Json -InputObject @($l) -Depth 4 | Set-Content -LiteralPath $script:Backup -Encoding UTF8 }
    else { Remove-Item -LiteralPath $script:Backup -Force -ErrorAction SilentlyContinue }
}
function Desfazer-Ajustes([object[]]$So=$null) {
    $n=0; $falhou=@(); $todos=@(Ler-Backup)
    if ($null -ne $So) { $falhou=@($todos | Where-Object { $So -notcontains $_ -and -not (@($So | ForEach-Object { "$($_.Chave)|$($_.Nome)" }) -contains "$($_.Chave)|$($_.Nome)") }); $todos=$So }
    foreach ($b in $todos) {
        try {
            if ($b.Chave -eq 'HIBERNAR') { Energia /hibernate on; if ($LASTEXITCODE -ne 0) { throw 'a hibernação não voltou' } }
            elseif ($b.Chave -eq 'INICIO' -and "$($b.Antes)" -like 'TAREFA|*' -and -not (Get-ScheduledTask -TaskPath "$($b.Antes)".Substring(7) -TaskName $b.Nome -ErrorAction SilentlyContinue)) { }
            elseif ($b.Chave -eq 'INICIO') { Definir-Inicio ([pscustomobject]@{ Nome=$b.Nome; Chave=$b.Antes }) $true }
            elseif ($b.Chave -eq 'TAREFA') {
                $c, $m = $b.Nome -split '\|'
                if (Get-ScheduledTask -TaskPath $c -TaskName $m -ErrorAction SilentlyContinue) { [void](Enable-ScheduledTask -TaskPath $c -TaskName $m) }
            }
            elseif ($null -eq $b.Antes) { Remove-ItemProperty -LiteralPath "Registry::$($b.Chave)" -Name $b.Nome -ErrorAction SilentlyContinue }
            else { [Microsoft.Win32.Registry]::SetValue($b.Chave, $b.Nome, [int]$b.Antes, [Microsoft.Win32.RegistryValueKind]::DWord) }
            $n++
        } catch { $falhou += $b; Registrar "ERRO ao desfazer $($b.Nome): $($_.Exception.Message)" }
    }
    Salvar-Backup $falhou
    if ($null -eq $So) { Set-Content -LiteralPath $script:NaoRefazer -Value 'O dono desfez os ajustes: a limpeza automatica nao pode refazer.' }
    $n
}

# Ao atualizar o programa: o que versoes antigas mudaram e esta nao muda mais volta ao original.
function Voltar-Antigos {
    $vale=@{}
    foreach ($a in $script:Ajustes) {
        if ($a.MinBuild -and [Environment]::OSVersion.Version.Build -lt $a.MinBuild) { continue }
        foreach ($v in $a.V) { $vale["$($v[0])|$($v[1])"]=1 }; foreach ($t in @($a.T | Where-Object { $_ })) { $vale["TAREFA|$t"]=1 }
    }
    $fora=@(Ler-Backup | Where-Object { $_.Chave -notin 'INICIO','HIBERNAR' -and -not $vale["$($_.Chave)|$($_.Nome)"] })
    if ($fora.Count) { [void](Desfazer-Ajustes $fora); Registrar "Voltou ao original: $($fora.Nome -join ', ')" }
}

# ---------- FECHAR PROGRAMAS ----------
# Nunca fecha, nunca aparece na lista: sistema, live, audio, microfone, teclado, mesa.
$script:Protegidos = 'explorer','obs64','obs32','powershell','pwsh','cmd','conhost','claude','TextInputHost','ApplicationFrameHost','SystemSettings','ShellExperienceHost','StartMenuExperienceHost','SearchApp','SecurityHealth*',
    'SteelSeries*','fifine*','Voicemod*','voicemeeter*','NVIDIA*','nv*','RTX*','Krisp*','RtHDV*','RAV*','Realtek*','Aula*','Razer*','Logi*','lghub*','iCUE*','Corsair*','NGENUITY*','HyperX*','Elgato*','StreamDeck*','Streamlabs*','GoXLR*','Equalizer*','Armoury*','MSI*','vigia','TikFinity*','LivePix*','Streamtoearn*','YouTube Music*','youtube-music*','EMEET*','AMD*','Radeon*','*AntiCheat*','EAC*','BEService*','vgc','vgtray'
function Protegido([string]$n) { foreach ($p in $script:Protegidos) { if ($n -like $p) { return $true } }; $false }

# Quem esta com microfone ou camera ABERTOS agora (o Windows marca Stop = 0 enquanto usa).
function Usando-Microfone {
    foreach ($q in 'microphone','webcam') {
        $r = "HKCU:\Software\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\$q"
        foreach ($k in @(Get-ChildItem -LiteralPath $r -ErrorAction SilentlyContinue) + @(Get-ChildItem -LiteralPath "$r\NonPackaged" -ErrorAction SilentlyContinue)) {
            $a = $k.GetValue('LastUsedTimeStart'); $b = $k.GetValue('LastUsedTimeStop')
            if ($a -and $null -ne $b -and $b -eq 0) {
                $n=(($k.PSChildName -split '#')[-1]) -replace '\.exe$',''
                # programa que travou deixa o registro aberto pra sempre: so vale se o uso comecou depois que ele abriu
                $ps=@(Get-Process -Name $n -ErrorAction SilentlyContinue)
                if (-not $ps.Count) { if ($k.PSParentPath -notlike '*NonPackaged') { $n }; continue }
                $ini=$null; foreach ($p in $ps) { try { if ($null -eq $ini -or $p.StartTime -lt $ini) { $ini=$p.StartTime } } catch {} }
                if ($null -eq $ini -or [DateTime]::FromFileTime([long]$a) -ge $ini) { $n }
            }
        }
    }
}
# Chamada de voz abre porta UDP, mesmo com o mic mutado. Na duvida, considera em uso.
function Em-Chamada([string]$nome) {
    $mic=@(Usando-Microfone)
    if ($mic -contains $nome -or ($nome -like '*teams*' -and @($mic | Where-Object { $_ -like '*Teams*' }).Count) -or @($mic | Where-Object { $_ -like "*$nome*" }).Count) { return $true }
    try {
        $ids = @(Get-Process -Name "$nome*" -ErrorAction SilentlyContinue).Id
        @(Get-NetUDPEndpoint -ErrorAction Stop | Where-Object { $ids -contains $_.OwningProcess -and $_.LocalPort -notin 0,1900,5353 }).Count -gt 0
    } catch { $true }
}
function Programas-Abertos {
    $sessao = (Get-Process -Id $PID).SessionId
    $win = "$env:SystemRoot\*"
    Get-Process | Where-Object { $_.SessionId -eq $sessao -and $_.Path -and $_.Path -notlike $win -and -not (Protegido $_.ProcessName) } |
        Group-Object ProcessName | ForEach-Object {
            [pscustomobject]@{ Nome=$_.Name; Ram=($_.Group | Measure-Object WorkingSet64 -Sum).Sum; Janela=[bool]@($_.Group | Where-Object MainWindowTitle).Count }
        }
}
# Com janela: igual clicar no X (pergunta se tem algo sem salvar). Escondido: encerra.
function Fechar-Programa([string]$n) {
    if (Protegido $n) { return $false }
    $ps = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
    if (-not $ps.Count) { return $false }
    $jan = @($ps | Where-Object MainWindowTitle)
    if ($jan.Count) { foreach ($p in $jan) { [void]$p.CloseMainWindow() } } else { $ps | Stop-Process -Force -ErrorAction SilentlyContinue }
    $true
}

# ---------- TURBO ----------
# Lista fixa: so programas de fundo perdem prioridade. O jogo nunca e tocado.
$script:Fundo = 'chrome','msedge','firefox','opera','brave','OneDrive','Teams','ms-teams','WINWORD','EXCEL','steamwebhelper','SearchIndexer','CompatTelRunner','PhoneExperienceHost'
function Prioridade-Fundo([string]$nivel) {
    $de = $(if ($nivel -eq 'BelowNormal') { 'Normal' } else { 'BelowNormal' })
    $n = 0
    foreach ($p in @(Get-Process -Name $script:Fundo -ErrorAction SilentlyContinue)) {
        try { if ("$($p.PriorityClass)" -eq $de) { $p.PriorityClass = $nivel; $n++ } } catch {}
    }
    $n
}
# Erro escrito por programa externo nao pode derrubar o trabalho no PowerShell 5.1.
function Energia { $ErrorActionPreference='Continue'; & powercfg.exe @args 2>$null }
function Energia-Alta {
    if (Na-Bateria) { Registrar 'Notebook na bateria: não mexi na energia.'; return }
    $esq = "$(Energia /getactivescheme)"
    if ($esq -match 'Desempenho M|Alto desempenho|Ultimate|High performance') { Registrar 'Energia já está no máximo.'; return }
    if ($esq -notmatch '([0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12})') { return }
    $atual=$Matches[1]; $alto='8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
    if ($atual -eq $alto -or $atual -eq 'e9a42b02-d5df-448d-aa00-03f14749eb61') { Registrar 'Energia já está no máximo.'; return }
    Energia /setactive $alto
    if ($LASTEXITCODE -eq 0) { Set-Content -LiteralPath $script:Plano -Value $atual; Registrar 'Energia em alto desempenho.' } else { Registrar 'Plano de alto desempenho não existe neste Windows. Energia não mudou.' }
}
function Energia-Normal {
    if (-not (Test-Path -LiteralPath $script:Plano)) { return }
    Energia /setactive (Get-Content -LiteralPath $script:Plano -TotalCount 1)
    if ($LASTEXITCODE -eq 0) { Remove-Item -LiteralPath $script:Plano; Registrar 'Plano de energia anterior de volta.' }
}
# Encerrados sozinhos pelo Turbo: nenhum guarda trabalho seu aberto.
$script:Dispensaveis = 'Cortana','CCleaner64','AdobeARM','CompatTelRunner'
$script:DeChamada    = 'Discord','Teams','ms-teams','Skype','WhatsApp','Zoom'
$script:Navegadores  = 'chrome','msedge','brave','opera','firefox'
function Faxina {
    $wise = @(Get-Process -Name 'WiseMemory*' -ErrorAction SilentlyContinue | Select-Object -ExpandProperty ProcessName -Unique)
    foreach ($n in $script:Dispensaveis + $wise) {
        if (Get-Process -Name $n -ErrorAction SilentlyContinue) { Get-Process -Name $n | Stop-Process -Force -ErrorAction SilentlyContinue; Registrar "Fechei: $n" }
    }
    foreach ($n in $script:DeChamada) {
        if (-not (Get-Process -Name $n -ErrorAction SilentlyContinue)) { continue }
        if (Em-Chamada $n) { Registrar "Deixei aberto: $n (em uso)" }
        else { Get-Process -Name $n | Stop-Process -Force -ErrorAction SilentlyContinue; Registrar "Fechei: $n (sem chamada)" }
    }
    foreach ($n in $script:Navegadores) {
        $ps = @(Get-Process -Name $n -ErrorAction SilentlyContinue)
        if ($ps.Count -and -not @($ps | Where-Object MainWindowTitle).Count) { $ps | Stop-Process -Force -ErrorAction SilentlyContinue; Registrar "Fechei: $n (estava escondido, sem janela)" }
    }
}
# NVIDIA: nvidia-smi. AMD e Intel: contadores do proprio Windows (sem temperatura).
function Ler-Gpu {
    $g = Ler-Gpu-Bruto
    # placa integrada usa a RAM do PC: reserva cheia e normal, nao e gargalo
    $global:VramJunta = [bool]($g -and $g[2] -and $g[2] -lt 2048)
    if ($g) { ,$g }
}
function Ler-Gpu-Bruto {
    if ($null -eq $global:TemSmi) { $global:TemSmi = [bool](Get-Command nvidia-smi -ErrorAction SilentlyContinue) }
    if ($global:TemSmi) {
        try { $g = @((& nvidia-smi '--query-gpu=utilization.gpu,memory.used,memory.total,temperature.gpu' '--format=csv,noheader,nounits' 2>$null | Select-Object -First 1) -split ',' | ForEach-Object { [double]$_.Trim() }); if ($g.Count -eq 4) { return ,$g } } catch {}
    }
    try {
        $e = @(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine -Filter "Name LIKE '%engtype_3D'")
        if (-not $e.Count) { return $null }
        $u = ($e | Group-Object { ($_.Name -replace '^pid_\d+_','') } | ForEach-Object { ($_.Group | Measure-Object UtilizationPercentage -Sum).Sum } | Measure-Object -Maximum).Maximum
        $m = (Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUAdapterMemory | Measure-Object DedicatedUsage -Maximum).Maximum
        if (-not $global:VramTotal) {
            $t = @(Get-ItemProperty 'HKLM:\SYSTEM\CurrentControlSet\Control\Class\{4d36e968-e325-11ce-bfc1-08002be10318}\0*' -ErrorAction SilentlyContinue | ForEach-Object { $_.'HardwareInformation.qwMemorySize' } | Where-Object { $_ })
            $global:VramTotal = $(if ($t.Count) { [double]($t | Measure-Object -Maximum).Maximum/1MB } else { 0.0 })
        }
        ,@([Math]::Min(100.0,[double]$u), ([double]$m/1MB), [double]$global:VramTotal, $null)
    } catch { $null }
}
function Tem-Bateria { [bool]@(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue).Count }
function Na-Bateria { [bool]@(Get-CimInstance Win32_Battery -ErrorAction SilentlyContinue | Where-Object { $_.BatteryStatus -eq 1 }).Count }
function Media($v) { $m = ($v | Measure-Object -Average).Average; if ($null -eq $m) { 0 } else { [double]$m } }
function Medir {
    Carregar-Nativo; [void][TurboPC.Pc]::Cpu(); Start-Sleep -Milliseconds 400
    $am = foreach ($i in 1..3) {
        $c=@(); $d=@(); $cpu=[TurboPC.Pc]::Cpu()
        try { $c = @(Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor) } catch { Avisar-Uma 'nucleos' $_ }
        try { $d = @(Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk | Where-Object Name -ne '_Total' | ForEach-Object { 100 - [double]$_.PercentIdleTime }) } catch { Avisar-Uma 'disco' $_ }
        $g = Ler-Gpu
        [pscustomobject]@{
            Cpu=$cpu
            Nucleo=[double]($c | Where-Object Name -ne '_Total' | Measure-Object PercentProcessorTime -Maximum).Maximum
            Disco=[double]($d | Measure-Object -Maximum).Maximum
            Gpu=$(if ($g) {$g[0]}); Vram=$(if ($g -and $g[2]) {100*$g[1]/$g[2]}); Temp=$(if ($g) {$g[3]})
        }
        Start-Sleep -Milliseconds 700
    }
    $mr = [TurboPC.Pc]::Ram()
    [pscustomobject]@{
        Cpu=(Media $am.Cpu); Nucleo=(Media $am.Nucleo); Disco=(Media $am.Disco)
        TemGpu=[bool](@($am | Where-Object { $null -ne $_.Gpu }).Count); Gpu=(Media $am.Gpu); Vram=(Media $am.Vram); Temp=(Media $am.Temp)
        Ram=100*(1-$mr[1]/$mr[0])
    }
}
function Veredito($m) {
    $r=@()
    if ($m.Ram -ge 88) { $r+='MEMÓRIA RAM quase cheia: fecha navegador e o que aparece na lista ao lado.' }
    if ($m.TemGpu -and $m.Vram -ge 92 -and -not $global:VramJunta) { $r+='MEMÓRIA DA PLACA DE VÍDEO cheia: abaixa a qualidade das TEXTURAS no jogo.' }
    if ($m.TemGpu -and $m.Temp -ge 85) { $r+='PLACA DE VÍDEO QUENTE: confere as fans e a entrada de ar.' }
    if ($m.Cpu -ge 85) { $r+='PROCESSADOR no limite: fecha programas e abaixa multidão, tráfego e distância de visão.' }
    elseif ($m.Nucleo -ge 95) { $r+='UM NÚCLEO DO PROCESSADOR no limite: abaixa multidão, tráfego e distância de visão, ou trava o FPS.' }
    if ($m.Disco -ge 90) { $r+='DISCO no limite: pausa download, atualização e cópia de arquivo.' }
    if ($m.TemGpu -and $m.Gpu -ge 95) { $r+='PLACA DE VÍDEO no máximo: normal em jogo pesado. Pra mais FPS, usa DLSS ou abaixa sombras e ray tracing.' }
    if (-not $r.Count) { $r+='Nenhum gargalo neste momento. Aperta de novo com o jogo aberto e na hora que estiver pesado.' }
    $r
}
function Texto-Medida($m) {
    $t = 'CPU {0:N0}%  (núcleo mais cheio {1:N0}%)   RAM {2:N0}%   Disco {3:N0}%' -f $m.Cpu,$m.Nucleo,$m.Ram,$m.Disco
    if ($m.TemGpu) { $t += '   Placa de vídeo {0:N0}%   VRAM {1:N0}%{2}' -f $m.Gpu,$m.Vram,$(if ($m.Temp) { '   {0:N0} °C' -f $m.Temp }) } else { $t += '   (placa de vídeo: não consegui ler)' }
    $t
}
function Ligar-Turbo {
    Etapa 5 'Medindo o PC'; $a = Medir; $ra = $a.Ram
    Etapa 35 'Ajustando a energia'; Energia-Alta
    Etapa 45 'Fechando o que não está em uso'; Faxina
    Etapa 65 'Dando prioridade pro jogo'
    Registrar "$(Prioridade-Fundo 'BelowNormal') programa(s) de fundo agora dão a vez pro jogo."
    Start-Sleep -Seconds 1
    Etapa 85 'Medindo de novo'; $d = Medir
    Registrar "Antes:  $(Texto-Medida $a)"; Registrar "Depois: $(Texto-Medida $d)"
    $v = @(Veredito $a); foreach ($x in $v) { Registrar "GARGALO: $x" }
    Etapa 100 'Pronto'
    'Memória: {0:N0}% antes, {1:N0}% agora. {2}' -f $ra, $d.Ram, $v[0]
}
function Desligar-Turbo { Energia-Normal; [void](Prioridade-Fundo 'Normal'); Registrar 'Modo jogo desligado.'; Etapa 100 ''; 'Tudo de volta ao normal.' }

# ---------- ANALISE COMPLETA (so leitura) ----------
# So avisa. O programa nunca liga nem desliga antivirus.
function Antivirus {
    try { $a=@(Get-CimInstance -Namespace root/SecurityCenter2 -ClassName AntiVirusProduct -ErrorAction Stop) } catch { return 'não deu pra conferir' }
    $on=@($a | Where-Object { ([int]$_.productState -band 0xF000) -eq 0x1000 })
    if ($on.Count) { "ligado: $(@($on.displayName) -join ', ')" } else { "DESLIGADO$(if ($a.Count) {": $(@($a.displayName) -join ', ')"})" }
}
function Analise-Windows {
    $r = New-Object System.Collections.ArrayList
    [void]$r.Add("ANÁLISE DO WINDOWS $(Get-Date -Format 'dd/MM/yyyy HH:mm')")
    try { [void]$r.Add("`r`nANTIVÍRUS: $(Antivirus)") } catch {}
    [void]$r.Add("`r`nMIC/CÂMERA EM USO: $(@(Usando-Microfone) -join ', ')")
    try { $mr=Medir-Rapido; [void]$r.Add("`r`nVRAM: $($mr.VramTxt)"); foreach ($x in $mr.TopVram) { [void]$r.Add("  $x") } } catch { [void]$r.Add("`r`nVRAM: $($_.Exception.Message)") }
    [void]$r.Add("`r`nSERVIÇOS RODANDO OU AUTOMÁTICOS")
    foreach ($s in Get-CimInstance Win32_Service | Where-Object { $_.State -eq 'Running' -or $_.StartMode -eq 'Auto' } | Sort-Object Name) { [void]$r.Add("  $($s.Name) | $($s.DisplayName) | $($s.StartMode) | $($s.State) | $($s.PathName)") }
    [void]$r.Add("`r`nTAREFAS AGENDADAS LIGADAS")
    foreach ($t in Get-ScheduledTask | Where-Object { "$($_.State)" -ne 'Disabled' } | Sort-Object TaskPath, TaskName) { [void]$r.Add("  $($t.TaskPath)$($t.TaskName)") }
    [void]$r.Add("`r`nAPPS DA LOJA")
    foreach ($a in Get-AppxPackage | Where-Object { -not $_.IsFramework } | Sort-Object Name) { [void]$r.Add("  $($a.Name) $(if ($a.NonRemovable) {'(do sistema)'})") }
    [void]$r.Add("`r`nPROGRAMAS INSTALADOS")
    $u = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($n in @(Get-ItemProperty $u -ErrorAction SilentlyContinue | Where-Object DisplayName | Select-Object -ExpandProperty DisplayName | Sort-Object -Unique)) { [void]$r.Add("  $n") }
    [void]$r.Add("`r`nPROGRAMAS ABERTOS")
    foreach ($p in @(Programas-Abertos | Sort-Object Ram -Descending)) { [void]$r.Add("  $(Tamanho $p.Ram)  $($p.Nome)  $(if (-not $p.Janela) {'(escondido)'})") }
    [void]$r.Add("`r`nABREM COM O WINDOWS")
    foreach ($i in @(Itens-Inicio)) { [void]$r.Add("  [$(if ($i.Ligado) {'LIGADO'} else {'desligado'})] $($i.Nome) | $($i.Comando)") }
    [void]$r.Add("`r`nAJUSTES")
    foreach ($a in $script:Ajustes) { [void]$r.Add("  [$(if (Aplicado $a) {'feito'} else {'FALTA'})] $($a.Nome)") }
    Set-Content -LiteralPath $script:Ana -Value $r -Encoding UTF8
}

# ---------- NATIVO (C#): varredura rapida e devolucao de RAM ----------
function Carregar-Nativo {
    if ('TurboPC.Disco' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.IO; using System.Collections.Generic; using System.Runtime.InteropServices;
namespace TurboPC {
  public class Linha : System.ComponentModel.INotifyPropertyChanged {
    public event System.ComponentModel.PropertyChangedEventHandler PropertyChanged;
    void A(string n) { if (PropertyChanged != null) PropertyChanged(this, new System.ComponentModel.PropertyChangedEventArgs(n)); }
    string n="", d="", e="", c="#A3A9AD"; bool m, p;
    public string Id { get; set; }
    public string Cru { get; set; }
    public string Nome { get { return n; } set { n=value; A("Nome"); } }
    public string Detalhe { get { return d; } set { d=value; A("Detalhe"); A("TemDetalhe"); } }
    public bool TemDetalhe { get { return !String.IsNullOrEmpty(d); } }
    public string Estado { get { return e; } set { e=value; A("Estado"); } }
    public string Cor { get { return c; } set { c=value; A("Cor"); } }
    public bool Marcado { get { return m; } set { m=value; A("Marcado"); } }
    public bool PodeMarcar { get { return p; } set { p=value; A("PodeMarcar"); } }
  }
  public struct UltIn { public uint cb; public uint t; }
  [StructLayout(LayoutKind.Sequential)] public class MemEx { public uint cb = 64; public uint uso; public ulong total, livre, tp, lp, tv, lv, le; }
  public class Pc {
    [DllImport("kernel32.dll")] static extern bool GetSystemTimes(out long i, out long k, out long u);
    [DllImport("kernel32.dll")] static extern bool GlobalMemoryStatusEx([In, Out] MemEx m);
    static long ai, ak, au; static readonly object trava = new object();
    public static double Cpu() { lock (trava) { long i, k, u; if (!GetSystemTimes(out i, out k, out u)) return 0; long t = (k - ak) + (u - au), o = i - ai; bool um = ak == 0; ai = i; ak = k; au = u; if (um || t <= 0) return 0; return Math.Max(0, Math.Min(100, 100.0 * (t - o) / t)); } }
    public static double[] Ram() { MemEx m = new MemEx(); return GlobalMemoryStatusEx(m) ? new double[] { m.total, m.livre } : new double[] { 1, 1 }; }
  }
  public class Mem { [DllImport("user32.dll")] static extern bool GetLastInputInfo(ref UltIn i);
    public static int ParadoSeg() { UltIn i = new UltIn(); i.cb = 8; if (!GetLastInputInfo(ref i)) return 0; return (int)(unchecked((uint)Environment.TickCount - i.t) / 1000); }
    [DllImport("psapi.dll")] public static extern bool EmptyWorkingSet(IntPtr h); }
  public class Pasta { public bool Programas; public string Caminho; public long Bytes; public long Arquivos; public DateTime Ultima; }
  public class Disco {
    public static string Atual = ""; public static long Total = 0; public static volatile bool Parar = false;
    public static List<KeyValuePair<string,long>> Grandes = new List<KeyValuePair<string,long>>();
    public static void Zerar() { Atual = ""; Total = 0; Parar = false; Grandes = new List<KeyValuePair<string,long>>(); }
    public static Pasta Medir(string raiz) {
      Pasta r = new Pasta(); r.Caminho = raiz; r.Ultima = new DateTime(1980,1,1);
      Stack<string> fila = new Stack<string>(); fila.Push(raiz);
      while (fila.Count > 0 && !Parar) {
        string d = fila.Pop(); Atual = d;
        try {
          foreach (FileSystemInfo i in new DirectoryInfo(d).EnumerateFileSystemInfos()) {
            try {
              if ((i.Attributes & FileAttributes.ReparsePoint) != 0) continue;
              FileInfo f = i as FileInfo;
              if (f == null) { fila.Push(i.FullName); continue; }
              r.Bytes += f.Length; r.Arquivos++; Total++;
              if (f.LastWriteTime > r.Ultima) r.Ultima = f.LastWriteTime;
              if (f.Extension.Equals(".exe", StringComparison.OrdinalIgnoreCase)) r.Programas = true;
              if (f.Length >= 1073741824L) Grandes.Add(new KeyValuePair<string,long>(f.FullName, f.Length));
            } catch (Exception) { }
          }
        } catch (Exception) { }
      }
      return r;
    }
  }
}
'@
}

# So uma tarefa por vez, entre a janela e a limpeza automatica.
function Com-Trava([scriptblock]$fazer) {
    $mx = New-Object Threading.Mutex $false, 'Global\TurboPC'; $meu=$false
    try {
        try { $meu = $mx.WaitOne(0) } catch [Threading.AbandonedMutexException] { $meu=$true }
        if (-not $meu) { throw 'O Destrava já está fazendo outra coisa. Espera terminar.' }
        & $fazer
    } finally { if ($meu) { $mx.ReleaseMutex() }; $mx.Dispose() }
}

# ---------- PROGRESSO ----------
function Etapa([int]$pct, [string]$t) { if ($global:Sync) { $global:Sync.Pct = $pct; $global:Sync.Etapa = $t; if ($global:Sync.Parar -and $pct -lt 100) { throw 'PARADO' } } }
function Mostrar($id,$nome,$detalhe,$estado,[bool]$marcar=$false,[bool]$vazio=$false) { if ($global:Sync) { $global:Sync.Msgs.Enqueue(@{ Id=$id; Nome=$nome; Detalhe=$detalhe; Estado=$estado; Marcar=$marcar; Vazio=$vazio }) } }

# ---------- MEDICAO RAPIDA PRA TELA ----------
function Tipos-Disco {
    if ($global:TiposDisco) { return $global:TiposDisco }
    $r=@{}
    try {
        $f=@{}; foreach ($p in @(Get-PhysicalDisk)) { $f["$($p.DeviceId)"]=$(if ("$($p.MediaType)" -eq 'HDD') {'HD'} elseif ("$($p.MediaType)" -eq 'SSD') {'SSD'} else {''}) }
        foreach ($p in @(Get-Partition | Where-Object { "$($_.DriveLetter)" -match '[A-Z]' })) { $r["$($p.DriveLetter):"]=$f["$($p.DiskNumber)"] }
    } catch {}
    $global:TiposDisco=$r; $r
}
# anota cada defeito uma vez so por abertura
function Avisar-Uma($onde,$erro) { if (-not $global:JaAvisou) { $global:JaAvisou=@{} }; if (-not $global:JaAvisou[$onde]) { $global:JaAvisou[$onde]=1; Gravar "Sem leitura de ${onde}: $($erro.Exception.Message)" } }
function Medir-Rapido {
    # direto do Windows, sem depender de WMI nem de contador de desempenho
    Carregar-Nativo; $cpu = [TurboPC.Pc]::Cpu(); $mr = [TurboPC.Pc]::Ram(); $rt=$mr[0]; $rl=$mr[1]
    $tp = Tipos-Disco
    $ds = @([IO.DriveInfo]::GetDrives() | Where-Object { "$($_.DriveType)" -eq 'Fixed' -and $_.IsReady -and $_.TotalSize } | Select-Object -First 4 | ForEach-Object {
        $l=$_.Name.TrimEnd('\'); '{0}|{1:N0} de {2:N0} GB livres|{3}' -f "$(if ($tp[$l]) {$tp[$l]} else {$_.VolumeLabel}) $l".Trim(), ($_.TotalFreeSpace/1GB), ($_.TotalSize/1GB), [int](100*(1-$_.TotalFreeSpace/$_.TotalSize)) })
    $g = $null; try { $g = Ler-Gpu } catch { Avisar-Uma 'placa de video' $_ }
    $top = Get-Process | Group-Object ProcessName | ForEach-Object { [pscustomobject]@{ N=$_.Name; M=[double]($_.Group | Measure-Object WorkingSet64 -Sum).Sum } } | Sort-Object M -Descending | Select-Object -First 5
    $vr=@()
    try {
        $nomes=@{}; foreach ($p in @(Get-Process)) { $nomes["$($p.Id)"]=$p.ProcessName }
        $vr=@(Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUProcessMemory | Where-Object { $_.DedicatedUsage -gt 1MB } | ForEach-Object {
            $q=$(if ("$($_.Name)" -match '^pid_(\d+)_') { $nomes[$Matches[1]] }); [pscustomobject]@{ N=$(if ($q) {$q} else {'Windows'}); M=[double]$_.DedicatedUsage }
        } | Group-Object N | ForEach-Object { [pscustomobject]@{ N=$_.Name; M=[double]($_.Group | Measure-Object M -Sum).Sum } } | Sort-Object M -Descending)
    } catch {
        Avisar-Uma 'VRAM por programa' $_
        # contadores de desempenho quebrados: refaz uma vez, no passo a passo oficial da Microsoft
        $mk = Join-Path $script:Pasta 'contadores2.txt'
        if (-not (Test-Path -LiteralPath $mk)) { try {
            Set-Content -LiteralPath $mk -Value (Get-Date -Format 'yyyy-MM-dd'); $ErrorActionPreference='Continue'
            foreach ($p in 'System32','SysWOW64') { & "$env:SystemRoot\$p\lodctr.exe" /R 2>$null | Out-Null }
            & "$env:SystemRoot\System32\wbem\winmgmt.exe" /resyncperf 2>$null | Out-Null; Gravar 'Refiz os contadores de desempenho do Windows.' } catch {} }
    }
    @{
        TopVram=@($(if ($vr.Count) {$vr} else {@([pscustomobject]@{N='O Windows não informou';M=0})}) | Select-Object -First 5 | ForEach-Object { '{0}|{1}' -f $_.N, (Tamanho $_.M) })
        Cpu=$cpu; Ram=100*(1-$rl/$rt)
        RamTxt=('{0:N1} de {1:N0} GB' -f (($rt-$rl)/1GB), ($rt/1GB))
        Gpu=$(if ($g) {$g[0]} else {0}); GpuTxt=$(if (-not $g) {'sem leitura'} elseif ($g[3]) {'{0:N0} °C' -f $g[3]} else {'uso agora'})
        Vram=$(if ($g -and $g[2] -and -not $global:VramJunta) {100*$g[1]/$g[2]} else {0}); VramTxt=$(if ($global:VramJunta) {'usa a RAM do PC'} elseif ($g -and $g[2]) {'{0:N1} de {1:N0} GB' -f ($g[1]/1024),($g[2]/1024)} else {'sem leitura'})
        Discos=$ds
        Top=@($top | ForEach-Object { '{0}|{1}' -f $_.N, (Tamanho $_.M) })
    }
}

# ---------- LIMPEZA GERAL (um clique) ----------
# Fora de proposito: Gravador de Voz (as gravacoes moram no app), Email e OneNote (podem ter algo nao sincronizado).
# Paint 3D e Clipchamp guardam projetos; Filmes e TV e Groove podem ser o teu tocador padrao.
$script:FicaNoPC = 'Microsoft.MSPaint','Clipchamp.Clipchamp','Microsoft.ZuneVideo','Microsoft.ZuneMusic','Microsoft.WindowsSoundRecorder','microsoft.windowscommunicationsapps','Microsoft.Office.OneNote'
function Livre-C { [double](New-Object IO.DriveInfo $env:SystemDrive).TotalFreeSpace }
function Criar-Ponto {
    try { $av=$null; Checkpoint-Computer -Description 'Destrava' -RestorePointType MODIFY_SETTINGS -WarningVariable av -WarningAction SilentlyContinue
        if ($av) { Registrar 'Ponto de restauração: já existe um das últimas 24 horas.' } else { Registrar 'Ponto de restauração criado.' }; $true }
    catch { $false }
}
function Rodar-Dism { $ErrorActionPreference='Continue'; & "$env:SystemRoot\System32\Dism.exe" /Online /Cleanup-Image /StartComponentCleanup /Quiet /NoRestart 2>$null | Out-Null; $LASTEXITCODE }
# deste_pc.txt: o que o dono DESTE computador pediu pra tirar. Nao vai no pacote dos outros.
function Pedidos-Deste-Pc {
    $arq=Join-Path $script:Pasta 'deste_pc.txt'; if (-not (Test-Path -LiteralPath $arq)) { return }
    foreach ($l in @(Get-Content -LiteralPath $arq -Encoding UTF8)) { if ($l -match '^\s*(ajuste|app|programa|steam|pasta)\s*=\s*(.+?)\s*$') { [pscustomobject]@{ Tipo=$Matches[1]; Valor=$Matches[2] } } }
}
function Mandar-Lixeira($c) { Add-Type -AssemblyName Microsoft.VisualBasic; [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory($c,'OnlyErrorDialogs','SendToRecycleBin') }
function Rodar-Msi([string]$guid) { $p=Start-Process msiexec.exe -ArgumentList "/x $guid /qn /norestart" -PassThru; $h=$p.Handle; if (-not $p.WaitForExit(600000)) { return -1 }; $p.ExitCode }
function Atender-Pedidos {
    $rein=$false
    foreach ($q in @(Pedidos-Deste-Pc)) {
        try {
            if ($q.Tipo -eq 'ajuste') {
                foreach ($a in @($script:Ajustes | Where-Object { $_.Nome -match $q.Valor -and -not (Aplicado $_) })) { Aplicar-Ajuste $a; $rein=$true; $nome=($a.Nome -split ' \(')[0]; Registrar "Feito: $nome" }
            } elseif ($q.Tipo -eq 'app') {
                $p=@(Get-AppxPackage -Name $q.Valor -ErrorAction SilentlyContinue); if ($p.Count) { Etapa 42 "Removendo $($q.Valor)"; $p | Remove-AppxPackage; Registrar "Removido: $($q.Valor)" }
            } elseif ($q.Tipo -eq 'programa') {
                $u='HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
                foreach ($x in @(Get-ItemProperty $u -ErrorAction SilentlyContinue | Where-Object { "$($_.DisplayName)" -match $q.Valor -and $_.PSChildName -match '^\{[0-9A-Fa-f-]{36}\}$' })) {
                    Etapa 43 "Desinstalando $($x.DisplayName)"; $c=Rodar-Msi $x.PSChildName
                    if ($c -in 0,3010,1605) { Registrar "Removido: $($x.DisplayName)"; if ($c -eq 3010) { $rein=$true } } else { Registrar "Não deu pra remover $($x.DisplayName): código $c" }
                }
            } elseif ($q.Tipo -eq 'pasta') {
                # so pasta de programa, um nivel abaixo dos lugares de programa, e vai pra Lixeira
                $c=[Environment]::ExpandEnvironmentVariables($q.Valor)
                $pais=@($env:ProgramData,$env:ProgramFiles,${env:ProgramFiles(x86)},$env:APPDATA,$env:LOCALAPPDATA) | Where-Object { $_ }
                if ($pais -contains (Split-Path $c) -and (Split-Path $c -Leaf) -notmatch $script:DoSistema -and -not (Eh-Shader $c) -and (Test-Path -LiteralPath $c)) {
                    Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$c\*" } | Stop-Process -Force -ErrorAction SilentlyContinue
                    Mandar-Lixeira $c; Registrar "Removido: $c (foi pra Lixeira)"
                }
            } elseif ($q.Tipo -eq 'steam' -and $q.Valor -match '^\d+$' -and [Microsoft.Win32.Registry]::GetValue("HKEY_CURRENT_USER\Software\Valve\Steam\Apps\$($q.Valor)",'Installed',0) -eq 1) { Start-Process explorer.exe "steam://uninstall/$($q.Valor)"; Registrar 'A Steam vai perguntar se pode desinstalar. Clica em Desinstalar lá.' }
        } catch { if ($_.Exception.Message -eq 'PARADO') { throw }; Registrar "Não deu pra remover $($q.Valor): $($_.Exception.Message)" }
    }
    $rein
}
function Limpeza-Geral([bool]$Automatica=$false) {
    # sozinha, ela so refaz o que o dono ja mandou fazer uma vez
    $refazer = -not $Automatica -or ((Test-Path -LiteralPath $script:Backup) -and -not (Test-Path -LiteralPath $script:NaoRefazer))
    if (-not $Automatica) { Remove-Item -LiteralPath $script:NaoRefazer -Force -ErrorAction SilentlyContinue }
    $note = Tem-Bateria; $antes = Livre-C; $reinicia = $false; $nAj=0; $nAp=0
    Etapa 3 'Criando ponto de restauração'
    if (-not (Criar-Ponto)) { Registrar 'Sem ponto de restauração (Proteção do Sistema desligada). O botão Desfazer continua valendo pros ajustes.' }
    Etapa 12 'Procurando o que o Windows deixa ligado à toa'
    foreach ($x in @($script:Ajustes | Where-Object { $refazer -and $_.Marcado -and -not ($_.SoMesa -and $note) -and (Vale-Aqui $_) -and (-not $Automatica -or (Ja-Aprovado $_)) -and -not ($_.MinBuild -and [Environment]::OSVersion.Version.Build -lt $_.MinBuild) -and -not (Aplicado $_) })) {
        Etapa 15 $x.Nome
        try { Aplicar-Ajuste $x; $nAj++; Registrar "Feito: $($x.Nome)"; if (@($x.V | Where-Object { $_[0] -like 'HKEY_LOCAL_MACHINE*' }).Count) { $reinicia=$true } }
        catch { Registrar "ERRO em $($x.Nome): $($_.Exception.Message)" }
    }
    Etapa 25 'Vendo o que abre sozinho com o Windows'
    foreach ($x in @(Itens-Inicio | Where-Object { -not $Automatica -and $_.Ligado -and ($_.Nome -match $script:SemAutoInicio -or $_.Comando -match $script:SemAutoInicio) })) {
        try { Salvar-Backup (@(Ler-Backup) + [pscustomobject]@{ Chave='INICIO'; Nome=$x.Nome; Antes=$x.Chave }); Definir-Inicio $x $false; Registrar "Não abre mais sozinho: $($x.Nome)" } catch { Registrar "ERRO em $($x.Nome): $($_.Exception.Message)" }
    }
    Etapa 32 'Procurando programas inúteis do Windows'
    foreach ($s in @(Apps-Instalados | Where-Object { -not $Automatica -and $script:FicaNoPC -notcontains $_.Id })) {
        Etapa 38 "Removendo $($s.Nome)"
        try { Get-AppxPackage -Name $s.Id | Remove-AppxPackage; $nAp++; Registrar "Removido: $($s.Nome)" } catch { Registrar "Não deu pra remover $($s.Nome): $($_.Exception.Message)" }
    }
    if (-not $Automatica -and (Atender-Pedidos)) { $reinicia=$true }
    $p=45
    foreach ($x in @(Alvos-Limpeza)) { Etapa $p "Limpando: $($x.Nome)"; $b = Limpar-Alvo $x; if ($b -ge 1MB) { Registrar "$($x.Nome): $(Tamanho $b)" }; $p+=4 }
    if (-not $Automatica) {   # o Windows ja faz isso sozinho; toda semana seria gastar disco a toa
        Etapa 82 'Limpando versões velhas do Windows (essa demora alguns minutos)'
        $cod = Rodar-Dism
        if ($cod -eq 3010) { $reinicia=$true }
        if ($cod -in 0,3010) { Registrar 'Versões velhas do Windows limpas.' } else { Registrar "Limpeza de versões velhas não rodou (código $cod)." }
    }
    Etapa 95 'Conferindo tudo'
    try { $av=Antivirus; if ($av -like 'DESLIGADO*') { Mostrar 'av' 'Teu PC está sem antivírus ligado' 'O Destrava não mexe nisso. Liga em Segurança do Windows > Proteção contra vírus e ameaças.' 'Atenção' } } catch {}
    try { Analise-Windows } catch { Gravar "A analise nao terminou: $($_.Exception.Message)" }
    Set-Content -LiteralPath $script:Ultima -Value (Get-Date -Format 'yyyy-MM-dd')
    $g = [Math]::Max(0, (Livre-C) - $antes)
    if ($global:Sync) { $global:Sync.Reiniciar = $reinicia }
    $r = "$(Tamanho $g) a mais no C:   |   ajustes feitos: $nAj   |   programas do Windows removidos: $nAp"
    Registrar "LIMPEZA TERMINADA: $r"; Etapa 100 'Limpeza terminada'; $r
}

# ---------- VARREDURA DE DISCO (so olha; nao apaga nada) ----------
function Simples([string]$t) { ($t.ToLowerInvariant() -replace '[^a-z0-9]','') }
function Nomes-Conhecidos {
    $l = New-Object System.Collections.Generic.HashSet[string]
    $u = 'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*','HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    foreach ($a in @(Get-ItemProperty $u -ErrorAction SilentlyContinue)) {
        foreach ($t in "$($a.DisplayName)","$($a.Publisher)") { $x=Simples $t; if ($x.Length -ge 3) { [void]$l.Add($x) } }
        if ($a.InstallLocation) { foreach ($t in "$($a.InstallLocation)".Trim('"').Split('\')) { $x=Simples $t; if ($x.Length -ge 3) { [void]$l.Add($x) } } }
    }
    foreach ($c in @(Get-Process | Where-Object Path | Select-Object -ExpandProperty Path) + @(Get-CimInstance Win32_Service | ForEach-Object { "$($_.PathName)" }) + @(Itens-Inicio | ForEach-Object { "$($_.Comando)" })) {
        foreach ($t in $c.Trim('"').Split('\')) { $x=Simples ($t -replace '\.exe.*$',''); if ($x.Length -ge 3) { [void]$l.Add($x) } }
    }
    ,$l
}
$script:DoSistema = '^(microsoft|windows|package|commonfiles|internetexplorer|modifiable|referenceassemblies|msbuild|nvidia|amd|intel|realtek|temp|programs|comms|connecteddevices|publishers|placeholder|virtualstore|history|cache$|ssh|usoprivate|usoshared|regid|softwaredistribution|applicationdata|desktop$|documents|startmenu|templates|d3dscache|elevateddiag|peerdist|toastnotif|recovery|systemvolume|recyclebin|perflogs|turbopc|claude|dotnet|uninstallinformation|assembly|onedrive)'
function Eh-Sobra([string]$nome, $conhecidos) {
    $n = Simples $nome
    if ($n.Length -lt 3 -or $n -match $script:DoSistema) { return $false }
    foreach ($k in $conhecidos) { if ($k.Contains($n) -or ($k.Length -ge 5 -and $n.Contains($k))) { return $false } }
    $true
}
function Varrer-Discos {
    Carregar-Nativo; [TurboPC.Disco]::Zerar()
    Etapa 2 'Vendo o que está instalado'
    $con = Nomes-Conhecidos
    $alvos = New-Object System.Collections.ArrayList
    $apps = @($env:ProgramFiles, ${env:ProgramFiles(x86)}, $env:ProgramData, $env:LOCALAPPDATA, $env:APPDATA, (Join-Path $env:USERPROFILE 'AppData\LocalLow')) | Where-Object { $_ }
    foreach ($b in $apps) { if (-not (Test-Path -LiteralPath $b)) { continue }; foreach ($d in @(Get-ChildItem -LiteralPath $b -Directory -Force -ErrorAction SilentlyContinue)) { if (-not ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)) { [void]$alvos.Add(@($d.FullName, $true)) } } }
    foreach ($d in @(Get-ChildItem -LiteralPath $env:USERPROFILE -Directory -Force -ErrorAction SilentlyContinue)) { if ($d.Name -ne 'AppData' -and -not ($d.Attributes -band [IO.FileAttributes]::ReparsePoint)) { [void]$alvos.Add(@($d.FullName, $false)) } }
    foreach ($v in @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')) {
        $r = "$($v.DeviceID)\"
        if (-not (Test-Path -LiteralPath $r)) { continue }
        foreach ($d in @(Get-ChildItem -LiteralPath $r -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($d.Name -in 'Users','Program Files','Program Files (x86)','ProgramData') { if ($v.DeviceID -eq $env:SystemDrive) { continue } }
            [void]$alvos.Add(@($d.FullName, ($d.Name -ne 'Windows')))
        }
    }
    $res = New-Object System.Collections.ArrayList; $lix = New-Object System.Collections.ArrayList; $i=0
    foreach ($a in $alvos) {
        $i++; Etapa ([int](5 + 90*$i/$alvos.Count)) "Varrendo $($a[0])"
        $m = [TurboPC.Disco]::Medir($a[0])
        if ((Split-Path $a[0] -Leaf) -eq '$Recycle.Bin') { if ($m.Bytes -ge 100MB) { [void]$lix.Add($m) }; continue }
        $sob = $a[1] -and -not (Eh-Shader $a[0]) -and $m.Bytes -ge 10MB -and $m.Ultima -lt (Get-Date).AddDays(-60) -and (Eh-Sobra (Split-Path $a[0] -Leaf) $con)
        # pasta com programa dentro ou muito grande: jogo sem instalador, nao e resto
        if ($sob -and ($m.Bytes -ge 5GB -or $m.Programas)) { $sob=$false }
        [void]$res.Add([pscustomobject]@{ Caminho=$a[0]; Bytes=[double]$m.Bytes; Ultima=$m.Ultima; Sobra=[bool]$sob })
    }
    $sobras = @($res | Where-Object Sobra | Sort-Object Bytes -Descending)
    $o = New-Object System.Collections.ArrayList
    [void]$o.Add("VARREDURA DOS DISCOS $(Get-Date -Format 'dd/MM/yyyy HH:mm') - nada foi apagado"); [void]$o.Add('')
    [void]$o.Add('POSSÍVEIS SOBRAS (sem programa instalado com esse nome e paradas há mais de 60 dias)')
    foreach ($x in $sobras) { [void]$o.Add("  $(Tamanho $x.Bytes) | $($x.Ultima.ToString('dd/MM/yyyy')) | $($x.Caminho)") }
    [void]$o.Add(''); [void]$o.Add('LIXEIRAS')
    foreach ($x in $lix) { [void]$o.Add("  $(Tamanho $x.Bytes) | $($x.Caminho)"); Mostrar $x.Caminho "Lixeira do disco $($x.Caminho.Substring(0,2))" 'Ainda ocupa espaço. Dois cliques abre a Lixeira: confere e clica em Esvaziar.' "$(Tamanho $x.Bytes)  dá pra liberar" }
    [void]$o.Add(''); [void]$o.Add('MAIORES PASTAS')
    foreach ($x in @($res | Sort-Object Bytes -Descending | Select-Object -First 60)) { [void]$o.Add("  $(Tamanho $x.Bytes) | $($x.Ultima.ToString('dd/MM/yyyy')) | $($x.Caminho)") }
    [void]$o.Add(''); [void]$o.Add('ARQUIVOS COM MAIS DE 1 GB')
    foreach ($x in @([TurboPC.Disco]::Grandes | Sort-Object Value -Descending | Select-Object -First 80)) { [void]$o.Add("  $(Tamanho $x.Value) | $($x.Key)") }
    Set-Content -LiteralPath $script:Var -Value $o -Encoding UTF8
    foreach ($x in @($sobras | Select-Object -First 25)) { Mostrar $x.Caminho $x.Caminho "Parada desde $($x.Ultima.ToString('dd/MM/yyyy')). Pode ser resto de programa ou jogo salvo: confere antes" "$(Tamanho $x.Bytes)  sobra?" }
    foreach ($x in @($res | Where-Object { -not $_.Sobra } | Sort-Object Bytes -Descending | Select-Object -First 15)) { Mostrar $x.Caminho $x.Caminho 'Uma das maiores pastas do PC' (Tamanho $x.Bytes) }
    $t = [double]($sobras | Measure-Object Bytes -Sum).Sum
    $r = "$($sobras.Count) possíveis sobras ($(Tamanho $t)) e $(Tamanho ([double]($lix | Measure-Object Bytes -Sum).Sum)) na Lixeira. Nada foi apagado."
    Registrar "VARREDURA TERMINADA: $r"; Etapa 100 'Varredura terminada'; $r
}

# ---------- LIMPEZA AUTOMATICA ----------
# frequencia.txt guarda de quantos em quantos dias: 7, 30 ou 0 (desligada).
$script:Tarefa = 'Turbo PC - Limpeza automatica'
function Frequencia {
    $t = Get-ScheduledTask -TaskName $script:Tarefa -ErrorAction SilentlyContinue
    if (-not $t -or "$($t.State)" -eq 'Disabled') { return 0 }
    $v = "$(Get-Content -LiteralPath $script:Freq -TotalCount 1 -ErrorAction SilentlyContinue)".Trim()
    if ($v -in '7','30') { [int]$v } else { 7 }
}
function Definir-Automatico([int]$dias) {
    if (-not $dias) { Set-Content -LiteralPath $script:Freq -Value '0' -Encoding ASCII; if (Get-ScheduledTask -TaskName $script:Tarefa -ErrorAction SilentlyContinue) { [void](Disable-ScheduledTask -TaskName $script:Tarefa) }; return }
    $eu = "$env:USERDOMAIN\$env:USERNAME"
    $a = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\wscript.exe" -Argument "`"$(Join-Path $script:Pasta 'automatico.vbs')`""
    # 5 minutos depois de ligar o PC, e de hora em hora pra quando estiver em jogo ou live na primeira tentativa
    $l = New-ScheduledTaskTrigger -AtLogOn -User $eu; $l.Delay = 'PT5M'
    $l.Repetition = (New-ScheduledTaskTrigger -Once -At '10:00' -RepetitionInterval (New-TimeSpan -Hours 1) -RepetitionDuration (New-TimeSpan -Days 30)).Repetition
    $c = New-ScheduledTaskSettingsSet -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Hours 2)
    $u = New-ScheduledTaskPrincipal -UserId $eu -LogonType Interactive -RunLevel Highest
    [void](Register-ScheduledTask -TaskName $script:Tarefa -Action $a -Trigger $l -Settings $c -Principal $u -Force)
    Set-Content -LiteralPath $script:Freq -Value "$dias" -Encoding ASCII
}
# ---------- MODO JOGO AUTOMATICO ----------
# vigia.exe: 10 KB, sem administrador. Percebe o jogo abrindo e fechando.
$script:TarefaJogo = 'Turbo PC - Modo jogo automatico'
# ---------- medidor na tela do jogo ----------
$script:TarefaMed='Turbo PC - Medidor'; $script:ArqMed=Join-Path $script:Pasta 'medidor.json'
function Ler-Medidor { $m=@{ usar=1; canto=0; tamanho=1; tecla=120 }; try { if (Test-Path -LiteralPath $script:ArqMed) { $j=ConvertFrom-Json ([IO.File]::ReadAllText($script:ArqMed)); foreach ($k in 'usar','canto','tamanho','tecla') { if ($null -ne $j.$k) { $m[$k]=[int]$j.$k } } } } catch {}; $m }
function Guardar-Medidor($m) {
    [IO.File]::WriteAllText($script:ArqMed,(ConvertTo-Json $m)); $t="F$([int]$m.tecla-111)"; $esc=@('0.85','1','1.3')[[Math]::Max(0,[Math]::Min(2,[int]$m.tamanho))]
    $l=@("usar=$($m.usar)","canto=$($m.canto)","tamanho=$esc","tecla=$($m.tecla)","liga=$(Tr "$t liga e desliga o medidor")","desligou=$(Tr "Medidor desligado. $t liga de novo")","placa=$(Tr 'Placa')","cpu=$(Tr 'Processador')","ram=$(Tr 'Memória')","quedas=$(Tr 'Quedas')","de=$(Tr 'de')")
    [IO.File]::WriteAllLines((Join-Path $script:Pasta 'medidor.txt'),$l,(New-Object Text.UTF8Encoding $false))
}
function Criar-Tarefa-Medidor {
    $eu="$env:USERDOMAIN\$env:USERNAME"; $a=New-ScheduledTaskAction -Execute (Join-Path $script:Pasta 'medidor.exe')
    $c=New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero) -Priority 6
    [void](Register-ScheduledTask -TaskName $script:TarefaMed -Action $a -Settings $c -Principal (New-ScheduledTaskPrincipal -UserId $eu -LogonType Interactive -RunLevel Highest) -Force)
}
function Vigia-Ligado { $t = Get-ScheduledTask -TaskName $script:TarefaJogo -ErrorAction SilentlyContinue; [bool]($t -and "$($t.State)" -ne 'Disabled') }
function Parar-Vigia { Get-Process -Name vigia -ErrorAction SilentlyContinue | Where-Object { $_.Path -like "$script:Pasta\*" } | Stop-Process -Force -ErrorAction SilentlyContinue }
function Definir-Vigia([bool]$on) {
    if (-not $on) { if (Vigia-Ligado) { [void](Disable-ScheduledTask -TaskName $script:TarefaJogo) }; Parar-Vigia; [void](Prioridade-Fundo 'Normal'); Remove-Item -LiteralPath (Join-Path $script:Dados 'jogo_ativo.txt') -Force -ErrorAction SilentlyContinue; return }
    $eu = "$env:USERDOMAIN\$env:USERNAME"
    $a = New-ScheduledTaskAction -Execute (Join-Path $script:Pasta 'vigia.exe')
    $c = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit ([TimeSpan]::Zero)
    $u = New-ScheduledTaskPrincipal -UserId $eu -LogonType Interactive -RunLevel Limited
    [void](Register-ScheduledTask -TaskName $script:TarefaJogo -Action $a -Trigger (New-ScheduledTaskTrigger -AtLogOn -User $eu) -Settings $c -Principal $u -Force)
    Parar-Vigia; [void](Prioridade-Fundo 'Normal'); Start-ScheduledTask -TaskName $script:TarefaJogo
}
function Dias-Desde-Limpeza {
    if (-not (Test-Path -LiteralPath $script:Ultima)) { return $null }
    try { [int]((Get-Date).Date - [datetime]::ParseExact((Get-Content -LiteralPath $script:Ultima -TotalCount 1).Trim(), 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)).TotalDays } catch { $null }
}
# So lixo e ajustes que o Windows religou. Nunca com live ou jogo aberto, e em prioridade baixa.
function Rodar-Automatico {
    $f = Frequencia; if (-not $f) { return 'desligada' }
    $d = Dias-Desde-Limpeza
    if ($null -ne $d -and $d -ge 0 -and $d -lt $f) { return 'cedo' }
    if (Get-Process -Name obs64 -ErrorAction SilentlyContinue) { return 'live' }
    foreach ($i in 1..8) { $m=Medir-Rapido; $ja="$(Get-Content -LiteralPath (Join-Path $script:Dados 'jogo_ativo.txt') -TotalCount 1 -ErrorAction SilentlyContinue)".Trim([char]0xFEFF,' '); if ($ja -or $m.Gpu -ge 25) { return 'jogo' }; Start-Sleep -Seconds 5 }
    try { (Get-Process -Id $PID).PriorityClass = 'BelowNormal' } catch {}
    Com-Trava { [void](Limpeza-Geral $true) }; Registrar 'Limpeza automática feita.'; 'feito'
}

# ---------- DRIVERS (fonte oficial: Windows Update, so driver assinado) ----------
function Versao-Nvidia([string]$v) { $d = $v -replace '\.',''; if ($d.Length -ge 5) { $x=$d.Substring($d.Length-5); $x.Substring(0,3)+'.'+$x.Substring(3) } else { $v } }
# BIOS/firmware fica fora (erro ali pode matar a placa) e o video da NVIDIA vem direto da NVIDIA, que e mais novo.
function Driver-Serve($u) {
    if ("$($u.DriverClass)" -match 'firmware' -or "$($u.Title)" -match 'firmware|bios') { return $false }
    if ("$($u.DriverClass)" -match 'display|video' -and "$($u.DriverProvider) $($u.Title)" -match 'nvidia') { return (-not $global:NvDireto) }
    $true
}
function Dia-Br($d) { try { ([datetime]$d).ToString('dd/MM/yyyy') } catch { 'data desconhecida' } }
# Nunca troca um driver por outro com data igual ou mais antiga.
function Driver-Velho($u, $tenho) { $x=$tenho["$($u.DriverHardwareID)".ToLower()]; try { $x -and ([datetime]$u.DriverVerDate).Date -le $x.Date } catch { $false } }
function Buscar-Drivers {
    $s = New-Object -ComObject Microsoft.Update.Session; $s.ClientApplicationID='Destrava'
    $b = $s.CreateUpdateSearcher(); $b.ServerSelection = 2; $b.Online = $true
    $base="IsInstalled=0 and IsHidden=0 and Type='Driver'"
    # os opcionais (som, USB, controle) ficam numa lista separada no Windows Update
    try { $r = $b.Search("($base) or ($base and DeploymentAction='OptionalInstallation')") } catch { Gravar "Busca de drivers opcionais recusada: $($_.Exception.Message)"; $global:Sync.SemOpcional=$true; $r = $b.Search($base) }
    # data do driver instalado, por qualquer um dos codigos do aparelho (o Windows Update usa um mais curto)
    $tenho=@{}; $falta=@{}; $datas=@{}
    foreach ($d in @(Get-CimInstance Win32_PnPSignedDriver)) { if ($d.DeviceID -and $d.DriverDate) { $datas["$($d.DeviceID)"]=([datetime]$d.DriverDate).ToUniversalTime().Date } }
    foreach ($p in @(Get-CimInstance Win32_PnPEntity)) { if ($p.ConfigManagerErrorCode -eq 28) { foreach ($h in @($p.HardwareID)+@($p.CompatibleID)) { if ($h) { $falta["$h".ToLower()]=1 } } }; $dt=$datas["$($p.DeviceID)"]; if ($dt) { foreach ($h in @($p.HardwareID)+@($p.CompatibleID)) { if ($h) { $k="$h".ToLower(); if (-not $tenho[$k] -or $dt -lt $tenho[$k]) { $tenho[$k]=$dt } } } } }
    $visto=@{}
    @{ Sessao=$s; Lista=@(foreach ($u in $r.Updates) {
        $id=$u.Identity.UpdateID; if ($visto[$id] -or -not (Driver-Serve $u) -or (Driver-Velho $u $tenho)) { continue }
        $visto[$id]=1; $u }); Tenho=$tenho; Falta=$falta }
}
$script:ArqDepois = Join-Path $script:Pasta 'driver_depois.txt'
function Varrer-Drivers {
    $global:Sync.SemOpcional=$false; $global:Sync.Video=@()
    Etapa 10 'Lendo os drivers instalados'
    $o = New-Object System.Collections.ArrayList
    [void]$o.Add("DRIVERS $(Get-Date -Format 'dd/MM/yyyy HH:mm')"); [void]$o.Add(''); [void]$o.Add('INSTALADOS')
    $ins = @(Get-CimInstance Win32_PnPSignedDriver | Where-Object { $_.DeviceName -and $_.DriverProviderName -and $_.DriverProviderName -ne 'Microsoft' } | Sort-Object DeviceClass, DeviceName)
    foreach ($d in $ins) { [void]$o.Add("  $($d.DeviceClass) | $($d.DeviceName) | $($d.DriverProviderName) | $($d.DriverVersion) | $(if ($d.DriverDate) { $d.DriverDate.ToString('dd/MM/yyyy') })") }
        Etapa 20 'Perguntando pra NVIDIA'; $nvNovo=$null; $nvOk=$true
    try { $nvNovo = Nv-Procurar } catch { $nvOk=$false; Mostrar 'nvidia' 'Placa de vídeo NVIDIA' "Não consegui consultar: $($_.Exception.Message)" 'Sem resposta' }
    Etapa 30 'Procurando aparelho com problema'
    [void]$o.Add(''); [void]$o.Add('COM PROBLEMA')
    foreach ($p in @(Get-CimInstance Win32_PnPEntity | Where-Object { $_.ConfigManagerErrorCode -and $_.ConfigManagerErrorCode -notin 22,45 })) { [void]$o.Add("  $($p.Name) | código $($p.ConfigManagerErrorCode) | $($p.DeviceID)"); Mostrar $p.DeviceID "$($p.Name)" "Código $($p.ConfigManagerErrorCode)" 'Com problema' }
    Set-Content -LiteralPath $script:Drv -Value $o -Encoding UTF8
    Etapa 45 'Perguntando pra Microsoft se tem driver novo (pode levar uns minutos)'
    $l=@(); $wu=$true
    $tenho=@{}; $falta=@{}
    try { $bd = Buscar-Drivers; $l = @($bd.Lista); if ($bd.Tenho) { $tenho = $bd.Tenho }; if ($bd.Falta) { $falta = $bd.Falta }; if ($global:Sync.SemOpcional) { $wu=$false } } catch { $wu=$false; Mostrar 'wu' 'Windows Update' "Não respondeu: $($_.Exception.Message)" 'Sem resposta' }
    [void]$o.Add(''); [void]$o.Add('NOVOS DISPONÍVEIS')
    foreach ($u in $l) { $vd="$($u.DriverClass)" -match '^(Display|Video)'; if ($vd) { $global:Sync.Video=@($global:Sync.Video)+$u.Identity.UpdateID }; [void]$o.Add("  $($u.DriverClass) | $($u.Title) | $($u.DriverVerDate)"); Mostrar $u.Identity.UpdateID "$(if ($u.DriverModel) { $u.DriverModel } else { $u.Title })" "$($u.DriverProvider), disponível: $(Dia-Br $u.DriverVerDate)" $(if ($falta["$($u.DriverHardwareID)".ToLower()]) {'Sem driver'} elseif ($tenho["$($u.DriverHardwareID)".ToLower()]) {'Desatualizado'} else {'Opcional'}) $true ($vd -or -not ($falta["$($u.DriverHardwareID)".ToLower()] -or $tenho["$($u.DriverHardwareID)".ToLower()])) }
    $vistos=@{}
    foreach ($d in $ins) { if ($d.DeviceClass -in 'MEDIA','NET','BLUETOOTH','SYSTEM','USB','HDC','SCSIADAPTER','IMAGE','CAMERA','HIDCLASS','PORTS','XBOXCOMPOSITE','PRINTER' -and -not $vistos["$($d.DeviceName)"]) { $vistos["$($d.DeviceName)"]=1; Mostrar "i$($d.DeviceID)" $d.DeviceName "$($d.DriverProviderName) $($d.DriverVersion), de $(Dia-Br $(if ($d.DriverDate) { ([datetime]$d.DriverDate).ToUniversalTime() }))" 'Instalado' } }
    Set-Content -LiteralPath $script:Drv -Value $o -Encoding UTF8
    if ($nvNovo) { [void]$o.Add("  NVIDIA | $($nvNovo.Versao) | $($nvNovo.Url)"); Set-Content -LiteralPath $script:Drv -Value $o -Encoding UTF8 }
    $tot = $l.Count + [int][bool]$nvNovo
    $global:Sync.Drivers = $tot; $global:Sync.Parcial = -not ($wu -and $nvOk); Etapa 100 'Pronto'
    if ($tot) { 'Marca o que quer atualizar. Ele baixa e instala por aqui mesmo.' } elseif ($wu -and $nvOk) { 'Tudo em dia.' } else { 'Só consegui conferir uma parte. Tenta de novo depois.' }
}
function Atualizar-Drivers {
    # so passa quem clicou no botao agora: nada agendado, nem a limpeza, consegue trocar driver
    $ok1="$($global:Sync.DriverOk)"; $global:Sync.DriverOk=''; $temVideo=@($global:Sync.Escolha | Where-Object { $_ -eq 'nvidia' -or $global:Sync.Video -contains $_ }).Count -gt 0
    if (-not $ok1 -or ($temVideo -and $ok1 -ne 'video')) { throw 'Driver só atualiza quando você clica e confirma.' }
    if (Get-Process -Name obs64 -ErrorAction SilentlyContinue) { throw 'Fecha o OBS primeiro. Atualizar driver no meio da live derruba tudo.' }
    $g=$null; try { $g=Ler-Gpu } catch {}
    if ($g -and $g[0] -ge 50) { throw 'Parece que tem jogo aberto. Fecha e tenta de novo.' }
    $quer=@($global:Sync.Escolha); $nvQuer = $quer -contains 'nvidia'
    Etapa 5 'Criando ponto de restauração'; if (-not (Criar-Ponto)) { Registrar 'Sem ponto de restauração. Se um driver der problema, volta ele pelo Gerenciador de Dispositivos.' }
    Etapa 12 'Buscando os drivers'; $ok=0; $i=0; $l=@()
    if (@($quer | Where-Object { $_ -ne 'nvidia' }).Count) {
        try { $b = Buscar-Drivers; $l=@($b.Lista | Where-Object { $quer -contains $_.Identity.UpdateID }) }
        catch { foreach ($x in $quer) { if ($x -ne 'nvidia') { Mostrar $x $null "O Windows Update não respondeu: $($_.Exception.Message)" 'Não instalou' } }; $l=@() }
    }
    foreach ($u in $l) { Mostrar $u.Identity.UpdateID $null $null 'Na fila' }
    foreach ($u in $l) {
        $id=$u.Identity.UpdateID; $i++; $p=[int](15+20*($i-1)/$l.Count)
        if (-not $u.EulaAccepted) { Mostrar $id $null "Pede pra aceitar um contrato. Faz esse pelo Windows Update." 'Pulado'; continue }
        $c = New-Object -ComObject Microsoft.Update.UpdateColl; [void]$c.Add($u)
        Etapa $p "Preparando $($u.Title)"
        try {
            Mostrar $id $null $null 'Baixando'; $global:Sync.Etapa="Baixando $($u.Title)"; $d=$b.Sessao.CreateUpdateDownloader(); $d.Updates=$c; $dr=$d.Download(); if ($dr.ResultCode -notin 2,3) { throw "O download falhou (resultado $($dr.ResultCode))" }
            if ($global:Sync.Parar) { throw 'PARADO' }
            $global:Sync.Instalando=$true; Mostrar $id $null $null 'Instalando'; $global:Sync.Etapa="Instalando $($u.Title)"; $n=$b.Sessao.CreateUpdateInstaller(); $n.Updates=$c; $r=$n.Install()
            if ($r.ResultCode -eq 2) { $ok++; Mostrar $id $null $null 'Atualizado'; Gravar "Driver atualizado: $($u.Title)" } else { Mostrar $id $null "Resultado $($r.ResultCode)" 'Não instalou'; Gravar "Driver não instalou: $($u.Title) ($($r.ResultCode))" }
            if ($r.RebootRequired) { $global:Sync.Reiniciar=$true }
        } catch { if ($_.Exception.Message -eq 'PARADO') { throw }; Mostrar $id $null $_.Exception.Message 'Não instalou'; Gravar "Driver não instalou: $($u.Title): $($_.Exception.Message)" }
        finally { $global:Sync.Instalando=$false }
    }
    if ($nvQuer) {
        Etapa 38 'Atualizando a placa de vídeo'
        try { if (Nv-Atualizar) { $ok++; $global:Sync.Reiniciar=$true } }
        catch { if ($_.Exception.Message -eq 'PARADO') { throw }; Mostrar 'nvidia' $null $_.Exception.Message 'Não instalou'; Gravar "NVIDIA não instalou: $($_.Exception.Message)" }
    }
    if ($temVideo -and $ok) { Remove-Item -LiteralPath $script:ArqDepois -Force -ErrorAction SilentlyContinue }
    $q=$quer.Count; Etapa 100 'Pronto'; "$ok de $q atualizado(s).$(if ($temVideo -and $ok) {' A primeira abertura de cada jogo vai demorar mais, por causa dos shaders.'})"
}

# ---------- NVIDIA (direto do servidor oficial) ----------
# Codigo de cada placa no site da NVIDIA.
$script:NvPlacas = @{ 'GeForce GTX 780 Ti'=712; 'GeForce GTX 780'=691; 'GeForce GTX 770'=694; 'GeForce GTX 760'=703; 'GeForce GTX 760 Ti'=711; 'GeForce GTX 750 Ti'=727; 'GeForce GTX 750'=728; 'GeForce GTX 745'=730; 'GeForce GTX 980 Ti'=778; 'GeForce GTX 980'=755; 'GeForce GTX 970'=756; 'GeForce GTX 960'=764; 'GeForce GTX 950'=782; 'GeForce GTX 1080 Ti'=845; 'GeForce GTX 1080'=815; 'GeForce GTX 1070 Ti'=859; 'GeForce GTX 1070'=816; 'GeForce GTX 1060'=817; 'GeForce GTX 1050 Ti'=825; 'GeForce GTX 1050'=826; 'GeForce GT 1030'=852; 'GeForce RTX 2080 Ti'=877; 'GeForce RTX 2080 SUPER'=904; 'GeForce RTX 2080'=879; 'GeForce RTX 2070 SUPER'=903; 'GeForce RTX 2070'=880; 'GeForce RTX 2060 SUPER'=902; 'GeForce RTX 2060'=887; 'GeForce GTX 1660 SUPER'=910; 'GeForce GTX 1650 SUPER'=911; 'GeForce GTX 1660 Ti'=892; 'GeForce GTX 1660'=895; 'GeForce GTX 1650'=897; 'GeForce GTX 1630'=993; 'GeForce RTX 3090 Ti'=985; 'GeForce RTX 3090'=930; 'GeForce RTX 3080 Ti'=964; 'GeForce RTX 3080'=929; 'GeForce RTX 3070 Ti'=965; 'GeForce RTX 3070'=933; 'GeForce RTX 3060 Ti'=934; 'GeForce RTX 3060'=942; 'GeForce RTX 3050'=975; 'GeForce RTX 4090 D'=1036; 'GeForce RTX 4090'=995; 'GeForce RTX 4080 SUPER'=1041; 'GeForce RTX 4080'=999; 'GeForce RTX 4070 Ti SUPER'=1040; 'GeForce RTX 4070 Ti'=1001; 'GeForce RTX 4070 SUPER'=1039; 'GeForce RTX 4070'=1015; 'GeForce RTX 4060 Ti'=1022; 'GeForce RTX 4060'=1023; 'GeForce RTX 5090 D'=1067; 'GeForce RTX 5090'=1066; 'GeForce RTX 5080'=1065; 'GeForce RTX 5070 Ti'=1068; 'GeForce RTX 5070'=1070; 'GeForce RTX 5060 Ti'=1076; 'GeForce GTX 980M'=757; 'GeForce GTX 970M'=758; 'GeForce GTX 965M'=765; 'GeForce GTX 960M'=769; 'GeForce GTX 950M'=770; 'GeForce MX150'=853; 'GeForce MX130'=862; 'GeForce MX110'=863; 'GeForce RTX 2050'=978; 'GeForce MX250'=894; 'GeForce MX230'=893; 'GeForce GTX 1650 Ti'=921; 'GeForce MX350'=918; 'GeForce MX330'=917; 'GeForce MX450'=931; 'GeForce RTX 3080 Ti Laptop GPU'=976; 'GeForce RTX 3080 Laptop GPU'=938; 'GeForce RTX 3070 Ti Laptop GPU'=979; 'GeForce RTX 3070 Laptop GPU'=939; 'GeForce RTX 3060 Laptop GPU'=940; 'GeForce RTX 3050 Ti Laptop GPU'=962; 'GeForce RTX 3050 Laptop GPU'=963; 'GeForce MX570'=977; 'GeForce MX550'=974; 'GeForce RTX 4090 Laptop GPU'=1004; 'GeForce RTX 4080 Laptop GPU'=1005; 'GeForce RTX 4070 Laptop GPU'=1006; 'GeForce RTX 4060 Laptop GPU'=1007; 'GeForce RTX 4050 Laptop GPU'=1008; 'GeForce RTX 5090 Laptop GPU'=1073; 'GeForce RTX 5080 Laptop GPU'=1074; 'GeForce RTX 5070 Ti Laptop GPU'=1075 }
function Nv-Instalado {
    $g = @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'NVIDIA' } | Select-Object -First 1)
    if ($g.Count) { [pscustomobject]@{ Nome=$g[0].Name; Curto=($g[0].Name -replace '^NVIDIA ',''); Versao=(Versao-Nvidia $g[0].DriverVersion) } }
}
function Nv-Consultar([int]$placa) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $os = $(if ([Environment]::OSVersion.Version.Build -ge 22000) { 135 } else { 57 })
    $u = "https://gfwsl.geforce.com/services_toolkit/services/com/nvidia/services/AjaxDriverService.php?func=DriverManualLookup&pfid=$placa&osID=$os&dch=1&numberOfResults=10&languageCode=1033"
    (Invoke-WebRequest -Uri $u -UseBasicParsing -TimeoutSec 30).Content
}
# Devolve o Game Ready mais novo que serve NESTE Windows e e mais novo que o instalado.
function Nv-Escolher([string]$json, [string]$instalado, [bool]$win11) {
    $r = $json | ConvertFrom-Json
    $c = foreach ($i in $r.IDS) {
        $d=$i.downloadInfo; $url=[uri]::UnescapeDataString("$($d.DownloadURL)")
        if ("$($d.IsCRD)" -ne '0' -or "$($d.IsBeta)" -eq '1') { continue }
        if (-not $win11 -and $url -notmatch 'win10') { continue }
        if (-not (Nv-LinkOficial $url)) { continue }
        [pscustomobject]@{ Ordem=[version]"$($d.Version)"; Versao="$($d.Version)"; Url=$url; Data=[uri]::UnescapeDataString("$($d.ReleaseDateTime)"); Tamanho=[uri]::UnescapeDataString("$($d.DownloadURLFileSize)") }
    }
    if (-not $c) { throw 'A NVIDIA não devolveu nenhum driver pra este Windows' }
    $c | Sort-Object Ordem -Descending | Select-Object -First 1 | Where-Object { $_.Ordem -gt [version]$instalado }
}
function Nv-LinkOficial([string]$u) { try { $x=[uri]$u; $x.Scheme -eq 'https' -and $x.Host -match '(^|\.)download\.nvidia\.com$' -and $x.AbsolutePath -match '\.exe$' } catch { $false } }
function Nv-Procurar {
    $global:NvDireto=$false; $n = Nv-Instalado
    if (-not $n) {
        foreach ($g in @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -match 'AMD|Radeon|Intel' })) { Mostrar "v$($g.Name)" $g.Name "Instalado: $($g.DriverVersion). O que o Windows Update tiver de novo aparece aqui embaixo." 'Placa de vídeo' }
        return
    }
    $p = $script:NvPlacas[$n.Curto]
    # notebook antigo mostra o mesmo nome da placa de mesa, mas o pacote e outro: vai pelo Windows Update
    if ($p -and (Get-CimInstance Win32_ComputerSystem).PCSystemType -eq 2 -and $n.Curto -notmatch 'Laptop GPU|\dM$|GeForce MX|RTX 2050|1650 Ti$') { $p=$null }
    if (-not $p) { Mostrar 'nvidia' $n.Nome "Instalado: $($n.Versao). Procurando pelo Windows Update." 'Placa de vídeo'; return }
    $global:NvDireto=$true
    $d = Nv-Escolher (Nv-Consultar $p) $n.Versao ([Environment]::OSVersion.Version.Build -ge 22000)
    if ($d) { $dt=$(try { ([datetime]::Parse($d.Data,[Globalization.CultureInfo]::InvariantCulture)).ToString('dd/MM/yyyy') } catch { $d.Data })
        Mostrar 'nvidia' $n.Nome "Você tem o $($n.Versao). Novo: $($d.Versao), de $dt ($($d.Tamanho)). Ao atualizar você aceita a licença da NVIDIA." 'Desatualizado' $true $true; $d }
    else { Mostrar 'nvidia' $n.Nome "Instalado: $($n.Versao)" 'Atualizado' }
}
function Baixar-Arquivo([string]$url, [string]$destino, [string]$id) {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $rq=[Net.HttpWebRequest]::Create($url); $rq.Timeout=30000; $rq.ReadWriteTimeout=60000; $rq.AllowAutoRedirect=$false; $rq.UserAgent='TurboPC'
    $rs=$rq.GetResponse()
    try {
        if ([int]$rs.StatusCode -ne 200) { throw "O servidor respondeu $([int]$rs.StatusCode)" }
        $tot=[double]$rs.ContentLength; $in=$rs.GetResponseStream(); $out=[IO.File]::Create($destino)
        try {
            $b=New-Object byte[] 1048576; $lido=0.0; $rel=[Diagnostics.Stopwatch]::StartNew(); $ult=0
            while (($n=$in.Read($b,0,$b.Length)) -gt 0) {
                $out.Write($b,0,$n); $lido+=$n
                if ($rel.ElapsedMilliseconds-$ult -ge 400) {
                    $ult=$rel.ElapsedMilliseconds
                    if ($global:Sync -and $global:Sync.Parar) { throw 'PARADO' }
                    $pc=$(if ($tot -gt 0) { 100*$lido/$tot } else { 0 })
                    if ($global:Sync) { $global:Sync.Pct=[int](40+$pc*0.35) }
                    Mostrar $id $null ('{0:N0} de {1:N0} MB, {2:N1} MB/s' -f ($lido/1MB),($tot/1MB),($lido/1MB/$rel.Elapsed.TotalSeconds)) ('Baixando {0:N0}%' -f $pc)
                }
            }
        } finally { $out.Dispose(); $in.Dispose() }
        if ($tot -gt 0 -and $lido -ne $tot) { throw 'O download veio incompleto' }
    } finally { $rs.Close() }
}
function Nv-AssinaturaOk($arquivo) {
    $s=Get-AuthenticodeSignature -LiteralPath $arquivo
    "$($s.Status)" -eq 'Valid' -and "$($s.SignerCertificate.Subject)" -match 'O="?NVIDIA Corporation"?(,|$)'
}
# A pasta fica em Arquivos de Programas: nenhum programa comum consegue trocar o instalador depois de conferido.
function Nv-Atualizar {
    $global:NvDireto=$true
    $n=Nv-Instalado; $d=Nv-Escolher (Nv-Consultar $script:NvPlacas[$n.Curto]) $n.Versao ([Environment]::OSVersion.Version.Build -ge 22000)
    if (-not $d) { Mostrar 'nvidia' $null 'Já está na versão mais nova.' 'Atualizado'; return $false }
    if ((Livre-C) -lt 5GB) { throw 'Precisa de 5 GB livres no C: pra atualizar a placa de vídeo' }
    $pasta=Join-Path $script:Pasta 'baixados'; [void](New-Item -ItemType Directory -Path $pasta -Force); $arq=Join-Path $pasta "nvidia-$($d.Versao).exe"
    try {
        $global:Sync.Etapa="Baixando o driver $($d.Versao) da NVIDIA"; Baixar-Arquivo $d.Url $arq 'nvidia'
        $global:Sync.Etapa='Conferindo a assinatura da NVIDIA'; Mostrar 'nvidia' $null 'Conferindo se é original da NVIDIA' 'Conferindo'
        if (-not (Nv-AssinaturaOk $arq)) { throw 'O arquivo não tem a assinatura da NVIDIA. Não instalei.' }
        if ($global:Sync.Parar) { Mostrar 'nvidia' $null 'Você parou antes de instalar.' 'Parado'; throw 'PARADO' }
        $global:Sync.Pct=78; $global:Sync.Etapa='Instalando o driver da placa de vídeo. A tela pode piscar.'; Mostrar 'nvidia' $null 'Leva alguns minutos. A tela pode piscar ou apagar um instante.' 'Instalando'
        $global:Sync.Instalando=$true; Start-Sleep -Seconds 2
        $p=Start-Process -FilePath $arq -ArgumentList '/s','/noreboot' -PassThru
        $h=$p.Handle   # sem isso o PowerShell 5.1 perde o codigo de saida
        if (-not $p.WaitForExit(1800000)) { throw 'O instalador da NVIDIA passou de 30 minutos. Reinicia o PC e confere.' }
        foreach ($i in 1..12) { Start-Sleep -Seconds 5; $agora=(Nv-Instalado).Versao; if ($agora -eq $d.Versao -or $p.ExitCode -notin 0) { break } }
        if ($agora -eq $d.Versao) { Mostrar 'nvidia' $null "Agora no $agora." 'Atualizado'; Gravar "NVIDIA atualizada: $($n.Versao) para $agora"; return $true }
        if ($p.ExitCode -eq 0) { Mostrar 'nvidia' $null "O instalador terminou, mas o Windows ainda mostra o $agora. Reinicia e confere aqui de novo." 'Conferir'; $global:Sync.Reiniciar=$true; return $false }
        if ($p.ExitCode -eq 1) { Mostrar 'nvidia' $null 'Instalado. Termina depois de reiniciar.' 'Reiniciar'; Gravar "NVIDIA: instalador terminou (codigo $($p.ExitCode)), falta reiniciar"; return $true }
        throw "O instalador da NVIDIA recusou (código $($p.ExitCode)). Pode ser que ele não aceite mais Windows 10."
    } finally { $global:Sync.Instalando=$false; Remove-Item -LiteralPath $arq -Force -ErrorAction SilentlyContinue }
}


# ================= VIRUS =================
# Procurar so le. Remover mexe apenas no que a pessoa marcou, e guarda tudo na quarentena pra poder devolver.
$script:Vir = Join-Path $script:Dados 'virus.txt'
$script:Quar = Join-Path $script:Pasta 'quarentena'
$script:QuarLista = Join-Path $script:Quar 'lista.json'
$script:NomesWin = 'svchost','lsass','csrss','winlogon','services','smss','wininit','explorer','dwm','conhost','taskhostw','runtimebroker','spoolsv','sihost','fontdrvhost','ctfmon','dllhost','rundll32','audiodg','searchindexer'

function Sinais { if (-not $script:SinaisLidos) { $script:SinaisLidos=@([IO.File]::ReadAllLines((Join-Path $script:Pasta 'sinais.txt'),[Text.Encoding]::UTF8) | Where-Object { $_ -and $_ -notmatch '^#' } | ForEach-Object { $q=$_.Split("`t"); [pscustomobject]@{ Tipo=$q[0]; Estado=$q[1]; Texto=$q[2]; Busca=$q[3] } }) }; $script:SinaisLidos }
function Julgar-Comando([string]$c, [string]$tipo) { foreach ($s in @(Sinais)) { if ($s.Tipo -eq $tipo -and $c -match $s.Busca) { return $s } } }
function Traduzir-Ameaca([string]$n) {
    foreach ($s in @(Sinais)) { if ($s.Tipo -eq 'nome' -and $n -match $s.Busca) { return $s.Texto } }
    'Programa malicioso'
}
function Assinatura([string]$p) {
    if (-not $script:AssCache) { $script:AssCache=@{} }
    if (-not $script:AssCache.ContainsKey($p)) {
        $r='sumiu'
        if (Test-Path -LiteralPath $p -PathType Leaf) { try { $s=Get-AuthenticodeSignature -LiteralPath $p; $r=$(switch ("$($s.Status)") { 'Valid' { if ("$($s.SignerCertificate.Subject)" -match 'O=Microsoft (Corporation|Windows)' -and "$($s.SignerCertificate.Subject)" -notmatch 'Hardware Compatibility|Third Party') {'microsoft'} else {'ok'} } 'NotSigned' {'nenhuma'} 'HashMismatch' {'alterada'} default {'invalida'} }) } catch { $r='ilegivel' } }
        $script:AssCache[$p]=$r
    }
    $script:AssCache[$p]
}
# se nem o kernel32 aparece como da Microsoft, a conferencia de assinatura do Windows esta quebrada: nao da pra acusar nem remover ninguem por isso
function Assinatura-Funciona { (Assinatura "$env:SystemRoot\System32\kernel32.dll") -eq 'microsoft' }
function Tirar-Caminho([string]$c) {
    $c=[Environment]::ExpandEnvironmentVariables($c).Trim() -replace '^\\\?\?\\','' -replace '^\\SystemRoot\\',"$env:SystemRoot\" -replace '^system32\\',"$env:SystemRoot\System32\"
    if ($c -match '^"([^"]+)"') { return $matches[1] }
    if ($c -match '^(.+?\.(exe|dll|sys|bat|cmd|vbs|js|ps1|scr|com))(\s|,|$)') { return $matches[1] }
    ($c -split '\s')[0]
}
function Lugar-Estranho([string]$p) { $p -match '\\(Temp|Tmp)\\' -or $p -match '^[A-Z]:\\Users\\Public\\' -or $p -match '^[A-Z]:\\ProgramData\\[^\\]+$' -or $p -match '\\AppData\\(Roaming|Local|LocalLow)\\[^\\]+$' -or $p -match '^[A-Z]:\\Windows\\(Tasks|Fonts|Help|debug)\\' }
function Do-Turbo([string]$p) { $p -like "$script:Pasta\*" -or $p -like "$script:Dados\*" }

function Achar($o) {
    # o mesmo arquivo pode aparecer por varios motivos: fica o mais grave
    $v=$global:Sync.Virus; if (-not $v.ContainsKey($o.Id)) { [void]$script:Rel.Add('') } elseif ($v[$o.Id].Estado -eq 'Perigo' -and $o.Estado -ne 'Perigo') { return }
    $v[$o.Id]=$o; [void]$script:Rel.Add("[$($o.Estado)] $($o.Nome) | $($o.Motivo) | $($o.Alvo)")
    Mostrar $o.Id $o.Nome "$($o.Motivo) $($o.Alvo)" $o.Estado ([bool]$o.Tira) $true
}
function Novo-Achado($id,$tipo,$nome,$motivo,$alvo,$estado,[bool]$tira=$true,$extra=$null) { Achar ([pscustomobject]@{ Id=$id; Tipo=$tipo; Nome=$nome; Motivo=$motivo; Alvo=$alvo; Estado=$estado; Tira=$tira; Extra=$extra }) }
function Parte-Virus([int]$pct,[string]$nome,[scriptblock]$b) {
    Etapa $pct $nome; [void]$script:Rel.Add(''); [void]$script:Rel.Add("== $nome")
    try { & $b } catch { if ("$($_.Exception.Message)" -eq 'PARADO') { throw }; $script:Falhou++; [void]$script:Rel.Add("não deu pra conferir: $($_.Exception.Message)"); Mostrar "falha$pct" $nome 'O Windows não deixou ler esta parte.' 'Não conferido' }
    Set-Content -LiteralPath $script:Vir -Value $script:Rel -Encoding UTF8
}
function Processos-Completos { @(Get-CimInstance Win32_Process -ErrorAction Stop | ForEach-Object { [pscustomobject]@{ Id=[int]$_.ProcessId; Nome=($_.Name -replace '\.exe$',''); Caminho="$($_.ExecutablePath)"; Linha="$($_.CommandLine)" } }) }
function Tempo-Cpu { $h=@{}; foreach ($p in @(Get-Process)) { try { $h[[int]$p.Id]=$p.TotalProcessorTime.TotalMilliseconds } catch {} }; $h }

function Olhar-Inicio($nome,$linha,$tipo,$dados) {
    [void]$script:Rel.Add("$nome = $linha")
    if ($linha -like "*$script:Pasta\*") { return }
    $exe=Tirar-Caminho $linha; $id="$tipo|$nome"
    $s=Julgar-Comando $linha 'mina'; if (-not $s) { $s=Julgar-Comando $linha 'inicio' }
    if ($s) { Novo-Achado $id $tipo $nome $s.Texto $linha $s.Estado $true $dados; return }
    if ($exe -match '^[A-Z]:\\' -and (Lugar-Estranho $exe) -and (Assinatura $exe) -in 'nenhuma','alterada','invalida') { Novo-Achado $exe 'arquivo' (Split-Path $exe -Leaf) 'Abre sozinho com o Windows, de uma pasta incomum e sem assinatura.' $exe 'Conferir' }
}

function Procurar-Virus([bool]$Fundo=$true) {
    $global:Sync.Virus=[hashtable]::Synchronized(@{}); $script:Rel=New-Object System.Collections.ArrayList; $script:Falhou=0; $script:AssCache=@{}
    [void]$script:Rel.Add("PROCURA DE VÍRUS $(Get-Date -Format 'dd/MM/yyyy HH:mm') - nada foi apagado. Antivírus: $(Antivirus)")
    Parte-Virus 3 'Olhando os programas abertos' {
        $t1=Tempo-Cpu; $r=[Diagnostics.Stopwatch]::StartNew(); Start-Sleep -Seconds 8; $t2=Tempo-Cpu; $ms=$r.Elapsed.TotalMilliseconds*[Environment]::ProcessorCount
        $jan=@{}; foreach ($p in @(Get-Process)) { if ($p.MainWindowTitle) { $jan[[int]$p.Id]=1 } }
        $conf=Assinatura-Funciona
        foreach ($p in @(Processos-Completos)) {
            if (-not $p.Caminho -or (Do-Turbo $p.Caminho)) { continue }
            $s=Julgar-Comando $p.Linha 'mina'; if ($s) { Novo-Achado $p.Caminho 'arquivo' $p.Nome $s.Texto $p.Caminho $s.Estado; continue }
            if ($script:NomesWin -contains $p.Nome -and $p.Caminho -notlike "$env:SystemRoot\*") { Novo-Achado $p.Caminho 'arquivo' $p.Nome 'Usa nome de arquivo do Windows, mas está na pasta errada. Golpe comum de vírus.' $p.Caminho 'Perigo'; continue }
            if ($script:NomesWin -contains $p.Nome) { continue }
            if (-not $conf) { continue }
            $a=Assinatura $p.Caminho; if ($a -in 'ok','microsoft') { continue }
            [void]$script:Rel.Add("sem assinatura ($a): $($p.Caminho)")
            $uso=$(if ($t1.ContainsKey($p.Id) -and $t2.ContainsKey($p.Id)) { 100*($t2[$p.Id]-$t1[$p.Id])/$ms } else { 0 })
            if ($uso -ge 25 -and -not $jan[$p.Id]) { Novo-Achado $p.Caminho 'arquivo' $p.Nome ('Escondido, sem assinatura e usando {0:N0}% do processador. Pode estar minerando.' -f $uso) $p.Caminho 'Conferir' }
            elseif (Lugar-Estranho $p.Caminho) { Novo-Achado $p.Caminho 'arquivo' $p.Nome 'Está aberto, sem assinatura e numa pasta incomum.' $p.Caminho 'Conferir' }
        }
    }
    if (-not (Assinatura-Funciona)) { $script:Falhou++; Mostrar 'assin' 'Conferência de assinaturas' 'O Windows deste PC não está conferindo assinatura de programas. Parte da procura ficou de fora.' 'Não conferido' }
    Parte-Virus 14 'Olhando as conexões de internet' {
        $nm=@{}; foreach ($p in @(Get-Process)) { try { if ($p.Path) { $nm[[int]$p.Id]=$p.Path } } catch {} }
        foreach ($c in @(Get-NetTCPConnection -State Established -ErrorAction Stop)) {
            if ([int]$c.RemotePort -notin 3333,3334,4444,10128,14433,14444,45560,45700 -or "$($c.RemoteAddress)" -match '^(127\.|10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.|::1|fe80)') { continue }
            $q=$nm[[int]$c.OwningProcess]; if (-not $q -or (Do-Turbo $q) -or -not (Assinatura-Funciona) -or (Assinatura $q) -in 'ok','microsoft') { continue }
            Novo-Achado $q 'arquivo' (Split-Path $q -Leaf) "Conectado numa porta muito usada por minerador ($($c.RemotePort))." $q 'Conferir'
        }
    }
    Parte-Virus 18 'Olhando o que abre com o Windows' {
        foreach ($raiz in 'HKCU:\Software\Microsoft\Windows\CurrentVersion','HKLM:\Software\Microsoft\Windows\CurrentVersion','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion') { foreach ($k in 'Run','RunOnce') {
            $c="$raiz\$k"; if (-not (Test-Path $c)) { continue }; $i=Get-Item $c
            foreach ($n in @($i.GetValueNames())) { if ("$($i.GetValue($n))") { Olhar-Inicio $n "$($i.GetValue($n))" 'registro' @{ Chave=$i.Name; Valor=$n } } }
        } }
        foreach ($d in [Environment]::GetFolderPath('Startup'),[Environment]::GetFolderPath('CommonStartup')) { if (-not $d) { continue }
            foreach ($f in @(Get-ChildItem -LiteralPath $d -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -ne 'desktop.ini' })) {
                $l=$f.FullName; if ($f.Extension -eq '.lnk') { try { $x=(New-Object -ComObject WScript.Shell).CreateShortcut($f.FullName); $l="`"$($x.TargetPath)`" $($x.Arguments)" } catch {} }
                [void]$script:Rel.Add("$($f.Name) = $l")
                $s=Julgar-Comando $l 'mina'; if (-not $s) { $s=Julgar-Comando $l 'inicio' }; if ($s) { Novo-Achado $f.FullName 'arquivo' $f.Name $s.Texto $l $s.Estado } elseif ($f.Extension -eq '.lnk') { Olhar-Inicio $f.Name $l 'atalho' $null } elseif ($f.Extension -match '^\.(exe|scr|vbs|js|bat|cmd|ps1)$') { Novo-Achado $f.FullName 'arquivo' $f.Name 'Colocado direto na pasta Inicializar. Se não foi você, desconfie.' $f.FullName 'Conferir' }
            }
        }
        $w=Get-ItemProperty 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Winlogon'
        if ("$($w.Shell)" -notmatch '^\s*(explorer\.exe)?\s*$') { Novo-Achado 'winlogon1' 'aviso' 'Tela inicial do Windows trocada' 'Outro programa abre junto ou no lugar do Windows.' "$($w.Shell)" 'Perigo' $false }
        if ("$($w.Userinit)" -and "$($w.Userinit)" -notmatch '^\s*([A-Z]:\\Windows\\system32\\)?userinit(\.exe)?\s*,?\s*$') { Novo-Achado 'winlogon2' 'aviso' 'Entrada do Windows alterada' 'Outro programa abre quando você entra no Windows.' "$($w.Userinit)" 'Perigo' $false }
    }
    Parte-Virus 24 'Olhando as tarefas agendadas' {
        foreach ($t in @(Get-ScheduledTask -ErrorAction Stop)) { foreach ($a in @($t.Actions)) { if (-not $a.Execute -or $t.TaskName -like 'Turbo PC*') { continue }
            $l="$($a.Execute) $($a.Arguments)"; if ($t.TaskPath -like '\Microsoft\*' -and -not (Julgar-Comando $l 'mina') -and -not (Julgar-Comando $l 'inicio') -and -not (Lugar-Estranho (Tirar-Caminho $a.Execute))) { continue }
            Olhar-Inicio "$($t.TaskName)" $(if ("$($a.Execute)" -match '^[^"].*\s.*\.exe$') { "`"$($a.Execute)`" $($a.Arguments)" } else { $l }) 'tarefa' @{ Pasta=$t.TaskPath; Nome=$t.TaskName }
        } }
    }
    Parte-Virus 28 'Olhando os serviços' {
        foreach ($k in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue)) {
            $l="$($k.GetValue('ImagePath'))"; if (-not $l -or [int]$k.GetValue('Start',4) -eq 4) { continue }; $e=Tirar-Caminho $l; if (Do-Turbo $e) { continue }
            $s=Julgar-Comando $l 'mina'; if (-not $s) { $s=Julgar-Comando $l 'inicio' }
            if ($s) { Novo-Achado "servico|$($k.PSChildName)" 'servico' $k.PSChildName $s.Texto $l $s.Estado $true @{ Nome=$k.PSChildName } }
            elseif ((Lugar-Estranho $e) -and (Assinatura $e) -in 'nenhuma','alterada','invalida') { Novo-Achado $e 'arquivo' $k.PSChildName 'Serviço do Windows que roda de uma pasta incomum, sem assinatura.' $e 'Conferir' }
        }
    }
    Parte-Virus 32 'Olhando os esconderijos comuns' {
        foreach ($l in @(Get-Content -LiteralPath (Join-Path $env:SystemRoot 'System32\drivers\etc\hosts') -ErrorAction SilentlyContinue | Where-Object { $_ -match '^\s*[^#\s]' })) { [void]$script:Rel.Add("hosts: $l"); if (Julgar-Comando $l 'site') { Novo-Achado "hosts|$l" 'aviso' 'Site de segurança bloqueado' 'Este PC está impedido de abrir um site de antivírus ou atualização:' $l 'Conferir' $false } }
        $x=Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
        if ($x.ProxyEnable -and $x.ProxyServer) { Novo-Achado 'proxy' 'aviso' 'Internet passando por outro programa' 'Se você não usa proxy, desconfie:' "$($x.ProxyServer)" 'Conferir' $false }
        foreach ($k in @(Get-ChildItem 'HKLM:\Software\Microsoft\Windows NT\CurrentVersion\Image File Execution Options' -ErrorAction SilentlyContinue)) { $d="$($k.GetValue('Debugger'))"; if ($d) { Novo-Achado "desvio|$($k.PSChildName)" 'registro' $k.PSChildName $(if ($k.PSChildName -match '^(mpcmdrun|msmpeng|smartscreen|securityhealth|mrt)') {'O antivírus do Windows foi travado por fora. Programa de desligar o Defender faz isso, e vírus também. Se foi você, tudo bem.'} else {'Quando você abre este programa, abre outro no lugar:'}) $d 'Conferir' $true @{ Chave=$k.Name; Valor='Debugger' } } }
        foreach ($r in 'HKLM:\Software\Microsoft\Windows Defender\Exclusions\Paths','HKLM:\Software\Policies\Microsoft\Windows Defender\Exclusions\Paths') { if (Test-Path $r) { foreach ($n in @((Get-Item $r).GetValueNames())) { [void]$script:Rel.Add("liberado no antivírus: $n"); if ($n -match '^[A-Z]:\\?$' -or $n -match '\\(Temp|AppData|Roaming|Local|Windows|ProgramData|Users)\\?$') { Novo-Achado "livre|$n" 'aviso' 'Pasta inteira liberada no antivírus' 'Vírus faz isso pra não ser visto. Se não foi você, desconfie:' $n 'Conferir' $false } } } }
        foreach ($c in 'CommandLineEventConsumer','ActiveScriptEventConsumer') { foreach ($e in @(Get-CimInstance -Namespace root/subscription -ClassName $c -ErrorAction SilentlyContinue)) { $l="$($e.CommandLineTemplate)$($e.ScriptText)"; [void]$script:Rel.Add("wmi: $($e.Name) = $l"); if ($e.Name -notin 'BVTConsumer','SCM Event Log Consumer') { Novo-Achado "wmi|$($e.Name)" 'aviso' "Gatilho escondido: $($e.Name)" 'Roda um comando sem aparecer em lugar nenhum:' $l 'Conferir' $false } } }
        foreach ($d in [Environment]::GetFolderPath('Desktop'),[Environment]::GetFolderPath('MyDocuments'),(Join-Path $env:USERPROFILE 'Downloads')) { if ($d -and (Test-Path -LiteralPath $d)) { foreach ($f in @(Get-ChildItem -LiteralPath $d -File -Recurse -Depth 3 -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '\.(pdf|docx?|xlsx?|jpe?g|png|mp[34]|txt|zip|rar)\s*\.(exe|scr|bat|cmd|vbs|js|pif|com)$' })) { Novo-Achado $f.FullName 'arquivo' $f.Name 'Finge ser documento, foto ou vídeo, mas é programa.' $f.FullName 'Perigo' } } }
    }
    $sc=''
    if ($Fundo) { $sc=Rodar-Scanner }
    $n=$global:Sync.Virus.Count; $pg=@($global:Sync.Virus.Values | Where-Object { $_.Estado -eq 'Perigo' }).Count
    if (-not $n) { Mostrar 'limpo' $(if ($sc) {'Nada suspeito nas partes que olhei'} else {'Nada suspeito encontrado'}) 'Nenhuma varredura garante 100%, mas os lugares mais usados por vírus estão normais.' 'Limpo' }
    $r=$(if ($n) { "$pg com cara de perigo e $($n-$pg) pra conferir. Nada foi apagado." } else { 'Nada suspeito encontrado.' })
    if ($sc) { $r+=" $sc" }; if ($script:Falhou) { $r+=" $($script:Falhou) parte(s) não deu pra conferir." }
    [void]$script:Rel.Add(''); [void]$script:Rel.Add("FIM: $r"); Set-Content -LiteralPath $script:Vir -Value $script:Rel -Encoding UTF8
    Gravar "PROCURA DE VÍRUS: $r"; Etapa 100 ''; $r
}

# ---------- SCANNER DA MICROSOFT (msert), no modo que so detecta ----------
function Endereco-Scanner {
    $u=$(if ([Environment]::Is64BitOperatingSystem) {'https://go.microsoft.com/fwlink/?LinkId=212732'} else {'https://go.microsoft.com/fwlink/?LinkId=212733'})
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    foreach ($i in 1..6) {
        $q=[Net.HttpWebRequest]::Create($u); $q.Method='HEAD'; $q.AllowAutoRedirect=$false; $q.Timeout=30000; $q.UserAgent='TurboPC'; $s=$q.GetResponse(); $c=[int]$s.StatusCode; $l="$($s.Headers['Location'])"; $s.Close()
        if ($c -eq 200) { return $u }
        if (-not $l) { throw "O servidor da Microsoft respondeu $c" }
        $n=New-Object Uri (New-Object Uri $u),$l; if ($n.Host -notmatch '(^|\.)microsoft\.com$') { throw "Endereço inesperado: $($n.Host)" }
        $u=$n.AbsoluteUri -replace '^http:','https:'
    }
    throw 'O servidor da Microsoft ficou redirecionando'
}
function Scanner-Assinado($a) { $s=Get-AuthenticodeSignature -LiteralPath $a; "$($s.Status)" -eq 'Valid' -and "$($s.SignerCertificate.Subject)" -match 'O="?Microsoft Corporation"?(,|$)' }
function Ler-Scanner([string]$t) {
    # so a ultima passada; devolve ameacas e se ela terminou
    $i=$t.LastIndexOf('Started On'); if ($i -ge 0) { $t=$t.Substring($i) }
    $l=New-Object System.Collections.ArrayList; $nome=''
    foreach ($x in ($t -split "`r?`n")) {
        if ($x -match 'Threat detected:\s*([^\s,]+)') { $nome=$matches[1]; continue }
        if ($nome -and $x -match '^\s*(?:container)?file:(?://)?\s*([A-Z]:\\.+?)\s*$') { $c=($matches[1] -split '->')[0].Trim(); if (-not @($l | Where-Object { $_.Caminho -eq $c }).Count) { [void]$l.Add([pscustomobject]@{ Ameaca=$nome; Caminho=$c }) } }
        elseif ($nome -and $x -match '^\s*((?:regkey|regkeyvalue|runkey|service|process|taskscheduler|startup)\S*:.+)$') { [void]$l.Add([pscustomobject]@{ Ameaca=$nome; Caminho=''; Outro=$matches[1].Trim() }) }
    }
    @{ Itens=@($l); Limpo=($t -match 'No infection found'); Achou=($t -match 'Threat detected:'); Fim=($t -match 'Finished On') }
}
function Listar-Do-Scanner($v) {
    foreach ($x in $v.Itens) { if ($x.Caminho) { Novo-Achado $x.Caminho 'arquivo' (Split-Path $x.Caminho -Leaf) "$(Traduzir-Ameaca $x.Ameaca) ($($x.Ameaca))." $x.Caminho 'Perigo' ([bool](Test-Path -LiteralPath $x.Caminho)) 'scanner' } else { Novo-Achado "scanner|$($x.Outro)" 'aviso' $x.Ameaca (Traduzir-Ameaca $x.Ameaca) $x.Outro $(if ($x.Ameaca -match 'DefenderTampering') {'Conferir'} else {'Perigo'}) $false } }
}
function Texto-Do-Log { $l=Join-Path $env:SystemRoot 'debug\msert.log'; if (Test-Path -LiteralPath $l) { $t=[IO.File]::ReadAllText($l); if ($t.Contains([string][char]0)) { $t=[Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($l)) }; $t } }
function Tem-Ultimo { try { @((Ler-Scanner "$(Texto-Do-Log)").Itens | Where-Object { $_.Caminho -and (Test-Path -LiteralPath $_.Caminho) }).Count } catch { 0 } }
# mostra de novo o que a ultima leitura dos discos achou e ainda esta no PC
function Ultimo-Resultado {
    $global:Sync.Virus=[hashtable]::Synchronized(@{}); $script:Rel=New-Object System.Collections.ArrayList; $v=Ler-Scanner "$(Texto-Do-Log)"
    $v.Itens=@($v.Itens | Where-Object { $_.Caminho -and (Test-Path -LiteralPath $_.Caminho) }); Listar-Do-Scanner $v
    Etapa 100 ''; "$($v.Itens.Count) item(ns) da última leitura dos discos ainda estão no PC."
}
function Rodar-Scanner {
    $pasta=Join-Path $script:Pasta 'baixados'; $arq=Join-Path $pasta 'msert.exe'; $log=Join-Path $env:SystemRoot 'debug\msert.log'; $p=$null
    try {
        Etapa 38 'Buscando o scanner da Microsoft'; Mostrar 'msert' 'Scanner da Microsoft em todos os discos' 'Baixando a versão de hoje' 'Baixando'
        [void](New-Item -ItemType Directory -Path $pasta -Force); Baixar-Arquivo (Endereco-Scanner) $arq 'msert'
        if (-not (Scanner-Assinado $arq)) { throw 'O arquivo baixado não tem a assinatura da Microsoft. Não abri.' }
        $antes=$(if (Test-Path -LiteralPath $log) { (Get-Item -LiteralPath $log).LastWriteTime } else { [datetime]::MinValue })
        $r=[Diagnostics.Stopwatch]::StartNew(); $p=Start-Process -FilePath $arq -ArgumentList '/N /F /Q' -PassThru; $h=$p.Handle
        try { $p.PriorityClass='BelowNormal' } catch {}
        while (-not $p.WaitForExit(1000)) {
            $m=$r.Elapsed.TotalMinutes; $tx=$(if ($m -ge 60) { '{0:N0} h {1:N0} min' -f [Math]::Floor($m/60),[Math]::Floor($m%60) } else { '{0:N0} min' -f [Math]::Floor($m) })
            Mostrar 'msert' $null "Lendo arquivo por arquivo há $tx. Pode levar horas. Dá pra usar o PC enquanto isso." 'Procurando'
            Etapa ([int](76+22*(1-[Math]::Exp(-$m/60)))) 'O scanner da Microsoft está lendo todos os discos'
        }
        if (-not (Test-Path -LiteralPath $log) -or (Get-Item -LiteralPath $log).LastWriteTime -le $antes) { throw "O scanner fechou sem deixar resultado (código $($p.ExitCode))." }
        $t=[IO.File]::ReadAllText($log); if ($t.Contains([string][char]0)) { $t=[Text.Encoding]::Unicode.GetString([IO.File]::ReadAllBytes($log)) }
        $v=Ler-Scanner $t; [void]$script:Rel.Add(''); [void]$script:Rel.Add("== Scanner da Microsoft (código $($p.ExitCode))"); $j=$t.LastIndexOf('Started On'); [void]$script:Rel.Add($t.Substring([Math]::Max(0,$j)))
        Listar-Do-Scanner $v
        if ($v.Itens.Count) { Mostrar 'msert' $null "Achou $($v.Itens.Count) item(ns). Estão na lista." 'Terminou'; return '' }
        if ($v.Limpo -and -not $v.Achou) { Mostrar 'msert' $null 'Leu todos os discos e não achou ameaça.' 'Limpo'; return '' }
        throw 'O scanner terminou, mas não consegui entender o resultado. Está guardado no virus.txt.'
    } catch {
        if ("$($_.Exception.Message)" -eq 'PARADO') { Mostrar 'msert' $null 'Você parou antes do fim.' 'Parado'; throw }
        [void]$script:Rel.Add("scanner: $($_.Exception.Message)"); Mostrar 'msert' $null "$($_.Exception.Message)" 'Não conferido'
        'O scanner da Microsoft não terminou, então os discos inteiros não foram conferidos.'
    } finally {
        if ($p) { try { if (-not $p.HasExited) { & "$env:SystemRoot\System32\taskkill.exe" /PID $p.Id /T /F 2>$null | Out-Null; [void]$p.WaitForExit(5000) } } catch {} }
        Remove-Item -LiteralPath $arq -Force -ErrorAction SilentlyContinue
    }
}

# ---------- QUARENTENA ----------
function Ler-Quarentena { if (Test-Path -LiteralPath $script:QuarLista) { $j=ConvertFrom-Json ([IO.File]::ReadAllText($script:QuarLista)); foreach ($i in $j) { $i } } }
function Salvar-Quarentena($l) { [void](New-Item -ItemType Directory -Path $script:Quar -Force); [IO.File]::WriteAllText("$script:QuarLista.novo",(ConvertTo-Json -InputObject @($l) -Depth 6)); Move-Item -LiteralPath "$script:QuarLista.novo" -Destination $script:QuarLista -Force }
function Matar-Do-Arquivo([string]$c) {
    # processo marcado como critico derruba o Windows se for fechado: nesse caso fica pro reinicio
    Carregar-Remocao; $preso=$false
    foreach ($p in @(Get-Process | Where-Object { $x=$null; try { $x=$_.Path } catch {}; $x -eq $c })) { if ([TurboPC.Remocao]::Critico($p.Id)) { $preso=$true; continue }; try { $p.Kill(); if (-not $p.WaitForExit(5000)) { $preso=$true } } catch { $preso=$true } }
    $preso
}
function Tirar-Registro($chave,$valor) {
    $a=[Microsoft.Win32.Registry]::GetValue($chave,$valor,$null); if ($null -eq $a) { return }
    Remove-ItemProperty -LiteralPath "Registry::$chave" -Name $valor -Force -ErrorAction Stop
    @{ Tipo='registro'; Chave=$chave; Valor=$valor; Dado="$a" }
}
function Parar-Servico($nome) { $k="HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services\$nome"; $a=[Microsoft.Win32.Registry]::GetValue($k,'Start',$null); if ($null -eq $a) { return }; [Microsoft.Win32.Registry]::SetValue($k,'Start',4,[Microsoft.Win32.RegistryValueKind]::DWord); Stop-Service -Name $nome -Force -ErrorAction SilentlyContinue; @{ Tipo='servico'; Chave=$k; Dado=[int]$a } }
function Parar-Tarefa($pasta,$nome) { Disable-ScheduledTask -TaskPath $pasta -TaskName $nome -ErrorAction Stop | Out-Null; Stop-ScheduledTask -TaskPath $pasta -TaskName $nome -ErrorAction SilentlyContinue; @{ Tipo='tarefa'; Pasta=$pasta; Nome=$nome } }
# corta tudo o que faz o arquivo abrir de novo; sem isso o virus volta
function Cortar-Ligacoes([string]$c) {
    foreach ($raiz in 'HKCU:\Software\Microsoft\Windows\CurrentVersion','HKLM:\Software\Microsoft\Windows\CurrentVersion','HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion') { foreach ($k in 'Run','RunOnce') { if (Test-Path "$raiz\$k") { $i=Get-Item "$raiz\$k"; foreach ($n in @($i.GetValueNames())) { if ((Tirar-Caminho "$($i.GetValue($n))") -eq $c) { try { Tirar-Registro $i.Name $n } catch {} } } } } }
    foreach ($t in @(Get-ScheduledTask -ErrorAction SilentlyContinue)) { foreach ($a in @($t.Actions)) { if ($a.Execute -and [Environment]::ExpandEnvironmentVariables("$($a.Execute)").Trim('" ') -eq $c -and "$($t.State)" -ne 'Disabled') { try { Parar-Tarefa $t.TaskPath $t.TaskName } catch {} } } }
    foreach ($k in @(Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue)) { $l="$($k.GetValue('ImagePath'))"; if ($l -and [int]$k.GetValue('Start',4) -ne 4 -and (Tirar-Caminho $l) -eq $c) { try { Parar-Servico $k.PSChildName } catch {} } }
}
function Pode-Tirar([string]$c,[bool]$doScanner=$false) {
    if (Do-Turbo $c) { throw 'É do próprio Destrava.' }
    if (-not (Test-Path -LiteralPath $c -PathType Leaf)) { throw 'O arquivo não está mais lá.' }
    if ($c -like "$env:SystemRoot\*" -and $script:NomesWin -contains [IO.Path]::GetFileNameWithoutExtension($c)) { throw 'É uma peça do Windows, no lugar certo. Não mexo.' }
    if ($c -like "$env:SystemRoot\*" -and -not (Assinatura-Funciona)) { throw 'O Windows não está conferindo assinaturas neste PC. Por segurança não mexo na pasta dele.' }
    # se o proprio scanner da Microsoft acusou, o selo dela no arquivo nao protege
    if (-not $doScanner -and (Assinatura $c) -eq 'microsoft') { throw 'É um arquivo original da Microsoft. Não mexo.' }
    if ($c -like "$env:SystemRoot\*" -and (Assinatura $c) -eq 'ilegivel') { throw 'Está na pasta do Windows e não deu pra ler a assinatura. Não mexo.' }
}
function Forcar-Arquivo([string]$c,[string]$dest) {
    # devolve onde ficou; Depois=$true quando so sai no proximo reinicio
    $s32="$env:SystemRoot\System32"
    try { [IO.File]::SetAttributes($c,'Normal') } catch {}
    try { Move-Item -LiteralPath $c -Destination $dest -Force -ErrorAction Stop; return @{ Onde=$dest; Depois=$false } } catch {}
    if ((Test-Path -LiteralPath $dest) -and (Test-Path -LiteralPath $c)) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
    & "$s32\takeown.exe" /F $c /A 2>$null | Out-Null; & "$s32\icacls.exe" $c /grant '*S-1-5-32-544:F' /C 2>$null | Out-Null
    try { [IO.File]::SetAttributes($c,'Normal') } catch {}
    [void](Matar-Do-Arquivo $c)
    try { Move-Item -LiteralPath $c -Destination $dest -Force -ErrorAction Stop; return @{ Onde=$dest; Depois=$false } } catch {}
    if ((Test-Path -LiteralPath $dest) -and (Test-Path -LiteralPath $c)) { Remove-Item -LiteralPath $dest -Force -ErrorAction SilentlyContinue }
    $lado="$c.bloqueado"
    try { [IO.File]::Move($c,$lado); return @{ Onde=$lado; Depois=$false } } catch {}
    Carregar-Remocao; if ([TurboPC.Remocao]::NoReinicio($c,$lado)) { return @{ Onde=$lado; Depois=$true } }
    throw 'O Windows não deixou tirar nem no reinício.'
}
function Remover-Ameacas {
    $ids=@($global:Sync.Escolha); $ok=0; $ruim=0; $dep=0; $i=0
    foreach ($id in $ids) {
        $i++; $a=$global:Sync.Virus[$id]; if (-not $a -or -not $a.Tira) { continue }
        Etapa ([int](95*($i-1)/$ids.Count)) "Removendo $($a.Nome)"; Mostrar $id $null 'Fechando e cortando o que faz ele voltar' 'Removendo'
        $lig=New-Object System.Collections.ArrayList; $reg=$null; $lista=New-Object System.Collections.ArrayList; foreach ($x in @(Ler-Quarentena)) { [void]$lista.Add($x) }
        try {
            $e=$a.Extra; $onde=''; $d=$false
            if ($a.Tipo -eq 'arquivo') {
                Pode-Tirar $id ($a.Extra -eq 'scanner'); foreach ($x in @(Cortar-Ligacoes $id)) { if ($x) { [void]$lig.Add($x) } }
                $vivo=Matar-Do-Arquivo $id
                $dest=Join-Path $script:Quar ('{0:yyyyMMddHHmmss}_{1}.bloqueado' -f (Get-Date),[guid]::NewGuid().ToString('N').Substring(0,8)); [void](New-Item -ItemType Directory -Path $script:Quar -Force)
                $f=Forcar-Arquivo $id $dest; $onde=$f.Onde; $d=[bool]($f.Depois -or ($vivo -and (Matar-Do-Arquivo $id)))
            } elseif ($a.Tipo -eq 'registro') { [void]$lig.Add((Tirar-Registro $e.Chave $e.Valor)) }
            elseif ($a.Tipo -eq 'tarefa') { [void]$lig.Add((Parar-Tarefa $e.Pasta $e.Nome)) }
            elseif ($a.Tipo -eq 'servico') { [void]$lig.Add((Parar-Servico $e.Nome)); $d=$true }
            $ok++; if ($d) { $dep++; $global:Sync.Reiniciar=$true }; $global:Sync.Virus.Remove($id)
            Mostrar $id $null $(if ($d) {'Sai de vez quando o PC reiniciar.'} else {'Está preso na quarentena. Dá pra devolver.'}) 'Removido'; Gravar "VÍRUS: tirei $id ($($a.Motivo)) reinício=$d"
        } catch { $ruim++; Mostrar $id $null "$($_.Exception.Message)" 'Não removeu' $true $true; Gravar "VÍRUS: não tirei ${id}: $($_.Exception.Message)" }
        finally {
            # guarda tambem o que foi cortado quando o arquivo resistiu, pra poder voltar
            if ($onde -or $lig.Count) { [void]$lista.Add([pscustomobject]@{ Id=[guid]::NewGuid().ToString('N'); Data=(Get-Date -Format 'dd/MM/yyyy HH:mm'); Nome=$a.Nome; Motivo=$a.Motivo; Origem=$(if ($onde) {$id} else {''}); Guardado=$onde; Ligacoes=@($lig) }); Salvar-Quarentena $lista }
        }
    }
    Etapa 100 ''; $r="$ok removido(s)."; if ($dep) { $r+=" $dep só sai(em) quando reiniciar." }; if ($ruim) { $r+=" $ruim resistiu(ram)." }; $r
}
function Listar-Quarentena {
    $l=@(Ler-Quarentena); foreach ($x in $l) { Mostrar "q:$($x.Id)" $x.Nome "Tirado em $($x.Data). $($x.Motivo) $($x.Origem)" 'Preso' $true $true }
    Etapa 100 ''; "$($l.Count) item(ns) na quarentena. Marca só o que você tem certeza que é seu."
}
function Devolver-Quarentena {
    $ids=@($global:Sync.Escolha); $fica=New-Object System.Collections.ArrayList; $ok=0; $ruim=0
    foreach ($x in @(Ler-Quarentena)) {
        if ($ids -notcontains "q:$($x.Id)") { [void]$fica.Add($x); continue }
        try {
            if ($x.Guardado) {
                if (Test-Path -LiteralPath $x.Origem) { throw 'Já existe um arquivo com esse nome no lugar.' }
                if (-not (Test-Path -LiteralPath $x.Guardado)) { throw 'O arquivo guardado sumiu.' }
                [void](New-Item -ItemType Directory -Path (Split-Path $x.Origem) -Force); Move-Item -LiteralPath $x.Guardado -Destination $x.Origem -ErrorAction Stop
            }
            foreach ($g in @($x.Ligacoes)) { if (-not $g) { continue }; switch ($g.Tipo) {
                'registro' { [Microsoft.Win32.Registry]::SetValue($g.Chave,$g.Valor,"$($g.Dado)",[Microsoft.Win32.RegistryValueKind]::String) }
                'servico'  { [Microsoft.Win32.Registry]::SetValue($g.Chave,'Start',[int]$g.Dado,[Microsoft.Win32.RegistryValueKind]::DWord) }
                'tarefa'   { Enable-ScheduledTask -TaskPath $g.Pasta -TaskName $g.Nome -ErrorAction Stop | Out-Null } } }
            $ok++; Mostrar "q:$($x.Id)" $null "Voltou pra $($x.Origem)" 'Devolvido'; Gravar "VÍRUS: devolvi $($x.Nome) $($x.Origem)"
        } catch { $ruim++; [void]$fica.Add($x); Mostrar "q:$($x.Id)" $null "$($_.Exception.Message)" 'Não devolveu' $true $true }
    }
    Salvar-Quarentena $fica; Etapa 100 ''; "$ok devolvido(s)$(if ($ruim) {", $ruim não deu"})."
}
function Carregar-Remocao {
    if ('TurboPC.Remocao' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
namespace TurboPC { public static class Remocao {
  [DllImport("kernel32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern bool MoveFileEx(string a, string b, int f);
  [DllImport("kernel32.dll", SetLastError=true)] static extern IntPtr OpenProcess(int a, bool h, int id);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll", SetLastError=true)] static extern bool IsProcessCritical(IntPtr h, ref bool c);
  public static bool NoReinicio(string a, string b) { return MoveFileEx(a, b, 4 | 1); }
  public static bool Critico(int id) {
    IntPtr h = OpenProcess(0x1000, false, id); if (h == IntPtr.Zero) return true;
    try { bool c = true; return !IsProcessCritical(h, ref c) || c; } catch (EntryPointNotFoundException) { return true; } finally { CloseHandle(h); }
  }
} }
'@
}

# ================= EQUIPAMENTOS =================
function Carregar-Tela {
    if ('TurboPC.Tela' -as [type]) { return }
    Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
namespace TurboPC {
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct Modo {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string Nome; public short a, b, Tam, Extra; public int Campos;
    public int X, Y, Rot, Fixo; public short c, d, e, f, g; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string Form;
    public short h; public int Bits, Larg, Alt, Flags, Hz, i, j, k, l, m, n, o, p; }
  [StructLayout(LayoutKind.Sequential, CharSet=CharSet.Unicode)] public struct Aparelho {
    public int Tam; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string Nome; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Desc;
    public int Estado; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Id; [MarshalAs(UnmanagedType.ByValTStr, SizeConst=128)] public string Chave; }
  public class Monitor { public string Id; public string Placa; public int Larg, Alt, Hz, Max; public bool Principal; }
  public static class Tela {
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern bool EnumDisplayDevicesW(string d, int i, ref Aparelho a, int f);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string d, int i, ref Modo m);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int ChangeDisplaySettingsExW(string d, ref Modo m, IntPtr h, int f, IntPtr p);
    static Modo Novo() { Modo m = new Modo(); m.Tam = (short)Marshal.SizeOf(typeof(Modo)); return m; }
    public static List<Monitor> Ver() {
      List<Monitor> r = new List<Monitor>();
      for (int i = 0; ; i++) {
        Aparelho a = new Aparelho(); a.Tam = Marshal.SizeOf(typeof(Aparelho)); if (!EnumDisplayDevicesW(null, i, ref a, 0)) break;
        if ((a.Estado & 1) == 0) continue;
        Modo at = Novo(); if (!EnumDisplaySettingsW(a.Nome, -1, ref at)) continue;
        Monitor t = new Monitor(); t.Id = a.Nome; t.Placa = a.Desc; t.Larg = at.Larg; t.Alt = at.Alt; t.Hz = at.Hz; t.Max = at.Hz; t.Principal = (a.Estado & 4) != 0;
        Modo m = Novo(); for (int j = 0; EnumDisplaySettingsW(a.Nome, j, ref m); j++) { if (m.Larg == at.Larg && m.Alt == at.Alt && m.Bits == at.Bits && m.Hz > t.Max) t.Max = m.Hz; m = Novo(); }
        r.Add(t);
      } return r; }
    public static int Mudar(string d, int hz) {
      Modo m = Novo(); if (!EnumDisplaySettingsW(d, -1, ref m)) return -9; m.Hz = hz; m.Campos = 0x400000 | 0x80000 | 0x100000 | 0x40000;
      int t = ChangeDisplaySettingsExW(d, ref m, IntPtr.Zero, 2, IntPtr.Zero); if (t != 0) return t; return ChangeDisplaySettingsExW(d, ref m, IntPtr.Zero, 1, IntPtr.Zero); }
  } }
'@
}
$script:MarcaRam=@{ '04CB'='ADATA';'04CD'='G.Skill';'059B'='Crucial';'0198'='Kingston';'01BA'='PNY';'014F'='Transcend';'029E'='Corsair';'02FE'='Elpida';'00CE'='Samsung';'80CE'='Samsung';'00AD'='SK hynix';'80AD'='SK hynix';'002C'='Micron';'802C'='Micron';'04EF'='Team Group';'0B9E'='Patriot';'8502'='Patriot' }
function Marca-Ram([string]$m) { $m=$m.Trim(); $k=($m -replace '^0x','').ToUpper(); if ($k.Length -ge 4 -and $script:MarcaRam[$k.Substring(0,4)]) { return $script:MarcaRam[$k.Substring(0,4)] }; if (-not $m -or $m -match '^(Unknown|Undefined|[0-9A-F]{4,}|0x.*)$') { return '' }; $m }
# velocidade escrita no codigo do pente (o que ele aguenta de verdade)
function Veloc-Codigo([string]$c) {
    $c=$c.Trim().ToUpper()
    if ($c -match '^KF([45])(\d{2})') { return [int]$matches[2]*100 }
    foreach ($v in '8000','7600','7200','6800','6600','6400','6200','6000','5600','5200','4800','4600','4400','4266','4133','4000','3866','3800','3733','3600','3466','3333','3200','3000','2933','2800','2666','2400','2133') { if ($c -match "(?<!\d)$v(?!\d)") { return [int]$v } }
    0
}
function Nivel-Pc {
    if ($global:Sync -and $global:Sync.NivelPc) { return $global:Sync.NivelPc }
    $v=0.0; $n=''; try { $g=Ler-Gpu; if ($g -and $g[2]) { $v=[double]$g[2] } } catch {}
    $pl=@(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -and $_.Name -notmatch 'Basic|Virtual|Remote|Parsec|Mirror' }); $n=($pl | ForEach-Object { $_.Name }) -join ' / '
    $int=($n -match 'UHD|HD Graphics|Iris|Radeon\(?T?M?\)? (Vega \d+ )?Graphics|Vega \d Graphics' -and $n -notmatch 'GeForce|RTX|GTX|RX \d|Arc A|Arc B')
    $ram=0; try { $ram=[Math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory/1GB) } catch {}
    $t=$(if ($int -or ($v -gt 0 -and $v -lt 4500)) {'fraco'} elseif ($v -lt 9000) {'medio'} else {'forte'})
    if ($ram -gt 0 -and $ram -lt 9) { $t='fraco' }
    $r=@{ Nivel=$t; Vram=$v; Placas=$pl.Count; Nome=$n; Rtx=($n -match 'RTX'); Integrada=$int; Ram=$ram }
    if ($global:Sync) { $global:Sync.NivelPc=$r }; $r
}
# ---------- nota do PC: estimativa pra jogar em 1080p, pela classe da placa, memoria e processador ----------
function Classe-Placa([string]$n,[double]$vram) {
    $nb=$n -match 'Laptop|Mobile|Max-Q'
    $c=0
    if ($n -match 'RTX\s*(\d)0(\d)0\s*(Ti|SUPER)?') { $g=[int]$matches[1]; $m=[int]$matches[2]; $c=$(if ($g -ge 5) { if ($m -ge 6) {4} else {3} } elseif ($g -eq 4) { if ($m -ge 7 -or ($m -eq 6 -and $n -match '4060\s*Ti')) {4} else {3} } elseif ($g -eq 3) { if ($m -ge 7 -or ($m -eq 6 -and $n -match '3060\s*Ti')) {4} elseif ($m -eq 6) {3} else {2} } else { if ($m -ge 8) {4} else {3} }) }
    elseif ($n -match 'GTX\s*(\d{3,4})') { $m=[int]$matches[1]; $c=$(if ($m -in 1070,1080,1660) {3} elseif ($m -in 1060,1650,970,980) {2} elseif ($m -eq 1050) {2} else {1}) }
    elseif ($n -match 'RX\s*(\d{3,4})') { $m=[int]$matches[1]; $c=$(if ($m -ge 9060 -or ($m -ge 7700 -and $m -lt 8000) -or ($m -ge 6700 -and $m -lt 7000)) {4} elseif ($m -in 5600,5700,6600,6650,7600) {3} elseif ($m -in 470,480,570,580,590,5500,6500,6400) {2} else {1}) }
    elseif ($n -match 'Arc.*(B5[78]0|A7[57]0)') { $c=3 } elseif ($n -match 'Arc.*(A380|A5\d0)') { $c=2 } elseif ($n -match '(6|7|8)[68]0M|890M|Z1') { $c=2 }
    if (-not $c) { $c=$(if ($n -match 'UHD|HD Graphics|Iris|Vega|Radeon.*Graphics' -or $vram -lt 2500) {1} elseif ($vram -lt 5000) {2} elseif ($vram -lt 9000) {3} else {4}) }
    if ($nb -and $c -gt 2) { $c-- }; if ($c -gt 2 -and $vram -gt 0 -and $vram -lt 4500) { $c=2 }; $c
}
function Nota-Pc([string]$placa,[double]$vram,[double]$ram,[int]$nucleos,[int]$pentes=2) {
    $c=0; foreach ($p in ($placa -split ' / ')) { $c=[Math]::Max($c,(Classe-Placa $p $vram)) }; $porque=New-Object System.Collections.ArrayList
    if ($c -eq 1) { [void]$porque.Add('a placa de vídeo') } elseif ($c -eq 2) { [void]$porque.Add('a placa de vídeo, nos jogos novos') }
    if ($ram -gt 0 -and $ram -lt 7.5) { $c=[Math]::Min($c,1); [void]$porque.Add('a pouca memória') } elseif ($ram -gt 0 -and $ram -lt 15 -and $c -gt 2) { $c=[Math]::Max(2,$c-1); [void]$porque.Add('a memória abaixo de 16 GB') }
    if ($nucleos -gt 0 -and $nucleos -lt 4) { $c=[Math]::Min($c,1); [void]$porque.Add('o processador') } elseif ($nucleos -gt 0 -and $nucleos -lt 6 -and $c -gt 3) { $c=3; [void]$porque.Add('o processador de poucos núcleos') }
    $v='#8DC5A5'; $a='#DDBE7C'; $r='#DE7F76'
    $t=$(switch ($c) { 4 {'PC muito bom pra jogo'} 3 {'PC bom pra jogo'} 2 {'PC pra jogo leve e médio'} default {'PC pra jogo leve'} })
    $l=$(switch ($c) { 4 {@(@('Voa',100,$v),@('Voa',95,$v),@('Roda no alto',85,$v))} 3 {@(@('Voa',95,$v),@('Roda no alto',80,$v),@('Roda no médio',58,$a))} 2 {@(@('Roda bem',80,$v),@('Roda no médio',55,$a),@('Só no baixo',30,$a))} default {@(@('Roda no médio',55,$a),@('Só no baixo',28,$a),@('Vai sofrer',10,$r))} })
    @{ Classe=$c; Titulo=$t; Cor=$(if ($c -ge 3) {$v} elseif ($c -eq 2) {$a} else {$r}); Sub=$(if ($porque.Count) { "O que segura: $($porque -join ' e ')." } else { 'Placa, processador e memória equilibrados.' })+' Estimativa pra 1080p.'
       Itens=@(for ($i=0; $i -lt 3; $i++) { ,@(@('Jogos leves','Jogos médios','Jogos pesados')[$i],@('CS2, Valorant, Minecraft','GTA V, Fortnite, EA FC','Cyberpunk, Alan Wake 2')[$i],$l[$i][0],$l[$i][1],$l[$i][2]) }) }
}
function Ver-Equipamentos {
    $o=New-Object System.Collections.ArrayList; [void]$o.Add("EQUIPAMENTOS $(Get-Date -Format 'dd/MM/yyyy HH:mm')"); $script:EqN=0; $script:EqDica=0
    function Linha($n,$d,$e,$id,[bool]$m) { $script:EqN++; if (-not $id) { $id="eq$($script:EqN)" }; [void]$o.Add("$n | $d | $e"); if ($e -match '^(Melhorar|Dica)') { $script:EqDica++ }; Mostrar $id $n $d $e $m $false }
    function Parte($t,[scriptblock]$b) { try { & $b } catch { [void]$o.Add("$t : não deu pra ler ($($_.Exception.Message))"); Linha $t 'O Windows não informou.' '' } }
    Etapa 5 'Lendo processador e placa-mãe'
    Parte 'Processador' { foreach ($c in @(Get-CimInstance Win32_Processor)) { Linha "$($c.Name)".Trim() "Processador. $($c.NumberOfCores) núcleos, $($c.NumberOfLogicalProcessors) threads, até $('{0:N1}' -f ($c.MaxClockSpeed/1000)) GHz de base. Soquete $($c.SocketDesignation)" 'Processador' } }
    Parte 'Placa-mãe' { $b=Get-CimInstance Win32_BaseBoard | Select-Object -First 1; $i=Get-CimInstance Win32_BIOS | Select-Object -First 1; Linha "$($b.Manufacturer) $($b.Product)".Trim() "Placa-mãe. BIOS $($i.SMBIOSBIOSVersion), de $(Dia-Br $i.ReleaseDate)" 'Placa-mãe' }
    Etapa 25 'Lendo a placa de vídeo'
    Parte 'Placa de vídeo' { $n=Nivel-Pc; foreach ($g in @(Get-CimInstance Win32_VideoController | Where-Object { $_.Name -and $_.Name -notmatch 'Basic|Virtual|Remote|Parsec|Mirror' })) { $dv=$(if ($g.Name -match 'NVIDIA') { Versao-Nvidia "$($g.DriverVersion)" } else { "$($g.DriverVersion)" }); Linha $g.Name "Placa de vídeo.$(if ($n.Vram -gt 0 -and ($n.Placas -eq 1 -or $g.Name -match 'NVIDIA|RX|Arc')) {" $([Math]::Round($n.Vram/1024)) GB de memória."}) Driver $dv, de $(Dia-Br $g.DriverDate)" 'Placa de vídeo' } }
    Etapa 40 'Lendo a memória'
    Parte 'Memória RAM' {
        $p=@(Get-CimInstance Win32_PhysicalMemory); if (-not $p.Count) { throw 'vazio' }
        $tot=($p | Measure-Object Capacity -Sum).Sum; $sl=0; try { $sl=[int](Get-CimInstance Win32_PhysicalMemoryArray | Measure-Object MemoryDevices -Sum).Sum } catch {}
        $tp=$(switch ([int]$p[0].SMBIOSMemoryType) { 24 {'DDR3'} 26 {'DDR4'} 34 {'DDR5'} 30 {'LPDDR4'} 35 {'LPDDR5'} default {''} }); $vel=[int]$p[0].ConfiguredClockSpeed
        Linha "$('{0:N0}' -f ($tot/1GB)) GB de memória $tp" "$($p.Count) pente(s)$(if ($sl -ge $p.Count) {" em $sl espaço(s)"}), rodando a $vel MHz" 'Memória'
        foreach ($m in $p) { Linha "$(Marca-Ram "$($m.Manufacturer)") $("$($m.PartNumber)".Trim())".Trim() "Pente de $('{0:N0}' -f ($m.Capacity/1GB)) GB, no espaço $($m.DeviceLocator)" 'Pente' }
        $ag=[Math]::Max((Veloc-Codigo "$($p[0].PartNumber)"),[int]$p[0].Speed)
        if ($vel -gt 0 -and $ag -gt $vel+100) { Linha "Sua memória aguenta $ag MHz e está a $vel" 'Dá pra ganhar FPS de graça: entra na BIOS e liga o XMP, DOCP ou EXPO.' 'Melhorar' }
        if ($p.Count -eq 1 -and $tp -notmatch 'LP') { Linha 'Só um pente de memória' 'Com dois pentes iguais o jogo engasga menos. Com vídeo integrado a diferença é bem grande.' 'Melhorar' }
        if ($tot -lt 15GB) { Linha 'Pouca memória para jogo atual' 'Com 16 GB os jogos novos param de travar por falta de memória.' 'Melhorar' }
    }
    Etapa 60 'Lendo os discos'
    Parte 'Discos' { foreach ($d in @(Get-PhysicalDisk | Sort-Object DeviceId)) { $t=$(if ("$($d.BusType)" -eq 'NVMe') {'SSD NVMe'} elseif ("$($d.MediaType)" -eq 'SSD') {'SSD'} elseif ("$($d.MediaType)" -eq 'HDD' -or "$($d.FriendlyName)" -match '^(WDC )?WD\d{2,}[A-Z]{2}|^ST\d{3,}[A-Z]|^TOSHIBA (DT|HDW)|^HGST|^Hitachi') {'HD'} else {'Disco'}); $ok=("$($d.HealthStatus)" -in 'Healthy','Íntegro','Saudável',''); Linha "$($d.FriendlyName)" "$t de $('{0:N0}' -f ($d.Size/1e9)) GB. Saúde: $(if ($ok) {'boa'} else {'com aviso do Windows'})" $(if ($ok) {'Disco'} else {'Atenção'}) } }
    Parte 'Disco do Windows' { if ((Tipos-Disco)["$env:SystemDrive"] -eq 'HD') { Linha 'O Windows está num HD' 'Trocar por um SSD é o que mais muda um PC lento: liga, abre jogo e carrega muito mais rápido.' 'Melhorar' } }
    Etapa 75 'Lendo os monitores'
    Parte 'Monitor' {
        Carregar-Tela; $nm=@(); try { $nm=@(Get-CimInstance -Namespace root/wmi -ClassName WmiMonitorID -ErrorAction Stop | ForEach-Object { (-join ($_.UserFriendlyName | Where-Object { $_ } | ForEach-Object { [char]$_ })) }) } catch {}
        $v=@([TurboPC.Tela]::Ver()); $k=0
        foreach ($m in $v) { $k++; Linha $(if ($nm.Count -eq 1 -and $v.Count -eq 1 -and $nm[0]) { "Monitor $($nm[0])" } else { "Monitor $k$(if ($m.Principal) {' (principal)'})" }) "$($m.Larg) x $($m.Alt)$(if ($m.Hz -gt 1) {", rodando a $($m.Hz) Hz"})" 'Monitor'
            if ($m.Hz -gt 1 -and $m.Max -gt $m.Hz+5) { Linha "O monitor $k vai até $($m.Max) Hz e está em $($m.Hz)" "Mudar deixa tudo mais fluido. Marca e clica em Aplicar." 'Melhorar' "hz|$($m.Id)|$($m.Max)" $true } }
        if ($nm.Count -gt 1) { Linha ($nm -join ', ') 'Modelos dos monitores ligados' 'Monitor' }
    }
    Etapa 85 'Lendo som e rede'
    Parte 'Som' { $s=@(Get-CimInstance Win32_SoundDevice | Where-Object { $_.Name -and $_.Name -notmatch 'Virtual|NVIDIA High' } | ForEach-Object { $_.Name } | Select-Object -Unique); if ($s.Count) { Linha ($s -join ', ') 'Aparelhos de som' 'Som' } }
    Parte 'Rede' { foreach ($r in @(Get-NetAdapter -Physical -ErrorAction Stop | Where-Object { "$($_.Status)" -eq 'Up' })) { Linha $r.InterfaceDescription "Rede ligada a $($r.LinkSpeed)" 'Rede' } }
    Parte 'Bateria' { if (Tem-Bateria) { Linha 'Notebook' $(if (Na-Bateria) {'Está na bateria: o jogo roda bem mais lento. Liga na tomada pra jogar.'} else {'Ligado na tomada.'}) $(if (Na-Bateria) {'Melhorar'} else {'Notebook'}) } }
    Parte 'Windows' {
        $w=Get-CimInstance Win32_OperatingSystem; Linha "$($w.Caption)".Trim() "Versão $($w.Version), instalado em $(Dia-Br $w.InstallDate)" 'Windows'
        $g=$null; try { $g=Get-CimInstance -Namespace root/Microsoft/Windows/DeviceGuard -ClassName Win32_DeviceGuard -ErrorAction Stop } catch {}
        if ($g -and @($g.SecurityServicesRunning) -contains 2) { Linha 'Integridade de memória ligada' 'É uma proteção contra vírus que custa uns 5% de FPS, e mais em processador antigo. Não desligo sozinho: a escolha é sua, em Segurança do Windows, Segurança do dispositivo.' 'Dica' }
    }
    try { $n=Nivel-Pc; $nu=[int](Get-CimInstance Win32_Processor | Measure-Object NumberOfCores -Sum).Sum; $global:Sync.Nota=Nota-Pc $n.Nome $n.Vram $n.Ram $nu; [void]$o.Add("NOTA: $($global:Sync.Nota.Titulo) | $($global:Sync.Nota.Sub)") } catch { $global:Sync.Nota=$null; [void]$o.Add("nota: $($_.Exception.Message)") }
    Set-Content -LiteralPath (Join-Path $script:Dados 'equipamentos.txt') -Value $o -Encoding UTF8
    Etapa 100 ''; $(if ($script:EqDica) { "$($script:EqDica) coisa(s) dão pra melhorar neste PC. Estão em amarelo." } else { 'Está tudo rodando como devia.' })
}
function Aplicar-Tela {
    Carregar-Tela; $ok=0
    foreach ($id in @($global:Sync.Escolha)) { $q="$id".Split('|'); if ($q[0] -ne 'hz') { continue }; $a=@([TurboPC.Tela]::Ver() | Where-Object { $_.Id -eq $q[1] })[0]; $r=[TurboPC.Tela]::Mudar($q[1],[int]$q[2])
        if ($r -eq 0) { $ok++; Mostrar $id $null "Agora em $($q[2]) Hz. Antes: $($a.Hz) Hz." 'Feito'; Gravar "Monitor $($q[1]): $($a.Hz) Hz para $($q[2]) Hz" } else { Mostrar $id $null 'O monitor não aceitou. Ficou como estava.' 'Erro' } }
    Etapa 100 ''; "$ok monitor(es) ajustado(s)."
}

# ================= MEUS JOGOS =================
$script:JogosDir = Join-Path $script:Pasta 'jogos'
$script:MarcaJogo = 'UnityPlayer.dll','steam_api64.dll','steam_api.dll','bink2w64.dll','EOSSDK-Win64-Shipping.dll','PhysX3_x64.dll','GameAssembly.dll','amd_fidelityfx_dx12.dll','nvngx_dlss.dll'
function Exe-Do-Jogo([string]$p) {
    $l=@(Get-ChildItem -LiteralPath $p -Filter *.exe -File -Recurse -Depth 4 -ErrorAction SilentlyContinue | Where-Object { $_.Name -notmatch 'unins|setup|install|redist|crash|report|launcher|anticheat|EasyAnti|BEService|dotnet|vc_|dxweb|helper|overlay|updater|benchmark|editor|server|config|touchup|cleanup|\btest\b|mods?\b|trainer' })
    $s=@($l | Where-Object { $_.Name -match '-Shipping\.exe$' } | Sort-Object Length -Descending)
    if ($s.Count) { return $s[0].FullName }; $st=@($l | Where-Object { $_.Name -notmatch 'trial|demo' }); if ($st.Count) { $l=$st }; $m=@($l | Sort-Object Length -Descending); if ($m.Count) { $m[0].FullName }
}
function Novo-Jogo($l,$nome,$pasta,$loja,$exe,$capa,$appid) {
    if (-not $nome -or -not $pasta) { return }; $pasta="$pasta".Replace('/','\').TrimEnd('\')
    if ($nome -match 'Steamworks|Redistributable|^Proton|Steam Linux|Wallpaper Engine|Launcher$|Unreal Engine|Quixel|Soundtrack|Dedicated Server|SDK$') { return }
    if (-not (Test-Path -LiteralPath $pasta)) { return }
    if (@($l | Where-Object { $_.Pasta -eq $pasta -or $pasta -like "$($_.Pasta)\*" }).Count) { return }
    [void]$l.Add([pscustomobject]@{ Id="jogo:$pasta"; Nome=("$nome" -replace '[™®©]','').Trim(); Pasta=$pasta; Loja=$loja; Exe=$exe; Capa=$capa; AppId=$appid })
}
# jogo que a pessoa mostrou onde esta
$script:MeusJogos = Join-Path $script:Pasta 'jogos_meus.json'
function Ler-Meus { if (Test-Path -LiteralPath $script:MeusJogos) { $q=ConvertFrom-Json ([IO.File]::ReadAllText($script:MeusJogos)); foreach ($i in $q) { $i } } }
function Raiz-Do-Jogo([string]$exe) { $p=Split-Path $exe; while ((Split-Path $p -Leaf) -match '^(bin|binaries|win64|win32|x64|x86|bin64|retail|wingdk|release)$' -and (Split-Path $p)) { $p=Split-Path $p }; $c=Split-Path $p; if ($c -and (Test-Path -LiteralPath (Join-Path $p 'Content\Paks')) -and $c.Length -gt 3 -and (Split-Path $c -Leaf) -notmatch '^(games?|jogos?|common|program files.*)$') { $p=$c }; $p }
function Adicionar-Jogo([string]$exe) {
    if ($exe -notmatch '\.exe$' -or -not (Test-Path -LiteralPath $exe)) { throw 'Escolhe um arquivo .exe.' }; if ($exe -like "$env:SystemRoot\*") { throw 'Isso é do Windows, não é um jogo.' }
    $r=Raiz-Do-Jogo $exe; if ($r.Length -le 3) { throw 'O jogo precisa estar dentro de uma pasta.' }
    $n="$((Get-Item -LiteralPath $exe).VersionInfo.ProductName)".Trim(); if ($n.Length -lt 3 -or $n -match 'Unreal|Unity|BootstrapPackagedGame|Windows|Microsoft|Launcher') { $n=Split-Path $r -Leaf }
    $l=@(Ler-Meus | Where-Object { $_.Exe -ne $exe })+@([pscustomobject]@{ Nome=$n; Pasta=$r; Exe=$exe }); [IO.File]::WriteAllText($script:MeusJogos,(ConvertTo-Json -InputObject @($l) -Depth 3)); $n
}
function Ler-Vdf([string]$arq,[string]$chave) { $t=[IO.File]::ReadAllText($arq); @([regex]::Matches($t,'"'+$chave+'"\s+"([^"]*)"') | ForEach-Object { $_.Groups[1].Value.Replace('\\','\') }) }
# ---------- capa dos jogos ----------
$script:CapasDir = Join-Path $script:Pasta 'capas'
function Limpar-Nome([string]$n) { ($n.ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD) -replace '\p{M}','' -replace '\b(legacy|enhanced|edition|deluxe|ultimate|definitive|remastered|complete|goty|pc|the|digital|standard)\b','' -replace '[^a-z0-9]','') }
function Palavras([string]$n) { @((($n.ToLowerInvariant().Normalize([Text.NormalizationForm]::FormD) -replace '\p{M}','' -replace '[^a-z0-9]+',' ').Trim() -split ' ') | Where-Object { $_ -and $_ -notin 'legacy','enhanced','edition','deluxe','ultimate','definitive','remastered','complete','goty','pc','the' }) }
function Baixar-Bytes([string]$u,[int]$ms=8000) {
    $q=[Net.HttpWebRequest]::Create($u); $q.Timeout=$ms; $q.ReadWriteTimeout=$ms; $q.UserAgent='Mozilla/5.0 Destrava'; $q.AutomaticDecompression='GZip,Deflate'
    $s=$q.GetResponse(); try { $m=New-Object IO.MemoryStream; $s.GetResponseStream().CopyTo($m); ,$m.ToArray() } finally { $s.Close() }
}
function Escolher-Loja($itens,[string]$nome) {
    # nome igual primeiro; depois o que comeca igual. Na duvida nao poe capa errada.
    $a=Limpar-Nome $nome; if ($a.Length -lt 3) { return }
    $l=@($itens | Where-Object { $_.id -and $_.name -notmatch 'Soundtrack|Demo$|Season Pass|Artbook|\bDLC\b' })
    $x=@($l | Where-Object { (Limpar-Nome $_.name) -eq $a }); if ($x.Count) { return $x[0] }
    # depois por palavra inteira: "VI" nao pode virar "Vice City", nem um jogo virar a continuacao dele
    $pa=@(Palavras $nome); if ($pa.Count -lt 2) { return }
    $x=@($l | Where-Object { $pb=@(Palavras $_.name); $n=[Math]::Min($pa.Count,$pb.Count); $m=$(if ($pa.Count -gt $pb.Count) {$pa} else {$pb}); $n -ge 2 -and ($pa[0..($n-1)] -join ' ') -eq ($pb[0..($n-1)] -join ' ') -and $m[$n] -notmatch '^(\d+|[ivx]+|part|episode|chapter)$' }); if ($x.Count) { $x[0] }
}
function Capa-Do-Pacote($j) { $a=Join-Path $j.Pasta 'MicrosoftGame.Config'; if (Test-Path -LiteralPath $a) { if ([IO.File]::ReadAllText($a) -match 'Square480x480Logo="([^"]+)"') { $p=Join-Path $j.Pasta $matches[1]; if (Test-Path -LiteralPath $p) { $p } } } }
function Trocar-Capa($j,[string]$img) { [void](New-Item -ItemType Directory -Path $script:CapasDir -Force); $d=Join-Path $script:CapasDir "$(Id-Jogo $j).minha"; Copy-Item -LiteralPath $img -Destination $d -Force; $j.Capa=$d }
function Buscar-Capa($j) {
    if (-not (Test-Path -LiteralPath (Join-Path $script:CapasDir "$(Id-Jogo $j).minha")) -and $j.Capa -and (Test-Path -LiteralPath $j.Capa)) { return $j.Capa }
    [void](New-Item -ItemType Directory -Path $script:CapasDir -Force); $f=Join-Path $script:CapasDir "$(Id-Jogo $j).v2.jpg"; $minha=Join-Path $script:CapasDir "$(Id-Jogo $j).minha"; if (Test-Path -LiteralPath $minha) { return $minha }; if (Test-Path -LiteralPath $f) { return $f }
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $id=$j.AppId; $mini=''
    if (-not $id) {
        $t=[Text.Encoding]::UTF8.GetString((Baixar-Bytes "https://store.steampowered.com/api/storesearch/?term=$([Uri]::EscapeDataString(($j.Nome -replace '^GTA ?(6|VI)\b.*','Grand Theft Auto VI' -replace '\b(Legacy|Enhanced|PC)\b','').Trim()))&l=english&cc=US"))
        $x=Escolher-Loja @((ConvertFrom-Json $t).items) ($j.Nome -replace '^GTA ?(6|VI)\b.*','Grand Theft Auto VI'); if (-not $x) { return }; $id=$x.id; $mini="$($x.tiny_image)"
    }
    $fontes=@("https://cdn.cloudflare.steamstatic.com/steam/apps/$id/library_600x900.jpg","https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/$id/library_600x900.jpg")
    # jogo novo guarda a capa num endereco com codigo: ai usa a imagem da loja
    if ($mini -match '^https://[\w.-]+\.(steamstatic|akamaihd)\.(com|net)/') { $fontes+=($mini -replace 'capsule_231x87','header'); $fontes+=$mini }; $fontes+="https://cdn.cloudflare.steamstatic.com/steam/apps/$id/header.jpg"
    foreach ($u in $fontes) { try { $b=Baixar-Bytes $u; if ($b.Length -gt 2000 -and $b[0] -eq 255 -and $b[1] -eq 216) { [IO.File]::WriteAllBytes($f,$b); return $f } } catch {} }
}
function Buscar-Capas {
    $n=0; $l=@($global:Sync.Jogos); $ruim=0
    foreach ($j in $l) { $n++; Etapa ([int](70+28*$n/$l.Count)) "Pegando a capa de $($j.Nome)"; if ($ruim -ge 3) { break }; try { $j.Capa=Buscar-Capa $j; if (-not $j.Capa) { $j.Capa=Capa-Do-Pacote $j } } catch { $j.Capa=Capa-Do-Pacote $j; $ruim++; Gravar "Capa de $($j.Nome): $($_.Exception.Message)" } }
}
# levanta os arquivos de configuracao dos jogos que ainda nao sei ajustar (so graficos, so le, fica neste PC)
function Levantar-Configs {
    $o=New-Object System.Collections.ArrayList; $doc=[Environment]::GetFolderPath('MyDocuments')
    foreach ($j in @($global:Sync.Jogos)) {
        if (@(Configs-Do-Jogo $j).Count) { continue }; $a=($j.Nome.ToLowerInvariant() -replace '[^a-z0-9]',''); if ($a.Length -lt 3) { continue }; [void]$o.Add("#### $($j.Nome) | $($j.Pasta)")
        $al=New-Object System.Collections.ArrayList; [void]$al.Add($j.Pasta)
        foreach ($b in $env:LOCALAPPDATA,(Join-Path $env:USERPROFILE 'AppData\LocalLow'),$env:APPDATA,$doc,(Join-Path $doc 'My Games'),(Join-Path $env:USERPROFILE 'Saved Games')) { foreach ($d in @(Get-ChildItem -LiteralPath $b -Directory -ErrorAction SilentlyContinue)) { foreach ($x in @($d)+@(Get-ChildItem -LiteralPath $d.FullName -Directory -ErrorAction SilentlyContinue)) { $n=($x.Name.ToLowerInvariant() -replace '[^a-z0-9]',''); if ($n.Length -ge 4 -and ($n -eq $a -or $n.StartsWith($a) -or ($n.Length -ge 6 -and $a.StartsWith($n)))) { [void]$al.Add($x.FullName) } } } }
        foreach ($p in @($al | Select-Object -Unique)) { foreach ($f in @(Get-ChildItem -LiteralPath $p -File -Recurse -Depth 3 -ErrorAction SilentlyContinue | Where-Object { $_.Length -lt 200KB -and $_.Name -match '\.(ini|cfg|json|xml|txt|config)$' -and $_.Name -match 'graph|video|setting|config|option|display|render|screen|setup|engine|prefs|runtime' -and $_.Name -notmatch 'user(name|data)|account|login|token|auth|crash|log' } | Select-Object -First 8)) {
            [void]$o.Add("== $($f.FullName)"); foreach ($l in @(Get-Content -LiteralPath $f.FullName -TotalCount 90 -ErrorAction SilentlyContinue)) { if ($l -match 'graph|qualit|shadow|textur|resol|vsync|aa|scale|dlss|fsr|detail|effect|light|reflect|frame|fps|window|full|level|preset|height|width|foliage|volumetric|^\s*"?[\w.]+"?\s*[=:]\s*"?-?[\d.]+' -and $l -notmatch 'token|pass|mail|user|account|session|key"' -or $l -match '"StringValue": "[\w .:()-]{1,40}"$' -or $f.Name -eq 'RuntimeOptions.ini') { [void]$o.Add("  $($l.Substring(0,[Math]::Min(160,$l.Length)))") } } } }
    }
    Set-Content -LiteralPath (Join-Path $script:Dados 'configs_jogos.txt') -Value $o -Encoding UTF8
}
function Achar-Jogos {
    $l=New-Object System.Collections.ArrayList; $falhas=New-Object System.Collections.ArrayList
    function Fonte($n,[scriptblock]$b) { try { & $b } catch { [void]$falhas.Add("${n}: $($_.Exception.Message)") } }
    Fonte 'Meus' { foreach ($q in @(Ler-Meus)) { if ($q) { Novo-Jogo $l $q.Nome $q.Pasta 'Você colocou' $q.Exe $null } } }
    Etapa 10 'Procurando na Steam'
    Fonte 'Steam' {
        $st="$([Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Valve\Steam','SteamPath',''))".Replace('/','\')
        if ($st -and (Test-Path -LiteralPath $st)) {
            $bib=@($st); $v=Join-Path $st 'steamapps\libraryfolders.vdf'; if (Test-Path -LiteralPath $v) { $bib+=@(Ler-Vdf $v 'path') }
            foreach ($b in @($bib | Select-Object -Unique)) { $d=Join-Path $b 'steamapps'; if (-not (Test-Path -LiteralPath $d)) { continue }
                foreach ($a in @(Get-ChildItem -LiteralPath $d -Filter 'appmanifest_*.acf' -File -ErrorAction SilentlyContinue)) {
                    $n=@(Ler-Vdf $a.FullName 'name')[0]; $i=@(Ler-Vdf $a.FullName 'installdir')[0]; $id=@(Ler-Vdf $a.FullName 'appid')[0]; if (-not $n -or -not $i) { continue }
                    $c=$null; $cache=Join-Path $st 'appcache\librarycache'; $q=Join-Path $cache "${id}_library_600x900.jpg"
                    if (Test-Path -LiteralPath $q) { $c=$q } elseif (Test-Path -LiteralPath (Join-Path $cache $id)) { $c=@(Get-ChildItem -LiteralPath (Join-Path $cache $id) -Filter 'library_600x900*.jpg' -Recurse -ErrorAction SilentlyContinue)[0].FullName }
                    Novo-Jogo $l $n (Join-Path $d "common\$i") 'Steam' $null $c $id
                } }
        }
    }
    Etapa 35 'Procurando na Epic, GOG, EA, Ubisoft e outras'
    Fonte 'Epic' { $d=Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests'; if (Test-Path -LiteralPath $d) { foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter *.item -File)) { $j=ConvertFrom-Json ([IO.File]::ReadAllText($f.FullName)); if (@($j.AppCategories) -contains 'games' -or -not $j.AppCategories) { Novo-Jogo $l $j.DisplayName $j.InstallLocation 'Epic' $(if ($j.LaunchExecutable) { Join-Path $j.InstallLocation $j.LaunchExecutable.Replace('/','\') }) $null } } } }
    Fonte 'GOG' { $k='HKLM:\SOFTWARE\WOW6432Node\GOG.com\Games'; if (Test-Path $k) { foreach ($i in @(Get-ChildItem $k)) { Novo-Jogo $l $i.GetValue('gameName') $i.GetValue('path') 'GOG' $i.GetValue('exe') $null } } }
    Fonte 'Ubisoft' { $k='HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs'; if (Test-Path $k) { foreach ($i in @(Get-ChildItem $k)) { $p="$($i.GetValue('InstallDir'))".Replace('/','\').TrimEnd('\'); if ($p) { Novo-Jogo $l (Split-Path $p -Leaf) $p 'Ubisoft' $null $null } } } }
    Fonte 'Instalados' {
        foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall','HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall','HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall') { if (-not (Test-Path $k)) { continue }
            foreach ($i in @(Get-ChildItem $k -ErrorAction SilentlyContinue)) { $pu="$($i.GetValue('Publisher'))"; $p="$($i.GetValue('InstallLocation'))".Trim('" '); $n="$($i.GetValue('DisplayName'))"
                if ($p -and $n -notmatch 'Launcher|EA app|EA Desktop|Origin$|Connect$|Battle\.net$|Social Club|Anti-?Cheat|Vanguard|Riot Client' -and $pu -match 'Electronic Arts|Riot Games|Blizzard|Activision|Rockstar|Mojang|Garena|KRAFTON|HoYoverse|COGNOSPHERE|Wargaming|Gaijin|Roblox|Cfx\.re') { Novo-Jogo $l $n $p $(if ($pu -match 'Electronic') {'EA'} elseif ($pu -match 'Riot') {'Riot'} elseif ($pu -match 'Rockstar') {'Rockstar'} else {'Instalado'}) $null $null } } }
        foreach ($p in (Join-Path $env:LOCALAPPDATA 'FiveM'),(Join-Path $env:LOCALAPPDATA 'Roblox'),(Join-Path $env:APPDATA '.minecraft')) { if (Test-Path -LiteralPath $p) { $n=(Split-Path $p -Leaf).TrimStart('.'); Novo-Jogo $l ($n.Substring(0,1).ToUpper()+$n.Substring(1)) $p 'Instalado' $null $null } }
    }
    Etapa 60 'Procurando jogos soltos nos discos'
    Fonte 'Soltos' {
        foreach ($v in @([IO.DriveInfo]::GetDrives() | Where-Object { "$($_.DriveType)" -eq 'Fixed' -and $_.IsReady })) {
            $r=$v.RootDirectory.FullName; $al=New-Object System.Collections.ArrayList
            foreach ($d in @(Get-ChildItem -LiteralPath $r -Directory -ErrorAction SilentlyContinue)) {
                if ($d.Attributes -band [IO.FileAttributes]::ReparsePoint -or $d.Name -match '^(Windows|Program Files.*|ProgramData|Users|Usuários|Recovery|SteamLibrary|NVIDIA|AMD|Intel|PerfLogs|\$.*|System Volume.*|Drivers|Turbo.*|Destrava)$') { continue }
                if ($d.Name -match '^(Games?|Jogos?|XboxGames|Epic Games|GOG Games|EA Games|Riot Games|Hydra)$') { foreach ($s in @(Get-ChildItem -LiteralPath $d.FullName -Directory -ErrorAction SilentlyContinue)) { [void]$al.Add($s) } } else { [void]$al.Add($d) }
            }
            foreach ($d in $al) {
                Etapa 65 "Olhando $($d.FullName)"
                $a=@(Get-ChildItem -LiteralPath $d.FullName -File -Recurse -Depth 4 -ErrorAction SilentlyContinue | Where-Object { $script:MarcaJogo -contains $_.Name -or $_.Name -like '*-Win64-Shipping.exe' -or $_.Extension -in '.rpf','.pak','.ucas','.psarc' } | Select-Object -First 1)
                if ($a.Count) { Novo-Jogo $l (($d.Name -replace '\s*[-_]\s*(SteamGG\.NET|SteamRIP.*|FitGirl.*|DODI.*|ElAmigos.*|OnlineFix.*|GOG)\s*$','' -replace '\s*v\.?\d[\d\.]*.*$','' -replace '\s*\((19|20)\d\d(-\d{4})?\)\s*$','')) $d.FullName 'No disco' $null $null }
            }
        }
    }
    Etapa 68 'Conferindo os jogos'
    foreach ($j in $l) { if (-not $j.Exe -or -not (Test-Path -LiteralPath $j.Exe)) { $j.Exe=Exe-Do-Jogo $j.Pasta } }
    $f=@($l | Sort-Object Nome); $global:Sync.Jogos=$f; Buscar-Capas; try { Levantar-Configs } catch { Gravar "Configurações dos jogos: $($_.Exception.Message)" }
    Set-Content -LiteralPath (Join-Path $script:Dados 'jogos.txt') -Encoding UTF8 -Value (@("MEUS JOGOS $(Get-Date -Format 'dd/MM/yyyy HH:mm') | PC $((Nivel-Pc).Nivel) | $((Nivel-Pc).Nome)")+@($f | ForEach-Object { "$($_.Nome) | $($_.Loja) | $($_.Pasta) | $($_.Exe) | capa: $([bool]$_.Capa) | config: $(@(Configs-Do-Jogo $_ | ForEach-Object { "$($_.Tipo) $($_.Arquivo)" }) -join ' ; ')" })+$falhas)
    try { [IO.File]::WriteAllLines((Join-Path $script:Dados 'jogos_pastas.txt'),[string[]]@($f | ForEach-Object { $_.Pasta }),(New-Object Text.UTF8Encoding $false)) } catch {}
    Etapa 100 ''; $(if ($f.Count) { "$($f.Count) jogo(s) neste PC. Clica num pra ver o que dá pra melhorar." } else { 'Não achei jogos instalados neste PC.' })
}

# ---------- arquivos de configuracao que sei ajustar ----------
function Configs-Do-Jogo($j) {
    $doc=[Environment]::GetFolderPath('MyDocuments')
    if ($j.Nome -match '^FiveM') { $a=Join-Path $env:APPDATA 'CitizenFX\gta5_settings.xml'; if (Test-Path -LiteralPath $a) { [pscustomobject]@{ Tipo='gta'; Arquivo=$a } }; return }
    if ($j.Nome -match 'Grand Theft Auto V(?!I)|^GTA ?(V|5)\b') { foreach ($n in $(if ($j.Nome -match 'Enhanced') {,'GTAV Enhanced'} else {,'GTA V'})) { $a=Join-Path $doc "Rockstar Games\$n\settings.xml"; if (Test-Path -LiteralPath $a) { [pscustomobject]@{ Tipo='gta'; Arquivo=$a } } }; return }
    if ($j.Nome -eq 'Minecraft') { $a=Join-Path $j.Pasta 'options.txt'; if (Test-Path -LiteralPath $a) { [pscustomobject]@{ Tipo='mine'; Arquivo=$a } }; return }
    if ($j.Nome -match 'Counter-Strike') { $st="$([Microsoft.Win32.Registry]::GetValue('HKEY_CURRENT_USER\Software\Valve\Steam','SteamPath',''))".Replace('/','\'); foreach ($a in @(Get-ChildItem -Path (Join-Path $st 'userdata\*\730\local\cfg\cs2_video.txt') -ErrorAction SilentlyContinue)) { [pscustomobject]@{ Tipo='cs2'; Arquivo=$a.FullName } }; return }
    if ($j.Nome -match '^(EA SPORTS )?FC ?(\d\d)|FIFA') { foreach ($d in @(Get-ChildItem -LiteralPath $env:LOCALAPPDATA -Directory -Filter 'EA SPORTS FC*' -ErrorAction SilentlyContinue)) { $a=Join-Path $d.FullName 'fcsetup.ini'; if ($j.Nome -match '(\d\d)' -and $d.Name -like "*$($matches[1])*" -and (Test-Path -LiteralPath $a)) { [pscustomobject]@{ Tipo='fc'; Arquivo=$a } } }; return }
    if ($j.Nome -match 'Last of Us') { foreach ($a in @(Get-ChildItem -Path (Join-Path $env:USERPROFILE 'Saved Games\The Last of Us Part I\users\*\screeninfo.cfg') -ErrorAction SilentlyContinue)) { [pscustomobject]@{ Tipo='tlou'; Arquivo=$a.FullName } }; return }
    if ($j.Loja -eq 'Riot') { return }
    $nm=New-Object System.Collections.ArrayList
    foreach ($p in @(Get-ChildItem -LiteralPath $j.Pasta -Directory -Recurse -Depth 3 -Filter Paks -ErrorAction SilentlyContinue)) { $c=Split-Path $p.FullName; if ((Split-Path $c -Leaf) -eq 'Content') { $q=Split-Path $c; while ($q -and $q.Length -ge $j.Pasta.Length) { [void]$nm.Add((Split-Path $q -Leaf)); $q=Split-Path $q } } }
    foreach ($n in @($nm | Select-Object -Unique)) { foreach ($d in 'WindowsNoEditor','WindowsClient','Windows','WinGDK') { $a=Join-Path $env:LOCALAPPDATA "$n\Saved\Config\$d\GameUserSettings.ini"; if (Test-Path -LiteralPath $a) { [pscustomobject]@{ Tipo='unreal'; Arquivo=$a }; return } } }
}
function Ler-Texto([string]$a) { $b=[IO.File]::ReadAllBytes($a); $e=$(if ($b.Length -ge 2 -and $b[0] -eq 255 -and $b[1] -eq 254) { New-Object Text.UnicodeEncoding $false,$true } elseif ($b.Length -ge 3 -and $b[0] -eq 239 -and $b[1] -eq 187 -and $b[2] -eq 191) { New-Object Text.UTF8Encoding $true } else { New-Object Text.UTF8Encoding $false }); $p=$e.GetPreamble().Length; @{ Texto=$e.GetString($b,$p,$b.Length-$p); Cod=$e } }
# cada regra: nome, chave no arquivo, valor por nivel do PC (fraco, medio, forte), explicacao. So abaixa, nunca sobe.
$script:RegrasUnreal=@(
    @('Sombras','sg.ShadowQuality',1,2,3,'Sombra é o que mais pesa em quase todo jogo.'),
    @('Iluminação global','sg.GlobalIlluminationQuality',0,1,2,'Muito pesada em jogo novo.'),
    @('Reflexos','sg.ReflectionQuality',0,1,2,'Tira reflexo que quase não se nota jogando.'),
    @('Efeitos','sg.EffectsQuality',1,2,3,'Explosão, fumaça e fogo mais leves: menos queda na hora da ação.'),
    @('Pós-processamento','sg.PostProcessQuality',0,1,2,'Tira borrão de movimento e brilho exagerado.'),
    @('Grama e plantas','sg.FoliageQuality',1,2,3,'Menos planta na tela, menos peso.'),
    @('Distância de visão','sg.ViewDistanceQuality',1,2,3,'Alivia o processador.'),
    @('Texturas','sg.TextureQuality',1,2,4,'Tem que caber na memória da placa, senão engasga.'),
    @('Resolução interna (a imagem fica mais borrada)','sg.ResolutionQuality',75,100,100,'O maior ganho de FPS em PC fraco.'))
$script:RegrasGta=@(
    @('Grama','GrassQuality',0,1,2,'Uma das opções que mais tira FPS no GTA V, principalmente no mato.'),
    @('MSAA','MSAA',0,0,0,'Muito pesado. O FXAA faz quase o mesmo.'),
    @('MSAA dos reflexos','ReflectionMSAA',0,0,0,'Pesado e quase não aparece.'),
    @('Distância estendida','MaxLodScale',0,0,0,'Sobrecarrega o processador.'),
    @('Sombras','ShadowQuality',1,2,3,'Sombra mais simples.'),
    @('Sombra suave','Shadow_SoftShadows',0,1,2,'Suaviza a borda da sombra e custa FPS.'),
    @('Reflexos','ReflectionQuality',0,1,2,'Reflexo mais simples em carro e vidro.'),
    @('Pós-efeitos','PostFX',0,1,3,'Tira brilho e borrão extra.'),
    @('Tesselação','Tessellation',0,1,3,'Detalhe em árvore e chão que mal se nota.'),
    @('Oclusão de ambiente','SSAO',0,1,2,'Sombra leve nos cantos.'),
    @('Texturas','TextureQuality',0,1,2,'Tem que caber na memória da placa.'))
$script:RegrasMine=@(
    @('Distância dos blocos','renderDistance',8,12,16,'O que mais pesa no Minecraft.'),
    @('Distância de simulação','simulationDistance',5,8,10,'Alivia o processador.'),
    @('Gráficos','graphicsMode',0,1,1,'Modo rápido.'),
    @('Partículas','particles',2,1,0,'Menos fumaça e faísca.'),
    @('Mistura de biomas','biomeBlendRadius',0,2,2,'Cor da grama. Quase não se nota.'))
$script:RegrasCs=@(
    @('Suavização (MSAA)','setting.msaa_samples',2,4,4,'Um dos que mais pesa no CS2.'),
    @('Sombras','setting.videocfg_shadow_quality',0,1,2,'Sombra é cara em mapa aberto.'),
    @('Qualidade dos efeitos de luz','setting.shaderquality',0,0,1,'Alivia a placa.'),
    @('Partículas','setting.videocfg_particle_detail',0,1,2,'Menos queda com smoke e molotov.'),
    @('Oclusão de ambiente','setting.videocfg_ao_detail',0,0,2,'Sombra leve nos cantos.'),
    @('Texturas','setting.videocfg_texture_detail',0,1,2,'Tem que caber na memória da placa.'))
$script:RegrasFc=@(
    @('Cabelo em fios','STRAND_BASED_HAIR',0,0,0,'Pesado e quase não aparece durante a partida.'),
    @('Qualidade geral','RENDERINGQUALITY',0,1,3,'Baixa gramado, torcida e estádio.'),
    @('Suavização (MSAA)','MSAA_LEVEL',0,1,2,'Pesa bastante na placa.'))
$script:RegrasTlou=@(
    @('Texturas','FgTextureQuality,CharacterTextureQuality,BgTextureQuality,EffectsTextureQuality',0,1,3,'Tem que caber na memória da placa, senão engasga.'),
    @('Sombras','SunShadowRes,SpotShadowRes,PointShadowRes',@(0.675,0.45,0.45),@(1,0.8,0.8),1.5,'O que mais pesa neste jogo.'),
    @('Sombras de contato e ambiente','ScreenSpaceShadowQuality,ContactShadowQuality,AmbientShadowQuality',0,@(2,2,1),@(4,4,3),'Detalhe fino que quase não se nota andando.'),
    @('Reflexos','SSRReflectionQuality,RTReflectionQuality',0,@(0.5,2),@(1,4),'Pesa em água e vidro.'),
    @('Neblina e luz no ar','VolumetricsQuality',0,1,3,'Pesado em cena com névoa.'),
    @('Borrão de movimento e fundo desfocado','MotionBlurQuality,DofQuality',@(0,0.5),@(0,1),@(4,3),'Tirar ainda deixa a imagem mais limpa.'),
    @('Resolução interna (a imagem fica mais borrada)','RenderScale',0.75,1,1,'O maior ganho de FPS.'))
$script:ParRes=@{ gta=@('ScreenWidth','ScreenHeight'); unreal=@('ResolutionSizeX','ResolutionSizeY','LastUserConfirmedResolutionSizeX','LastUserConfirmedResolutionSizeY'); fc=@('RESOLUTIONWIDTH','RESOLUTIONHEIGHT'); cs2=@('setting.defaultres','setting.defaultresheight') }
function Regras-Do-Tipo($t) { switch ($t) { 'tlou' {$script:RegrasTlou} 'gta' {$script:RegrasGta} 'mine' {$script:RegrasMine} 'cs2' {$script:RegrasCs} 'fc' {$script:RegrasFc} default {$script:RegrasUnreal} } }
function Busca-Chave($tipo,$k) { $e=[regex]::Escape($k); switch ($tipo) { 'cs2' { '("'+$e+'"\s+")(-?[\d\.]+)(")' } 'fc' { '(?m)(^\s*'+$e+'\s*=\s*)(-?[\d\.]+)()' } 'gta' { '(<'+$e+'\s+value=")(-?[\d\.]+)(")' } 'mine' { '(?m)(^'+$e+':)(-?[\d\.]+)()' } default { '(?m)(^'+$e+'=)(-?[\d\.]+)()' } } }
# modos prontos: valor de cada opcao no Baixo, Medio, Alto e Ultra. Aqui sobe ou desce, porque foi a pessoa que escolheu.
$script:Presets=@{
    unreal=@(@('Sombras','sg.ShadowQuality',0,1,2,3),@('Iluminação global','sg.GlobalIlluminationQuality',0,1,2,3),@('Reflexos','sg.ReflectionQuality',0,1,2,3),@('Efeitos','sg.EffectsQuality',0,1,2,3),@('Pós-processamento','sg.PostProcessQuality',0,1,2,3),@('Grama e plantas','sg.FoliageQuality',0,1,2,3),@('Distância de visão','sg.ViewDistanceQuality',0,1,2,3),@('Suavização','sg.AntiAliasingQuality',0,1,2,3),@('Texturas','sg.TextureQuality',0,1,2,3))
    gta=@(@('Texturas','TextureQuality',0,1,2,2),@('Sombras','ShadowQuality',1,2,3,3),@('Sombra suave','Shadow_SoftShadows',0,1,2,3),@('Reflexos','ReflectionQuality',0,1,2,3),@('Grama','GrassQuality',0,1,2,3),@('Água','WaterQuality',0,1,1,2),@('Partículas','ParticleQuality',0,1,2,2),@('Materiais','ShaderQuality',0,1,2,2),@('Pós-efeitos','PostFX',0,1,2,3),@('Tesselação','Tessellation',0,1,2,3),@('Oclusão de ambiente','SSAO',0,1,2,2),@('MSAA','MSAA',0,0,0,2),@('MSAA dos reflexos','ReflectionMSAA',0,0,0,2),@('Distância estendida','MaxLodScale',0,0,0,0.5))
    mine=@(@('Distância dos blocos','renderDistance',8,12,16,24),@('Distância de simulação','simulationDistance',5,8,10,12),@('Gráficos','graphicsMode',0,1,1,1),@('Partículas','particles',2,1,0,0),@('Mistura de biomas','biomeBlendRadius',0,2,3,5))
    cs2=@(@('Suavização (MSAA)','setting.msaa_samples',2,4,4,8),@('Sombras','setting.videocfg_shadow_quality',0,1,2,3),@('Qualidade dos efeitos de luz','setting.shaderquality',0,0,1,1),@('Partículas','setting.videocfg_particle_detail',0,1,2,3),@('Oclusão de ambiente','setting.videocfg_ao_detail',0,2,2,3),@('Texturas','setting.videocfg_texture_detail',0,1,2,2))
    fc=@(@('Qualidade geral','RENDERINGQUALITY',0,1,2,3),@('Suavização (MSAA)','MSAA_LEVEL',0,1,1,2),@('Cabelo em fios','STRAND_BASED_HAIR',0,0,0,1))
    tlou=@(@('Texturas','FgTextureQuality,CharacterTextureQuality,BgTextureQuality,EffectsTextureQuality',0,1,2,3),@('Sombras','SunShadowRes,SpotShadowRes,PointShadowRes',@(0.675,0.45,0.45),@(1,0.8,0.8),1.25,1.5),@('Sombras de contato e ambiente','ScreenSpaceShadowQuality,ContactShadowQuality,AmbientShadowQuality',0,@(2,2,1),@(3,3,2),@(4,4,3)),@('Reflexos','SSRReflectionQuality,RTReflectionQuality',0,@(0.5,2),@(1,3),@(1,4)),@('Neblina e luz no ar','VolumetricsQuality',0,1,2,3),@('Borrão de movimento e fundo desfocado','MotionBlurQuality,DofQuality',@(0,0.5),@(0,1),@(3,2),@(4,3)))
}
$script:NomeModo=[ordered]@{ rec='Recomendado'; baixo='Baixo'; medio='Médio'; alto='Alto'; ultra='Ultra' }
function Modo-Jogo { $m="$($global:Sync.Modo)"; if ($script:NomeModo.Contains($m)) { $m } else { 'rec' } }
# mostra Baixo/Medio/Alto/Ultra em vez do numero cru do arquivo
function Nome-Valor($tipo,$id,$v) { $k="$id".Split('|')[-1].Split(',')[0]; if ($k -notmatch 'Quality|quality|_detail') { return "$v" }; foreach ($r in @($script:Presets[$tipo])) { if ($r[1].Split(',')[0] -eq $k) { foreach ($i in 0..3) { $q=$r[2+$i]; if ($q -is [array]) { $q=$q[0] }; if ("$q" -eq "$v") { return @('Baixo','Médio','Alto','Ultra')[$i] } } } }; "$v" }
function Opcoes-Modo($c,$modo) {
    $t=(Ler-Texto $c.Arquivo).Texto; $z=2+@('baixo','medio','alto','ultra').IndexOf($modo); $ic=[Globalization.CultureInfo]::InvariantCulture
    function Ler($k) { $m=[regex]::Match($t,(Busca-Chave $c.Tipo $k)); if ($m.Success) { [double]::Parse($m.Groups[2].Value,$ic) } }
    # no Alto e no Ultra a tela volta pra resolucao do monitor, se tiver sido abaixada
    $p=$script:ParRes[$c.Tipo]; if ($p -and $modo -in 'alto','ultra') { $w=Ler $p[0]; $h=Ler $p[1]; $tl=$null; try { Carregar-Tela; $tl=@([TurboPC.Tela]::Ver() | Where-Object Principal)[0] } catch {}
        if ($w -and $h -and $tl -and $tl.Alt -gt $h) { $d=@($tl.Larg,$tl.Alt); $tr=@(); for ($n=0; $n -lt $p.Count; $n++) { if ($null -ne (Ler $p[$n])) { $tr+=@{ K=$p[$n]; V=[double]$d[$n%2] } } }; [pscustomobject]@{ Extra=$false; Muda=$true; Id="$($c.Tipo)|res"; Nome='Resolução da tela'; Atual="${w}x$h"; Novo="$($d[0])x$($d[1])"; Texto='Volta pra resolução do seu monitor.'; Trocas=$tr } } }
    foreach ($r in @($script:Presets[$c.Tipo])) {
        $ks=$r[1].Split(','); $tr=@(); $at=$null; $nv=$null; $tem=$false
        for ($n=0; $n -lt $ks.Count; $n++) { $x=Ler $ks[$n]; if ($null -eq $x) { continue }; $tem=$true; $q=$(if ($r[$z] -is [array]) {[double]$r[$z][$n]} else {[double]$r[$z]}); if ($null -eq $at) { $at=$x; $nv=$q }; if ([Math]::Abs($x-$q) -gt 0.001) { if (-not $tr.Count) { $at=$x; $nv=$q }; $tr+=@{ K=$ks[$n]; V=$q } } }
        if ($tem) { [pscustomobject]@{ Extra=$false; Muda=[bool]$tr.Count; Id="$($c.Tipo)|$($r[1])"; Nome=$r[0]; Atual=$at; Novo=$nv; Texto=''; Trocas=$tr } }
    }
}
function Opcoes-Config($c,$nivel) {
    $modo=Modo-Jogo; if ($modo -ne 'rec') { Opcoes-Modo $c $modo; return }
    $t=(Ler-Texto $c.Arquivo).Texto; $i=$(switch ($nivel) { 'fraco' {2} 'medio' {3} default {4} }); $ic=[Globalization.CultureInfo]::InvariantCulture
    function Ler($k) { $m=[regex]::Match($t,(Busca-Chave $c.Tipo $k)); if ($m.Success) { [double]::Parse($m.Groups[2].Value,$ic) } }
    function Alvo($v,$n) { if ($v -is [array]) { [double]$v[$n] } else { [double]$v } }
    # resolucao: um degrau abaixo, mantendo 16:9
    $p=$script:ParRes[$c.Tipo]
    if ($p) { $w=Ler $p[0]; $h=Ler $p[1]; if ($w -and $h -and [Math]::Abs($w/$h-16/9) -lt 0.02) { $d=@(@(2560,1440),@(1920,1080),@(1600,900),@(1280,720)) | Where-Object { $_[1] -lt $h } | Select-Object -First 1
        if ($d) { $tr=@(); for ($n=0; $n -lt $p.Count; $n++) { if ($null -ne (Ler $p[$n])) { $tr+=@{ K=$p[$n]; V=[double]$d[$n%2] } } }
            $fr=($nivel -eq 'fraco' -and $h -gt 900); [pscustomobject]@{ Extra=(-not $fr); Muda=$fr; Id="$($c.Tipo)|res"; Nome='Resolução da tela'; Atual="${w}x$h"; Novo="$($d[0])x$($d[1])"; Texto='É o que mais dá FPS. A imagem fica menos nítida.'; Trocas=$tr } } } }
    foreach ($r in @(Regras-Do-Tipo $c.Tipo)) {
        $ks=$r[1].Split(','); $at=@{}; foreach ($k in $ks) { $x=Ler $k; if ($null -ne $x) { $at[$k]=$x } }; if (-not $at.Count) { continue }
        if ($r[1] -eq 'sg.ResolutionQuality' -and $at[$r[1]] -le 0) { continue }   # 0 quer dizer "o jogo decide"
        $sobe=($c.Tipo -eq 'mine' -and $r[1] -eq 'particles')   # no Minecraft, 2 e o minimo
        $tr=@(); $ext=$false; $muda=$false
        foreach ($z in $i..2) {
            $tr=@(); for ($n=0; $n -lt $ks.Count; $n++) { if ($at.ContainsKey($ks[$n])) { $q=Alvo $r[$z] $n; if ($(if ($sobe) { $at[$ks[$n]] -lt $q } else { $at[$ks[$n]] -gt $q })) { $tr+=@{ K=$ks[$n]; V=$q } } } }
            if ($tr.Count) { if ($z -eq $i) { $muda=$true } else { $ext=$true }; break }
        }
        $pk=@($at.Keys | Where-Object { $_ -eq $ks[0] })[0]; if (-not $pk) { $pk=@($at.Keys)[0] }; if ($tr.Count) { $pk=$tr[0].K }
        [pscustomobject]@{ Extra=$ext; Muda=$muda; Id="$($c.Tipo)|$($r[1])"; Nome=$r[0]; Atual=$at[$pk]; Novo=$(if ($tr.Count) {$tr[0].V} else {$at[$pk]}); Texto=$r[5]; Trocas=$tr }
    }
}
function Dicas-Do-Jogo($n,$pc,$hz) {
    foreach ($d in @(Sinais)) { if ($d.Tipo -eq 'jogo' -and $n -match $d.Busca) { $d.Texto } }
    if ($n -match 'Minecraft|Roblox|League|Counter-Strike|VALORANT') { return }
    if ($pc.Rtx) { 'Se o jogo tiver DLSS, liga em Qualidade: sobe bastante o FPS com imagem quase igual.' } else { 'Se o jogo tiver FSR ou XeSS, liga em Qualidade: é o maior ganho de FPS com a menor perda de imagem.' }
    if ($pc.Nivel -ne 'forte') { 'Ray tracing desligado: é o que mais derruba FPS.' }
    if ($pc.Vram -gt 0 -and $pc.Vram -lt 9000) { "Textura no $(if ($pc.Vram -lt 4500) {'baixo'} elseif ($pc.Vram -lt 6500) {'médio'} else {'alto, sem passar disso'}): sua placa tem $([Math]::Round($pc.Vram/1024)) GB, e passar do limite dá travadinha." }
    if ($hz -gt 0) { "Limita o FPS em $hz, que é o que seu monitor mostra: a placa esquenta menos e o jogo fica mais liso." }
}
# pelo explorer o jogo abre como usuario comum, nao como administrador
function Como-Abrir($j) { if ($j.Loja -eq 'Steam' -and $j.AppId) { "steam://rungameid/$($j.AppId)" } elseif ($j.Exe -and $j.Exe -notmatch 'scarlett|xboxone' -and (Test-Path -LiteralPath $j.Exe)) { "`"$($j.Exe)`"" } }
function Id-Jogo($j) { $h=[Security.Cryptography.SHA1]::Create(); ([BitConverter]::ToString($h.ComputeHash([Text.Encoding]::UTF8.GetBytes($j.Pasta.ToLower())))).Replace('-','').Substring(0,16) }
function Jogo-Atual { $id=$global:Sync.JogoId; @($global:Sync.Jogos | Where-Object { $_.Id -eq $id })[0] }
function Ler-Copia($j) { $a=Join-Path $script:JogosDir "$(Id-Jogo $j).json"; if (Test-Path -LiteralPath $a) { ConvertFrom-Json ([IO.File]::ReadAllText($a)) } }
$script:ChaveGpu='HKEY_CURRENT_USER\Software\Microsoft\DirectX\UserGpuPreferences'
function Opcoes-Do-Jogo {
    $j=Jogo-Atual; if (-not $j) { throw 'Esse jogo não está mais na lista. Procura de novo.' }
    Etapa 20 "Olhando $($j.Nome)"; $pc=Nivel-Pc; $muda=0; $opc=0
    $hd=(Tipos-Disco)["$($j.Pasta.Substring(0,2).ToUpper())"]
    if ($hd -eq 'HD') { Mostrar 'dhd' 'Este jogo está num HD' 'Passa pro SSD: carrega muito mais rápido e trava menos em mapa grande.' 'Dica' }
    if ($pc.Placas -ge 2 -and $j.Exe) { $f="$([Microsoft.Win32.Registry]::GetValue($script:ChaveGpu,$j.Exe,''))" -match 'GpuPreference=2'; if (-not $f) { $muda++ }; Mostrar 'gpu' 'Usar sempre a placa de vídeo mais forte' 'Este PC tem duas placas. Sem isso o jogo pode abrir na fraca.' $(if ($f) {'Já está'} else {'Recomendado'}) (-not $f) $false }
    $cfg=@(Configs-Do-Jogo $j); $modo=Modo-Jogo; $global:Sync.TemModos=[bool]$cfg.Count
    foreach ($c in $cfg) { foreach ($o in @(Opcoes-Config $c $pc.Nivel)) { if ($modo -ne 'rec') { if ($o.Muda) { $muda++; Mostrar $o.Id $o.Nome "$($o.Texto) Hoje em $(Nome-Valor $c.Tipo $o.Id $o.Atual), vai pra $(Nome-Valor $c.Tipo $o.Id $o.Novo).".Trim() 'Vai mudar' $true $false } else { Mostrar $o.Id $o.Nome '' 'Já está' } } elseif ($o.Muda) { $muda++; Mostrar $o.Id $o.Nome "$($o.Texto) Hoje em $(Nome-Valor $c.Tipo $o.Id $o.Atual), vai pra $(Nome-Valor $c.Tipo $o.Id $o.Novo)." 'Recomendado' $true $false } elseif ($o.Extra) { $opc++; Mostrar $o.Id $o.Nome "$($o.Texto) Hoje em $(Nome-Valor $c.Tipo $o.Id $o.Atual). Marca se quiser mais FPS: vai pra $(Nome-Valor $c.Tipo $o.Id $o.Novo)." 'Opcional' $true $true } else { Mostrar $o.Id $o.Nome $o.Texto 'Já está bom' } } }
    $hz=0; try { Carregar-Tela; $hz=[int](@([TurboPC.Tela]::Ver() | Where-Object Principal)[0].Hz) } catch {}
    $k=0; foreach ($d in @(Dicas-Do-Jogo $j.Nome $pc $hz)) { $k++; Mostrar "dica$k" $d 'Muda dentro do jogo, nas opções de vídeo.' 'Dica' }
    $global:Sync.TemCopia=[bool](Ler-Copia $j)
    if ($modo -ne 'rec' -and $cfg.Count) {
        Etapa 100 ''; $nm=$script:NomeModo[$modo]; $peso=@('baixo','medio','alto','ultra').IndexOf($modo); $teto=$(switch ($pc.Nivel) { 'fraco' {0} 'medio' {1} default {3} })
        return "$(if ($muda) {"Modo ${nm}: $muda opção(ões) vão mudar. Clica em Aplicar."} else {"O jogo já está no modo $nm."})$(if ($peso -gt $teto) {' Pro seu PC pode ficar pesado: se engasgar, volta pro Recomendado.'})"
    }
    Etapa 100 ''; $(if ($muda) { "Marquei o que vale a pena pro seu PC ($($pc.Nivel -replace 'medio','médio')). Desmarca o que não quiser e clica em Aplicar." } elseif ($opc) { 'Seu PC dá conta deste jogo. Se quiser ainda mais FPS, marca o que topa baixar e clica em Aplicar.' } else { 'Este jogo guarda as opções num formato que ainda não sei mexer. Segue as dicas dentro dele.' })
}
function Aplicar-Jogo {
    $j=Jogo-Atual; if (-not $j) { throw 'Esse jogo não está mais na lista.' }; $ids=@($global:Sync.Escolha); $ok=0
    if (@(Get-Process | Where-Object { $x=$null; try { $x=$_.Path } catch {}; $x -and $x -like "$($j.Pasta)\*" }).Count) { throw "Fecha o $($j.Nome) antes. Com ele aberto, ele desfaz o que eu mudar." }
    [void](New-Item -ItemType Directory -Path $script:JogosDir -Force); $base=Join-Path $script:JogosDir (Id-Jogo $j)
    $cop=Ler-Copia $j; $arqs=New-Object System.Collections.ArrayList; if ($cop) { foreach ($x in @($cop.Arquivos)) { if ($x) { [void]$arqs.Add($x) } } }; $gpu=$(if ($cop) { $cop.Gpu })
    function Guardar { [IO.File]::WriteAllText("$base.json",(ConvertTo-Json -InputObject ([pscustomobject]@{ Nome=$j.Nome; Exe=$j.Exe; Gpu=$gpu; Arquivos=@($arqs) }) -Depth 5)) }
    foreach ($c in @(Configs-Do-Jogo $j)) {
        $op=@(Opcoes-Config $c (Nivel-Pc).Nivel | Where-Object { ($_.Muda -or $_.Extra) -and $ids -contains $_.Id }); if (-not $op.Count) { continue }
        Etapa 40 'Guardando a configuração original'
        # a copia e sempre a primeira: aplicar duas vezes nao perde o original
        if (-not @($arqs | Where-Object { $_.De -eq $c.Arquivo }).Count) { $g="$base.$($arqs.Count).original"; Copy-Item -LiteralPath $c.Arquivo -Destination $g -Force; [void]$arqs.Add([pscustomobject]@{ De=$c.Arquivo; Copia=$g }); Guardar }
        $t=Ler-Texto $c.Arquivo; $x=$t.Texto
        foreach ($o in $op) { foreach ($q in $o.Trocas) { $re=[regex](Busca-Chave $c.Tipo $q.K); $m=$re.Match($x); if ($m.Success) { $dc=$(if ($m.Groups[2].Value -match '\.(\d+)$') { 'F'+$matches[1].Length } else { 'F0' }); $x=$x.Substring(0,$m.Groups[2].Index)+([double]$q.V).ToString($dc,[Globalization.CultureInfo]::InvariantCulture)+$x.Substring($m.Groups[2].Index+$m.Groups[2].Length) } } }
        $so=(Get-Item -LiteralPath $c.Arquivo).IsReadOnly; if ($so) { (Get-Item -LiteralPath $c.Arquivo).IsReadOnly=$false }
        [IO.File]::WriteAllText($c.Arquivo,$x,$t.Cod); if ($so) { (Get-Item -LiteralPath $c.Arquivo).IsReadOnly=$true }
        foreach ($o in $op) { $ok++; Mostrar $o.Id $null "$($o.Texto) Estava em $(Nome-Valor $c.Tipo $o.Id $o.Atual), agora $(Nome-Valor $c.Tipo $o.Id $o.Novo).".Trim() 'Feito' }
    }
    if ($ids -contains 'gpu') { $a="$([Microsoft.Win32.Registry]::GetValue($script:ChaveGpu,$j.Exe,''))"; if (-not $cop -or $null -eq $cop.Gpu) { $gpu=$a; Guardar }; [Microsoft.Win32.Registry]::SetValue($script:ChaveGpu,$j.Exe,'GpuPreference=2;',[Microsoft.Win32.RegistryValueKind]::String); $ok++; Mostrar 'gpu' $null 'O jogo vai abrir na placa forte.' 'Feito' }
    Gravar "JOGO $($j.Nome) [$(Modo-Jogo)]: $ok ajuste(s): $($ids -join ', ')"; $global:Sync.TemCopia=[bool](Ler-Copia $j)
    Etapa 100 ''; "$ok ajuste(s) no $($j.Nome). Abre o jogo e sente a diferença. Não gostou? Clica em Reverter."
}
function Restaurar-Jogo {
    $j=Jogo-Atual; $c=Ler-Copia $j; if (-not $c) { throw 'Não tem nada guardado deste jogo.' }
    if (@(Get-Process | Where-Object { $x=$null; try { $x=$_.Path } catch {}; $x -and $x -like "$($j.Pasta)\*" }).Count) { throw "Fecha o $($j.Nome) antes." }
    foreach ($a in @($c.Arquivos)) { if ($a) { $i=Get-Item -LiteralPath $a.De -ErrorAction SilentlyContinue; if ($i -and $i.IsReadOnly) { $i.IsReadOnly=$false }; Copy-Item -LiteralPath $a.Copia -Destination $a.De -Force -ErrorAction Stop } }
    if ($null -ne $c.Gpu) { if ($c.Gpu) { [Microsoft.Win32.Registry]::SetValue($script:ChaveGpu,$c.Exe,"$($c.Gpu)",[Microsoft.Win32.RegistryValueKind]::String) } else { Remove-ItemProperty -LiteralPath "Registry::$script:ChaveGpu" -Name $c.Exe -ErrorAction SilentlyContinue } }
    Get-ChildItem -LiteralPath $script:JogosDir -Filter "$(Id-Jogo $j).*" | Remove-Item -Force; $global:Sync.TemCopia=$false
    Gravar "JOGO $($j.Nome): voltou ao original"; Etapa 100 ''; "$($j.Nome) voltou como era."
}

# ================= CONFIGURACOES =================
function Data-Ponto($t) { if ($t -is [datetime]) { return $t }; try { [Management.ManagementDateTimeConverter]::ToDateTime("$t") } catch { try { [datetime]::ParseExact("$t".Substring(0,14),'yyyyMMddHHmmss',[Globalization.CultureInfo]::InvariantCulture) } catch { $null } } }
function Listar-Pontos {
    Etapa 30 'Lendo os pontos de restauração'; $l=@(Get-ComputerRestorePoint -ErrorAction Stop | Sort-Object SequenceNumber -Descending)
    foreach ($p in $l) { $d=Data-Ponto $p.CreationTime; $n="$($p.Description)"; if ($n -in ('Turbo'+' PC'),'Destrava') { $n='Antes de uma limpeza do Destrava' }; Mostrar "ponto|$($p.SequenceNumber)" $n $(if ($d) { "Criado em $($d.ToString('dd/MM/yyyy')) às $($d.ToString('HH:mm'))" } else { 'Data desconhecida' }) 'Disponível' $true $true }
    Etapa 100 ''; $(if ($l.Count) { "$($l.Count) ponto(s). Marca um e clica em Voltar pra este ponto. Suas fotos, vídeos e documentos não mudam." } else { 'Não tem nenhum ponto ainda. Volta e clica em Criar um agora.' })
}
function Voltar-Ponto {
    $id=@($global:Sync.Escolha)[0]; $n=[int]("$id".Split('|')[1]); Etapa 30 'Preparando. O PC vai reiniciar sozinho'; Gravar "PONTO: voltando pro ponto $n"
    Restore-Computer -RestorePoint $n -Confirm:$false -ErrorAction Stop; Etapa 100 ''; 'O PC vai reiniciar pra terminar de voltar.'
}
function Novo-Ponto {
    Etapa 30 'Criando o ponto de restauração'; $a=@(Get-ComputerRestorePoint -ErrorAction SilentlyContinue).Count
    # o Windows so deixa um por dia: aqui a pessoa pediu, entao libera so agora
    $k='HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\SystemRestore'; $v=(Get-ItemProperty $k -ErrorAction SilentlyContinue).SystemRestorePointCreationFrequency
    try { Enable-ComputerRestore -Drive "$env:SystemDrive\" -ErrorAction SilentlyContinue; New-ItemProperty -Path $k -Name SystemRestorePointCreationFrequency -Value 0 -PropertyType DWord -Force | Out-Null; Checkpoint-Computer -Description 'Destrava - criado por você' -RestorePointType MODIFY_SETTINGS -ErrorAction Stop }
    finally { if ($null -eq $v) { Remove-ItemProperty -Path $k -Name SystemRestorePointCreationFrequency -ErrorAction SilentlyContinue } else { Set-ItemProperty -Path $k -Name SystemRestorePointCreationFrequency -Value $v } }
    Gravar 'PONTO: criado pela pessoa'; Etapa 100 ''; 'Ponto criado. Se algo der errado, é só voltar pra ele.'
}
# copia das preferencias do programa num arquivo so, que a pessoa guarda onde quiser
$script:ArqBackup = 'efeitos.txt','frequencia.txt','nao_refazer.txt','tema.txt','idioma.txt','medidor.json','jogos_meus.json'
function Guardar-Backup([string]$destino) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem; $t=Join-Path $env:TEMP "destrava_$([guid]::NewGuid().ToString('N')).zip"
    $z=[IO.Compression.ZipFile]::Open($t,'Create'); $n=0
    try { foreach ($f in $script:ArqBackup) { $a=Join-Path $script:Pasta $f; if (Test-Path -LiteralPath $a) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z,$a,$f); $n++ } }
        foreach ($c in @(Get-ChildItem -LiteralPath (Join-Path $script:Pasta 'capas') -Filter *.minha -ErrorAction SilentlyContinue)) { [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($z,$c.FullName,"capas/$($c.Name)"); $n++ } } finally { $z.Dispose() }
    Move-Item -LiteralPath $t -Destination $destino -Force; $n
}
function Trazer-Backup([string]$origem) {
    Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem; $z=[IO.Compression.ZipFile]::OpenRead($origem); $n=0
    try { foreach ($e in $z.Entries) {
        # so nomes conhecidos: um arquivo estranho no pacote nunca e gravado
        if ($script:ArqBackup -contains $e.FullName -and $e.Length -lt 100KB) { $d=Join-Path $script:Pasta $e.FullName } elseif ($e.FullName -match '^capas/[0-9A-F]{16}\.minha$' -and $e.Length -lt 20MB) { $c=Join-Path $script:Pasta 'capas'; [void](New-Item -ItemType Directory -Path $c -Force); $d=Join-Path $c $e.Name } else { continue }
        [IO.Compression.ZipFileExtensions]::ExtractToFile($e,$d,$true); $n++ } } finally { $z.Dispose() }
    if (-not $n) { throw 'Esse arquivo não é um backup do Destrava.' }; $n
}

# ================= TEMAS =================
# cada tema troca as cores do desenho original. Verde, amarelo e vermelho de aviso continuam com o mesmo sentido.
$script:ArqTema = Join-Path $script:Pasta 'tema.txt'
$script:Temas = [ordered]@{
    Grafite=@{}
    Claro=@{ '1C1E20'='E9ECEA';'25282B'='F8FAF9';'222528'='F8FAF9';'2D3235'='DDE3E0';'33383B'='E6EBE8';'30373A'='D5DCD8';'34383C'='D3DAD6';'4A5055'='A9B2AD';'6F767A'='7C8581';'6B7175'='7C8581';'F1F3F2'='1B201E';'C4C9CC'='3C4441';'A3A9AD'='525B57';'969CA0'='5A635F';'8DB5A5'='2F7D61';'8DC5A5'='23714F';'4E7668'='A8D3C1';'3F5E54'='B5DACA';'C9DAD3'='1F5D47';'C5DED4'='1F5D47';'4F6A60'='8FB3A5';'16211C'='FFFFFF';'DDBE7C'='8A5F00';'DE7F76'='B3362B';'E8948A'='B3362B';'5C7F72'='9CC9B7';'607D8C'='A9C6D6';'C5A86B'='E6D3A4' }
    Preto=@{ '1C1E20'='000000';'25282B'='0F1011';'222528'='0C0D0E';'2D3235'='17191A';'33383B'='1C1F20';'30373A'='1A1D1E';'34383C'='232627';'4A5055'='3C4145';'5C7F72'='22332C';'607D8C'='1B272D';'C5A86B'='2B2415' }
    Laranja=@{ '1C1E20'='0E0D0C';'25282B'='1A1715';'222528'='171412';'2D3235'='2A2420';'33383B'='2F2823';'30373A'='2A2420';'34383C'='312A25';'8DB5A5'='F08A3C';'4E7668'='A85A1E';'3F5E54'='7D4418';'C9DAD3'='FFD0A8';'C5DED4'='FFC08C';'4F6A60'='7A5236';'5C7F72'='8A4E22';'607D8C'='6B3B1E';'C5A86B'='B0742E' }
    Azul=@{ '1C1E20'='10151C';'25282B'='18202A';'222528'='151C25';'2D3235'='202B38';'33383B'='26323F';'30373A'='212D3A';'34383C'='283543';'8DB5A5'='6DB3E8';'4E7668'='2F6D9C';'3F5E54'='28577C';'C9DAD3'='C2E1F7';'C5DED4'='B0D7F2';'4F6A60'='3E6585';'5C7F72'='2F6690';'607D8C'='2A5A8A';'C5A86B'='3A7F8C' }
    Rosa=@{ '1C1E20'='171215';'25282B'='221B1F';'222528'='1E181B';'2D3235'='2F252A';'33383B'='352A30';'30373A'='30262B';'34383C'='3A2F35';'8DB5A5'='EE8FB4';'4E7668'='A34E72';'3F5E54'='7E3F5A';'C9DAD3'='FAD3E1';'C5DED4'='F7C2D5';'4F6A60'='7D4F62';'5C7F72'='8A4562';'607D8C'='6E3E5E';'C5A86B'='A9695E' }
}
function Tema-Atual { $t="$(Get-Content -LiteralPath $script:ArqTema -TotalCount 1 -ErrorAction SilentlyContinue)".Trim([char]0xFEFF,' '); if ($t -and $script:Temas.Contains($t)) { $t } else { 'Grafite' } }
function Tom([string]$s) {
    if ($null -eq $script:MapaTema) { $script:MapaTema=$script:Temas[(Tema-Atual)] }; if (-not $script:MapaTema.Count) { return $s }
    [regex]::Replace($s,'#([0-9A-Fa-f]{2})?([0-9A-Fa-f]{6})\b',{ param($m) $k=$m.Groups[2].Value.ToUpper(); if ($script:MapaTema.ContainsKey($k)) { '#'+$m.Groups[1].Value+$script:MapaTema[$k] } else { $m.Value } })
}

# troca as cores com a janela aberta
function Trocar-Tema([string]$novo) {
    Set-Content -LiteralPath $script:ArqTema -Value $novo; $script:MapaTema=$script:Temas[$novo]
    foreach ($k in @($win.Resources.Keys)) { if ("$k" -match '^([ck])([0-9A-Fa-f]{6,8})$') { $c=[Windows.Media.ColorConverter]::ConvertFromString((Tom "#$($matches[2])")); if ($matches[1] -eq 'k') { $win.Resources[$k]=[Windows.Media.Color]$c } else { $win.Resources[$k]=[Windows.Media.SolidColorBrush]::new($c) } } }
    $script:verde=Cor '#8DC5A5'; $script:amarelo=Cor '#DDBE7C'; $script:vermelho=Cor '#DE7F76'; $script:corCalma=Cor '#8DB5A5'; $script:MAnt=$null
    foreach ($l in $script:Linhas) { $l.Cor=Tom (Cor-Estado $l.Cru) }
    if ("$($ui.Nota.Visibility)" -eq 'Visible') { Mostrar-Nota }
    foreach ($n in $script:Temas.Keys) { $ui["Tema$n"].IsEnabled=($n -ne $novo) }
}

# ================= VISUAL (RESHADE) =================
# O ReShade e baixado do site oficial na hora de ativar (o autor nao permite distribuir junto). O filtro Destrava.fx e nosso.
$script:VisDir = Join-Path $script:Pasta 'reshade'
$script:VisCampos = 'Nitidez','Cor','Contraste','Sombras','Temperatura','Vinheta','Noite'
$script:Estilos = [ordered]@{
    natural=@('Natural','Um pouco mais nítido e vivo, sem parecer filtro.',0.35,0.10,0.12,0.05,0,0,0.9)
    nitido=@('Nítido','Tira o borrão da imagem. Bom junto com DLSS ou FSR.',0.75,0.05,0.10,0.05,0,0,0.9)
    vivo=@('Cores vivas','Céu, mato e carro mais coloridos.',0.45,0.55,0.25,0.05,0.05,0,0.8)
    realista=@('Realista','Cor mais contida e contraste de câmera.',0.5,-0.08,0.30,0,0.05,0.15,0.8)
    cinema=@('Cinema','Contraste forte, tom quente e bordas mais escuras.',0.35,-0.05,0.45,-0.05,0.12,0.35,0.75)
    quente=@('Fim de tarde','Tudo puxado pro dourado.',0.4,0.2,0.2,0.05,0.45,0.1,0.8)
    frio=@('Frio','Tom azulado, bom pra neve, chuva e terror.',0.45,0.05,0.25,0,-0.4,0.15,0.8)
    noite=@('Noite clara','Clareia caverna, floresta e rua escura.',0.5,0.10,-0.05,0.6,0,0,1)
    preto=@('Preto profundo','Preto forte, cara de TV OLED. Fica escuro à noite.',0.45,0.2,0.6,-0.25,0,0.15,0.6)
    enxergar=@('Enxergar melhor','Sombra clara e imagem nítida pra achar inimigo.',0.7,0.35,0.05,0.45,0,0,1)
}
$script:EstiloJogo = @(@('Grand Theft Auto V|^GTA ?(V|5)\b','vivo'),@('Red Dead Redemption','quente'),@('Days Gone','natural'),@('Sons Of The Forest|The Forest','noite'),@('Last of Us','realista'),@('Cyberpunk','vivo'),@('Witcher','quente'),@('Elden Ring|Dark Souls|Sekiro','natural'),@('Resident Evil|Silent Hill|Dead Space|Alan Wake|Outlast','frio'),@('God of War|Horizon|Ghost of Tsushima|Assassin','vivo'),@('It Takes Two|Split Fiction|Hogwarts','vivo'),@('Forza|Need for Speed|Assetto|BeamNG|Euro Truck','realista'),@('Skyrim|Fallout|Starfield','cinema'),@('Metro|S\.?T\.?A\.?L\.?K\.?E\.?R','realista'),@('Subnautica|No Man','vivo'),@('Hitman|Mafia|Max Payne','cinema'))
function Estilo-Recomendado([string]$n) { foreach ($e in $script:EstiloJogo) { if ($n -match $e[0]) { return $e[1] } }; 'natural' }
function Visual-Lugar($j) { if ($j.Exe -and (Test-Path -LiteralPath $j.Exe)) { Split-Path $j.Exe } }
function Visual-Estado($j) { $d=Visual-Lugar $j; if ($d) { $a=Join-Path $d 'destrava-visual\estado.json'; if (Test-Path -LiteralPath $a) { try { ConvertFrom-Json ([IO.File]::ReadAllText($a)) } catch {} } } }
# jogo que so e online, ou com vigia contra trapaca, pode dar banimento: nesses nao entra
function Visual-Bloqueio($j) {
    if (-not (Visual-Lugar $j)) { return 'Não achei o programa deste jogo. Usa "Não achou seu jogo? Procure" e mostra o arquivo que abre ele.' }
    if ($j.Exe -match 'scarlett|xboxone') { return 'Este jogo já usa um programa próprio pra abrir, e um filtro por cima pode derrubar ele. Aqui eu não mexo.' }
    if ($j.Loja -eq 'Riot' -or $j.Nome -match 'Counter-Strike|VALORANT|League of Legends|Fortnite|PUBG|Apex Legends|Call of Duty|Warzone|Overwatch|Rainbow Six|Roblox|FiveM|eFootball|EA SPORTS FC|^FC ?\d\d|FIFA|^Rust$|Tarkov|Destiny|Genshin|Free Fire|Dota|Marvel Rivals|The Finals|Battlefield|ARC Raiders|Rocket League|Dead by Daylight') { return 'Jogo online com proteção contra trapaça. O filtro pode dar banimento, então aqui eu não coloco.' }
    if ($j.Nome -match 'Minecraft') { return 'No Minecraft o visual vem de shader próprio (Iris ou OptiFine). O ReShade não é o caminho.' }
    if (Visual-SoHistoria $j) { return }
    $ac=@(Get-ChildItem -LiteralPath $j.Pasta -Recurse -Depth 3 -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^(EasyAntiCheat.*|start_protected_game\.exe|BattlEye|BEService.*|BEClient.*|EAAntiCheat.*|GameGuard|xigncode|EQU8.*|vgk\.sys|pbsvc.*)$' } | Select-Object -First 1)
    if ($ac.Count) { return 'Este jogo tem proteção contra trapaça na pasta dele. O filtro pode dar banimento, então aqui eu não coloco.' }
}
function Visual-SoHistoria($j) { $j.Nome -match 'Grand Theft Auto V(?!I)|^GTA ?(V|5)\b|Red Dead Redemption (2|II)' }
# le do proprio programa do jogo se e 32 ou 64 bits e qual motor de imagem ele usa
function Ler-Motor([string]$exe) {
    $f=[IO.File]::Open($exe,'Open','Read','ReadWrite'); $r=New-Object IO.BinaryReader $f
    try {
        $f.Position=0x3C; $pe=$r.ReadInt32(); $f.Position=$pe+4; $m=$r.ReadUInt16(); $ns=$r.ReadUInt16(); $f.Position=$pe+20; $to=$r.ReadUInt16(); $op=$pe+24; $x64=($m -eq 0x8664)
        $f.Position=$op+$(if ($x64) {112} else {96})+8; $irva=$r.ReadUInt32(); $se=@(); for ($i=0; $i -lt $ns; $i++) { $f.Position=$op+$to+40*$i+8; $vs=$r.ReadUInt32(); $va=$r.ReadUInt32(); $rs=$r.ReadUInt32(); $ro=$r.ReadUInt32(); $se+=,@($va,[Math]::Max($vs,$rs),$ro) }
        $onde={ param($v) foreach ($s in $se) { if ($v -ge $s[0] -and $v -lt $s[0]+$s[1]) { return [long]$v-$s[0]+$s[2] } }; -1 }
        $l=@(); if ($irva) { $p=& $onde $irva; for ($i=0; $p -ge 0 -and $i -lt 400; $i++) { $f.Position=$p+20*$i+12; $nr=$r.ReadUInt32(); if (-not $nr) { break }; $q=& $onde $nr; if ($q -lt 0) { break }; $f.Position=$q; $t=''; while ($t.Length -lt 80) { $b=$r.ReadByte(); if (-not $b) { break }; $t+=[char]$b }; $l+=$t.ToLower() } }
        @{ X64=$x64; Usa=$l }
    } finally { $r.Close() }
}
function Dll-Do-Jogo($j) {
    $m=Ler-Motor $j.Exe; $u=$m.Usa -join ' '; $dx=($u -match 'dxgi|d3d1[012]')
    $n=$(if ($dx) {'dxgi.dll'} elseif ($u -match 'd3d9') {'d3d9.dll'} elseif ($u -match 'opengl32') {'opengl32.dll'} elseif ($u -match 'vulkan-1' -and $j.Nome -notmatch 'Red Dead') { throw 'Este jogo usa Vulkan, e nesse caso o filtro entraria em todos os jogos do PC. Se ele tiver a opção DirectX, troca dentro dele e tenta de novo.' } else {'dxgi.dll'})
    @{ Nome=$n; X64=$m.X64 }
}
function Pegar-ReShade {
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $tenho=@(Get-ChildItem -LiteralPath $script:VisDir -Directory -ErrorAction SilentlyContinue | Where-Object { $_.Name -match '^\d+(\.\d+)+$' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'ReShade64.dll')) } | Sort-Object { [version]$_.Name } -Descending)
    if ($tenho.Count -and $tenho[0].LastWriteTime -gt (Get-Date).AddDays(-30)) { return $tenho[0].FullName }
    try {
        Etapa 15 'Vendo a versão mais nova do ReShade'; $pg=[Text.Encoding]::UTF8.GetString((Baixar-Bytes 'https://reshade.me/' 20000)); $v=@([regex]::Matches($pg,'ReShade_Setup_(\d+(?:\.\d+)+)\.exe') | ForEach-Object { $_.Groups[1].Value } | Sort-Object { [version]$_ } -Descending)[0]
        if (-not $v) { throw 'o site mudou' }; $d=Join-Path $script:VisDir $v; if (Test-Path -LiteralPath (Join-Path $d 'ReShade64.dll')) { (Get-Item -LiteralPath $d).LastWriteTime=Get-Date; return $d }
        Etapa 30 "Baixando o ReShade $v do site oficial"; $b=Baixar-Bytes "https://reshade.me/downloads/ReShade_Setup_$v.exe" 60000
        Guardar-ReShade $b $d; return $d
    } catch { if ($tenho.Count) { Gravar "ReShade: usando o que já tenho ($($_.Exception.Message))"; return $tenho[0].FullName }; throw "Não consegui baixar o ReShade do site oficial: $($_.Exception.Message)" }
}
function Guardar-ReShade([byte[]]$b,[string]$d) {
    [void](New-Item -ItemType Directory -Path $d -Force); $e=Join-Path $d 'setup.exe'; [IO.File]::WriteAllBytes($e,$b); $s=Get-AuthenticodeSignature -LiteralPath $e; Gravar "ReShade: assinatura $($s.Status) $($s.SignerCertificate.Subject)"
    if ("$($s.Status)" -eq 'HashMismatch') { Remove-Item -LiteralPath $d -Recurse -Force; throw 'o arquivo veio alterado' }
    # os arquivos ficam num zip no fim do instalador
    $i=-1; for ($p=0; $p+30 -lt $b.Length; $p+=512) { if ($b[$p] -eq 0x50 -and $b[$p+1] -eq 0x4B -and $b[$p+2] -eq 3 -and $b[$p+3] -eq 4) { $i=$p; break } }; if ($i -lt 0) { throw 'o pacote veio diferente do esperado' }
    Add-Type -AssemblyName System.IO.Compression; $m=New-Object IO.MemoryStream; $m.Write($b,$i,$b.Length-$i); $m.Position=0; $z=[IO.Compression.ZipArchive]::new($m,[IO.Compression.ZipArchiveMode]::Read)
    try { foreach ($n in 'ReShade32.dll','ReShade64.dll') { $x=$z.GetEntry($n); if (-not $x) { throw 'o pacote veio sem o ReShade' }; $o=[IO.File]::Create((Join-Path $d $n)); $q=$x.Open(); try { $q.CopyTo($o) } finally { $o.Close(); $q.Close() } } } finally { $z.Dispose() }
    Remove-Item -LiteralPath $e -Force
}
function Resumo-Arq([string]$a) { if (Test-Path -LiteralPath $a) { (Get-FileHash -LiteralPath $a -Algorithm SHA256).Hash } }
function Ver-Visual {
    $j=Jogo-Atual; if (-not $j) { throw 'Esse jogo não está mais na lista. Procura de novo.' }; $global:Sync.VisualOk=$false; $global:Sync.VisualLigado=$false; $global:Sync.VisualAtual=''
    $m=Visual-Bloqueio $j; if ($m) { Etapa 100 ''; return $m }
    $s=Visual-Estado $j; $rec=Estilo-Recomendado $j.Nome; $at=$(if ($s) { "$($s.Estilo)" }); $sel=$(if ($at) {$at} else {$rec}); $global:Sync.VisualOk=$true; $global:Sync.VisualLigado=[bool]$s; $global:Sync.VisualAtual=$at
    $val=@{}; $e=$script:Estilos[$sel]; for ($i=0; $i -lt 7; $i++) { $k=$script:VisCampos[$i]; $val[$k]=[double]$(if ($s -and $null -ne $s.Valores.$k) { $s.Valores.$k } else { $e[$i+2] }) }; $global:Sync.VisualVal=$val
    foreach ($k in @($sel)+@($script:Estilos.Keys | Where-Object { $_ -ne $sel })) { $e=$script:Estilos[$k]; Mostrar "visual|$k" $e[0] $e[1] $(if ($k -eq $at) {'Ativado'} elseif ($k -eq $rec) {'Recomendado'} else {''}) $true ($k -ne $sel) }
    Etapa 100 ''; $(if ($s) { 'Escolhe outro estilo ou mexe na cor, e clica em Ativar. Dentro do jogo, F8 liga e desliga.' } else { 'Escolhe um estilo e clica em Ativar. Dentro do jogo, F8 liga e desliga.' })
}
function Num($v) { ([double]$v).ToString('0.000',[Globalization.CultureInfo]::InvariantCulture) }
function Aplicar-Visual {
    $j=Jogo-Atual; $m=Visual-Bloqueio $j; if ($m) { throw $m }; $id="$(@($global:Sync.Escolha)[0])".Split('|')[1]; if (-not $script:Estilos.Contains($id)) { throw 'Marca um estilo.' }
    if (@(Get-Process | Where-Object { $x=$null; try { $x=$_.Path } catch {}; $x -and $x -like "$($j.Pasta)\*" }).Count) { throw "Fecha o $($j.Nome) antes." }
    $d=Visual-Lugar $j; $s=Visual-Estado $j; $dll=Dll-Do-Jogo $j; $alvo=Join-Path $d $dll.Nome; $ini=Join-Path $d 'ReShade.ini'
    if (-not $s -and (Test-Path -LiteralPath $alvo)) { throw "Já existe um $($dll.Nome) na pasta deste jogo (mod ou outro ReShade). Tira ele primeiro pra não brigar com o meu." }
    if (-not $s -and (Test-Path -LiteralPath $ini)) { Copy-Item -LiteralPath $ini -Destination "$ini.antes_destrava" -Force }
    $rs=Pegar-ReShade; Etapa 70 'Colocando no jogo'
    $v=Join-Path $d 'destrava-visual'; [void](New-Item -ItemType Directory -Path $v -Force); Copy-Item -LiteralPath (Join-Path $script:Pasta 'Destrava.fx') -Destination $v -Force
    $val=$global:Sync.VisualVal; $p=@('Techniques=Destrava@Destrava.fx','TechniqueSorting=Destrava@Destrava.fx','','[Destrava.fx]')+@($script:VisCampos | ForEach-Object { "$_=$(Num $val[$_])" }); [IO.File]::WriteAllLines((Join-Path $v 'Destrava.ini'),[string[]]$p)
    if (-not $s) { [IO.File]::WriteAllLines($ini,[string[]]@('[GENERAL]','EffectSearchPaths=.\destrava-visual','TextureSearchPaths=.\destrava-visual','PresetPath=.\destrava-visual\Destrava.ini','PerformanceMode=1','','[INPUT]','KeyEffects=119,0,0,0','KeyOverlay=36,0,0,0','','[OVERLAY]','TutorialProgress=4','ShowScreenshotMessage=0')) }
    Copy-Item -LiteralPath (Join-Path $rs $(if ($dll.X64) {'ReShade64.dll'} else {'ReShade32.dll'})) -Destination $alvo -Force
    # Red Dead 2 vem em Vulkan: passa pra DirectX 12, que e onde o filtro entra sozinho no jogo
    $rdr=$(if ($s) { $s.Rdr }); if ($j.Nome -match 'Red Dead Redemption (2|II)') { $sx=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Rockstar Games\Red Dead Redemption 2\Settings\system.xml'; if (Test-Path -LiteralPath $sx) { $t=Ler-Texto $sx; if ($t.Texto.Contains('kSettingAPI_Vulkan')) { [IO.File]::WriteAllText($sx,$t.Texto.Replace('kSettingAPI_Vulkan','kSettingAPI_DX12'),$t.Cod); $rdr=$sx } } }
    [IO.File]::WriteAllText((Join-Path $v 'estado.json'),(ConvertTo-Json ([pscustomobject]@{ Estilo=$id; Valores=$val; Dll=$dll.Nome; Hash=(Resumo-Arq $alvo); Rdr=$rdr }) -Depth 4))
    $global:Sync.VisualLigado=$true; $global:Sync.VisualAtual=$id; foreach ($k in $script:Estilos.Keys) { Mostrar "visual|$k" $null $null $(if ($k -eq $id) {'Ativado'} else {''}) $true ($k -ne $id) }
    Gravar "VISUAL $($j.Nome): $id em $alvo ($((Split-Path $rs -Leaf)))"; Etapa 100 ''; "Visual $($script:Estilos[$id][0]) ativado no $($j.Nome). Abre o jogo: F8 liga e desliga pra comparar."
}
function Tirar-Visual {
    $j=Jogo-Atual; $s=Visual-Estado $j; if (-not $s) { throw 'Não tem visual ativado neste jogo.' }; $d=Visual-Lugar $j
    if (@(Get-Process | Where-Object { $x=$null; try { $x=$_.Path } catch {}; $x -and $x -like "$($j.Pasta)\*" }).Count) { throw "Fecha o $($j.Nome) antes." }
    $a=Join-Path $d "$($s.Dll)"; if ("$($s.Dll)" -match '^(dxgi|d3d9|opengl32)\.dll$' -and (Resumo-Arq $a) -eq $s.Hash) { Remove-Item -LiteralPath $a -Force }
    foreach ($n in 'ReShade.ini','ReShade.log','ReShade2.ini') { Remove-Item -LiteralPath (Join-Path $d $n) -Force -ErrorAction SilentlyContinue }; $o=Join-Path $d 'ReShade.ini.antes_destrava'; if (Test-Path -LiteralPath $o) { Move-Item -LiteralPath $o -Destination (Join-Path $d 'ReShade.ini') -Force }
    $rx=Join-Path ([Environment]::GetFolderPath('MyDocuments')) 'Rockstar Games\Red Dead Redemption 2\Settings\system.xml'; if ($s.Rdr -and (Test-Path -LiteralPath $rx)) { $t=Ler-Texto $rx; [IO.File]::WriteAllText($rx,$t.Texto.Replace('kSettingAPI_DX12','kSettingAPI_Vulkan'),$t.Cod) }
    Remove-Item -LiteralPath (Join-Path $d 'destrava-visual') -Recurse -Force; $global:Sync.VisualLigado=$false; $global:Sync.VisualAtual=''
    foreach ($k in $script:Estilos.Keys) { Mostrar "visual|$k" $null $null $(if ($k -eq (Estilo-Recomendado $j.Nome)) {'Recomendado'} else {''}) $true ($k -ne $s.Estilo) }
    Gravar "VISUAL $($j.Nome): tirado"; Etapa 100 ''; "O $($j.Nome) voltou ao visual original."
}

# ================= IDIOMAS =================
# O programa e escrito em portugues. Cada arquivo de idiomas\ traz: frase original, TAB, traducao. {1} {2} sao os pedacos que mudam.
$script:ArqIdioma = Join-Path $script:Pasta 'idioma.txt'
$script:Idiomas = [ordered]@{ pt='Português'; en='English'; es='Español' }
function Idioma-Atual {
    if ($script:IdiomaAtual) { return $script:IdiomaAtual }
    $t="$(Get-Content -LiteralPath $script:ArqIdioma -TotalCount 1 -ErrorAction SilentlyContinue)".Trim([char]0xFEFF,' ')
    if (-not $t -or -not $script:Idiomas.Contains($t)) { $t="$((Get-UICulture).TwoLetterISOLanguageName)"; if (-not $script:Idiomas.Contains($t)) { $t='en' } }
    $script:IdiomaAtual=$t; $t
}
function Carregar-Idioma {
    $script:Frases=New-Object 'System.Collections.Generic.Dictionary[string,string]'; $script:Modelos=New-Object System.Collections.ArrayList; $script:JaTrad=New-Object 'System.Collections.Generic.Dictionary[string,string]'
    $a=Join-Path $script:Pasta "idiomas\$(Idioma-Atual).txt"; if ((Idioma-Atual) -eq 'pt' -or -not (Test-Path -LiteralPath $a)) { return }
    $l=New-Object System.Collections.ArrayList
    foreach ($x in [IO.File]::ReadAllLines($a)) {
        $q=$x.Split("`t"); if ($q.Count -ne 2) { continue }; $de=$q[0].Replace('\n',"`n"); $para=$q[1].Replace('\n',"`n")
        if ($de -notmatch '\{\d') { $script:Frases[$de]=$para; continue }
        $p=[regex]::Split($de,'(\{\d[^}]*\})'); $re='^'; $nomes=@(); foreach ($z in $p) { if ($z -match '^\{\d') { $re+='([\s\S]*?)'; $nomes+=$z } else { $re+=[regex]::Escape($z) } }
        [void]$l.Add([pscustomobject]@{ Re=(New-Object regex ($re+'$')); Nomes=$nomes; Para=$para; Tam=($de -replace '\{\d[^}]*\}','').Length })
    }
    foreach ($m in @($l | Sort-Object Tam -Descending)) { [void]$script:Modelos.Add($m) }
}
function Tr-Frase([string]$t,[int]$n) {
    $v=$null; if ($script:Frases.TryGetValue($t,[ref]$v)) { return $v }; if ($t.EndsWith('.') -and $script:Frases.TryGetValue($t.Substring(0,$t.Length-1),[ref]$v)) { return "$v." }; if ($t -notmatch '\p{L}{2}') { return $t }
    foreach ($m in $script:Modelos) { $r=$m.Re.Match($t); if ($r.Success) { $s=$m.Para; for ($i=0; $i -lt $m.Nomes.Count; $i++) { $c=$r.Groups[$i+1].Value; if ($n -lt 4 -and $c) { $c=Tr-Frase $c ($n+1) }; $s=$s.Replace($m.Nomes[$i],$c) }; return $s } }
    if ($n -ge 4) { return $t }
    # frases coladas: vai juntando a maior sequencia que ainda e conhecida
    foreach ($corte in '((?<=[.!?:])\s+|\n+| (?=\())','(, )') {
        $p=@([regex]::Split($t,$corte)); if ($p.Count -lt 3) { continue }; $o=''; $i=0; $achou=$false
        while ($i -lt $p.Count) {
            $ok=$false; for ($f=$p.Count-1; $f -ge $i; $f-=2) { if ($i -eq 0 -and $f -eq $p.Count-1) { continue }; $x=-join $p[$i..$f]; $y=Tr-Frase $x 4; if ($y -cne $x) { $o+=$y; $i=$f; $ok=$true; $achou=$true; break } }
            if (-not $ok) { $o+=$p[$i] }; if ($i+1 -lt $p.Count) { $o+=$p[$i+1] }; $i+=2
        }
        if ($achou) { return $o }
    }
    $t
}
function Tr($texto) {
    if ($null -eq $texto) { return '' }; $t="$texto"; if ($null -eq $script:Frases) { Carregar-Idioma }; if (-not $script:Frases.Count -or -not $t) { return $t }
    $v=$null; if ($script:JaTrad.TryGetValue($t,[ref]$v)) { return $v }
    $b=$t.Trim(); if (-not $b) { return $t }; $v=$t.Replace($b,(Tr-Frase $b 0)); if ($v -ceq $t -and $b -match ' {2,}') { $v=Tr-Frase ($b -replace ' {2,}',' ') 0 }; if ($script:JaTrad.Count -gt 3000) { $script:JaTrad.Clear() }; $script:JaTrad[$t]=$v
    if ($script:CacaFalta -and $v -ceq $t -and $t -notmatch '^\S+ ?(MB|GB)?$') { [void]$script:CacaFalta.Add($t) }; $v
}
# traduz os textos fixos do desenho da tela antes de abrir
function Tr-Tela([string]$x) {
    if ((Idioma-Atual) -eq 'pt') { return $x }
    [regex]::Replace($x,'(\s(?:Text|Content|ToolTip)=")([^"{]+)(")',{ param($m) $m.Groups[1].Value+[Security.SecurityElement]::Escape((Tr ([Net.WebUtility]::HtmlDecode($m.Groups[2].Value))))+$m.Groups[3].Value })
}
# qualquer texto que o programa escrever num elemento com nome sai traduzido
function Vigiar-Textos {
    if ((Idioma-Atual) -eq 'pt') { return }
    $dt=[ComponentModel.DependencyPropertyDescriptor]::FromProperty([Windows.Controls.TextBlock]::TextProperty,[Windows.Controls.TextBlock]); $dc=[ComponentModel.DependencyPropertyDescriptor]::FromProperty([Windows.Controls.ContentControl]::ContentProperty,[Windows.Controls.ContentControl])
    foreach ($k in @($ui.Keys)) { $e=$ui[$k]
        if ($e -is [Windows.Controls.TextBlock]) { $dt.AddValueChanged($e,[EventHandler]{ param($s,$a) $n=Tr $s.Text; if ($n -cne $s.Text) { $s.Text=$n } }) }
        elseif ($e -is [Windows.Controls.Primitives.ButtonBase]) { $dc.AddValueChanged($e,[EventHandler]{ param($s,$a) if ($s.Content -is [string]) { $n=Tr $s.Content; if ($n -cne $s.Content) { $s.Content=$n } } }) }
    }
}
function Caixa([string]$t,[string]$tit='Destrava',$b='OK',$i='None') { [Windows.MessageBox]::Show((Tr $t.Replace("`r",'')),(Tr $tit),$b,$i) }

# ================= ATUALIZACAO ONLINE =================
# versao.json diz qual e a versao nova e o sha256 do zip; versao.sig e a assinatura dele. Sem assinatura valida, nada e instalado.
$script:Versao = '3.9'
$script:ChavePublica = '<RSAKeyValue><Modulus>wlLjKOD8JUcEzf/B96eKZha7dj1VdNvM3/Va7/A6BOFithiZw2ou9fQR5K1OIiSxr93lVEthq+UT5dgxHEgC3i7RjQGzxYEXSKCyNvelnx8Jh8hYebYe86ZsjiI1AiQ0/yNQw6pHwuyhl09pSyIXYDKSlb4bMmWzl7lpbUBvXE0Db0fB4GqgIpzwIj/KpdUOovQ94RPuCut+sweQaG0JB4PUkE9w6GeOO/hC1z8T96lKFHxCFnkh1v3VBB/OloYCAP4qLRpIhyJ+Ckfd1RPLH7ysttb850RwC6TdB+nG6rUmgRWvskjnT/Of2YGRzr8jJgV3M9cuvomGMSBJQgLI/HeMgNXW3dGMBkAq0oSyLYzJhLBf7gNw/8st83mSTd37aekMcrRFdCyi5QWa+nccYHQcit1Cm9aWDvPP4a8CMFA4eEgGRECpQn5+P6T8Tlk8mIngJl+c1B5l1gJs7PRrP5+2AC8+XYKMuYZfYO38e2yP7zDnn3PBzMIdOHaiJl4b</Modulus><Exponent>AQAB</Exponent></RSAKeyValue>'
function Repo-Online { $a=Join-Path $script:Pasta 'repo.txt'; if (Test-Path -LiteralPath $a) { $r="$(Get-Content -LiteralPath $a -TotalCount 1)".Trim([char]0xFEFF,' '); if ($r -match '^[\w.-]+/[\w.-]+$') { $r } } }
function Pegar-Online([string]$n) {
    [Net.ServicePointManager]::SecurityProtocol=[Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    $q=[Net.HttpWebRequest]::Create("https://raw.githubusercontent.com/$(Repo-Online)/main/${n}?t=$([DateTime]::UtcNow.Ticks)"); $q.Timeout=10000; $q.ReadWriteTimeout=20000; $q.UserAgent='TurboPC'
    $s=$q.GetResponse(); try { $m=New-Object IO.MemoryStream; $s.GetResponseStream().CopyTo($m); ,$m.ToArray() } finally { $s.Close() }
}
function Assinatura-Online([byte[]]$d,[byte[]]$a) {
    $r=New-Object Security.Cryptography.RSACryptoServiceProvider; $r.PersistKeyInCsp=$false; $r.FromXmlString($script:ChavePublica)
    $r.VerifyData($d,[Security.Cryptography.CryptoConfig]::MapNameToOID('SHA256'),$a)
}
function Ver-Atualizacao {
    if (-not (Repo-Online)) { return }
    $j=Pegar-Online 'versao.json'; $a=[Convert]::FromBase64String([Text.Encoding]::ASCII.GetString((Pegar-Online 'versao.sig')).Trim())
    if (-not (Assinatura-Online $j $a)) { throw 'A atualização não tem a assinatura certa. Ignorei.' }
    $v=ConvertFrom-Json ([Text.Encoding]::UTF8.GetString($j)); if ([version]$v.versao -gt [version]$script:Versao) { $v }
}
function Baixar-Atualizacao {
    Etapa 5 'Conferindo a versão nova'; $v=Ver-Atualizacao; if (-not $v) { Etapa 100 ''; return 'Você já está na versão mais nova.' }
    Etapa 20 "Baixando a versão $($v.versao)"; $z=Pegar-Online 'Destrava.zip'
    $h=([BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($z))).Replace('-','').ToLower(); if ($h -ne "$($v.sha256)".ToLower()) { throw 'O arquivo baixado veio diferente do original. Não instalei.' }
    Etapa 60 'Abrindo o pacote'; $p=Join-Path $script:Pasta 'baixados\nova'; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Recurse -Force }; [void](New-Item -ItemType Directory -Path $p -Force)
    $a=Join-Path $p 'pacote.zip'; [IO.File]::WriteAllBytes($a,$z); Add-Type -AssemblyName System.IO.Compression.FileSystem; [IO.Compression.ZipFile]::ExtractToDirectory($a,$p)
    $i=@(Get-ChildItem -LiteralPath $p -Filter instalar.ps1 -Recurse)[0]; if (-not $i) { throw 'O pacote veio sem o instalador.' }
    $global:Sync.Instalar=$i.FullName; Gravar "Atualizando de $script:Versao para $($v.versao)"; Etapa 100 ''; "Versão $($v.versao) pronta. O programa vai fechar e abrir de novo."
}

if ($SemTela) { return }
# Autoteste: confere cada funcao neste Windows. So leitura: nao instala, nao apaga, nao fecha nada.
function Autoteste {
    $o=New-Object System.Collections.ArrayList; $arqT=Join-Path $script:Dados 'autoteste.txt'
    $vd=[Environment]::OSVersion.Version; [void]$o.Add("AUTOTESTE $(Get-Date -Format 'dd/MM/yyyy HH:mm') | Windows $vd | PowerShell $($PSVersionTable.PSVersion)")
    $testes=[ordered]@{
        'Painel'={ [void](Medir-Rapido); Start-Sleep 2; $m=Medir-Rapido; if (-not $m.Discos.Count) { throw 'sem discos' }; "cpu $([int]$m.Cpu)% ram $($m.RamTxt) gpu $([int]$m.Gpu)% $($m.GpuTxt) vram $($m.VramTxt) | $($m.Discos -join ' ; ') | vram por programa: $($m.TopVram -join ' ; ')" }
        'Medicao do modo jogo'={ $m=Medir; "$(Texto-Medida $m) | $((Veredito $m) -join ' / ')" }
        'Energia'={ $e="$(Energia /getactivescheme)"; if (-not $e) { throw 'powercfg nao respondeu' }; $e }
        'Discord em chamada'={ $ids=@(Get-Process -Name 'Discord*' -ErrorAction SilentlyContinue).Id; "$(Em-Chamada 'Discord') | portas: $(@(Get-NetUDPEndpoint | Where-Object { $ids -contains $_.OwningProcess }).LocalPort -join ',')" }
        'Microfone em uso'={ "$(@(Usando-Microfone) -join ', ')" }
        'Itens de inicio'={ "$(@(Itens-Inicio).Count) itens" }
        'Ajustes'={ ($script:Ajustes | ForEach-Object { "[$(if (Aplicado $_) {'feito'} else {'falta'})] $($_.Nome)" }) -join ' ; ' }
        'Desfazer guardado'={ "$(@(Ler-Backup).Count) itens" }
        'Apps inuteis restantes'={ (@(Apps-Instalados).Nome) -join ', ' }
        'Vigia do jogo'={ if (-not (Get-Process -Name vigia -ErrorAction SilentlyContinue)) { throw 'nao esta rodando' }; "rodando, tarefa ligada: $(Vigia-Ligado)" }
        'Limpeza automatica'={ if (-not (Frequencia)) { throw 'desligada' }; "a cada $(Frequencia) dias, ultima ha $(Dias-Desde-Limpeza) dia(s)" }
        'NVIDIA'={ $n=Nv-Instalado; if (-not $n) { return 'sem placa NVIDIA' }; $p=$script:NvPlacas[$n.Curto]; $d=Nv-Escolher (Nv-Consultar $p) $n.Versao ($vd.Build -ge 22000); if (-not $d) { return "$($n.Nome) $($n.Versao): em dia" }
            $q=[Net.HttpWebRequest]::Create($d.Url); $q.Method='HEAD'; $q.AllowAutoRedirect=$false; $q.UserAgent='TurboPC'; $s=$q.GetResponse(); $x="download responde $([int]$s.StatusCode), $(Tamanho $s.ContentLength)"; $s.Close(); "$($n.Nome) tem $($n.Versao), novo $($d.Versao); $x" }
        'Windows Update'={ $b=Buscar-Drivers; "$(@($b.Lista).Count) driver(s): $(@($b.Lista | ForEach-Object { $_.Title }) -join ' ; ')$(if ($global:Sync.SemOpcional) {' | SEM os opcionais'})" }
        'Antivirus'={ Antivirus }
        'Equipamentos'={ Ver-Equipamentos }
        'Meus jogos'={ Achar-Jogos }
        'Atualizacao online'={ if (-not (Repo-Online)) { throw 'sem endereco' }; $v=Ver-Atualizacao; "versao $script:Versao; nova: $(if ($v) {$v.versao} else {'nenhuma'})" }
        'Procura de virus (rapida)'={ $r=Procurar-Virus $false; if ($script:Falhou) { throw $r }; $r }
        'Endereco do scanner da Microsoft'={ Endereco-Scanner }
        'Analise'={ Analise-Windows; "$([int]((Get-Item -LiteralPath $script:Ana).Length/1KB)) KB" }
    }
    $global:Sync=[hashtable]::Synchronized(@{ Msgs=[System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue)); Parar=$false; SemOpcional=$false; Virus=@{} })
    foreach ($k in $testes.Keys) {
        $rel=[Diagnostics.Stopwatch]::StartNew()
        try { $r=& $testes[$k]; [void]$o.Add("OK     $k ($([int]$rel.Elapsed.TotalSeconds) s): $r") } catch { [void]$o.Add("FALHA  ${k}: $($_.Exception.Message) $($_.ScriptStackTrace -replace '\s+',' ')") }
        Set-Content -LiteralPath $arqT -Value $o -Encoding UTF8
    }
    [void]$o.Add('FIM'); Set-Content -LiteralPath $arqT -Value $o -Encoding UTF8
}
if ($Testar) { Autoteste; return }
if ($Automatico) { try { [void](Rodar-Automatico) } catch { Registrar "ERRO na limpeza automática: $($_.Exception.Message)" }; return }

# ================= TELA =================
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
try {
Carregar-Nativo
# identidade propria: na barra de tarefas aparece o icone do programa, nao o do PowerShell
try { Add-Type -Namespace TurboPC -Name Identidade -MemberDefinition '[DllImport("shell32.dll", CharSet=CharSet.Unicode)] public static extern int SetCurrentProcessExplicitAppUserModelID(string id);'; $script:IdOk=[TurboPC.Identidade]::SetCurrentProcessExplicitAppUserModelID('Destrava.Programa') } catch { Gravar "Identidade: $($_.Exception.Message)" }
$global:Sync = [hashtable]::Synchronized(@{ Pct=0; Etapa=''; Msgs=([System.Collections.Queue]::Synchronized((New-Object System.Collections.Queue))); M=$null; Fim=$false; Reiniciar=$false; Resultado=$null; Drivers=0; DriverOk=''; Video=@(); Escolha=@(); Parar=$false; Parcial=$false; SemOpcional=$false; Instalando=$false; Erro=$null; Pausa=$false; Virus=@{}; Jogos=@(); JogoId=''; TemCopia=$false; Nota=$null; Modo='rec'; TemModos=$false; VisualOk=$false; VisualLigado=$false; VisualAtual=''; VisualVal=@{}; Instalar=$null; Nova=$null; NivelPc=$null })
$arq = Join-Path $script:Pasta 'turbo.ps1'
$xaml = Tr-Tela ([IO.File]::ReadAllText((Join-Path $script:Pasta 'tela.xaml'), [Text.Encoding]::UTF8))
$win = [Windows.Markup.XamlReader]::Parse($xaml)
$ui = @{}
foreach ($m in [regex]::Matches($xaml, 'x:Name="([A-Za-z0-9]+)"')) { $n=$m.Groups[1].Value; $e=$win.FindName($n); if ($e) { $ui[$n]=$e } }
Vigiar-Textos
try { $win.Icon=[Windows.Media.Imaging.BitmapFrame]::Create((New-Object Uri (Join-Path $script:Pasta 'turbo.ico')),'None','OnLoad') } catch {}

function Novo-Trabalho([string]$codigo) {
    $rs=[runspacefactory]::CreateRunspace(); $rs.ApartmentState='STA'; $rs.ThreadOptions='ReuseThread'; $rs.Open()
    $rs.SessionStateProxy.SetVariable('Sync',$global:Sync); $rs.SessionStateProxy.SetVariable('Arq',$arq)
    $ps=[powershell]::Create(); $ps.Runspace=$rs
    [void]$ps.AddScript("`$global:Sync=`$Sync; . `$Arq -SemTela; $codigo")
    @{ Ps=$ps; H=$ps.BeginInvoke(); Rs=$rs }
}
$script:Medidor = Novo-Trabalho 'while (-not $Sync.Fim) { if (-not $Sync.Pausa -and -not $Sync.Instalando) { try { $Sync.M = Medir-Rapido } catch { Avisar-Uma "painel" $_ } }; Start-Sleep -Milliseconds $(if (Na-Bateria) {10000} else {1500}) }'
$script:Olheiro = Novo-Trabalho '$ja=$false; while (-not $Sync.Fim) { try { $v=Ver-Atualizacao; if ($v) { $Sync.Nova="$($v.versao)" } } catch { if (-not $ja) { $ja=$true; Gravar "Atualização online: $($_.Exception.Message)" } }; for ($k=0; $k -lt 180 -and -not $Sync.Fim; $k++) { Start-Sleep 10 } }'
$script:Trab=$null; $script:JogoLigado=(Test-Path -LiteralPath $script:Plano); $script:Qual=''
$script:At=@{Cpu=0.0;Ram=0.0;Gpu=0.0;Vram=0.0}

function Cor($h) { (New-Object Windows.Media.BrushConverter).ConvertFromString((Tom $h)) }
$verde=Cor '#8DC5A5'; $amarelo=Cor '#DDBE7C'; $vermelho=Cor '#DE7F76'; $corCalma=Cor '#8DB5A5'
function Arco([double]$p) {
    $p=[Math]::Max(0.5,[Math]::Min(99.9,$p)); $a=2*[Math]::PI*$p/100
    $x=50+42*[Math]::Sin($a); $y=50-42*[Math]::Cos($a); $g=$(if ($p -gt 50) {1} else {0})
    [Windows.Media.Geometry]::Parse([string]::Format([Globalization.CultureInfo]::InvariantCulture,'M 50,8 A 42,42 0 {0} 1 {1:F2},{2:F2}',$g,$x,$y))
}
function Pintar-Anel($nome,[double]$alvo) {
    $script:At[$nome] += ($alvo-$script:At[$nome])*0.25; $v=$script:At[$nome]
    $ui["Arco$nome"].Data = Arco $v; $ui["Num$nome"].Text = '{0:N0}%' -f $v
    $ui["Arco$nome"].Stroke = $(if ($v -ge 90) {$vermelho} elseif ($v -ge 75) {$amarelo} else {$corCalma})
}
function Mostrar-Ultima {
    $d = Dias-Desde-Limpeza
    $ui.TxtUltima.Text = $(if ($null -eq $d) {'Você ainda não fez a limpeza.'} elseif ($d -eq 0) {'Última limpeza: hoje.'} else {"Última limpeza: há $d dia(s)."})
}
$Paginas=@{
    Jogo=@{ B='LIBERAR'; T='Modo jogo'; S='Liga sozinho quando você abre um jogo. O botão é só pra quando sentir o PC engasgar.'; L='Fecha o que está aberto à toa','Poupa jogo, OBS, microfone e Discord em call','Mostra onde está o gargalo'; Q='jogo'; C='Ligar-Turbo'; W='Liberando o PC' }
    Limpar=@{ B='LIMPAR'; T='Limpeza geral'; S='Um clique e ele deixa o Windows só com o essencial.'; L='Remove Cortana, Skype, Mapas, Clima, Paciência e parecidos','Desliga serviços e propagandas que rodam escondidos','Apaga lixo e versões velhas do Windows','Não mexe em jogo, gravação, documento nem cache de shader'; Q='limpar'; C='Limpeza-Geral'; W='Limpando o PC' }
    Discos=@{ B='VARRER'; T='Varrer discos'; S='Olha o C:, o D: e os outros discos atrás de coisa perdida.'; L='Acha restos de programas que você já tirou','Mostra as maiores pastas','Só mostra. Nada é apagado aqui'; Q='varrer'; C='Varrer-Discos'; W='Varrendo os discos' }
    Drivers=@{ B='PROCURAR'; T='Drivers'; S='Placa de vídeo, som, rede e o resto, da fonte oficial.'; L='Mostra o que está desatualizado','Você marca, ele baixa e instala por aqui','Só fonte oficial e com assinatura conferida','Nunca atualiza sozinho: só quando você clica e confirma'; Q='drivers'; C='Varrer-Drivers'; W='Procurando drivers' }
    Jogos=@{ B='PROCURAR'; T='Meus jogos'; S='Acha os jogos deste PC e mostra o que melhora cada um, de acordo com a sua placa.'; L='Steam, Epic, GOG, EA, Ubisoft, Riot e jogo solto no disco','Baixa só o que pesa, e só se o seu PC precisar','Guarda a configuração original pra voltar quando quiser'; Q='jogos'; C='Achar-Jogos'; W='Procurando jogos' }
    Equip=@{ B='VER'; T='Equipamentos'; S='Tudo o que tem dentro do seu PC, com marca e modelo.'; L='Placa de vídeo, placa-mãe, processador, memória, discos e monitor','Avisa se a memória está lenta, se o monitor está abaixo do que aguenta e outras perdas'; Q='equip'; C='Ver-Equipamentos'; W='Lendo o PC' }
    Virus=@{ B='PROCURAR'; T='Procurar vírus'; S='Vírus, minerador e ladrão de senha, mesmo com o antivírus desligado.'; L='Olha o que está aberto e o que abre com o Windows','Explica o tipo de ameaça em português','Você marca o que quer tirar, e ele força a remoção','O que sai fica preso e dá pra devolver'; Q='virus'; C='Procurar-Virus'; W='Procurando vírus' }
}
$script:Pag='Jogo'
# ---------- animacao e som ----------
$script:ArqEfeitos=Join-Path $script:Pasta 'efeitos.txt'; $script:Efeitos=("$(Get-Content -LiteralPath $script:ArqEfeitos -TotalCount 1 -ErrorAction SilentlyContinue)" -notlike '*0*'); $script:FundoAnda=$false; $script:EmJogo=$false; $script:UltSom=[datetime]::MinValue; $script:Sons=@{}
function Som($n) { if (-not $script:Efeitos -or $script:EmJogo) { return }; try { if (-not $script:Sons[$n]) { $s=New-Object Media.SoundPlayer (Join-Path $script:Pasta "$n.wav"); $s.Load(); $script:Sons[$n]=$s }; $script:Sons[$n].Play(); $script:UltSom=Get-Date } catch {} }
function Animar($n) { if ($script:Efeitos -and -not $script:EmJogo) { try { $win.FindResource($n).Begin($win) } catch {} } }
function Acertar-Fundo {
    # parado quando minimizado, durante jogo ou com os efeitos desligados: ai nao custa nada
    $q=($script:Efeitos -and -not $script:EmJogo -and "$($win.WindowState)" -ne 'Minimized'); if ($q -eq $script:FundoAnda) { return }; $script:FundoAnda=$q
    foreach ($n in 'AnimFundo','AnimAnel') { if ($q) { $win.FindResource($n).Begin($win,$true) } else { $win.FindResource($n).Stop($win) } }
}
function Abrir-Config { $ui.PainelInicio.Visibility='Collapsed'; $ui.PainelTrab.Visibility='Collapsed'; $ui.PainelConfig.Visibility='Visible'; $ui.ChkAuto2.IsChecked=[bool](Vigia-Ligado); $script:Pag='Config'; foreach ($a in 'Jogo','Jogos','Limpar','Discos','Drivers','Virus','Equip') { $ui["Aba$a"].IsChecked=$false } }
function Tela-Cheia {
    # em tela cheia tudo cresce junto, em vez de sobrar espaco vazio
    $c=("$($win.WindowState)" -eq 'Maximized'); $e=$(if ($c) { [Math]::Max(1,[Math]::Min($win.ActualWidth/1080,$win.ActualHeight/700)*0.86) } else { 1 }); $ui.Escala.ScaleX=$e; $ui.Escala.ScaleY=$e
    $ui.IconeCheia.Data=[Windows.Media.Geometry]::Parse($(if ($c) {'M 3,0 L 11,0 L 11,8 M 0,3 L 8,3 L 8,11 L 0,11 Z'} else {'M 0,0 L 11,0 L 11,11 L 0,11 Z'}))
}
function Abrir-Pagina($p) {
    $ui.PainelConfig.Visibility='Collapsed'; if ($p -eq 'Config') { Abrir-Config; return }
    if ($p -eq 'Jogos' -and @($global:Sync.Jogos).Count) { $script:Pag=$p; Mostrar-Vitrine; return }
    $script:Pag=$p; $g=$Paginas[$p]
    $ui.TxtGrande.Text=$g.B; $ui.TitPag.Text=$g.T; $ui.SubPag.Text=$g.S; $ui.ListaOQue.ItemsSource=@($g.L | ForEach-Object { Tr $_ })
    if ($p -eq 'Jogo' -and $script:JogoLigado) { $ui.TxtGrande.Text='DESLIGAR'; $ui.TitPag.Text='Modo jogo ligado'; $ui.SubPag.Text='Parou de jogar? Desliga pra voltar ao normal.' }
    $ui.ChkAuto.Visibility=$(if ($p -eq 'Jogo') {'Visible'} else {'Collapsed'})
    $ui.ChkFundo.Visibility=$(if ($p -eq 'Virus') {'Visible'} else {'Collapsed'}); $ui.BtnUltimo.Visibility=$(if ($p -eq 'Virus' -and (Tem-Ultimo)) {'Visible'} else {'Collapsed'}); $ui.BtnQuar.Visibility=$(if ($p -eq 'Virus' -and @(Ler-Quarentena).Count) {'Visible'} else {'Collapsed'})
    if ($p -eq 'Drivers' -and (Test-Path -LiteralPath $script:ArqDepois)) { $ui.SubPag.Text='Você deixou a placa de vídeo pra depois. Só atualiza quando não for jogar nem abrir live.' }
    $ui.PainelTrab.Visibility='Collapsed'; $ui.PainelInicio.Visibility='Visible'; Animar 'AnimEntrar'
}
$script:Linhas = New-Object 'System.Collections.ObjectModel.ObservableCollection[object]'
$ui.ListaFeita.ItemsSource=$script:Linhas; $script:PorId=@{}
function Cor-Estado($e) {
    if ($e -match '^(Erro|Com problema|Não instalou|Não removeu|Não devolveu|Perigo)') { '#E8948A' } elseif ($e -match '^(Atenção|Desatualizado|Sem driver|Gargalo|Na fila|Baixando|Instalando|Conferindo|Reiniciar|Sem resposta|Pulado|Conferir|Não conferido|Removendo|Procurando|Preso|Melhorar|Recomendado)|(sobra\?|liberar)$') { '#DDBE7C' }
    elseif ($e -match '^(Feito|Removido|Fechado|Atualizado|Pronto|Limpo|Devolvido|Já está|Ativado)') { '#8DC5A5' } else { '#A3A9AD' }
}
function Receber($m) {
    if ($m.Texto) {
        $t=$m.Texto; $e=''
        foreach ($r in @('^Feito: ','Feito'),@('^Removido: ','Removido'),@('^Fechei: ','Fechado'),@('^Deixei aberto: ','Em uso'),@('^GARGALO: ','Gargalo'),@('^Não abre mais sozinho: ','Feito'),@('^ERRO:? ?','Erro'),@('^Não deu pra remover ','Não removeu')) { if ($t -match $r[0]) { $t=$t -replace $r[0],''; $e=$r[1]; break } }
        if ($t -match '^(LIMPEZA|VARREDURA) TERMINADA') { return }
        $det=$(if ($t -like 'Ponto de restauração*') {'É uma foto do Windows de antes da limpeza. Se algo der errado, você volta por ela na engrenagem lá em cima.'} else {''})
        $m=@{ Id=$null; Nome=$t; Detalhe=$det; Estado=$e; Marcar=$false }
    }
    $l = $(if ($m.Id) { $script:PorId[$m.Id] })
    if (-not $l) { $l=New-Object TurboPC.Linha; $l.Id=$m.Id; if ($m.Id) { $script:PorId[$m.Id]=$l }; [void]$script:Linhas.Add($l); if (-not $m.Id) { $ui.ListaFeita.ScrollIntoView($l) }; if (((Get-Date)-$script:UltSom).TotalMilliseconds -gt 450) { Som 'item' } }
    if ($null -ne $m.Nome) { $l.Nome=Tr $m.Nome }; if ($null -ne $m.Detalhe) { $l.Detalhe=Tr $m.Detalhe }
    $l.Cru="$($m.Estado)"; $l.Estado=Tr $l.Cru; $l.Cor=Tom (Cor-Estado $m.Estado); $l.PodeMarcar=[bool]$m.Marcar; $l.Marcado=([bool]$m.Marcar -and -not $m.Vazio)
}
# ---------- vitrine dos jogos ----------
function Mostrar-Jogar {
    $j=Jogo-Atual; if (-not (Como-Abrir $j)) { return }; $f=@($script:Linhas | Where-Object { $_.Cru -eq 'Feito' } | ForEach-Object { $_.Nome -replace ' \(.*\)','' })
    $md=Modo-Jogo; if ($script:Qual -eq 'aplicarjogo' -and $f.Count -and $md -ne 'rec') { $ui.JogarTit.Text="$($j.Nome) está pronto pra jogar"; $ui.JogarSub.Text="No modo $($script:NomeModo[$md]): $($f.Count) opção(ões) mudaram." }
    elseif ($script:Qual -eq 'aplicarjogo' -and $f.Count) { $ui.JogarTit.Text="$($j.Nome) está pronto pra jogar"; $ui.JogarSub.Text="Com o que você aplicou: $($f -join ', ')." }
    elseif ($script:Qual -in 'visual','aplicarvisual' -and $global:Sync.VisualLigado) { $ui.JogarTit.Text="$($j.Nome) está pronto pra jogar"; $ui.JogarSub.Text="Com o visual $($script:Estilos[$global:Sync.VisualAtual][0]). F8 liga e desliga dentro do jogo." }
    elseif ($global:Sync.TemCopia) { $ui.JogarTit.Text="$($j.Nome) está pronto pra jogar"; $ui.JogarSub.Text='Com as configurações que você já aplicou por aqui.' }
    else { $ui.JogarTit.Text="Jogar $($j.Nome)"; $ui.JogarSub.Text='Do jeito que está hoje. Se quiser mais FPS, aplica primeiro.' }
    $ui.CaixaJogar.Visibility='Visible'
}
function Mostrar-Visual {
    if (-not $global:Sync.VisualOk) { return }; $ui.CaixaCor.Visibility='Visible'; $ui.BtnAtualizar.Content='Ativar'; $script:Acao='aplicarvisual'; $ui.BtnAtualizar.Visibility='Visible'; Por-Cor $global:Sync.VisualVal
    if ($global:Sync.VisualLigado) { $ui.BtnOriginal.Content='Desativar'; $ui.BtnOriginal.Visibility='Visible' }
}
function Por-Cor($v) { $script:Cores=@{}; foreach ($k in $script:VisCampos) { $script:Cores[$k]=[double]$v[$k] }; $script:Pondo=$true; foreach ($k in 'Cor','Contraste','Nitidez','Sombras') { $ui["Sl$k"].Value=[Math]::Round(100*$script:Cores[$k]); $ui["Val$k"].Text="$([int]$ui["Sl$k"].Value)" }; $script:Pondo=$false }
function Estilo-Marcado { $l=@($script:Linhas | Where-Object { $_.PodeMarcar -and $_.Marcado })[0]; if ($l) { "$($l.Id)".Split('|')[1] } }
function Cor-Do-Estilo($k) { if ($k) { $e=$script:Estilos[$k]; $v=@{}; for ($i=0; $i -lt 7; $i++) { $v[$script:VisCampos[$i]]=$e[$i+2] }; Por-Cor $v } }
function Mostrar-Modos { $ui.LinhaModos.Visibility='Visible'; $ui.CaixaModos.Visibility=$(if ($global:Sync.TemModos) {'Visible'} else {'Collapsed'}); if (-not $global:Sync.TemModos) { return }; $md=Modo-Jogo; foreach ($m in $script:NomeModo.Keys) { $ui["Modo$m"].IsChecked=($m -eq $md) }; }
function Mostrar-Nota {
    $n=$global:Sync.Nota; if (-not $n) { return }; $gl={ param($v) [Windows.GridLength]::new([double]$v,[Windows.GridUnitType]::Star) }
    $ui.NotaTit.Text=$n.Titulo; $ui.NotaTit.Foreground=Cor $n.Cor; $ui.NotaSub.Text=$n.Sub; $ui.Nota.BorderBrush=Cor $n.Cor
    $ui.NotaLista.ItemsSource=@($n.Itens | ForEach-Object { [pscustomobject]@{ N=(Tr $_[0]); X=(Tr $_[1]); E=(Tr $_[2]); P=(& $gl $_[3]); R=(& $gl (100-$_[3])); C=(Tom $_[4]) } }); $ui.Nota.Visibility='Visible'
    if ($ui.ListaFeita.Items.Count) { $ui.ListaFeita.ScrollIntoView($ui.ListaFeita.Items[0]) }
}
function Mostrar-Vitrine {
    $ui.Nota.Visibility='Collapsed'
    $ui.ListaJogos.ItemsSource=@($global:Sync.Jogos | ForEach-Object {
        $capa=$null; $ico=$null
        try { if ($_.Capa -and (Test-Path -LiteralPath $_.Capa)) { $capa=[Windows.Media.Imaging.BitmapImage]::new(); $capa.BeginInit(); $capa.CacheOption='OnLoad'; $capa.DecodePixelHeight=380; $capa.UriSource=(New-Object Uri $_.Capa); $capa.EndInit(); $capa=[Windows.Media.Imaging.FormatConvertedBitmap]::new($capa,[Windows.Media.PixelFormats]::Pbgra32,$null,0); $lg=[int][Math]::Min($capa.PixelWidth,$capa.PixelHeight*135/190); $capa=[Windows.Media.Imaging.CroppedBitmap]::new($capa,[Windows.Int32Rect]::new([int](($capa.PixelWidth-$lg)/2),0,$lg,$capa.PixelHeight)); $capa.Freeze() } } catch { $capa=$null }
        if (-not $capa) { try { if ($_.Exe) { Add-Type -AssemblyName System.Drawing; $i=[Drawing.Icon]::ExtractAssociatedIcon($_.Exe); $ico=[Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon($i.Handle,[Windows.Int32Rect]::Empty,[Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions()); $ico.Freeze(); $i.Dispose() } } catch { $ico=$null } }
        [pscustomobject]@{ Id=$_.Id; Nome=$_.Nome; Loja=(Tr $_.Loja); Capa=$capa; Icone=$ico; Letra=$(if ($capa -or $ico) {''} else {$_.Nome.Substring(0,1).ToUpper()}) }
    })
    $script:Qual='jogos'; $n=@($global:Sync.Jogos).Count
    $ui.TxtTitulo.Text='Meus jogos'; $ui.TxtEtapa.Text="$n jogo(s) neste PC. Clica num pra ver o que dá pra melhorar."; $ui.Barra.Value=100
    $ui.BtnAchar.Visibility='Visible'; $ui.BtnAtualizar.Content='Procurar de novo'; $ui.BtnAtualizar.Visibility='Visible'; $script:Acao='jogos'; $ui.BtnVoltar.Visibility='Collapsed'; $ui.BtnCapa.Visibility='Collapsed'; $ui.BtnTudo.Visibility='Collapsed'; $ui.CaixaJogar.Visibility='Collapsed'; $ui.LinhaModos.Visibility='Collapsed'; $ui.CaixaCor.Visibility='Collapsed'; $ui.BtnOriginal.Visibility='Collapsed'; $ui.CaixaReiniciar.Visibility='Collapsed'
    $ui.ListaFeita.Visibility='Collapsed'; $ui.Vitrine.Visibility='Visible'; $ui.PainelInicio.Visibility='Collapsed'; $ui.PainelTrab.Visibility='Visible'; Animar 'AnimTrab'
}
function Travar([bool]$s) { foreach ($b in 'AbaJogos','AbaEquip','AbaJogo','AbaLimpar','AbaDiscos','AbaDrivers','AbaVirus','BtnDesfazer') { $ui[$b].IsEnabled=(-not $s) }; $ui.BtnParar.Visibility=$(if ($s) {'Visible'} else {'Collapsed'}); $ui.BtnVoltar.Visibility=$(if ($s) {'Collapsed'} else {'Visible'}); $ui.Radar.Visibility=$(if ($s -and $script:Efeitos) {'Visible'} else {'Collapsed'}); if ($s) { if ($script:Efeitos -and -not $script:EmJogo) { $win.FindResource('AnimRadar').Begin($win,$true) } } else { $win.FindResource('AnimRadar').Stop($win) } }
function Comecar($qual,$codigo,$titulo) {
    if ($script:Trab) { return }
    $script:Qual=$qual; $s=$global:Sync; $s.Pct=0; $s.Etapa='Começando'; $s.Resultado=$null; $s.Erro=$null; $s.Reiniciar=$false; $s.Parar=$false
    if ($qual -notin 'atualizar','remover','devolver','aplicarjogo','aplicartela','aplicarvisual','tirarvisual') { $script:Linhas.Clear(); $script:PorId=@{} }
    $script:Titulo=$titulo; $ui.TxtTitulo.Text=$titulo; $ui.Barra.Value=0; $ui.BtnParar.IsEnabled=$true
    $ui.Vitrine.Visibility='Collapsed'; $ui.ListaFeita.Visibility='Visible'
    foreach ($b in 'CaixaReiniciar','BtnAtualizar','BtnOriginal','BtnCapa','BtnTudo','CaixaJogar','BtnAchar','Nota','LinhaModos','CaixaCor') { $ui[$b].Visibility='Collapsed' }
    $ui.PainelInicio.Visibility='Collapsed'; $ui.PainelConfig.Visibility='Collapsed'; $ui.PainelTrab.Visibility='Visible'; $ui.BtnConfig.IsEnabled=$false; Travar $true; Animar 'AnimTrab'; Som 'comeco'
    $script:Trab = Novo-Trabalho "try { `$Sync.Resultado = [string](Com-Trava { $codigo }) } catch { `$Sync.Erro = `$_.Exception.Message; if (`$Sync.Erro -ne 'PARADO') { Registrar `"ERRO: `$(`$_.Exception.Message)`" } }"
}
function Encerrar-Trabalho {
    try { [void]$script:Trab.Ps.EndInvoke($script:Trab.H) } catch { if (-not $global:Sync.Erro) { $global:Sync.Erro=$_.Exception.Message } }
    $script:Trab.Ps.Dispose(); $script:Trab.Rs.Dispose(); $script:Trab=$null; Travar $false; $ui.BtnConfig.IsEnabled=$true
    while ($global:Sync.Msgs.Count) { Receber ($global:Sync.Msgs.Dequeue()) }
    if ($global:Sync.Reiniciar) { $ui.CaixaReiniciar.Visibility='Visible' }
    if ($script:Qual -in 'virus','remover','quarentena') { $ui.BtnAtualizar.Content=$(if ($script:Qual -eq 'quarentena') {'Devolver marcados'} else {'Remover marcados'}); $script:Acao=$(if ($script:Qual -eq 'quarentena') {'devolver'} else {'remover'}) } elseif ($script:Qual -in 'drivers','atualizar') { $ui.BtnAtualizar.Content='Baixar e instalar'; $script:Acao='atualizar' } elseif ($false) {}
    elseif ($script:Qual -eq 'pontos') { $ui.BtnAtualizar.Content='Voltar pra este ponto'; $script:Acao='voltarponto' }
    elseif ($script:Qual -in 'equip','aplicartela') { $ui.BtnAtualizar.Content='Aplicar marcados'; $script:Acao='aplicartela' } elseif ($script:Qual -in 'visual','aplicarvisual','tirarvisual') { Mostrar-Visual; Mostrar-Jogar } elseif ($script:Qual -in 'opcoes','aplicarjogo','voltarjogo') { $ui.BtnOriginal.Content='Reverter'; $ui.BtnAtualizar.Content='Aplicar'; $script:Acao='aplicarjogo'; $ui.BtnCapa.Visibility='Visible'; Mostrar-Jogar; Mostrar-Modos; if (@($script:Linhas | Where-Object { $_.PodeMarcar }).Count) { $ui.BtnTudo.Visibility='Visible' }; if ($global:Sync.TemCopia) { $ui.BtnOriginal.Visibility='Visible' } }
    if ($script:Qual -in 'atualizar','virus','remover','quarentena','pontos','equip','aplicartela','opcoes','aplicarjogo' -and @($script:Linhas | Where-Object { $_.PodeMarcar }).Count) { $ui.BtnAtualizar.Visibility='Visible' }
    if ($global:Sync.Erro) { Som 'alerta' } else { Som 'pronto'; Animar 'AnimFlash' }
    if ($global:Sync.Erro -eq 'PARADO') { $ui.TxtTitulo.Text='Parado'; $ui.TxtEtapa.Text='Você parou no meio. O que já foi feito continua valendo.'; return }
    if ($global:Sync.Erro) { $ui.TxtTitulo.Text='Deu um problema'; $ui.TxtEtapa.Text=$global:Sync.Erro; return }
    $ui.TxtEtapa.Text="$($global:Sync.Resultado)"; $ui.Barra.Value=100
    switch ($script:Qual) {
        'jogo'     { $ui.TxtTitulo.Text='Modo jogo ligado'; $script:JogoLigado=$true }
        'normal'   { $ui.TxtTitulo.Text='Modo jogo desligado'; $script:JogoLigado=$false }
        'limpar'   { $ui.TxtTitulo.Text='Limpeza terminada'; Mostrar-Ultima }
        'varrer'   { $ui.TxtTitulo.Text='Varredura terminada'; $ui.TxtEtapa.Text += ' Dois cliques abre a pasta.' }
        'drivers'  { $ui.TxtTitulo.Text=$(if ($global:Sync.Drivers) {"$($global:Sync.Drivers) driver(s) disponível(is)"} elseif ($global:Sync.Parcial) {'Conferência incompleta'} else {'Nenhum driver novo'}); if ($global:Sync.Drivers) { $ui.BtnAtualizar.Visibility='Visible' } }
        'atualizar'{ $ui.TxtTitulo.Text='Atualização terminada' }
        'pontos'   { $ui.TxtTitulo.Text='Pontos de restauração' }
        'voltarponto' { $ui.TxtTitulo.Text='Voltando' }
        'novoponto' { $ui.TxtTitulo.Text='Ponto criado' }
        'jogos'    { if (@($global:Sync.Jogos).Count) { Mostrar-Vitrine } else { $ui.TxtTitulo.Text='Nenhum jogo encontrado'; $ui.BtnAchar.Visibility='Visible' } }
        'opcoes'   { $ui.TxtTitulo.Text=(Jogo-Atual).Nome }
        { $_ -in 'visual','aplicarvisual','tirarvisual' } { $ui.TxtTitulo.Text="Visual: $((Jogo-Atual).Nome)" }
        'aplicarjogo' { $ui.TxtTitulo.Text=(Jogo-Atual).Nome+' ajustado' }
        'voltarjogo'  { $ui.TxtTitulo.Text=(Jogo-Atual).Nome }
        'equip'    { $ui.TxtTitulo.Text='Este PC'; $ui.BtnVoltar.Visibility='Collapsed'; Mostrar-Nota }
        'aplicartela' { $ui.TxtTitulo.Text='Monitor ajustado'; $ui.BtnVoltar.Visibility='Collapsed' }
        'novaversao'  { $ui.TxtTitulo.Text='Atualização'; if ($global:Sync.Instalar) { Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -File `"$($global:Sync.Instalar)`" -Atualizar"; $win.Close() } }
        'virus'    { $q=@($global:Sync.Virus.Values); $ui.TxtTitulo.Text=$(if (@($q | Where-Object { $_.Estado -eq 'Perigo' }).Count) {'Achei coisa perigosa'} elseif ($q.Count) {'Tem coisa pra conferir'} elseif ("$($global:Sync.Resultado)" -match 'não (terminou|deu)') {'Conferência incompleta'} else {'Nada suspeito'}) }
        'remover'  { $ui.TxtTitulo.Text='Remoção terminada' }
        'quarentena' { $ui.TxtTitulo.Text='Quarentena' }
        'devolver' { $ui.TxtTitulo.Text='Devolução terminada' }
        'desfazer' { $ui.TxtTitulo.Text='Ajustes desfeitos' }
    }
}

$ui.Topo.Add_MouseLeftButtonDown({ param($s,$e) if ($e.ClickCount -eq 2) { $win.WindowState=$(if ("$($win.WindowState)" -eq 'Maximized') {'Normal'} else {'Maximized'}); return }; if ("$($win.WindowState)" -eq 'Normal') { $win.DragMove() } })
$ui.BtnFechar.Add_Click({ $win.Close() })
$ui.BtnMin.Add_Click({ $win.WindowState='Minimized' })
foreach ($p in 'Jogo','Limpar','Discos','Drivers','Virus','Jogos','Equip') { $ui["Aba$p"].Tag=$p; $ui["Aba$p"].Add_Click({ if (-not $script:Trab) { Som 'clique'; if ($this.Tag -eq 'Equip') { $script:Pag='Equip'; Comecar 'equip' 'Ver-Equipamentos' 'Lendo o PC' } else { Abrir-Pagina $this.Tag } } }) }
$ui.BtnGrande.Add_Click({
    if ($script:Pag -eq 'Jogo' -and $script:JogoLigado) { Comecar 'normal' 'Desligar-Turbo' 'Voltando ao normal'; return }
    $g=$Paginas[$script:Pag]; $c=$g.C; if ($script:Pag -eq 'Virus') { $c+=$(if ($ui.ChkFundo.IsChecked) {' $true'} else {' $false'}) }; Comecar $g.Q $c $g.W
})
$ui.BtnVoltar.Add_Click({ Som 'clique'; if ($script:Qual -in 'visual','aplicarvisual','tirarvisual') { Comecar 'opcoes' 'Opcoes-Do-Jogo' (Jogo-Atual).Nome; return }; Abrir-Pagina $script:Pag })
$ui.BtnVisual.Add_Click({ if (-not $script:Trab) { Som 'clique'; Comecar 'visual' 'Ver-Visual' "Visual: $((Jogo-Atual).Nome)" } })
$ui.BtnCorZera.Add_Click({ Som 'clique'; Cor-Do-Estilo (Estilo-Marcado) })
foreach ($k in 'Cor','Contraste','Nitidez','Sombras') { $ui["Sl$k"].Tag=$k; if ($k -eq 'Nitidez') { $ui["Sl$k"].Minimum=0 } elseif ($k -ne 'Cor') { $ui["Sl$k"].Minimum=-50 }; $ui["Sl$k"].Add_ValueChanged({ if ($script:Pondo) { return }; $k="$($this.Tag)"; $script:Cores[$k]=$this.Value/100; $ui["Val$k"].Text="$([int]$this.Value)" }) }
# no visual so vale um estilo por vez
$ui.ListaFeita.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent,[Windows.RoutedEventHandler]{ param($s,$e) if ($script:Qual -notin 'visual','aplicarvisual','tirarvisual') { return }; $x=$e.OriginalSource.DataContext; if (-not $x.Id) { return }; foreach ($l in $script:Linhas) { $l.Marcado=($l.Id -eq $x.Id) }; Cor-Do-Estilo ("$($x.Id)".Split('|')[1]) })
$ui.ListaJogos.AddHandler([Windows.Controls.Primitives.ButtonBase]::ClickEvent,[Windows.RoutedEventHandler]{ param($s,$e) $id="$($e.OriginalSource.Tag)"; if ($id -and -not $script:Trab) { $global:Sync.JogoId=$id; $global:Sync.Modo='rec'; $global:Sync.TemModos=$false; Comecar 'opcoes' 'Opcoes-Do-Jogo' (Jogo-Atual).Nome } })
$ui.BtnJogar.Add_Click({ $a=Como-Abrir (Jogo-Atual); if ($a) { try { Start-Process explorer.exe $a; Gravar "JOGAR: $((Jogo-Atual).Nome)"; $ui.TxtEtapa.Text=$(if ($script:Med.usar) {"Abrindo o jogo. O medidor aparece sozinho; F$($script:Med.tecla-111) liga e desliga."} else {'Abrindo o jogo.'}); $win.WindowState='Minimized' } catch { $ui.TxtEtapa.Text="Não abriu: $($_.Exception.Message)" } } })
$ui.BtnOriginal.Add_Click({ if ($script:Trab) { return }; if ($script:Qual -in 'visual','aplicarvisual','tirarvisual') { Comecar 'tirarvisual' 'Tirar-Visual' 'Desativando o visual' } else { Comecar 'voltarjogo' 'Restaurar-Jogo' 'Voltando como era' } })
$ui.BtnNova.Add_Click({ if (-not $script:Trab) { Comecar 'novaversao' 'Baixar-Atualizacao' 'Atualizando o Destrava' } })
$ui.TxtVersao.Content="versão $script:Versao"
$ui.TxtVersao.Add_Click({ if (-not $script:Trab) { Comecar 'novaversao' 'Baixar-Atualizacao' 'Buscando atualização' } })
$ui.BtnTudo.Add_Click({ $l=@($script:Linhas | Where-Object { $_.PodeMarcar }); $v=[bool]@($l | Where-Object { -not $_.Marcado }).Count; foreach ($x in $l) { $x.Marcado=$v }; Som 'clique' })
$ui.BtnCapa.Add_Click({ if ($script:Trab) { return }; $j=Jogo-Atual; if (-not $j) { return }; $d=New-Object Microsoft.Win32.OpenFileDialog; $d.Title=Tr "Escolhe a capa de $($j.Nome)"; $d.Filter=Tr 'Imagens|*.jpg;*.jpeg;*.png;*.bmp'; if ($d.ShowDialog($win)) { try { Trocar-Capa $j $d.FileName; Mostrar-Vitrine } catch { $ui.TxtEtapa.Text=$_.Exception.Message } } })
function Texto-Efeitos { $ui.BtnEfeitos.Content=$(if ($script:Efeitos) {'Ligados'} else {'Desligados'}) }
$ui.BtnConfig.Add_Click({ if (-not $script:Trab) { Som 'clique'; Abrir-Config } })
$ui.BtnPontos.Add_Click({ Comecar 'pontos' 'Listar-Pontos' 'Lendo os pontos' })
$ui.BtnCriarPonto.Add_Click({ Comecar 'novoponto' 'Novo-Ponto' 'Criando o ponto' })
foreach ($m in $script:NomeModo.Keys) { $ui["Modo$m"].Tag=$m; $ui["Modo$m"].Add_Click({ if ($script:Trab) { return }; $global:Sync.Modo="$($this.Tag)"; Comecar 'opcoes' 'Opcoes-Do-Jogo' (Jogo-Atual).Nome }) }
function Reabrir { Start-Process powershell -WindowStyle Hidden -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$arq`""; $win.Close() }
foreach ($c in $script:Idiomas.Keys) { $ui["Lingua$c"].Tag=$c; $ui["Lingua$c"].IsEnabled=($c -ne (Idioma-Atual)); $ui["Lingua$c"].Add_Click({ try { Set-Content -LiteralPath $script:ArqIdioma -Value $this.Tag; $script:IdiomaAtual=$null; $script:Frases=$null; Mudar-Medidor; Reabrir } catch { Gravar "Idioma: $($_.Exception.Message)" } }) }
foreach ($n in $script:Temas.Keys) { $ui["Tema$n"].Add_Click({ try { Trocar-Tema "$($this.Tag)"; Animar 'AnimFlash' } catch { Gravar "Tema: $($_.Exception.Message)" } }) }
# medidor
function Texto-Medidor { $m=$script:Med; $ui.MedUsar.Content=$(if ($m.usar) {'Ligado'} else {'Desligado'}); $ui.MedCanto.Content=@('Em cima, esquerda','Em cima, direita','Embaixo, esquerda','Embaixo, direita')[$m.canto]; $ui.MedTam.Content=@('Pequeno','Normal','Grande')[$m.tamanho]; $ui.MedTecla.Content="F$($m.tecla-111)"; foreach ($b in 'MedCanto','MedTam','MedTecla') { $ui[$b].Visibility=$(if ($m.usar) {'Visible'} else {'Collapsed'}) } }
function Mudar-Medidor { try { Guardar-Medidor $script:Med } catch { Gravar "Medidor: $($_.Exception.Message)" }; Texto-Medidor; Som 'clique' }
$script:Med=Ler-Medidor; Texto-Medidor
$ui.MedUsar.Add_Click({ $script:Med.usar=1-[int]$script:Med.usar; Mudar-Medidor }); $ui.MedCanto.Add_Click({ $script:Med.canto=($script:Med.canto+1)%4; Mudar-Medidor }); $ui.MedTam.Add_Click({ $script:Med.tamanho=($script:Med.tamanho+1)%3; Mudar-Medidor }); $ui.MedTecla.Add_Click({ $script:Med.tecla=$(if ($script:Med.tecla -ge 121) {117} else {$script:Med.tecla+1}); Mudar-Medidor })
$ui.BtnAchar.Add_Click({ if ($script:Trab) { return }; $d=New-Object Microsoft.Win32.OpenFileDialog; $d.Title=Tr 'Escolhe o programa que abre o jogo'; $d.Filter=Tr 'Jogo|*.exe'; if ($d.ShowDialog($win)) { try { $n=Adicionar-Jogo $d.FileName; Gravar "JOGO adicionado: $n | $($d.FileName)"; Comecar 'jogos' 'Achar-Jogos' "Colocando $n" } catch { $ui.TxtEtapa.Text=$_.Exception.Message } } })
$ui.BtnBuscar.Add_Click({ Comecar 'novaversao' 'Baixar-Atualizacao' 'Buscando atualização' })
$ui.BtnDesfazer2.Add_Click({ $ui.BtnDesfazer.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent)) })
$ui.ChkAuto2.Add_Click({ $ui.ChkAuto.IsChecked=$ui.ChkAuto2.IsChecked; $ui.ChkAuto.RaiseEvent([Windows.RoutedEventArgs]::new([Windows.Controls.Primitives.ButtonBase]::ClickEvent)); $ui.ChkAuto2.IsChecked=$ui.ChkAuto.IsChecked })
$ui.BtnGuardar.Add_Click({ $d=New-Object Microsoft.Win32.SaveFileDialog; $d.FileName='Destrava_backup.zip'; $d.Filter=Tr 'Backup do Destrava|*.zip'; if ($d.ShowDialog($win)) { try { $n=Guardar-Backup $d.FileName; [void](Caixa "Guardado: $n item(ns)." 'Destrava') } catch { [void](Caixa "Não deu pra guardar.`n`n$($_.Exception.Message)" 'Destrava') } } })
$ui.BtnTrazer.Add_Click({ $d=New-Object Microsoft.Win32.OpenFileDialog; $d.Filter=Tr 'Backup do Destrava|*.zip'; if ($d.ShowDialog($win)) { try { $n=Trazer-Backup $d.FileName; Definir-Automatico (Frequencia); Marcar-Frequencia; $script:Efeitos=("$(Get-Content -LiteralPath $script:ArqEfeitos -TotalCount 1 -ErrorAction SilentlyContinue)" -notlike '*0*'); Texto-Efeitos; Acertar-Fundo; [void](Caixa "Pronto: $n item(ns) de volta." 'Destrava') } catch { [void](Caixa "Não deu pra trazer.`n`n$($_.Exception.Message)" 'Destrava') } } })
$ui.BtnCheia.Add_Click({ $win.WindowState=$(if ("$($win.WindowState)" -eq 'Maximized') {'Normal'} else {'Maximized'}) })
$win.Add_SizeChanged({ Tela-Cheia })
$ui.BtnEfeitos.Add_Click({ $script:Efeitos=-not $script:Efeitos; try { Set-Content -LiteralPath $script:ArqEfeitos -Value ([int]$script:Efeitos) } catch {}; Texto-Efeitos; Acertar-Fundo; Som 'clique' })
Texto-Efeitos
$ui.BtnParar.Add_Click({ $global:Sync.Parar=$true; [TurboPC.Disco]::Parar=$true; $ui.BtnParar.IsEnabled=$false; $script:Titulo='Parando' })
$ui.BtnAtualizar.Add_Click({
    if ($script:Acao -eq 'jogos') { Comecar 'jogos' 'Achar-Jogos' 'Procurando jogos'; return }
    $ids=@($script:Linhas | Where-Object { $_.PodeMarcar -and $_.Marcado } | ForEach-Object { $_.Id })
    if (-not $ids.Count) { $ui.TxtEtapa.Text='Marca pelo menos um.'; return }
    if ($script:Acao -eq 'voltarponto') {
        if ($ids.Count -ne 1) { $ui.TxtEtapa.Text='Marca só um ponto.'; return }
        $nm=@($script:Linhas | Where-Object { $_.Id -eq $ids[0] })[0]
        if ((Caixa "Voltar o Windows pra este ponto?`n`n$($nm.Nome)`n$($nm.Detalhe)`n`nO PC reinicia na hora e pode demorar alguns minutos. Salva tudo antes.`n`nFotos, vídeos e documentos não mudam. Programas e drivers instalados depois dessa data saem." 'Ponto de restauração' 'YesNo' 'Warning') -ne 'Yes') { return }
        $global:Sync.Escolha=$ids; Comecar 'voltarponto' 'Voltar-Ponto' 'Voltando pro ponto'; return
    }
    if ($script:Acao -eq 'aplicarvisual') {
        $jv=Jogo-Atual; if ((Visual-SoHistoria $jv) -and -not $global:Sync.VisualLigado -and (Caixa "No $($jv.Nome), o filtro é só pro modo história.`n`nNo online ele pode dar banimento. Antes de entrar no online, desativa ele aqui.`n`nNo iniciador da Rockstar, desliga o BattlEye pra jogar a história com o filtro.`n`nAtivar?" 'Visual do jogo' 'YesNo' 'Warning') -ne 'Yes') { return }
        $global:Sync.VisualVal=$script:Cores; $global:Sync.Escolha=$ids; Comecar 'aplicarvisual' 'Aplicar-Visual' 'Ativando o visual'; return
    }
    if ($script:Acao -eq 'aplicarjogo') { $global:Sync.Escolha=$ids; Comecar 'aplicarjogo' 'Aplicar-Jogo' 'Aplicando'; return }
    if ($script:Acao -eq 'aplicartela') { $global:Sync.Escolha=$ids; Comecar 'aplicartela' 'Aplicar-Tela' 'Ajustando o monitor'; return }
    if ($script:Acao -eq 'devolver') { $global:Sync.Escolha=$ids; Comecar 'devolver' 'Devolver-Quarentena' 'Devolvendo'; return }
    if ($script:Acao -eq 'remover') {
        if ((Caixa "Remover $($ids.Count) item(ns) marcado(s)?`n`nO programa é fechado na hora e fica preso na quarentena. Se for alarme falso, dá pra devolver." 'Remover' 'YesNo' 'Warning') -ne 'Yes') { return }
        $global:Sync.Escolha=$ids; Comecar 'remover' 'Remover-Ameacas' 'Removendo'; return
    }
    if ($script:Acao -ne 'atualizar') { return }
    $script:IdsDriver=$ids; $v=@($script:Linhas | Where-Object { $ids -contains $_.Id -and ($_.Id -eq 'nvidia' -or $global:Sync.Video -contains $_.Id) })
    if ($v.Count) { $ui.AvisoQual.Text="$($v[0].Nome)"; $ui.Aviso.Visibility='Visible'; [void]$ui.AvisoDepois.Focus(); Som 'alerta'; return }
    $global:Sync.DriverOk='outros'; $global:Sync.Escolha=$ids; Comecar 'atualizar' 'Atualizar-Drivers' 'Atualizando os drivers'
})
$ui.AvisoSim.Add_Click({ $ui.Aviso.Visibility='Collapsed'; if ($script:Trab) { return }; Gravar 'Driver de vídeo: a pessoa leu o aviso e mandou atualizar'; $global:Sync.DriverOk='video'; $global:Sync.Escolha=$script:IdsDriver; Comecar 'atualizar' 'Atualizar-Drivers' 'Atualizando os drivers' })
$ui.AvisoNao.Add_Click({ $ui.Aviso.Visibility='Collapsed'; Som 'clique'; $ui.TxtEtapa.Text='Cancelado. Nenhum driver foi trocado.' })
$ui.AvisoDepois.Add_Click({ $ui.Aviso.Visibility='Collapsed'; Som 'clique'; try { Set-Content -LiteralPath $script:ArqDepois -Value (Get-Date -Format 'yyyy-MM-dd') } catch {}; $ui.TxtEtapa.Text='Ficou pra depois. Nenhum driver foi trocado. Quando for uma boa hora, volta aqui em Drivers.' })
$win.Add_PreviewKeyDown({ param($s,$e) if ("$($ui.Aviso.Visibility)" -eq 'Visible' -and "$($e.Key)" -eq 'Escape') { $ui.Aviso.Visibility='Collapsed'; $e.Handled=$true } })
$script:CodDesfazer='$n=Desfazer-Ajustes; $Sync.Reiniciar=[bool]$n; Etapa 100 ""; "$n ajuste(s) de volta ao original."'
$ui.BtnDesfazer.Add_Click({
    if ((Caixa "Voltar todos os ajustes do Windows como eram antes?`n`nArquivos apagados e apps removidos não voltam por aqui." 'Desfazer' 'YesNo' 'Question') -eq 'Yes') {
        Comecar 'desfazer' $script:CodDesfazer 'Desfazendo os ajustes'
    }
})
$ui.BtnUltimo.Add_Click({ Comecar 'virus' 'Ultimo-Resultado' 'Lendo a última procura' })
$ui.BtnQuar.Add_Click({ Comecar 'quarentena' 'Listar-Quarentena' 'Abrindo a quarentena' })
$ui.BtnReiniciar.Add_Click({ $global:Sync.Fim=$true; & "$env:SystemRoot\System32\shutdown.exe" /r /t 0; $win.Close() })
$ui.BtnDepois.Add_Click({ $ui.CaixaReiniciar.Visibility='Collapsed' })
$ui.ChkAuto.IsChecked=[bool](Vigia-Ligado)
$ui.ChkAuto.Add_Click({ try { Definir-Vigia ([bool]$ui.ChkAuto.IsChecked); Gravar "Modo jogo automático: $($ui.ChkAuto.IsChecked)"; if ($ui.ChkAuto.IsChecked) { foreach ($i in 1..20) { if (Get-Process -Name vigia -ErrorAction SilentlyContinue) { break }; Start-Sleep -Milliseconds 400 }; if (-not (Get-Process -Name vigia -ErrorAction SilentlyContinue)) { Definir-Vigia $false; $ui.SubPag.Text='O Windows não deixou o modo automático ligar neste PC. O botão funciona normal.' } } } catch { Gravar "ERRO no modo jogo automático: $($_.Exception.Message)" }; $ui.ChkAuto.IsChecked=[bool](Vigia-Ligado) })
$ui.ListaFeita.Add_MouseDoubleClick({ $x=$ui.ListaFeita.InputHitTest([Windows.Input.Mouse]::GetPosition($ui.ListaFeita)); $c=$(if ($x) { $x.DataContext }); if ($c.Id -and "$($c.Id)" -like '*$Recycle.Bin') { Start-Process explorer.exe 'shell:RecycleBinFolder' } elseif ($c.Id -and "$($c.Id)" -match '^[A-Z]:\\' -and (Test-Path -LiteralPath $c.Id)) { Start-Process explorer.exe $(if (Test-Path -LiteralPath $c.Id -PathType Leaf) {"/select,`"$($c.Id)`""} else {"`"$($c.Id)`""}) } })
function Marcar-Frequencia { $f=Frequencia; $ui.Freq7.IsChecked=($f -eq 7); $ui.Freq30.IsChecked=($f -eq 30); $ui.Freq0.IsChecked=($f -eq 0) }
Marcar-Frequencia; $ui.Freq7.Tag=7; $ui.Freq30.Tag=30; $ui.Freq0.Tag=0
foreach ($b in 'Freq7','Freq30','Freq0') { $ui[$b].Add_Click({
    try { Definir-Automatico ([int]$this.Tag); Gravar "Limpeza automática: $($this.Tag) dias" } catch { Gravar "ERRO na limpeza automática: $($_.Exception.Message)" }
    Marcar-Frequencia
}) }
$win.Add_StateChanged({ $global:Sync.Pausa = ("$($win.WindowState)" -eq 'Minimized'); Acertar-Fundo })
$win.Add_Closing({ param($s,$e)
    if (-not $script:Trab) { return }
    if ($script:Qual -in 'varrer','drivers','virus','jogos','equip' -or ($script:Qual -eq 'atualizar' -and -not $global:Sync.Instalando)) { if ($global:Sync.Parar) { return }; $global:Sync.Parar=$true; [TurboPC.Disco]::Parar=$true; $script:Titulo='Parando' }
    $e.Cancel=$true; if ($global:Sync.Parar -and $script:Qual -in 'varrer','drivers','virus','jogos','equip','atualizar') { $script:Titulo='Parando. Clica no X de novo pra fechar' } else { $script:Titulo='Espera terminar' }
})

$tm = New-Object Windows.Threading.DispatcherTimer
$tm.Interval=[TimeSpan]::FromMilliseconds(70)
$tm.Add_Tick({
    try {
        if (-not $global:Sync.Pausa) {
            $m=$global:Sync.M
            if ($m) {
                foreach ($n in 'Cpu','Ram','Gpu','Vram') { Pintar-Anel $n $m[$n] }
                if (-not [object]::ReferenceEquals($m,$script:MAnt)) {
                    $script:MAnt=$m
                    foreach ($n in 'Ram','Gpu','Vram') { $ui["Sub$n"].Text=$m["${n}Txt"] }
                    $ui.ListaDiscos.Items.Clear(); foreach ($t in $m.Discos) { $q=$t.Split('|'); $u=[double]$q[2]; [void]$ui.ListaDiscos.Items.Add([pscustomobject]@{ N=(Tr $q[0]); M=(Tr $q[1]); P=$u; C=(Tom $(if ($u -ge 90) {'#DE7F76'} elseif ($u -ge 80) {'#DDBE7C'} else {'#8DB5A5'})) }) }
                    $ui.SubCpu.Text=$(if ($m.Cpu -ge 85) {'no limite'} elseif ($m.Cpu -ge 50) {'trabalhando'} else {'tranquilo'})
                    foreach ($par in @('ListaPeso','Top'),@('ListaVram','TopVram')) { $ui[$par[0]].Items.Clear(); foreach ($t in $m[$par[1]]) { $q=$t.Split('|'); [void]$ui[$par[0]].Items.Add([pscustomobject]@{ N=(Tr $q[0]); M=$(if ($q[1] -eq '0 MB') {''} else {Tr $q[1]}) }) } }
                    $semV=("$($m.TopVram)" -like '*informou*'); $ui.TitVram.Visibility=$(if ($semV) {'Collapsed'} else {'Visible'}); $ui.ListaVram.Visibility=$ui.TitVram.Visibility
                    $jg="$(Get-Content -LiteralPath (Join-Path $script:Dados 'jogo_ativo.txt') -TotalCount 1 -ErrorAction SilentlyContinue)".Trim([char]0xFEFF,' ')
                    if ([bool]$jg -ne $script:EmJogo) { $script:EmJogo=[bool]$jg; Acertar-Fundo }
                    if ($global:Sync.Nova -and "$($ui.BtnNova.Visibility)" -ne 'Visible') { $ui.BtnNova.Content="Versão $($global:Sync.Nova) disponível: atualizar"; $ui.BtnNova.Visibility='Visible'; Som 'pronto' }
                    $pior=[Math]::Max([Math]::Max($m.Cpu,$m.Ram),$m.Vram)
                    if ($pior -ge 90) { $ui.TxtStatus.Text='PC no limite'; $ui.Bolinha.Fill=$vermelho } elseif ($pior -ge 75) { $ui.TxtStatus.Text='PC pesado'; $ui.Bolinha.Fill=$amarelo } else { $ui.TxtStatus.Text='PC leve'; $ui.Bolinha.Fill=$verde }
                    if ($jg) { $ui.TxtStatus.Text += ". Jogo aberto: $jg, modo jogo ligado sozinho" }
                }
            }
        }
        while ($global:Sync.Msgs.Count) { Receber ($global:Sync.Msgs.Dequeue()) }
        if ($script:Trab) {
            $ui.Barra.Value += ($global:Sync.Pct-$ui.Barra.Value)*0.2; $ui.TxtTitulo.Text='{0}  {1:N0}%' -f (Tr $script:Titulo),$ui.Barra.Value
            $ui.TxtEtapa.Text = $(if ($script:Qual -eq 'varrer' -and $global:Sync.Pct -gt 4) { '{0:N0} arquivos vistos.  {1}' -f [TurboPC.Disco]::Total,[TurboPC.Disco]::Atual } else { $global:Sync.Etapa })
            $ui.BtnParar.IsEnabled = -not ($global:Sync.Parar -or $global:Sync.Instalando)
            if ($script:Trab.H.IsCompleted) { Encerrar-Trabalho }
        }
    } catch { if (-not $script:JaErrou) { $script:JaErrou=$true; Registrar "ERRO na tela: $($_.Exception.Message) $($_.ScriptStackTrace)" } }
})
if ((Tema-Atual) -ne 'Grafite') { Trocar-Tema (Tema-Atual) } else { $ui.TemaGrafite.IsEnabled=$false }
Abrir-Pagina 'Jogo'
$win.Add_ContentRendered({ Mostrar-Ultima; $tm.Start(); Acertar-Fundo; Gravar 'Destrava aberto.'; if ($JaLimpar) { $ui.AbaLimpar.IsChecked=$true; Abrir-Pagina 'Limpar'; Comecar 'limpar' 'Limpeza-Geral' 'Limpando o PC' } })
[void]$win.ShowDialog()
$tm.Stop(); $global:Sync.Fim=$true
} catch {
    Registrar "ERRO ao abrir: $($_.Exception.ToString()) $($_.ScriptStackTrace)"
    [void](Caixa "Não consegui abrir a tela.`n`n$($_.Exception.Message)`n`nO erro ficou salvo no historico.txt." 'Destrava')
}
[Environment]::Exit(0)
