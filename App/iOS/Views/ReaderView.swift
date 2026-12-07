import SwiftUI

/// Нажатое слово (открывает карточку слова).
struct WordSelection: Identifiable {
    let id = UUID()
    let word: String
    let sentence: String
    let sentenceIndex: Int
}

struct ReaderView: View {
    let book: BookEntry
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var reader: ReadAloud
    @AppStorage("fontSize") private var fontSize = 19.0

    @State private var text: BookText?
    @State private var sentences: [String] = []
    @State private var firstOfParagraph: [Int] = []
    @State private var paragraphOfSentence: [Int] = []
    @State private var loadError: String?
    @State private var selection: WordSelection?
    @State private var translations: [Int: String] = [:]
    @State private var translating: Set<Int> = []
    @State private var didScroll = false

    private var active: Bool { reader.bookID == book.id }

    var body: some View {
        Group {
            if let text = text {
                content(text)
            } else if let loadError = loadError {
                ContentUnavailableView("Книга не открылась", systemImage: "exclamationmark.triangle",
                                       description: Text(loadError))
            } else {
                ProgressView("Открываю книгу…")
            }
        }
        .navigationTitle(book.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .sheet(item: $selection) { sel in
            WordCard(selection: sel, book: book) { index, loop in
                reader.repeatMode = loop ? .loop : .off
                play(index)
            }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
    }

    private func content(_ text: BookText) -> some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: fontSize * 0.8) {
                    ForEach(text.paragraphs.indices, id: \.self) { p in
                        VStack(alignment: .leading, spacing: 6) {
                            ParagraphText(sentences: text.paragraphs[p], first: firstOfParagraph[p],
                                          current: active ? reader.current : nil, fontSize: fontSize)
                            if translating.contains(p) {
                                ProgressView().controlSize(.small)
                            } else if let tr = translations[p] {
                                Text(tr)
                                    .font(.system(size: fontSize * 0.82))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 10)
                                    .overlay(alignment: .leading) { Rectangle().fill(.teal).frame(width: 2) }
                                    .textSelection(.enabled)
                                    .onTapGesture { translations[p] = nil }
                            }
                        }
                        .id(p)
                        .contextMenu {
                            Button { play(firstOfParagraph[p]) } label: { Label("Читать с этого абзаца", systemImage: "play") }
                            Button { translateParagraph(p) } label: { Label("Перевести абзац", systemImage: "character.bubble") }
                            Button { UIPasteboard.general.string = text.paragraphs[p].joined(separator: " ") } label: {
                                Label("Скопировать", systemImage: "doc.on.doc")
                            }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 16)
            }
            .environment(\.openURL, OpenURLAction { url in
                openLink(url)
                return .handled
            })
            .onChange(of: reader.current) { _, new in
                guard active, let i = new, i < paragraphOfSentence.count else { return }
                withAnimation(.easeInOut(duration: 0.3)) { proxy.scrollTo(paragraphOfSentence[i], anchor: .center) }
            }
            .onAppear {
                guard !didScroll, let i = reader.current, active, i < paragraphOfSentence.count else { return }
                didScroll = true
                proxy.scrollTo(paragraphOfSentence[i], anchor: .top)
            }
            .safeAreaInset(edge: .bottom) {
                PlayerBar(total: sentences.count, active: active) { play(reader.current ?? book.position) }
            }
        }
    }

    // MARK: действия

    private func load() async {
        guard text == nil else { return }
        let b = book
        do {
            let t = try await Task.detached(priority: .userInitiated) { try BookImporter.load(b) }.value
            var first: [Int] = []
            var paraOf: [Int] = []
            var flat: [String] = []
            for (p, ss) in t.paragraphs.enumerated() {
                first.append(flat.count)
                for s in ss { flat.append(s); paraOf.append(p) }
            }
            firstOfParagraph = first
            paragraphOfSentence = paraOf
            sentences = flat
            text = t
            model.opened(book)
            if !reader.isPlaying || reader.bookID == book.id {
                reader.load(book: book.id, title: t.title, sentences: flat, language: t.language, position: book.position)
                bindPosition()
            }
        } catch {
            loadError = error.localizedDescription
        }
    }

    private func play(_ index: Int) {
        guard model.downloader.state == .ready else {
            model.message = "Сначала скачайте голос: вкладка «Книги» → «Скачать голос»."
            return
        }
        if !active, let t = text {
            reader.load(book: book.id, title: t.title, sentences: sentences, language: t.language, position: index)
            bindPosition()
        }
        reader.play(from: index)
    }

    /// Закладка: плеер сообщает номер предложения — сохраняем в книгу.
    private func bindPosition() {
        let id = book.id
        weak var appModel = model
        reader.onPosition = { i in
            guard let m = appModel, let b = m.books.first(where: { $0.id == id }) else { return }
            m.setPosition(b, i)
        }
    }

    private func openLink(_ url: URL) {
        guard url.scheme == "echo", let c = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let s = c.queryItems?.first(where: { $0.name == "s" })?.value.flatMap(Int.init),
              let w = c.queryItems?.first(where: { $0.name == "w" })?.value.flatMap(Int.init),
              s < sentences.count else { return }
        let words = Chunker.words(sentences[s])
        guard w < words.count else { return }
        selection = WordSelection(word: words[w].word, sentence: sentences[s], sentenceIndex: s)
    }

    private func translateParagraph(_ p: Int) {
        guard let t = text else { return }
        translating.insert(p)
        Task {
            let r = await model.translate(t.paragraphs[p].joined(separator: " "), from: t.language)
            translating.remove(p)
            switch r {
            case .success(let s): translations[p] = s
            case .failure(let e): model.message = "Перевод не получился: \(e.localizedDescription)"
            }
        }
    }
}

/// Абзац: каждое слово — ссылка (нажатие открывает карточку), текущее предложение подсвечено.
struct ParagraphText: View {
    let sentences: [String]
    let first: Int
    let current: Int?
    let fontSize: Double

    var body: some View {
        Text(attributed)
            .font(.system(size: fontSize, design: .serif))
            .lineSpacing(fontSize * 0.3)
            .tint(.primary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var attributed: AttributedString {
        var out = AttributedString()
        for (k, s) in sentences.enumerated() {
            let index = first + k
            var part = AttributedString()
            var cursor = s.startIndex
            for (w, item) in Chunker.words(s).enumerated() {
                if cursor < item.range.lowerBound { part += AttributedString(String(s[cursor..<item.range.lowerBound])) }
                var word = AttributedString(item.word)
                word.link = URL(string: "echo://w?s=\(index)&w=\(w)")
                part += word
                cursor = item.range.upperBound
            }
            if cursor < s.endIndex { part += AttributedString(String(s[cursor...])) }
            if index == current {
                part.backgroundColor = Color.teal.opacity(0.22)
            }
            out += part
            if k < sentences.count - 1 { out += AttributedString(" ") }
        }
        return out
    }
}

/// Панель плеера внизу экрана книги.
struct PlayerBar: View {
    let total: Int
    let active: Bool
    let onPlay: () -> Void
    @EnvironmentObject var reader: ReadAloud
    @AppStorage("speed") private var speed = 1.0

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 22) {
                Button { reader.cycleRepeat() } label: {
                    Image(systemName: repeatIcon)
                        .foregroundStyle(reader.repeatMode == .off ? Color.secondary : Color.teal)
                }
                .accessibilityLabel("Повтор фразы")
                Button { if active { reader.previous() } } label: { Image(systemName: "backward.fill") }
                Button {
                    if active && reader.isPlaying { reader.stop() } else { onPlay() }
                } label: {
                    ZStack {
                        Circle().fill(.teal).frame(width: 54, height: 54)
                        if active && reader.isPreparing {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: active && reader.isPlaying ? "pause.fill" : "play.fill")
                                .font(.title2).foregroundStyle(.white)
                        }
                    }
                }
                Button { if active { reader.next() } } label: { Image(systemName: "forward.fill") }
                Menu {
                    ForEach([0.8, 0.9, 1.0, 1.1, 1.25, 1.5], id: \.self) { v in
                        Button { speed = v } label: {
                            if abs(v - speed) < 0.01 { Label(speedText(v), systemImage: "checkmark") } else { Text(speedText(v)) }
                        }
                    }
                } label: {
                    Text(speedText(speed)).font(.subheadline.monospacedDigit().weight(.semibold))
                }
            }
            .font(.title3)
            .foregroundStyle(.primary)
            Text(status).font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity)
        .background(.bar)
    }

    private var repeatIcon: String {
        switch reader.repeatMode {
        case .off: return "repeat"
        case .loop: return "repeat.1"
        case .slow: return "tortoise.fill"
        }
    }

    private var status: String {
        let pos = active ? (reader.current ?? 0) + 1 : 0
        var s = active ? "\(pos) из \(total)" : "\(total) предложений"
        switch reader.repeatMode {
        case .loop: s += " · повтор фразы"
        case .slow: s += " · медленный повтор"
        case .off: break
        }
        return s
    }

    private func speedText(_ v: Double) -> String {
        String(format: "%g×", v)
    }
}
