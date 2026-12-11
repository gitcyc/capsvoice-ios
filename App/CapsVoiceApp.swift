import SwiftUI
import Network
import AVFoundation

let groupID = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? ""

func appLog(_ s: String) {
    let d = UserDefaults(suiteName: groupID)
    var arr = d?.stringArray(forKey: "audiolog") ?? []
    let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
    arr.append("\(f.string(from: Date())) \(s)")
    d?.set(Array(arr.suffix(40)), forKey: "audiolog")
}

// MARK: - 语音识别（WebSocket 客户端 + 重采样）
final class Dictation: NSObject, ObservableObject, URLSessionWebSocketDelegate {
    static let shared = Dictation()
    @Published var status = "空闲"
    @Published var lastText = ""

    private var session: URLSession!
    private var ws: URLSessionWebSocketTask?
    private var taskID = ""
    private var timeStart = 0.0
    private(set) var recording = false
    private var handler: (([String: Any]) -> Void)?
    private var timeout: DispatchWorkItem?
    private var converter: AVAudioConverter?
    private let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false)!
    private var buffered = [Float]()
    private let q = DispatchQueue(label: "dictation")

    override init() {
        super.init()
        session = URLSession(configuration: .default, delegate: self, delegateQueue: nil)
    }

    private func setStatus(_ s: String) {
        appLog(s)
        DispatchQueue.main.async { self.status = s }
    }

    // 返回 nil 表示成功，否则是错误说明
    func start() -> String? {
        if recording { return nil }
        guard Audio.shared.isRunning else { return "录音会话没在运行，请先打开 CapsVoice" }
        converter = nil
        buffered = []
        taskID = UUID().uuidString
        timeStart = Date().timeIntervalSince1970
        handler = nil
        let t = session.webSocketTask(with: serverURL, protocols: ["binary"])
        ws = t
        t.resume()
        receiveLoop(t)
        recording = true
        DispatchQueue.main.async { Audio.shared.touch() }
        setStatus("开始录音，连接 AI01")
        return nil
    }

    // 前台探测：触发“本地网络”授权，并检查能否连上 AI01
    func probe() {
        setStatus("探测 AI01 …")
        let t = session.webSocketTask(with: serverURL, protocols: ["binary"])
        probeTask = t
        t.resume()
        t.receive { [weak self] r in
            DispatchQueue.main.async {
                guard let self, self.probeTask === t else { return }   // 已主动关闭则忽略
                if case .failure(let e) = r {
                    let ns = e as NSError
                    self.setStatus("探测失败: \(ns.domain) \(ns.code) \(ns.localizedDescription)")
                }
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
            if let self, self.probeTask === t {
                self.probeTask = nil
                t.cancel(with: .normalClosure, reason: nil)
                self.setStatus("探测超时，AI01 没有响应")
            }
        }
    }
    private var probeTask: URLSessionWebSocketTask?

    func stop(_ done: @escaping ([String: Any]) -> Void) {
        guard recording, let t = ws else { done(["ok": false, "error": "没有在录音"]); return }
        recording = false
        handler = done
        let work = DispatchWorkItem { [weak self] in
            guard let self, let h = self.handler else { return }
            self.handler = nil
            self.setStatus("等待结果超时")
            h(["ok": false, "error": "等待服务器结果超时"])
        }
        timeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 20, execute: work)
        q.async {
            if !self.buffered.isEmpty { self.send(t, samples: self.buffered, final: false); self.buffered = [] }
            self.send(t, samples: [], final: true)
        }
        setStatus("已结束，等待识别结果")
    }

    func feed(_ buf: AVAudioPCMBuffer) {
        guard recording else { return }
        if converter == nil || converter!.inputFormat != buf.format {
            converter = AVAudioConverter(from: buf.format, to: outFormat)
        }
        guard let conv = converter else { return }
        let cap = AVAudioFrameCount(Double(buf.frameLength) * 16000.0 / buf.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: cap) else { return }
        var supplied = false
        var err: NSError?
        conv.convert(to: out, error: &err) { _, status in
            if supplied { status.pointee = .noDataNow; return nil }
            supplied = true; status.pointee = .haveData; return buf
        }
        guard err == nil, let ch = out.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: ch, count: Int(out.frameLength)))
        guard let t = ws else { return }
        q.async {
            self.buffered.append(contentsOf: samples)
            if self.buffered.count >= 3200 {
                let chunk = self.buffered; self.buffered = []
                self.send(t, samples: chunk, final: false)
            }
        }
    }

    private func send(_ t: URLSessionWebSocketTask, samples: [Float], final: Bool) {
        let data = samples.withUnsafeBufferPointer { Data(buffer: $0) }
        let msg: [String: Any] = [
            "task_id": taskID, "source": "mic",
            "data": data.base64EncodedString(), "is_final": final,
            "time_start": timeStart, "seg_duration": 60, "seg_overlap": 4,
            "context": Hotwords.context(), "language": "auto"]
        guard let j = try? JSONSerialization.data(withJSONObject: msg),
              let s = String(data: j, encoding: .utf8) else { return }
        t.send(.string(s)) { [weak self] e in
            if let e { self?.setStatus("发送失败: \(e.localizedDescription)") }
        }
    }

    private func receiveLoop(_ t: URLSessionWebSocketTask) {
        t.receive { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let m):
                var text: String?
                switch m {
                case .string(let s): text = s
                case .data(let d): text = String(data: d, encoding: .utf8)
                @unknown default: break
                }
                if let text, let d = text.data(using: .utf8),
                   let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                   (j["task_id"] as? String) == self.taskID,
                   (j["is_final"] as? Bool) == true {
                    let raw = (j["text"] as? String) ?? ""
                    var out = Hotwords.isEcho(raw, context: Hotwords.context()) ? "" : Hotwords.applyRules(raw)
                    while let l = out.last, "。.，,！!？?、；;".contains(l) { out.removeLast() }
                    DispatchQueue.main.async {
                        self.lastText = out
                        self.timeout?.cancel()
                        let h = self.handler; self.handler = nil
                        self.setStatus("收到结果: \(out)")
                        h?(["ok": true, "text": out])
                        t.cancel(with: .normalClosure, reason: nil)
                        if self.ws === t { self.ws = nil }
                    }
                    return
                }
                self.receiveLoop(t)
            case .failure(let e):
                DispatchQueue.main.async {
                    let ns = e as NSError
                    self.setStatus("连接出错: \(ns.code) \(ns.localizedDescription)")
                    if let h = self.handler { self.handler = nil; self.timeout?.cancel(); h(["ok": false, "error": "连接服务器失败: \(e.localizedDescription)"]) }
                    if self.ws === t { self.ws = nil; self.recording = false }
                }
            }
        }
    }

    func urlSession(_ s: URLSession, webSocketTask t: URLSessionWebSocketTask, didOpenWithProtocol p: String?) {
        setStatus("AI01 已连接")
        if probeTask === t {   // 探测任务：连上就算成功，立刻关闭
            probeTask = nil
            t.cancel(with: .normalClosure, reason: nil)
        }
    }
    func urlSession(_ s: URLSession, webSocketTask t: URLSessionWebSocketTask, didCloseWith c: URLSessionWebSocketTask.CloseCode, reason: Data?) {
        setStatus("连接关闭 code=\(c.rawValue)")
    }
}

// MARK: - 后台录音会话
final class Audio: ObservableObject {
    static let shared = Audio()
    private let engine = AVAudioEngine()
    @Published var status = "未开始"
    private var wanted = false
    private var observing = false
    private var hbTimer: Timer?
    private var lastLog = ""
    var isRunning: Bool { engine.isRunning }
    private var idleWork: DispatchWorkItem?

    // 后备录音空闲 5 分钟自动关闭
    func touch() {
        idleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.log("空闲 5 分钟，关闭后备录音"); self?.stopAll() }
        idleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 300, execute: w)
    }

    func stopAll() {
        wanted = false
        idleWork?.cancel()
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        log("后备录音已关闭")
        objectWillChange.send()
    }

    func log(_ s: String) {
        if s == lastLog { return }
        lastLog = s
        appLog(s)
        DispatchQueue.main.async { self.status = s }
    }

    func start() {
        wanted = true
        if !observing {
            observing = true
            let nc = NotificationCenter.default
            nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
                guard let self else { return }
                let t = (n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) ?? 0
                if t == AVAudioSession.InterruptionType.began.rawValue { self.log("被打断(began)") }
                else { self.log("打断结束，尝试恢复"); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.begin() } }
            }
            nc.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
                self?.log("引擎配置变化，重启"); self?.begin()
            }
            nc.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main) { [weak self] _ in
                self?.log("媒体服务重置，重启"); self?.begin()
            }
            nc.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in self?.log("进入后台") }
            nc.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in self?.log("回到前台") }
            hbTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                UserDefaults(suiteName: groupID)?.set(Date().timeIntervalSince1970, forKey: "hb")
                if let self, self.wanted, !self.engine.isRunning { self.begin() }
            }
        }
        begin()
    }

    func begin() {
        guard wanted else { return }
        AVAudioApplication.requestRecordPermission { ok in
            DispatchQueue.main.async {
                guard ok else { self.log("麦克风被拒绝"); return }
                do {
                    let s = AVAudioSession.sharedInstance()
                    try s.setCategory(.playAndRecord, mode: .default, options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth])
                    try s.setActive(true)
                    if self.engine.isRunning { self.engine.stop() }
                    let input = self.engine.inputNode
                    input.removeTap(onBus: 0)
                    input.installTap(onBus: 0, bufferSize: 4096, format: input.outputFormat(forBus: 0)) { buf, _ in
                        Dictation.shared.feed(buf)
                    }
                    self.engine.prepare()
                    try self.engine.start()
                    self.log("录音会话运行中")
                    self.touch()
                    self.objectWillChange.send()
                } catch { self.log("启动失败: \(error)") }
            }
        }
    }
}

// MARK: - 回环 HTTP 服务（键盘 → 主 App）
final class LoopbackServer: ObservableObject {
    static let shared = LoopbackServer()
    private var listener: NWListener?
    @Published var status = "未启动"
    @Published var hits = 0

    private func reply(_ conn: NWConnection, _ obj: [String: Any]) {
        let body = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        var head = "HTTP/1.1 200 OK\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        head += String(data: body, encoding: .utf8) ?? "{}"
        conn.send(content: head.data(using: .utf8), completion: .contentProcessed { _ in conn.cancel() })
    }

    func start() {
        if listener != nil { return }
        do {
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback
            let l = try NWListener(using: params, on: 18765)
            l.newConnectionHandler = { [weak self] conn in
                conn.start(queue: .main)
                conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, _, _ in
                    guard let self else { return }
                    self.hits += 1
                    let req = String(data: data ?? Data(), encoding: .utf8) ?? ""
                    let path = req.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
                    switch path {
                    case "/start":
                        if let e = Dictation.shared.start() { self.reply(conn, ["ok": false, "error": e]) }
                        else { self.reply(conn, ["ok": true]) }
                    case "/stop":
                        Dictation.shared.stop { self.reply(conn, $0) }
                    default:
                        self.reply(conn, ["ok": true, "pong": Date().timeIntervalSince1970])
                    }
                }
            }
            l.stateUpdateHandler = { [weak self] s in DispatchQueue.main.async { self?.status = "\(s)" } }
            l.start(queue: .main)
            listener = l
        } catch { status = "启动失败: \(error)" }
    }
}

@main
struct CapsVoiceApp: App {
    @StateObject var server = LoopbackServer.shared
    @StateObject var audio = Audio.shared
    @StateObject var dict = Dictation.shared
    var body: some Scene {
        WindowGroup {
            NavigationStack {
                Form {
                    Section("状态") {
                        LabeledContent("识别状态", value: dict.status)
                        if !dict.lastText.isEmpty { Text("最近结果：\(dict.lastText)") }
                        Button("测试连接 AI01") { dict.probe() }
                    }
                    Section {
                        NavigationLink("拼音词库") { SchemaPage() }
                        NavigationLink("热词与替换规则") { HotwordsPage() }
                        NavigationLink("WebDAV 同步") { SyncPage() }
                        NavigationLink("打字日记") { JournalPage() }
                    }
                    Section {
                        Button(audio.isRunning ? "停止后备录音" : "开启后备录音（键盘内听写不可用时）") {
                            if audio.isRunning { audio.stopAll() } else { audio.start() }
                        }
                    } footer: {
                        Text("平时不需要打开本 App：键盘会自己录音并连接服务端。只有键盘内听写不可用时，才由本 App 后备录音（空闲 5 分钟自动关闭）。回环服务 \(server.status)，录音会话 \(audio.status)。")
                    }
                }
                .navigationTitle("CapsVoice")
            }
            .onOpenURL { _ in
                appLog("被键盘拉起")
                server.start()
                audio.start()
            }
            .onAppear {
                if let d = UserDefaults(suiteName: groupID) { d.set("app wrote \(Date())", forKey: "msg") }
                server.start()
                dict.probe()
                WebDAVSync.shared.autoSync()
                Journal.shared.upload()
            }
        }
    }
}


// MARK: 词库
let schemaNames = ["rime_ice": "雾凇·完整（58 MB，词最全）", "rime_ice_lite": "雾凇·精简（28 MB，去掉腾讯词库）",
                   "rime_ice_base": "雾凇·基础（17 MB）", "pinyin_simp": "官方小词库（1.4 MB，最快）"]
let schemaOrder = ["rime_ice", "rime_ice_lite", "rime_ice_base", "pinyin_simp"]

struct SchemaPage: View {
    private let d = UserDefaults(suiteName: groupID)
    @State private var pick = ""
    @State private var saved = ""
    @State private var active = ""
    var body: some View {
        Form {
            Section {
                ForEach(schemaOrder, id: \.self) { id in
                    Button { pick = id } label: {
                        HStack {
                            Text(schemaNames[id] ?? id).foregroundStyle(.primary)
                            Spacer()
                            if pick == id { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                    }
                }
            } footer: {
                Text("学习记录按词库分开保存。")
            }
            Section {
                Button("应用") { d?.set(pick, forKey: "schema"); saved = pick }
                    .disabled(pick == saved)
                    .frame(maxWidth: .infinity)
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("键盘正在用：\(schemaNames[active] ?? "（还没打开过键盘）")")
                    if saved != active { Text("已应用「\(schemaNames[saved] ?? saved)」：切到别的 App，再打开键盘就生效。") }
                }
            }
        }
        .navigationTitle("拼音词库")
        .onAppear {
            saved = d?.string(forKey: "schema") ?? "rime_ice_base"
            active = d?.string(forKey: "schemaActive") ?? ""
            pick = saved
        }
    }
}

// MARK: 热词
struct HotwordsPage: View {
    @StateObject var dav = WebDAVSync.shared
    var body: some View {
        Form {
            Section {
                ForEach(Hotwords.files, id: \.self) { f in
                    NavigationLink {
                        HotwordEditor(name: f)
                    } label: {
                        LabeledContent(Hotwords.titles[f] ?? f, value: "\(Hotwords.entries(Hotwords.read(f)).count) 条")
                    }
                }
            } footer: {
                Text("热词（人名、品牌、术语）说话时作为提示交给模型。常被认错的说法写成别名：Yvonne | Even | 伊文，识别后自动换成 Yvonne。格式与电脑上的 CapsWriter 2.6 相同。")
            }
            if dav.configured {
                Section {
                    Button(dav.busy ? "同步中…" : "立即同步") { dav.sync() }.disabled(dav.busy)
                } footer: { Text(dav.status) }
            }
        }
        .navigationTitle("热词")
    }
}

struct HotwordEditor: View {
    let name: String
    @State private var text = ""
    @State private var loaded = false
    var body: some View {
        TextEditor(text: $text)
            .font(.body.monospaced())
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, 8)
            .navigationTitle(Hotwords.titles[name] ?? name)
            .onAppear { if !loaded { text = Hotwords.read(name); loaded = true } }
            .onDisappear {
                var t = text
                if !t.hasSuffix("\n") { t += "\n" }
                Hotwords.write(name, t)
                WebDAVSync.shared.autoSync()
            }
    }
}

// MARK: WebDAV
struct SyncPage: View {
    @StateObject var dav = WebDAVSync.shared
    @State private var url = ""
    @State private var user = ""
    @State private var pass = ""
    var body: some View {
        Form {
            Section {
                TextField("https://example.com/dav/capsvoice", text: $url)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("用户名", text: $user).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField("密码（只存在本机钥匙串）", text: $pass)
            } header: { Text("WebDAV 文件夹") } footer: {
                Text("Nextcloud 填 https://域名/remote.php/dav/files/用户名/文件夹/（粘贴网页地址也行，会自动换算）。hot.txt、hot-rule.txt 会放在里面，Win11 的同步脚本指向同一个文件夹。开了两步验证要用「应用密码」。")
            }
            Section {
                Button(dav.busy ? "同步中…" : "保存并同步") {
                    dav.folder = url.trimmingCharacters(in: .whitespaces)
                    dav.user = user.trimmingCharacters(in: .whitespaces)
                    if !pass.isEmpty && pass != "••••••••" { dav.password = pass }
                    dav.sync()
                }.disabled(dav.busy)
            } footer: { Text(dav.status) }
        }
        .navigationTitle("WebDAV 同步")
        .onAppear {
            url = dav.folder; user = dav.user
            pass = dav.password.isEmpty ? "" : "••••••••"
        }
    }
}


// MARK: 打字日记
struct JournalPage: View {
    @State private var on = Journal.shared.enabled
    @State private var name = Journal.shared.device
    @State private var today = ""
    @State private var status = ""
    @State private var busy = false
    var body: some View {
        Form {
            Section {
                Toggle("记录通过本键盘打出的字", isOn: $on)
                    .onChange(of: on) { _, v in Journal.shared.enabled = v }
                TextField("设备名", text: $name)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { Journal.shared.device = name }
            } footer: {
                Text("语音识别（🎤）和拼音、英文打字（⌨️）都会记下来，每天一个文件，每天自动上传一次到 WebDAV 的 journal/\(name)/ 文件夹（键盘收起或打开本 App 时检查），也可以点下面的按钮立即上传。密码框里 iOS 会强制换成系统键盘，所以那里的内容记不到。设备名用来区分不同手机，例如 iPhone17、iPhone15。")
            }
            Section {
                Button {
                    Journal.shared.device = name
                    busy = true; status = "上传中…"
                    Journal.shared.upload(force: true) { s in
                        DispatchQueue.main.async { status = s; busy = false; load() }
                    }
                } label: {
                    HStack {
                        Text(busy ? "上传中…" : "立即上传")
                        if busy { Spacer(); ProgressView() }
                    }
                }
                .disabled(busy)
            } footer: {
                Text(status).foregroundStyle(status.hasPrefix("上传失败") || status.hasPrefix("还没设置") ? .red : .secondary)
            }
            Section("今天") {
                Text(today.isEmpty ? "还没有记录" : today).font(.footnote.monospaced()).textSelection(.enabled)
            }
        }
        .navigationTitle("打字日记")
        .onAppear { load(); if status.isEmpty { status = "最近一次：" + Journal.shared.lastStatus } }
        .onDisappear { Journal.shared.device = name }
    }
    func load() {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        if let u = Journal.shared.dir?.appendingPathComponent(f.string(from: Date()) + ".md"),
           let s = try? String(contentsOf: u, encoding: .utf8) { today = String(s.suffix(4000)) }
    }
}
