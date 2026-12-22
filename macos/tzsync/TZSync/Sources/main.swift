import Cocoa

let arguments = CommandLine.arguments
func hasFlag(_ flag: String) -> Bool { arguments.contains(flag) }

func emitJSON(_ payload: [String: Any]) {
    guard let data = try? JSONSerialization.data(withJSONObject: payload,
                                                 options: [.prettyPrinted, .sortedKeys]),
          let text = String(data: data, encoding: .utf8) else {
        print("{\"error\":\"encode failed\"}")
        return
    }
    print(text)
}

// 优先验证整条命令，混合其他参数时也不会误入授权、同步或卸载入口。
if arguments.dropFirst().contains("--save-preferences") {
    let result = Engine.shared.preferencesCommand(Array(arguments.dropFirst()))
    emitJSON(["ok": result.ok, "message": result.message])
    exit(result.ok ? 0 : 1)
}

// MARK: - root 助手（由 LaunchDaemon 调用）

if let idx = arguments.firstIndex(of: "--root-helper") {
    let dir = idx + 1 < arguments.count ? arguments[idx + 1]
        : FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/TZSync").path
    RootHelper.run(configDir: dir)
    exit(0)
}

// MARK: - CLI：只读检查

if hasFlag("--check") || hasFlag("--dry-run") {
    let engine = Engine.shared
    let detail = engine.detect()
    var payload: [String: Any] = [
        "system_tz": engine.systemTZ(),
        "env_tz": engine.envTZ() ?? NSNull(),
        "home_tz": engine.config.homeTZ,
        "installed": engine.config.installed,
        "agent_installed": engine.agentInstalled(),
        "agent_running": engine.agentRunning(),
        "menu_agent_installed": engine.menuAgentInstalled(),
        "menu_agent_running": engine.menuAgentRunning(),
        "auto_tz_enabled": engine.autoTZEnabled(),
        "last_tz": engine.config.lastTZ ?? NSNull(),
        "last_check": engine.config.lastCheck ?? NSNull(),
        "last_daemon_check": engine.config.lastDaemonCheck ?? NSNull(),
        "last_daemon_attempt": engine.config.lastDaemonAttempt ?? NSNull(),
        "last_daemon_error": engine.config.lastDaemonError ?? NSNull(),
        "last_source": engine.config.lastSource ?? NSNull(),
        "dry_run": hasFlag("--dry-run"),
    ]
    if let d = detail {
        payload["egress"] = [
            "ip": d.ip, "country": d.country, "city": d.city,
            "isp": d.isp, "tz": d.tz, "source": d.source,
        ]
        payload["would_apply_tz"] = d.tz
    } else {
        payload["egress"] = NSNull()
        payload["would_apply_tz"] = NSNull()
    }
    emitJSON(payload)
    exit(detail == nil ? 2 : 0)
}

// MARK: - CLI：安装/立即恢复菜单栏登录项（无需管理员权限）

if hasFlag("--install-menu-agent") {
    let ok = Engine.shared.installMenuAgent(startNow: true)
    emitJSON(["ok": ok,
              "menu_agent_installed": Engine.shared.menuAgentInstalled()])
    exit(ok ? 0 : 1)
}

// MARK: - CLI：安装 root 助手（一次性授权）

if hasFlag("--setup") {
    let engine = Engine.shared
    engine.captureOriginals()
    let (ok, message) = engine.runPrivilegedSetup()
    emitJSON(["ok": ok, "message": message,
              "helper_installed": RootHelper.isInstalled()])
    exit(ok ? 0 : 1)
}

// MARK: - CLI：执行一次

if hasFlag("--apply") {
    let engine = Engine.shared
    switch engine.syncOnce() {
    case .success(let d):
        emitJSON(["ok": true, "applied": d.tz, "ip": d.ip, "country": d.country])
        exit(0)
    case .failure(let failure):
        emitJSON(["ok": false, "error": failure.localizedDescription])
        exit(1)
    }
}

// MARK: - CLI：卸载

if hasFlag("--uninstall") {
    let (ok, message) = Engine.shared.uninstall(restoreAutoTZ: hasFlag("--restore-auto-tz"))
    emitJSON(["ok": ok, "uninstalled": ok, "message": message])
    exit(ok ? 0 : 1)
}

// MARK: - 后台守护（由 LaunchAgent 调用）

if hasFlag("--daemon") {
    let engine = Engine.shared
    // 刚安装时 GUI 可能还没把 installed 写盘，这里等最多 90 秒
    var waited = 0
    while !Store.load().installed && waited < 90 {
        Thread.sleep(forTimeInterval: 3)
        waited += 3
    }
    engine.reloadConfig()
    if !engine.config.installed {
        Store.log("daemon 未启用（installed=false），退出")
        exit(0)
    }
    // 登录后仅在会话尚无 TZ 时补上缓存，重启后台不能用旧缓存覆盖已有值。
    if let last = engine.config.lastTZ, engine.validZone(last) {
        do {
            if try SessionTZ.live.apply(last, ifMissing: true) {
                Store.log("登录后已恢复上次时区 \(last)")
            }
        } catch {
            Store.log(error.localizedDescription)
        }
    }
    Store.log("daemon 启动 pid=\(getpid())")
    var probeFailures = 0
    let waiter = DaemonWaiter()
    while true {
        var baselineCheck: String?
        autoreleasepool {
            engine.reloadConfig()
            guard engine.config.installed else {
                Store.log("daemon 检测到已卸载，退出")
                exit(0)
            }
            let result = engine.syncOnce()
            baselineCheck = engine.config.lastCheck
            // 只有探测源故障需要网络退避。本地读写异常在下个正常周期重新核对。
            if case .failure(.probe) = result {
                probeFailures = min(probeFailures + 1, 4)
            } else {
                probeFailures = 0
            }
        }
        let wake = autoreleasepool {
            waiter.wait(probeFailures: probeFailures, afterCheck: baselineCheck)
        }
        if wake == .manualSync || wake == .networkChanged {
            engine.clearTransientCooldowns()
        }
    }
}

// MARK: - GUI

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
