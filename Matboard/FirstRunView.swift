import Photos
import SwiftUI

/// CardsRequest says which first-run cards to show.
enum CardsRequest: String, Identifiable {
    /// All shows every card from the first.
    case all
    /// FromAddWidget shows every card, opened on Add a widget.
    case fromAddWidget
    /// AddWidgetOnly shows the Add a widget card alone.
    case addWidgetOnly

    var id: String { rawValue }
}

/// Card is one first-run card.
enum Card: Int, CaseIterable, Identifiable {
    case welcome
    case access
    case addWidget
    case makeItYours

    var id: Int { rawValue }

    /// List returns the cards a request shows. Nobody gets past the access card before Photos has an answer,
    /// so the cards after it join then. Asked is true once it has one. Opened on Add a widget with no answer,
    /// there is no access card to go back to, since the Widgets tab asks.
    static func list(_ request: CardsRequest, asked: Bool) -> [Card] {
        switch request {
        case .all: return asked ? allCases : [.welcome, .access]
        case .fromAddWidget: return asked ? allCases : allCases.filter { $0 != .access }
        case .addWidgetOnly: return [.addWidget]
        }
    }

    /// Title heads the card.
    var title: String {
        switch self {
        case .welcome: return "Your photos, framed."
        case .access: return "Choose your photos."
        case .addWidget: return "Add a widget."
        case .makeItYours: return "Make it yours."
        }
    }

    /// Text explains the card.
    var text: String {
        switch self {
        case .welcome:
            return "Matboard puts your own photos on your Home Screen and changes them through the day. It's free, has no ads, and never uploads your photos."
        case .access:
            return "Matboard needs to see your photos to fill its widgets. You can share all of them or only some. Your \(deviceName) will ask you next."
        case .addWidget:
            return AddWidgetSteps.current.sentence + " A new widget already shows your photos, so there's nothing else to set up."
        case .makeItYours:
            return "Touch and hold a widget and tap Edit Widget to choose which photos it shows, its look, and how often it changes. Sets are for hand-picked photos, and you only need one if you want that."
        }
    }
}

/// FirstRunView shows the cards that explain Matboard, swiped sideways with page dots.
struct FirstRunView: View {
    @EnvironmentObject private var model: AppModel
    /// Request says which cards to show.
    var request: CardsRequest
    /// Finish closes the cards.
    var finish: () -> Void
    /// Page is the card on screen.
    @State private var page: Card
    /// AccessNote reports the answer to the photo prompt.
    @State private var accessNote: String?
    /// Answered is true from the answer to the prompt until its note was scrolled into view.
    @State private var answered = false

    /// Init opens the cards on the first one the request asks for.
    init(request: CardsRequest, finish: @escaping () -> Void) {
        self.request = request
        self.finish = finish
        _page = State(initialValue: request == .all ? .welcome : .addWidget)
        _accessNote = State(initialValue: Self.note(for: PhotoAccess.status))
    }

    /// Cards lists the cards on offer now.
    private var cards: [Card] { Card.list(request, asked: accessNote != nil) }

    /// Asking is true on the access card until the system prompt has an answer. Apple wants no other
    /// way out of a card that leads to one.
    private var asking: Bool { page == .access && accessNote == nil }

    /// TypeSize is the text size. At the accessibility sizes the pictures make room for the words.
    @Environment(\.dynamicTypeSize) private var typeSize

    /// NoteID finds the answer to the photo prompt in its card.
    private static let noteID = "note"
    /// DotsHeight keeps a card's text clear of the page dots.
    private static let dotsHeight: CGFloat = 48

    var body: some View {
        GeometryReader { screen in
            layout(height: screen.size.height)
        }
    }

    /// Layout stacks Skip, the cards, and the button of the card on screen. The button stays put while a card
    /// scrolls. Height is the height of it all.
    private func layout(height: CGFloat) -> some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                if asking {
                    // Holds the row's height, so the card does not jump when Skip comes back.
                    Text("Skip").padding().hidden()
                } else {
                    Button("Skip", action: finish).padding()
                }
            }
            TabView(selection: $page) {
                ForEach(cards) { card in
                    cardView(card, picture: min(300, height * 0.38)).tag(card)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: cards.count > 1 ? .always : .never))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
            button(page)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding(.vertical, 12)
        }
    }

    /// CardView lays out one card: picture, title, and text, which scroll when they do not fit.
    private func cardView(_ card: Card, picture height: CGFloat) -> some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(spacing: 18) {
                    if !typeSize.isAccessibilitySize {
                        picture(card)
                            .frame(maxWidth: .infinity)
                            .frame(height: height)
                    }
                    Text(card.title)
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text(card.text)
                        .font(.body)
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if card == .access, let accessNote {
                        Text(accessNote)
                            .font(.headline)
                            .multilineTextAlignment(.center)
                            .id(Self.noteID)
                    }
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 8)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .task(id: accessNote) {
                // At large text the answer is below the fold. The later cards join with it, which can draw this
                // card again from its top, so scroll once that is over.
                guard card == .access, answered, (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                withAnimation { scroller.scrollTo(Self.noteID, anchor: .bottom) }
                answered = false
            }
        }
        .padding(.bottom, cards.count > 1 ? Self.dotsHeight : 0)
    }

    /// Picture draws a card's illustration.
    @ViewBuilder
    private func picture(_ card: Card) -> some View {
        switch card {
        case .welcome: HomeScreenArt()
        case .access: PhotoStackArt()
        case .addWidget: AddWidgetAnimation()
        case .makeItYours: EditMenuArt()
        }
    }

    /// Button is the action of the card on screen.
    @ViewBuilder
    private func button(_ card: Card) -> some View {
        if asking {
            Button("Continue") { allowPhotos() }
                .accessibilityIdentifier(AccessCard.askIdentifier)
        } else if card == cards.last {
            Button("Done", action: finish)
        } else {
            Button("Continue") { advance(from: card) }
        }
    }

    /// AllowPhotos shows the system prompt and reports the answer.
    private func allowPhotos() {
        Task {
            let status = await model.requestAccessNow()
            answered = true
            withAnimation { accessNote = Self.note(for: status) }
        }
    }

    /// Advance moves to the card after card.
    private func advance(from card: Card) {
        guard page == card, let index = cards.firstIndex(of: card), index + 1 < cards.count else { return }
        withAnimation { page = cards[index + 1] }
    }

    /// Note words the answer to the photo prompt, or nil before there is one.
    private static func note(for status: PHAuthorizationStatus) -> String? {
        switch status {
        case .authorized, .limited: return "All set"
        case .notDetermined: return nil
        default: return "You can turn on photo access later in Settings."
        }
    }
}
