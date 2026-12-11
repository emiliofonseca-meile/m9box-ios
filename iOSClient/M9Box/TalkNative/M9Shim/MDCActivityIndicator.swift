//
// M9: replacement of MaterialComponents' MDCActivityIndicator (a CocoaPod that the app does not use).
// Same names and properties used by the upstream Talk code; ring drawn with a CAShapeLayer.
//

import UIKit

enum MDCActivityIndicatorMode: Int {
    case indeterminate = 0
    case determinate
}

// The ObjC name is fixed because CallParticipantViewCell.xib names the class without a module: without it the nib
// gets a plain UIView and awakeFromNib crashes on `radius` as soon as a remote participant joins.
@objc(MDCActivityIndicator) @objcMembers class MDCActivityIndicator: UIView {

    var radius: CGFloat = 10 { didSet { setNeedsLayout() } }
    var strokeWidth: CGFloat = 2 { didSet { setNeedsLayout() } }
    var cycleColors: [UIColor] = [.systemBlue] { didSet { ring.strokeColor = (cycleColors.first ?? .systemBlue).cgColor } }
    var indicatorMode: MDCActivityIndicatorMode = .indeterminate { didSet { updateMode() } }
    var progress: Float = 0 { didSet { if indicatorMode == .determinate { ring.strokeEnd = CGFloat(max(0, min(1, progress))) } } }
    var hidesWhenStopped = true
    private(set) var isAnimating = false

    private let ring = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        backgroundColor = .clear
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = (cycleColors.first ?? .systemBlue).cgColor
        ring.lineCap = .round
        layer.addSublayer(ring)
        updateMode()
        isHidden = hidesWhenStopped
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        ring.frame = bounds
        ring.lineWidth = strokeWidth
        ring.path = UIBezierPath(arcCenter: center, radius: max(radius - strokeWidth / 2, 1), startAngle: -.pi / 2, endAngle: 3 * .pi / 2, clockwise: true).cgPath
    }

    override var intrinsicContentSize: CGSize { CGSize(width: radius * 2, height: radius * 2) }

    func setProgress(_ progress: Float, animated: Bool) {
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        self.progress = progress
        CATransaction.commit()
    }

    func startAnimating() {
        isAnimating = true
        isHidden = false
        guard indicatorMode == .indeterminate, ring.animation(forKey: "spin") == nil else { return }
        let spin = CABasicAnimation(keyPath: "transform.rotation.z")
        spin.fromValue = 0
        spin.toValue = 2 * Double.pi
        spin.duration = 1.2
        spin.repeatCount = .infinity
        spin.isRemovedOnCompletion = false
        ring.add(spin, forKey: "spin")
    }

    func stopAnimating() {
        isAnimating = false
        ring.removeAnimation(forKey: "spin")
        if hidesWhenStopped { isHidden = true }
    }

    private func updateMode() {
        ring.removeAnimation(forKey: "spin")
        if indicatorMode == .indeterminate {
            ring.strokeEnd = 0.75
            if isAnimating { startAnimating() }
        } else {
            ring.strokeEnd = CGFloat(max(0, min(1, progress)))
        }
    }
}
