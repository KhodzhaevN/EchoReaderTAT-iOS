import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct VocabularyView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var reader: ReadAloud
    @State private var search = ""
    @State private var kind = 0          // 0 — всё, 1 — слова, 2 — фразы
    @State private var share: ShareFile?
    @State private var importing = false

    private var list: [VocabItem] {
        model.vocab.filter { item in
            (kind == 0 || (kind == 1 && item.kind == .word) || (kind == 2 && item.kind == .phrase)) &&
            (search.isEmpty || item.text.localizedCaseInsensitiveContains(search)
                || item.translation.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        NavigationStack {
            List {
                Picker("Вид", selection: $kind) {
                    Text("Всё").tag(0)
                    Text("Слова").tag(1)
                    Text("Фразы").tag(2)
                }
                .pickerStyle(.segmented)
                .listRowBackground(Color.clear)

                if list.isEmpty {
                    Text(model.vocab.isEmpty
                         ? "Пока пусто. В книге нажмите на слово → «В словарик»."
                         : "Ничего не нашлось.")
                        .foregroundStyle(.secondary)
                }
                ForEach(list) { item in
                    VocabRow(item: item)
                        .contentShape(Rectangle())
                        .onTapGesture { reader.say(item.text, lang: guessLanguage(item.text)) }
                }
                .onDelete { model.deleteVocab(at: $0, in: list) }
            }
            .searchable(text: $search, prompt: "Поиск")
            .navigationTitle("Словарик")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button {
                            if let url = model.exportVocabFile() { share = ShareFile(url: url) }
                        } label: { Label("Выгрузить в таблицу (TSV)", systemImage: "square.and.arrow.up") }
                            .disabled(model.vocab.isEmpty)
                        Button { importing = true } label: {
                            Label("Загрузить из таблицы", systemImage: "square.and.arrow.down")
                        }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(item: $share) { ActivityView(items: [$0.url]) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.tsv, .tabSeparatedText, .plainText]) { r in
                if case .success(let url) = r { model.importVocab(url) }
            }
        }
    }

    private func guessLanguage(_ s: String) -> String {
        s.unicodeScalars.contains { (0x0400...0x04FF).contains($0.value) } ? "ru" : "en"
    }
}

struct VocabRow: View {
    let item: VocabItem

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(item.text).font(item.kind == .word ? .headline : .subheadline.weight(.semibold))
                Spacer()
                Image(systemName: "speaker.wave.2").font(.caption).foregroundStyle(.secondary)
            }
            if !item.translation.isEmpty {
                Text(item.translation).foregroundStyle(.teal)
            }
            if !item.context.isEmpty {
                Text(item.context).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 2)
    }
}

struct ShareFile: Identifiable {
    let id = UUID()
    let url: URL
}

/// Системное окно «Поделиться»: сохранить в Файлы, отправить в Telegram, открыть в Anki.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
