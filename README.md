# MacLink

[简体中文](#简体中文) · [English](#english)

## 简体中文

[首次连接](#首次连接) · [本机权限](#本机权限) · [显示器与跨屏](#显示器与跨屏) · [定位指针](#定位指针) · [构建与复测](#构建与复测)

用一套键鼠控制两台附近的 Mac。将指针推过选定屏幕的边缘即可切换，在另一台 Mac 上沿原边缘移回。按 **Control + Option + Esc** 可随时切回本机并暂停共享。

**[下载 MacLink 1.0.12 双机测试版](https://github.com/YoHaibaraAi/MacLink/releases/download/v1.0.12/MacLink-1.0.12.zip)** · [发布说明与 SHA-256 校验文件](https://github.com/YoHaibaraAi/MacLink/releases/tag/v1.0.12)

安装包同时包含 Apple Silicon 和 Intel 版本，目标系统为 macOS 12 及以上。测试版使用 Apple Development 签名，尚未经过 Apple 公证，macOS 可能阻止打开。也可以按下方「构建与复测」从源码构建。

请在两台 Mac 上安装相同版本。首次连接需要在两端核对配对码，请勿在公开截图或问题报告中包含连接密钥、配对码或个人信息。

**默认开启键鼠共享和纯文本剪贴板同步。** 仅在双方确认配对、身份验证通过且本机权限齐全后生效。配对时可取消勾选，也可在「偏好设置」中修改。升级保留已明确关闭的选项。普通文本可能包含验证码等敏感信息，只与信任的 Mac 配对。

### 1.0.12 双机复测

请在两台 Mac 上按 ⌘Q 退出旧版，将 1.0.12 放到各自原来的安装位置再打开。旧版已保存暂停状态的 Mac，升级后需先手动开启一次。剪贴板测试请使用不含敏感信息的短文本。

| 复测场景 | 预期结果 |
| --- | --- |
| 开启共享后立刻复制，再跨屏粘贴 | 双方就绪后的第一条纯文本可用。跨屏和切回时会先检查本机剪贴板。 |
| 两端连续复制不同文本 | 已在本机复制、尚未轮询的新内容优先。双方若各自已经发出同一逻辑版本的内容，优先选择指针所在端，再以主控打破平局。不会交换两边的旧内容。 |
| 息屏、锁屏或休眠后重新亮屏解锁 | 默认自动恢复共享。等待时可取消恢复。断线期间锁屏的设备也需先解锁。 |
| 离线时拔掉外接屏 | 重新连接后，在布局变化的 Mac 上确认屏幕并手动开启共享。 |
| 在主控选「始终显示」，跨屏后再返回 | 指针附近的圆环跟随指针跨屏。暂停后隐藏，再次启用后恢复。 |
| 受控端拖动时锁屏 | 会话失效后不再转发移动或拖动，已按下的按钮会被释放。 |
| 断线后，在自动重连期间关闭自动连接 | 取消自动发现、监听和等待中的重试。已验证的连接、手动发起的连接保持原状。 |
| 上一次手势中断后重新滑动 | 原生手势缺少结束事件且已空闲超过 1.5 秒后，新的独立触点手势可继续使用。 |
| 对端的切桌面快捷键不含 Control | 主控按住 Control 双指横滑，松开后正常打字。受控端有人按键时会跳过这次操作。 |
| 等待自动恢复时按 Control + Option + Esc | 保持暂停，需手动重开。系统拒绝注册紧急快捷键时会取消自动恢复。若安全输入期间系统没有响应快捷键，可从菜单栏取消。 |

以上剪贴板冲突处理和自定义快捷键修复需要两端都用 1.0.11 或更高版本。与旧版本连接时仍可同步普通文本，无法使用跨端版本排序。系统手势识别仍是实验功能。

### 首次连接

1. 在两台 Mac 退出旧版本。关闭窗口后 MacLink 会留在菜单栏，完全退出请使用菜单栏的「退出 MacLink」或 ⌘Q。建议在固定位置运行应用，便于系统识别权限。
2. 在「连接管理」里把接有键盘鼠标的 Mac 设为主控，另一台设为受控。主控点「查看」，在受控端输入这串 32 位密钥。使用不同 Wi-Fi 时，两台都开启「允许点对点 Wi-Fi」。
3. 两端分别点击「开始连接」。若系统询问，允许本地网络访问。核对两端设备名和相同的六位数字，在两端点「数字一致，确认配对」。两分钟内未完成则重新连接。
4. MacLink 将新的配对密钥保存到每台 Mac 的登录钥匙串。之后可直接重连。当前一台 Mac 记住一个对端，更换对端或主控角色时先在「连接管理」撤销信任。若对端离线或配对中断后仅一端保存成功，在仍保有记录的设备上撤销后再配对。
5. 在两端按下方说明完成授权，确认「控制中心」显示键鼠共享已开启。如需调整屏幕方向或显示器，先在两端暂停共享，调整后在两端重新开启。

### 本机权限

- 从 1.0.2 起，辅助功能、输入监控、发送键鼠事件分开显示。辅助功能已允许时，即使暂时还不能发送键鼠事件，辅助功能一行也会显示「已允许」。发送键鼠事件是单独的能力检查，系统设置中可能与辅助功能共用一个页面。
- 若系统开关已开启而应用内仍未生效，先用 ⌘Q 完全退出，再从固定位置打开同一份 MacLink，点「重新检查」。若辅助功能仍未生效，请用「在访达中显示」核对当前副本。如果只有发送键鼠事件未生效，点该行的「申请权限」。
- 在「连接管理」或「偏好设置」的「本机权限」中，分别为「设备控制和数据访问」（较早的 macOS 称为「辅助功能」）和「输入监控」点「申请权限」。前者用于在本机执行对端键鼠操作，后者用于识别跨屏动作和紧急切回快捷键。
- 申请后，MacLink 会在接下来的 30 秒内自动检查，回到应用也会刷新。请按系统提示确认。若没有弹窗，点对应的「打开设置」。如果列表里没有 MacLink，点「复制路径」，再点系统列表下的「＋」，按 ⇧⌘G，粘贴路径并回车，选中当前这份 MacLink.app。也可用「在访达中显示」核对位置。
- 如果系统要求重新打开应用，请用 ⌘Q 完全退出后重开。也可以点「重新检查」。只有系统允许辅助功能、发送键鼠事件和输入监控时，才能启用键鼠共享。

### 显示器与跨屏

- 主控选择另一台 Mac 所在方向，或拖动对端屏幕调整方向。「本机显示器」决定从哪块屏跨出，「对端显示器」决定落在哪块屏。受控端也可在本机选择显示器。调整前暂停两端共享。
- 从 1.0.8 起，「自动」允许从任一屏幕在所选方向的外露边缘跨出。两块屏上下摆放且对端在右侧时，两块屏的右边缘都可用。亮色边线标出入口，屏幕之间的接缝留给本机。手动选择后仅使用指定屏幕。拔掉选中屏幕后自动回到「自动」，重新确认布局并启用共享。
- 对端自动模式默认落在朝向主控的最外侧屏幕，可从该方向任一外露边缘返回原来的主控屏幕。也可在主控「控制中心」点击「切到对端」，仍需两端都启用共享并收到对端确认。若未切换，可在「连接管理 → 诊断记录」查看申请、取消或确认记录。
- 为防止刚跨屏就弹回，指针默认落在对端边缘内侧 24 点。从首次移动起，向内再移动 12 点或经过 0.4 秒后，往回推到边缘即可切回。紧急切回不受此限制。
- 例如外接屏在内置屏正上方，跨到上方的 Mac 时从外接屏顶边进入。选择左右方向时，可以指定使用外接屏或内置屏的侧边。各自显示器排列仍由系统设置管理。
- 松开按键和鼠标按钮，把光标推过亮色边缘并停留 100 毫秒。进入对端后可移动到其相邻扩展屏，支持点击、拖动、滚动、按键与修饰键。沿选中显示器的原入口推回即可返回。
- 1.0.5 跨屏时不再要求 MacLink 主窗口位于前台。对端确认后，主控在所选屏幕上方显示「正在控制对端」提示条并将本机指针固定在该处。返回、暂停、断线或屏幕布局变化时，主控会移除提示条并释放指针。
- **Control + Option + Esc** 随时切回并暂停共享。普通网络中断后默认自动重连，验证通过后恢复共享，指针仍留在本机。手动暂停或紧急切回后会保持暂停，请在对应 Mac 的「控制中心」重新开启。关闭「偏好设置」中的「连接已信任设备后自动开启键鼠共享」即可改为手动开启。
- 从 1.0.7 起，安全输入和偶发的输入监听超时会暂时停止键鼠与剪贴板共享。开启自动共享时，已验证的连接会在安全输入结束、权限有效且按键与鼠标按钮全部松开并稳定 1 秒后恢复，指针留在本机。等待期间可点「取消自动恢复」。1.0.12 起，锁屏、息屏或休眠也会暂时停止共享，亮屏解锁后按上述条件自动恢复。30 秒内再次超时、撤权或实际更换屏幕布局后，需手动开启。
- 「连接管理 → 诊断记录」可查看本机暂停原因、对端暂停和恢复、网络会话结束与延迟高峰。记录保存在本次运行的内存中，不包含按键或剪贴板内容。

### 定位指针

两台 Mac 都使用 1.0.12 或更高版本时，在主控的「偏好设置 → 跨屏与输入 → 指针定位」选择「仅手动」「跨屏时短暂显示」（默认）或「始终显示」。共享开启后，常驻圆环只跟随当前指针。控制另一台 Mac 时，本机圆环会隐藏。

共享期间按 **Control + Option + L**，或从 MacLink 菜单栏选择「定位指针」。如果将这个组合设置成紧急切回，请使用菜单栏定位。

### 切换对端桌面

在指针所在的受控显示器上准备至少两个桌面或全屏应用。两台 Mac 都使用 1.0.10 或更高版本时，主控发送手势对应的动作，受控 Mac 在「键盘快捷键 → 调度中心」里读取自己启用的快捷键。没有自定义记录时使用系统默认组合。不更改系统设置。

- **左右滑切换桌面，上划打开调度中心**。跨屏时才转发三指或四指手势，切回、断开或退出后保留本机原有操作。指针在对端时也可以用 Control 加双指横滑切桌面。普通双指滚动保持原样。
- 主控为 macOS 26 或 27 时实验性识别系统桌面手势。其他主控系统只能识别系统交给 MacLink 的触点，系统保留的手势可能仍在本机执行。受控端没有此版本限制。参考 [noswoosh](https://github.com/mmathys/noswoosh) 和 [dockswipe](https://github.com/oomol-lab/dockswipe) 的系统事件字段说明。
- 「连接管理 → 诊断记录」会显示主控请求的动作和对端回执。回执能区分已投递、快捷键关闭、按键占用。macOS 没有保证响应每次投递，边界桌面也不能继续向外切。对端低于 1.0.10 时仍发送默认快捷键，旧版不能回报结果。

- 如果系统仍然接管手势，或触控板没有向 MacLink 提供触点，请使用上面的 Control 组合。详情可参考 [Apple 触控板设置](https://support.apple.com/zh-cn/guide/mac-help/mchlp1226/mac) 和 [Apple 手势事件说明](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/HandlingTouchEvents/HandlingTouchEvents.html)。

### 电源、剪贴板和启动

- 「电源与唤醒」中的智能待机仅阻止系统空闲睡眠，默认仅接通电源时保持运行。要允许另一台 Mac 亮屏或关闭本机显示器，请在本机明确开启对端控制。显示器操作面向整台 Mac，跨屏显示器选择只影响光标入口。
- 跨屏自动亮屏需在主控开启，并允许对端显示控制。显示器关闭后推到边缘可发起亮屏，锁屏时仍需在设备上解锁，开启自动共享后可自动恢复。系统睡眠、合盖、离线时无法保证网络可达。
- 两端都启用键鼠共享和文本同步后，只同步新复制的纯文本，单次上限 64 KiB。重连时不会补发离线期间复制的内容。标记为隐藏、临时、自动生成或文件的内容会被跳过。任一端关闭同步、暂停共享或进入安全输入状态时，停止同步。
- 菜单栏可以切回、暂停、打开控制中心或退出。在 macOS 13 及以上可从偏好设置开启登录启动。

### 双机键鼠验收

| 场景 | 通过现象 |
| --- | --- |
| 单边启用 | 主控推过边缘仍控制本机，受控端收不到键鼠输入。 |
| 跨屏与返回 | 在主控前台分别打开 MacLink 和其他应用测试跨屏。进入对端后只看到对端指针移动，主控各屏都不应有跟随指针。沿原边缘返回后，指针在主控对应位置出现，可以本地打字和点击。 |
| 后台与桌面手势 | 将 MacLink 窗口最小化，在其他应用中推到可用边缘。确认前台应用不变，提示条位于选定屏幕。按住 Control 双指左右滑动，检查仅对端切换一次。再按上方指引单独验证三指和四指手势。 |
| 普通输入 | 在受控端的空白文本窗口打字、使用 Shift 组合键、拖选文本与滚动。两端分别检查焦点和实际输入。 |
| 紧急切回 | 在受控窗口按住鼠标左键拖选时，主控按 Control + Option + Esc，释放按钮和修饰键后立即在本机输入。受控端拖动结束。 |
| 断线恢复 | 远端操作时断开连接或退出主控。受控端应释放已转发的按键、修饰键和按钮，主控恢复本机操作。若网络中断且系统尚未报告断线，心跳超时约 5 至 6 秒；主控紧急切回无需等待。 |
| 权限与安全输入 | 在密码框中确认键鼠与剪贴板停止共享，退出密码框并松开按键后检查自动恢复。取消自动恢复或撤权后确认不会自行开启。 |

### 通信验收

| 场景 | 操作与判读 |
| --- | --- |
| 同一 Wi-Fi | 两端关闭 P2P，验证 Bonjour、双向应答和实际接口，作为基线。 |
| 不同但互通的 Wi-Fi | 两端关闭 P2P，记录能否发现和通信。发现失败也可能来自组播边界。 |
| 不同且隔离的 Wi-Fi | 选用获准开展测试的两张隔离网络，先独立确认普通 IP 路径不可达，并排除其他互通链路。记录两端关闭 P2P 的结果，再在两端开启并复测。仅更换 SSID、发现失败或复选框开启都不足以证明隔离或 P2P。结合两端有收发字节的接口、隔离条件及开关对照给出结论。证据不足时记录「路径未确认」。 |
| 无互联网 | 使用原本就无互联网的测试网络复测，记录两端的应答和实际接口。 |
| 断线恢复 | 断开并重启主控监听、切换 Wi-Fi 或让一端睡眠后恢复。检查断线时测量值清空，恢复后重新计数。更换密钥后，旧会话应无法重建。 |

如果 15 秒后仍未发现设备，核对角色、密钥及两端 P2P 开关，并检查系统设置中的本地网络权限和入站连接提示。受控端会继续浏览。在出现连接或认证错误时展开诊断记录查看系统原因。应用不会修改路由、DNS 或网络接口配置。

### 构建与复测

在 macOS 上使用 Xcode 工具链构建和测试。

```sh
./build.sh
./test.sh --bonjour --stress
open build/MacLink.app
```

`build.sh` 生成双架构应用和 ZIP。默认 ad hoc 签名，设置 `MACLINK_SIGN_IDENTITY` 可选择本机证书。本次开发测试包使用 Apple Development 签名。正式分发需要 Developer ID Application 证书和 Apple 公证。仅在明确设置 `MACLINK_NOTARY_PROFILE` 时，脚本才会向 Apple 提交公证并装订回执。

`test.sh` 默认测试几何映射、断线和回环通信。`--bonjour` 增加本机真实发现、加密连接和模拟输入测试。`--stress` 额外执行 30 轮往返切换、20 轮断线恢复。测试使用独立的临时剪贴板和内存配对记录。

### 当前实现与验证范围

- SwiftUI 双端工具，Bonjour 发布与发现，Network.framework TLS 1.2 预共享密钥认证，按当前会话密钥定位服务。每端独立发送带序号的心跳并核对应答。握手等待上限 12 秒，已连接时应答超时 5 秒。受控端断线后首次重试等待 0.5 秒，连续失败时逐步延长至最多 8 秒。连接验证成功后重置等待时间。
- 本轮开发环境为 Apple Silicon、macOS 27.0.1、Xcode 27.1。构建目标暂定为 macOS 12.0 及以上。Intel 及最低系统版本需实机验证。
- 0.1 双机通信实测：在同 Wi-Fi 关闭 P2P 的场景，32 次应答经 en0，中位数 12.71 ms、P95 158.80 ms。允许 P2P 后的另一轮测试中，54 次应答经 awdl0，中位数 5.29 ms、P95 26.37 ms。
- 1.0 使用 v3 帧协议。两端须使用相同版本。真实 TLS/Bonjour 自测搭配内存输入设备，覆盖双方启用、跨屏握手、移动点击与拖动、键盘与滚动、紧急切回、受保护输入、撤权和断线释放。本机自动化通过双端确认、密钥轮换、信任恢复、跨屏坐标、接缝避让、选择外接屏、文本回环和连续切换测试。系统授权、双机输入手感、真实亮灭屏、Intel 运行和 2 小时长稳仍需实测。
- 按下的远端按键和鼠标按钮在受控进程内跟踪。正常退出或连接丢失时由受控进程释放；受控进程被系统强杀时不能执行退出清理。

网络实现参考 Apple 的 [点对点协议示例](https://developer.apple.com/documentation/network/building-a-custom-peer-to-peer-protocol) 和 [includePeerToPeer 文档](https://developer.apple.com/documentation/network/nwparameters/includepeertopeer)。

[返回顶部](#maclink) · [English](#english)

---

## English

[Pair your Macs](#pair-your-macs) · [Permissions](#permissions) · [Displays and switching](#displays-and-switching) · [Find the pointer](#find-the-pointer) · [Build and test](#build-and-test)

Use one keyboard and mouse to control two nearby Macs. Push the pointer past the selected edge to switch Macs. Move it back through the same edge to return. Press **Control + Option + Esc** to return to the Mac with your keyboard and pause sharing.

**[Download MacLink 1.0.12 for testing on two Macs](https://github.com/YoHaibaraAi/MacLink/releases/download/v1.0.12/MacLink-1.0.12.zip)** · [Release notes and SHA-256 checksums](https://github.com/YoHaibaraAi/MacLink/releases/tag/v1.0.12)

The universal build targets macOS 12 or later on Apple silicon and Intel Macs. This test build uses an Apple Development signature and has yet to undergo Apple notarization. macOS may block it from opening. You can also [build from source](#build-and-test).

Install the same version on both Macs. During setup, compare the pairing codes on both screens. Keep connection keys, pairing codes and personal information out of public screenshots and issue reports.

**Keyboard and mouse sharing and plain-text clipboard sync are on by default.** They take effect once both Macs confirm pairing, authenticate and have the required permissions. You can turn either feature off during pairing or in Preferences (偏好设置). Updates preserve your opt-outs. Plain text can include sensitive information such as verification codes, so pair only with a Mac you trust.

### What to test in 1.0.12

On both Macs, press ⌘Q to quit the previous version. Replace each copy with 1.0.12 in its original location and reopen it. If the previous version saved a paused state, turn sharing on once on that Mac. Use short, non-sensitive text for clipboard tests.

| Try this | Expected result |
| --- | --- |
| Copy immediately after enabling sharing, then switch Macs and paste. | The first plain-text copy made after both Macs are ready is available. MacLink checks the local clipboard before switching in either direction. |
| Copy different text on both Macs in quick succession. | A new local copy that MacLink has yet to read takes priority. If both Macs have sent updates with the same logical version, the Mac with the active pointer wins. The controller breaks any remaining tie. Both clipboards converge on the same text. |
| Wake and unlock a Mac after its display turns off, its screen locks or it sleeps. | Sharing resumes automatically by default. You can cancel while it waits. A Mac that locked while disconnected must also be unlocked. |
| Unplug an external display while disconnected. | After reconnecting, verify the layout and manually enable sharing on the Mac whose displays changed. |
| Select Always Show on the controller, switch Macs and return. | The ring follows the pointer across Macs. It disappears when you pause sharing and returns when you enable it again. |
| Lock the receiving Mac during a drag. | Movement and dragging stop as soon as the session becomes inactive. MacLink releases held mouse buttons. |
| Turn off automatic connection during a retry. | Automatic discovery, listening and pending retries stop. Verified sessions and connections you started manually stay active. |
| Swipe again after an interrupted gesture. | If macOS omits the gesture end event, MacLink accepts a fresh touch gesture after more than 1.5 seconds of inactivity. |
| Set a desktop shortcut on the receiver that omits Control. | Hold Control on the controller and swipe horizontally with two fingers. Release Control and type normally. MacLink skips the action if someone is holding a key on the receiver. |
| Press Control + Option + Esc while waiting for automatic recovery. | Sharing stays paused until you enable it manually. If macOS rejects the emergency shortcut registration, MacLink cancels recovery. If Secure Input blocks the shortcut, cancel from the menu bar. |

Clipboard conflict resolution and custom desktop shortcut handling require 1.0.11 or later on both Macs. Older versions can sync plain text but lack cross-device version ordering. System gesture recognition is experimental.

### Pair your Macs

The **controller** (主控) is the Mac with the keyboard and mouse. The **receiver** (受控) is the Mac you want to control. The Chinese labels below match the app.

1. Quit any earlier version on both Macs. Closing the window leaves MacLink in the menu bar. Choose **退出 MacLink** or press ⌘Q to quit. Keep the app in a consistent location so you can identify the copy that has permissions.
2. In Connections (连接管理), select each Mac’s role. On the controller, click **查看** (Show). Enter the 32-character key on the receiver. If the Macs are on different Wi-Fi networks, enable **允许点对点 Wi-Fi** (Allow peer-to-peer Wi-Fi) on both.
3. Click **开始连接** (Connect) on each Mac. Allow local network access if prompted. Check both device names and compare the six-digit codes. If they match, click **数字一致，确认配对** (Codes match, confirm pairing) on both Macs. Reconnect if pairing takes longer than two minutes.
4. MacLink saves a new pairing key in each Mac’s login keychain for future connections. Each Mac remembers one peer. To change peers or swap roles, revoke trust in Connections first. If one Mac was offline or pairing saved a record on only one side, revoke trust wherever the old record remains, then pair again.
5. Grant the permissions below on both Macs. In MacLink’s Control Center (控制中心), check that sharing is on. Pause sharing on both Macs before changing the direction or selecting displays, then re-enable it on both Macs.

### Permissions

Open Local Permissions (本机权限) in Connections (连接管理) or Preferences (偏好设置) on **each Mac**.

- Click **申请权限** (Request Permission) for Device Control and Data Access (设备控制和数据访问, called Accessibility or 辅助功能 on earlier macOS versions) and Input Monitoring (输入监控). The former lets MacLink apply input from its peer. The latter detects edge crossings and the emergency shortcut.
- Follow the system prompts. MacLink checks for changes for 30 seconds and refreshes when you return to the app. If a prompt fails to appear, click **打开设置** (Open Settings).
- If MacLink is missing from the system list, click **复制路径** (Copy Path) in MacLink. Click **+** under the system list, press ⇧⌘G, paste the path and press Return. Select the current MacLink.app. Use **在访达中显示** (Show in Finder) to check its location.
- If macOS asks you to reopen the app, or if the system switch is on but MacLink still reports missing access, quit with ⌘Q. Reopen the same copy and click **重新检查** (Check Again).
- Since 1.0.2, MacLink checks Accessibility, Input Monitoring and the ability to post keyboard and mouse events (发送键鼠事件) separately. All three must pass. Accessibility may show **已允许** (Allowed) while event posting is still unavailable. If only event posting is missing, request access on that row. macOS may use the same settings page for both checks.

### Displays and switching

- Pause sharing on both Macs. On the controller, choose the direction of the receiver or drag its screen into position. **本机显示器** selects the display you leave. **对端显示器** selects the display you enter. You can also choose the receiving display on the receiver. Use macOS System Settings to arrange displays attached to the same Mac.
- In **自动** (Automatic) mode, version 1.0.8 and later let you cross any exposed edge facing the receiver. With two displays stacked vertically and the receiver on the right, both right edges work. Bright lines mark the available edges. The seam between local displays stays available for local movement.
- To use just one edge, select a specific display. For example, if an external display sits above the built-in display, use its top edge to reach a Mac above it. To switch left or right, you can choose either display. Unplugging the selected display resets the choice to Automatic. Verify the layout and enable sharing again.
- On the receiver, Automatic mode places the pointer on the outermost display facing the controller. You can return through any exposed edge facing the controller and land on the display you left.
- Release all keys and mouse buttons, push the pointer against a highlighted edge and hold it there for 100 ms by default. You can also click **切到对端** (Switch to Peer) in Control Center. Both Macs must enable sharing, and the receiver must acknowledge the switch. Check **连接管理 → 诊断记录** (Connections → Diagnostics) for requests, cancellations and acknowledgements.
- On the receiver, you can move across extended displays, click, drag, scroll, type and use modifier keys. The pointer lands 24 points inside the edge. To prevent an immediate bounce back, move another 12 points inward or wait 0.4 seconds after the first movement before pushing back through the edge. Emergency return works immediately.
- Since 1.0.5, switching works with MacLink in the background. Once the receiver confirms, the controller parks its local pointer at a **正在控制对端** (Controlling Peer) banner near the top of the selected display. Returning, pausing, disconnecting or changing the display layout removes the banner and releases the pointer.
- **Control + Option + Esc** returns control locally and pauses sharing. After a temporary network interruption, MacLink reconnects and resumes sharing by default once authentication succeeds. The pointer stays local. After a manual pause or emergency return, enable sharing in Control Center on the affected Mac. To start manually every time, turn off **连接已信任设备后自动开启键鼠共享** in Preferences.
- Since 1.0.7, Secure Input and an occasional input monitoring timeout pause input and clipboard sharing. Version 1.0.12 also pauses them during screen lock, display sleep and system sleep. With automatic sharing enabled, recovery requires an authenticated connection, an awake and unlocked Mac, valid permissions, Secure Input to end, and all keys and mouse buttons to stay released for one second. The pointer stays local. Click **取消自动恢复** to cancel. A second timeout within 30 seconds, revoked permissions or a changed display layout requires manual activation.
- Diagnostics shows local and remote pauses, recovery, session endings and latency spikes. MacLink keeps diagnostics in memory for the current run and excludes keystrokes and clipboard contents.

### Find the pointer

With 1.0.12 or later on both Macs, open **偏好设置 → 跨屏与输入 → 指针定位** (Preferences → Switching and Input → Pointer Highlight) on the controller.

| Setting | When the ring appears |
| --- | --- |
| 仅手动 · Manual | When you request it. |
| 跨屏时短暂显示 · Briefly on Switch (default) | For about one second when you switch Macs or return. |
| 始终显示 · Always Show | Throughout sharing, around the active pointer. The ring moves to the receiving Mac when you switch. |

While sharing, press **Control + Option + L** or choose **定位指针** (Find Pointer) from the MacLink menu bar. Use the menu if you assigned this shortcut to emergency return.

### Switch desktops on the receiver

Set up at least two Spaces or full-screen apps on the receiving display where the pointer is located. With 1.0.10 or later on both Macs, the controller sends an action and the receiver uses its own enabled shortcuts from Keyboard Shortcuts → Mission Control. MacLink falls back to system defaults when there is no custom binding and leaves system settings intact.

- **Swipe left or right to switch Spaces. Swipe up for Mission Control.** MacLink forwards three- and four-finger gestures while you control the receiver. Local gestures work as usual after you return, disconnect or quit. You can also hold Control and swipe horizontally with two fingers on the controller. Regular two-finger scrolling still works.
- Recognition of system desktop gestures is experimental on controllers running macOS 26 or 27. Other controller versions can use only the touches macOS delivers to MacLink. System gestures may still act locally. This limitation applies to the controller. For details on system event fields, see [noswoosh](https://github.com/mmathys/noswoosh) and [dockswipe](https://github.com/oomol-lab/dockswipe).
- Diagnostics shows the requested action and the receiver’s response. A response can indicate delivery, a disabled shortcut or a key in use. macOS may ignore a delivered shortcut, and there must be a Space in the requested direction. Receivers older than 1.0.10 use default shortcuts and cannot report results.
- If macOS handles a gesture locally or withholds touch data, use Control with a two-finger swipe. See [Apple’s trackpad settings](https://support.apple.com/guide/mac-help/mchlp1226/mac) and [gesture event guide](https://developer.apple.com/library/archive/documentation/Cocoa/Conceptual/EventOverview/HandlingTouchEvents/HandlingTouchEvents.html).

### Power, clipboard and login

- Smart Standby in **电源与唤醒** (Power and Wake) prevents idle system sleep. By default, it works only on AC power. To let the other Mac wake or turn off your displays, explicitly allow remote display control on this Mac. Power commands apply to the entire Mac. The display you select for switching determines where the pointer enters.
- To wake the receiver from an edge, enable automatic wake on the controller and allow display control on the receiver. Push against the edge while the receiving display is off. Unlock the receiver locally if it is locked. Automatic sharing can then resume. System sleep, a closed lid or a lost network connection may prevent the wake request from reaching it.
- With input sharing and text sync enabled on both Macs, MacLink syncs newly copied plain text up to 64 KiB per copy. It skips content copied offline and items marked concealed, transient, autogenerated or file-based. Sync stops if either Mac disables it, pauses sharing or enters Secure Input.
- Use the menu bar to return, pause, open Control Center or quit. On macOS 13 or later, enable launch at login in Preferences.

### Keyboard and mouse tests

| Scenario | What to check |
| --- | --- |
| Sharing enabled on only one Mac | Pushing against the edge keeps control on the controller. The receiver gets no input. |
| Switch and return | Test with MacLink and another app in the foreground in turn. Only the receiving pointer should move after switching. Return through the original edge and check the pointer position, typing and clicks on the controller. |
| Background use and gestures | Minimize MacLink and switch from another app. The foreground app should keep focus and the banner should appear on the chosen display. Control plus a horizontal two-finger swipe should switch the receiver exactly once. Test three- and four-finger gestures separately. |
| Everyday input | Type in a blank document on the receiver. Try Shift combinations, drag to select text and scroll. Check focus and input on both Macs. |
| Emergency return | While dragging a selection on the receiver, press Control + Option + Esc on the controller. Release the buttons and modifiers. The drag should end and local typing should work immediately. |
| Connection loss | Disconnect or quit the controller during remote use. The receiver should release forwarded keys, modifiers and buttons. Local control should return. If macOS has yet to report a network loss, heartbeat detection takes about 5–6 seconds. Emergency return is immediate. |
| Permissions and Secure Input | Focus a password field and verify that input and clipboard sharing pause. Leave the field and release all keys to test recovery. Cancelling recovery or revoking permissions should keep sharing paused. |

### Network tests

| Scenario | Procedure and interpretation |
| --- | --- |
| Same Wi-Fi network | Turn off peer-to-peer Wi-Fi (P2P) on both Macs. Establish a baseline for Bonjour discovery, replies in both directions and the network interface in use. |
| Different Wi-Fi networks with a route between them | Turn off P2P on both Macs and record discovery and connectivity separately. A multicast boundary can prevent discovery. |
| Isolated Wi-Fi networks | Use two networks you have permission to test. Independently verify IP isolation and rule out other paths. Compare results with P2P off and on at both ends. Check which interfaces carry traffic in both directions. Different SSIDs, failed discovery or an enabled checkbox alone cannot establish isolation or prove a P2P path. Record “path unconfirmed” if the evidence is inconclusive. |
| No internet access | Repeat on a network that already lacks internet access. Record replies and active interfaces on both Macs. |
| Reconnection | Restart the controller’s listener, switch networks or put one Mac to sleep and wake it. Measurements should clear on disconnect and counters should restart on reconnection. After key rotation, the old key should fail to reconnect. |

If discovery takes longer than 15 seconds, check roles, the key, both P2P settings, Local Network permissions and incoming connection prompts. The receiver keeps browsing. Expand Diagnostics for connection or authentication errors. MacLink leaves routing, DNS and network interface settings intact.

### Build and test

Use the Xcode toolchain on macOS.

```sh
./build.sh
./test.sh --bonjour --stress
open build/MacLink.app
```

`build.sh` produces a universal app and ZIP. It uses ad hoc signing by default. Set `MACLINK_SIGN_IDENTITY` to select a local certificate. The published test build uses Apple Development signing. For distribution, use a Developer ID Application certificate and Apple notarization. The script submits the app to Apple and staples the ticket only when you set `MACLINK_NOTARY_PROFILE`.

`test.sh` covers display geometry, disconnects and loopback communication. Add `--bonjour` for local discovery, encrypted connections and simulated input. Add `--stress` for 30 simulated round trips between displays and 20 reconnection cycles. Tests use isolated temporary pasteboards and in-memory pairing records.

### Implementation and test coverage

- Both Macs run the same SwiftUI app. MacLink advertises and discovers services with Bonjour, locates the service using the current session key and authenticates with a TLS 1.2 pre-shared key through Network.framework. Each Mac sends numbered heartbeats and checks replies independently. The handshake timeout is 12 seconds. Once connected, the reply timeout is 5 seconds. The receiver retries after 0.5 seconds, increasing the delay to 8 seconds after repeated failures. Successful authentication resets the delay.
- Development used Apple silicon, macOS 27.0.1 and Xcode 27.1. The deployment target is macOS 12.0. Testing on physical Intel hardware and the minimum supported OS is still pending.
- In a version 0.1 test on the same Wi-Fi network with P2P off, 32 replies over `en0` had a median latency of 12.71 ms and a 95th percentile of 158.80 ms. In a separate run with P2P allowed, 54 replies over `awdl0` had a median of 5.29 ms and a 95th percentile of 26.37 ms.
- The 1.0 series uses frame protocol v3. Run matching versions on both Macs. Local tests use real TLS and Bonjour with simulated input devices. They cover mutual confirmation, key rotation, trust recovery, activation on both Macs, switching handshakes, coordinates, local display seams, external display selection, clicks, drags, keyboard input, scrolling, emergency return, Secure Input, permission loss, input release after disconnect, clipboard round trips and repeated switching. System permission prompts, input feel across two physical Macs, display power transitions, Intel hardware and a two-hour stability run still need hands-on testing.
- The receiver tracks held keys and mouse buttons in its own process. It releases them on normal exit or connection loss. A forced termination of the receiver prevents that cleanup.

The networking implementation draws on Apple’s [peer-to-peer example](https://developer.apple.com/documentation/network/building-a-custom-peer-to-peer-protocol) and [includePeerToPeer documentation](https://developer.apple.com/documentation/network/nwparameters/includepeertopeer).

[Back to top](#maclink) · [简体中文](#简体中文)
