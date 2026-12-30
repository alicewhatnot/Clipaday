import SwiftUI

/// Credits for artwork made by others, as their licences ask. The app icon uses icons
/// from Flaticon under its free licence, which needs a visible credit with a link.
struct AcknowledgementsView: View {
    private struct Credit: Identifiable {
        let title: String
        let author: String
        let url: URL
        var id: String { title }
    }

    private let credits = [
        Credit(title: "Times square icons", author: "Dave Gandy", url: URL(string: "https://www.flaticon.com/free-icons/times-square")!),
        Credit(title: "Play button icons", author: "NajmunNahar", url: URL(string: "https://www.flaticon.com/free-icons/play-button")!),
        Credit(title: "Circle icons", author: "Magnific", url: URL(string: "https://www.flaticon.com/free-icons/circle")!),
    ]

    var body: some View {
        Form {
            Section {
                ForEach(credits) { credit in
                    Link(destination: credit.url) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(credit.title).foregroundStyle(.primary)
                            Text("Created by \(credit.author) - Flaticon")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } header: {
                Text("App Icon")
            } footer: {
                Text("The app icon is made with icons from Flaticon.")
            }
        }
        .canvasFormBackground()
        .navigationTitle("Acknowledgements")
        .navigationBarTitleDisplayMode(.inline)
    }
}
