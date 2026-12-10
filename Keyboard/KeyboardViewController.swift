import UIKit

let groupID = Bundle.main.object(forInfoDictionaryKey: "AppGroupID") as? String ?? ""

class KeyboardViewController: UIInputViewController {
    let log = UILabel()
    let mic = UIButton(type: .system)
    var recording = false

    override func viewDidLoad() {
        super.viewDidLoad()
        log.numberOfLines = 0
        log.font = .systemFont(ofSize: 12)
        log.text = "fullAccess=\(hasFullAccess)"
        mic.setTitle("🎤 点击开始说话", for: .normal)
        mic.titleLabel?.font = .systemFont(ofSize: 22, weight: .semibold)
        mic.addTarget(self, action: #selector(micTap), for: .touchUpInside)
        func btn(_ t: String, _ a: Selector) -> UIButton {
            let b = UIButton(type: .system); b.setTitle(t, for: .normal)
            b.addTarget(self, action: a, for: .touchUpInside); return b
        }
        let row = UIStackView(arrangedSubviews: [btn("🌐", #selector(globe)), btn("一键自检", #selector(selfTest)), btn("⌫", #selector(backspace)), btn("↵", #selector(newline))])
        row.distribution = .fillEqually
        let stack = UIStackView(arrangedSubviews: [mic, row, log])
        stack.axis = .vertical; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: view.topAnchor, constant: 8),
            mic.heightAnchor.constraint(equalToConstant: 80),
            view.heightAnchor.constraint(equalToConstant: 300)])
    }

    func call(_ path: String, timeout: TimeInterval, _ done: @escaping ([String: Any]?, String?) -> Void) {
        var req = URLRequest(url: URL(string: "http://127.0.0.1:18765\(path)")!)
        req.timeoutInterval = timeout
        URLSession.shared.dataTask(with: req) { data, _, err in
            DispatchQueue.main.async {
                if let data, let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { done(j, nil) }
                else { done(nil, "连不上主 App，请先打开 CapsVoice（\(err?.localizedDescription ?? "?")）") }
            }
        }.resume()
    }

    func gLog(_ s: String) {
        let d = UserDefaults(suiteName: groupID)
        var arr = d?.stringArray(forKey: "kblog") ?? []
        let f = DateFormatter(); f.dateFormat = "HH:mm:ss"
        arr.append("\(f.string(from: Date())) \(s)")
        d?.set(Array(arr.suffix(30)), forKey: "kblog")
    }

    // 键盘扩展没有 UIApplication.shared，沿响应链找到 UIApplication 再打开 URL
    func openMainApp() {
        guard let url = URL(string: "capsvoice://start") else { return }
        gLog("尝试拉起主App")
        var r: UIResponder? = self
        while let n = r {
            if let app = n as? UIApplication {
                gLog("响应链里找到 UIApplication，调用 open")
                app.open(url, options: [:]) { ok in
                    self.gLog("open 回调 ok=\(ok)")
                    DispatchQueue.main.async {
                        if !ok { self.log.text = "没能打开 CapsVoice，请手动打开" }
                    }
                }
                return
            }
            r = n.next
        }
        gLog("响应链里没有 UIApplication")
        log.text = "找不到可用的打开方式，请手动打开 CapsVoice"
    }

    @objc func micTap() {
        if !recording {
            log.text = "启动中…"
            call("/start", timeout: 3) { j, e in
                if let j, (j["ok"] as? Bool) == true {
                    self.recording = true
                    self.mic.setTitle("⏹ 说完了，点这里", for: .normal)
                    self.log.text = "录音中…说完再点一次"
                } else if j == nil {
                    self.log.text = "主 App 没在运行，正在打开 CapsVoice…\n启动后返回这里，再点一次麦克风"
                    self.openMainApp()
                } else { self.log.text = (j?["error"] as? String) ?? e ?? "启动失败" }
            }
        } else {
            recording = false
            mic.isEnabled = false
            mic.setTitle("识别中…", for: .normal)
            call("/stop", timeout: 25) { j, e in
                self.mic.isEnabled = true
                self.mic.setTitle("🎤 点击开始说话", for: .normal)
                if let j, (j["ok"] as? Bool) == true {
                    let text = (j["text"] as? String) ?? ""
                    if text.isEmpty { self.log.text = "没有识别到语音" }
                    else { self.textDocumentProxy.insertText(text); self.log.text = "已插入" }
                } else { self.log.text = (j?["error"] as? String) ?? e ?? "识别失败" }
            }
        }
    }

    @objc func selfTest() {
        let d = UserDefaults(suiteName: groupID)
        let msg = d?.string(forKey: "msg") ?? "读不到"
        let hb = d?.double(forKey: "hb") ?? 0
        let age = hb > 0 ? Int(Date().timeIntervalSince1970 - hb) : -1
        let lines = (d?.stringArray(forKey: "audiolog") ?? []).suffix(5).joined(separator: "\n")
        log.text = "fullAccess=\(hasFullAccess)\nAppGroup: \(msg)\n心跳: \(age >= 0 ? "\(age)秒前" : "无")\n\(lines)"
    }
    @objc func backspace() { textDocumentProxy.deleteBackward() }
    @objc func newline() { textDocumentProxy.insertText("\n") }
    @objc func globe() { advanceToNextInputMode() }
}
