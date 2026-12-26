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

    var body: some View {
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
                    cardView(card).tag(card)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: cards.count > 1 ? .always : .never))
            .indexViewStyle(.page(backgroundDisplayMode: .always))
        }
    }

    /// CardView lays out one card: picture, title, text, then its buttons.
    private func cardView(_ card: Card) -> some View {
        VStack(spacing: 18) {
            picture(card)
                .frame(maxWidth: .infinity)
                .frame(height: 300)
            Text(card.title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            Text(card.text)
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            buttons(card)
            Spacer(minLength: 48)
        }
        .padding(.horizontal, 28)
        .frame(maxWidth: 560)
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

    /// Buttons draws a card's actions.
    @ViewBuilder
    private func buttons(_ card: Card) -> some View {
        switch card {
        case .access:
            if let accessNote {
                VStack(spacing: 10) {
                    Text(accessNote)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                    continueButton(from: .access)
                }
            } else {
                Button("Continue") { allowPhotos() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier(AccessCard.askIdentifier)
            }
        case .makeItYours:
            doneButton
        case .addWidget where cards.count == 1:
            doneButton
        case .welcome, .addWidget:
            continueButton(from: card)
        }
    }

    /// ContinueButton moves to the card after card.
    private func continueButton(from card: Card) -> some View {
        Button("Continue") { advance(from: card) }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }

    /// DoneButton closes the cards.
    private var doneButton: some View {
        Button("Done", action: finish)
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
    }

    /// AllowPhotos shows the system prompt and reports the answer.
    private func allowPhotos() {
        Task {
            let status = await model.requestAccessNow()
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
