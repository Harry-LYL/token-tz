# 用量与时区 Windows 2.0.0 便携预览版

Windows 10/11 x64。运行说明见 [00-先读我.html](00-先读我.html)。分发文件位于相邻 dist 下的 TZSync-2.0.0-Windows-x64.zip。安装包只含运行文件、两份说明和离线验证页，交接以 00-AGENTS-先读交接.md 开头。

## 2026-12-15 验证

- Electron 45.7.0 内置 Node 24.23.0 下共 30 项回归通过。17 项覆盖代理连接、系统时区安全与 Windows 命令参数，9 项覆盖采集与一致性，4 项覆盖轮播、资源、设置和屏幕几何。真实系统写入、还原和子命令行使用模拟进程测试。见 [测试记录](verification/tests.txt)。
- Wine 11 x64 隔离环境中，用增加验证日志和定时退出的副本实际启动 Windows 图形进程。禁用可用代理的测试场景下，模拟记录汇总 174，主窗口、IPC、灵动岛通过。[图形进程记录](verification/windows-gui.txt)与[运行截图](verification/Wine-无代理测试.png)保留了当时只显示近七天 127 的界面。图形进程测试副本不随包分发。
- 复验正式 ZIP 共 234 个文件，在带中文及空格的目录解压。直接用发布程序的 Node 运行模式在 Wine 中读取三家模拟回执，174 与同版 macOS 采集器相同，Windows 本机接口桥接加载成功。只读代理实测为新加坡，出口 IP 分流不同，正确降为参考钟。解压出的主进程、预加载与渲染代码另由 macOS 同版本 Electron 做交互测试，使用合成数据和模拟时区。见 [ZIP 复核](verification/zip-readback.txt)。
- 未签名。尚未在原生 Windows 验证系统写入还原、启动项、实际托盘交互、Alt 触发及多屏缩放。Windows 系统组件与 Wine 的行为可能不同。
- [主窗口](verification/主窗口-模拟数据.png) · [灵动岛](verification/灵动岛-模拟数据.png) · [角色选择](verification/托盘样式-模拟数据.png) 均为模拟数据。

## 重新构建

从 windows 目录执行，构建依赖放在明确创建的独立工作目录。Electron 45.7.0 官方 win32-x64 ZIP 的 SHA-256 为 911cf1d9f6f0af55971f53a3e316b5c22706eaba6c54095f976446932c3cfd82。ccusage 为官方 @ccusage/ccusage-win32-x64 20.1.3，摘要在 usage/collector.cjs。icons 已从相邻 macOS 项目导出，只有更新原画时才需要使用 Swift 重建。

```sh
set -eu
builddir="$(mktemp -d)"
printf '{"name":"tzsync-build","private":true}\n' > "$builddir/package.json"
npm install --prefix "$builddir" --ignore-scripts --os=win32 --cpu=x64 koffi@3.5.0 resedit@3.1.1 pe-library@2.0.3
curl -fL https://github.com/electron/electron/releases/download/v45.7.0/electron-v45.7.0-win32-x64.zip -o "$builddir/electron.zip"
echo "911cf1d9f6f0af55971f53a3e316b5c22706eaba6c54095f976446932c3cfd82  $builddir/electron.zip" | shasum -a 256 -c -
unzip -q "$builddir/electron.zip" -d "$builddir/win32-x64"
swiftc tools/Render.swift ../app/TZSyncMenu/Companion*.swift -o "$builddir/render"
"$builddir/render" "$PWD/icons"
TZSYNC_TEST_CCUSAGE="$PWD/../../Token&Boss/ccusage" node --test tools/model.test.cjs engine/*.test.cjs usage/tests/*.test.cjs
node tools/stage.cjs "$builddir" "$builddir/TZSync-2.0.0-Windows-x64"
python3 tools/release.py "$builddir/TZSync-2.0.0-Windows-x64" "$builddir/dist"
```

桌面交互回归可用同版本 Electron 启动 tools/smoke.cjs，依次传入解压后的 resources/app 与独立截图目录。tools/nativecheck.cjs 仅供含三家固定合成日志的 Windows 隔离测试环境，从应用根目录运行。
