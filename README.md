# Sim数据切换

Sim数据切换：控制中心双卡数据切换、SIM 开关与 5G/4G 切换（thin arm64e / RootHide）

## 基本信息

- 包名：`com.switchdata`
- 当前版本：`1.2-11`
- 架构：`iphoneos-arm64e`
- 依赖：`firmware (>= 15.0), mobilesubstrate, com.opa334.ccsupport`
- 构建：GitHub Actions，Intel 免 brew（macos-15-intel）

## 功能

- 长按控制中心磁贴打开面板，双卡数据切换。
- 每行右侧按钮可单独开启/关闭对应 SIM，关卡行不隐藏。
- 选 5G：自动 5G + 独立 5G/独立 5G 语音开启；选 4G：真 4G + 独立 5G/语音关闭。
