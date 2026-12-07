import SwiftUI
import UniformTypeIdentifiers

@main
struct EchoReaderApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.reader)
                .environmentObject(model.downloader)
                .environmentObject(model.translator)
                .onOpenURL { url in model.importBooks([url]) }   // «Открыть в EchoReaderTAT» из Файлов
        }
    }
}

struct RootView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var translator: Translator
    @EnvironmentObject var reader: ReadAloud

    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("Книги", systemImage: "books.vertical") }
            VocabularyView()
                .tabItem { Label("Словарик", systemImage: "character.book.closed") }
            SettingsView()
                .tabItem { Label("Настройки", systemImage: "gearshape") }
        }
        .translationHost(translator)
        .background(
            // второе окно сообщений — на отдельном виде, чтобы не спорить с первым
            Color.clear.alert("Озвучка", isPresented: Binding(get: { reader.errorText != nil },
                                                             set: { if !$0 { reader.errorText = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(reader.errorText ?? "")
            }
        )
        .alert("EchoReaderTAT", isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.message ?? "")
        }
    }
}

extension UTType {
    static var fb2: UTType { UTType(filenameExtension: "fb2") ?? .xml }
    static var bookTypes: [UTType] { [.plainText, .pdf, .fb2, .epub] }
    static var tsv: UTType { UTType(filenameExtension: "tsv") ?? .tabSeparatedText }
}
