import AppKit
import SwiftUI

private final class ToolbarButton: NSButton {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    /// VoiceOver lit la bulle d'aide : ces boutons n'ont qu'une icône.
    override func accessibilityLabel() -> String? { toolTip ?? super.accessibilityLabel() }
}

/// Barre d'outils Liquid Glass, en haut de l'écran pendant le mode dessin.
/// Capsules de verre groupées (outils · style · actions · Terminer) qui se fondent entre elles ;
/// la capsule des formes apparaît dessous quand une forme est choisie.
final class DrawingToolbar: NSView {
    // Distance de fusion plus petite que l'écart entre capsules : elles restent séparées.
    private let container: GlassContainer
    private let rows = NSStackView()
    private let topRow = NSStackView()
    private var shapesCapsule: NSView!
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
    private static let idleTint = NSColor.white.withAlphaComponent(0.85)
    private static let selectedBackground = NSColor.white.withAlphaComponent(0.14).cgColor
    /// Hauteur d'un bouton ; la capsule fait 5 pt de plus de chaque côté (coins concentriques).
    private static let buttonSize: CGFloat = 30
    private static let capsuleInset: CGFloat = 5

    init(mode: Mode = .screen) {
        self.mode = mode
        // Dans une fenêtre inactive (capture épinglée), le verre fusionné déborde d'une capsule à l'autre :
        // chaque capsule y garde son propre verre.
        container = GlassContainer(spacing: 2, merge: mode == .screen)
        super.init(frame: .zero)
        appearance = NSAppearance(named: .darkAqua)
        container.translatesAutoresizingMaskIntoConstraints = false
        addSubview(container)

        rows.orientation = .vertical
        rows.alignment = .centerX
        rows.spacing = 8
        rows.translatesAutoresizingMaskIntoConstraints = false
        container.contentView.addSubview(rows)
        topRow.orientation = .horizontal
        topRow.alignment = .centerY
        topRow.spacing = 8
        rows.addArrangedSubview(topRow)
        NSLayoutConstraint.activate([
            container.leadingAnchor.constraint(equalTo: leadingAnchor),
            container.trailingAnchor.constraint(equalTo: trailingAnchor),
            container.topAnchor.constraint(equalTo: topAnchor),
            container.bottomAnchor.constraint(equalTo: bottomAnchor),
            rows.leadingAnchor.constraint(equalTo: container.contentView.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo: container.contentView.trailingAnchor),
            rows.topAnchor.constraint(equalTo: container.contentView.topAnchor),
            rows.bottomAnchor.constraint(equalTo: container.contentView.bottomAnchor),
        ])

        // Capsule 1 : outils
        var tools: [NSView] = Tool.mainTools.map(toolButton)
        shapesButton = iconButton(Tool.arrow.symbol, tip: String(localized: "Formes"), action: #selector(shapesTapped))
        tools.append(shapesButton)
        tools += Tool.editTools.map(toolButton)
        topRow.addArrangedSubview(capsule(tools))

        // Capsule 2 : épaisseur et couleurs
        var style: [NSView] = []
        for (i, name) in Tool.widthNames.enumerated() {
            let b = plainButton(tip: String(localized: "Épaisseur : \(name)"), action: #selector(widthTapped(_:)), width: 26)
            b.tag = i
            b.image = Self.dot(diameter: [4, 7, 11][i], color: .white)
            widthButtons.append(b)
            style.append(b)
        }
        style.append(separator())
        for (i, entry) in Palette.colors.enumerated() {
            let b = plainButton(tip: "\(entry.name) (\(i + 1))", action: #selector(colorTapped(_:)), width: 26)
            b.tag = i
            colorButtons.append(b)
            style.append(b)
        }
        topRow.addArrangedSubview(capsule(style))

        // Capsule 3 : actions
        var actions: [NSView] = []
        if mode == .screen {
            let board = iconButton("rectangle.inset.filled", tip: String(localized: "Tableau blanc (W) / noir (K)"), action: #selector(boardTapped))
            boardButton = board
            actions.append(board)
            actions.append(iconButton("crop", tip: String(localized: "Capturer une zone (⌘⇧S)"), action: #selector(captureZoneTapped)))
            actions.append(iconButton("camera", tip: String(localized: "Capturer tout l'écran (⌘S)"), action: #selector(captureTapped)))
        }
        actions.append(iconButton("arrow.uturn.backward", tip: String(localized: "Annuler (⌘Z)"), action: #selector(undoTapped)))
        actions.append(iconButton("trash", tip: String(localized: "Tout effacer (⌫)"), action: #selector(clearTapped)))
        topRow.addArrangedSubview(capsule(actions))

        // Capsule 4 : Terminer, en verre teinté (action principale)
        let done = ToolbarButton(title: "", target: self, action: #selector(doneTapped))
        done.isBordered = false
        done.attributedTitle = NSAttributedString(string: mode == .screen ? String(localized: "Terminer") : "OK", attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .semibold), .foregroundColor: NSColor.white,
        ])
        done.heightAnchor.constraint(equalToConstant: Self.buttonSize).isActive = true
        done.widthAnchor.constraint(equalToConstant: mode == .screen ? 76 : 40).isActive = true
        done.toolTip = mode == .screen ? String(localized: "Quitter le mode dessin (Échap)") : String(localized: "Terminer l'annotation et copier (↩)")
        topRow.addArrangedSubview(capsule([done], tint: brandNSColor.withAlphaComponent(0.7),
                                          fill: brandNSColor.withAlphaComponent(0.4)))

        // Capsule des formes (sous les outils)
        var shapes: [NSView] = Tool.shapes.map(toolButton)
        shapes.append(separator())
        fillButton = iconButton("square", tip: String(localized: "Remplir les formes (V)"), action: #selector(fillTapped))
        shapes.append(fillButton)
        shapesCapsule = capsule(shapes)
        rows.addArrangedSubview(shapesCapsule)

        refresh()
    }

    /// Une capsule de verre contenant une rangée de boutons.
    private func capsule(_ views: [NSView], tint: NSColor? = Nacre.smoke,
                         fill: NSColor? = Nacre.smokeFill) -> NSView {
        let glass = GlassView(tint: tint, fill: fill, capsule: true)
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 2
        let inset = Self.capsuleInset
        stack.edgeInsets = NSEdgeInsets(top: inset, left: inset + 2, bottom: inset, right: inset + 2)
        stack.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            stack.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),
        ])
        return glass
    }

    required init?(coder: NSCoder) { fatalError() }

    func refresh() {
        let manager = OverlayManager.shared

        for b in toolButtons {
            let selected = b.tag == manager.tool.rawValue
            Self.mark(b, selected)
            b.contentTintColor = selected ? .white : Self.idleTint
        }

        let shapeSelected = manager.tool.isShape
        shapesButton.image = symbol(manager.lastShape.symbol)
        shapesButton.toolTip = String(localized: "Formes (\(manager.lastShape.title))")
        Self.mark(shapesButton, shapeSelected)
        shapesButton.contentTintColor = shapeSelected ? .white : Self.idleTint
        shapesCapsule.isHidden = !shapeSelected

        for b in widthButtons {
            Self.mark(b, b.tag == manager.widthIndex)
        }
        for b in colorButtons {
            b.image = Self.swatch(Palette.color(b.tag), selected: b.tag == manager.colorIndex)
        }

        fillButton.image = symbol(manager.fillShapes ? "square.fill" : "square")
        fillButton.contentTintColor = manager.fillShapes ? .white : Self.idleTint
        Self.mark(fillButton, manager.fillShapes)

        let boardOn = manager.board != .none
        if let boardButton { Self.mark(boardButton, boardOn) }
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
        let b = plainButton(tip: tip, action: action, width: 32)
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
        b.layer?.cornerRadius = Self.buttonSize / 2 // capsule, concentrique avec la capsule de verre
        b.layer?.cornerCurve = .continuous
        b.widthAnchor.constraint(equalToConstant: width).isActive = true
        b.heightAnchor.constraint(equalToConstant: Self.buttonSize).isActive = true
        let rim = IridescentRimView { Capsule().inset(by: $1).path(in: $0).cgPath }
        rim.lightsOnHover = true
        rim.translatesAutoresizingMaskIntoConstraints = false
        b.addSubview(rim)
        NSLayoutConstraint.activate([
            rim.leadingAnchor.constraint(equalTo: b.leadingAnchor),
            rim.trailingAnchor.constraint(equalTo: b.trailingAnchor),
            rim.topAnchor.constraint(equalTo: b.topAnchor),
            rim.bottomAnchor.constraint(equalTo: b.bottomAnchor),
        ])
        return b
    }

    /// Outil choisi : fond clair et liseré irisé.
    private static func mark(_ button: NSButton, _ selected: Bool) {
        button.layer?.backgroundColor = selected ? selectedBackground : nil
        for case let rim as IridescentRimView in button.subviews { rim.strength = selected ? Nacre.full : 0 }
    }

    private func separator() -> NSView {
        let line = NSView()
        line.wantsLayer = true
        line.layer?.backgroundColor = NSColor.white.withAlphaComponent(0.18).cgColor
        line.widthAnchor.constraint(equalToConstant: 1).isActive = true
        line.heightAnchor.constraint(equalToConstant: 18).isActive = true
        let wrapper = NSStackView(views: [line])
        wrapper.edgeInsets = NSEdgeInsets(top: 0, left: 4, bottom: 0, right: 4)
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
