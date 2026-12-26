# RouteSim Classic for Mac

**colorcard Mac复刻版 · 0.9.0**　适用于 macOS 14 及以上系统。

[下载 Mac 通用版](https://github.com/colorcard/RouteSimClassic/releases/download/v0.9.0/RouteSim-Classic-0.9.0-macOS.zip)　·　[版本说明与 SHA-256 校验值](https://github.com/colorcard/RouteSimClassic/releases/tag/v0.9.0)　·　[查看自动测试](https://github.com/colorcard/RouteSimClassic/actions/workflows/macos.yml)

解压后将 **RouteSim Classic.app** 拖入「应用程序」。同一份应用支持 Apple 芯片和 Intel。发布包采用临时签名，未经 Apple 公证，macOS 可能提示无法验证开发者。也可按下方步骤从源码构建。

用 Swift 和 AppKit 实现的离线网络实验模拟器。可以自己摆设备、接线、输入命令并保存为 INI，也可以打开内置接线图，对比改变一条链路或一条规则前后的实际回显。程序启动后显示经典画板，按 **⌘L** 进入分阶段练习。

## 界面预览

**多分支网络**　软件实验 12 的起始拓扑。点击下方截图可查看原图。

![六台路由器、六台交换机和八台主机组成的多分支网络](Docs/topology.png)

| Switch C · 查看 802.1Q 干线 | PIX 525 · 查看地址映射和访问规则 |
| :---: | :---: |
| [<img src="Docs/vlan-trunk.png" width="440" alt="交换机 C 的 F0/3 和 F0/6 接口均已启用 802.1Q 干线">](Docs/vlan-trunk.png) | [<img src="Docs/pix-policy.png" width="440" alt="PIX 防火墙终端显示静态映射、动态地址池、ACL 101 和路由表">](Docs/pix-policy.png) |

## 构建和启动

在装有 Xcode 命令行工具和 Python 3 的 Mac 上进入工程目录，执行以下命令。构建时会生成图标、窗体定义和交换机初始配置，无需下载第三方运行库。

```sh
./build.sh
open "RouteSim Classic.app"
```

默认构建当前架构并运行基础测试。`./build.sh --universal` 生成同时包含 arm64、x86_64 的通用应用。`./build.sh --quick` 跳过测试。构建结果位于工程根目录，可以单独复制到「应用程序」。本地构建采用临时签名，未经 Apple 公证。

## 第一次实验

1. 选择 macOS 菜单栏「课程实验 → 基本实验 1–12 → 02 地址与管理会话」。该入口打开接好线的空配置拓扑和本节说明。载入前请保存手动修改。
2. 双击 Host A，逐行输入 `root`、`linux` 和 `ifconfig eth0 10.0.0.1 netmask 255.255.255.0 up`。双击 Host B，按相同步骤使用 `10.0.0.2`。
3. 在 Host A 运行 `ping 10.0.0.2`，应收到 4 次回复。单击交换机 F0/6 断开 Host B，再测应收到 0 次回复。依次单击 F0/6 和 Host B 重新接线，第三次运行同一命令，应恢复到 4 次回复。
4. 按 **⌘S** 保存，按 **⌘O** 打开文件，或拖动 INI 到画板上。重新打开后需登录设备。按 **⇧⌘S** 将当前拓扑、终端或课程窗口的可见内容保存为 PNG。

| Host A 和 Host B 接入同一台交换机 | Host A · 接通、断开、重接后的三次 ping |
| :---: | :---: |
| [<img src="Docs/first-network.png" width="440" alt="Host A 和 Host B 分别连接 Switch A 的 F0/3 和 F0/6">](Docs/first-network.png) | [<img src="Docs/ping-recovery.png" width="440" alt="PCA 向 10.0.0.2 连续进行三次测试，丢包率依次为 0%、100%、0%">](Docs/ping-recovery.png) |

单击两个设备端口即可接线。主机作为终点时先点交换机或路由器的端口，再点主机机身。按 Esc 取消接线。拖动机身移动设备，右击删除。终端支持逐行粘贴、方向键历史、Tab 补全、`?` 帮助及 Ctrl+Z 退出配置。按 ⌘1 回到拓扑，⌘F 查找文本，⌘P 打印。

## 两套实验编号

| 入口 | 内容 |
| --- | --- |
| ⌘L | 14 个分阶段实验，覆盖 128 个阶段。课程 1 至 14 依次对应软件 2、3、5、8、9、10、11、12、14、15、17、18、19、20。 |
| 课程实验 → 基本、扩展或广域网实验 | 按软件 1 至 28 编号载入起始接线和说明。 |
| 课程实验 → 补充实验操作示例 | 查看另外 14 节的[设备命令和检查回显](Resources/Walkthroughs)，保留当前画板。 |

课程面板中的「只摆设备」适合从接线开始练习。「本步起点」从零重放先前的操作，供你独立完成当前阶段。两项操作都会替换当前网络。「应用接线」保留已有配置，按本阶段重新连线。手动输入操作命令后选择「只做验证」，或者从本步起点选「运行本步」完成演示。涉及 NAT 的测试可能产生新的转换记录。

以课程实验 11「链路聚合」第 02 步为例，断开第一条链路后，交换机仍可通过 F0/2 转发。运行本步后，能看到 `Port-channel5 is up`，交换机和路由器双向 ping 均成功。

| 步骤 · 核对接线和验证命令 | 本次结果 · 5 项检查全部通过 |
| :---: | :---: |
| [<img src="Docs/aggregation-steps.png" width="440" alt="链路聚合实验仅保留 SWA F0/2 到 ROA F0/1 的接线">](Docs/aggregation-steps.png) | [<img src="Docs/aggregation-results.png" width="440" alt="Port-channel 5 保持工作，交换机与路由器双向探测各收到 5 次回复">](Docs/aggregation-results.png) |

## 保存和评分

- 存档包含位置、连线、注释、运行配置、启动配置和模拟转换状态。自动备份存放在 `~/Library/Application Support/RouteSimClassicOpen/`。从「文件操作 → 上次操作」恢复前一次会话。
- 从「作业操作」编辑标准或载入 [sim.txt 示例](Examples/sim.txt)，可试算、导出、提交和复核。答卷存放在手动选择的本地目录或已挂载的共享目录。复核时使用教师留存的评分规则重新计算。详见[作业说明](Docs/assignments.md)。
- 存档与答卷可能包含明文模拟口令。请使用练习专用值，勿提交个人资料或真实凭据。

## 仿真范围

支持主机寻址与模拟 Telnet、VLAN、VTP、Trunk、三层交换、端口聚合、静态路由、RIP、IGRP、OSPF、eBGP、ACL、NAT、PAT、端口映射、PIX、PPP、帧中继及模拟镜像传输。转发逻辑按当前配置和拓扑计算，检查期望值只用于比对。动态路由展示稳定状态，不计真实的收敛时间、队列和吞吐量。实验 23 和 27 用交换机表示运营商网络，实验 26 用两端直连表示虚电路。

本项目独立实现教学所用的命令子集。探测、设备登录和传输均在模拟器内完成，无需外网、Windows、Wine 或真实系统镜像。不连接原软件注册服务及旧版教师服务器，不保证每个命令、计时、外部协议或像素与 Windows 版本相同。

## 开发与许可

[开发和验证说明](CONTRIBUTING.md)列出测试入口与数据目录。应用使用代码绘制的设备图、macOS 系统符号及重新撰写的引导，不分发原版 Windows 程序、课件原图、原始窗体、注册信息或学生报告。项目与原软件厂商及设备厂商无隶属关系。

本仓库自行编写的实现和配套文档采用 [MIT 许可证](LICENSE)。第三方商标及系统符号的权利归各自权利人。
