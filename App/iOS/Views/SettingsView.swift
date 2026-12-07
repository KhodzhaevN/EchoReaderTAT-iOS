import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var reader: ReadAloud
    @EnvironmentObject var downloader: ModelDownloader

    @AppStorage("voice") private var voice = ModelFiles.defaultVoice
    @AppStorage("speed") private var speed = 1.0
    @AppStorage("steps") private var steps = 8
    @AppStorage("targetLanguage") private var targetLanguage = "ru"
    @AppStorage("fontSize") private var fontSize = 19.0
    @State private var modelSize: Int64 = 0
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Голос") {
                    Picker("Голос", selection: $voice) {
                        ForEach(ModelFiles.voices) { Text($0.title).tag($0.id) }
                    }
                    Button {
                        reader.say("Hello! This is how I will read your books.", lang: "en")
                    } label: { Label("Прослушать", systemImage: "speaker.wave.2") }
                        .disabled(downloader.state != .ready)
                    VStack(alignment: .leading) {
                        Text("Скорость: \(String(format: "%.2f", speed))×")
                        Slider(value: $speed, in: 0.7...1.6, step: 0.05)
                    }
                    Picker("Качество", selection: $steps) {
                        Text("Быстро").tag(5)
                        Text("Обычное").tag(8)
                        Text("Лучшее").tag(12)
                    }
                }

                Section {
                    Picker("Переводить на", selection: $targetLanguage) {
                        ForEach(TargetLanguages.all, id: \.code) { Text($0.name).tag($0.code) }
                    }
                } header: {
                    Text("Перевод")
                } footer: {
                    Text("Переводит встроенный переводчик iPhone. При первом переводе он попросит скачать языки — дальше перевод работает без интернета.")
                }

                Section("Текст") {
                    VStack(alignment: .leading) {
                        Text("Размер шрифта: \(Int(fontSize))")
                        Slider(value: $fontSize, in: 14...30, step: 1)
                    }
                }

                Section {
                    switch downloader.state {
                    case .ready:
                        LabeledContent("Голосовая модель", value: "скачана · \(ByteCountFormatter.string(fromByteCount: modelSize, countStyle: .file))")
                        Button("Удалить модель", role: .destructive) { confirmDelete = true }
                    default:
                        VoiceDownloadCard()
                    }
                } header: {
                    Text("Модель Supertonic 3")
                } footer: {
                    Text("Модель Supertonic 3 от Supertone (лицензия OpenRAIL-M) работает прямо на iPhone, без интернета.")
                }

                Section("О приложении") {
                    LabeledContent("Версия", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                    LabeledContent("Книг на полке", value: "\(model.books.count)")
                    LabeledContent("Слов в словарике", value: "\(model.vocab.count)")
                    Text("EchoReaderTAT — читалка для изучения английского: книга звучит нейросетевым голосом, а любое слово переводится одним нажатием.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Настройки")
            .onAppear { modelSize = ModelDownloader.sizeOnDisk() }
            .onChange(of: downloader.state) { _, _ in modelSize = ModelDownloader.sizeOnDisk() }
            .confirmationDialog("Удалить голосовую модель? Чтобы читать вслух, её придётся скачать заново.",
                                isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Удалить", role: .destructive) {
                    reader.stop()
                    Task { await downloader.deleteModels() }
                }
            }
        }
    }
}
