import AppKit

// MARK: - Мелкие строительные блоки интерфейса

/// Тёплая палитра из панк-версии 3.1: терракота, песок, уголь.
enum Palette {
    static let rust = NSColor(calibratedRed: 0.66, green: 0.31, blue: 0.25, alpha: 1)      // кнопки, акцент
    static let sand = NSColor(calibratedRed: 0.85, green: 0.68, blue: 0.36, alpha: 1)      // бывший песок
    static let ink = NSColor(calibratedRed: 0.13, green: 0.11, blue: 0.10, alpha: 1)       // фон
    static let card = NSColor(calibratedRed: 0.16, green: 0.13, blue: 0.11, alpha: 1)      // панели
    static let cream = NSColor(calibratedRed: 0.91, green: 0.87, blue: 0.79, alpha: 1)     // текст на тёмном
    static let paper = NSColor(calibratedRed: 0.93, green: 0.89, blue: 0.82, alpha: 1)     // бумага карточек
    static let paperPink = NSColor(calibratedRed: 0.91, green: 0.72, blue: 0.67, alpha: 1) // подозрительное
    static let yellow = NSColor(calibratedRed: 0.85, green: 0.69, blue: 0.37, alpha: 1)    // активный пункт, заголовок
}

enum Style {
    static let pageInset: CGFloat = 26

    static let inverseLabel = Palette.ink

    static let title = NSFont.systemFont(ofSize: 26, weight: .semibold)
    static let subtitle = NSFont.systemFont(ofSize: 13, weight: .regular)
    static let cardTitle = NSFont.systemFont(ofSize: 11, weight: .semibold)
    static let body = NSFont.systemFont(ofSize: 13, weight: .regular)
    static let metric = NSFont.monospacedDigitSystemFont(ofSize: 15, weight: .medium)
    static let big = NSFont.monospacedDigitSystemFont(ofSize: 38, weight: .semibold)
    static let mono = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)
}

func makeLabel(_ text: String,
               font: NSFont = Style.body,
               color: NSColor = .labelColor,
               lines: Int = 1) -> NSTextField {
    let label = NSTextField(wrappingLabelWithString: text)
    label.font = font
    label.textColor = color
    label.isSelectable = false
    label.isEditable = false
    label.drawsBackground = false
    label.lineBreakMode = lines == 1 ? .byTruncatingTail : .byWordWrapping
    label.maximumNumberOfLines = lines
    label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    return label
}

func objectsLabel(_ count: Int) -> String {
    let mod100 = count % 100
    let mod10 = count % 10
    if mod100 >= 11 && mod100 <= 14 { return "\(count) объектов" }
    switch mod10 {
    case 1: return "\(count) объект"
    case 2, 3, 4: return "\(count) объекта"
    default: return "\(count) объектов"
    }
}

func spacer() -> NSView {
    let view = NSView()
    view.setContentHuggingPriority(.defaultLow, for: .horizontal)
    view.setContentHuggingPriority(.defaultLow, for: .vertical)
    return view
}

func vstack(_ views: [NSView], spacing: CGFloat = 10, alignment: NSLayoutConstraint.Attribute = .leading) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .vertical
    stack.alignment = alignment
    stack.distribution = .fill
    stack.spacing = spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
}

func hstack(_ views: [NSView], spacing: CGFloat = 10) -> NSStackView {
    let stack = NSStackView(views: views)
    stack.orientation = .horizontal
    stack.alignment = .centerY
    stack.distribution = .fill
    stack.spacing = spacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    return stack
}

// MARK: - Карточка

final class CardView: NSView {
    private let inner: NSStackView

    private let danger: Bool

    init(title: String, subtitle: String? = nil, content: [NSView], danger: Bool = false) {
        inner = vstack(content, spacing: 8)
        self.danger = danger
        super.init(frame: .zero)
        // Внутри бумажной карточки — светлое оформление: системные цвета текста
        // автоматически становятся тёмными.
        appearance = NSAppearance(named: .aqua)

        var headerViews: [NSView] = []
        let titleLabel = makeLabel(title.uppercased(), font: Style.cardTitle, color: .secondaryLabelColor)
        headerViews.append(titleLabel)
        if let subtitle {
            headerViews.append(makeLabel(subtitle, font: .systemFont(ofSize: 11), color: .tertiaryLabelColor))
        }
        let header = vstack(headerViews, spacing: 1)
        header.alignment = .leading
        for view in inner.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: inner.widthAnchor).isActive = true
        }
        let all = vstack([header, inner], spacing: 12)
        all.alignment = .leading
        addSubview(all)
        NSLayoutConstraint.activate([
            header.widthAnchor.constraint(equalTo: all.widthAnchor),
            inner.widthAnchor.constraint(equalTo: all.widthAnchor)
        ])
        NSLayoutConstraint.activate([
            all.topAnchor.constraint(equalTo: topAnchor, constant: 16),
            all.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            all.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            all.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -16)
        ])
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }

    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        guard let layer else { return }
        layer.cornerRadius = 3
        layer.backgroundColor = (danger ? Palette.paperPink : Palette.paper).cgColor
        layer.borderWidth = 2
        layer.borderColor = Palette.ink.cgColor
        layer.shadowColor = NSColor.black.cgColor
        layer.shadowOpacity = 0.55
        layer.shadowRadius = 0
        layer.shadowOffset = CGSize(width: 3, height: -3)
        layer.masksToBounds = false
    }
}

// MARK: - Полоса заполнения

final class BarView: NSView {
    var value: Double = 0 { didSet { needsDisplay = true } }
    var tint: NSColor = .labelColor { didSet { needsDisplay = true } }
    var trackAlpha: CGFloat = 0.10
    private let height: CGFloat

    init(height: CGFloat = 6) {
        self.height = height
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: height).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ dirtyRect: NSRect) {
        let radius = bounds.height / 2
        NSColor.labelColor.withAlphaComponent(trackAlpha).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: radius, yRadius: radius).fill()

        let clamped = min(max(value, 0), 1)
        guard clamped > 0 else { return }
        let width = max(2, bounds.width * clamped)
        let fillRect = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        tint.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: fillRect, xRadius: radius, yRadius: radius).fill()
    }
}

// MARK: - Строка «подпись — значение»

final class MetricRow: NSView {
    init(label: String, value: String, detail: String? = nil) {
        super.init(frame: .zero)
        let left = makeLabel(label, font: .systemFont(ofSize: 12.5), color: .secondaryLabelColor)
        let right = makeLabel(value, font: Style.metric, color: .labelColor)
        right.alignment = .right
        right.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        let row = hstack([left, spacer(), right])
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        translatesAutoresizingMaskIntoConstraints = false
        if let detail {
            _ = detail
        }
    }

    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Кнопки

final class PillButton: NSButton {
    enum Kind { case primary, secondary }

    private let kind: Kind

    init(title: String, kind: Kind = .secondary, target: AnyObject?, action: Selector?) {
        self.kind = kind
        super.init(frame: .zero)
        self.title = title
        self.target = target
        self.action = action
        self.isBordered = false
        self.bezelStyle = .regularSquare
        self.setButtonType(.momentaryPushIn)
        self.attributedTitle = PillButton.attributed(title: title, kind: kind)
        self.wantsLayer = true
        self.layer?.cornerRadius = 4
        self.layer?.backgroundColor = backgroundColor.cgColor
        self.translatesAutoresizingMaskIntoConstraints = false
        heightAnchor.constraint(equalToConstant: 30).isActive = true
        widthAnchor.constraint(greaterThanOrEqualToConstant: 96).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func attributed(title: String, kind: Kind) -> NSAttributedString {
        let color: NSColor = kind == .primary ? Palette.ink : Palette.cream
        return NSAttributedString(string: title.uppercased(), attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .heavy),
            .foregroundColor: color,
            .kern: 0.5
        ])
    }

    private var backgroundColor: NSColor {
        kind == .primary ? Palette.yellow : Palette.rust
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        return NSSize(width: size.width + 26, height: 30)
    }

    override var isEnabled: Bool {
        didSet {
            alphaValue = isEnabled ? 1 : 0.35
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = backgroundColor.cgColor
        attributedTitle = PillButton.attributed(title: title, kind: kind)
    }
}

// MARK: - Контейнер с прокруткой

final class ScrollStack: NSView {
    let stack: NSStackView
    private let scroll = NSScrollView()

    init() {
        stack = NSStackView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 14
        stack.translatesAutoresizingMaskIntoConstraints = false

        let document = FlippedView()
        document.addSubview(stack)
        document.translatesAutoresizingMaskIntoConstraints = false

        scroll.documentView = document
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.hasHorizontalScroller = false
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scroll)

        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: topAnchor),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),

            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),

            stack.topAnchor.constraint(equalTo: document.topAnchor),
            stack.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: Style.pageInset),
            stack.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -Style.pageInset),
            stack.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -24)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func setContent(_ views: [NSView]) {
        stack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for view in views {
            stack.addArrangedSubview(view)
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }
}

final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

// MARK: - Шапка страницы

final class PageHeader: NSView {
    init(title: String, subtitle: String, trailing: [NSView] = []) {
        super.init(frame: .zero)

        // Жёлтая бумажная полоска с заголовком, как в макете.
        let strip = NSView()
        strip.wantsLayer = true
        strip.layer?.backgroundColor = Palette.yellow.cgColor
        strip.layer?.borderWidth = 1.5
        strip.layer?.borderColor = Palette.ink.cgColor
        strip.layer?.shadowColor = NSColor.black.cgColor
        strip.layer?.shadowOpacity = 0.5
        strip.layer?.shadowRadius = 0
        strip.layer?.shadowOffset = CGSize(width: 3, height: -3)
        strip.translatesAutoresizingMaskIntoConstraints = false

        let titleLabel = makeLabel(title.uppercased(),
                                   font: .systemFont(ofSize: 24, weight: .heavy),
                                   color: Palette.ink)
        strip.addSubview(titleLabel)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: strip.topAnchor, constant: 4),
            titleLabel.bottomAnchor.constraint(equalTo: strip.bottomAnchor, constant: -5),
            titleLabel.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 12),
            titleLabel.trailingAnchor.constraint(equalTo: strip.trailingAnchor, constant: -14),
            strip.heightAnchor.constraint(equalToConstant: 40)
        ])

        let subtitleLabel = makeLabel(subtitle, font: Style.subtitle,
                                      color: Palette.cream.withAlphaComponent(0.72))
        let texts = vstack([strip, subtitleLabel], spacing: 8)
        let row = hstack([texts] + trailing)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Style.pageInset),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Style.pageInset),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12)
        ])
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError() }
}

// MARK: - Логотип «КРЫСА» из бумажных букв

final class LogoView: NSView {
    private let letters: [(String, NSColor, NSColor)] = [
        ("К", Palette.rust, Palette.paper),
        ("Р", Palette.paper, Palette.ink),
        ("Ы", Palette.ink, Palette.paper),
        ("С", Palette.yellow, Palette.ink),
        ("А", Palette.rust, Palette.paper)
    ]

    override var intrinsicContentSize: NSSize { NSSize(width: 158, height: 46) }

    override func draw(_ dirtyRect: NSRect) {
        let tileW: CGFloat = 26, tileH: CGFloat = 34, gap: CGFloat = 4
        let angles: [CGFloat] = [-8, 5, -4, 7, -7]
        for (index, item) in letters.enumerated() {
            let rect = NSRect(x: 2 + CGFloat(index) * (tileW + gap), y: 5, width: tileW, height: tileH)
            NSGraphicsContext.saveGraphicsState()
            let transform = NSAffineTransform()
            transform.translateX(by: rect.midX, yBy: rect.midY)
            transform.rotate(byDegrees: angles[index])
            transform.translateX(by: -rect.midX, yBy: -rect.midY)
            transform.concat()

            item.1.setFill()
            NSBezierPath(rect: rect).fill()
            Palette.ink.setStroke()
            let border = NSBezierPath(rect: rect)
            border.lineWidth = 1.2
            border.stroke()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 21, weight: .black),
                .foregroundColor: item.2
            ]
            let text = item.0 as NSString
            let size = text.size(withAttributes: attrs)
            text.draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: attrs)
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}

// MARK: - Пунктирный разделитель

final class DashedDivider: NSView {
    override func draw(_ dirtyRect: NSRect) {
        Palette.rust.setStroke()
        let path = NSBezierPath()
        path.move(to: NSPoint(x: bounds.midX, y: 0))
        path.line(to: NSPoint(x: bounds.midX, y: bounds.height))
        path.lineWidth = 3
        path.setLineDash([7, 5], count: 2, phase: 0)
        path.stroke()
    }
}

// MARK: - Круглый индикатор (как «78%» в макете)

final class CircleBadgeView: NSView {
    private var value: Int

    init(percent: Int) {
        value = percent
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 74).isActive = true
        heightAnchor.constraint(equalToConstant: 74).isActive = true
    }

    required init?(coder: NSCoder) { fatalError() }

    func setPercent(_ percent: Int) {
        guard percent != value else { return }
        value = percent
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 4, dy: 4)
        Palette.rust.setFill()
        NSBezierPath(ovalIn: rect).fill()

        Palette.cream.setStroke()
        let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
        ring.lineWidth = 2.5
        ring.stroke()

        Palette.ink.setStroke()
        let inner = NSBezierPath(ovalIn: rect.insetBy(dx: 5, dy: 5))
        inner.lineWidth = 1.5
        inner.stroke()

        let text = "\(value)%" as NSString
        let attrs: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 20, weight: .bold),
            .foregroundColor: Palette.ink
        ]
        let size = text.size(withAttributes: attrs)
        text.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2), withAttributes: attrs)
    }
}

// MARK: - Плашка «Доступно обновление» в правом нижнем углу

final class UpdateBadge: NSView {
    private var onClick: (() -> Void)?

    init(version: String, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 14
        layer?.cornerCurve = .continuous
        layer?.backgroundColor = Palette.sand.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.30
        layer?.shadowRadius = 12
        layer?.shadowOffset = CGSize(width: 0, height: -3)

        let icon = NSImageView()
        icon.image = NSImage(systemSymbolName: "arrow.down.circle.fill", accessibilityDescription: nil)
        icon.contentTintColor = Style.inverseLabel
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.widthAnchor.constraint(equalToConstant: 22).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 24).isActive = true

        let title = makeLabel("Доступно обновление \(version)",
                              font: .systemFont(ofSize: 12.5, weight: .semibold), color: Style.inverseLabel)
        let hint = makeLabel("Нажмите, чтобы установить",
                             font: .systemFont(ofSize: 11), color: Style.inverseLabel.withAlphaComponent(0.7))
        let texts = vstack([title, hint], spacing: 1)
        let row = hstack([icon, texts], spacing: 10)
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -9)
        ])

        let gesture = NSClickGestureRecognizer(target: self, action: #selector(tapped))
        addGestureRecognizer(gesture)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        layer?.backgroundColor = Palette.sand.cgColor
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .pointingHand)
    }

    @objc private func tapped() { onClick?() }
}
