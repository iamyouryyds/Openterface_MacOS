# Openterface macOS 简体中文补丁包

把官方 [Openterface_MacOS](https://github.com/TechxArtisanStudio/Openterface_MacOS) 变成中英双语：系统语言是简体中文时显示中文，其他语言仍是英文。使用 Xcode 的 String Catalog（`.xcstrings`），不硬改界面文案。

当前对应官方版本：**v2.2**（tag `v2.2`）。

## 文件

| 文件 | 作用 |
|---|---|
| `zh-Hans.json` | 语言包本体：`英文原文 → 中文`。`Localizable` 是界面文字，`InfoPlist` 是权限弹窗等 Info.plist 文字 |
| `code-rules.json` | 代码改动规则：每条是“某文件里的一行原文 → 改后内容”，用于把非字面量的界面字符串包成 `String(localized:)` |
| `apply.py` | 打补丁脚本（可重复执行） |

`apply.py apply` 做三件事：
1. 在 `project.pbxproj` 里注册 `Localizable.xcstrings` / `InfoPlist.xcstrings`，并把 `zh-Hans` 加入 `knownRegions`；
2. 按 `code-rules.json` 改代码（按整行内容匹配，不依赖行号）；
3. 用 `zh-Hans.json` 生成 `openterface/Localizable.xcstrings` 和 `openterface/InfoPlist.xcstrings`。

## 官方更新后如何重新打补丁（交给 AI 执行即可）

在官方新版本的源码根目录执行：

```bash
git fetch upstream --tags && git checkout -b zh-Hans-<新版本> <新版本tag>
git checkout zh-Hans -- zh-Hans-patch     # 取回补丁包目录
python3 zh-Hans-patch/apply.py apply      # 退出码 0=全部命中，2=有规则未命中
python3 zh-Hans-patch/apply.py check      # 编译并导出全部字符串，退出码 3=有缺译
```

### 1. `apply` 报“未命中”

说明官方改了那一行。打开对应文件，找到同一处界面文字的新写法：
- 仍是纯显示用的字符串 → 按新代码更新该规则的 `old`/`new`；
- 已被删掉，或官方已改成 SwiftUI 字面量（会被自动提取）→ 删除该规则。

### 2. `check` 报缺译

缺译条目写在 `zh-Hans-patch/untranslated.json`。逐条翻译后合并进 `zh-Hans.json` 对应分组，再执行 `apply` 和 `check`，直到输出“全部可本地化字符串均已有中文”。

翻译要求：
- 键必须与 `untranslated.json` 中完全一致（包括 `%@`、`%lld`、`%.2f`、`\n`）。
- 中文里的占位符种类和数量要与英文一致；参数顺序需要调换时用 `%1$@`、`%2$lld` 这种带序号写法。
- 按键名、协议名、示例值保持英文原样（如 `Ctrl`、`Enter`、`RDP`、`gpt-4o-mini`），值写成与键相同即可。
- 统一术语见下文。

### 3. 界面上仍有英文

`check` 只能发现 SwiftUI 字面量和已包裹的字符串。如果运行后界面上还有英文，通常是代码把字符串放在变量、`return "..."`、`NSMenuItem(title:)`、`NSAlert` 里。处理方法是在 `code-rules.json` 加规则，把该字面量改成 `String(localized: "...")`，然后在 `zh-Hans.json` 加译文。

**不要包裹以下字符串：**
- 日志、`throw NSError` 的内部错误、HTTP 头、文件名、UserDefaults 键；
- 发给 AI/MCP 客户端的文字（提示词、MCP 工具返回值）；
- 会被代码拿去比较的字符串（如 `WCHISPManager` 的 `statusMessage` 被 `contains("failed")` 判断）。确需翻译时，比较的两边要一起包裹；
- 枚举 `rawValue`（可能被持久化）。应在显示处改成 `Text(LocalizedStringKey(x.rawValue))`，并把所有 rawValue 加进 `zh-Hans.json`（这类键不会被 `check` 自动发现）。

### 4. 构建与验证

```bash
xcodebuild build -project openterface.xcodeproj -scheme openterface -configuration Debug \
  -derivedDataPath build/dd CODE_SIGN_IDENTITY="-" CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM=""
open -n build/dd/Build/Products/Debug/openterface.app --args -AppleLanguages '(zh-Hans)'
```

打开主菜单、设置的每个分页、工具栏提示，确认是中文；再用 `-AppleLanguages '(en)'` 启动，确认英文界面没被改坏。

### 5. 提交

补丁结果和 `zh-Hans-patch/` 一起提交到 `zh-Hans` 分支，并打 tag `<新版本>-zh-Hans`。

## 统一术语

| 英文 | 中文 |
|---|---|
| Target | 目标机 / 目标 |
| Host | 主机 |
| OK | 好（macOS 标准按钮文字） |
| View（菜单） | 显示（与 macOS 系统菜单一致；`AppDelegate` 靠它定位“显示”菜单） |
| Absolute / Relative (HID) / Relative (Events) | 绝对模式 / 相对模式 (HID) / 相对模式 (事件) |
| Yes / No | 是 / 否 |
| Firmware | 固件 |
| Flash | 刷写 |
| Baudrate | 波特率 |
| Macro | 宏 |

## 有意不翻译的部分

- 日志、调试输出、AI 提示词、MCP 工具返回给 AI 的文字；
- WCH 刷写页的状态文字（代码用英文 `failed` 判断成败）；
- 音频状态、拍照/录像状态等由 Manager 内部生成的文字（旧中文版也未翻译）。
