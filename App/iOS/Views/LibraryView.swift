import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var downloader: ModelDownloader
    @State private var picking = false

    var body: some View {
        NavigationStack {
            List {
                if downloader.state != .ready {
                    Section { VoiceDownloadCard() }
                }
                if model.books.isEmpty {
                    Section {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Полка пуста").font(.headline)
                            Text("Нажмите «＋», чтобы добавить книгу из «Файлов»: TXT, EPUB, FB2 или PDF. Или в «Файлах» откройте книгу → «Поделиться» → EchoReaderTAT.")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                }
                ForEach(model.books) { book in
                    NavigationLink(value: book.id) { BookRow(book: book) }
                }
                .onDelete { idx in
                    for i in idx { model.delete(model.books[i]) }
                }
            }
            .navigationTitle("Книги")
            .navigationDestination(for: UUID.self) { id in
                if let book = model.books.first(where: { $0.id == id }) {
                    ReaderView(book: book)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    if model.importing {
                        ProgressView()
                    } else {
                        Button { picking = true } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Добавить книгу")
                    }
                }
            }
            .fileImporter(isPresented: $picking, allowedContentTypes: UTType.bookTypes, allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { model.importBooks(urls) }
            }
        }
    }
}

struct BookRow: View {
    let book: BookEntry

    var body: some View {
        HStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 6)
                .fill(LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 40, height: 54)
                .overlay(Text(book.format.rawValue.uppercased()).font(.system(size: 9, weight: .bold)).foregroundStyle(.white))
            VStack(alignment: .leading, spacing: 6) {
                Text(book.title).font(.body.weight(.semibold)).lineLimit(2)
                ProgressView(value: book.progress).tint(.teal)
                Text("\(Int(book.progress * 100))% · \(book.language.uppercased())")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// Карточка «Скачать голос» — пока модели нет.
struct VoiceDownloadCard: View {
    @EnvironmentObject var downloader: ModelDownloader

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch downloader.state {
            case .checking:
                ProgressView()
            case .missing:
                Text("Голос для чтения").font(.headline)
                Text("Нейросетевой голос Supertonic работает прямо на iPhone, без интернета. Его нужно один раз скачать (несколько сотен МБ) — лучше по Wi-Fi.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button("Скачать голос") { downloader.start() }.buttonStyle(.borderedProminent)
            case .downloading:
                Text("Скачиваю голос: файл \(downloader.fileIndex) из \(downloader.fileCount)").font(.headline)
                ProgressView(value: downloader.fileProgress)
                Text("\(downloader.fileName) · всего \(Int(downloader.downloadedMB)) МБ")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Отменить", role: .cancel) { downloader.cancel() }
            case .failed(let why):
                Text("Не получилось скачать голос").font(.headline)
                Text(why).font(.subheadline).foregroundStyle(.secondary)
                Button("Попробовать снова") { downloader.start() }.buttonStyle(.borderedProminent)
            case .ready:
                EmptyView()
            }
        }
        .padding(.vertical, 6)
    }
}
