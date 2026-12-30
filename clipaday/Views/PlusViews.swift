import ClipCore
import StoreKit
import SwiftUI

extension PlusFeature {
    /// Its name in the Plus page's list.
    var title: String {
        switch self {
        case .importCustomRange: String(localized: "Custom import range")
        case .importPreferredTime: String(localized: "Import the photo closest to a time of day")
        case .dayStart: String(localized: "Choose when a day starts")
        case .dailyReminder: String(localized: "Daily reminder")
        case .exportPeriod: String(localized: "Week, month and custom periods")
        case .dateOnClips: String(localized: "Date on clips")
        case .ownSongTempo: String(localized: "Clips in time with your own songs")
        case .bookendMedia: String(localized: "Your own photo or clip behind the Opening and Ending")
        case .bookendText: String(localized: "Your own words on the Opening and Ending")
        }
    }

    /// How it reads inside a sentence, "… is part of Plus".
    var phrase: String {
        switch self {
        case .importCustomRange: String(localized: "a custom range")
        case .importPreferredTime: String(localized: "choosing a time of day")
        case .dayStart: String(localized: "choosing when a day starts")
        case .dailyReminder: String(localized: "the daily reminder")
        case .exportPeriod: String(localized: "a week, month or custom period")
        case .dateOnClips: String(localized: "the date on clips")
        case .ownSongTempo: String(localized: "a tempo for your own song")
        case .bookendMedia: String(localized: "your own photo or clip behind the Opening or Ending")
        case .bookendText: String(localized: "your own words on the Opening or Ending")
        }
    }

    var systemImage: String {
        switch self {
        case .importCustomRange: "calendar.badge.plus"
        case .importPreferredTime: "clock"
        case .dayStart: "moon.stars"
        case .dailyReminder: "bell"
        case .exportPeriod: "calendar"
        case .dateOnClips: "textformat.123"
        case .ownSongTempo: "music.quarternote.3"
        case .bookendMedia: "photo"
        case .bookendText: "character.cursor.ibeam"
        }
    }

    /// The order on the Plus page: what's seen in the video first, then the rest.
    static let pageOrder: [PlusFeature] = [
        .exportPeriod, .dateOnClips, .ownSongTempo, .bookendMedia, .bookendText,
        .dailyReminder, .dayStart, .importCustomRange, .importPreferredTime,
    ]
}

/// The small mark beside a Plus setting, hidden once Plus is unlocked. Kept to a glyph in
/// the accent so it says "this is extra" without shouting; footers say what it means.
struct PlusMark: View {
    /// The one symbol for Plus, used by the mark, notes, the alert and the Plus page.
    static let symbol = "plus.circle"

    var body: some View {
        if !PlusStore.shared.isUnlocked {
            Image(systemName: PlusMark.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tint)
                .accessibilityLabel("Part of Plus")
        }
    }
}

/// A label with the Plus mark before it.
struct PlusLabel: View {
    let title: LocalizedStringKey

    init(_ title: LocalizedStringKey) { self.title = title }

    var body: some View {
        HStack(spacing: 5) {
            PlusMark()
            Text(title)
        }
    }
}

/// Asks, in a centred alert, to get Plus for the features given: a setting that needs it,
/// or an export that uses it. Buying happens right there; About Plus opens the page.
struct PlusPrompt: ViewModifier {
    @Binding var features: [PlusFeature]?
    /// True when it's asked by Export Video, whose features can be turned off instead.
    var isExport = false

    @State private var isShowingPage = false
    @State private var message: String?

    func body(content: Content) -> some View {
        let store = PlusStore.shared
        content
            .alert(isExport ? "This Video Uses Plus" : "Part of Plus", isPresented: Binding(
                get: { features != nil },
                set: { if !$0 { features = nil } }
            )) {
                Button(store.product.map { String(localized: "Get Plus for \($0.displayPrice)") } ?? String(localized: "Get Plus")) {
                    Task { await buy() }
                }
                Button("About Plus") { isShowingPage = true }
                Button("Not Now", role: .cancel) {}
            } message: {
                Text(alertMessage)
            }
            .alert("Plus", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(message ?? "")
            }
            .sheet(isPresented: $isShowingPage) {
                NavigationStack { PlusView(showsDone: true) }
            }
            .task { await store.loadProduct() }
    }

    private var alertMessage: String {
        let list = (features ?? []).map(\.phrase).formatted(.list(type: .and))
        let sentence = list.prefix(1).uppercased() + list.dropFirst()
        let isPlural = (features?.count ?? 0) > 1
        if isExport {
            return isPlural
                ? String(localized: "\(sentence) are part of Plus, a one-off purchase. You can keep trying them in the preview, or turn them off to export for free.")
                : String(localized: "\(sentence) is part of Plus, a one-off purchase. You can keep trying it in the preview, or turn it off to export for free.")
        }
        return String(localized: "\(sentence) is part of Plus, a one-off purchase that adds a few extras and helps a student developer keep working on the app.")
    }

    private func buy() async {
        do {
            switch try await PlusStore.shared.purchase() {
            case .unlocked: message = String(localized: "Plus is unlocked. Thank you so much for your support!")
            case .pending: message = String(localized: "Your purchase is waiting for approval. Plus unlocks as soon as it's approved.")
            case .cancelled: break
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

extension View {
    /// Shows the Plus alert while `features` is set.
    func plusPrompt(_ features: Binding<[PlusFeature]?>, isExport: Bool = false) -> some View {
        modifier(PlusPrompt(features: features, isExport: isExport))
    }
}

/// What Plus adds, with a note from the developer, the price and Restore Purchases.
/// From Settings, and from About Plus in the alert.
struct PlusView: View {
    var showsDone = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.appTheme) private var theme
    @State private var message: String?
    @State private var isRestoring = false

    var body: some View {
        let store = PlusStore.shared
        ScrollViewReader { proxy in
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    Label("Plus", systemImage: PlusMark.symbol)
                        .font(.title2.bold())
                        .foregroundStyle(.tint)
                    Text("I'm a student, and I make this app on my own. Everything you need to keep a clip every day is free, with no adverts and no watermark, and exporting a year is free too.")
                    Text("Plus is a one-off purchase for a few extras. If you'd like them, thank you: it really helps me keep working on the app.")
                }
                .padding(.vertical, 4)
            }

            Section {
                ForEach(PlusFeature.pageOrder, id: \.self) { feature in
                    Label(feature.title, systemImage: feature.systemImage)
                }
            } header: {
                Text("What's Included")
            } footer: {
                Text("Plus settings are marked with \(Image(systemName: PlusMark.symbol)). You can try every export extra in the preview before you buy.")
            }

            Section {
                if store.isUnlocked {
                    Label("Plus is unlocked. Thank you!", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.tint)
                } else {
                    Button {
                        Task { await buy() }
                    } label: {
                        HStack {
                            Text(store.product.map { String(localized: "Get Plus for \($0.displayPrice)") } ?? String(localized: "Get Plus"))
                                .fontWeight(.semibold)
                            Spacer()
                            if store.isPurchasing { ProgressView() }
                        }
                    }
                    .disabled(store.isPurchasing)
                }
                Button {
                    Task { await restore() }
                } label: {
                    HStack {
                        Text("Restore Purchases")
                        Spacer()
                        if isRestoring { ProgressView() }
                    }
                }
                .disabled(isRestoring)
            } footer: {
                Text("Paid once, with no subscription. Already bought it? Restore Purchases unlocks it on this device.")
            }
            .id("buy")
        }
        #if DEBUG
        // `-plusAtBottom YES` scrolls to the buy buttons, for the purchase's review screenshot.
        .task {
            guard UserDefaults.standard.bool(forKey: "plusAtBottom") else { return }
            try? await Task.sleep(for: .seconds(0.8))
            proxy.scrollTo("buy", anchor: .bottom)
        }
        #endif
        }
        .scrollContentBackground(.hidden)
        .background(theme.canvas)
        .navigationTitle("Plus")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDone {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .alert("Plus", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(message ?? "")
        }
        .task { await store.loadProduct() }
    }

    private func buy() async {
        do {
            switch try await PlusStore.shared.purchase() {
            case .unlocked: message = String(localized: "Plus is unlocked. Thank you so much for your support!")
            case .pending: message = String(localized: "Your purchase is waiting for approval. Plus unlocks as soon as it's approved.")
            case .cancelled: break
            }
        } catch {
            message = error.localizedDescription
        }
    }

    private func restore() async {
        isRestoring = true
        defer { isRestoring = false }
        do {
            try await PlusStore.shared.restore()
            message = PlusStore.shared.isUnlocked
                ? String(localized: "Plus is unlocked. Thank you!")
                : String(localized: "No purchase of Plus was found for this Apple Account.")
        } catch {
            // Cancelling the Apple Account sign-in isn't an error worth showing.
            if (error as? StoreKitError).map({ if case .userCancelled = $0 { true } else { false } }) != true {
                message = error.localizedDescription
            }
        }
    }
}

/// The Settings row for Plus, low down and quiet.
struct PlusSettingsSection: View {
    var body: some View {
        let store = PlusStore.shared
        Section {
            if store.isUnlocked {
                Label("Thank you for supporting Clipaday!", systemImage: "heart.fill")
                    .foregroundStyle(.tint)
            }
            NavigationLink {
                PlusView()
            } label: {
                LabeledContent {
                    if store.isUnlocked {
                        Text("Unlocked")
                    } else if let product = store.product {
                        Text(product.displayPrice)
                    }
                } label: {
                    Label("Plus", systemImage: PlusMark.symbol)
                }
            }
        } header: {
            Text("Support the App")
        } footer: {
            Text(store.isUnlocked
                 ? "Thank you for supporting a student developer."
                 : "A one-off purchase for a few extras, which helps a student developer keep working on the app. Everything else stays free.")
        }
    }
}

