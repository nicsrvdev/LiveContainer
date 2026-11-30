import UIKit

/// The handle's app switcher (Ann 2026-11-30): the
/// card forms that replaced the slide-to-select
/// ribbon — an iPhone-style carousel of large cards
/// and an iPad-style grid of smaller ones. The cards
/// are fed still snapshots the manager caches, never
/// live windows (live surfaces are what made
/// Weizhu's card switcher stutter). Inside,
/// everything is taps and flicks: tap a card to
/// switch to it, swipe a card up to close its app,
/// tap the empty stage to dismiss. The last card is
/// Home. Pure presentation: every action is a
/// closure out to the manager.
enum LCMultitaskSwitcherStyle {
    case iphone
    case ipad
}

final class LCMultitaskSwitcherView: UIView, UIScrollViewDelegate, UIGestureRecognizerDelegate {
    struct Item {
        /// nil is the Home card.
        let uuid: String?
        let name: String
        var icon: UIImage?
        /// nil draws the placeholder (the app's icon,
        /// large): the app has no usable photo yet.
        let snapshot: UIImage?
    }

    var onSelect: ((String?, CGRect) -> Void)?
    var onCloseApp: ((String) -> Void)?
    var onHome: (() -> Void)?
    var onDismiss: (() -> Void)?

    private let style: LCMultitaskSwitcherStyle
    private var items: [Item]
    private let currentUUID: String?
    private let scrollView = UIScrollView()
    private var cards: [LCMultitaskSwitcherCard] = []
    private var didBuildCards = false
    private var didScrollToCurrent = false
    private var backgroundTap: UITapGestureRecognizer!

    init(style: LCMultitaskSwitcherStyle, items: [Item], currentUUID: String?) {
        self.style = style
        self.items = items
        self.currentUUID = currentUUID
        super.init(frame: .zero)
        scrollView.delegate = self
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delaysContentTouches = false
        scrollView.decelerationRate = .fast
        if style == .ipad {
            scrollView.alwaysBounceVertical = true
        }
        addSubview(scrollView)
        backgroundTap = UITapGestureRecognizer(target: self, action: #selector(backgroundTapped))
        backgroundTap.delegate = self
        addGestureRecognizer(backgroundTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // MARK: Entrance

    /// The pull's reveal: the switcher fades and
    /// settles in as the finger deepens, so opening by
    /// pull and opening by tap land in the same place.
    func setReveal(_ progress: CGFloat) {
        alpha = progress
        let scale = 0.96 + 0.04 * progress
        transform = CGAffineTransform(scaleX: scale, y: scale)
    }

    func animateIn() {
        UIView.animate(withDuration: 0.32, delay: 0,
                       usingSpringWithDamping: 0.86, initialSpringVelocity: 0,
                       options: [.beginFromCurrentState]) {
            self.alpha = 1
            self.transform = .identity
        }
    }

    /// An icon that was still loading when the
    /// switcher opened lands on its card.
    func setIcon(_ icon: UIImage, for uuid: String) {
        if let index = items.firstIndex(where: { $0.uuid == uuid }) {
            items[index].icon = icon
        }
        cards.first(where: { $0.uuid == uuid })?.setIcon(icon)
    }

    // MARK: Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        scrollView.frame = bounds
        if !didBuildCards, bounds.width > 0, bounds.height > 0 {
            didBuildCards = true
            buildCards()
        }
        if didBuildCards {
            layoutCards(animated: false)
        }
    }

    private func buildCards() {
        for item in items {
            let card = LCMultitaskSwitcherCard(
                item: item,
                headerHeight: style == .iphone ? 34 : 30,
                requiresFastCloseFlick: style == .ipad)
            card.onTap = { [weak self, weak card] in
                guard let self, let card else { return }
                if let uuid = card.uuid {
                    self.onSelect?(uuid, self.previewRect(of: card))
                } else {
                    self.onHome?()
                }
            }
            card.onCloseCommitted = { [weak self, weak card] in
                guard let self, let card, let uuid = card.uuid else { return }
                self.removeCard(card)
                self.onCloseApp?(uuid)
            }
            card.onClosePanBegan = { [weak self] in
                self?.scrollView.isScrollEnabled = false
            }
            card.onClosePanEnded = { [weak self] in
                self?.scrollView.isScrollEnabled = true
            }
            scrollView.addSubview(card)
            cards.append(card)
        }
    }

    private func removeCard(_ card: LCMultitaskSwitcherCard) {
        cards.removeAll { $0 === card }
        items.removeAll { $0.uuid == card.uuid }
        card.removeFromSuperview()
        layoutCards(animated: true)
    }

    private func previewRect(of card: LCMultitaskSwitcherCard) -> CGRect {
        guard let target = superview else { return .zero }
        return card.convert(card.previewRect, to: target)
    }

    /// The aspect a card's preview wants: its photo's
    /// own, or the stage's for placeholders (a
    /// maximized window is stage-shaped).
    private func previewAspect(of item: Item) -> CGFloat {
        if let snapshot = item.snapshot, snapshot.size.height > 0 {
            return snapshot.size.width / snapshot.size.height
        }
        return bounds.height > 0 ? bounds.width / bounds.height : 0.5
    }

    private func layoutCards(animated: Bool) {
        guard bounds.width > 0 else { return }
        let frames: [CGRect]
        switch style {
        case .iphone: frames = iphoneFrames()
        case .ipad: frames = ipadFrames()
        }
        let apply = {
            for (card, frame) in zip(self.cards, frames) {
                card.frame = frame
            }
        }
        if animated {
            UIView.animate(withDuration: 0.25, animations: apply)
        } else {
            apply()
        }
        if style == .iphone, !didScrollToCurrent,
           let index = items.firstIndex(where: { $0.uuid == currentUUID }),
           frames.indices.contains(index) {
            didScrollToCurrent = true
            let target = frames[index].midX - bounds.width / 2
            scrollView.contentOffset.x = min(max(target, 0),
                                             max(0, scrollView.contentSize.width - bounds.width))
        }
    }

    private func iphoneFrames() -> [CGRect] {
        let cardWidth = min(bounds.width * 0.76, 420)
        let gap: CGFloat = 14
        let headerHeight: CGFloat = 34
        let maxPreviewHeight = bounds.height - safeAreaInsets.top - safeAreaInsets.bottom
            - headerHeight - 56
        let inset = (bounds.width - cardWidth) / 2
        var frames: [CGRect] = []
        for (index, item) in items.enumerated() {
            let previewHeight = min(cardWidth / previewAspect(of: item), maxPreviewHeight)
            let cardHeight = headerHeight + previewHeight
            frames.append(CGRect(
                x: inset + CGFloat(index) * (cardWidth + gap),
                y: (bounds.height - cardHeight) / 2,
                width: cardWidth, height: cardHeight))
        }
        let contentWidth = inset * 2 + CGFloat(items.count) * cardWidth
            + CGFloat(max(items.count - 1, 0)) * gap
        scrollView.contentSize = CGSize(width: contentWidth, height: bounds.height)
        return frames
    }

    private func ipadFrames() -> [CGRect] {
        let margin: CGFloat = 20
        let gap: CGFloat = 18
        let headerHeight: CGFloat = 30
        let columns = bounds.width >= 700
            ? (items.count <= 6 ? 3 : 4)
            : (items.count <= 4 ? 2 : 3)
        let cardWidth = (bounds.width - margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
        // Row heights first (a row is as tall as its
        // tallest card), so a short content can be
        // centred on the stage.
        var rowHeights: [CGFloat] = []
        for (index, item) in items.enumerated() {
            let previewHeight = min(cardWidth / previewAspect(of: item), cardWidth * 1.45)
            let cardHeight = headerHeight + previewHeight
            let row = index / columns
            if row == rowHeights.count {
                rowHeights.append(cardHeight)
            } else {
                rowHeights[row] = max(rowHeights[row], cardHeight)
            }
        }
        let totalHeight = rowHeights.reduce(0, +) + gap * CGFloat(max(rowHeights.count - 1, 0))
        var y = max(safeAreaInsets.top + 20, (bounds.height - totalHeight) / 2)
        var frames: [CGRect] = []
        for (index, item) in items.enumerated() {
            let row = index / columns
            let column = index % columns
            let previewHeight = min(cardWidth / previewAspect(of: item), cardWidth * 1.45)
            frames.append(CGRect(
                x: margin + CGFloat(column) * (cardWidth + gap),
                y: y,
                width: cardWidth, height: headerHeight + previewHeight))
            if column == columns - 1 {
                y += rowHeights[row] + gap
            }
        }
        scrollView.contentSize = CGSize(
            width: bounds.width,
            height: max(bounds.height, y - gap + 28))
        return frames
    }

    // MARK: Scrolling

    /// The carousel snaps to the nearest card, the
    /// way the iPhone's own switcher does.
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard style == .iphone, !cards.isEmpty else { return }
        let centerX = targetContentOffset.pointee.x + bounds.width / 2
        var bestIndex = 0
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for (index, card) in cards.enumerated() {
            let distance = abs(card.frame.midX - centerX)
            if distance < bestDistance {
                bestDistance = distance
                bestIndex = index
            }
        }
        let target = cards[bestIndex].frame.midX - bounds.width / 2
        targetContentOffset.pointee.x = min(max(target, 0),
                                            max(0, scrollView.contentSize.width - bounds.width))
    }

    // MARK: Background tap

    @objc private func backgroundTapped() {
        onDismiss?()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === backgroundTap {
            // Only the empty stage dismisses: a tap
            // that lands on a card is the card's.
            let point = gestureRecognizer.location(in: self)
            return !cards.contains { card in
                card.convert(card.bounds, to: self).contains(point)
            }
        }
        return true
    }
}

/// One switcher card: a header (icon + name) over the
/// app's photo. The Home card wears a drawn house
/// tile and a placeholder body. A card takes a tap
/// and — for apps — an upward swipe that closes;
/// in the grid the swipe must be a real flick, so it
/// cannot fight the grid's own vertical scrolling.
private final class LCMultitaskSwitcherCard: UIView, UIGestureRecognizerDelegate {
    let uuid: String?
    var onTap: (() -> Void)?
    var onCloseCommitted: (() -> Void)?
    var onClosePanBegan: (() -> Void)?
    var onClosePanEnded: (() -> Void)?

    private let headerHeight: CGFloat
    private let requiresFastCloseFlick: Bool
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let previewContainer = UIView()
    private let previewView = UIImageView()
    private let slateView = UIView()
    private let placeholderIconView = UIImageView()
    private var closePan: UIPanGestureRecognizer!

    /// The photo's rect in the card's own coordinates:
    /// the manager grows the switched-to window out
    /// of exactly this rect.
    var previewRect: CGRect { previewContainer.frame }

    init(item: LCMultitaskSwitcherView.Item, headerHeight: CGFloat, requiresFastCloseFlick: Bool) {
        self.uuid = item.uuid
        self.headerHeight = headerHeight
        self.requiresFastCloseFlick = requiresFastCloseFlick
        super.init(frame: .zero)

        iconView.contentMode = .scaleAspectFill
        iconView.clipsToBounds = true
        iconView.layer.cornerRadius = 5.5
        iconView.layer.cornerCurve = .continuous
        addSubview(iconView)

        nameLabel.text = item.name
        nameLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        nameLabel.textColor = .white
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.shadowColor = UIColor.black.withAlphaComponent(0.35)
        nameLabel.shadowOffset = CGSize(width: 0, height: 1)
        addSubview(nameLabel)

        previewContainer.layer.shadowColor = UIColor.black.cgColor
        previewContainer.layer.shadowOpacity = 0.28
        previewContainer.layer.shadowRadius = 14
        previewContainer.layer.shadowOffset = CGSize(width: 0, height: 5)
        addSubview(previewContainer)

        if let snapshot = item.snapshot {
            previewView.image = snapshot
            previewView.contentMode = .scaleAspectFill
            previewView.clipsToBounds = true
            previewView.layer.cornerRadius = 20
            previewView.layer.cornerCurve = .continuous
            previewView.backgroundColor = UIColor(white: 0.12, alpha: 1)
            previewContainer.addSubview(previewView)
        } else {
            // The placeholder: a dark slate carrying
            // the app's icon large (or the house glyph
            // for Home) — an app with no photo yet
            // still gets a card worth tapping.
            slateView.backgroundColor = UIColor(white: 0.16, alpha: 1)
            slateView.clipsToBounds = true
            slateView.layer.cornerRadius = 20
            slateView.layer.cornerCurve = .continuous
            previewContainer.addSubview(slateView)
            placeholderIconView.contentMode = .scaleAspectFit
            slateView.addSubview(placeholderIconView)
        }
        if item.uuid == nil {
            iconView.image = Self.homeTile(size: 48)
            placeholderIconView.image = UIImage(systemName: "house.fill")?
                .withTintColor(.white, renderingMode: .alwaysOriginal)
        } else {
            iconView.image = item.icon
            placeholderIconView.image = item.icon
        }

        let tap = UITapGestureRecognizer(target: self, action: #selector(cardTapped))
        addGestureRecognizer(tap)
        if item.uuid != nil {
            closePan = UIPanGestureRecognizer(target: self, action: #selector(handleClosePan(_:)))
            closePan.delegate = self
            addGestureRecognizer(closePan)
            tap.require(toFail: closePan)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setIcon(_ icon: UIImage) {
        iconView.image = icon
        if uuid != nil {
            placeholderIconView.image = icon
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        iconView.frame = CGRect(x: 2, y: (headerHeight - 24) / 2, width: 24, height: 24)
        nameLabel.frame = CGRect(x: 32, y: 0, width: bounds.width - 32, height: headerHeight)
        previewContainer.frame = CGRect(x: 0, y: headerHeight,
                                        width: bounds.width, height: bounds.height - headerHeight)
        previewContainer.layer.shadowPath = UIBezierPath(
            roundedRect: previewContainer.bounds, cornerRadius: 20).cgPath
        previewView.frame = previewContainer.bounds
        if slateView.superview != nil {
            slateView.frame = previewContainer.bounds
            placeholderIconView.frame = CGRect(
                x: (slateView.bounds.width - 64) / 2, y: (slateView.bounds.height - 64) / 2,
                width: 64, height: 64)
        }
    }

    @objc private func cardTapped() {
        onTap?()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === closePan {
            // Upward only, and clearly more up than
            // sideways; the grid additionally demands a
            // flick, so its scrolling keeps the slow
            // drags.
            let velocity = closePan.velocity(in: self)
            guard velocity.y < 0, abs(velocity.y) > abs(velocity.x) else { return false }
            return !requiresFastCloseFlick || velocity.y < -250
        }
        return true
    }

    @objc private func handleClosePan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        switch gesture.state {
        case .began:
            onClosePanBegan?()
        case .changed:
            let ty = min(translation.y, 0)
            transform = CGAffineTransform(translationX: 0, y: ty)
            alpha = 1 - min(-ty / 320, 0.65)
        case .ended, .cancelled:
            let ty = min(translation.y, 0)
            let velocityY = gesture.velocity(in: self).y
            if gesture.state == .ended, ty < -90 || velocityY < -500 {
                UIView.animate(withDuration: 0.22, animations: {
                    self.transform = CGAffineTransform(translationX: 0, y: ty - 380)
                    self.alpha = 0
                }, completion: { _ in
                    self.onCloseCommitted?()
                })
            } else {
                UIView.animate(withDuration: 0.3, delay: 0,
                               usingSpringWithDamping: 0.85, initialSpringVelocity: 0,
                               options: []) {
                    self.transform = .identity
                    self.alpha = 1
                }
                onClosePanEnded?()
            }
        default:
            break
        }
    }

    /// The Home tile, drawn like the dock's home
    /// button (same corner ratio, a house glyph on a
    /// faint primary fill) so the switcher and the
    /// dock read as one family.
    private static func homeTile(size: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = UIScreen.main.scale
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: format)
        return renderer.image { _ in
            let rect = CGRect(x: 0, y: 0, width: size, height: size)
            let tile = UIBezierPath(roundedRect: rect, cornerRadius: size * 0.2667)
            UIColor.label.withAlphaComponent(0.08).setFill()
            tile.fill()
            let config = UIImage.SymbolConfiguration(pointSize: size * 0.5, weight: .semibold)
            if let glyph = UIImage(systemName: "house.fill", withConfiguration: config)?
                .withTintColor(.label, renderingMode: .alwaysOriginal) {
                glyph.draw(in: CGRect(
                    x: (size - glyph.size.width) / 2,
                    y: (size - glyph.size.height) / 2,
                    width: glyph.size.width,
                    height: glyph.size.height))
            }
        }
    }
}
