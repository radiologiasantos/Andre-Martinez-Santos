#Requires -Version 5.1
<#
.SYNOPSIS
    Manutencao segura dos PCs da clinica (limpeza de temporarios, caches e logs antigos).

.DESCRIPTION
    Por padrao roda em MODO SIMULACAO: so lista o que seria apagado e quanto espaco
    seria liberado. Nada e apagado sem o parametro -Executar.

    Nunca toca em pastas ou arquivos dos programas de imagem e laudo
    (OnDemand3D, CBCTHub, Cfaz, iDoc, Radiomemory, exames DICOM etc.).
    Nao desinstala programas e nao altera a inicializacao: so gera relatorios.

.PARAMETER Executar
    Apaga de verdade o que a simulacao listou. Sem ele, nada e apagado.

.PARAMETER SemConfirmacao
    Com -Executar, nao pergunta "Deseja continuar?" (para uso agendado).

.PARAMETER EsvaziarLixeira
    Com -Executar, esvazia tambem a Lixeira. Fica de fora por padrao porque
    um exame apagado por engano pode estar la.

.PARAMETER LimparComponentesWindows
    Roda a limpeza de componentes antigos do Windows Update (DISM
    /StartComponentCleanup, sem /ResetBase). Na simulacao, so analisa.
    Pode demorar de 5 a 30 minutos.

.PARAMETER DiasTemporarios
    Idade minima (em dias) de um arquivo temporario para ser apagado. Padrao: 3.

.PARAMETER DiasLogs
    Idade minima (em dias) de logs, despejos de memoria e relatorios de erro. Padrao: 30.

.PARAMETER PastaRelatorios
    Onde salvar o log e os relatorios. Padrao: pasta "relatorios" ao lado do script.

.EXAMPLE
    .\Manutencao-PC.ps1
    Simulacao: mostra o que seria limpo, sem apagar nada.

.EXAMPLE
    .\Manutencao-PC.ps1 -Executar
    Limpa de verdade (pede confirmacao antes).
#>
[CmdletBinding()]
param(
    [switch]$Executar,
    [switch]$SemConfirmacao,
    [switch]$EsvaziarLixeira,
    [switch]$LimparComponentesWindows,
    [ValidateRange(1, 365)][int]$DiasTemporarios = 3,
    [ValidateRange(7, 3650)][int]$DiasLogs = 30,
    [string]$PastaRelatorios = ''
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Continue'

# ---------------------------------------------------------------------------
# PROTECAO: qualquer caminho que combine com isto NUNCA e apagado.
# Para proteger mais alguma pasta, acrescente uma linha aqui.
# ---------------------------------------------------------------------------
$PalavrasProtegidas = @(
    'OnDemand', 'Cybermed', 'CBCTHub', 'CBCT', 'Cfaz', 'iDoc', 'Radiomemory',
    'Studio ?3', 'iCef', 'CEFBOT', 'DICOM', 'Laudo', 'Exame', 'Paciente',
    'Tomogra', 'Panoram', 'Sirona', 'Sidexis', 'Planmeca', 'Romexis', 'Carestream',
    'Vatech', 'EzDent', 'Ez3D', 'Morita', 'i-Dixel', 'Kodak', 'Gendex', 'Xelis',
    'NNT', 'NewTom', 'Orthanc', 'PACS',
    'Blue ?Sky', 'exocad', 'exoplan', 'DentalCAD', 'Medit', '3Shape', 'Nexo',
    'Sentinel', 'HASP'
)
$ExtensoesProtegidas = @('.dcm', '.dicom', '.ima', '.xfm', '.stl', '.ply', '.obj', '.pdf', '.docx', '.doc', '.jpg', '.jpeg', '.png', '.tif', '.tiff', '.bmp')
# As extensoes acima so sao protegidas FORA das pastas de cache de navegador
# (imagens de exame salvas por engano em Temp nao sao apagadas).

$RegexProtegido = '(?i)(' + ($PalavrasProtegidas -join '|') + ')'

# Processos de imagem/laudo: se algum estiver aberto COM JANELA, as limpezas de Temp
# sao puladas. Componentes em segundo plano (ex.: OD3DIMS) nao contam, porque as pastas
# deles ja estao protegidas pela lista acima.
$RegexProcessosCriticos = '(?i)(OnDemand|Cybermed|CBCTHub|Cfaz|iDoc|Radiomemory|Studio3|iCef|Sidexis|Romexis|EzDent|Ez3D|Xelis|NNT|Medit|exocad|DentalCAD|Blue ?Sky|3Shape|Nexo)'

# ---------------------------------------------------------------------------
# Preparacao: pasta de relatorios e log
# ---------------------------------------------------------------------------
if (-not $PastaRelatorios) {
    $base = $PSScriptRoot
    if (-not $base) { $base = (Get-Location).Path }
    $PastaRelatorios = Join-Path $base 'relatorios'
}
$Carimbo = Get-Date -Format 'yyyy-MM-dd_HHmm'
$NomePC = $env:COMPUTERNAME
$PastaExec = Join-Path $PastaRelatorios ("{0}_{1}" -f $NomePC, $Carimbo)
New-Item -ItemType Directory -Path $PastaExec -Force | Out-Null
$ArquivoLog = Join-Path $PastaExec 'log.txt'

function Write-Log {
    param([string]$Texto, [string]$Cor = 'Gray')
    $linha = "{0}  {1}" -f (Get-Date -Format 'HH:mm:ss'), $Texto
    Write-Host $linha -ForegroundColor $Cor
    Add-Content -Path $ArquivoLog -Value $linha -Encoding UTF8
}

function Format-Tamanho([double]$Bytes) {
    if ($Bytes -ge 1GB) { return ('{0:N2} GB' -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ('{0:N1} MB' -f ($Bytes / 1MB)) }
    return ('{0:N0} KB' -f ($Bytes / 1KB))
}

function Test-Admin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Test-Protegido {
    param([string]$Caminho, [bool]$ChecarExtensao = $true)
    if ($Caminho -match $RegexProtegido) { return $true }
    if ($ChecarExtensao) {
        $ext = [IO.Path]::GetExtension($Caminho).ToLowerInvariant()
        if ($ExtensoesProtegidas -contains $ext) { return $true }
    }
    return $false
}

# Lista arquivos de uma pasta sem seguir atalhos de pasta (junctions/symlinks)
# e sem entrar em pastas protegidas.
function Get-ArquivosCandidatos {
    param([string]$Raiz, [datetime]$Limite, [string]$Filtro = '*', [bool]$ChecarExtensao = $true)
    $saida = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    if (-not (Test-Path -LiteralPath $Raiz)) { return $saida }
    # A raiz e uma pasta fixa do sistema (Temp, cache...). So o caminho ABAIXO dela e
    # comparado com a lista de protecao, para que um usuario chamado "Laudos" nao
    # bloqueie a limpeza do proprio Temp.
    $Raiz = $Raiz.TrimEnd([char]'\', [char]'/')
    $infoRaiz = New-Object System.IO.DirectoryInfo $Raiz
    if ($infoRaiz.Attributes -band [IO.FileAttributes]::ReparsePoint) { return $saida }
    $pilha = New-Object System.Collections.Generic.Stack[System.IO.DirectoryInfo]
    $pilha.Push($infoRaiz)
    while ($pilha.Count -gt 0) {
        $dir = $pilha.Pop()
        try { $filhos = $dir.GetFileSystemInfos() } catch { continue }
        foreach ($f in $filhos) {
            if ($f.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($f -is [System.IO.DirectoryInfo]) {
                if (-not (Test-Protegido $f.FullName.Substring($Raiz.Length) $false)) { $pilha.Push($f) }
            }
            elseif ($f.LastWriteTime -lt $Limite -and $f.Name -like $Filtro) {
                if (-not (Test-Protegido $f.FullName.Substring($Raiz.Length) $ChecarExtensao)) { $saida.Add($f) }
            }
        }
    }
    return $saida
}

# Resultado por categoria
$Resumo = New-Object System.Collections.Generic.List[object]
# Lista de cada arquivo que seria (ou foi) apagado, para conferencia antes do -Executar
$ArquivoLista = Join-Path $PastaExec 'arquivos-a-apagar.csv'
Set-Content -Path $ArquivoLista -Value 'Categoria;Arquivo;TamanhoKB;ModificadoEm' -Encoding UTF8

function Invoke-Categoria {
    param(
        [string]$Nome,
        [string[]]$Pastas,
        [int]$Dias,
        [string]$Filtro = '*',
        [bool]$ChecarExtensao = $true
    )
    $limite = (Get-Date).AddDays(-$Dias)
    $arquivos = New-Object System.Collections.Generic.List[System.IO.FileInfo]
    foreach ($p in $Pastas) {
        foreach ($a in (Get-ArquivosCandidatos -Raiz $p -Limite $limite -Filtro $Filtro -ChecarExtensao $ChecarExtensao)) { $arquivos.Add($a) }
    }
    $total = 0.0
    $linhas = New-Object System.Collections.Generic.List[string]
    foreach ($a in $arquivos) {
        $total += $a.Length
        $linhas.Add(('{0};"{1}";{2};{3}' -f $Nome, $a.FullName, [math]::Round($a.Length / 1KB, 1), $a.LastWriteTime.ToString('yyyy-MM-dd HH:mm')))
    }
    if ($linhas.Count -gt 0) { Add-Content -Path $ArquivoLista -Value $linhas -Encoding UTF8 }

    $apagados = 0; $liberado = 0.0; $falhas = 0
    if ($Executar) {
        foreach ($a in $arquivos) {
            try {
                $tam = $a.Length
                if ($a.IsReadOnly) { $a.IsReadOnly = $false }
                $a.Delete()
                $apagados++; $liberado += $tam
            } catch { $falhas++ }   # arquivo em uso: fica para a proxima vez
        }
        Write-Log ("[{0}] apagados {1} de {2} arquivos, liberado {3} ({4} em uso/ignorados)" -f $Nome, $apagados, $arquivos.Count, (Format-Tamanho $liberado), $falhas) 'Green'
    }
    else {
        Write-Log ("[{0}] {1} arquivos, {2} seriam liberados" -f $Nome, $arquivos.Count, (Format-Tamanho $total)) 'Cyan'
    }
    $Resumo.Add([pscustomobject]@{
        Categoria       = $Nome
        Arquivos        = $arquivos.Count
        TamanhoMB       = [math]::Round($total / 1MB, 1)
        ApagadosArquivos = $apagados
        LiberadoMB      = [math]::Round($liberado / 1MB, 1)
        EmUso           = $falhas
    })
}

# ---------------------------------------------------------------------------
# Inicio
# ---------------------------------------------------------------------------
$Admin = Test-Admin
$Modo = if ($Executar) { 'EXECUCAO (apaga de verdade)' } else { 'SIMULACAO (nao apaga nada)' }
Write-Log '=================================================================' 'White'
Write-Log ("Manutencao do PC {0} - modo {1}" -f $NomePC, $Modo) 'White'
Write-Log ("Administrador: {0}   Relatorios em: {1}" -f $Admin, $PastaExec) 'White'
Write-Log '=================================================================' 'White'
if (-not $Admin) {
    Write-Log 'Aviso: sem permissao de administrador. Pastas do Windows e de outros usuarios serao puladas. Rode como administrador para a limpeza completa.' 'Yellow'
}

if ($Executar -and -not $SemConfirmacao) {
    Write-Host ''
    Write-Host 'ATENCAO: o modo EXECUCAO vai apagar os arquivos temporarios listados.' -ForegroundColor Yellow
    Write-Host 'Programas de imagem e laudo e pastas de exames estao protegidos.' -ForegroundColor Yellow
    $resp = Read-Host 'Digite SIM para continuar'
    if ($resp -ne 'SIM') { Write-Log 'Cancelado pelo usuario.' 'Yellow'; return }
}

# Espaco livre antes
$Disco = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" -ErrorAction SilentlyContinue
$LivreAntes = if ($Disco) { [double]$Disco.FreeSpace } else { 0 }
if ($Disco) {
    Write-Log ("Disco {0}: {1} livres de {2}" -f $env:SystemDrive, (Format-Tamanho $Disco.FreeSpace), (Format-Tamanho $Disco.Size))
}

# Programas criticos abertos?
$Criticos = @(Get-Process -ErrorAction SilentlyContinue | Where-Object {
    $_.MainWindowHandle -ne [IntPtr]::Zero -and
    ($_.ProcessName -match $RegexProcessosCriticos -or ($_.Path -and $_.Path -match $RegexProcessosCriticos))
})
$PularTemp = $false
if ($Criticos.Count -gt 0) {
    $nomes = ($Criticos | Select-Object -ExpandProperty ProcessName -Unique) -join ', '
    Write-Log ("Programas de imagem/laudo abertos: {0}. As limpezas de Temp serao puladas por seguranca. Feche-os e rode de novo." -f $nomes) 'Yellow'
    $PularTemp = $true
}
if ($PularTemp) {
    $Resumo.Add([pscustomobject]@{ Categoria = 'Temporarios (PULADO: programa de imagem/laudo aberto)'; Arquivos = 0; TamanhoMB = 0; ApagadosArquivos = 0; LiberadoMB = 0; EmUso = 0 })
}

# Perfis de usuario
$Perfis = @(Get-ChildItem -Path (Join-Path $env:SystemDrive 'Users') -Directory -Force -ErrorAction SilentlyContinue |
    Where-Object { $_.Name -notin @('Public', 'Default', 'Default User', 'All Users') -and -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) })
if (-not $Admin) { $Perfis = @($Perfis | Where-Object { $_.FullName -eq $env:USERPROFILE }) }

Write-Log ''
Write-Log '--- Limpeza ---' 'White'

# 1) Temporarios dos usuarios e do Windows
if (-not $PularTemp) {
    $tempUsuarios = @($Perfis | ForEach-Object { Join-Path $_.FullName 'AppData\Local\Temp' })
    Invoke-Categoria -Nome 'Temporarios dos usuarios' -Pastas $tempUsuarios -Dias $DiasTemporarios
    if ($Admin) {
        Invoke-Categoria -Nome 'Temporarios do Windows' -Pastas @((Join-Path $env:windir 'Temp')) -Dias $DiasTemporarios
    }
}

# 2) Cache de navegadores (so cache; favoritos, senhas e historico nao sao tocados)
$cacheNav = New-Object System.Collections.Generic.List[string]
foreach ($perfil in $Perfis) {
    $local = Join-Path $perfil.FullName 'AppData\Local'
    foreach ($nav in @('Google\Chrome\User Data', 'Microsoft\Edge\User Data', 'BraveSoftware\Brave-Browser\User Data')) {
        $ud = Join-Path $local $nav
        if (Test-Path -LiteralPath $ud) {
            Get-ChildItem -LiteralPath $ud -Directory -Force -ErrorAction SilentlyContinue |
                Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' } | ForEach-Object {
                    foreach ($c in @('Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage')) { $cacheNav.Add((Join-Path $_.FullName $c)) }
                }
        }
    }
    $ff = Join-Path $local 'Mozilla\Firefox\Profiles'
    if (Test-Path -LiteralPath $ff) {
        Get-ChildItem -LiteralPath $ff -Directory -Force -ErrorAction SilentlyContinue | ForEach-Object { $cacheNav.Add((Join-Path $_.FullName 'cache2')) }
    }
}
# Cache de navegador: arquivos sem extensao util; nao precisa checar extensao.
Invoke-Categoria -Nome 'Cache de navegadores' -Pastas $cacheNav.ToArray() -Dias 1 -ChecarExtensao $false

if ($Admin) {
    # 3) Downloads antigos do Windows Update (ja instalados)
    Invoke-Categoria -Nome 'Downloads do Windows Update' -Pastas @((Join-Path $env:windir 'SoftwareDistribution\Download')) -Dias 10 -ChecarExtensao $false

    # 4) Logs, despejos de memoria e relatorios de erro antigos
    Invoke-Categoria -Nome 'Logs antigos do Windows' -Pastas @(
        (Join-Path $env:windir 'Logs\CBS'), (Join-Path $env:windir 'Logs\DISM'),
        (Join-Path $env:windir 'Logs\MoSetup'), (Join-Path $env:windir 'Panther')
    ) -Dias $DiasLogs -ChecarExtensao $false
    Invoke-Categoria -Nome 'Despejos de memoria (crash)' -Pastas @(
        (Join-Path $env:windir 'Minidump'), (Join-Path $env:windir 'LiveKernelReports')
    ) -Dias $DiasLogs -ChecarExtensao $false
    Invoke-Categoria -Nome 'Relatorios de erro do Windows' -Pastas @(
        (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportArchive'),
        (Join-Path $env:ProgramData 'Microsoft\Windows\WER\ReportQueue')
    ) -Dias $DiasLogs -ChecarExtensao $false
    Invoke-Categoria -Nome 'Otimizacao de entrega (cache)' -Pastas @(
        (Join-Path $env:windir 'ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache')
    ) -Dias 3 -ChecarExtensao $false
}

# Relatorios de erro por usuario e cache de miniaturas antigas
$werUsuarios = @($Perfis | ForEach-Object { Join-Path $_.FullName 'AppData\Local\Microsoft\Windows\WER' })
Invoke-Categoria -Nome 'Relatorios de erro dos usuarios' -Pastas $werUsuarios -Dias $DiasLogs -ChecarExtensao $false
$crashUsuarios = @($Perfis | ForEach-Object { Join-Path $_.FullName 'AppData\Local\CrashDumps' })
Invoke-Categoria -Nome 'Despejos de memoria dos usuarios' -Pastas $crashUsuarios -Dias $DiasLogs -ChecarExtensao $false

# 5) Lixeira
try {
    $shell = New-Object -ComObject Shell.Application
    $lixeira = $shell.Namespace(10)
    $tamLixeira = 0.0; $qtdLixeira = 0
    foreach ($item in @($lixeira.Items())) { $qtdLixeira++ }
    # O tamanho que o Windows informa para pastas na Lixeira vem incompleto:
    # soma os arquivos reais de $Recycle.Bin (todos os usuarios, se administrador).
    Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' -ErrorAction SilentlyContinue | ForEach-Object {
        $rb = Join-Path ($_.DeviceID + '\') '$Recycle.Bin'
        Get-ChildItem -LiteralPath $rb -Recurse -Force -File -ErrorAction SilentlyContinue | ForEach-Object { $tamLixeira += $_.Length }
    }
    if ($Executar -and $EsvaziarLixeira) {
        Clear-RecycleBin -Force -ErrorAction SilentlyContinue
        Write-Log ("[Lixeira] esvaziada: {0} itens, {1}" -f $qtdLixeira, (Format-Tamanho $tamLixeira)) 'Green'
        $lib = $tamLixeira
    } else {
        $dica = if ($EsvaziarLixeira) { '' } else { ' (so esvazia com -Executar -EsvaziarLixeira; confira antes se nao ha exame la)' }
        Write-Log ("[Lixeira] {0} itens, {1}{2}" -f $qtdLixeira, (Format-Tamanho $tamLixeira), $dica) 'Cyan'
        $lib = 0
    }
    # A Lixeira so entra no total "daria para liberar" se -EsvaziarLixeira foi pedido.
    $tamConta = if ($EsvaziarLixeira) { $tamLixeira } else { 0 }
    $Resumo.Add([pscustomobject]@{ Categoria = 'Lixeira (usuario atual, so com -EsvaziarLixeira)'; Arquivos = $qtdLixeira; TamanhoMB = [math]::Round($tamConta / 1MB, 1); ApagadosArquivos = 0; LiberadoMB = [math]::Round($lib / 1MB, 1); EmUso = 0 })
} catch {
    Write-Log '[Lixeira] nao foi possivel ler a Lixeira.' 'Yellow'
}

# 6) Componentes antigos do Windows Update (DISM)
if ($LimparComponentesWindows) {
    if (-not $Admin) {
        Write-Log '[Componentes do Windows] precisa de administrador; pulado.' 'Yellow'
    } elseif ($Executar) {
        Write-Log '[Componentes do Windows] limpando (DISM /StartComponentCleanup). Pode demorar...' 'White'
        $saidaDism = & dism.exe /Online /Cleanup-Image /StartComponentCleanup /NoRestart 2>&1
        $saidaDism | Out-File (Join-Path $PastaExec 'dism.txt') -Encoding UTF8
        Write-Log ("[Componentes do Windows] concluido (codigo {0}). Detalhes em dism.txt" -f $LASTEXITCODE) 'Green'
    } else {
        Write-Log '[Componentes do Windows] analisando (DISM /AnalyzeComponentStore). Pode demorar...' 'White'
        $saidaDism = & dism.exe /Online /Cleanup-Image /AnalyzeComponentStore 2>&1
        $saidaDism | Out-File (Join-Path $PastaExec 'dism-analise.txt') -Encoding UTF8
        $rec = $saidaDism | Where-Object { $_ -match 'Recommended|Recomendad|Reclaimable|recuper' }
        foreach ($l in $rec) { Write-Log ("[Componentes do Windows] {0}" -f $l.ToString().Trim()) 'Cyan' }
    }
}

# ---------------------------------------------------------------------------
# Relatorios (somente leitura)
# ---------------------------------------------------------------------------
Write-Log ''
Write-Log '--- Relatorios (nada e alterado) ---' 'White'

# Programas de inicializacao
# Itens desativados no Gerenciador de Tarefas ficam marcados em StartupApproved
# (primeiro byte impar = desativado).
$desativados = @{}
foreach ($raizReg in @('HKCU:', 'HKLM:')) {
    foreach ($sub in @('Run', 'Run32', 'StartupFolder')) {
        $chave = "$raizReg\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\$sub"
        $props = Get-ItemProperty -Path $chave -ErrorAction SilentlyContinue
        if (-not $props) { continue }
        foreach ($pr in $props.PSObject.Properties) {
            if ($pr.Name -like 'PS*') { continue }
            $v = $pr.Value
            if ($v -is [byte[]] -and $v.Length -gt 0 -and ($v[0] % 2) -eq 1) { $desativados[$pr.Name.ToLowerInvariant()] = $true }
        }
    }
}
$inicio = New-Object System.Collections.Generic.List[object]
Get-CimInstance Win32_StartupCommand -ErrorAction SilentlyContinue | ForEach-Object {
    $nomeItem = [string]$_.Name
    $arqItem = ''
    # So atalhos da pasta Inicializar (.lnk) sao procurados pelo nome do arquivo.
    if ([string]$_.Command -match '([^\\/"]+\.lnk)"?$') { $arqItem = $Matches[1] }
    $off = $desativados.ContainsKey($nomeItem.ToLowerInvariant()) -or $desativados.ContainsKey(($nomeItem + '.lnk').ToLowerInvariant()) -or ($arqItem -and $desativados.ContainsKey($arqItem.ToLowerInvariant()))
    $inicio.Add([pscustomobject]@{
        Nome     = $nomeItem
        Ativo    = -not $off
        Comando  = $_.Command
        Origem   = $_.Location
        Usuario  = $_.User
        Critico  = [bool](("{0} {1}" -f $_.Name, $_.Command) -match $RegexProtegido)
    })
}
$inicio | Sort-Object @{Expression = 'Ativo'; Descending = $true }, Critico, Nome | Export-Csv (Join-Path $PastaExec 'inicializacao.csv') -NoTypeInformation -Encoding UTF8 -Delimiter ';'
Write-Log ("Inicializacao: {0} itens, {1} ativos ({2} ligados a imagem/laudo). Lista em inicializacao.csv" -f $inicio.Count, @($inicio | Where-Object Ativo).Count, @($inicio | Where-Object Critico).Count)

# Programas instalados (para avaliar o que e inutil; nada e desinstalado)
$chaves = @(
    'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
    'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
)
$instalados = @(Get-ItemProperty -Path $chaves -ErrorAction SilentlyContinue |
    Where-Object { $_.PSObject.Properties['DisplayName'] -and $_.DisplayName -and -not ($_.PSObject.Properties['SystemComponent'] -and $_.SystemComponent -eq 1) } |
    ForEach-Object {
        $p = $_.PSObject.Properties
        [pscustomobject]@{
            Programa     = $_.DisplayName
            Versao       = if ($p['DisplayVersion']) { $_.DisplayVersion } else { '' }
            Fabricante   = if ($p['Publisher']) { $_.Publisher } else { '' }
            InstaladoEm  = if ($p['InstallDate']) { $_.InstallDate } else { '' }
            TamanhoMB    = if ($p['EstimatedSize'] -and $_.EstimatedSize) { [math]::Round($_.EstimatedSize / 1024, 1) } else { '' }
            Critico      = [bool](("{0} {1}" -f $_.DisplayName, $(if ($p['Publisher']) { $_.Publisher } else { '' })) -match $RegexProtegido)
        }
    } | Sort-Object Programa -Unique)
$instalados | Export-Csv (Join-Path $PastaExec 'programas-instalados.csv') -NoTypeInformation -Encoding UTF8 -Delimiter ';'
Write-Log ("Programas instalados: {0}. Lista em programas-instalados.csv (coluna Critico = imagem/laudo, nao remover)" -f $instalados.Count)

# Resumo do PC
try {
    $os = Get-CimInstance Win32_OperatingSystem
    $cs = Get-CimInstance Win32_ComputerSystem
    $cpu = Get-CimInstance Win32_Processor | Select-Object -First 1
    $discos = Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object { "{0} {1} livres de {2}" -f $_.DeviceID, (Format-Tamanho $_.FreeSpace), (Format-Tamanho $_.Size) }
    $uptime = (Get-Date) - $os.LastBootUpTime
    @(
        "PC: $NomePC"
        "Windows: $($os.Caption) $($os.Version)"
        "Processador: $($cpu.Name)"
        ("Memoria: {0}" -f (Format-Tamanho $cs.TotalPhysicalMemory))
        ("Ligado ha: {0:N0} dias" -f $uptime.TotalDays)
        "Discos: $($discos -join ' | ')"
    ) | Out-File (Join-Path $PastaExec 'resumo-pc.txt') -Encoding UTF8
    if ($uptime.TotalDays -gt 7) { Write-Log ("Dica: o PC esta ligado ha {0:N0} dias sem reiniciar. Reiniciar ajuda a concluir atualizacoes." -f $uptime.TotalDays) 'Yellow' }
} catch {}

# ---------------------------------------------------------------------------
# Fim
# ---------------------------------------------------------------------------
$Resumo | Export-Csv (Join-Path $PastaExec 'resumo-limpeza.csv') -NoTypeInformation -Encoding UTF8 -Delimiter ';'
$totalMB = ($Resumo | Measure-Object TamanhoMB -Sum).Sum
$libMB = ($Resumo | Measure-Object LiberadoMB -Sum).Sum
Write-Log ''
Write-Log '=================================================================' 'White'
if ($Executar) {
    $DiscoDepois = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$($env:SystemDrive)'" -ErrorAction SilentlyContinue
    $ganho = if ($DiscoDepois) { [double]$DiscoDepois.FreeSpace - $LivreAntes } else { 0 }
    Write-Log ("Concluido. Liberado {0} (espaco livre aumentou {1})." -f (Format-Tamanho ($libMB * 1MB)), (Format-Tamanho ([math]::Max(0, $ganho)))) 'Green'
} else {
    Write-Log ("Simulacao concluida. Daria para liberar cerca de {0}. Nada foi apagado." -f (Format-Tamanho ($totalMB * 1MB))) 'Green'
    Write-Log 'Para limpar de verdade: rode Executar-Limpeza.bat (ou .\Manutencao-PC.ps1 -Executar).' 'Green'
}
Write-Log ("Relatorios salvos em: {0}" -f $PastaExec) 'White'
Write-Log '=================================================================' 'White'
