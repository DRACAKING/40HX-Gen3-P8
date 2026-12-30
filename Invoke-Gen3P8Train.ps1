#requires -Version 5.1
<#
40HX Gen3 trainer - "force P8" method (no cable unplug, no screen blackout).

Why: this CMP 40HX never drops to P8 on its own (stuck at P0, ~42 W idle even
with the monitor off), so the "black screen -> P8 -> -gen3" trick cannot work
here. Instead we temporarily cap the GPU P-state limit at P8 with NVIDIA
Inspector, run the vendor installer's "-gen3 -silent" while the GPU is in P8,
then restore the limit to P0 (default).

Only PCIe link training is touched. No driver, VBIOS or unlock files change.
#>
[CmdletBinding()]
param(
  [switch]$Scheduled,
  [string]$InstallerPath = '',
  [string]$InspectorPath = '',
  [int]$P8WaitSec = 12,
  [int]$InstallerTimeoutSec = 60,
  [int]$GpuWaitSec = 90
)

$ErrorActionPreference = 'Stop'
$TaskName = '40HX Gen3 P8 AutoTrain'
$ExpectedInstallerSha256 = 'e91ff1e33a1a938b45a35cb0fba739884285dc2240a9d6e6d795d500d0aa861e'
$LogDir = Join-Path $env:ProgramData '40HXUnlock'
$LogFile = Join-Path $LogDir 'gen3_p8_train.log'
$StatusFile = Join-Path $LogDir 'gen3_status.txt'
$NvidiaSmi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
$script:Mode = if ($Scheduled) { 'scheduled' } else { 'manual' }
$script:LimitSet = $false
$script:Inspector = $null
$script:NeedRestore = $false

function Write-Log {
  param([string]$Message, [ValidateSet('INFO','OK','WARN','ERROR')][string]$Level = 'INFO')
  $line = '{0} [{1}] [{2}] {3}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss.fff'), $Level, $script:Mode, $Message
  Write-Host $line
  try {
    if (-not (Test-Path -LiteralPath $LogDir)) { New-Item -ItemType Directory -Path $LogDir -Force | Out-Null }
    Add-Content -LiteralPath $LogFile -Value $line -Encoding UTF8 -ErrorAction SilentlyContinue
  } catch { }
}

function Test-IsAdmin {
  try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

function Get-GpuState {
  try {
    $raw = @(& $NvidiaSmi '--query-gpu=pstate,pcie.link.gen.current,pcie.link.gen.max,pcie.link.width.current' '--format=csv,noheader,nounits' 2>$null)
    if ($raw.Count -eq 0 -or [string]::IsNullOrWhiteSpace([string]$raw[0])) { return $null }
    $parts = @(([string]$raw[0]) -split ',' | ForEach-Object { $_.Trim() })
    if ($parts.Count -lt 4) { return $null }
    return [pscustomobject]@{
      PState     = $parts[0]
      GenCurrent = [int]$parts[1]
      GenMax     = [int]$parts[2]
      Width      = [int]$parts[3]
    }
  } catch { return $null }
}

function Resolve-Installer {
  param([string]$Requested)
  $candidates = New-Object System.Collections.Generic.List[string]
  if (-not [string]::IsNullOrWhiteSpace($Requested)) { $candidates.Add($Requested) }
  $candidates.Add((Join-Path $env:ProgramData 'CMP40HXGen3\app\40HXInstaller.exe'))
  $candidates.Add((Join-Path $PSScriptRoot 'payload\gen3\40HXInstaller.exe'))
  foreach ($c in $candidates) {
    if (-not (Test-Path -LiteralPath $c -PathType Leaf)) { continue }
    $hash = (Get-FileHash -LiteralPath $c -Algorithm SHA256).Hash.ToLowerInvariant()
    if ($hash -eq $ExpectedInstallerSha256) { return $c }
    Write-Log "Rejected installer with unexpected SHA256: $c ($hash)" 'WARN'
  }
  return $null
}

function Resolve-Inspector {
  param([string]$Requested)
  $candidates = New-Object System.Collections.Generic.List[string]
  if (-not [string]::IsNullOrWhiteSpace($Requested)) { $candidates.Add($Requested) }
  $candidates.Add((Join-Path $PSScriptRoot 'tools\NVIDIA_Inspector\nvidiaInspector.exe'))
  $candidates.Add((Join-Path $env:ProgramData 'CMP40HXGen3\p8tool\tools\NVIDIA_Inspector\nvidiaInspector.exe'))
  foreach ($c in $candidates) {
    if (Test-Path -LiteralPath $c -PathType Leaf) { return $c }
  }
  return $null
}

function Invoke-Inspector {
  param([string]$Arguments, [int]$TimeoutSec = 15)
  try {
    $p = Start-Process -FilePath $script:Inspector -ArgumentList $Arguments -PassThru -WindowStyle Hidden
    if (-not $p.WaitForExit($TimeoutSec * 1000)) {
      try { $p.Kill() } catch { }
      Write-Log "nvidiaInspector $Arguments timed out and was terminated." 'WARN'
      return $false
    }
    Write-Log ("nvidiaInspector {0} -> exit {1}" -f $Arguments, $p.ExitCode)
    return ($p.ExitCode -eq 0)
  } catch {
    Write-Log ("nvidiaInspector {0} failed: {1}" -f $Arguments, $_.Exception.Message) 'ERROR'
    return $false
  }
}

try {
  if (-not (Test-IsAdmin)) {
    Write-Log 'Administrator rights are required. Double-click the Chinese-named .bat file to trigger UAC.' 'ERROR'
    exit 3
  }
  if (-not (Test-Path -LiteralPath $NvidiaSmi -PathType Leaf)) {
    Write-Log "nvidia-smi.exe not found: $NvidiaSmi" 'ERROR'
    exit 4
  }

  $runStarted = Get-Date
  Write-Log '================ Gen3 P8-force training start ================'

  # Wait for the NVIDIA driver to come up (useful right after logon).
  $state = Get-GpuState
  $waited = 0
  while (-not $state -and $waited -lt $GpuWaitSec) {
    Start-Sleep -Seconds 1
    $waited++
    $state = Get-GpuState
  }
  if (-not $state) {
    Write-Log "GPU not visible through nvidia-smi after $GpuWaitSec s. Nothing was changed." 'ERROR'
    exit 4
  }
  Write-Log ("Initial state: PState={0} PCIe=Gen{1} x{2} max=Gen{3}" -f $state.PState, $state.GenCurrent, $state.Width, $state.GenMax)

  if ($state.GenMax -lt 3) {
    Write-Log 'GPU reports maximum below Gen3 (EFI unlock did not run this boot, or the link was not retrained yet). Aborting.' 'ERROR'
    exit 4
  }

  $installer = Resolve-Installer -Requested $InstallerPath
  if (-not $installer) {
    Write-Log 'No verified 40HXInstaller.exe found (SHA256 mismatch or missing). Refusing to run.' 'ERROR'
    exit 5
  }
  $script:Inspector = Resolve-Inspector -Requested $InspectorPath
  if (-not $script:Inspector) {
    Write-Log 'nvidiaInspector.exe not found under tools\NVIDIA_Inspector. Refusing to run.' 'ERROR'
    exit 5
  }
  Write-Log "Installer: $installer"
  Write-Log "Inspector: $($script:Inspector)"

  $p8Reached = $false
  $installerExit = -1
  $timedOut = $false
  $statusText = ''
  $statusFresh = $false

  try {
    # 1) Temporarily cap the P-state limit at P8.
    $script:NeedRestore = $true
    $null = Invoke-Inspector -Arguments '-setPStateLimit:0,8'
    $script:LimitSet = $true

    # 2) Wait until the GPU actually reports P8.
    $deadline = (Get-Date).AddSeconds($P8WaitSec)
    do {
      Start-Sleep -Milliseconds 300
      $s = Get-GpuState
      if ($s -and $s.PState -eq 'P8') { $p8Reached = $true; break }
    } while ((Get-Date) -lt $deadline)

    if ($p8Reached) {
      Write-Log ("P8 reached: PState={0} PCIe=Gen{1} x{2} max=Gen{3}" -f $s.PState, $s.GenCurrent, $s.Width, $s.GenMax) 'OK'
    } else {
      $s = Get-GpuState
      Write-Log ("GPU did not reach P8 within {0}s (PState={1}). Aborting before the vendor command." -f $P8WaitSec, $(if ($s) { $s.PState } else { '?' })) 'ERROR'
    }

    # 3) Run the vendor Gen3 train command while the GPU is in P8.
    if ($p8Reached) {
      Write-Log 'Running vendor command: 40HXInstaller.exe -gen3 -silent'
      $sw = [Diagnostics.Stopwatch]::StartNew()
      $proc = Start-Process -FilePath $installer -ArgumentList @('-gen3', '-silent') -WorkingDirectory (Split-Path -Parent $installer) -WindowStyle Hidden -PassThru
      if (-not $proc.WaitForExit($InstallerTimeoutSec * 1000)) {
        $timedOut = $true
        try { $proc.Kill() } catch { }
        $installerExit = 124
        Write-Log "Vendor command timed out after $InstallerTimeoutSec s and was terminated." 'ERROR'
      } else {
        $sw.Stop()
        $installerExit = [int]$proc.ExitCode
        Write-Log "Vendor installer exit code: $installerExit; elapsedMs=$($sw.ElapsedMilliseconds)"
      }
      Start-Sleep -Milliseconds 400

      # 4) Fresh vendor status file is the source of truth.
      if (Test-Path -LiteralPath $StatusFile -PathType Leaf) {
        $item = Get-Item -LiteralPath $StatusFile
        if ($item.LastWriteTime -ge $runStarted.AddSeconds(-2)) {
          $statusFresh = $true
          $statusText = (Get-Content -LiteralPath $StatusFile -Raw -ErrorAction SilentlyContinue)
        }
      }
    }
  } finally {
    # 5) Always restore the P-state limit to default (P0 allowed).
    if ($script:NeedRestore -and $script:Inspector) {
      $null = Invoke-Inspector -Arguments '-setPStateLimit:0,0'
      $script:LimitSet = $false
      Start-Sleep -Milliseconds 500
      $after = Get-GpuState
      if ($after) {
        Write-Log ("State after restore: PState={0} PCIe=Gen{1} x{2} max=Gen{3}" -f $after.PState, $after.GenCurrent, $after.Width, $after.GenMax)
      }
    }
  }

  if ($statusFresh) {
    foreach ($ln in ($statusText -split "`r?`n")) {
      $t = $ln.Trim()
      if ($t) { Write-Log ("  vendor: " + $t) }
    }
  }

  if (-not $p8Reached) {
    Write-Log 'RESULT: FAILED_P8 - GPU never reached P8, vendor command was not run.' 'ERROR'
    exit 7
  }

  $sawSuccess = ($statusFresh -and ($statusText -match '(?im)^\s*SUCCESS:'))
  $sawFailed = ($statusFresh -and ($statusText -match '(?im)^\s*FAILED:'))

  if (-not $timedOut -and $installerExit -eq 0 -and $sawSuccess -and -not $sawFailed) {
    Write-Log 'RESULT: SUCCESS - PCIe Gen3 trained. Note: GPU-Z/nvidia-smi may show 1.1 when idle (power saving); check under load or run 解锁状态检查.bat.' 'OK'
    exit 0
  }

  Write-Log 'RESULT: FAILED - see vendor lines above and C:\ProgramData\40HXUnlock\gen3_status.txt.' 'ERROR'
  exit 6
} catch {
  Write-Log "Unexpected error: $($_.Exception.Message)" 'ERROR'
  if ($script:NeedRestore -and $script:Inspector) {
    try {
      $p = Start-Process -FilePath $script:Inspector -ArgumentList '-setPStateLimit:0,0' -PassThru -WindowStyle Hidden
      [void]$p.WaitForExit(10000)
    } catch { }
  }
  exit 99
}
