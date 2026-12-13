# SwiptFloat — 越狱 iPhone 悬浮按钮跑 Swipt JS

在 SpringBoard 上挂一个可拖动的悬浮按钮：

- **轻点** → 运行 `script.js`
- **长按** → 弹出菜单：运行 JS / 查看服务状态 / 刷新状态
- **按钮右上角角标** → 实时显示后台 service 状态颜色：绿=运行中、黄=启动中、红=失败、灰=已停止/未连接

JS 不是发给 swiplet，而是直接调用 Swipt 设备端的 MCP `/mcp` 接口的 `js` 工具；
服务状态走同一端口的 gRPC-Web `ListSwiplets` 接口。
（源码依据：Swipt `internal/api/mcp.go`、`internal/api/swiplets.go`、`internal/api/publish.go`、`internal/api/server.go`、`Swipt/Developer/DeveloperSettings.swift`、`internal/proto/swiplets.proto`）。

## 能显示哪些「运行状态」

Swipt 的"运行状态"有三层，本项目覆盖了其中两层：

| 层 | 内容 | 显示方式 |
|---|---|---|
| ① 后台 service 状态 | `stopped/starting/running/failed`、启用与否、错误信息 | ✅ 角标颜色 + 长按「查看服务状态」详情 |
| ② 单次 action 执行 | 日志流 / 流式输出 / 最终返回值 | ❌ 需持续订阅 `CallAction`（server-streaming），骨架未做 |
| ③ 悬浮按钮脚本状态 | 运行中 / 成功 / 失败 + 输出 | ✅ 按钮半透明 + 状态气泡（原有） |

> 注意：只有 manifest 里声明了 `service` 的 swiplet 才有第①层状态；
> 纯 action 类 swiplet 会显示「无后台服务」。第②层若需要，可在 `SFServiceStatus` 旁加一个
> gRPC-Web `CallAction` 订阅客户端，把日志行实时喂给 `showStatus:`。

## 环境

- iPhone X (A11) / iOS 16.7.16 / palera1n rootless / ElleKit
- 编译：GitHub Actions 云端 macOS（无需本地 Mac），或本地 macOS + Theos + iOS 16 SDK
- Swipt 已安装，且「开发者设置 → Local Network」已开启

## 云端编译（推荐，无需 Mac）

仓库已带 `.github/workflows/build.yml`，推送后自动在云端装 Theos + iPhoneOS16.5 SDK 并打包。

1. 在 GitHub 网页新建一个**空仓库**（public 或 private 均可，不要勾 README/license）。
2. 在工作区根目录运行（把 URL 换成你的仓库地址）：
   ```powershell
   .\push-to-github.ps1 -RepoUrl "https://github.com/<用户名>/<仓库名>.git"
   ```
   首次推送会弹浏览器做 GitHub 认证。
3. 打开仓库的 **Actions** 页，等 `Build SwiptFloat deb` 跑完（约 3–8 分钟）。
4. 在成功那次运行页面底部 **Artifacts** 下载 `swipfloat-rootless-deb`，解压得 `.deb`。
5. 传到手机安装（rootless 自动落到 `/var/jb/`）：
   ```
   dpkg -i com.pcxx.swipfloat_*.deb
   killall -9 SpringBoard
   ```

失败时下载 `build-log` artifact，里面是完整 `make` 输出。

## 本地 Mac 编译

`./build-on-mac.sh` 会自动检查 Theos / SDK / dpkg-deb 并打包（等价于 `make package`）。

## 编译安装

```bash
cd swipt-float-tweak
make package        # 生成 packages/com.pcxx.swipfloat_0.0.1_iphoneos-arm64.deb
# 传 deb 到手机：
dpkg -i com.pcxx.swipfloat_*.deb     # rootless 下自动落到 /var/jb/
killall -9 SpringBoard               # Makefile 的 after-install 也会做
```

respring 后右上角出现蓝色「S」按钮。

## 工作原理

1. **端口发现**：`SFConfig.m` 遍历 `/var/mobile/Containers/Data/Application/*/Library/Application Support/Swipt.sqlite`，
   从 `preferences` 表读出 `developerLocalPort`（随机 10000–49151）、`developerLocalToken`、`developerLocalAuthenticates`。
   读不到时回退到手动配置 `/var/jb/etc/swipt-float/config.plist`。
2. **状态读取**：`SFServiceStatus.m` 通过 gRPC-Web（`application/grpc-web+proto`）POST 到
   `/swipt.SwipletService/ListSwiplets`，内置极简 protobuf wire 解析器读出 status/error；
   每 5 秒轮询一次，聚合结果映射到角标颜色。
3. **MCP 握手**：`SFMCPClient.m` 按 Streamable HTTP / JSON-RPC 2.0：
   `initialize`（拿 `Mcp-Session-Id`）→ `notifications/initialized` → `tools/call` 的 `js` 工具。
   兼容 JSON 与 SSE 两种返回体；开启认证时带 `Authorization: Bearer <token>`。
4. **悬浮层**：`SFFloatingButton.m` 用全屏透明 window + `hitTest` 穿透，只有按钮吃触摸，
   支持拖拽并持久化位置；44pt 触控目标、Dynamic Type、无障碍标签。

## 先用电脑验证状态接口（不用编译 tweak）

`swipt_js_bridge.py` 新增 `--status`，直接走 gRPC-Web 列出所有 swiplet 的真实状态：

```bash
python swipt_js_bridge.py --host 192.168.x.x --port <端口> --status
# 开了认证时加 --token <token>
```

输出示例：

```
ID                          状态       启用     标题
ucfushi                     运行中     是       佛系
```

能列出状态，说明 tweak 的状态角标逻辑一定也能工作（同一接口、同一解析规则）。
解析器已用构造的 protobuf 字节流单测通过。

## 配置

把样例文件拷到手机并按需修改：

```bash
mkdir -p /var/jb/etc/swipt-float
cp script.js.example /var/jb/etc/swipt-float/script.js
# 如需手动指定端口/token（自动发现失败时）：
cp config.plist.example /var/jb/etc/swipt-float/config.plist
```

`script.js` 是点击按钮时执行的 JS，支持 top-level await 与 `import()` 加载 `@swipt/api`。
示例（`script.js.example` 里也有）：

```js
device.info()
// 读屏：
// console.log(await screen.text())
```

长按按钮弹出菜单：**运行 JS 脚本**（输入框执行临时 JS）、**查看服务状态**（每个 swiplet 的状态详情 + 错误）、**刷新状态**、**取消**。脚本输出/报错显示在按钮旁的气泡里。

## 已知限制与排错

- **读到端口但连不上**：确认 Swipt App 仍在运行、Local Network 开关是打开的；
  若开了 Authentication，token 必须与 Swipt 里一致（自动从 SQLite 读，或写进 config.plist）。
- **改过包才装上**：如果 ucfushi 用了 iOS 17 独有 API，通过 `js` 工具跑也会踩同样的运行时异常；
  这与悬浮层无关，需要换兼容 iOS 16 的 swiplet 或替换不兼容调用。
- **窗口层级**：`UIWindowLevelAlert + 1` 已避开状态栏交互区；若与某些越狱插件冲突，
  可在 `SFFloatingButton.m` 里调低 `windowLevel`。
- **进程内注入**：tweak 注入 SpringBoard，`js` 实际在 Swipt App 进程里执行（通过本地 HTTP 跨进程），
  所以 Swipt 进程被杀掉后按钮会报连接错误，重启 Swipt 即可。
