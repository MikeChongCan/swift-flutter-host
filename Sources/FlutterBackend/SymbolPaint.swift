@_spi(FlutterBackend) import _SwiftUICore

/// Layer geometry the Flutter host can draw from open glyphs or its own vector shapes.
struct SymbolPaint {
    enum Recipe: UInt8 { case glyph, circle, square, wifi, battery, speaker, stroke }
    let recipe: Recipe
    let mark: String
    let variant: UInt8
    let flags: UInt8
    let value: Double
    let primary: Color.Resolved
    let secondary: Color.Resolved
}

extension ResolvedImage {
    var symbolPainting: (paint: SymbolPaint?, unsupported: [String]) {
        guard case .system(let name) = source else {
            return (nil, variableValue == nil ? [] : ["variableValue"])
        }
        let parts = name.split(separator: ".")
        let filled = parts.last == "fill"
        let shape = parts.count == (filled ? 3 : 2) ? parts[1] : ""
        let mark = enclosureMark(parts.first ?? "")
        let batteryLevel = nominalBatteryLevel(name)
        let waves = speakerWaves(name)
        let recipe: SymbolPaint.Recipe = switch (name, shape, mark) {
        case ("wifi", _, _): .wifi
        case _ where batteryLevel != nil: .battery
        case _ where waves != 0: .speaker
        case (_, "circle", _?): .circle
        case (_, "square", _?): .square
        case ("checkmark", _, _), ("plus", _, _), ("minus", _, _), ("xmark", _, _):
            drawsSymbolTransition ? .stroke : .glyph
        default: .glyph
        }
        let hasValueLayers = recipe == .wifi || recipe == .battery || recipe == .speaker
        let value = variableValue.flatMap { $0.isFinite && hasValueLayers ? min(1, max(0, $0)) : nil }
        let gradient = symbolColorMode == .gradient
        var flags: UInt8 = gradient ? 1 : 0
        if value != nil, symbolValueMode == .draw { flags |= 2 }
        if filled { flags |= 4 }
        var unsupported: [String] = []
        if variableValue != nil && value == nil {
            unsupported.append("variableValue")
            if symbolValueMode == .draw { unsupported.append("symbolVariableValueMode draw") }
        }
        var primary = paletteColors.first ?? tint ?? Color.Resolved(red: 0, green: 0, blue: 0)
        var secondary = primary
        var layered = value != nil || drawsSymbolTransition || separatesSymbolLayers
        if drawsSymbolTransition && recipe == .glyph {
            unsupported.append("SymbolEffectTransition: no stroke data, using a scale transition")
        }
        if separatesSymbolLayers && recipe == .glyph {
            unsupported.append("SymbolEffectTransition: no independent layers, animating the whole symbol")
        }
        switch renderingMode {
        case let mode? where (mode == .palette || mode == .hierarchical) && recipe != .glyph:
            layered = true
            if mode == .hierarchical {
                secondary.opacity *= 0.48
            } else if paletteColors.count >= 2 {
                secondary = paletteColors[1]
            } else {
                // A single foreground style supplies the primary; later styles derive from it.
                secondary.opacity *= 0.48
            }
            if hasNonColorSymbolStyles { unsupported.append("non-color symbol foreground style") }
            if mode == .palette, paletteColors.count > 2 { unsupported.append("third symbol palette color") }
        case .multicolor? where recipe == .circle || recipe == .square:
            if let accent = enclosureAccent(mark) {
                layered = true
                primary = filled ? Color.Resolved(red: 1, green: 1, blue: 1, opacity: symbolOpacity) : accent
                secondary = accent
            } else {
                unsupported.append("symbolRenderingMode multicolor")
            }
        case .palette?, .hierarchical?, .multicolor?:
            unsupported.append("symbolRenderingMode \(renderingMode!)")
        default: break
        }
        if recipe != .glyph && layered {
            return (SymbolPaint(recipe: recipe, mark: mark ?? "", variant: waves, flags: flags,
                                value: value ?? batteryLevel ?? 1, primary: primary, secondary: secondary), unsupported)
        }
        if gradient {
            let color = glyphColor ?? primary
            return (SymbolPaint(recipe: .glyph, mark: "", variant: 0, flags: flags, value: 1,
                                primary: color, secondary: color), unsupported)
        }
        return (nil, unsupported)
    }

    private func enclosureAccent(_ mark: String?) -> Color.Resolved? {
        switch mark {
        case "check": Color.Resolved(red: 0.10, green: 0.59, blue: 0.28, opacity: symbolOpacity)
        case "close": Color.Resolved(red: 0.79, green: 0.18, blue: 0.20, opacity: symbolOpacity)
        case "info_i", "person": Color.Resolved(red: 0.12, green: 0.44, blue: 0.84, opacity: symbolOpacity)
        default: nil
        }
    }
}

private func enclosureMark(_ name: Substring) -> String? {
    switch name {
    case "checkmark": "check"
    case "xmark": "close"
    case "plus": "add"
    case "minus": "remove"
    case "info": "info_i"
    case "questionmark": "question_mark"
    case "heart": "favorite"
    case "bolt": "bolt"
    case "person": "person"
    default: nil
    }
}

private func nominalBatteryLevel(_ name: String) -> Double? {
    switch name {
    case "battery.0", "battery.0percent": 0
    case "battery.25", "battery.25percent": 0.25
    case "battery.50", "battery.50percent": 0.5
    case "battery.75", "battery.75percent": 0.75
    case "battery.100percent": 1
    default: nil
    }
}

private func speakerWaves(_ name: String) -> UInt8 {
    switch name {
    case "speaker.wave.1": 1
    case "speaker.wave.2": 2
    case "speaker.wave.3": 3
    default: 0
    }
}
