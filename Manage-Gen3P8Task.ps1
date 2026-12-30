#requires -Version 5.1
<#
Register / remove / query the logon task "40HX Gen3 P8 AutoTrain".

install : copy this tool to C:\ProgramData\CMP40HXGen3\p8tool and register a
          per-user logon task (highest privileges, interactive session) that
          runs Invoke-Gen3P8Train.ps1 -Scheduled 40 s after logon.
remove  : unregister the task and delete the ProgramData copy.
status  : print task state, last run time/result and last log lines.
#>
[CmdletBinding()]
param(
  [ValidateSet('install','remove','status')]
  [string]$Action = 'status'
)

$ErrorActionPreference = 'Stop'
$TaskName = '40HX Gen3 P8 AutoTrain'
$DestDir = Join-Path $env:ProgramData 'CMP40HXGen3\p8tool'
$LogFile = Join-Path $env:ProgramData '40HXUnlock\gen3_p8_train.log'
$Delay = 'PT40S'

function Test-IsAdmin {
  try {
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $principal = New-Object Security.Principal.WindowsPrincipal($identity)
    return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  } catch { return $false }
}

switch ($Action) {
  'install' {
    if (-not (Test-IsAdmin)) { Write-Host '[X] 需要管理员权限（请双击 .bat 提权）。' -ForegroundColor Red; exit 3 }
    $user = "$env:USERDOMAIN\$env:USERNAME"

    # Copy a stable copy of the tool to ProgramData so the task survives moving/deleting this folder.
    if (-not (Test-Path -LiteralPath $DestDir)) { New-Item -ItemType Directory -Path $DestDir -Force | Out-Null }
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'Invoke-Gen3P8Train.ps1') -Destination $DestDir -Force
    $srcTools = Join-Path $PSScriptRoot 'tools'
    if (Test-Path -LiteralPath $srcTools) {
      Copy-Item -LiteralPath $srcTools -Destination $DestDir -Recurse -Force
    }
    $ps1 = Join-Path $DestDir 'Invoke-Gen3P8Train.ps1'

    $taskAction = New-ScheduledTaskAction -Execute "$env:SystemRoot\System32\WindowsPowerShell\v1.0\powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$ps1`" -Scheduled"
    $trigger = New-ScheduledTaskTrigger -AtLogOn -User $user
    $trigger.Delay = $Delay
    $principal = New-ScheduledTaskPrincipal -UserId $user -LogonType Interactive -RunLevel Highest
    $settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3)

    Register-ScheduledTask -TaskName $TaskName -Action $taskAction -Trigger $trigger -Principal $principal -Settings $settings -Force | Out-Null

    $t = Get-ScheduledTask -TaskName $TaskName
    Write-Host ('[OK] 已注册登录自启任务: ' + $TaskName) -ForegroundColor Green
    Write-Host ('     用户: ' + $user + '  权限: 最高  触发: 登录后 40 秒')
    Write-Host ('     稳定副本: ' + $ps1)
    Write-Host ('     状态: ' + $t.State)
    Write-Host '提示: 原有系统任务 "40HX PCIe Gen3 Bring-up" 未被修改；本任务在它之后运行并覆盖结果。'
    exit 0
  }
  'remove' {
    if (-not (Test-IsAdmin)) { Write-Host '[X] 需要管理员权限（请双击 .bat 提权）。' -ForegroundColor Red; exit 3 }
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if ($t) {
      Unregister-ScheduledTask -TaskName $TaskName -Confirm:$false
      Write-Host ('[OK] 已移除任务: ' + $TaskName) -ForegroundColor Green
    } else {
      Write-Host '[i] 任务不存在，无需移除。'
    }
    if (Test-Path -LiteralPath $DestDir) {
      Remove-Item -LiteralPath $DestDir -Recurse -Force -ErrorAction SilentlyContinue
      Write-Host ('[OK] 已删除稳定副本: ' + $DestDir)
    }
    exit 0
  }
  'status' {
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    if (-not $t) {
      Write-Host '[i] 未注册登录自启任务 (40HX Gen3 P8 AutoTrain)。' -ForegroundColor Yellow
    } else {
      $i = $t | Get-ScheduledTaskInfo
      Write-Host ('任务: ' + $t.TaskName + '  状态: ' + $t.State)
      Write-Host ('上次运行: ' + $i.LastRunTime + '  结果: ' + $i.LastTaskResult)
      Write-Host ('下次运行: ' + $i.NextRunTime)
      Write-Host ('动作: ' + $t.Actions[0].Execute + ' ' + $t.Actions[0].Arguments)
    }
    Write-Host ''
    Write-Host ('GPU: ' + (& "$env:SystemRoot\System32\nvidia-smi.exe" --query-gpu=pstate,pcie.link.gen.current,pcie.link.gen.max --format=csv,noheader))
    if (Test-Path -LiteralPath $LogFile) {
      Write-Host ''
      Write-Host '--- 最近训练日志 ---'
      Get-Content -LiteralPath $LogFile -Tail 15 -Encoding UTF8
    }
    exit 0
  }
}
