import UIKit

// 设计 A：浮层卡片（微信式）。按住麦克风时盖在键盘上：变暗、深色卡片、实时声波、计时、上滑取消。
final class VoiceOverlay: UIView {
    private let card = UIView()
    private let dot = UIView()
    private let timeLabel = UILabel()
    private let hint = UILabel()
    private let waveRow = UIStackView()
    private var bars: [UIView] = []
    private var levels = [CGFloat](repeating: 0.08, count: 26)
    private var start = Date()
    private var timer: Timer?
    private let spinner = UIActivityIndicatorView(style: .medium)
    private(set) var cancelling = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.black.withAlphaComponent(0.45)
        isUserInteractionEnabled = false
        alpha = 0

        card.backgroundColor = UIColor(red: 0.23, green: 0.23, blue: 0.24, alpha: 0.97)
        card.layer.cornerRadius = 22
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.4; card.layer.shadowRadius = 15; card.layer.shadowOffset = CGSize(width: 0, height: 10)

        dot.backgroundColor = .systemRed
        dot.layer.cornerRadius = 4
        timeLabel.font = .monospacedDigitSystemFont(ofSize: 15, weight: .regular)
        timeLabel.textColor = .white
        let top = UIStackView(arrangedSubviews: [dot, timeLabel, spinner])
        top.axis = .horizontal; top.spacing = 8; top.alignment = .center
        spinner.color = .white; spinner.hidesWhenStopped = true

        waveRow.axis = .horizontal; waveRow.spacing = 4; waveRow.alignment = .center
        for _ in 0..<26 {
            let b = UIView()
            b.backgroundColor = UIColor(red: 0.19, green: 0.82, blue: 0.35, alpha: 1)
            b.layer.cornerRadius = 2
            b.translatesAutoresizingMaskIntoConstraints = false
            b.widthAnchor.constraint(equalToConstant: 4).isActive = true
            let h = b.heightAnchor.constraint(equalToConstant: 4); h.isActive = true
            b.accessibilityIdentifier = "bar"
            waveRow.addArrangedSubview(b); bars.append(b)
        }
        hint.font = .systemFont(ofSize: 13)
        hint.textColor = UIColor(white: 0.78, alpha: 1)
        hint.textAlignment = .center

        let v = UIStackView(arrangedSubviews: [top, waveRow, hint])
        v.axis = .vertical; v.spacing = 14; v.alignment = .center
        for x in [card, v] as [UIView] { x.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(card); card.addSubview(v)
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 8), dot.heightAnchor.constraint(equalToConstant: 8),
            waveRow.heightAnchor.constraint(equalToConstant: 36),
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.widthAnchor.constraint(equalToConstant: 300),
            v.topAnchor.constraint(equalTo: card.topAnchor, constant: 22),
            v.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -18),
            v.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 20),
            v.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -20),
        ])
    }
    required init?(coder: NSCoder) { fatalError() }

    func show() {
        start = Date()
        cancelling = false
        levels = [CGFloat](repeating: 0.08, count: bars.count)
        spinner.stopAnimating(); dot.isHidden = false; waveRow.alpha = 1
        applyHint()
        tickTime(); redraw()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in self?.tickTime() }
        UIView.animate(withDuration: 0.15) { self.alpha = 1 }
        card.transform = CGAffineTransform(scaleX: 0.92, y: 0.92)
        UIView.animate(withDuration: 0.2, delay: 0, usingSpringWithDamping: 0.7, initialSpringVelocity: 0) { self.card.transform = .identity }
    }

    func setCancel(_ c: Bool) {
        guard c != cancelling else { return }
        cancelling = c
        applyHint()
        UIView.animate(withDuration: 0.15) {
            self.card.backgroundColor = c ? UIColor(red: 0.45, green: 0.14, blue: 0.13, alpha: 0.97)
                                          : UIColor(red: 0.23, green: 0.23, blue: 0.24, alpha: 0.97)
        }
    }

    private func applyHint() {
        hint.text = cancelling ? "松开 取消" : "松开 插入文字 · 上滑 取消"
        hint.textColor = cancelling ? .white : UIColor(white: 0.78, alpha: 1)
    }

    // 0…1 的音量
    func push(level: CGFloat) {
        let l = max(0.08, min(1, sqrt(level) * 3.2))
        levels.removeFirst(); levels.append(l)
        redraw()
    }

    private func redraw() {
        for (i, b) in bars.enumerated() {
            let h = 4 + levels[i] * 32
            b.constraints.first { $0.firstAttribute == .height }?.constant = h
        }
        UIView.animate(withDuration: 0.08) { self.waveRow.layoutIfNeeded() }
    }

    private func tickTime() {
        let s = Int(Date().timeIntervalSince(start))
        if !spinner.isAnimating { timeLabel.text = String(format: "正在听 %d:%02d", s / 60, s % 60) }
    }

    func recognizing() {
        timer?.invalidate()
        dot.isHidden = true
        spinner.startAnimating()
        timeLabel.text = "识别中…"
        hint.text = " "
        UIView.animate(withDuration: 0.2) { self.waveRow.alpha = 0.3 }
    }

    func hide() {
        timer?.invalidate()
        spinner.stopAnimating()
        UIView.animate(withDuration: 0.15) { self.alpha = 0 }
    }
}
