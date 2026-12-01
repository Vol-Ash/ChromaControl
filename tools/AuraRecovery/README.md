# ASUS Aura 热恢复

此分支基于 Chroma Control 0.1.4，面向 Windows x64、Razer Chroma 与 ASUS Aura Sync。无线键盘重连时，监视器通知正在运行的 ASUS 模块。模块在下一帧申请一次 Aura 控制权，继续使用原有设备和灯位。如果 3.5 秒内没有收到同一 PID 的新 SDK 令牌确认记录，程序检查设备状态并走完整重启兜底。完整重启受限频保护。登录启动、无线重连、Windows 唤醒的额外固定等待均为 0，仍会等待 LightingService 并执行实际枚举。

## 安装

目标电脑需要官方 Chroma Control **0.1.4.0 x64**、可用的 Razer Chroma 广播和 ASUS Aura SDK/HAL。先在原 GUI 中开启 ASUS，确认能够同步。已测无线组合为 ROG AZOTH 96 HE 与 SPEEDNOVA 8K 接收器。上线事件依赖 ASUS UnifyScanner 日志，接收器 ID 为 0b051ad0，键盘 ID 为 0b051c12。其他型号可能需要适配事件来源。

使用单文件补丁时，双击 Chroma-ASUS-Patch-x64.exe，选择“安装或更新”。需要卸载时再次打开同一个文件，选择“卸载补丁”。此个人构建未签名。开发者可从本目录运行 BuildSetup.ps1 -OutputExe 输出路径，生成同样的安装器。

也可以使用 ZIP：解压后在解压目录打开当前用户的 PowerShell，运行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\AuraRecovery\Manage.ps1 Install
```

预构建包包含恢复程序和修改过的 ASUS provider；安装脚本从目标机官方包复制 ASUS 运行组件，约占 180 MiB。自启动使用当前用户登录任务；若已有运行超过 30 秒的原版模块，登录检查会保留它，此时可通过 Verify 执行一次受控切换，或在下次登录后查看状态。预构建包可用 Windows PowerShell 5.1 安装。从源码构建需要 64 位 PowerShell 7、其中的 Roslyn 库、Windows .NET Framework C# 编译器和上述官方包。

将 Install 替换为 Status 可检查监视器；Disable 和 Enable 分别停用或恢复监视器及其登录任务。Rollback 恢复使用原装模块的旧版自动恢复程序；Uninstall 恢复原装模块并清理本补丁的安装和日志。保留解压目录供管理使用。

诊断位置为当前用户的 %LOCALAPPDATA%\AuraRecovery\recovery.log 和其中 ModuleTest014\last-enumeration.txt。in-place token confirmed 表示旧进程取得了新的 Aura 令牌。按实物确认键盘逐键灯效、主板和水冷是否成功同步。该方案已在一台电脑观察到三次无线重连的令牌耗时为 70–85 毫秒；其他设备、真正的 Windows 冷启动和整机唤醒需要单独验证。

## 开发

本目录的 AuraRecovery.cs 为监视器；ASUS provider 源码位于 src/ChromaControl.Providers.Asus。Recover.ps1 实现厂商模块的完整重启兜底。baseline-014 保留回到原装模块时的自动恢复实现。构建包可运行：

```powershell
pwsh -NoProfile -File .\tools\AuraRecovery\BuildPackage.ps1 -OutputZip .\ChromaControl-ASUS.zip
```

包复用官方安装的依赖，源码许可见仓库根目录 LICENSE.txt。
