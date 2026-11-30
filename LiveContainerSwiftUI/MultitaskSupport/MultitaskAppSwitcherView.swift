import UIKit

/// The handle's app switcher (Ann 2026-11-30): the
/// card grid that replaced the slide-to-select
/// ribbon (an iPhone-style carousel shipped first
/// and was ordered out the same day; the grid is
/// the only card form now). The cards are fed
/// still snapshots the apps photograph of
/// themselves (the host cannot draw a guest's
/// scene surface; its attempts came out white),
/// never live windows — live surfaces are what
/// made Weizhu's card switcher stutter. The grid
/// fills the stage — two columns, three rows to a
/// screen on the phone — and a grid short of a
/// screenful centres itself instead of hugging
/// the top. Inside, everything is taps and
/// flicks: tap a card to switch to it, swipe a
/// card up to close its app, drag anywhere to
/// move the grid, and tap the empty stage to go
/// Home (there is no Home card anymore; Ann asked
/// for it gone). Pure presentation: every action
/// is a closure out to the manager.

/// A switcher card is a miniature of the app's
/// screen, so its corners take the screen's own
/// corner radius scaled by the same factor the
/// card is scaled by (Ann 2026-11-30: the cards'
/// corners must match the iPhone's and iPad's own
/// switcher) — a big card is deeply round, a small
/// one only a little. The screen's
/// radius is read off the display itself, with a
/// proportional fallback for displays that do not
/// report one.
enum LCSwitcherCardMetrics {
    static let displayCornerRadius: CGFloat = {
        for key in ["_displayCornerRadius", "displayCornerRadius"] {
            if let value = UIScreen.main.value(forKey: key) as? NSNumber,
               value.doubleValue > 0 {
                return CGFloat(value.doubleValue)
            }
        }
        return UIScreen.main.bounds.width * 0.128
    }()

    static func previewCornerRadius(previewWidth: CGFloat) -> CGFloat {
        let screenWidth = UIScreen.main.bounds.width
        guard screenWidth > 0, previewWidth > 0 else { return 20 }
        return min(55, max(6, displayCornerRadius * previewWidth / screenWidth))
    }
}

final class LCMultitaskSwitcherView: UIView, UIGestureRecognizerDelegate {
    struct Item {
        let uuid: String
        let name: String
        var icon: UIImage?
        /// nil draws the placeholder (the app's icon,
        /// large): the app has no usable photo yet.
        var snapshot: UIImage?
    }

    var onSelect: ((String, CGRect) -> Void)?
    var onCloseApp: ((String) -> Void)?
    var onDismiss: (() -> Void)?

    private var items: [Item]
    private let scrollView = UIScrollView()
    private var cards: [LCMultitaskSwitcherCard] = []
    private var didBuildCards = false
    private var backgroundTap: UITapGestureRecognizer!
    /// The grid's drag: one pan on the whole stage
    /// drives the scroll view's offset, so a drag
    /// that starts on empty stage moves the cards
    /// exactly like a drag that starts on a card
    /// (Ann 2026-11-30: off-card drags used to leave
    /// the cards standing still).
    private var stagePan: UIPanGestureRecognizer?
    private var stagePanStartOffset: CGFloat = 0
    private var stageSettleAnimator: UIViewPropertyAnimator?

    init(items: [Item]) {
        self.items = items
        super.init(frame: .zero)
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.delaysContentTouches = false
        // The grid is driven by the stage pan below,
        // not by the scroll view's own gesture: one
        // driver for the whole stage.
        scrollView.isScrollEnabled = false
        scrollView.bounces = false
        let pan = UIPanGestureRecognizer(
            target: self, action: #selector(handleStagePan(_:)))
        pan.delegate = self
        addGestureRecognizer(pan)
        stagePan = pan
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

    /// A photo the app took of itself after the
    /// switcher opened (the host asks every running
    /// app for a fresh one at open) lands on its
    /// card, replacing the placeholder or the older
    /// photo filed earlier.
    func setSnapshot(_ snapshot: UIImage, for uuid: String) {
        guard let index = items.firstIndex(where: { $0.uuid == uuid }) else { return }
        items[index].snapshot = snapshot
        cards.first(where: { $0.uuid == uuid })?.setSnapshot(snapshot)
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
                headerHeight: 30,
                requiresFastCloseFlick: true)
            card.onTap = { [weak self, weak card] in
                guard let self, let card else { return }
                self.onSelect?(card.uuid, self.previewRect(of: card))
            }
            card.onCloseCommitted = { [weak self, weak card] in
                guard let self, let card else { return }
                self.removeCard(card)
                self.onCloseApp?(card.uuid)
            }
            // A committed close flick outranks the
            // stage drag; a slow drag fails the
            // flick's test at once and the stage
            // takes the scroll.
            stagePan?.require(toFail: card.closePanRecognizer)
            scrollView.addSubview(card)
            cards.append(card)
        }
    }

    private func removeCard(_ card: LCMultitaskSwitcherCard) {
        if let index = cards.firstIndex(where: { $0 === card }) {
            cards.remove(at: index)
            items.remove(at: index)
        }
        card.removeFromSuperview()
        layoutCards(animated: true)
    }

    private func previewRect(of card: LCMultitaskSwitcherCard) -> CGRect {
        guard let target = superview else { return .zero }
        return card.convert(card.previewRect, to: target)
    }

    private func layoutCards(animated: Bool) {
        guard bounds.width > 0 else { return }
        let frames = gridFrames()
        let apply = {
            for (index, card) in self.cards.enumerated() {
                card.frame = frames[index]
            }
        }
        if animated {
            UIView.animate(withDuration: 0.25, animations: apply)
        } else {
            apply()
        }
        // Content may have shrunk under the current
        // offset (a card was closed): settle back
        // into range.
        let maxOffset = max(0, scrollView.contentSize.height - bounds.height)
        if scrollView.contentOffset.y > maxOffset {
            scrollView.contentOffset.y = maxOffset
        }
    }

    /// The grid: fixed columns (two on the phone,
    /// four on a wide stage) and rows sized so a
    /// full screenful — three rows in portrait, two
    /// in landscape — exactly fills the stage
    /// between the safe areas (Ann 2026-11-30: two
    /// columns, three rows, filled top to bottom).
    /// A grid short of a screenful keeps the same
    /// card size and centres itself on the stage; a
    /// longer one starts at the top and scrolls
    /// under the stage drag. Every card is the same
    /// size; a snapshot is cropped to fill its
    /// preview, never the other way round.
    private func gridFrames() -> [CGRect] {
        let margin: CGFloat = 20
        let gap: CGFloat = 18
        let columns = bounds.width >= 700 ? 4 : 2
        let rowsPerScreen = bounds.height >= bounds.width ? 3 : 2
        let cardWidth = (bounds.width - margin * 2 - gap * CGFloat(columns - 1)) / CGFloat(columns)
        let topPad = safeAreaInsets.top + 20
        let bottomPad = safeAreaInsets.bottom + 20
        let available = bounds.height - topPad - bottomPad
        let cardHeight = (available - gap * CGFloat(rowsPerScreen - 1)) / CGFloat(rowsPerScreen)
        let rows = (items.count + columns - 1) / columns
        let totalHeight = CGFloat(rows) * cardHeight + gap * CGFloat(max(rows - 1, 0))
        let startY = rows <= rowsPerScreen
            ? topPad + (available - totalHeight) / 2
            : topPad
        var frames: [CGRect] = []
        for index in items.indices {
            let row = index / columns
            let column = index % columns
            frames.append(CGRect(
                x: margin + CGFloat(column) * (cardWidth + gap),
                y: startY + CGFloat(row) * (cardHeight + gap),
                width: cardWidth, height: cardHeight))
        }
        scrollView.contentSize = CGSize(
            width: bounds.width,
            height: max(bounds.height, startY + totalHeight + bottomPad))
        return frames
    }

    // MARK: The grid's stage drag

    /// The whole grid follows any vertical drag,
    /// wherever on the stage it starts: past either
    /// end the cards resist and spring back, and a
    /// flick coasts to a stop inside the range.
    @objc private func handleStagePan(_ gesture: UIPanGestureRecognizer) {
        let maxOffset = max(0, scrollView.contentSize.height - bounds.height)
        switch gesture.state {
        case .began:
            stageSettleAnimator?.stopAnimation(true)
            stageSettleAnimator = nil
            stagePanStartOffset = scrollView.contentOffset.y
        case .changed:
            let raw = stagePanStartOffset - gesture.translation(in: self).y
            var offset = raw
            if raw < 0 {
                offset = raw * 0.35
            } else if raw > maxOffset {
                offset = maxOffset + (raw - maxOffset) * 0.35
            }
            scrollView.contentOffset.y = offset
        case .ended, .cancelled:
            let velocity = -gesture.velocity(in: self).y
            let projected = scrollView.contentOffset.y + velocity * 0.22
            let target = min(max(projected, 0), maxOffset)
            let distance = abs(target - scrollView.contentOffset.y)
            let animator = UIViewPropertyAnimator(
                duration: min(0.5, max(0.18, Double(distance) / 1400)),
                curve: .easeOut) {
                self.scrollView.contentOffset.y = target
            }
            stageSettleAnimator = animator
            animator.startAnimation()
        default:
            break
        }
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
/// app's photo. A card takes a tap and an upward
/// swipe that closes its app; in the grid the swipe
/// must be a real flick, so it cannot fight the
/// grid's own dragging.
private final class LCMultitaskSwitcherCard: UIView, UIGestureRecognizerDelegate {
    let uuid: String
    var onTap: (() -> Void)?
    var onCloseCommitted: (() -> Void)?

    private let headerHeight: CGFloat
    private let requiresFastCloseFlick: Bool
    private let iconView = UIImageView()
    private let nameLabel = UILabel()
    private let previewContainer = UIView()
    private let previewView = UIImageView()
    private let slateView = UIView()
    private let placeholderIconView = UIImageView()
    let closePanRecognizer: UIPanGestureRecognizer

    /// The photo's rect in the card's own coordinates:
    /// the manager grows the switched-to window out
    /// of exactly this rect.
    var previewRect: CGRect { previewContainer.frame }

    init(item: LCMultitaskSwitcherView.Item, headerHeight: CGFloat, requiresFastCloseFlick: Bool) {
        self.uuid = item.uuid
        self.headerHeight = headerHeight
        self.requiresFastCloseFlick = requiresFastCloseFlick
        self.closePanRecognizer = UIPanGestureRecognizer()
        super.init(frame: .zero)

        iconView.contentMode = .scaleAspectFill
        iconView.clipsToBounds = true
        iconView.layer.cornerRadius = 5.5
        iconView.layer.cornerCurve = .continuous
        iconView.image = item.icon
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

        // The photo, when there is one; the slate
        // (dark, the app's icon large) until there is.
        // Both are built: a photo the app takes after
        // the switcher opens swaps in over the slate.
        previewView.image = item.snapshot
        previewView.contentMode = .scaleAspectFill
        previewView.clipsToBounds = true
        previewView.layer.cornerCurve = .continuous
        previewView.backgroundColor = UIColor(white: 0.12, alpha: 1)
        previewView.isHidden = item.snapshot == nil
        previewContainer.addSubview(previewView)

        slateView.backgroundColor = UIColor(white: 0.16, alpha: 1)
        slateView.clipsToBounds = true
        slateView.layer.cornerCurve = .continuous
        slateView.isHidden = item.snapshot != nil
        previewContainer.addSubview(slateView)
        placeholderIconView.contentMode = .scaleAspectFit
        placeholderIconView.image = item.icon
        slateView.addSubview(placeholderIconView)

        let tap = UITapGestureRecognizer(target: self, action: #selector(cardTapped))
        addGestureRecognizer(tap)
        closePanRecognizer.addTarget(self, action: #selector(handleClosePan(_:)))
        closePanRecognizer.delegate = self
        addGestureRecognizer(closePanRecognizer)
        tap.require(toFail: closePanRecognizer)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setIcon(_ icon: UIImage) {
        iconView.image = icon
        placeholderIconView.image = icon
    }

    func setSnapshot(_ snapshot: UIImage) {
        previewView.image = snapshot
        previewView.isHidden = false
        slateView.isHidden = true
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        iconView.frame = CGRect(x: 2, y: (headerHeight - 24) / 2, width: 24, height: 24)
        nameLabel.frame = CGRect(x: 32, y: 0, width: bounds.width - 32, height: headerHeight)
        previewContainer.frame = CGRect(x: 0, y: headerHeight,
                                        width: bounds.width, height: bounds.height - headerHeight)
        let cornerRadius = LCSwitcherCardMetrics.previewCornerRadius(
            previewWidth: previewContainer.bounds.width)
        previewView.layer.cornerRadius = cornerRadius
        slateView.layer.cornerRadius = cornerRadius
        previewContainer.layer.shadowPath = UIBezierPath(
            roundedRect: previewContainer.bounds, cornerRadius: cornerRadius).cgPath
        previewView.frame = previewContainer.bounds
        slateView.frame = previewContainer.bounds
        placeholderIconView.frame = CGRect(
            x: (slateView.bounds.width - 64) / 2, y: (slateView.bounds.height - 64) / 2,
            width: 64, height: 64)
    }

    @objc private func cardTapped() {
        onTap?()
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if gestureRecognizer === closePanRecognizer {
            // Upward only, and clearly more up than
            // sideways; the grid additionally demands a
            // flick, so its dragging keeps the slow
            // drags.
            let velocity = closePanRecognizer.velocity(in: self)
            guard velocity.y < 0, abs(velocity.y) > abs(velocity.x) else { return false }
            return !requiresFastCloseFlick || velocity.y < -250
        }
        return true
    }

    @objc private func handleClosePan(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        switch gesture.state {
        case .began:
            break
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
            }
        default:
            break
        }
    }
}
