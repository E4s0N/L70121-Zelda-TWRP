# Lenovo L70121（Zelda）设备信息

通过 ADB 读取。设备型号为 `Lenovo L70121`，代号为 `Zelda`，产品标识为 `Zelda_eea`。代号和配置与公开报道中的 [Lenovo Legion Play 安卓掌机原型](https://liliputing.com/prototypes-of-lenovos-canceled-legion-play-handheld-game-console-go-on-sale-in-china/)吻合。

## 硬件

| 项目 | 结果 |
| --- | --- |
| 处理器 | 高通 `ATOLL-AB`，SoC ID `443`。结合公开资料判断为 [骁龙 720G](https://www.qualcomm.com/smartphones/products/7-series/snapdragon-720g-mobile-platform)。 |
| CPU | 8 核，6 核最高 1.80 GHz，2 核最高 2.32 GHz |
| GPU | Adreno 618，支持 OpenGL ES 3.2 和 Vulkan 1.1 |
| 内存 | 约 4 GB，内核报告的 `MemTotal` 为 3,679,312 kB（约 3.51 GiB） |
| 内部存储 | 系统报告总容量为 64 GB。`/data` 分区约 43 GiB，检查时剩余约 41 GiB。 |
| 屏幕 | 1920 × 1080（横屏），60 Hz，Android 逻辑密度 320 dpi |
| 输入 | 系统识别到内置手柄 `Gamepad_Zelda` |
| 无线连接 | 系统报告支持 Wi-Fi、蓝牙和低功耗蓝牙（BLE） |
| 电池 | 检查时电量 65%，正在通过 USB 充电，温度 21.2 °C |

## 软件

| 项目 | 结果 |
| --- | --- |
| Android 版本 | Android 11（API 30） |
| 固件版本 | `14.0.693_210630` |
| 构建 ID | `RKQ1.210209.002` |
| 构建日期 | 2021-06-30 |
| 安全补丁 | 系统和厂商分区均为 2021-05-05 |
| 内核 | `4.14.190-perf+` |
| 应用 ABI | `arm64-v8a`、`armeabi-v7a`、`armeabi` |
| 构建类型与签名标签 | `user`，`release-keys` |
| 构建指纹 | `Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys` |
| Bootloader | 已解锁，Verified Boot 状态为 `orange` |
| A/B 槽位 | 支持 A/B 更新，检查时正在使用 A 槽位（`_a`） |
