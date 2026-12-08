import AcademyDeskCore
import AppKit
import Observation
import SwiftUI

struct CalcHistoryItem: Identifiable, Equatable {
    let id = UUID()
    let expression: String
    let value: EvalValue
    let angleMode: AngleMode
}

@MainActor
@Observable
final class CalculatorViewModel {
    private let engine = ExpressionEngine()

    var expression: String = ""
    var angleMode: AngleMode = .radians
    var isSecondLayer: Bool = false
    var showNarrowSciPopover: Bool = false
    var memory: EvalValue? = nil
    var lastAns: EvalValue? = nil
    var history: [CalcHistoryItem] = []
    var copiedTag: String? = nil
    var showHistoryPopover: Bool = false
    var showMemoryPopover: Bool = false
    var focusTrigger: Int = 0

    var evalResult: EvalResult {
        engine.evaluate(expression, angleMode: angleMode, ans: lastAns)
    }

    var currentValue: EvalValue? {
        if case .value(let v) = evalResult { return v }
        return nil
    }

    func append(_ token: String) {
        expression += token
    }

    func backspace() {
        guard !expression.isEmpty else { return }
        expression.removeLast()
    }

    func clear() {
        expression = ""
    }

    func toggleSign() {
        let trimmed = expression.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            expression = "-"
            return
        }
        if trimmed.hasPrefix("-(") && trimmed.hasSuffix(")") {
            expression = String(trimmed.dropFirst(2).dropLast())
        } else if trimmed.hasPrefix("-") {
            expression = String(trimmed.dropFirst())
        } else {
            expression = "-(\(trimmed))"
        }
    }

    func commit() {
        guard case .value(let val) = evalResult else { return }
        let expr = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expr.isEmpty else { return }
        if history.first?.expression != expr || history.first?.angleMode != angleMode {
            history.insert(CalcHistoryItem(expression: expr, value: val, angleMode: angleMode), at: 0)
            if history.count > 40 { history.removeLast(history.count - 40) }
        }
        lastAns = val
        expression = val.fractionString ?? val.decimalString
    }

    func copyText(_ text: String, tag: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copiedTag = tag
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(850))
            if self.copiedTag == tag {
                self.copiedTag = nil
            }
        }
    }

    func memoryClear() { memory = nil }

    func memoryAdd() {
        guard let val = currentValue ?? lastAns else { return }
        if let m = memory {
            let res = engine.evaluate("(\(m.fractionString ?? m.decimalString))+(\(val.fractionString ?? val.decimalString))")
            if case .value(let sum) = res { memory = sum }
        } else {
            memory = val
        }
    }

    func memorySub() {
        guard let val = currentValue ?? lastAns else { return }
        if let m = memory {
            let res = engine.evaluate("(\(m.fractionString ?? m.decimalString))-(\(val.fractionString ?? val.decimalString))")
            if case .value(let diff) = res { memory = diff }
        } else {
            let res = engine.evaluate("-(\(val.fractionString ?? val.decimalString))")
            if case .value(let neg) = res { memory = neg }
        }
    }

    func memoryRecall() {
        guard let m = memory else { return }
        expression += m.fractionString ?? m.decimalString
    }
}

// MARK: - Iconic Apple Calculator Palette (macOS 26/27 Liquid Glass Era)

private struct AppleCalcPalette {
    let isDark: Bool

    var surface: Color { .clear } // Transparent so keys & display float directly on the unified Liquid Glass island!
    var displayVeil: Color { isDark ? Color(red: 0.110, green: 0.114, blue: 0.125).opacity(0.46) : Color(red: 0.973, green: 0.973, blue: 0.965).opacity(0.62) }
    var primaryText: Color { isDark ? .white : Color(red: 0.098, green: 0.098, blue: 0.110) }
    var secondaryText: Color { isDark ? Color.white.opacity(0.72) : Color.black.opacity(0.64) }

    var digitBg: Color { isDark ? Color(red: 0.227, green: 0.227, blue: 0.239) : Color.white } // #3A3A3D / #FFFFFF
    var digitFg: Color { isDark ? .white : Color(red: 0.098, green: 0.098, blue: 0.110) }

    var sciBg: Color { isDark ? Color(red: 0.153, green: 0.153, blue: 0.165) : Color(red: 0.910, green: 0.914, blue: 0.929) } // #27272A / #E8E9ED
    var sciFg: Color { isDark ? Color(red: 0.898, green: 0.898, blue: 0.918) : Color(red: 0.188, green: 0.188, blue: 0.220) }

    var utilBg: Color { isDark ? Color(red: 0.659, green: 0.659, blue: 0.682) : Color(red: 0.824, green: 0.831, blue: 0.855) } // #A8A8AE / #D2D4DA
    var utilFg: Color { isDark ? Color(red: 0.090, green: 0.090, blue: 0.098) : Color(red: 0.141, green: 0.141, blue: 0.157) }

    // Continuous unified Apple orange column (÷ × − + =) with high white-text contrast!
    var opBg: Color { isDark ? Color(red: 0.878, green: 0.420, blue: 0.020) : Color(red: 0.820, green: 0.365, blue: 0.0) }
    var opFg: Color { .white }

    // Opaque high-contrast active 2nd chip (no washed-out translucency over ink!)
    var activeChipBg: Color { isDark ? Color(red: 0.878, green: 0.420, blue: 0.020) : Color(red: 0.820, green: 0.365, blue: 0.0) }
    var activeChipFg: Color { .white }
}

private struct CalcKeyButton: View {
    let title: String
    let bg: Color
    let fg: Color
    let font: Font
    let isDark: Bool
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        title: String,
        bg: Color,
        fg: Color,
        font: Font,
        isDark: Bool,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) {
        self.title = title
        self.bg = bg
        self.fg = fg
        self.font = font
        self.isDark = isDark
        self.isActive = isActive
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(font)
                .foregroundStyle(fg)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(bg)
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(isDark
                                      ? Color.white.opacity(isHovered ? 0.09 : 0)
                                      : Color.black.opacity(isHovered ? 0.05 : 0))
                        }
                        .overlay {
                            if !isDark {
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.black.opacity(0.05), lineWidth: 0.5)
                            }
                        }
                }
        }
        .buttonStyle(SpringKeyStyle(reduceMotion: reduceMotion))
        .onHover { isHovered = $0 }
    }
}

private struct SpringKeyStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.97 : 1.0)
            .brightness(configuration.isPressed ? 0.06 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

// MARK: - Subtle Non-Glass Pill Modifier (Avoids Glass-on-Glass Inside Liquid Glass Island!)

private struct GlassCapsuleModifier: ViewModifier {
    let isDark: Bool
    let isHighlighted: Bool

    func body(content: Content) -> some View {
        content
            .background(
                Capsule().fill(isHighlighted
                               ? Color.green.opacity(isDark ? 0.28 : 0.20)
                               : (isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.07)))
            )
    }
}

struct CalculatorPanelView: View {
    @Bindable var vm: CalculatorViewModel
    @Bindable var settings: AppSettings
    var onSetMode: (CalculatorDisplayMode) -> Void
    var onToggleDockSide: (() -> Void)? = nil

    @FocusState private var isInputFocused: Bool

    private var palette: AppleCalcPalette { AppleCalcPalette(isDark: settings.isDarkMode) }

    private func focusInput() {
        isInputFocused = true
        DispatchQueue.main.async {
            isInputFocused = true
        }
    }

    var body: some View {
        GeometryReader { geo in
            let isNarrow = geo.size.width < 420
            let isCompactHeight = geo.size.height < 275
            let padH: CGFloat = geo.size.width > 560 ? 14 : 12
            let padTop: CGFloat = settings.calculatorMode == .scientific ? (isCompactHeight ? 12 : 14) : 8
            let padBottom: CGFloat = isCompactHeight ? 10 : 12
            let displayHeight: CGFloat = (isCompactHeight ? 67 : 77)
            let vSpacing: CGFloat = isCompactHeight ? 5 : 8
            let gridAvailW = max(200, geo.size.width - padH * 2)
            let gridAvailH = max(130, geo.size.height - padTop - padBottom - displayHeight - vSpacing)

            VStack(spacing: vSpacing) {
                seamlessDisplayArea(isNarrow: isNarrow, isCompactHeight: isCompactHeight)
                    .frame(height: displayHeight)

                if settings.calculatorMode == .scientific {
                    if isNarrow {
                        narrowNumpadGrid(width: gridAvailW, height: gridAvailH, compact: isCompactHeight)
                    } else {
                        fullEightColumnGrid(width: gridAvailW, height: gridAvailH, compact: isCompactHeight)
                    }
                }
            }
            .padding(.horizontal, padH)
            .padding(.top, padTop)
            .padding(.bottom, padBottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .background(palette.surface)
        }
        .onChange(of: vm.focusTrigger) { _, _ in
            focusInput()
        }
    }

    // MARK: - Seamless Open Display (Locked Height, Full-Box Click-to-Focus!)

    private func seamlessDisplayArea(isNarrow: Bool, isCompactHeight: Bool) -> some View {
        VStack(spacing: 3) {
            // Top quiet row: fixed 24 pt height, editable formula + compact utility controls
            HStack(spacing: 6) {
                if isNarrow && settings.calculatorMode == .scientific {
                    Button {
                        vm.showNarrowSciPopover.toggle()
                    } label: {
                        HStack(spacing: 3) {
                            Text("ƒx")
                                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                            Text(vm.angleMode.rawValue)
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .modifier(GlassCapsuleModifier(isDark: settings.isDarkMode, isHighlighted: false))
                    }
                    .buttonStyle(.plain)
                    .popover(isPresented: $vm.showNarrowSciPopover, arrowEdge: .top) {
                        narrowScientificPopover
                    }
                    .help("Научные функции")
                }

                TextField(isNarrow ? "Формула" : "Введите формулу", text: $vm.expression)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .regular, design: .monospaced))
                    .foregroundStyle(palette.primaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .focused($isInputFocused)
                    .onSubmit { vm.commit() }

                // Fixed-slot clear button (opacity toggle -> zero horizontal layout shift!)
                Button {
                    vm.clear()
                    focusInput()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 16, height: 22)
                }
                .buttonStyle(.plain)
                .opacity(vm.expression.isEmpty ? 0 : 1)
                .allowsHitTesting(!vm.expression.isEmpty)

                // Memory button (fixed overlay dot -> zero shift!)
                Button { vm.showMemoryPopover.toggle() } label: {
                    Text("M")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(vm.memory != nil ? palette.primaryText : palette.secondaryText)
                        .frame(width: 24, height: 22)
                        .modifier(GlassCapsuleModifier(isDark: settings.isDarkMode, isHighlighted: false))
                        .overlay(alignment: .topTrailing) {
                            if vm.memory != nil {
                                Circle()
                                    .fill(Color.orange)
                                    .frame(width: 5, height: 5)
                                    .offset(x: -2, y: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
                .popover(isPresented: $vm.showMemoryPopover, arrowEdge: .top) {
                    memoryPopoverContent
                }
                .help("Память (MC / M+ / M− / MR)")

                // History popover
                Button { vm.showHistoryPopover.toggle() } label: {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 24, height: 22)
                        .modifier(GlassCapsuleModifier(isDark: settings.isDarkMode, isHighlighted: false))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $vm.showHistoryPopover, arrowEdge: .top) {
                    historyPopoverContent
                }
                .help("История вычислений")

                // Dock side toggle (Left <-> Right floating island!)
                if let onToggleDockSide {
                    let targetRight = (settings.calculatorDockSide == .left)
                    Button { onToggleDockSide() } label: {
                        Image(systemName: targetRight ? "arrow.right.to.line" : "arrow.left.to.line")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 22, height: 22)
                            .modifier(GlassCapsuleModifier(isDark: settings.isDarkMode, isHighlighted: false))
                    }
                    .buttonStyle(.plain)
                    .help(targetRight ? "Перенести калькулятор вправо (⌃⌥⌘K)" : "Перенести калькулятор влево (⌃⌥⌘K)")
                }

                // Mode toggle (Compact <-> Scientific)
                Button {
                    onSetMode(settings.calculatorMode == .scientific ? .compact : .scientific)
                } label: {
                    Image(systemName: settings.calculatorMode == .scientific ? "chevron.down" : "keyboard")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(settings.calculatorMode == .scientific ? "Свернуть до строки формулы" : "Развернуть научную клавиатуру")

                Button { onSetMode(.collapsed) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 20, height: 22)
                }
                .buttonStyle(.plain)
                .help("Скрыть калькулятор (⌃⌘K)")
            }
            .frame(height: 24)

            // Big right-aligned Apple-style numeric result readout — LOCKED exact height so keypad NEVER jumps!
            HStack(alignment: .center, spacing: 6) {
                Spacer(minLength: 4)
                resultReadout(fontSize: isCompactHeight ? 22 : 25)
            }
            .frame(maxWidth: .infinity)
            .frame(height: isCompactHeight ? 32 : 38)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, isCompactHeight ? 4 : 6)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(palette.displayVeil)
        )
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .onTapGesture {
            focusInput()
        }
    }

    @ViewBuilder
    private func resultReadout(fontSize: CGFloat) -> some View {
        switch vm.evalResult {
        case .empty:
            if let ans = vm.lastAns {
                glassResultPill(
                    prefix: "Ans ",
                    text: ans.fractionString ?? ans.decimalString,
                    size: 18,
                    isPrimary: false,
                    tag: "ans"
                )
            } else {
                Text("0")
                    .font(.system(size: fontSize, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(palette.primaryText.opacity(0.45))
            }

        case .incomplete:
            Text("…")
                .font(.system(size: fontSize, weight: .medium, design: .rounded))
                .foregroundStyle(palette.secondaryText)

        case .error(let msg):
            Text(msg)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.red)
                .lineLimit(1)

        case .value(let val):
            if let frac = val.fractionString {
                HStack(alignment: .center, spacing: 6) {
                    glassResultPill(prefix: "", text: frac, size: fontSize - 2, isPrimary: true, tag: "frac")
                    Text("·")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(palette.secondaryText.opacity(0.6))
                    glassResultPill(prefix: "", text: val.decimalString, size: 15, isPrimary: false, tag: "dec")
                }
            } else {
                glassResultPill(
                    prefix: val.isApproximate ? "≈ " : "",
                    text: val.decimalString,
                    size: fontSize,
                    isPrimary: true,
                    tag: "primary"
                )
            }
        }
    }

    private func glassResultPill(prefix: String, text: String, size: CGFloat, isPrimary: Bool, tag: String) -> some View {
        let isCopied = (vm.copiedTag == tag)
        return Button {
            vm.copyText(text, tag: tag)
        } label: {
            HStack(spacing: 5) {
                Text(prefix + text)
                    .font(.system(size: size, weight: isPrimary ? .medium : .regular, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isPrimary ? palette.primaryText : palette.secondaryText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: isPrimary ? 11.5 : 10, weight: .semibold))
                    .foregroundStyle(isCopied ? Color.green : palette.secondaryText)
                    .frame(width: 14)
            }
            .padding(.horizontal, isPrimary ? 10 : 8)
            .padding(.vertical, 2)
            .modifier(GlassCapsuleModifier(isDark: settings.isDarkMode, isHighlighted: isCopied))
        }
        .buttonStyle(.plain)
        .help("Клик — скопировать \(text) (без потери фокуса в уроке)")
    }

    // MARK: - Pixel-Locked 8-Column Keypad (Exact Equal Columns & Rows — Zero Jump on 2nd / Rad / Input!)

    private func fullEightColumnGrid(width: CGFloat, height: CGFloat, compact: Bool) -> some View {
        let gap: CGFloat = 10
        let halfW = max(90, (width - gap) * 0.5)
        let rowSpacing: CGFloat = compact ? 4 : 5
        let rowH = max(24, min(40, (height - rowSpacing * 4) / 5.0))
        return HStack(spacing: gap) {
            scientificHalfGrid(width: halfW, rowHeight: rowH, rowSpacing: rowSpacing)
            numpadHalfGrid(width: halfW, rowHeight: rowH, rowSpacing: rowSpacing)
        }
        .frame(width: width, height: rowH * 5 + rowSpacing * 4)
    }

    private func scientificHalfGrid(width: CGFloat, rowHeight: CGFloat, rowSpacing: CGFloat) -> some View {
        let s = vm.isSecondLayer
        let hGap: CGFloat = 5
        let colW = max(20, (width - hGap * 3) / 4.0)
        return VStack(spacing: rowSpacing) {
            HStack(spacing: hGap) {
                CalcKeyButton(
                    title: "2nd",
                    bg: s ? palette.activeChipBg : palette.sciBg,
                    fg: s ? palette.activeChipFg : palette.sciFg,
                    font: .system(size: 12.5, weight: .semibold, design: .rounded),
                    isDark: settings.isDarkMode,
                    isActive: s
                ) { vm.isSecondLayer.toggle() }
                .frame(width: colW, height: rowHeight)

                CalcKeyButton(
                    title: vm.angleMode.rawValue,
                    bg: palette.sciBg,
                    fg: palette.sciFg,
                    font: .system(size: 12.5, weight: .semibold, design: .rounded),
                    isDark: settings.isDarkMode
                ) { vm.angleMode = (vm.angleMode == .radians) ? .degrees : .radians }
                .frame(width: colW, height: rowHeight)

                sciKey(s ? "nCr" : "(", insert: s ? "nCr(" : "(")
                    .frame(width: colW, height: rowHeight)
                sciKey(s ? "nPr" : ")", insert: s ? "nPr(" : ")")
                    .frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                sciKey(s ? "asin" : "sin", insert: s ? "asin(" : "sin(").frame(width: colW, height: rowHeight)
                sciKey(s ? "acos" : "cos", insert: s ? "acos(" : "cos(").frame(width: colW, height: rowHeight)
                sciKey(s ? "atan" : "tan", insert: s ? "atan(" : "tan(").frame(width: colW, height: rowHeight)
                sciKey(s ? "eˣ" : "xʸ", insert: s ? "exp(" : "^").frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                sciKey(s ? "sinh" : "ln", insert: s ? "sinh(" : "ln(").frame(width: colW, height: rowHeight)
                sciKey(s ? "log₂" : "log₁₀", insert: s ? "log2(" : "log10(").frame(width: colW, height: rowHeight)
                sciKey(s ? "∛x" : "√x", insert: s ? "cbrt(" : "sqrt(").frame(width: colW, height: rowHeight)
                sciKey(s ? "x³" : "x²", insert: s ? "^3" : "^2").frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                sciKey(s ? "cosh" : "π", insert: s ? "cosh(" : "pi").frame(width: colW, height: rowHeight)
                sciKey(s ? "tanh" : "e", insert: s ? "tanh(" : "e").frame(width: colW, height: rowHeight)
                sciKey(s ? "10ˣ" : "x!", insert: s ? "10^" : "!").frame(width: colW, height: rowHeight)
                sciKey(s ? "EE" : "1/x", insert: s ? "e" : "1/(").frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                sciKey("Ans", insert: "Ans").frame(width: colW, height: rowHeight)
                sciKey(s ? "floor" : "%", insert: s ? "floor(" : "%").frame(width: colW, height: rowHeight)
                sciKey(s ? "ceil" : "|x|", insert: s ? "ceil(" : "abs(").frame(width: colW, height: rowHeight)
                sciKey(",", insert: ",").frame(width: colW, height: rowHeight)
            }
        }
    }

    private func numpadHalfGrid(width: CGFloat, rowHeight: CGFloat, rowSpacing: CGFloat) -> some View {
        let hGap: CGFloat = 5
        let colW = max(20, (width - hGap * 3) / 4.0)
        return VStack(spacing: rowSpacing) {
            HStack(spacing: hGap) {
                utilKey("AC") { vm.clear() }.frame(width: colW, height: rowHeight)
                utilKey("⌫") { vm.backspace() }.frame(width: colW, height: rowHeight)
                utilKey("±") { vm.toggleSign() }.frame(width: colW, height: rowHeight)
                opKey("÷", insert: "/").frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                digitKey("7").frame(width: colW, height: rowHeight)
                digitKey("8").frame(width: colW, height: rowHeight)
                digitKey("9").frame(width: colW, height: rowHeight)
                opKey("×", insert: "*").frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                digitKey("4").frame(width: colW, height: rowHeight)
                digitKey("5").frame(width: colW, height: rowHeight)
                digitKey("6").frame(width: colW, height: rowHeight)
                opKey("−", insert: "-").frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                digitKey("1").frame(width: colW, height: rowHeight)
                digitKey("2").frame(width: colW, height: rowHeight)
                digitKey("3").frame(width: colW, height: rowHeight)
                opKey("+", insert: "+").frame(width: colW, height: rowHeight)
            }
            HStack(spacing: hGap) {
                digitKey("0").frame(width: colW * 2 + hGap, height: rowHeight)
                digitKey(".").frame(width: colW, height: rowHeight)
                equalsKey.frame(width: colW, height: rowHeight)
            }
        }
    }

    private func narrowNumpadGrid(width: CGFloat, height: CGFloat, compact: Bool) -> some View {
        let rowSpacing: CGFloat = compact ? 4 : 5
        let rowH = max(24, min(40, (height - rowSpacing * 4) / 5.0))
        return numpadHalfGrid(width: width, rowHeight: rowH, rowSpacing: rowSpacing)
    }

    private var narrowScientificPopover: some View {
        scientificHalfGrid(width: 220, rowHeight: 34, rowSpacing: 5)
            .padding(10)
            .frame(width: 240)
            .background(palette.surface)
    }

    // MARK: - Key Constructors

    private func digitKey(_ label: String) -> some View {
        CalcKeyButton(
            title: label,
            bg: palette.digitBg,
            fg: palette.digitFg,
            font: .system(size: 18, weight: .medium, design: .rounded),
            isDark: settings.isDarkMode
        ) { vm.append(label) }
    }

    private func sciKey(_ label: String, insert: String) -> some View {
        CalcKeyButton(
            title: label,
            bg: palette.sciBg,
            fg: palette.sciFg,
            font: .system(size: 13, weight: .medium, design: .rounded),
            isDark: settings.isDarkMode
        ) { vm.append(insert) }
    }

    private func utilKey(_ label: String, action: @escaping () -> Void) -> some View {
        CalcKeyButton(
            title: label,
            bg: palette.utilBg,
            fg: palette.utilFg,
            font: .system(size: 15, weight: .medium, design: .rounded),
            isDark: settings.isDarkMode,
            action: action
        )
    }

    private func opKey(_ label: String, insert: String) -> some View {
        CalcKeyButton(
            title: label,
            bg: palette.opBg,
            fg: palette.opFg,
            font: .system(size: 21, weight: .semibold, design: .rounded),
            isDark: settings.isDarkMode
        ) { vm.append(insert) }
    }

    private var equalsKey: some View {
        CalcKeyButton(
            title: "=",
            bg: palette.opBg,
            fg: palette.opFg,
            font: .system(size: 21, weight: .semibold, design: .rounded),
            isDark: settings.isDarkMode
        ) { vm.commit() }
    }

    // MARK: - Popovers

    private var memoryPopoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Память").font(.headline)
                Spacer()
                Text(vm.memory?.fractionString ?? vm.memory?.decimalString ?? "пусто")
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button("MC") { vm.memoryClear() }
                Button("M+") { vm.memoryAdd() }
                Button("M−") { vm.memorySub() }
                Button("MR") { vm.memoryRecall(); vm.showMemoryPopover = false }
                    .disabled(vm.memory == nil)
            }
            .buttonStyle(.bordered)
        }
        .padding(12)
        .frame(width: 240)
    }

    private var historyPopoverContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("История").font(.headline)
                Spacer()
                if !vm.history.isEmpty {
                    Button("Очистить") { vm.history.removeAll() }
                        .buttonStyle(.plain)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            if vm.history.isEmpty {
                Text("Нажмите Enter, чтобы сохранить вычисление.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 8)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(vm.history) { item in
                            HStack(spacing: 6) {
                                Button {
                                    vm.angleMode = item.angleMode
                                    vm.expression = item.expression
                                    vm.showHistoryPopover = false
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.expression)
                                            .font(.system(size: 11.5, design: .monospaced))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        HStack(spacing: 4) {
                                            Text(item.value.fractionString ?? item.value.decimalString)
                                                .font(.system(size: 13, weight: .semibold, design: .rounded))
                                                .monospacedDigit()
                                            Text(item.angleMode.rawValue)
                                                .font(.system(size: 9.5, design: .monospaced))
                                                .foregroundStyle(.tertiary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    vm.append(item.value.fractionString ?? item.value.decimalString)
                                    vm.showHistoryPopover = false
                                } label: {
                                    Image(systemName: "arrow.turn.down.left")
                                }
                                .buttonStyle(.borderless)
                                .help("Вставить в формулу")

                                Button {
                                    vm.copyText(item.value.fractionString ?? item.value.decimalString, tag: item.id.uuidString)
                                } label: {
                                    Image(systemName: vm.copiedTag == item.id.uuidString ? "checkmark" : "doc.on.doc")
                                }
                                .buttonStyle(.borderless)
                                .help("Скопировать")
                            }
                            .padding(.vertical, 3)
                            Divider()
                        }
                    }
                }
                .frame(maxHeight: 260)
            }
        }
        .padding(12)
        .frame(width: 300)
    }
}
