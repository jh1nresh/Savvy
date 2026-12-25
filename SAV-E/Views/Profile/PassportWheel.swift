import SwiftUI

/// A single gesture coordinate keeps the focused label and moving photos in sync.
struct PassportWheel<Cell: View>: View {
    enum Style { case flags, cities, date }
    let style: Style
    let labels: [String]
    let title: String
    @Binding var index: Int
    @ViewBuilder let cell: (Int) -> Cell

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var origin: Int?
    @State private var remainder: CGFloat = 0
    @GestureState private var dragging = false

    private var horizontal: Bool { style == .cities }
    private var looping: Bool { style != .date && labels.count >= 5 }
    private var spring: Animation? { reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18) }

    private func bounded(_ value: Int) -> Int {
        if looping { return ((value % labels.count) + labels.count) % labels.count }
        return min(max(value, 0), labels.count - 1)
    }

    private func distance(_ item: Int) -> CGFloat {
        let delta = CGFloat(item - index) - remainder
        guard looping else { return delta }
        let count = CGFloat(labels.count)
        return delta - (delta / count).rounded() * count
    }

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            let pitch = horizontal ? min(w * 0.36, h * 0.48) : min(76, h / 5.6)
            ZStack {
                if horizontal {
                    indicator(height: h)
                        .rotationEffect(.degrees(reduceMotion ? 0 : -Double(remainder) * 26))
                } else if style == .flags {
                    Image(systemName: "arrow.right").font(.title.bold())
                        .rotationEffect(.degrees(reduceMotion ? 0 : Double(remainder) * 22))
                        .offset(x: -w * 0.41)
                }
                ForEach(labels.indices, id: \.self) { i in
                    let d = distance(i)
                    if abs(d) < 3.5 {
                        item(i, d: d, pitch: pitch, width: w)
                    }
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .contentShape(Rectangle())
            .gesture(gesture(pitch: max(1, pitch)))
            .simultaneousGesture(SpatialTapGesture().onEnded { event in
                let offset = horizontal ? event.location.x - w / 2 : event.location.y - h / 2
                select(index + Int((offset / max(1, pitch)).rounded()))
            })
        }
        .onChange(of: dragging) { _, active in
            if !active { origin = nil; withAnimation(spring) { remainder = 0 } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(labels.indices.contains(index) ? labels[index] : "")
        .accessibilityAdjustableAction { direction in
            select(index + (direction == .increment ? 1 : -1))
        }
        .sensoryFeedback(.selection, trigger: index)
    }

    private func item(_ i: Int, d: CGFloat, pitch: CGFloat, width: CGFloat) -> some View {
        let depth = abs(d)
        let curved = style == .date && !reduceMotion
        let x = horizontal ? pitch * d : (curved ? -pitch * 0.08 * d * d : 0)
        let y = horizontal ? pitch * 0.27 * d * d : pitch * d
        let scale = horizontal ? 1 - 0.26 * min(1, depth) : 1 - 0.07 * depth
        return cell(i)
            .frame(width: horizontal ? pitch : width, height: horizontal ? pitch + 32 : pitch)
            .scaleEffect(reduceMotion ? 1 : scale)
            .rotationEffect(.degrees(curved ? Double(d) * -9 : 0))
            .blur(radius: style == .flags && !reduceMotion ? max(0, depth - 1) * 1.6 : 0)
            .opacity(max(0, 1 - Double(depth) * (horizontal ? 0.54 : 0.36)))
            .offset(x: x, y: y)
    }

    private func indicator(height: CGFloat) -> some View {
        ZStack {
            VStack(spacing: 6) {
                Capsule().frame(width: 2, height: height * 0.1)
                Spacer()
                Circle().frame(width: 5, height: 5)
                Capsule().frame(width: 2, height: height * 0.13)
            }
            .padding(.vertical, 10)
            HStack(spacing: 7) {
                ForEach(0..<41, id: \.self) { tick in
                    Rectangle().frame(width: 1, height: tick.isMultiple(of: 5) ? 18 : 8)
                }
            }
            .foregroundStyle(.secondary.opacity(0.35))
            .offset(x: -remainder * 40)
            .frame(maxHeight: .infinity, alignment: .bottom)
        }
    }

    private func gesture(pitch: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
                let start = origin ?? index
                origin = start
                let displacement = -(horizontal ? value.translation.width : value.translation.height) / pitch
                let raw = CGFloat(start) + displacement
                let position = looping ? raw : min(max(0, raw), CGFloat(labels.count - 1))
                index = bounded(Int(position.rounded()))
                remainder = reduceMotion ? 0 : position - position.rounded()
            }
            .onEnded { value in
                let projected = value.predictedEndTranslation
                let dx = projected.width - value.translation.width
                let dy = projected.height - value.translation.height
                let momentum = -(horizontal ? dx : dy) * 0.25 / pitch
                let limit: CGFloat = horizontal ? 1 : 4
                select(index + Int((remainder + min(limit, max(-limit, momentum))).rounded()))
            }
    }

    private func select(_ next: Int) {
        withAnimation(spring) {
            index = bounded(next)
            remainder = 0
        }
    }
}
