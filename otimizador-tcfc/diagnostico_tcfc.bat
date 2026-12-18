<# : -- parte .bat (o Windows le so ate o "exit /b"; o resto e PowerShell) --
@echo off
REM Duplo clique para rodar 10 min. Para 20 min: diagnostico_tcfc.bat 20
set "MIN=%~1"
if "%MIN%"=="" set "MIN=10"
set "ARQ=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText($env:ARQ))) -Minutos %MIN%"
pause
exit /b
#>
# Diagnostico de desempenho do PC durante o uso da tomografia (TCFC)
# Roda em Windows PowerShell 5.1+. Nao precisa de administrador.
# Uso: execute RODAR_DIAGNOSTICO.bat, abra a tomografia e trabalhe normalmente
#      (abrir exame, reconstruir, girar 3D, gerar parassagitais) ate o tempo acabar.

param(
    [int]$Minutos = 10,
    [int]$Intervalo = 2
)

$ErrorActionPreference = 'SilentlyContinue'
$stamp  = Get-Date -Format 'yyyyMMdd_HHmm'
$saida  = Join-Path ([Environment]::GetFolderPath('Desktop')) "DiagnosticoTCFC_$($env:COMPUTERNAME)_$stamp"
New-Item -ItemType Directory -Path $saida -Force | Out-Null
$csv     = Join-Path $saida 'amostras.csv'
$resumo  = Join-Path $saida 'RESUMO.txt'

function Linha($t) { Add-Content -Path $resumo -Value $t; Write-Host $t }

# ---------------------------------------------------------------- hardware
$cs   = Get-CimInstance Win32_ComputerSystem
$cpu  = Get-CimInstance Win32_Processor | Select-Object -First 1
$os   = Get-CimInstance Win32_OperatingSystem
$pent = @(Get-CimInstance Win32_PhysicalMemory)
$gpus = @(Get-CimInstance Win32_VideoController)
$discosF = @(Get-PhysicalDisk)
$discosL = @(Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3')
$plano = (powercfg /getactivescheme) -join ' '
$nvsmi = Get-Command nvidia-smi -ErrorAction SilentlyContinue
if (-not $nvsmi -and (Test-Path 'C:\Windows\System32\nvidia-smi.exe')) { $nvsmi = 'C:\Windows\System32\nvidia-smi.exe' }
$nucleos = [int]$cs.NumberOfLogicalProcessors
$ramTotalGB = [math]::Round($cs.TotalPhysicalMemory / 1GB, 1)

Linha "=== DIAGNOSTICO TCFC - $($env:COMPUTERNAME) - $(Get-Date -Format 'dd/MM/yyyy HH:mm') ==="
Linha ""
Linha "--- HARDWARE ---"
Linha "Windows : $($os.Caption) build $($os.BuildNumber)"
Linha "CPU     : $($cpu.Name.Trim())  ($($cpu.NumberOfCores) nucleos / $nucleos threads, max $($cpu.MaxClockSpeed) MHz)"
Linha "RAM     : $ramTotalGB GB em $($pent.Count) pente(s)"
foreach ($p in $pent) {
    Linha ("          - {0} GB  {1} MHz  slot {2}" -f [math]::Round($p.Capacity/1GB,0), $p.ConfiguredClockSpeed, $p.DeviceLocator)
}
foreach ($g in $gpus) {
    Linha "Video   : $($g.Name)  (driver $($g.DriverVersion), $($g.CurrentHorizontalResolution)x$($g.CurrentVerticalResolution))"
}
if ($nvsmi) {
    $nvInfo = & $nvsmi --query-gpu=name,memory.total,driver_version --format=csv,noheader
    Linha "NVIDIA  : $nvInfo"
}
foreach ($d in $discosF) {
    Linha ("Disco   : {0}  tipo {1}  barramento {2}  {3} GB" -f $d.FriendlyName, $d.MediaType, $d.BusType, [math]::Round($d.Size/1GB,0))
}
foreach ($l in $discosL) {
    $livre = [math]::Round($l.FreeSpace/1GB,1); $tot = [math]::Round($l.Size/1GB,1)
    Linha ("Unidade : {0}  {1} GB livres de {2} GB ({3}%)" -f $l.DeviceID, $livre, $tot, [math]::Round(100*$l.FreeSpace/$l.Size,0))
}
Linha "Energia : $plano"
Linha ""

# ---------------------------------------------------------------- coleta
$fim = (Get-Date).AddMinutes($Minutos)
$amostras = New-Object System.Collections.Generic.List[object]
$procs = @{}   # nome -> @{CpuMax; CpuSoma; N; MemMaxMB}

Write-Host ""
Write-Host ">>> Coletando por $Minutos minutos (a cada $Intervalo s). ABRA A TOMOGRAFIA E TRABALHE NORMALMENTE." -ForegroundColor Yellow
Write-Host ">>> Para parar antes, feche esta janela (o que ja foi coletado fica salvo em $saida)." -ForegroundColor Yellow
Write-Host ""

while ((Get-Date) -lt $fim) {
    $t0 = Get-Date

    $cpuTot = (Get-CimInstance Win32_PerfFormattedData_PerfOS_Processor -Filter "Name='_Total'").PercentProcessorTime
    $osNow  = Get-CimInstance Win32_OperatingSystem
    $ramUso = [math]::Round(100 * (1 - $osNow.FreePhysicalMemory / $osNow.TotalVisibleMemorySize), 1)
    $mem    = Get-CimInstance Win32_PerfFormattedData_PerfOS_Memory
    $disco  = Get-CimInstance Win32_PerfFormattedData_PerfDisk_PhysicalDisk -Filter "Name='_Total'"
    $discoOcup = [math]::Max(0, 100 - [double]$disco.PercentIdleTime)
    $lerMB  = [math]::Round($disco.DiskReadBytesPersec / 1MB, 1)
    $gravMB = [math]::Round($disco.DiskWriteBytesPersec / 1MB, 1)
    $fila   = $disco.CurrentDiskQueueLength

    $gpuUso = ''; $gpuMemMB = ''; $gpuTemp = ''
    if ($nvsmi) {
        $nv = (& $nvsmi --query-gpu=utilization.gpu,memory.used,temperature.gpu --format=csv,noheader,nounits | Select-Object -First 1) -split ',\s*'
        $gpuUso = [double]$nv[0]; $gpuMemMB = [double]$nv[1]; $gpuTemp = [double]$nv[2]
    } else {
        $eng = Get-CimInstance Win32_PerfFormattedData_GPUPerformanceCounters_GPUEngine | Where-Object { $_.Name -like '*engtype_3D*' }
        if ($eng) { $gpuUso = [math]::Min(100, ($eng | Measure-Object UtilizationPercentage -Sum).Sum) }
    }

    $pp = Get-CimInstance Win32_PerfFormattedData_PerfProc_Process |
          Where-Object { $_.Name -ne '_Total' -and $_.Name -ne 'Idle' }
    $top = $pp | Sort-Object PercentProcessorTime -Descending | Select-Object -First 5
    $topTxt = ($top | ForEach-Object { '{0}={1}%' -f ($_.Name -replace '#\d+$',''), [math]::Round($_.PercentProcessorTime / $nucleos, 0) }) -join '; '
    foreach ($p in @($pp | Sort-Object WorkingSetPrivate -Descending | Select-Object -First 10) + @($top)) {
        $n = $p.Name -replace '#\d+$',''
        $c = [math]::Round($p.PercentProcessorTime / $nucleos, 1)
        $m = [math]::Round($p.WorkingSetPrivate / 1MB, 0)
        if (-not $procs.ContainsKey($n)) { $procs[$n] = @{CpuMax=0; CpuSoma=0; N=0; MemMaxMB=0} }
        $e = $procs[$n]
        if ($c -gt $e.CpuMax) { $e.CpuMax = $c }
        $e.CpuSoma += $c; $e.N++
        if ($m -gt $e.MemMaxMB) { $e.MemMaxMB = $m }
    }

    $a = [pscustomobject]@{
        Hora        = $t0.ToString('HH:mm:ss')
        CPU         = [double]$cpuTot
        RAM         = $ramUso
        PagFaultsS  = [double]$mem.PageReadsPersec
        DiscoOcup   = [math]::Round($discoOcup,1)
        LeituraMBs  = $lerMB
        GravacaoMBs = $gravMB
        FilaDisco   = [double]$fila
        GPU         = $gpuUso
        GPUMemMB    = $gpuMemMB
        GPUTemp     = $gpuTemp
        TopCPU      = $topTxt
    }
    $amostras.Add($a)
    $a | Export-Csv -Path $csv -Append -NoTypeInformation -Encoding UTF8 -Delimiter ';'
    Write-Host ("{0}  CPU {1,3}%  RAM {2,3}%  Disco {3,3}%  Ler {4,6} MB/s  GPU {5,3}  | {6}" -f $a.Hora, $a.CPU, $a.RAM, $a.DiscoOcup, $a.LeituraMBs, $a.GPU, $topTxt)

    $dorme = $Intervalo - ((Get-Date) - $t0).TotalSeconds
    if ($dorme -gt 0) { Start-Sleep -Milliseconds ([int]($dorme * 1000)) }
}

# ---------------------------------------------------------------- resumo
function Est($campo) {
    $v = @($amostras | ForEach-Object { $_.$campo } | Where-Object { $_ -ne '' -and $_ -ne $null } | ForEach-Object { [double]$_ })
    if ($v.Count -eq 0) { return $null }
    $o = $v | Sort-Object
    [pscustomobject]@{
        Media = [math]::Round(($v | Measure-Object -Average).Average, 1)
        P95   = $o[[math]::Min($o.Count-1, [math]::Floor($o.Count*0.95))]
        Max   = $o[-1]
        AcimaDe90 = [math]::Round(100 * @($v | Where-Object { $_ -ge 90 }).Count / $v.Count, 0)
    }
}

Linha "--- USO DURANTE A COLETA ($($amostras.Count) amostras) ---"
$cpuE = Est 'CPU'; $ramE = Est 'RAM'; $dskE = Est 'DiscoOcup'; $lerE = Est 'LeituraMBs'; $gpuE = Est 'GPU'; $filaE = Est 'FilaDisco'; $pfE = Est 'PagFaultsS'
Linha ("CPU      media {0}%  p95 {1}%  max {2}%  (tempo >=90%: {3}%)" -f $cpuE.Media, $cpuE.P95, $cpuE.Max, $cpuE.AcimaDe90)
Linha ("RAM      media {0}%  p95 {1}%  max {2}%" -f $ramE.Media, $ramE.P95, $ramE.Max)
Linha ("Disco    ocupado media {0}%  p95 {1}%  max {2}%  | leitura max {3} MB/s | fila max {4}" -f $dskE.Media, $dskE.P95, $dskE.Max, $lerE.Max, $filaE.Max)
Linha ("Paginacao (leituras do arquivo de paginacao/s) media {0}  max {1}" -f $pfE.Media, $pfE.Max)
if ($gpuE) { Linha ("GPU      media {0}%  p95 {1}%  max {2}%" -f $gpuE.Media, $gpuE.P95, $gpuE.Max) }
$gm = Est 'GPUMemMB'; if ($gm) { Linha ("GPU mem  max {0} MB" -f $gm.Max) }
$gt = Est 'GPUTemp';  if ($gt) { Linha ("GPU temp max {0} C" -f $gt.Max) }
Linha ""

Linha "--- PROGRAMAS QUE MAIS PESARAM ---"
$procs.GetEnumerator() |
    Sort-Object { $_.Value.CpuMax + $_.Value.MemMaxMB / 100 } -Descending |
    Select-Object -First 15 |
    ForEach-Object {
        Linha ("{0,-35} CPU max {1,5}%  media {2,5}%  RAM max {3,6} MB" -f $_.Key, $_.Value.CpuMax, [math]::Round($_.Value.CpuSoma / [math]::Max(1,$_.Value.N),1), $_.Value.MemMaxMB)
    }
Linha ""

Linha "--- PISTAS AUTOMATICAS ---"
$pistas = @()
if ($cpuE.AcimaDe90 -ge 20) { $pistas += "CPU ficou no limite em $($cpuE.AcimaDe90)% do tempo: processador e gargalo (ou algum programa em segundo plano esta roubando CPU - veja a lista acima)." }
if ($ramE.P95 -ge 85 -or $pfE.Max -ge 200) { $pistas += "RAM quase cheia / paginacao alta: falta memoria para o volume da tomografia. Mais RAM ou fechar programas ajuda direto." }
if ($dskE.P95 -ge 80 -or $filaE.Max -ge 4) { $pistas += "Disco saturado: abrir/carregar exame esta esperando o disco." }
if ($discosF | Where-Object { $_.MediaType -eq 'HDD' }) { $pistas += "Ha disco HDD (mecanico). Exames e o programa da tomografia devem ficar em SSD (de preferencia NVMe)." }
if ($discosL | Where-Object { $_.FreeSpace / $_.Size -lt 0.15 }) { $pistas += "Alguma unidade tem menos de 15% livre: libere espaco (deixa o disco e o Windows lentos)." }
if ($plano -notmatch 'Alto desempenho|High performance|Desempenho m|Ultimate|Maximo') { $pistas += "Plano de energia nao e 'Alto desempenho': o processador pode estar sendo limitado." }
if ($pent.Count -eq 1) { $pistas += "So 1 pente de RAM: memoria em canal simples (menos banda). Dois pentes iguais costumam render mais." }
if ($gpus | Where-Object { $_.Name -match 'Intel|Microsoft Basic' } ) {
    if (-not ($gpus | Where-Object { $_.Name -match 'NVIDIA|AMD|Radeon|GeForce|Quadro|RTX' })) { $pistas += "Sem placa de video dedicada: a renderizacao 3D/MPR roda no video integrado." }
}
if ($gpuE -and $gpuE.P95 -ge 90) { $pistas += "GPU no limite: a placa de video e gargalo na reconstrucao/3D." }
if ($gt -and $gt.Max -ge 85) { $pistas += "GPU esquentando (>= 85 C): limpeza/ventilacao." }
if ($pistas.Count -eq 0) { $pistas += "Nenhum gargalo obvio nas medidas. Mande os arquivos para analise detalhada." }
$pistas | ForEach-Object { Linha "* $_" }
Linha ""
Linha "Arquivos salvos em: $saida"
Linha "Envie RESUMO.txt e amostras.csv para o Claude."

Write-Host ""
Write-Host "Pronto. Pasta: $saida" -ForegroundColor Green
Start-Process explorer.exe $saida
