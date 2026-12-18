# ASUS Aura 全设备增强与热恢复补丁

此分支基于 Chroma Control **0.1.4.0 x64**，面向 Windows 11 x64、Razer Chroma 与 ASUS Aura Sync，重点解决以下四类实际问题：

1. **免 MSIX 管理员运行，解锁全设备高细粒度同步**：
   - 官方 MSIX 打包进程处于普通权限时，进程内 `ENE RGB HAL` 无法访问内存灯控；若直接对 MSIX 进程提权，Windows DCOM 的 Desktop Bridge 隔离又会将进程外主板 HAL（`Aac3572MbHal_x64.exe`）强制降权至 Medium IL 导致握手失败。
   - 本分支改造了 `ChromaControl.Security` 与 `ChromaControl.Hosting`（双模式兼容：优先读本地目录 `Data\ChromaControl.dat`、在非打包模式下自动回退本地日志目录并跳过已退役的 AppCenter），使补丁模块能够以**普通管理员进程**独立运行，同时完整枚举并驱动 **内存（ENE RGB HAL）+ 无线键盘（M901）+ 主板本体 + 全部 ARGB 通道（含 Q-Connector 无线水冷）**。
   - 雷云广播的 5 个 `ChromaLink1~5` 逻辑色槽在 `ModuleService` 中按设备灯珠总数做**平滑线性插值渐变**（替代原版逐颗硬切循环），多灯珠水冷、灯带与内存呈现连续流光过渡。
   - *注：主板 BIOS 需关闭 Windows 动态光效（Dynamic Lighting），否则主板与 ARGB 通道会被压扁为单颗 `WindowsLighting_LED [1]`。*

2. **无线键盘毫秒级热恢复（摆脱停帧限制）**：
   - 键盘离线后若检测到 Unify 接收器变化与 `LastProfile.xml` 更新，延迟 200 ms 触发进程内 `SwitchMode()` 抢回 Aura 令牌，实测约 70–100 ms 恢复，无需杀进程重枚举。
   - 令牌恢复信号已由 `AsusDeviceProvider` 内部独立线程池等待句柄（`ThreadPool.RegisterWaitForSingleObject`）直接响应，即使 Wallpaper Engine 暂停推帧也不会超时。

3. **全面容错与官方 GUI 开关联动**：
   - **官方 GUI 开关无缝接管**：在官方 Chroma Control 界面关闭 ASUS 时，管理员常驻监视器替普通权限的官方 Launcher 清理高权限模块；重新开启 ASUS 时，1 秒内自动替换原版低权限进程并重新抢回 Aura 令牌（适合在奥创调整配置后手动一键恢复同步）。
   - **异常自愈**：自动检测模块意外退出（缺失 3 秒后按限频自动补拉）、`LightingService` 重启（等待 2 秒重建 COM 绑定）及系统休眠唤醒；完整重启兜底保持 10 分钟最多 2 次限流。

4. **可选：IFEO 禁用冲突内存 HAL（防奥创 SMBus 死锁与枚举提速）**：
   - 附带 `ManageDramHalIfeo.ps1`，可在安装器中勾选启用（默认不强制，避免影响金士顿内存用户），通过快速失败 IFEO 拦截未使用的 `AacKingstonDramHal` / `Aac3572DramHal`，消除 SMBus 互斥锁死锁（修复 FAN XPERT 4 / AI 超频异常）并将 AuraSDK 冷枚举耗时从 ~50 秒缩短至 < 1 秒。

## 安装与使用

1. 目标机需先安装官方 **Chroma Control 0.1.4.0 x64**，并在官方 GUI 中开启 ASUS 模块。
2. 双击 `Chroma-ASUS-Patch-x64.exe`（点击安装或卸载时自动请求 UAC 提权）：
   - 如使用威刚/芝奇等 ENE RGB 内存且无金士顿/3572 内存，可按需勾选 **IFEO 禁用冲突内存 HAL**；
   - 点击 **安装或更新**，脚本会自动从本机官方包复制运行时与 `Data\ChromaControl.dat`（仓库与安装包均不内嵌 `.dat` 文件），注册 `Highest` 管理员登录任务并立即生效。
3. 手动命令行管理（需管理员 PowerShell）：
   ```powershell
   powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\AuraRecovery\Manage.ps1 -Action Install
   # 可选参数：-ApplyDramIfeo / -RollbackDramIfeo；Action 支持 Install / Status / Verify / Disable / Enable / Rollback / Uninstall
   ```

## 从源码构建

需要 64 位 PowerShell 7（内置 Roslyn 编译器）、Windows .NET Framework 4.x `csc.exe` 与本机已安装的官方 Chroma Control 0.1.4.0 x64：

```powershell
# 生成单文件双击安装器
pwsh -NoProfile -File .\tools\AuraRecovery\BuildSetup.ps1 -OutputExe .\Chroma-ASUS-Patch-x64.exe

# 或仅生成 ZIP 分发包
pwsh -NoProfile -File .\tools\AuraRecovery\BuildPackage.ps1 -OutputZip .\ChromaControl-ASUS.zip
```

## 诊断日志

- 监视器日志：`%LOCALAPPDATA%\AuraRecovery\recovery.log`
- 设备枚举记录：`%LOCALAPPDATA%\AuraRecovery\ModuleTest014\last-enumeration.txt`
