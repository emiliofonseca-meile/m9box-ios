//
// M9 Box: the minimized call. The call screen is dismissed but the retained CallViewController keeps the call, and this
// window floats over the app (Files, Conversas, any tab): a pill under the status bar for a voice call, a draggable tile
// with the remote video for a video call. Everything outside the pill / tile goes through to the app below.
//

import UIKit

enum M9TileCorner: CaseIterable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing
}

/// Pure geometry of the video tile (snap to the corner nearest to where the throw was heading).
enum M9TileMath {
    static let margin: CGFloat = 12
    /// Seconds of the finger's velocity added to the release point, same projection as the call screen thumbnail.
    static let snapProjection: CGFloat = 0.2

    static func size(in container: CGSize) -> CGSize {
        container.width > container.height ? CGSize(width: 160, height: 120) : CGSize(width: 120, height: 160)
    }

    static func origin(for corner: M9TileCorner, size: CGSize, container: CGSize, safe: UIEdgeInsets) -> CGPoint {
        let minX = safe.left + margin
        let maxX = max(minX, container.width - size.width - safe.right - margin)
        let minY = safe.top + margin
        let maxY = max(minY, container.height - size.height - safe.bottom - margin)
        switch corner {
        case .topLeading: return CGPoint(x: minX, y: minY)
        case .topTrailing: return CGPoint(x: maxX, y: minY)
        case .bottomLeading: return CGPoint(x: minX, y: maxY)
        case .bottomTrailing: return CGPoint(x: maxX, y: maxY)
        }
    }

    static func nearestCorner(center: CGPoint, velocity: CGPoint, size: CGSize, container: CGSize, safe: UIEdgeInsets) -> M9TileCorner {
        let projected = CGPoint(x: center.x + velocity.x * snapProjection, y: center.y + velocity.y * snapProjection)

        func distance(_ corner: M9TileCorner) -> CGFloat {
            let origin = self.origin(for: corner, size: size, container: container, safe: safe)
            return hypot(projected.x - (origin.x + size.width / 2), projected.y - (origin.y + size.height / 2))
        }

        return M9TileCorner.allCases.min { distance($0) < distance($1) } ?? .bottomTrailing
    }
}

private final class M9PassthroughWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let hit = super.hitTest(point, with: event)
        return hit === rootViewController?.view ? nil : hit
    }
}

final class M9CallMinimizedWindow {
    static let shared = M9CallMinimizedWindow()

    private var window: UIWindow?
    var isShowing: Bool { window != nil }

    /// Main thread only (called from the rooms manager delegate callbacks).
    func show(for call: CallViewController) {
        self.hide()
        guard let scene = UIApplication.shared.mainAppWindow?.windowScene
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }

        let window = M9PassthroughWindow(windowScene: scene)
        window.windowLevel = .normal + 1
        window.backgroundColor = .clear
        window.rootViewController = M9MinimizedCallViewController(call: call)
        NCLog.log("Minimized call window shown: \(call.minimizedVideoView != nil ? "tile" : "pill")")
        window.isHidden = false // never makeKey: the app's own window keeps the keyboard and the key status
        self.window = window
    }

    func hide() {
        (window?.rootViewController as? M9MinimizedCallViewController)?.stop()
        window?.isHidden = true
        window = nil
    }
}

private final class M9MinimizedCallViewController: UIViewController {
    private weak var call: CallViewController?
    private var timer: Timer?
    private let isVideo: Bool

    private let pill = UIView()
    private var pillTop: NSLayoutConstraint?
    private var pillBottom: NSLayoutConstraint?
    private let returnButton = UIButton(type: .custom)
    private var muteButton: UIButton?

    private let tile = UIView()
    private var corner = M9TileCorner.topTrailing
    private var isDragging = false

    init(call: CallViewController) {
        self.call = call
        self.isVideo = call.minimizedVideoView != nil
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        isVideo ? buildTile() : buildPill()
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.refresh() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Actions

    @objc private func restore() { NCRoomsManager.shared.restoreCall() }

    @objc private func toggleMute() {
        call?.audioButtonPressed(self)
        // the mute is applied on the WebRTC queue, so the icon follows a moment later
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.refresh() }
    }

    @objc private func hangUp() {
        guard let call else { return }
        call.hangup(forAll: call.hangsUpForAll)
    }

    private func refresh() {
        guard let call else { return }

        var configuration = returnButton.configuration
        configuration?.subtitle = call.minimizedTimeText
        returnButton.configuration = configuration

        call.isMicrophoneMuted { [weak self] muted in
            guard let self else { return }
            let name = muted ? "mic.slash.fill" : "mic.fill"
            guard let button = self.muteButton else { return }
            button.setImage(UIImage(systemName: name, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15)), for: .normal)
            button.backgroundColor = muted ? .white : UIColor(white: 1, alpha: 0.2)
            button.tintColor = muted ? .black : .white
            button.accessibilityValue = TalkLocalizedString(muted ? "Microphone disabled" : "Microphone enabled", comment: "")
        }
    }

    private func makeRoundButton(_ symbol: String, identifier: String, label: String, action: Selector, size: CGFloat) -> UIButton {
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = identifier
        button.accessibilityLabel = label
        button.addTarget(self, action: action, for: .touchUpInside)
        button.setImage(UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size * 0.42)), for: .normal)
        button.tintColor = .white
        button.backgroundColor = UIColor(white: 1, alpha: 0.2)
        button.layer.cornerRadius = size / 2
        button.widthAnchor.constraint(equalToConstant: size).isActive = true
        button.heightAnchor.constraint(equalToConstant: size).isActive = true
        return button
    }

    // MARK: - Pill (voice call)

    private func buildPill() {
        pill.accessibilityIdentifier = "m9CallPill"
        pill.backgroundColor = UIColor(red: 0.07, green: 0.45, blue: 0.27, alpha: 0.96)
        pill.layer.cornerRadius = 24
        pill.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pill)

        var configuration = UIButton.Configuration.plain()
        configuration.title = call?.minimizedTitle
        configuration.image = UIImage(systemName: "phone.fill")
        configuration.imagePadding = 10
        configuration.baseForegroundColor = .white
        configuration.titleAlignment = .leading
        configuration.titleLineBreakMode = .byTruncatingTail
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 15, weight: .semibold); return a }
        configuration.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular); return a }
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 2, leading: 0, bottom: 2, trailing: 0)
        returnButton.configuration = configuration
        returnButton.contentHorizontalAlignment = .leading
        returnButton.accessibilityIdentifier = "m9CallPillReturn"
        returnButton.accessibilityLabel = "\(TalkLocalizedString("Return to call", comment: "")), \(call?.minimizedTitle ?? "")"
        returnButton.addTarget(self, action: #selector(restore), for: .touchUpInside)

        let mute = makeRoundButton("mic.fill", identifier: "m9CallPillMute", label: TalkLocalizedString("Microphone", comment: ""), action: #selector(toggleMute), size: 36)
        let hang = makeRoundButton("phone.down.fill", identifier: "m9CallPillHangup", label: TalkLocalizedString("Hang up", comment: ""), action: #selector(hangUp), size: 36)
        hang.backgroundColor = .systemRed
        muteButton = mute
        let row = UIStackView(arrangedSubviews: [returnButton, mute, hang])
        row.spacing = 8
        row.alignment = .center
        row.translatesAutoresizingMaskIntoConstraints = false
        pill.addSubview(row)

        // the pill hides the navigation bar under it (back / close): a drag moves it to the bottom edge and back
        let top = pill.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 2)
        pillTop = top
        pillBottom = pill.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -2)
        top.isActive = true
        pill.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(pillDragged(_:))))
        NSLayoutConstraint.activate([
            pill.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 8),
            pill.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -8),
            pill.heightAnchor.constraint(equalToConstant: 52),
            row.leadingAnchor.constraint(equalTo: pill.leadingAnchor, constant: 12),
            row.trailingAnchor.constraint(equalTo: pill.trailingAnchor, constant: -8),
            row.topAnchor.constraint(equalTo: pill.topAnchor),
            row.bottomAnchor.constraint(equalTo: pill.bottomAnchor)
        ])
    }

    @objc private func pillDragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .changed:
            pill.transform = CGAffineTransform(translationX: 0, y: pan.translation(in: view).y)
        case .ended, .cancelled, .failed:
            let atBottom = pill.convert(CGPoint(x: 0, y: pill.bounds.midY), to: view).y + pan.velocity(in: view).y * 0.2 > view.bounds.midY
            pillTop?.isActive = !atBottom
            pillBottom?.isActive = atBottom
            UIView.animate(withDuration: 0.3) {
                self.pill.transform = .identity
                self.view.layoutIfNeeded()
            }
        default:
            break
        }
    }

    // MARK: - Tile (video call)

    private func buildTile() {
        tile.backgroundColor = .black
        tile.layer.cornerRadius = 14
        tile.layer.masksToBounds = true
        tile.layer.borderWidth = 1
        tile.layer.borderColor = UIColor(white: 1, alpha: 0.25).cgColor
        view.addSubview(tile)

        if let video = call?.minimizedVideoView {
            video.removeFromSuperview()
            video.frame = tile.bounds
            video.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            tile.addSubview(video)
        }

        // a button over the video: a tap brings the call back, a drag moves the tile
        let tap = UIButton(type: .custom)
        tap.frame = tile.bounds
        tap.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        tap.accessibilityIdentifier = "m9CallTile"
        tap.accessibilityLabel = "\(TalkLocalizedString("Return to call", comment: "")), \(call?.minimizedTitle ?? "")"
        tap.addTarget(self, action: #selector(restore), for: .touchUpInside)
        tap.addGestureRecognizer(UIPanGestureRecognizer(target: self, action: #selector(dragged(_:))))
        tile.addSubview(tap)

        let mute = makeRoundButton("mic.fill", identifier: "m9CallTileMute", label: TalkLocalizedString("Microphone", comment: ""), action: #selector(toggleMute), size: 30)
        let hang = makeRoundButton("phone.down.fill", identifier: "m9CallTileHangup", label: TalkLocalizedString("Hang up", comment: ""), action: #selector(hangUp), size: 30)
        hang.backgroundColor = .systemRed
        muteButton = mute
        let row = UIStackView(arrangedSubviews: [mute, hang])
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        tile.addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: tile.centerXAnchor),
            row.bottomAnchor.constraint(equalTo: tile.bottomAnchor, constant: -6)
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard isVideo, !isDragging else { return }
        tile.frame = tileFrame(for: corner)
    }

    private func tileFrame(for corner: M9TileCorner) -> CGRect {
        let size = M9TileMath.size(in: view.bounds.size)
        return CGRect(origin: M9TileMath.origin(for: corner, size: size, container: view.bounds.size, safe: view.safeAreaInsets), size: size)
    }

    @objc private func dragged(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            isDragging = true
        case .changed:
            let move = pan.translation(in: view)
            tile.center = CGPoint(x: tile.center.x + move.x, y: tile.center.y + move.y)
            pan.setTranslation(.zero, in: view)
        case .ended, .cancelled, .failed:
            let velocity = pan.velocity(in: view)
            corner = M9TileMath.nearestCorner(center: tile.center, velocity: velocity, size: tile.bounds.size, container: view.bounds.size, safe: view.safeAreaInsets)
            let target = tileFrame(for: corner)
            UIView.animate(withDuration: 0.4, delay: 0, usingSpringWithDamping: 0.8, initialSpringVelocity: 0, options: [.allowUserInteraction]) {
                self.tile.frame = target
            } completion: { _ in
                self.isDragging = false
            }
        default:
            break
        }
    }
}
