# Lenovo L70121 Zelda_eea 原厂固件搜索

通过 Windows 系统代理查询公开固件索引、代码仓库、互联网档案和联想恢复渠道。检索使用 `L70121`、`Zelda_eea`、`14.0.693_210630`、`Legion Play` 及其组合。此次未找到可下载并核对包内属性的完全匹配固件。

## 实机匹配条件

| ADB 属性 | 实机值 |
| --- | --- |
| `ro.product.model`、`ro.product.system.model`、`ro.product.vendor.model` | `Lenovo L70121` |
| `ro.product.name` | `Zelda_eea` |
| `ro.build.version.incremental` | `14.0.693_210630` |
| `ro.build.fingerprint` | `Lenovo/Zelda_eea/Zelda:11/RKQ1.210209.002/14.0.693_210630:user/release-keys` |

## 检索结果

- AndroidFileHost 的 L70121 搜索返回四份 DT2team 文件，版本分别为 `14.0.238_210412`、`14.0.413_210324`、`14.0.615_210601`、`14.0.296_210608`。其中两份已在本地核对包内属性，见下表。 [AndroidFileHost 型号索引](https://androidfilehost.com/?w=search&s=L70121)
- 奇兔 L70121 页面列出的服务对应 `14.0.238_210412` 和 `14.0.413_210324`。 [奇兔型号页](http://rom.7to.cn/romlist/lenovo-l70121)
- GitHub 的精确版本搜索未找到相关仓库、提交或 issue。Internet Archive 的精确版本索引未返回条目。 [GitHub 版本检索](https://github.com/search?q=14.0.693_210630&type=repositories) · [Internet Archive 版本检索](https://archive.org/advancedsearch.php?q=%2214.0.693_210630%22)
- 找到了联想 Software Fix 下载入口，未核实该工具是否支持按 L70121/EEA 下载指定历史构建。部分第三方型号目录无法打开或未公开展示文件信息，未计作已核验的固件来源。 [联想 Software Fix](https://support.lenovo.com/us/en/downloads/ds101291)

## 已排除的本地包

| 包版本 | 包内产品 | 包内系统型号 | 构建类型 |
| --- | --- | --- | --- |
| `14.0.615_210601` | `Zelda_row` | `Lenovo L71051` | `user` |
| `14.0.296_210608` | `Zelda_row` | `Lenovo L71051` | `userdebug` |

后续若取得候选包，可离线读取包内 `build.prop`、系统与 vendor 镜像属性；若为 OTA，则核对 OTA 元数据里的目标构建指纹和设备。需要覆盖整机恢复时，还应确认包是否包含完整镜像。本次未执行固件包内程序、未刷机。
