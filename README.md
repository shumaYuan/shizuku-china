# shizuku兼容

> KernelSU 模块
> 简介：模块自带 Shizuku，装上就能用，不需要你自己安装或打开 Shizuku

一个**真的会给应用发 Shizuku 权限**的模块，不是空壳子。
模块内置官方 Shizuku（v13.6.0，Apache-2.0），首次开机自动安装、以 root 自动启动、被杀自动拉回；
权限在 Shizuku 启动前就写好，所以永远不会弹授权框。WebUI 里逐个应用开关，列表带应用名、包名和图标。

---

## 一、它到底做了什么

Shizuku 的"授权"并不是它自己发明的一套开关，本质是**把下面这个运行时权限授予目标应用**：

```
moe.shizuku.manager.permission.API_V23
```

这个权限由 Shizuku 客户端（`moe.shizuku.privileged.api`）声明，`protectionLevel="dangerous"`，
所以它可以被 `pm grant` / `pm revoke`。Shizuku 自己在授权页面点"允许"时，内部执行的就是
`grantRuntimePermission(packageName, API_V23, userId)`；点"拒绝"就是 `revokeRuntimePermission`。

模块做的事就是把这**两层**都自动化：

**第一层：让 Shizuku 服务真的跑起来**

- 模块包里直接带了官方 Shizuku 安装包（`shizuku/shizuku.apk`，原样未修改）。
- 首次开机如果系统里没有 Shizuku，模块用 `pm install` 自己装上（APK 先复制到
  `/data/local/tmp` 再装，绕开 `/data/adb` 只有 root 可读的限制）。
- 装好后用 Shizuku 自己的启动器 `libshizuku.so --apk=<base.apk>` 以 **root** 身份启动服务，
  不需要你打开 Shizuku 的界面。
- 常驻守护每 60 秒看一眼：服务被关掉、被系统杀掉、被清理软件干掉，都会自动拉回来。
- 所以：**你不需要装 Shizuku，也不需要开着 Shizuku**，装完模块重启就能用。

**第二层：把权限提前发给应用**

1. **找出需要授权的应用**：扫描所有已安装应用，只挑出在清单里声明了 `API_V23` 的那些
   （只有真正对接了 Shizuku 的应用才会声明它，所以不会误伤普通应用）。
2. **授权**：以 KernelSU 的 root 身份执行
   `pm grant --user 0 <包名> moe.shizuku.manager.permission.API_V23`。
3. **开机时机**：在 `late_start service` 阶段就把权限写好，然后才启动 Shizuku；
   Shizuku 启动时从运行时权限里读到"已授权"，所以**不会弹授权框**。
4. **保持**：常驻守护每 60 秒校验一次，应对新装应用、系统自动回收权限、Shizuku 被卸载等情况
   （Shizuku 被卸载会重新装回内置版本）。

### 为什么改完要"重启 Shizuku"

Shizuku 只在**启动时**读取一次权限状态并缓存在内存里（源码 `ShizukuConfigManager`），
运行期间不会监听权限变化。所以在 Shizuku 已经跑着的时候改授权，需要让它重启一次才能同步
——这也是模块里那个"重启 Shizuku"按钮存在的原因（默认改完 1.6 秒后自动重启一次）。

---

## 二、安装

- **KernelSU**：管理器 → 模块 → 从本地安装 → 选择 `shizuku-compat-v2.1.5.zip` → 重启手机。
- **不需要另外安装 Shizuku**：模块自带，第一次开机会自动装好并启动。
- **Magisk 20.4+**：同样可以直接刷入（自带 `update-binary`）。
- 安装只需要 KernelSU 的 root 权限，模块脚本全部以 root 执行，**用临时 root 会话也可以**。

> 模块本身不提供 root，它是"用 root 去发 Shizuku 权限"。

---

## 三、使用

打开方式：KernelSU 管理器 → 模块 → shizuku兼容 → **打开**（WebUI）。

| 开关 | 作用 |
| --- | --- |
| 启用自动授权 | 总开关。关掉后不再自动补授权，已有的不动 |
| 新应用默认同意 | 没单独设置过的应用，自动加入名单并授权（"默认同意"） |
| 授权后重启目标应用 | 让目标应用重新连 Shizuku，权限马上生效 |
| 改动后自动重启 Shizuku | 改完等 1.6 秒自动重启 Shizuku 同步（关掉则显示黄色提示条手动重启） |
| 开机自动启动 Shizuku | 重启后自动装好并以 root 拉起 Shizuku，不用手动开 |
| 常驻保活 | Shizuku 被关掉 / 被系统杀掉，下一轮（≤60 秒）自动拉回来 |

- 列表里每一行是：图标 + 应用名 + 包名 + 授权状态 + 开关。
- 标题栏右上角两个图标：刷新列表（↻）和运行日志（≡）。
- "应用"这一行右侧的"全选 / 全不选"可以一次性处理。
- 底部两个按钮：立即授权、重启 Shizuku。
- 再下面是"如何了解开发该模块"，点一下会用系统默认浏览器打开仓库地址。
- 页面最上面有一条"赞赏码"，点一下弹出支付宝 / 微信两二维码；进页面时的弹窗可在里面选"不再提示"。
- 模块卡片上的"执行"按钮（`action.sh`）等于"立即授权"。

### 数据位置

```
/data/adb/shizuku_compat/
├── state/
│   ├── enabled          总开关 0/1
│   ├── auto_new         新应用默认同意 0/1
│   ├── restart_app      授权后重启目标应用 0/1
│   ├── auto_sync        改动后自动重启 Shizuku 0/1
│   ├── pending_sync     是否有改动待同步
│   ├── interval         守护轮询间隔（秒）
│   └── apps/<包名>       单个应用的开关 0/1
├── icons/               图标缓存（PNG）
└── module.log           运行日志
```

想手动改也可以，改完在 WebUI 点"立即授权"或者重启手机即可。

### 换成自己的仓库和赞赏码

只改 `webroot/config.js` 一个文件：

```js
window.SHIZUKU_COMPAT = {
  repo: 'https://github.com/你的名字/shizuku-compat',   // 留空则按钮只提示"还没填"
  donate: [
    { label: '支付宝', src: 'donate/alipay.png' },
    { label: '微信',   src: 'donate/wechat.png' }
  ]
};
```

把两张赞赏码图片放进 `webroot/donate/`，文件名对上就会在页面底部显示；图片不存在时整块自动隐藏。

---

## 四、模块结构

```
shizuku-compat/
├── module.prop                    模块信息
├── customize.sh                   安装脚本（建目录、设权限）
├── service.sh                     late_start：尽早授权
├── boot-completed.sh              开机完成：补一次 + 拉起守护
├── uninstall.sh                   卸载：停守护、清数据
├── action.sh                      模块"执行"按钮
├── shizuku/
│   ├── shizuku.apk                官方 Shizuku v13.6.0（原样，Apache-2.0）
│   ├── LICENSE                    Apache License 2.0 全文
│   └── NOTICE                     来源与署名说明
├── bin/
│   ├── lib.sh                     公共函数（探测、授权、安装/启动/保活 Shizuku）
│   ├── webui.sh                   WebUI 后端入口
│   ├── daemon.sh                  常驻守护
│   └── probe.jar                  dex：应用名 / 图标 / 授权状态探测
├── webroot/                       WebUI
│   ├── index.html / style.css / app.js
│   ├── config.js                  仓库地址、赞赏码配置（只改这里）
│   └── donate/                    放 alipay.png / wechat.png
├── src/shizukucompat/Probe.java   probe.jar 的源码
├── tools/build-dex.sh             重新编译 probe.jar 的脚本
└── META-INF/                      Magisk 兼容安装器
```

`probe.jar` 通过 `app_process` 运行，用系统的 `PackageManager` 拿到真实的应用名、
UID 和图标（渲染成 96×96 PNG），比解析 `dumpsys` 文本可靠得多。
如果它因为机型 / SELinux 原因跑不起来，模块会**自动降级**：改用 `dumpsys` 找应用、
用包名当标题、用首字母色块当图标，**授权功能不受影响**。

重新编译 dex（在电脑上，需要 JDK 8+ 和 [r8](https://maven.google.com/web/index.html#com.android.tools:r8)）：

```sh
sh tools/build-dex.sh /path/to/r8.jar /path/to/android.jar
```

---

## 五、常见问题

**Q：为什么列表里只有几个应用？**
A：只显示在清单里声明了 `moe.shizuku.manager.permission.API_V23` 的应用。没有对接 Shizuku 的
应用不会出现在这里，给它授权也没有意义。

**Q：我根本没装 Shizuku，能用吗？**
A：能。模块自带官方 Shizuku，第一次开机会自动装好并启动，你不需要去装、也不需要打开它。

**Q：我把 Shizuku 关掉 / 强停了，会怎样？**
A：守护进程 60 秒内会自动把它拉回来（"常驻保活"开着的话）。就算你把 Shizuku 卸载了，
模块下一轮也会把内置的那份重新装上。

**Q：授权了，应用还是提示"未授权"？**
A：两种可能：① Shizuku 服务没在跑（点一下"启动/重启 Shizuku"）；② Shizuku 是在授权之前
启动的，内存里还是旧状态。点一下"重启 Shizuku"（或打开"改动后自动重启 Shizuku"）即可。

**Q：状态显示"已授权"但应用用不了？**
A：先看 Shizuku 是否在运行（状态卡第一张）。模块会把服务拉起来，但如果应用本身不支持
Shizuku，发权限也没有意义。

**Q：点"重启 Shizuku"提示是 adb 方式启动的？**
A：如果你平时是用 adb / 无线调试启动 Shizuku（服务以 shell 身份运行），模块不会用 root
把它顶掉——那样会把你的 Shizuku 换成 root 模式。这种情况请在 Shizuku 应用里点一下重启，
它同样会重新读取权限。**Shizuku 没在运行时**点这个按钮，才会以 root 方式把它拉起来。

**Q：支持多用户 / 工作资料吗？**
A：默认只处理用户 0。工作资料里的应用需要单独处理，可以在 `bin/lib.sh` 的 `pm grant` 里
加 `--user <id>`。

**Q：卸载模块会把权限收回去吗？**
A：不会。卸载只停守护、删配置，已经发给应用的 Shizuku 权限保留，避免影响你正在用的应用。
要收回，在 Shizuku 自己的授权列表里关掉，或者 `pm revoke`。

**Q：日志在哪？**
A：`/data/adb/shizuku_compat/module.log`，WebUI 右上角 ≡ 也能直接看。

---

## 六、更新日志

**v2.1.5**

- 新增**桌面版控制台**：模块内置一个 13 KB 的应用（`app/shizuku-compat-app.apk`），刷入后自动装到桌面，点开就是和 WebUI 一模一样的页面。
- 桌面版不依赖 Shizuku：它直接向 KernelSU 要 root，再跑模块里的 `webui.sh`，和模块 WebUI 共用同一个数据目录，两边状态天然同步。
- 桌面版首次打开会弹一次 root 授权，允许后就能用；页面打包在 APK 内（assets），不依赖 `/data/adb` 权限。
- 页面底部新增「了解 Shizuku」：可跳转获取 Shizuku 源代码，或直接用 root 把内置的官方 13.6.0 装到桌面。
- 页脚增加版权说明：本模块完全由 Shizuku 改编而成，内置包遵循 Apache-2.0。

**v2.1.0**

- 隐藏桌面图标改成关闭包内所有 Activity / Alias，并重启桌面试一次，解决只关一个入口导致图标残留。
- 新增全屏「请稍候」等待层：执行命令期间盖住页面，三个点依次呼吸，完成后原位返回，不再整页闪。
- 授权、启动等慢操作继续后台执行，等待层只做视觉反馈。

**v2.0.9**

- 修 WebUI 显示「已授权 0 / 20」：root 下 `app_process` 的 `checkPermission` 会因 USER_NULL 全部返回 DENIED，改成直接读系统权威记录（`/data/system/users/*/runtime-permissions.xml`、`packages.xml`）来回填授权状态。
- 修「Shizuku 明明在跑，页面显示未运行」：服务检测改成 `pidof` → `ps` → `service list` 三级兜底。
- 安装后默认隐藏 Shizuku 桌面图标（`hide_icon`，默认开），包和 ContentProvider 保留；桌面残留的旧快捷方式长按删一次即可。
- 「启动 Shizuku / 立即授权」挪到页面顶部。
- 打开页面先用上次状态垫底，状态加 20 秒缓存，不再黑屏等十几秒。
- 授权、重启、全选等慢操作全部丢后台，点完立刻响应。

**v2.0.1**

- 内置 Shizuku 的安装改成三种方式依次尝试：stdin、`/data/local/tmp` 临时文件、跳过校验，失败原因写日志；签名不一致时先卸载旧包再装。
- 新增「诊断 / 一键修复」。
- 启动器不再只认系统解压的 native 库目录：模块内置 arm64 / arm / x86_64 / x86 四个 `libshizuku.so`，自动放到 `/data/local/tmp` 启动，并依次试 `--apk=路径`、`--apk 路径`、经 `su` 三种方式。
- 应用列表三源并集（dex 探针 + `dumpsys package` + `packages.xml`）；授权 / 撤销覆盖所有用户。
- 页面进场动效；「不再提示」后不再弹提示。

**v2.0.0**

- **模块自带 Shizuku**：内置官方 v13.6.0（Apache-2.0，原样未修改），首次开机自动安装。
- 开机自动以 root 启动 Shizuku，不需要用户安装或打开 Shizuku。
- 新增「常驻保活」：Shizuku 被关掉、被系统杀掉，60 秒内自动拉回。
- 新增「开机自动启动 Shizuku」开关。
- 安装 APK 前先复制到 `/data/local/tmp`，避开 `/data/adb` 权限限制；带并发锁，避免重复安装。
- WebUI 状态卡与提示条改成"内置 Shizuku"的说法，未运行时按钮自动变成「启动 Shizuku」。

**v1.2.0**

- 首页最上方新增"赞赏码"横条，点一下随时打开赞赏码（支付宝 / 微信两张）。
- 进入 WebUI 自动弹一次赞赏码：
  - 点"不再提示"→ 以后永远不弹（`/data/adb/shizuku_compat/state/donate_never`）；
  - 点"取消"→ 之后每打开两次弹一次（`state/donate_count` 计数，奇数弹）。
- 弹层加了最大高度与滚动，小屏手机也不会把按钮顶出屏幕。
- 赞赏码图片换成高清扫图（白底方图，扫得动）。

**v1.1.0**

- 新增底部"获取源代码"按钮，点击调用系统默认浏览器打开仓库（`am start`）。
- 新增"赞赏作者"模块，放 `webroot/donate/alipay.png`、`wechat.png` 即显示，没有则自动隐藏。
- 列表读取改成流式输出：应用多、图标大时不再报 `printf: Argument list too long`。
- 图标 base64 总量加了 100KB 上限，超出的应用自动用首字母色块，避免整包 JSON 过大。
- 读取失败时，两张状态卡和 App 列表都会给出明确提示，并提示去右上角看日志。

**v1.0.0**

- 首个版本：开机自动授权、逐应用开关、WebUI、重启 Shizuku 同步。

---

## 七、说明

- 做两件事：把 Shizuku 服务跑起来（用官方 APK，不修改）+ 把权限按你的选择发给应用。不修改系统、不注入进程、不联网。
- 内置的 Shizuku APK 来自 https://github.com/RikkaApps/Shizuku ，遵循 Apache License 2.0，
  许可证全文与署名见 `shizuku/LICENSE`、`shizuku/NOTICE`。
- 用的都是系统公开命令（`pm`、`dumpsys`、`am`）和公开的 `app_process` 机制。
- 不同机型 / ROM 的 `pm` 行为可能有差异，遇到问题先看运行日志。

