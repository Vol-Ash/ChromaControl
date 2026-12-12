# ASUS Aura 热恢复

此分支基于 Chroma Control 0.1.4，面向 Windows x64、Razer Chroma 与 ASUS Aura Sync。键盘已确认离线后，监视器等待 Unify 接收器的设备变化记录。如果 LightingService 的 LastProfile.xml 在该变化之后更新，监视器在文件更新时间过去 200 毫秒时向原 ASUS 模块发出一次请求。只在候选事件后的两秒内短暂检查配置时间戳。ASUS 模块在下一帧重新申请控制权并向已有灯位写入。正式上线时会合并同一周期、同一进程已经确认的请求。

配置没有更新、未能及时观察到候选事件、或配置触发未获确认时，使用原来的“正式上线后立即接管”路径。配置触发最多等 6.5 秒确认令牌（实测某些时点 SDK 调用约 5 秒），上线触发最多等 3.5 秒。必要时回退到完整重启；每 10 分钟最多两次的限制只用于完整恢复。仅在登录任务新启动 ASUS 模块时，检测到 LightingService 进程后等待 5 秒再枚举设备，启动记录显示 wait=5000（毫秒）。无线重连、缺失进程补启动与整机唤醒沿用各自的恢复时序。两次同机实物实验中，配置更新后约 200 毫秒申请均未出现可见白闪；这不是跨硬件的时序保证。

键盘确认上线时，如果 ASUS 仍启用而当前会话没有模块进程，监视器按完整恢复的额度补启动一次，并核对新 PID 的令牌。多实例、手动关闭、仅接收器设备变化或一次补启动失败都不会触发循环拉起。模块已运行时优先走原有进程内恢复。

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
