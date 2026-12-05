import SwiftUI
import Combine

struct NotesView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.colorScheme) private var scheme

    @State private var composing = false
    @State private var deleteTarget: NoteItem?
    @State private var showDeleteConfirm = false

    var body: some View {
        NavigationStack {
            Group {
                if store.notes.isEmpty {
                    EmptyStateView(
                        icon: "text.bubble",
                        title: "还没有碎念",
                        subtitle: "点右上角，记一条此刻的想法。"
                    )
                } else {
                    List {
                        ForEach(groups) { group in
                            Section {
                                ForEach(group.items) { note in
                                    noteRow(note)
                                        .swipeActions {
                                            Button(role: .destructive) {
                                                deleteTarget = note
                                                showDeleteConfirm = true
                                            } label: {
                                                Label("删除", systemImage: "trash")
                                            }
                                        }
                                }
                            } header: {
                                Text(group.title)
                                    .textCase(nil)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Theme.secondary(scheme))
                            }
                        }
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .refreshable { await store.loadNotes() }
                    .overlay {
                        if store.busy { BusyOverlay() }
                    }
                }
            }
            .background(Theme.background(scheme).ignoresSafeArea())
            .navigationTitle("碎念")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        composing = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .disabled(!store.isConfigured)
                }
            }
            .sheet(isPresented: $composing) {
                NoteComposerView()
            }
            .confirmationDialog(
                "删除这条碎念？",
                isPresented: $showDeleteConfirm,
                presenting: deleteTarget
            ) { note in
                Button("删除", role: .destructive) {
                    Task { _ = await store.deleteNote(note) }
                }
                Button("取消", role: .cancel) {}
            } message: { _ in
                Text("会从 notes.yaml 中移除这一条，并触发重新构建。")
            }
            .task {
                if store.isConfigured && store.notes.isEmpty {
                    await store.loadNotes()
                }
            }
            .storeFeedback()
        }
    }

    private struct NoteGroup: Identifiable {
        let id: String
        let title: String
        let items: [NoteItem]
    }

    private var groups: [NoteGroup] {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"

        let display = DateFormatter()
        display.locale = Locale(identifier: "zh_CN")
        display.dateFormat = "yyyy · MM"

        var order: [String] = []
        var buckets: [String: [NoteItem]] = [:]
        for note in store.notes {
            let key: String
            if let date = parse.date(from: note.date) {
                key = display.string(from: date)
            } else {
                key = note.date.isEmpty ? "更早" : note.date
            }
            if buckets[key] == nil {
                buckets[key] = []
                order.append(key)
            }
            buckets[key]?.append(note)
        }
        return order.map { NoteGroup(id: $0, title: $0, items: buckets[$0] ?? []) }
    }

    private func noteRow(_ note: NoteItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(dayLabel(note.date))
                if !note.time.isEmpty {
                    Text(note.time)
                        .opacity(0.7)
                }
            }
            .font(.system(.caption, design: .monospaced))
            .foregroundStyle(Theme.secondary(scheme))
            .frame(width: 46, alignment: .leading)
            .padding(.top, 4)

            VStack(alignment: .leading, spacing: 6) {
                Text(note.text)
                    .font(.system(.body, design: .serif))
                    .foregroundStyle(Theme.text(scheme))
                    .lineSpacing(3)
                HStack(spacing: 8) {
                    if note.lang == "en" {
                        Text("EN")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(Color.accent)
                    }
                    if !note.place.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "location")
                                .font(.system(size: 9))
                            Text(note.place)
                                .font(.caption2)
                        }
                        .foregroundStyle(Theme.secondary(scheme))
                    }
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    private func dayLabel(_ raw: String) -> String {
        let parse = DateFormatter()
        parse.locale = Locale(identifier: "en_US_POSIX")
        parse.dateFormat = "yyyy-MM-dd"
        guard let date = parse.date(from: raw) else { return raw }

        let output = DateFormatter()
        output.dateFormat = "MM.dd"
        return output.string(from: date)
    }
}

struct NoteComposerView: View {
    @EnvironmentObject private var store: BlogStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme

    @State private var text = ""
    @State private var lang = "zh"
    @State private var place = ""
    @State private var autoFilledPlace = false
    @StateObject private var locator = LocationProvider()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextEditor(text: $text)
                        .font(.system(.body, design: .serif))
                        .frame(minHeight: 180)
                } header: {
                    Text("内容 · \(text.count) 字")
                } footer: {
                    Text("新碎念会插到 notes.yaml 最上面，提交后约 1–2 分钟上线。")
                }

                Section {
                    Picker("语言", selection: $lang) {
                        Text("中文").tag("zh")
                        Text("English").tag("en")
                    }
                }

                Section {
                    HStack {
                        TextField("地点（可手动填写）", text: $place)
                            .textInputAutocapitalization(.never)
                        Button {
                            locator.requestLocation()
                        } label: {
                            if locator.isLocating {
                                ProgressView()
                            } else {
                                Image(systemName: "location")
                            }
                        }
                        .buttonStyle(.borderless)
                        .disabled(locator.isLocating)
                    }
                    if !locator.message.isEmpty {
                        Text(locator.message)
                            .font(.caption)
                            .foregroundStyle(Theme.secondary(scheme))
                    }
                } header: {
                    Text("地点")
                } footer: {
                    Text("发布时会自动带上当前时间；地点可自动定位，也可手动修改。")
                }
            }
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(Theme.background(scheme))
            .navigationTitle("新碎念")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发布") {
                        Task {
                            if await store.addNote(text: text, lang: lang, place: place) {
                                dismiss()
                            }
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || store.busy)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("完成") { UIApplication.endEditing() }
                }
            }
            .overlay {
                if store.busy { BusyOverlay() }
            }
            .task {
                locator.requestLocation()
            }
            .onReceive(locator.$place) { value in
                guard !value.isEmpty else { return }
                if place.isEmpty || autoFilledPlace {
                    place = value
                    autoFilledPlace = true
                }
            }
            .storeFeedback()
        }
    }
}
