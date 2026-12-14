import SwiftUI

struct SidebarView: View {
    @Binding var selection: AppSection?
    let environment: AppEnvironment

    var body: some View {
        List(selection: $selection) {
            Label(AppSection.overview.title, systemImage: AppSection.overview.systemImage)
                .tag(AppSection.overview)

            ForEach(NavigationGroup.allCases) { group in
                let sections = group.sections.filter { environment.isSectionEnabled($0) }

                if !sections.isEmpty {
                    Section(group.title) {
                        ForEach(sections) { section in
                            Label(section.title, systemImage: section.systemImage)
                                .tag(section)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .navigationSplitViewColumnWidth(min: 200, ideal: 224, max: 280)
        .navigationTitle("NEXORA")
    }
}
