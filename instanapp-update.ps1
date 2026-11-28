<#
.SYNOPSIS
    instanapp-update.ps1 - Gestor de actualizaciones para apps instaladas (Windows)
    Complemento para instanapp, no modifica el original

.DESCRIPTION
    Escanea apps instaladas, verifica actualizaciones vía GitHub Releases / URL custom,
    y actualiza descargando y reemplazando en %LOCALAPPDATA%\Programs con acceso directo en Start Menu.

.NOTES
    Requiere: PowerShell 5.1+ / PowerShell 7+
    Ejecutar como usuario normal (no Admin) para instalar en %LOCALAPPDATA%
#>

#Requires -Version 5.1

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# ============================================================
# CONFIGURACIÓN (rutas Windows)
# ============================================================
$script:InstallRoot   = Join-Path $env:LOCALAPPDATA 'Programs'
$script:StartMenuPath = Join-Path $env:APPDATA 'Microsoft\Windows\Start Menu\Programs'
$script:RegistryDir   = Join-Path $env:LOCALAPPDATA 'instanapp'
$script:RegistryFile  = Join-Path $script:RegistryDir 'instanapp_registry.json'

# Colores para consola
$script:Colors = @{
    Red     = [ConsoleColor]::Red
    Green   = [ConsoleColor]::Green
    Yellow  = [ConsoleColor]::Yellow
    Blue    = [ConsoleColor]::Cyan
    Cyan    = [ConsoleColor]::Cyan
    Gray    = [ConsoleColor]::DarkGray
    Reset   = [ConsoleColor]::White
}

# ============================================================
# UTILIDADES
# ============================================================
function Write-Log {
    param([string]$Level, [string]$Message, [ConsoleColor]$Color = 'White')
    $orig = $Host.UI.RawUI.ForegroundColor
    $Host.UI.RawUI.ForegroundColor = $Color
    Write-Host "[$Level] $Message"
    $Host.UI.RawUI.ForegroundColor = $orig
}
function Log-Info  { Write-Log 'INFO'  $args[0] 'Cyan' }
function Log-Ok    { Write-Log 'OK'    $args[0] 'Green' }
function Log-Warn  { Write-Log 'AVISO' $args[0] 'Yellow' }
function Log-Error { Write-Log 'ERROR' $args[0] 'Red' }
function Log-Step  { Write-Log '==>'   $args[0] 'Blue' }

function Ensure-Registry {
    if (-not (Test-Path $script:RegistryDir)) {
        New-Item -ItemType Directory -Path $script:RegistryDir -Force | Out-Null
    }
    if (-not (Test-Path $script:RegistryFile)) {
        '{"apps":{}}' | Out-File -FilePath $script:RegistryFile -Encoding utf8
    }
}

function Read-Registry {
    Ensure-Registry
    Get-Content $script:RegistryFile -Raw | ConvertFrom-Json -Depth 10
}

function Write-Registry {
    param([object]$Registry)
    $Registry | ConvertTo-Json -Depth 10 | Out-File -FilePath $script:RegistryFile -Encoding utf8
}

function Get-AppEntry {
    param([string]$Name)
    $reg = Read-Registry
    return $reg.apps.$Name
}

function Set-AppEntry {
    param([string]$Name, [hashtable]$Patch)
    $reg = Read-Registry
    if (-not $reg.apps) { $reg.apps = @{} }
    $entry = @{}
    if ($reg.apps.$Name) { $entry = $reg.apps.$Name }
    $entry.Name = $Name
    $entry.UpdatedAt = Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'
    foreach ($k in $Patch.Keys) { $entry.$k = $Patch[$k] }
    $reg.apps.$Name = $entry
    Write-Registry $reg
}

function Remove-AppEntry {
    param([string]$Name)
    $reg = Read-Registry
    $reg.apps.Remove($Name)
    Write-Registry $reg
}

function List-Apps {
    $reg = Read-Registry
    if ($reg.apps) {
        $reg.apps.GetEnumerator() | ForEach-Object {
            $e = $_.Value
            [pscustomobject]@{
                Name           = $_.Key
                Version        = $e.Version ?? '?'
                Strategy       = $e.UpdateStrategy ?? 'none'
                SourceUrl      = $e.SourceUrl ?? ''
                Repo           = $e.Repo ?? ''
                InstallPath    = $e.InstallPath ?? ''
            }
        }
    }
}

# ============================================================
# ESTRATEGIAS DE ACTUALIZACIÓN (Windows)
# ============================================================

function Check-GitHubReleases {
    param([string]$Repo, [string]$CurrentVersion)
    $api = "https://api.github.com/repos/$Repo/releases/latest"
    try {
        $resp = Invoke-RestMethod -Uri $api -Headers @{ Accept = 'application/vnd.github.v3+json' } -ErrorAction Stop
        $latest = ($resp.tag_name ?? $resp.name) -replace '^v',''
        if (-not $latest -or $latest -eq $CurrentVersion) { return $null }

        # Buscar asset Windows (.zip, .exe, .msi, .AppImage no aplica)
        $asset = $resp.assets | Where-Object { $_.browser_download_url -match '\.(zip|exe|msi)$' } | Select-Object -First 1
        if (-not $asset) { return $null }

        return @{ Version = $latest; Url = $asset.browser_download_url }
    }
    catch {
        return $null
    }
}

function Check-CustomUrl {
    param([string]$Url, [string]$CurrentVersion)
    try {
        $resp = Invoke-WebRequest -Uri $Url -Method Head -ErrorAction Stop
        $lastMod = $resp.Headers['Last-Modified']
        $etag    = $resp.Headers['ETag']
        # Si no tenemos versión previa guardada como timestamp, no podemos comparar bien
        # Devolvemos info remota para que el usuario decida
        return @{ Version = 'remote'; LastModified = $lastMod; ETag = $etag; Url = $Url }
    }
    catch {
        return $null
    }
}

function Check-AppUpdate {
    param([string]$Name, [pscustomobject]$Entry)
    $strategy = $Entry.UpdateStrategy ?? 'none'
    $version  = $Entry.Version ?? 'unknown'
    $url      = $Entry.SourceUrl ?? ''
    $repo     = $Entry.Repo ?? ''

    switch ($strategy) {
        'github_releases' {
            if ($repo) { return Check-GitHubReleases -Repo $repo -CurrentVersion $version }
        }
        'custom_url' {
            if ($url) { return Check-CustomUrl -Url $url -CurrentVersion $version }
        }
        'appimage' {
            # En Windows no aplica AppImage nativamente
            Log-Warn "$Name: estrategia 'appimage' no soportada en Windows"
        }
        default { }
    }
    return $null
}

# ============================================================
# INSTALACIÓN / ACTUALIZACIÓN EN WINDOWS
# ============================================================

function Expand-ArchiveSafe {
    param([string]$ArchivePath, [string]$DestinationPath)
    $ext = [IO.Path]::GetExtension($ArchivePath).ToLower()
    try {
        if ($ext -eq '.zip') {
            Expand-Archive -Path $ArchivePath -DestinationPath $DestinationPath -Force
        }
        elseif ($ext -match '^\.tar') {
            tar -xf $ArchivePath -C $DestinationPath
        }
        elseif ($ext -eq '.gz' -or $ext -eq '.tgz') {
            tar -xzf $ArchivePath -C $DestinationPath
        }
        elseif ($ext -eq '.xz' -or $ext -eq '.txz') {
            tar -xJf $ArchivePath -C $DestinationPath
        }
        elseif ($ext -eq '.bz2' -or $ext -eq '.tbz2') {
            tar -xjf $ArchivePath -C $DestinationPath
        }
        else {
            # Intentar con tar genérico
            tar -xf $ArchivePath -C $DestinationPath
        }
        return $true
    }
    catch {
        Log-Error "Error extrayendo $ArchivePath: $_"
        return $false
    }
}

function Find-MainExecutable {
    param([string]$AppDir, [string]$AppName)
    $base = $AppName.ToLower().Split('-')[0]
    $candidates = Get-ChildItem -Path $AppDir -Recurse -File -Depth 3 |
        Where-Object { $_.Extension -in '.exe', '.bat', '.cmd' -and $_.Name -notmatch '\.so' } |
        Sort-Object {
            $n = $_.BaseName.ToLower()
            if ($n -like "*$base*") { 0 } else { 1 }
        }, { -$_.Length } # preferir el que coincida con nombre base y sea más grande

    if ($candidates.Count -eq 0) { return $null }
    return $candidates[0].FullName
}

function Find-Icon {
    param([string]$AppDir, [string]$AppName)
    $base = $AppName.ToLower().Split('-')[0]
    $icons = Get-ChildItem -Path $AppDir -Recurse -File -Depth 3 |
        Where-Object { $_.Extension -in '.ico', '.png', '.svg' -and
            ($_.Name -match 'icon|logo' -or $_.Name -like "*$base*") } |
        Sort-Object -Property Length -Descending
    if ($icons.Count -gt 0) { return $icons[0].FullName }
    return $null
}

function Create-Shortcut {
    param([string]$Name, [string]$ExePath, [string]$IconPath)
    $lnkPath = Join-Path $script:StartMenuPath "$Name.lnk"
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($lnkPath)
    $shortcut.TargetPath = $ExePath
    $shortcut.WorkingDirectory = Split-Path $ExePath -Parent
    if ($IconPath) { $shortcut.IconLocation = $IconPath }
    $shortcut.Save()
    return $lnkPath
}

function Update-App {
    param([string]$Name, [pscustomobject]$Entry, [string]$DownloadUrl, [string]$NewVersion)
    Log-Step "Actualizando $Name ($($Entry.Version) → $NewVersion)..."

    # Descargar a temp
    $tmpArchive = [IO.Path]::GetTempFileName() + [IO.Path]::GetExtension($DownloadUrl)
    if ($tmpArchive -notmatch '\.(zip|exe|msi|tar|gz|xz|bz2)$') { $tmpArchive += '.zip' }

    Log-Info "Descargando $DownloadUrl..."
    try {
        Invoke-WebRequest -Uri $DownloadUrl -OutFile $tmpArchive -ErrorAction Stop
    }
    catch {
        Log-Error "Fallo descarga: $_"
        Remove-Item -ErrorAction SilentlyContinue $tmpArchive
        return $false
    }

    # Directorio destino
    $destDir = Join-Path $script:InstallRoot $Name
    if (Test-Path $destDir) {
        Log-Info "Eliminando versión anterior..."
        Remove-Item -Recurse -Force $destDir -ErrorAction SilentlyContinue
    }
    New-Item -ItemType Directory -Path $destDir -Force | Out-Null

    # Extraer
    Log-Info "Extrayendo a $destDir..."
    $tmpExtract = [IO.Path]::Combine($env:TEMP, "instanapp_$Name")
    if (Test-Path $tmpExtract) { Remove-Item -Recurse -Force $tmpExtract }
    New-Item -ItemType Directory -Path $tmpExtract | Out-Null

    if (-not (Expand-ArchiveSafe -ArchivePath $tmpArchive -DestinationPath $tmpExtract)) {
        Remove-Item -ErrorAction SilentlyContinue $tmpArchive
        return $false
    }
    Remove-Item -ErrorAction SilentlyContinue $tmpArchive

    # Mover contenido (si hay una sola carpeta raíz, usarla; si no, todo)
    $items = Get-ChildItem $tmpExtract
    if ($items.Count -eq 1 -and $items[0].PSIsContainer) {
        Move-Item $items[0].FullName/* $destDir -Force
    }
    else {
        Move-Item $tmpExtract/* $destDir -Force
    }
    Remove-Item -Recurse -Force $tmpExtract -ErrorAction SilentlyContinue

    # Buscar ejecutable e icono
    $exe = Find-MainExecutable -AppDir $destDir -AppName $Name
    if (-not $exe) {
        Log-Error "No se encontró ejecutable en $destDir"
        return $false
    }
    $icon = Find-Icon -AppDir $destDir -AppName $Name

    # Crear acceso directo
    Create-Shortcut -Name $Name -ExePath $exe -IconPath $icon
    Log-Ok "Acceso directo creado en Start Menu"

    # Actualizar registro
    Set-AppEntry -Name $Name -Patch @{
        Version     = $NewVersion
        InstallPath = $destDir
        Executable  = $exe
    }
    Log-Ok "$Name actualizado a $NewVersion en $destDir"
    return $true
}

# ============================================================
# COMANDOS PRINCIPALES
# ============================================================

function Cmd-Check {
    Log-Step "Escaneando actualizaciones disponibles..."
    Write-Host
    $apps = List-Apps
    if (-not $apps) { Log-Warn "No hay apps registradas"; return }

    $table = @()
    $any = $false
    foreach ($app in $apps) {
        $update = Check-AppUpdate -Name $app.Name -Entry $app
        if ($update) {
            $table += [pscustomobject]@{
                App       = $app.Name
                Current   = $app.Version
                New       = $update.Version
                Strategy  = $app.Strategy
                Status    = '✓ Disponible'
            }
            $any = $true
        }
        else {
            $table += [pscustomobject]@{
                App       = $app.Name
                Current   = $app.Version
                New       = '?'
                Strategy  = $app.Strategy
                Status    = '⚠ Sin info'
            }
        }
    }
    $table | Format-Table -AutoSize
    Write-Host
    if ($any) { Log-Info "Ejecuta '.\instanapp-update.ps1 -UpdateAll' para actualizar todo" }
    else { Log-Ok "Todo al día" }
}

function Cmd-UpdateAll {
    Log-Step "Actualizando todas las apps disponibles..."
    $apps = List-Apps
    $updated = 0
    foreach ($app in $apps) {
        $update = Check-AppUpdate -Name $app.Name -Entry $app
        if (-not $update -or -not $update.Url) { continue }
        if (Update-App -Name $app.Name -Entry $app -DownloadUrl $update.Url -NewVersion $update.Version) {
            $updated++
        }
    }
    Log-Ok "Actualizadas $updated apps"
}

function Cmd-UpdateOne {
    param([string]$Name)
    $app = Get-AppEntry $Name
    if (-not $app) { Log-Error "App '$Name' no registrada"; return }
    $update = Check-AppUpdate -Name $Name -Entry $app
    if (-not $update -or -not $update.Url) { Log-Warn "$Name: sin actualización disponible"; return }
    Update-App -Name $Name -Entry $app -DownloadUrl $update.Url -NewVersion $update.Version
}

function Cmd-AddMetadata {
    param([string]$Name, [string]$Strategy, [string]$Version = 'unknown', [string]$SourceUrl = '', [string]$Repo = '')
    if (-not $Name -or -not $Strategy) {
        Log-Error "Uso: -Metadata <nombre> <estrategia> [version] [url] [repo]"
        Log-Info "Estrategias: github_releases, custom_url, none"
        return
    }
    Set-AppEntry -Name $Name -Patch @{
        UpdateStrategy = $Strategy
        Version        = $Version
        SourceUrl      = $SourceUrl
        Repo           = $Repo
    }
    Log-Ok "Metadatos guardados para $Name (estrategia: $Strategy)"
}

function Cmd-RegisterExisting {
    Log-Step "Registrando apps existentes en $script:InstallRoot..."
    if (-not (Test-Path $script:InstallRoot)) {
        Log-Warn "Directorio $script:InstallRoot no existe";
        return
    }
    Get-ChildItem $script:InstallRoot -Directory | ForEach-Object {
        $name = $_.Name
        if (Get-AppEntry $name) { return } # ya registrada
        $strategy = 'none'
        # Detectar si hay .exe principal
        $exe = Find-MainExecutable -AppDir $_.FullName -AppName $name
        if ($exe) { $strategy = 'custom_url' } # fallback genérico
        Set-AppEntry -Name $name -Patch @{
            Version      = 'unknown'
            UpdateStrategy = $strategy
            InstallPath  = $_.FullName
            Executable   = $exe
        }
        Log-Info "Registrada: $name ($strategy)"
    }
}

function Cmd-List {
    $apps = List-Apps
    if ($apps) { $apps | Format-Table -AutoSize }
    else { Log-Warn "Registro vacío" }
}

# ============================================================
# MAIN
# ============================================================
param(
    [Parameter(Mandatory=$true, Position=0)]
    [ValidateSet('Check','UpdateAll','Update','Metadata','Register','List','Help')]
    [string]$Command,

    [string[]]$Args
)

switch ($Command) {
    'Check'       { Cmd-Check }
    'UpdateAll'   { Cmd-UpdateAll }
    'Update'      { if ($Args.Count -ge 1) { Cmd-UpdateOne $Args[0] } else { Log-Error "Falta nombre de app"; exit 1 } }
    'Metadata'    { if ($Args.Count -ge 2) { Cmd-AddMetadata $Args[0] $Args[1] $Args[2] $Args[3] $Args[4] } else { Log-Error "Uso: Metadata <nombre> <estrategia> [version] [url] [repo]"; exit 1 } }
    'Register'    { Cmd-RegisterExisting }
    'List'        { Cmd-List }
    'Help'        { Show-Help }
}

function Show-Help {
    @"
instanapp-update.ps1 - Gestor de actualizaciones (Windows)

Uso: .\instanapp-update.ps1 <Comando> [Argumentos]

Comandos:
  Check              Escanear y mostrar apps actualizables
  UpdateAll          Actualizar todas las apps disponibles
  Update <app>       Actualizar una app específica
  Metadata <nombre> <estrategia> [version] [url] [repo]
                     Añadir/actualizar metadatos de actualización
                     Estrategias: github_releases, custom_url, none
  Register           Registrar apps existentes en %LOCALAPPDATA%\Programs
  List               Listar apps registradas con metadatos
  Help               Esta ayuda

Ejemplos:
  .\instanapp-update.ps1 Check
  .\instanapp-update.ps1 UpdateAll
  .\instanapp-update.ps1 Update Postman
  .\instanapp-update.ps1 Metadata Postman github_releases 10.24.0 "" postmanlabs/postman-app-support
  .\instanapp-update.ps1 Register
"@
}