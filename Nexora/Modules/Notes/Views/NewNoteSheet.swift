import SwiftUI

struct NewNoteSheet: View {
    let service: NotesService
    @Binding var isPresented: Bool

    @State private var title = ""
    @State private var bodyText = ""
    @State private var folderID: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("New Note")
                .font(.title3.weight(.semibold))
                .padding(.horizontal, 18)
                .padding(.top, 18)

            Text("The note is created in Apple Notes immediately.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.top, 4)

            Form {
                TextField("Title", text: $title)

                Picker("Folder", selection: $folderID) {
                    Text("Default folder").tag(String?.none)

                    ForEach(service.folders) { folder in
                        Text(folder.displayName).tag(Optional(folder.id))
                    }
                }

                Section("Content") {
                    TextEditor(text: $bodyText)
                        .font(.body)
                        .frame(minHeight: 160)
                        .scrollContentBackground(.hidden)
                }
            }
            .formStyle(.grouped)

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 8)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider()

            HStack {
                Button("Cancel") {
                    isPresented = false
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    create()
                } label: {
                    if service.isSaving {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Text("Create Note")
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(service.isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(18)
        }
        .frame(width: 520, height: 440)
    }

    private func create() {
        Task {
            errorMessage = nil

            let created = await service.createNote(
                title: title,
                body: bodyText,
                folderID: folderID
            )

            if created {
                isPresented = false
            } else {
                errorMessage = service.lastErrorMessage
            }
        }
    }
}
