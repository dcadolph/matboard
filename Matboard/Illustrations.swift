import SwiftUI

/// Palette is the colors of one drawn landscape.
struct Palette {
    /// Sky fills the top of the picture.
    var sky: Color
    /// Sun is the disc over the hills.
    var sun: Color
    /// Far is the back hill.
    var far: Color
    /// Near is the front hill.
    var near: Color

    static let sunset = Palette(
        sky: Color(red: 0.97, green: 0.52, blue: 0.40), sun: Color(red: 1.0, green: 0.80, blue: 0.30),
        far: Color(red: 0.43, green: 0.67, blue: 0.58), near: Color(red: 0.16, green: 0.44, blue: 0.41)
    )
    static let day = Palette(
        sky: Color(red: 0.55, green: 0.76, blue: 0.95), sun: Color(red: 1.0, green: 0.86, blue: 0.35),
        far: Color(red: 0.52, green: 0.78, blue: 0.47), near: Color(red: 0.27, green: 0.58, blue: 0.33)
    )
    static let dusk = Palette(
        sky: Color(red: 0.70, green: 0.62, blue: 0.86), sun: Color(red: 1.0, green: 0.72, blue: 0.55),
        far: Color(red: 0.42, green: 0.40, blue: 0.64), near: Color(red: 0.22, green: 0.22, blue: 0.42)
    )
}

/// Landscape draws a flat sun over two hills, a stand-in for a photo.
struct Landscape: View {
    /// Palette colors the picture.
    var palette: Palette

    var body: some View {
        GeometryReader { proxy in
            let w = proxy.size.width
            let h = proxy.size.height
            ZStack {
                palette.sky
                Circle()
                    .fill(palette.sun)
                    .frame(width: min(w, h) * 0.42)
                    .position(x: w * 0.55, y: h * 0.52)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.62))
                    path.addQuadCurve(to: CGPoint(x: w, y: h * 0.68), control: CGPoint(x: w * 0.35, y: h * 0.42))
                    path.addLine(to: CGPoint(x: w, y: h))
                    path.addLine(to: CGPoint(x: 0, y: h))
                }
                .fill(palette.far)
                Path { path in
                    path.move(to: CGPoint(x: 0, y: h * 0.86))
                    path.addQuadCurve(to: CGPoint(x: w, y: h * 0.66), control: CGPoint(x: w * 0.65, y: h * 0.62))
                    path.addLine(to: CGPoint(x: w, y: h))
                    path.addLine(to: CGPoint(x: 0, y: h))
                }
                .fill(palette.near)
            }
        }
        .clipped()
    }
}

/// MattedPhoto draws a landscape inside a white mat.
struct MattedPhoto: View {
    /// Palette colors the picture.
    var palette: Palette
    /// Mat is the mat's width as a share of the shorter side.
    var mat: CGFloat = 0.12
    /// Corner is the outer corner radius as a share of the shorter side.
    var corner: CGFloat = 0.06

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: side * corner, style: .continuous)
                    .fill(Color(red: 0.99, green: 0.97, blue: 0.93))
                Landscape(palette: palette)
                    .padding(side * mat)
            }
        }
    }
}

/// HomeScreenArt draws a Home Screen with a matted small widget and a filled medium widget.
struct HomeScreenArt: View {
    var body: some View {
        PhoneFrame { size in
            let u = size.width / 100
            VStack(spacing: 5 * u) {
                HStack(spacing: 5 * u) {
                    MattedPhoto(palette: .sunset, mat: 0.1, corner: 0.2)
                        .frame(width: 41 * u, height: 41 * u)
                        .shadow(color: .black.opacity(0.25), radius: 2 * u, y: u)
                    IconGrid(rows: 2, columns: 2, unit: u, seed: 1)
                }
                Landscape(palette: .day)
                    .frame(width: 87 * u, height: 41 * u)
                    .clipShape(RoundedRectangle(cornerRadius: 8 * u, style: .continuous))
                    .shadow(color: .black.opacity(0.25), radius: 2 * u, y: u)
                IconGrid(rows: 2, columns: 4, unit: u, seed: 5)
                Spacer(minLength: 0)
            }
            .padding(.top, 14 * u)
        }
    }
}

/// PhotoStackArt draws three matted photos fanned in a stack.
struct PhotoStackArt: View {
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height) * 0.62
            ZStack {
                MattedPhoto(palette: .dusk)
                    .frame(width: side, height: side * 0.8)
                    .rotationEffect(.degrees(-10))
                    .offset(x: -side * 0.22, y: -side * 0.08)
                MattedPhoto(palette: .day)
                    .frame(width: side, height: side * 0.8)
                    .rotationEffect(.degrees(7))
                    .offset(x: side * 0.2, y: -side * 0.04)
                MattedPhoto(palette: .sunset)
                    .frame(width: side, height: side * 0.8)
                    .offset(y: side * 0.12)
            }
            .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }
}

/// EditMenuArt draws a widget with its menu open on Edit Widget.
struct EditMenuArt: View {
    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            VStack(spacing: side * 0.05) {
                Landscape(palette: .sunset)
                    .frame(width: side * 0.4, height: side * 0.4)
                    .clipShape(RoundedRectangle(cornerRadius: side * 0.08, style: .continuous))
                VStack(spacing: 0) {
                    menuRow("Edit Widget", symbol: "pencil", highlighted: true, side: side)
                    Divider()
                    menuRow("Edit Home Screen", symbol: "apps.iphone", highlighted: false, side: side)
                    Divider()
                    menuRow("Remove Widget", symbol: "minus.circle", highlighted: false, side: side, color: .red)
                }
                .frame(width: side * 0.72)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: side * 0.05, style: .continuous))
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
        }
    }

    /// MenuRow draws one menu item.
    private func menuRow(
        _ title: String, symbol: String, highlighted: Bool, side: CGFloat, color: Color = .primary
    ) -> some View {
        HStack {
            Text(title)
            Spacer()
            Image(systemName: symbol)
        }
        .font(.system(size: side * 0.045))
        .foregroundStyle(color)
        .padding(.horizontal, side * 0.04)
        .padding(.vertical, side * 0.028)
        .background(highlighted ? Color.primary.opacity(0.1) : .clear)
    }
}

/// PhoneFrame draws a simple phone with a wallpaper and lays content on its screen.
struct PhoneFrame<Content: View>: View {
    /// Content draws the screen, given the screen's size.
    @ViewBuilder var content: (CGSize) -> Content

    var body: some View {
        GeometryReader { proxy in
            let height = proxy.size.height
            let width = min(proxy.size.width, height * 0.49)
            let screen = CGSize(width: width - width * 0.06, height: height - width * 0.06)
            ZStack {
                RoundedRectangle(cornerRadius: width * 0.16, style: .continuous)
                    .fill(Color(white: 0.12))
                ZStack(alignment: .top) {
                    LinearGradient(
                        colors: [Color(red: 0.36, green: 0.47, blue: 0.62), Color(red: 0.62, green: 0.50, blue: 0.62)],
                        startPoint: .top, endPoint: .bottom
                    )
                    content(screen)
                }
                .frame(width: screen.width, height: screen.height)
                .clipShape(RoundedRectangle(cornerRadius: width * 0.13, style: .continuous))
            }
            .frame(width: width, height: height)
            .frame(maxWidth: .infinity)
        }
    }
}

/// IconGrid draws rows of plain app icons.
struct IconGrid: View {
    /// Rows is the number of icon rows.
    var rows: Int
    /// Columns is the number of icons per row.
    var columns: Int
    /// Unit is one hundredth of the screen width.
    var unit: CGFloat
    /// Seed picks the icon colors.
    var seed: Int
    /// Wiggle turns each icon by a few degrees while the Home Screen is being edited.
    var wiggle: Double = 0

    private static let colors: [Color] = [
        Color(red: 0.95, green: 0.62, blue: 0.35), Color(red: 0.40, green: 0.72, blue: 0.60),
        Color(red: 0.45, green: 0.58, blue: 0.92), Color(red: 0.92, green: 0.45, blue: 0.50),
        Color(red: 0.98, green: 0.82, blue: 0.40), Color(red: 0.62, green: 0.50, blue: 0.85),
        Color(red: 0.35, green: 0.78, blue: 0.88), Color(red: 0.85, green: 0.85, blue: 0.88),
    ]

    var body: some View {
        VStack(spacing: 5 * unit) {
            ForEach(0..<rows, id: \.self) { row in
                HStack(spacing: 5 * unit) {
                    ForEach(0..<columns, id: \.self) { column in
                        let index = row * columns + column
                        RoundedRectangle(cornerRadius: 4.5 * unit, style: .continuous)
                            .fill(Self.colors[(index + seed) % Self.colors.count])
                            .frame(width: 18 * unit, height: 18 * unit)
                            .rotationEffect(.degrees(wiggle * (index.isMultiple(of: 2) ? 1 : -1)))
                    }
                }
            }
        }
    }
}

/// AddWidgetSteps holds the written steps that sit under every picture of adding a widget. They differ by
/// iOS version, since the Home Screen does.
enum AddWidgetSteps {
    /// Edit is iOS 18 and later, where Add Widget is in the Edit menu.
    case edit
    /// Plus is iOS 17, where a plus button opens the widgets at once.
    case plus

    /// Still is one moment shown in place of the animation when Reduce Motion is on.
    struct Still: Equatable {
        /// Time is the moment of the drawing, in seconds.
        var time: Double
        /// Caption says what to do.
        var caption: String
    }

    /// Current is the steps for this device's version of iOS.
    static var current: AddWidgetSteps {
        if TestSwitches.on(TestSwitches.plusSteps) { return .plus }
        if #available(iOS 18, *) { return .edit }
        return .plus
    }

    /// Sentence is the steps in words.
    var sentence: String {
        let open = self == .edit ? ", tap Edit, then Add Widget." : ", then tap the plus button at the top."
        return "Touch and hold an empty spot on your Home Screen\(open)"
            + " Choose Matboard, pick a size, and tap Add Widget."
    }

    /// Stills are the moments shown when Reduce Motion is on.
    var stills: [Still] {
        [
            Still(time: 0.9, caption: "Touch and hold the Home Screen"),
            self == .edit
                ? Still(time: 2.8, caption: "Tap Edit, then Add Widget")
                : Still(time: 1.75, caption: "Tap the plus button"),
            Still(time: 4.05, caption: "Choose Matboard"),
            Still(time: 5.45, caption: "Tap Add Widget"),
        ]
    }

    /// MenuStart and MenuEnd are the moments of the drawing between which the Edit menu is open.
    private static let menuStart = 1.9, menuEnd = 3.0

    /// Loop is the length of one pass of the animation, about a second of it a pause.
    var loop: Double { AddWidgetScene.end - (self == .edit ? 0 : Self.menuEnd - Self.menuStart) }

    /// Moment returns the moment of the drawing at a time in the pass. The plus button skips the menu.
    func moment(_ time: Double) -> Double {
        self == .plus && time > Self.menuStart ? time + Self.menuEnd - Self.menuStart : time
    }
}

/// AddWidgetAnimation loops a drawn walk-through of adding a widget, or shows four stills when
/// Reduce Motion is on. VoiceOver skips it, since the written steps always sit beside it.
struct AddWidgetAnimation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Began is when the loop started, so it always opens on the first step.
    @State private var began = Date()
    /// Steps are the ones to draw.
    private let steps = AddWidgetSteps.current

    var body: some View {
        Group {
            if reduceMotion {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(steps.stills, id: \.caption) { still in
                        VStack(spacing: 4) {
                            AddWidgetScene(time: still.time, steps: steps)
                                .frame(height: 120)
                            Text(still.caption)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                    }
                }
            } else {
                TimelineView(.animation) { context in
                    let elapsed = context.date.timeIntervalSince(began)
                    AddWidgetScene(
                        time: steps.moment(elapsed.truncatingRemainder(dividingBy: steps.loop)), steps: steps
                    )
                }
            }
        }
        .accessibilityHidden(true)
        .onAppear { began = Date() }
    }
}

/// AddWidgetScene draws the walk-through at one moment, so the loop and the stills share a drawing.
struct AddWidgetScene: View {
    /// End is the last moment, after about seven seconds of steps and a one second pause.
    static let end = 8.3
    /// Time is the moment to draw, in seconds.
    var time: Double
    /// Steps decide between the Edit button with its menu and the plus button.
    var steps: AddWidgetSteps

    var body: some View {
        PhoneFrame { size in
            let u = size.width / 100
            let editing = time >= 1.0 && time < 6.9
            let wiggle = editing ? sin(time * 38) * 2.5 : 0
            ZStack(alignment: .topLeading) {
                VStack(spacing: 5 * u) {
                    Color.clear.frame(height: 41 * u)
                    IconGrid(rows: 4, columns: 4, unit: u, seed: 2, wiggle: wiggle)
                }
                .padding(.top, 14 * u)
                .frame(maxWidth: .infinity)

                droppedWidget(u: u, wiggle: wiggle)
                editButton(u: u)
                addWidgetMenu(u: u)
                gallery(size: size, u: u)
                finger(size: size, u: u)
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
    }

    /// Ramp returns 0 before start, 1 after end, and eases in between.
    private func ramp(_ start: Double, _ end: Double) -> Double {
        let x = min(max((time - start) / (end - start), 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// DroppedWidget is the new widget falling into the top left of the grid.
    private func droppedWidget(u: CGFloat, wiggle: Double) -> some View {
        let fall = ramp(5.8, 6.4)
        return MattedPhoto(palette: .sunset, mat: 0.1, corner: 0.2)
            .frame(width: 41 * u, height: 41 * u)
            .rotationEffect(.degrees(wiggle))
            .scaleEffect(1.25 - 0.25 * fall)
            .offset(x: 6 * u, y: 14 * u - (1 - fall) * 30 * u)
            .opacity(fall)
            .shadow(color: .black.opacity(0.25), radius: 2 * u, y: u)
    }

    /// EditButton is the Edit or plus pill that appears while the Home Screen is being edited.
    private func editButton(u: CGFloat) -> some View {
        Group {
            if steps == .edit { Text("Edit") } else { Image(systemName: "plus") }
        }
            .font(.system(size: 7.5 * u, weight: .semibold))
            .foregroundStyle(.white)
            .frame(height: 9 * u)
            .padding(.leading, 5 * u)
            .padding(.trailing, steps == .edit ? 12 * u : 5 * u)
            .padding(.vertical, 2.4 * u)
            .background(.white.opacity(0.28), in: Capsule())
            .offset(x: 5 * u, y: 3 * u)
            .opacity(ramp(1.05, 1.25) * (1 - ramp(6.8, 7.0)))
    }

    /// AddWidgetMenu is the small menu holding Add Widget.
    private func addWidgetMenu(u: CGFloat) -> some View {
        let shown = steps == .plus ? 0 : ramp(1.9, 2.1) * (1 - ramp(3.0, 3.2))
        return HStack(spacing: 2.5 * u) {
            Image(systemName: "plus.rectangle.on.rectangle")
            Text("Add Widget").lineLimit(1).fixedSize()
            Spacer(minLength: 0)
        }
        .font(.system(size: 7.5 * u))
        .foregroundStyle(.primary)
        .padding(.horizontal, 4 * u)
        .padding(.vertical, 3.5 * u)
        .frame(width: 76 * u)
        .background(time > 2.7 && time < 3.0 ? Color.gray.opacity(0.35) : .clear)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 4 * u, style: .continuous))
        .offset(x: 5 * u, y: 19 * u)
        .scaleEffect(0.9 + 0.1 * shown, anchor: .topLeading)
        .opacity(shown)
    }

    /// Gallery is the widget gallery sliding up with Matboard in its list, then Matboard's sizes.
    private func gallery(size: CGSize, u: CGFloat) -> some View {
        let up = ramp(3.0, 3.4) * (1 - ramp(5.6, 5.9))
        let chosen = ramp(4.3, 4.6)
        let height = size.height * 0.62
        return VStack(alignment: .leading, spacing: 3.5 * u) {
            Capsule().fill(.secondary).frame(width: 12 * u, height: 1.2 * u).frame(maxWidth: .infinity)
            RoundedRectangle(cornerRadius: 3 * u).fill(Color.gray.opacity(0.2)).frame(height: 8 * u)
            galleryRow(title: "Matboard", u: u, highlighted: time > 3.95 && time < 4.3) {
                MattedPhoto(palette: .sunset, mat: 0.14, corner: 0.22)
            }
            galleryRow(title: "Calendar", u: u, highlighted: false) {
                RoundedRectangle(cornerRadius: 2 * u).fill(Color.red.opacity(0.7))
            }
            galleryRow(title: "Weather", u: u, highlighted: false) {
                RoundedRectangle(cornerRadius: 2 * u).fill(Color.blue.opacity(0.6))
            }
            Spacer(minLength: 0)
        }
        .opacity(1 - chosen)
        .overlay { sizes(u: u).opacity(chosen) }
        .padding(5 * u)
        .frame(width: size.width, height: height, alignment: .top)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8 * u, style: .continuous))
        .offset(y: size.height - height * up)
        .opacity(up > 0 ? 1 : 0)
    }

    /// Sizes is Matboard's page in the gallery: a widget, dots for its sizes, and the Add Widget button.
    private func sizes(u: CGFloat) -> some View {
        VStack(spacing: 5 * u) {
            Text("Matboard").font(.system(size: 7 * u, weight: .semibold))
            MattedPhoto(palette: .sunset, mat: 0.1, corner: 0.2)
                .frame(width: 46 * u, height: 46 * u)
            HStack(spacing: 2 * u) {
                ForEach(0..<3, id: \.self) { index in
                    Circle()
                        .fill(index == 0 ? Color.primary : Color.gray.opacity(0.5))
                        .frame(width: 2 * u, height: 2 * u)
                }
            }
            Spacer(minLength: 0)
            Text("Add Widget")
                .font(.system(size: 7 * u, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: 14 * u)
                .background(Color.blue.opacity(time > 5.35 && time < 5.6 ? 0.6 : 1), in: Capsule())
        }
        .padding(.top, 3 * u)
    }

    /// GalleryRow is one app in the widget gallery.
    private func galleryRow<Icon: View>(
        title: String, u: CGFloat, highlighted: Bool, @ViewBuilder icon: () -> Icon
    ) -> some View {
        HStack(spacing: 3 * u) {
            icon().frame(width: 10 * u, height: 10 * u)
            Text(title).font(.system(size: 7 * u, weight: .medium))
            Spacer()
        }
        .padding(2 * u)
        .background(highlighted ? Color.gray.opacity(0.3) : .clear, in: RoundedRectangle(cornerRadius: 2 * u))
    }

    /// Finger is the touch dot, moving between the steps and pressing at each one.
    private func finger(size: CGSize, u: CGFloat) -> some View {
        let empty = CGPoint(x: 50 * u, y: 36 * u)
        // The finger sits below the plus, so the still shows both.
        let edit = steps == .edit ? CGPoint(x: 31 * u, y: 10 * u) : CGPoint(x: 19 * u, y: 16 * u)
        let add = steps == .edit ? CGPoint(x: 72 * u, y: 27 * u) : edit
        let done = CGPoint(x: 72 * u, y: size.height - 10 * u)
        let row = CGPoint(x: 80 * u, y: size.height * 0.38 + 28 * u)
        let points: [(Double, CGPoint)] = [(0, empty), (1.3, empty), (1.65, edit), (2.25, edit), (2.6, add),
                                           (3.5, add), (3.85, row), (4.7, row), (5.2, done), (5.8, done)]
        var spot = points[0].1
        for (index, point) in points.enumerated().dropFirst() where time >= points[index - 1].0 {
            let t = ramp(points[index - 1].0, point.0)
            spot = CGPoint(
                x: points[index - 1].1.x + (point.1.x - points[index - 1].1.x) * t,
                y: points[index - 1].1.y + (point.1.y - points[index - 1].1.y) * t
            )
        }
        let pressing = (time > 0.25 && time < 1.0) || (time > 1.7 && time < 1.85)
            || (time > 2.7 && time < 2.85) || (time > 3.95 && time < 4.1)
            || (time > 5.35 && time < 5.5)
        let hold = ramp(0.25, 1.0) * (time < 1.0 ? 1 : 0)
        let visible = ramp(0.0, 0.2) * (1 - ramp(5.6, 5.8))
        return ZStack {
            Circle()
                .stroke(.white.opacity(0.7), lineWidth: 0.8 * u)
                .frame(width: (8 + 10 * hold) * u, height: (8 + 10 * hold) * u)
                .opacity(hold)
            Circle()
                .fill(.white.opacity(0.75))
                .frame(width: 8 * u, height: 8 * u)
                .scaleEffect(pressing ? 0.8 : 1)
        }
        .shadow(color: .black.opacity(0.3), radius: u)
        .position(spot)
        .opacity(visible)
    }
}
