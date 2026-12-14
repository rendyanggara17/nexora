import SwiftUI

struct ModulePlaceholderView: View {
    let section: AppSection

    var body: some View {
        ContentUnavailableView {
            Label(section.title, systemImage: section.systemImage)
        } description: {
            VStack(spacing: 6) {
                Text(section.summary)

                if let phase = section.plannedPhase {
                    Text("Planned for Phase \(phase).")
                        .font(.callout.weight(.medium))
                }
            }
        }
        .navigationTitle(section.title)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
