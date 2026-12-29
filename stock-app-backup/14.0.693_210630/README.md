# Zelda 原厂应用备份

来源为 Lenovo L70121（Zelda）的 EEA 固件 `14.0.693_210630`，Android 11。通过 ADB 只读复制到电脑，保留设备上的原始目录结构。共备份 83 个 APK，以及可读取的同目录 ODEX、VDEX、原生库和相关配置，共 278 个文件。所有备份文件均与设备端 SHA-256 核对一致。

## 掌机相关应用

| 功能 | 包名 | 原厂 APK |
| --- | --- | --- |
| 默认掌机桌面 | `com.tencent.southpole.gamepad.launcher` | [GamePadLauncher.apk](files/system_ext/priv-app/GamePadLauncher/GamePadLauncher.apk) |
| 游戏快捷设置 | `com.tencent.southpole.gamepad.quicksetting` | [GamePadQuickSetting.apk](files/system_ext/priv-app/GamePadQuickSetting/GamePadQuickSetting.apk) |
| 手柄映射 | `com.ontim.gamepad` | [GamepadMapping.apk](files/system/priv-app/GamepadMapping/GamepadMapping.apk) |
| 手柄校准 | `com.ontim.controllercali` | [ControllerCali.apk](files/system/app/ControllerCali/ControllerCali.apk) |
| 摇杆校准 | `com.ontim.joystickcalibration` | [JoyStickCali.apk](files/system/app/JoyStickCali/JoyStickCali.apk) |
| 备用桌面（Quickstep） | `com.android.launcher3` | [GamingLauncher.apk](files/system_ext/priv-app/GamingLauncher/GamingLauncher.apk) |
| 掌机应用商店 | `com.tencent.southpole.appstore` | [AppStore_PRC.apk](files/system/app/AppStore_PRC/AppStore_PRC.apk) |

同时备份了联想/ZUI 和腾讯预装应用、Ontim 检测与日志工具、高通平台应用，以及用于适配参考的原厂 Settings、SystemUI 和设备资源覆盖包。联想反馈应用当前位于 `/data/app/FeedBack`，也已保存其 APK。其安装位置在清单中单独注明。

## 清单与使用范围

- [apps.csv](apps.csv) 记录应用名称、包名、版本、APK 原路径及是否含 DEX。
- [files.csv](files.csv) 记录每个文件的设备路径、备份路径、大小和校验结果。
- [SHA256SUMS](SHA256SUMS) 可在复制备份后校验文件。[system-packages.txt](system-packages.txt) 是设备上的完整系统应用索引，范围比本次实际备份更广。

`files/` 也包含部分原厂权限许可清单和 Zelda 手柄键位文件。部分原厂应用是系统特权应用，移植到 Android 17 时仍需核对平台签名、权限、框架和 vendor 服务依赖。应用私有数据、账号与手柄的当前校准值未包含在本次备份中。
