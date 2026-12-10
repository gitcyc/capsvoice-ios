import UIKit

let groupID = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? ""
// 改成你自己的 CapsWriter 服务端地址（端口默认 6016）
let serverURL = URL(string: "ws://192.168.0.39:6016")!

class KeyboardViewController: UIInputViewController {
    let log = UILabel()
    let mic = UIButton(type: .system)

    enum Mode { case idle, web, app, waiting }
    var mode = Mode.idle

    // 主路径：键盘内听写（隐藏网页录音，直接连服务端）
    var webMic: WebMic?
    var ws: URLSessionWebSocketTask?
    var taskID = ""
    var timeStart = 0.0
    var micOpened = false
    var pressing = false
    var releasePending = false   // 后备模式下，开始请求还没返回就松手
    let haptic = UIImpactFeedbackGenerator(style: .medium)

    override func viewDidLoad() {
        super.viewDidLoad()
        log.numberOfLines = 0
        log.font = .systemFont(ofSize: 12)
        log.text = hasFullAccess ? "按住麦克风说话，松开结束" : "请在设置里给 CapsKeyboard 打开“允许完全访问”"
        mic.titleLabel?.font = .systemFont(ofSize: 22, weight: .semibold)
        mic.addTarget(self, action: #selector(pressDown), for: .touchDown)
        mic.addTarget(self, action: #selector(pressUp), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        setIdle()
        func btn(_ t: String, _ a: Selector) -> UIButton {
            let b = UIButton(type: .system); b.setTitle(t, for: .normal)
            b.titleLabel?.font = .systemFont(ofSize: 20)
            b.addTarget(self, action: a, for: .touchUpInside); return b
        }
        let row = UIStackView(arrangedSubviews: [btn("🌐", #selector(globe)), btn("空格", #selector(space)), btn("⌫", #selector(backspace)), btn("↵", #selector(newline)), btn("ⓘ", #selector(selfTest))])
        row.distribution = .fillEqually
        let stack = UIStackView(arrangedSubviews: [mic, row, log])
        stack.axis = .vertical; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            mic.heightAnchor.constraint(equalToConstant: 90),
            view.heightAnchor.constraint(equalToConstant: 260)])
        if hasFullAccess { prepareWebMic() }
    }

    func prepareWebMic() {
        guard webMic == nil else { return }
        let w = WebMic()
        w.onLog = { [weak self] s in
            self?.gLog("[网页] " + s)
            if s.hasPrefix("麦克风已打开") { self?.micOpened = true }
            if s.hasPrefix("getUserMedia 失败") { DispatchQueue.main.async { self?.webFailed(s) } }
        }
        w.onChunk = { [weak self] b in self?.send(b, final: false) }
        view.addSubview(w.web)
        webMic = w
    }

    func setIdle() {
        mode = .idle
        mic.isEnabled = true
        mic.setTitle("🎤 按住说话", for: .normal)
        mic.backgroundColor = .clear
    }

    func say(_ s: String) {
        gLog(s)
        DispatchQueue.main.async { self.log.text = s }
    }

    func gLog(_ s: String) {
        let d = UserDefaults(suiteName: groupID)
        var arr = d?.stringArray(forKey: "kblog") ?? []
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        arr.append("\(f.string(from: Date())) \(s)")
        d?.set(Array(arr.suffix(30)), forKey: "kblog")
    }

    @objc func pressDown() {
        guard hasFullAccess else { log.text = "请在设置里给 CapsKeyboard 打开“允许完全访问”"; return }
        guard mode == .idle else { return }
        pressing = true
        releasePending = false
        haptic.impactOccurred()
        mic.backgroundColor = UIColor.systemRed.withAlphaComponent(0.25)
        startWeb()
    }

    @objc func pressUp() {
        guard pressing else { return }
        pressing = false
        mic.backgroundColor = .clear
        haptic.impactOccurred(intensity: 0.5)
        switch mode {
        case .web: stopWeb()
        case .app: stopApp()
        case .idle: releasePending = true   // 正在切换到后备模式
        case .waiting: break
        }
    }

    // MARK: 主路径
    func startWeb() {
        prepareWebMic()
        mode = .web
        micOpened = false
        taskID = UUID().uuidString
        timeStart = Date().timeIntervalSince1970
        let t = URLSession.shared.webSocketTask(with: serverURL, protocols: ["binary"])
        ws = t
        t.resume()
        receive(t)
        mic.setTitle("🔴 正在听…松开结束", for: .normal)
        say("正在听…")
        webMic?.start()
        // 3 秒内网页没打开麦克风，就改走主 App 后备方案
        let id = taskID
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.mode == .web, self.taskID == id, !self.micOpened else { return }
            self.webFailed("网页麦克风 3 秒内没有打开")
        }
    }

    func webFailed(_ why: String) {
        guard mode == .web else { return }
        gLog("键盘内听写失败：\(why)，改用主 App")
        ws?.cancel(with: .normalClosure, reason: nil); ws = nil
        webMic?.stop {}
        mode = .idle
        startApp()
    }

    func stopWeb() {
        mode = .waiting
        mic.isEnabled = false
        mic.setTitle("识别中…", for: .normal)
        webMic?.stop { self.send("", final: true) }
        let id = taskID
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            guard let self, self.mode == .waiting, self.taskID == id else { return }
            self.ws?.cancel(with: .normalClosure, reason: nil); self.ws = nil
            self.setIdle(); self.say("等待识别结果超时，请检查服务端")
        }
    }

    func send(_ b64: String, final: Bool) {
        guard let t = ws else { return }
        let msg: [String: Any] = ["task_id": taskID, "source": "mic", "data": b64, "is_final": final,
            "time_start": timeStart, "seg_duration": 60, "seg_overlap": 4, "context": "", "language": "auto"]
        guard let j = try? JSONSerialization.data(withJSONObject: msg), let s = String(data: j, encoding: .utf8) else { return }
        t.send(.string(s)) { _ in }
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
                    DispatchQueue.main.async { self.finish(text: (j["text"] as? String) ?? "") }
                    t.cancel(with: .normalClosure, reason: nil)
                    return
                }
                self.receive(t)
            case .failure(let e):
                guard self.ws === t else { return }
                DispatchQueue.main.async {
                    self.webMic?.stop {}
                    self.ws = nil
                    self.setIdle()
                    self.say("连不上语音服务器：\(e.localizedDescription)")
                }
            }
        }
    }

    func finish(text: String) {
        var out = text
        while let l = out.last, "。.，,！!？?、；;".contains(l) { out.removeLast() }
        if out.isEmpty { say("没有识别到语音") } else { textDocumentProxy.insertText(out); say("已插入") }
        ws = nil
        setIdle()
    }

    // MARK: 后备：主 App 录音
    func call(_ path: String, timeout: TimeInterval, _ done: @escaping ([String: Any]?, String?) -> Void) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:18765\(path)")!)
        req.timeoutInterval = timeout
        URLSession.shared.dataTask(with: req) { data, _, err in
            DispatchQueue.main.async {
                if let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { done(j, nil) }
                else { done(nil, err?.localizedDescription ?? "?") }
            }
        }.resume()
    }

    func startApp() {
        say("改用主 App 录音…")
        call("/start", timeout: 3) { j, _ in
            if let j, (j["ok"] as? Bool) == true {
                self.mode = .app
                if self.releasePending || !self.pressing { self.releasePending = false; self.stopApp(); return }
                self.mic.setTitle("🔴 正在听…松开结束", for: .normal)
                self.say("正在听（主 App 录音）…")
            } else if j == nil {
                self.releasePending = false
                self.say("正在打开 CapsVoice…\n启动后点左上角返回，再按住麦克风说话")
                self.openMainApp()
            } else { self.say((j?["error"] as? String) ?? "启动失败") }
        }
    }

    func stopApp() {
        mode = .waiting
        mic.isEnabled = false
        mic.setTitle("识别中…", for: .normal)
        call("/stop", timeout: 25) { j, e in
            if let j, (j["ok"] as? Bool) == true { self.finish(text: (j["text"] as? String) ?? "") }
            else { self.setIdle(); self.say((j?["error"] as? String) ?? e ?? "识别失败") }
        }
    }

    func openMainApp() {
        guard let url = URL(string: "capsvoice://start") else { return }
        var r: UIResponder? = self
        while let n = r {
            if let app = n as? UIApplication { app.open(url, options: [:], completionHandler: nil); return }
            r = n.next
        }
        say("请手动打开 CapsVoice")
    }

    @objc func selfTest() {
        let lines = (UserDefaults(suiteName: groupID)?.stringArray(forKey: "kblog") ?? []).suffix(6).joined(separator: "\n")
        log.text = "fullAccess=\(hasFullAccess)\n\(lines)"
    }
    @objc func space() { textDocumentProxy.insertText(" ") }
    @objc func backspace() { textDocumentProxy.deleteBackward() }
    @objc func newline() { textDocumentProxy.insertText("\n") }
    @objc func globe() { advanceToNextInputMode() }
}
