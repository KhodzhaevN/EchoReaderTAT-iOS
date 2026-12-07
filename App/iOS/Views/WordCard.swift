import SwiftUI

/// Карточка слова: перевод, озвучка, «В словарик» + предложение, где оно встретилось:
/// перевод предложения, «Читать отсюда», «Повторять фразу», «Сохранить фразу».
struct WordCard: View {
    let selection: WordSelection
    let book: BookEntry
    /// Читать с предложения (номер, повторять ли) — делает экран книги: он знает, какая книга в плеере.
    let onPlay: (Int, Bool) -> Void
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var reader: ReadAloud
    @Environment(\.dismiss) private var dismiss

    @State private var wordTranslation: String?
    @State private var sentenceTranslation: String?
    @State private var error: String?
    @State private var savedWord = false
    @State private var savedPhrase = false

    private var word: String { Chunker.cleanWord(selection.word) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline) {
                    Text(word).font(.system(size: 34, weight: .bold, design: .serif)).textSelection(.enabled)
                    Spacer()
                    Button { reader.say(word, lang: book.language) } label: {
                        Image(systemName: "speaker.wave.2.fill").font(.title2)
                    }
                    .accessibilityLabel("Послушать")
                    Button { reader.say(word, slow: true, lang: book.language) } label: {
                        Image(systemName: "tortoise.fill").font(.title3)
                    }
                    .accessibilityLabel("Медленно")
                }

                Group {
                    if let t = wordTranslation {
                        Text(t).font(.title2).foregroundStyle(.teal).textSelection(.enabled)
                    } else if error == nil {
                        ProgressView()
                    }
                }

                Button {
                    savedWord = true
                    model.addToVocab(VocabItem(kind: .word, text: word, translation: wordTranslation ?? "",
                                               context: selection.sentence,
                                               contextTranslation: sentenceTranslation ?? "", book: book.title))
                } label: {
                    Label(savedWord ? "В словарике" : "В словарик", systemImage: savedWord ? "checkmark" : "plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(savedWord ? .green : .teal)
                .disabled(savedWord)

                Divider()

                Text("ПРЕДЛОЖЕНИЕ").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(highlighted).font(.system(size: 18, design: .serif)).textSelection(.enabled)
                if let t = sentenceTranslation {
                    Text(t).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let e = error {
                    Text(e).font(.footnote).foregroundStyle(.red)
                }

                HStack(spacing: 10) {
                    Button {
                        onPlay(selection.sentenceIndex, false)
                        dismiss()
                    } label: { Label("Читать отсюда", systemImage: "play.fill").frame(maxWidth: .infinity) }
                    Button {
                        onPlay(selection.sentenceIndex, true)
                        dismiss()
                    } label: { Label("Повторять", systemImage: "repeat.1").frame(maxWidth: .infinity) }
                }
                .buttonStyle(.bordered)

                Button {
                    savedPhrase = true
                    model.addToVocab(VocabItem(kind: .phrase, text: selection.sentence,
                                               translation: sentenceTranslation ?? "", book: book.title))
                } label: {
                    Label(savedPhrase ? "Фраза сохранена" : "Сохранить фразу", systemImage: savedPhrase ? "checkmark" : "text.badge.plus")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .disabled(savedPhrase)
            }
            .padding(20)
        }
        .task { await translate() }
        .onAppear { savedWord = model.has(word) }
    }

    private var highlighted: AttributedString {
        var a = AttributedString(selection.sentence)
        if let r = a.range(of: selection.word) {
            a[r].font = .system(size: 18, weight: .bold, design: .serif)
            a[r].foregroundColor = .teal
        }
        return a
    }

    private func translate() async {
        switch await model.translate(word, from: book.language) {
        case .success(let t): wordTranslation = t
        case .failure(let e): error = "Перевод не получился: \(e.localizedDescription)"
        }
        if case .success(let t) = await model.translate(selection.sentence, from: book.language) {
            sentenceTranslation = t
        }
    }
}
