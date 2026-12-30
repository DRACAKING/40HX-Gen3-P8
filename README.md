#解决40HX解锁视频接口后重启掉Pcie1.0的问题，直接运行《一键训练Gen3-P8法.bat》等待四十秒左右验证是否回到Pcie3.0
# 40HX Gen3「强制 P8」训练工具（不拔线、不黑屏）

针对本机：CMP 40HX（解锁为 ASUS RTX 2070，1F07，官方驱动 617.42，显示器接 40HX）。
解决「重启后 PCIe 掉回 Gen1、登录任务报 0x56」的问题。

## 为什么不用「黑屏法」

截图里的黑屏法依赖「关屏 → 显卡自己进 P8 → 训 Gen3」。本机实测行不通：

- 这张 40HX 待机永远停在 **P0**（1470/7000 MHz，约 42 W，利用率 0–1%），这是 CMP 矿卡常见的「不进空闲 P 状态」问题；
- 用 `SC_MONITORPOWER` 关屏 25 秒，`Display Active` 已变 Disabled，但 P 状态仍是 **P0**；
- 关屏状态下直接跑 `40HXInstaller.exe -gen3` 仍然 `0x56 (NV_ERR_NOT_SUPPORTED)`。

所以缺的不是「黑屏」，而是**让 GPU 真正进 P8**。

## 本工具的做法（实测约 3 秒，不黑屏、不拔线）

1. `nvidiaInspector.exe -setPStateLimit:0,8`：临时把 GPU 的 P 状态上限压到 P8 → 约 0.4 秒后 `nvidia-smi` 报 `P8`（645/405 MHz，约 21 W）；
2. 立刻跑官方 `40HXInstaller.exe -gen3 -silent` → `SUCCESS: 1/1 CMP 40HX GPU(s) trained to PCIe Gen3 (8.0 GT/s)`；
3. 无论成功失败，`finally` 里执行 `nvidiaInspector.exe -setPStateLimit:0,0` 恢复默认（P0），并核对回到 P0。

不改驱动、不改 VBIOS、不改 EFI/解锁配置；原有的系统任务 `40HX PCIe Gen3 Bring-up` 也不动。

### 本机实测结果

- 训练日志：`P8 reached` → `Vendor installer exit code: 0` → `SUCCESS` → `State after restore: PState=P0`；
- 带宽实测（CUDA 锁页内存）：**H2D 12.39 GB/s / D2H 13.16 GB/s**（Gen3 x16 水平；Gen2 约 6、Gen1 约 3.5）；
- 注意：空闲时 GPU-Z / `nvidia-smi` 可能显示 `@ x16 1.1`（链路省电降速），**这是正常现象**，以 `-gen3-status`、带宽实测或负载下的读数为准。

## 文件

| 文件 | 用途 |
|---|---|
| `一键训练Gen3-P8法.bat` | 立即训练一次（双击，弹 UAC，约 3 秒，无黑屏） |
| `一键设置Gen3登录自启-P8法.bat` | 注册当前用户登录自启任务 `40HX Gen3 P8 AutoTrain`（登录后 40 秒自动训练一次），并复制稳定副本到 `C:\ProgramData\CMP40HXGen3\p8tool` |
| `一键移除Gen3登录自启-P8法.bat` | 移除自启任务和稳定副本 |
| `查看Gen3状态.bat` | 查看任务状态、上次结果、GPU 当前状态和最近日志 |
| `Invoke-Gen3P8Train.ps1` | 核心脚本（校验安装器 SHA256 → 压 P8 → 调安装器 → 恢复 → 写日志） |
| `Manage-Gen3P8Task.ps1` | 任务安装/移除/查看 |
| `tools\NVIDIA_Inspector\nvidiaInspector.exe` | NVIDIA Inspector 1.9.8.7 Beta（TechPowerUp 官方包，SHA256 `107C7255A4304D178DB8FCCEBC637930EF3F8806D0BB72B4CBE0B64573A7079B`），只用到 `-setPStateLimit` 命令行 |

## 日志

- `C:\ProgramData\40HXUnlock\gen3_p8_train.log`（本工具日志）
- `C:\ProgramData\40HXUnlock\gen3_status.txt`（官方安装器结果）
- `%LOCALAPPDATA%\Temp\40HX_installer.log`（官方安装器详细日志）

## 说明

- 登录自启任务以当前用户「最高权限 + 交互会话」运行，延迟 40 秒，排在原系统任务（登录后 15 秒、必然 0x56 失败）之后，所以最终 `gen3_status.txt` 会显示 SUCCESS。
- 训练瞬间显卡处于 P8，桌面可能有不到 1 秒的轻微卡顿，属正常。
- 想恢复原状：运行 `一键移除Gen3登录自启-P8法.bat` 即可；不装自启也可以每次开机后手动双击 `一键训练Gen3-P8法.bat`。
- 若某天更新驱动后 `gen3_status.txt` 出现 `max=Gen2` 或旧显示键冲突，按桌面包 `40hx-oneclick-20261226c\排查指引.md` 的 DDU + 621.47 流程处理。
仅适用于特定 CMP 40HX 矿卡/驱动版本，使用风险自负
