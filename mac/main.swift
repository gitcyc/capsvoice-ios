import AppKit
import AVFoundation
import ApplicationServices
import ServiceManagement

// CapsVoice for Mac：菜单栏语音输入
// 按住右 Option 说话，松开后把识别结果打进当前窗口（借剪贴板粘贴，之后恢复原剪贴板）
// 服务端、热词、替换规则、WebDAV 同步与手机版相同

let hotDir = FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/CapsVoice/hotwords", isDirectory: true)

final class Recorder {
    private let engine = AVAudioEngine()
    private var conv: AVAudioConverter?
    private let out = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    var onChunk: (([Float]) -> Void)?
    var onLevel: ((Float) -> Void)?
    private var buf: [Float] = []

    func start() throws {
        let input = engine.inputNode
        let inFmt = input.outputFormat(forBus: 0)
        conv = AVAudioConverter(from: inFmt, to: out)
        buf = []
        input.installTap(onBus: 0, bufferSize: 4096, format: inFmt) { [weak self] b, _ in self?.handle(b) }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        if !buf.isEmpty { onChunk?(buf); buf = [] }
    }

    private func handle(_ b: AVAudioPCMBuffer) {
        guard let conv else { return }
        let cap = AVAudioFrameCount(Double(b.frameLength) * 16000 / b.format.sampleRate) + 32
        guard let o = AVAudioPCMBuffer(pcmFormat: out, frameCapacity: cap) else { return }
        var fed = false
        conv.convert(to: o, error: nil) { _, st in
            if fed { st.pointee = .noDataNow; return nil }
            fed = true; st.pointee = .haveData; return b
        }
        guard let ch = o.floatChannelData?[0] else { return }
        let s = Array(UnsafeBufferPointer(start: ch, count: Int(o.frameLength)))
        var sum: Float = 0; for x in s { sum += x * x }
        onLevel?(sqrt(sum / Float(max(s.count, 1))))
        buf += s
        if buf.count >= 3200 { onChunk?(buf); buf = [] }
    }
}

final class HUD {
    private let panel: NSPanel
    private let label = NSTextField(labelWithString: "")
    private let bar = NSView()
    init() {
        panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 220, height: 56), styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false; panel.backgroundColor = .clear; panel.level = .statusBar
        panel.ignoresMouseEvents = true; panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let v = NSVisualEffectView(frame: panel.contentRect(forFrameRect: panel.frame))
        v.material = .hudWindow; v.state = .active; v.wantsLayer = true; v.layer?.cornerRadius = 14
        label.frame = NSRect(x: 16, y: 26, width: 188, height: 20)
        label.textColor = .white; label.font = .systemFont(ofSize: 14, weight: .medium)
        bar.frame = NSRect(x: 16, y: 14, width: 0, height: 4)
        bar.wantsLayer = true; bar.layer?.backgroundColor = NSColor(red: 0x8C/255, green: 0xC7/255, blue: 0xB5/255, alpha: 1).cgColor
        bar.layer?.cornerRadius = 2
        v.addSubview(label); v.addSubview(bar)
        panel.contentView = v
    }
    func show(_ t: String) {
        label.stringValue = t
        if let sc = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: sc.midX - 110, y: sc.minY + 80))
        }
        panel.orderFrontRegardless()
    }
    func level(_ l: Float) { bar.frame.size.width = CGFloat(min(1, l * 12)) * 188 }
    func hide() { panel.orderOut(nil); bar.frame.size.width = 0 }
}

final class App: NSObject, NSApplicationDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    let hud = HUD()
    let rec = Recorder()
    var ws: URLSessionWebSocketTask?
    var taskID = ""
    var timeStart = 0.0
    var context = ""
    var holding = false
    var cancelled = false
    var downAt = Date()
    let statusLine = NSMenuItem(title: "按住右 Option 说话", action: nil, keyEquivalent: "")
    let syncLine = NSMenuItem(title: "", action: nil, keyEquivalent: "")

    func applicationDidFinishLaunching(_ n: Notification) {
        Hotwords.dirOverride = hotDir
        for f in Hotwords.files where !FileManager.default.fileExists(atPath: hotDir.appendingPathComponent(f).path) {
            Hotwords.write(f, Hotwords.headers[f] ?? "")
        }
        setIcon(false)
        buildMenu()
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        if !AXIsProcessTrustedWithOptions(opts) { statusLine.title = "请在 系统设置 › 隐私与安全性 › 辅助功能 里允许 CapsVoice" }
        NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flags(e) }
        NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] e in self?.flags(e); return e }
        // 按住右 Option 时又按了别的键 = 在用组合键，不是说话
        NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] _ in
            guard let self, self.holding else { return }
            self.cancelled = true; self.release()
        }
        WebDAVSync.shared.autoSync()
        Timer.scheduledTimer(withTimeInterval: 600, repeats: true) { _ in WebDAVSync.shared.autoSync() }
        Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in self?.syncLine.title = "热词同步：" + WebDAVSync.shared.status }
    }

    func setIcon(_ on: Bool) {
        let img = NSImage(systemSymbolName: on ? "mic.fill" : "mic", accessibilityDescription: "CapsVoice")
        img?.isTemplate = !on
        item.button?.image = img
        item.button?.contentTintColor = on ? .systemRed : nil
    }

    func buildMenu() {
        let m = NSMenu()
        m.addItem(statusLine)
        m.addItem(.separator())
        m.addItem(withTitle: "打开热词文件夹", action: #selector(openHot), keyEquivalent: "")
        m.addItem(withTitle: "立即同步热词", action: #selector(syncNow), keyEquivalent: "")
        m.addItem(withTitle: "WebDAV 设置…", action: #selector(davSettings), keyEquivalent: "")
        m.addItem(syncLine)
        m.addItem(.separator())
        let login = NSMenuItem(title: "开机自动启动", action: #selector(toggleLogin(_:)), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        m.addItem(withTitle: "退出", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        for i in m.items where i.action != nil && i.action != #selector(NSApplication.terminate(_:)) { i.target = self }
        item.menu = m
    }

    @objc func openHot() { NSWorkspace.shared.open(hotDir) }
    @objc func syncNow() { WebDAVSync.shared.sync() }
    @objc func toggleLogin(_ s: NSMenuItem) {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister(); s.state = .off }
            else { try SMAppService.mainApp.register(); s.state = .on }
        } catch { statusLine.title = "开机启动设置失败：\(error.localizedDescription)" }
    }

    @objc func davSettings() {
        let dav = WebDAVSync.shared
        let a = NSAlert()
        a.messageText = "WebDAV 热词文件夹"
        a.informativeText = "与手机里填的相同。密码只存在本机钥匙串。"
        let box = NSStackView(frame: NSRect(x: 0, y: 0, width: 320, height: 92))
        box.orientation = .vertical; box.spacing = 6
        let u = NSTextField(string: dav.folder); u.placeholderString = "https://…"
        let n = NSTextField(string: dav.user); n.placeholderString = "用户名"
        let p = NSSecureTextField(string: ""); p.placeholderString = dav.password.isEmpty ? "密码" : "密码（不改就留空）"
        for f in [u, n, p] { f.frame.size.width = 320; box.addArrangedSubview(f) }
        a.accessoryView = box
        a.addButton(withTitle: "保存并同步"); a.addButton(withTitle: "取消")
        NSApp.activate(ignoringOtherApps: true)
        guard a.runModal() == .alertFirstButtonReturn else { return }
        dav.folder = u.stringValue.trimmingCharacters(in: .whitespaces)
        dav.user = n.stringValue.trimmingCharacters(in: .whitespaces)
        if !p.stringValue.isEmpty { dav.password = p.stringValue }
        dav.sync()
    }

    // MARK: 按住说话
    func flags(_ e: NSEvent) {
        guard e.keyCode == 61 else { return }        // 61 = 右 Option
        if e.modifierFlags.contains(.option) { press() } else { release() }
    }

    func press() {
        guard !holding, ws == nil else { return }
        holding = true; cancelled = false; downAt = Date()
        taskID = UUID().uuidString
        timeStart = Date().timeIntervalSince1970
        context = Hotwords.context()
        let t = URLSession.shared.webSocketTask(with: serverURL, protocols: ["binary"])
        ws = t; t.resume(); receive(t)
        rec.onChunk = { [weak self] s in self?.send(s, final: false) }
        rec.onLevel = { [weak self] l in DispatchQueue.main.async { self?.hud.level(l) } }
        do { try rec.start() } catch {
            holding = false; ws?.cancel(); ws = nil
            statusLine.title = "麦克风打不开：\(error.localizedDescription)"; return
        }
        setIcon(true); hud.show("正在听…")
    }

    func release() {
        guard holding else { return }
        holding = false
        rec.stop()
        setIcon(false)
        if cancelled || Date().timeIntervalSince(downAt) < 0.3 {
            ws?.cancel(with: .normalClosure, reason: nil); ws = nil; hud.hide(); return
        }
        hud.show("识别中…")
        send([], final: true)
        let id = taskID
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.taskID == id, self.ws != nil else { return }
            self.ws?.cancel(); self.ws = nil; self.hud.hide(); self.statusLine.title = "等待识别结果超时，请检查服务端"
        }
    }

    func send(_ s: [Float], final: Bool) {
        guard let t = ws else { return }
        let data = s.withUnsafeBufferPointer { Data(buffer: $0) }
        let msg: [String: Any] = ["task_id": taskID, "source": "mic", "data": final ? "" : data.base64EncodedString(),
                                  "is_final": final, "time_start": timeStart, "seg_duration": 60, "seg_overlap": 4,
                                  "context": context, "language": "auto"]
        guard let j = try? JSONSerialization.data(withJSONObject: msg), let str = String(data: j, encoding: .utf8) else { return }
        t.send(.string(str)) { _ in }
    }

    func receive(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let m):
                var s: String?
                if case .string(let x) = m { s = x } else if case .data(let d) = m { s = String(data: d, encoding: .utf8) }
                if let s, let d = s.data(using: .utf8), let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   (j["task_id"] as? String) == self.taskID, (j["is_final"] as? Bool) == true {
                    let text = (j["text"] as? String) ?? ""
                    DispatchQueue.main.async { self.finish(text) }
                    t.cancel(with: .normalClosure, reason: nil)
                    return
                }
                self.receive(t)
            case .failure(let e):
                DispatchQueue.main.async {
                    guard self.ws === t else { return }
                    self.ws = nil; self.hud.hide()
                    if self.holding { self.holding = false; self.rec.stop(); self.setIcon(false) }
                    self.statusLine.title = "连不上语音服务器：\(e.localizedDescription)"
                }
            }
        }
    }

    func finish(_ text: String) {
        ws = nil; hud.hide()
        var out = Hotwords.applyRules(text)
        while let l = out.last, "。.，,！!？?、；;".contains(l) { out.removeLast() }
        guard !out.isEmpty else { statusLine.title = "没有识别到语音"; return }
        statusLine.title = "最近：" + String(out.prefix(30))
        paste(out)
    }

    // 借剪贴板粘贴，再恢复原内容
    func paste(_ s: String) {
        let pb = NSPasteboard.general
        let old = pb.pasteboardItems?.map { item -> NSPasteboardItem in
            let c = NSPasteboardItem()
            for t in item.types { if let d = item.data(forType: t) { c.setData(d, forType: t) } }
            return c
        } ?? []
        pb.clearContents(); pb.setString(s, forType: .string)
        let src = CGEventSource(stateID: .combinedSessionState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: true)   // 9 = V
        let up = CGEvent(keyboardEventSource: src, virtualKey: 9, keyDown: false)
        down?.flags = .maskCommand; up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap); up?.post(tap: .cghidEventTap)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            pb.clearContents()
            if !old.isEmpty { pb.writeObjects(old) }
        }
    }
}

let app = NSApplication.shared
let delegate = App()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
