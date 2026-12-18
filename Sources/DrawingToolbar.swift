import AppKit

private final class ToolbarButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Barre d'outils en verre, en haut de l'écran pendant le mode dessin.
/// Ligne 1 : outils, épaisseur, couleurs, actions. Ligne 2 (si une forme est choisie) : les formes.
final class DrawingToolbar: NSView {
    private let glass = GlassView(cornerRadius: 20)
    private let rows = NSStackView()
    private let mainRow = NSStackView()
    private let shapesRow = NSStackView()
    private var toolButtons: [NSButton] = []
    private var shapesButton: NSButton!
    private var widthButtons: [NSButton] = []
    private var colorButtons: [NSButton] = []
    private var fillButton: NSButton!
    private var boardButton: NSButton?

    /// Barre de l'écran (mode dessin) ou d'une capture épinglée.
    enum Mode { case screen, capture }
    private let mode: Mode
    var onUndo: (() -> Void)?
    var onClear: (() -> Void)?
    var onDone: (() -> Void)?

    private static let iconConfig = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
    private static let idleTint = NSColor.white.withAlphaComponent(0.82)
    private static let selectedBackground = NSColor.white.withAlphaComponent(0.2).cgColor

    init(mode: Mode = .screen) {
        self.mode = mode
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        glass.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glass)

        rows.orientation = .vertical
        rows.alignment = .centerX
        rows.spacing = 4
        rows.edgeInsets = NSEdgeInsets(top: 7, left: 10, bottom: 7, right: 10)
        rows.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(rows)
        for row in [mainRow, shapesRow] {
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 3
            rows.addArrangedSubview(row)
        }
        NSLayoutConstraint.activate([
            glass.leadingAnchor.constraint(equalTo: leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: trailingAnchor),
            glass.topAnchor.constraint(equalTo: topAnchor),
            glass.bottomAnchor.constraint(equalTo: bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            rows.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            rows.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])

        // Ligne 1 : outils
        for tool in Tool.mainTools { mainRow.addArrangedSubview(toolButton(tool)) }
        shapesButton = iconButton(Tool.arrow.symbol, tip: "Formes", action: #selector(shapesTapped))
        mainRow.addArrangedSubview(shapesButton)
        for tool in Tool.editTools { mainRow.addArrangedSubview(toolButton(tool)) }
        mainRow.addArrangedSubview(separator())

        // Épaisseur
        for (i, name) in Tool.widthNames.enumerated() {
            let b = plainButton(tip: "Épaisseur : \(name)", action: #selector(widthTapped(_:)), width: 24)
            b.tag = i
            b.image = Self.dot(diameter: [4, 7, 11][i], color: .white)
            widthButtons.append(b)
            mainRow.addArrangedSubview(b)
        }
        mainRow.addArrangedSubview(separator())

        // Couleurs
        for (i, entry) in Palette.colors.enumerated() {
            let b = plainButton(tip: "\(entry.name) (\(i + 1))", action: #selector(colorTapped(_:)), width: 24)
            b.tag = i
            colorButtons.append(b)
            mainRow.addArrangedSubview(b)
        }
        mainRow.addArrangedSubview(separator())

        // Actions
        if mode == .screen {
            let board = iconButton("rectangle.inset.filled", tip: "Tableau blanc (W) / noir (K)", action: #selector(boardTapped))
            boardButton = board
            mainRow.addArrangedSubview(board)
            mainRow.addArrangedSubview(iconButton("crop", tip: "Capturer une zone (⌘⇧S)", action: #selector(captureZoneTapped)))
            mainRow.addArrangedSubview(iconButton("camera", tip: "Capturer tout l'écran (⌘S)", action: #selector(captureTapped)))
        }
        mainRow.addArrangedSubview(iconButton("arrow.uturn.backward", tip: "Annuler (⌘Z)", action: #selector(undoTapped)))
        mainRow.addArrangedSubview(iconButton("trash", tip: "Tout effacer (⌫)", action: #selector(clearTapped)))
        mainRow.addArrangedSubview(separator())

        let done = ToolbarButton(title: mode == .screen ? "Terminer" : "OK", target: self, action: #selector(doneTapped))
        // Pastille violette dessinée à la main : même rendu que la fenêtre soit active ou non.
        done.isBordered = false
        done.wantsLayer = true
        done.layer?.backgroundColor = brandNSColor.cgColor
        done.layer?.cornerRadius = 9
        done.attributedTitle = NSAttributedString(string: done.title, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        done.widthAnchor.constraint(equalToConstant: mode == .screen ? 84 : 48).isActive = true
        done.heightAnchor.constraint(equalToConstant: 28).isActive = true
        done.keyEquivalent = ""
        done.toolTip = mode == .screen ? "Quitter le mode dessin (Échap)" : "Terminer l'annotation et copier (↩)"
        mainRow.addArrangedSubview(done)

        // Ligne 2 : formes
        for tool in Tool.shapes { shapesRow.addArrangedSubview(toolButton(tool)) }
        shapesRow.addArrangedSubview(separator())
        fillButton = iconButton("square", tip: "Remplir les formes (V)", action: #selector(fillTapped))
        shapesRow.addArrangedSubview(fillButton)

        refresh()
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        let manager = OverlayManager.shared

        for b in toolButtons {
            let selected = b.tag == manager.tool.rawValue
            b.layer?.backgroundColor = selected ? Self.selectedBackground : nil
            b.contentTintColor = selected ? .white : Self.idleTint
        }

        let shapeSelected = manager.tool.isShape
        shapesButton.image = symbol(manager.lastShape.symbol)
        shapesButton.toolTip = "Formes (\(manager.lastShape.title))"
        shapesButton.layer?.backgroundColor = shapeSelected ? Self.selectedBackground : nil
        shapesButton.contentTintColor = shapeSelected ? .white : Self.idleTint
        shapesRow.isHidden = !shapeSelected

        for b in widthButtons {
            b.layer?.backgroundColor = b.tag == manager.widthIndex ? Self.selectedBackground : nil
        }
        for b in colorButtons {
            b.image = Self.swatch(Palette.color(b.tag), selected: b.tag == manager.colorIndex)
        }

        fillButton.image = symbol(manager.fillShapes ? "square.fill" : "square")
        fillButton.contentTintColor = manager.fillShapes ? .white : Self.idleTint
        fillButton.layer?.backgroundColor = manager.fillShapes ? Self.selectedBackground : nil

        let boardOn = manager.board != .none
        boardButton?.layer?.backgroundColor = boardOn ? Self.selectedBackground : nil
        boardButton?.contentTintColor = manager.board == .white ? .white : (boardOn ? .systemGray : Self.idleTint)

        superview?.needsLayout = true
    }

    // MARK: Actions

    @objc private func toolTapped(_ sender: NSButton) {
        if let tool = Tool(rawValue: sender.tag) { OverlayManager.shared.tool = tool }
    }
    @objc private func shapesTapped() { OverlayManager.shared.tool = OverlayManager.shared.lastShape }
    @objc private func widthTapped(_ sender: NSButton) { OverlayManager.shared.widthIndex = sender.tag }
    @objc private func colorTapped(_ sender: NSButton) { OverlayManager.shared.colorIndex = sender.tag }
    @objc private func fillTapped() { OverlayManager.shared.fillShapes.toggle() }
    @objc private func boardTapped() { OverlayManager.shared.cycleBoard() }
    @objc private func captureTapped() { OverlayManager.shared.captureScreen() }
    @objc private func captureZoneTapped() { OverlayManager.shared.captureSelection() }
    @objc private func undoTapped() { mode == .screen ? OverlayManager.shared.undo() : onUndo?() }
    @objc private func clearTapped() { mode == .screen ? OverlayManager.shared.clearDrawings() : onClear?() }
    @objc private func doneTapped() { mode == .screen ? OverlayManager.shared.stopDrawing() : onDone?() }

    // MARK: Fabrication des boutons

    private func symbol(_ name: String) -> NSImage {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(Self.iconConfig)
            ?? NSImage()
    }

    private func toolButton(_ tool: Tool) -> NSButton {
        let b = iconButton(tool.symbol, tip: tool.tooltip, action: #selector(toolTapped(_:)))
        b.tag = tool.rawValue
        toolButtons.append(b)
        return b
    }

    private func iconButton(_ name: String, tip: String, action: Selector) -> NSButton {
        let b = plainButton(tip: tip, action: action, width: 30)
        b.image = symbol(name)
        b.contentTintColor = Self.idleTint
        return b
    }

    private func plainButton(tip: String, action: Selector, width: CGFloat) -> NSButton {
        let b = ToolbarButton(title: "", target: self, action: action)
        b.isBordered = false
        b.imagePosition = .imageOnly
        b.toolTip = tip
        b.wantsLayer = true
        b.layer?.cornerRadius = 8
        b.widthAnchor.constraint(equalToConstant: width).isActive = true
        b.heightAnchor.constraint(equalToConstant: 30).isActive = true
        return b
    }

    private func separator() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 18).isActive = true
        let wrapper = NSStackView(views: [line])
        wrapper.edgeInsets = NSEdgeInsets(top: 0, left: 5, bottom: 0, right: 5)
        return wrapper
    }

    private static func swatch(_ color: NSColor, selected: Bool) -> NSImage {
        NSImage(size: NSSize(width: 20, height: 20), flipped: false) { rect in
            if selected {
                NSColor.white.setStroke()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5))
                ring.lineWidth = 1.5
                ring.stroke()
            }
            color.setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 4.5, dy: 4.5)).fill()
            return true
        }
    }

    private static func dot(diameter: CGFloat, color: NSColor) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: NSRect(x: rect.midX - diameter / 2, y: rect.midY - diameter / 2,
                                        width: diameter, height: diameter)).fill()
            return true
        }
    }
}
