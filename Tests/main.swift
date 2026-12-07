import Foundation

// Тесты ядра: собираются вместе с App/Core/*.swift обычным swiftc (Linux или macOS),
// без iPhone и без Xcode. Запуск: Tests/run.sh

var failures = 0
var passed = 0

func check(_ cond: @autoclosure () -> Bool, _ what: String, file: String = #file, line: Int = #line) {
    if cond() { passed += 1 } else { failures += 1; print("✗ \(what)  (строка \(line))") }
}

func eq<T: Equatable>(_ a: T, _ b: T, _ what: String, line: Int = #line) {
    if a == b { passed += 1 } else { failures += 1; print("✗ \(what): получено \(a), ожидалось \(b)  (строка \(line))") }
}

// MARK: подготовка текста — как в официальном supertonic (Python)

eq(TextPrep.prepare("Hello world", lang: "en"), "<en>Hello world.</en>", "точка в конце")
eq(TextPrep.prepare("Hello , world !", lang: "en"), "<en>Hello, world!</en>", "пробелы перед знаками")
eq(TextPrep.prepare("“Quoted”", lang: "en"), "<en>\"Quoted\"</en>", "типографские кавычки")
eq(TextPrep.prepare("Wait — what?", lang: "en"), "<en>Wait , what?</en>".replacingOccurrences(of: " ,", with: ","), "длинное тире → пауза")
eq(TextPrep.prepare("e.g., this", lang: "en"), "<en>for example, this.</en>", "сокращения")
eq(TextPrep.prepare("Hi 😀 there", lang: "en"), "<en>Hi there.</en>", "эмодзи убираются")
eq(TextPrep.prepare("«Привет»", lang: "ru"), "<ru>\"Привет\"</ru>", "ёлочки")
eq(TextPrep.prepare("Hello", lang: "xx"), "<na>Hello.</na>", "неизвестный язык → na")
eq(TextPrep.prepare("''Quote''", lang: "en"), "<en>'Quote'</en>", "двойные кавычки")
check(TextPrep.prepare("é", lang: "fr").unicodeScalars.count == "<fr>e\u{301}.</fr>".unicodeScalars.count, "NFKD раскладывает é")
let indexer = Array(repeating: -1, count: 70) + [5, 6, 7]   // 70 = 'F', 71 = 'G', 72 = 'H'
eq(TextPrep.ids("FGH", indexer: indexer), [5, 6, 7], "номера символов")
eq(TextPrep.ids("A\u{1F600}", indexer: indexer), [0, 0], "неизвестные → 0")
check(!TextPrep.isSpeakable("— … !"), "одни знаки не произносятся")
check(TextPrep.isSpeakable("1984"), "цифры произносятся")

// MARK: предложения и фрагменты

eq(Chunker.sentences("Mr. Smith went home. He slept! Did he? Yes…"),
   ["Mr. Smith went home.", "He slept!", "Did he?", "Yes…"], "предложения и сокращения")
eq(Chunker.sentences("J. K. Rowling wrote it. Then \"Stop!\" he said."),
   ["J. K. Rowling wrote it.", "Then \"Stop!\" he said."], "инициалы и кавычки")
eq(Chunker.sentences("Он ушёл, т.е. исчез. Конец"), ["Он ушёл, т.е. исчез.", "Конец"], "русские сокращения")
eq(Chunker.sentences("No end punctuation"), ["No end punctuation"], "без точки")
eq(Chunker.paragraphs("A\r\n\r\nB\n  C  \n"), ["A", "B", "C"], "абзацы")
let long = (1...60).map { "word\($0)" }.joined(separator: " ") + ", and " + (1...40).map { "more\($0)" }.joined(separator: " ") + "."
let parts = Chunker.chunks(long, maxLength: 300)
check(parts.count >= 2 && parts.allSatisfy { $0.count <= 300 }, "длинное предложение режется до 300 (\(parts.map { $0.count }))")
eq(parts.joined(separator: " ").split(separator: " ").count, long.split(separator: " ").count, "при разрезании слова не теряются")
eq(Chunker.chunks("One. Two. Three.", maxLength: 300), ["One. Two. Three."], "короткие склеиваются")
eq(Chunker.words("Don't stop—well-known “castle”, 42!").map { $0.word }, ["Don't", "stop", "well-known", "castle", "42"], "слова")
eq(Chunker.cleanWord("“Castle’s,”"), "Castle’s", "очистка слова")

// MARK: конвейер Supertonic с поддельными моделями — проверяем формы и порядок шагов

final class FakeModel: TensorModel {
    let name: String
    var calls: [[String: Tensor]] = []
    let body: ([String: Tensor]) -> [Tensor]
    init(_ name: String, _ body: @escaping ([String: Tensor]) -> [Tensor]) { self.name = name; self.body = body }
    func run(_ inputs: [String: Tensor]) throws -> [Tensor] { calls.append(inputs); return body(inputs) }
}

let cfg = try! TTSConfig.parse(Data(#"{"ae":{"sample_rate":44100,"base_chunk_size":512},"ttl":{"chunk_compress_factor":6,"latent_dim":24}}"#.utf8))
eq(cfg, TTSConfig(sampleRate: 44100, baseChunkSize: 512, chunkCompressFactor: 6, latentDim: 24), "tts.json")

let style = try! VoiceStyle.parse(Data("""
{"style_ttl":{"dims":[1,2,3],"data":[[[1,2,3],[4,5,6]]],"type":"float32"},"style_dp":{"dims":[1,2,2],"data":[0.1,0.2,0.3,0.4]}}
""".utf8))
eq(style.ttl.shape, [1, 2, 3], "голос: форма ttl")
eq(style.dp.floats, [0.1, 0.2, 0.3, 0.4], "голос: плоский список dp")
check((try? VoiceStyle.parse(Data(#"{"style_ttl":{"dims":[1,2],"data":[1]},"style_dp":{"dims":[1],"data":[1]}}"#.utf8))) == nil, "голос: неверная форма — ошибка")

let fullIndexer = Array(0..<256)
let dp = FakeModel("dp") { _ in [Tensor.float([1], [1.0])] }   // 1 секунда
let enc = FakeModel("enc") { i in [Tensor.float([1, 4, i["text_ids"]!.shape[1]], Array(repeating: 0.5, count: 4 * i["text_ids"]!.shape[1]))] }
let est = FakeModel("est") { i in
    var x = i["noisy_latent"]!; x.floats = x.floats.map { $0 * 0.5 }; return [x]
}
let voc = FakeModel("voc") { i in
    let t = i["latent"]!.shape[2]; return [Tensor.float([1, t * 3072], Array(repeating: 0.1, count: t * 3072))]
}
let core = SupertonicCore(config: cfg, indexer: fullIndexer, duration: dp, textEncoder: enc, vectorEstimator: est, vocoder: voc)
var rng = NormalRandom(seed: 42)
let wav = try! core.synthesizeChunk("Hi.", lang: "en", style: style, steps: 5, speed: 1.0, rng: &rng)
let tokens = "<en>Hi.</en>".unicodeScalars.count
eq(dp.calls.first?["text_ids"]?.shape, [1, tokens], "text_ids [1, L]")
eq(dp.calls.first?["text_mask"]?.shape, [1, 1, tokens], "text_mask [1,1,L]")
check(dp.calls.first?["text_ids"]?.isInt == true, "text_ids — int64")
eq(est.calls.count, 5, "5 шагов расшумления")
eq(est.calls.map { $0["current_step"]!.floats[0] }, [0, 1, 2, 3, 4], "номера шагов")
check(est.calls.allSatisfy { $0["total_step"]!.floats == [5] }, "total_step = 5")
let latentLen = (44100 + 3072 - 1) / 3072
eq(est.calls.first?["noisy_latent"]?.shape, [1, 144, latentLen], "латент [1, 24·6, ⌈1 c / 3072⌉]")
eq(est.calls.first?["latent_mask"]?.shape, [1, 1, latentLen], "маска латента")
check(Set(est.calls.first!.keys) == ["noisy_latent", "text_emb", "style_ttl", "text_mask", "latent_mask", "current_step", "total_step"], "входы vector_estimator")
eq(wav.count, 44100, "звук обрезан по длительности (1 с)")
let noise = est.calls.first!["noisy_latent"]!.floats
let mean = noise.reduce(0, +) / Float(noise.count)
let sd = (noise.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(noise.count)).squareRoot()
check(abs(mean) < 0.1 && abs(sd - 1) < 0.1, "шум ~ N(0,1): среднее \(mean), σ \(sd)")
_ = try! core.synthesizeChunk("Hi.", lang: "en", style: style, steps: 2, speed: 2.0, rng: &rng)
eq(est.calls.last?["noisy_latent"]?.shape[2], (22050 + 3071) / 3072, "скорость 2× — вдвое короче")

var stop = false
var cancelledOK = false
do { _ = try core.synthesizeChunk("Hi.", lang: "en", style: style, steps: 5, speed: 1, rng: &rng, cancelled: { stop }) ; stop = true
     _ = try core.synthesizeChunk("Hi.", lang: "en", style: style, steps: 5, speed: 1, rng: &rng, cancelled: { stop })
} catch EngineError.cancelled { cancelledOK = true } catch {}
check(cancelledOK, "отмена между шагами")

let two = try! core.synthesize("One sentence here. " + String(repeating: "x", count: 10) + " — . " , lang: "en", style: style, steps: 1, speed: 1, rng: &rng)
check(two.count >= 44100, "синтез предложения склеивает фрагменты")

// MARK: книги

eq(BookParsers.decode(Data([0xEF, 0xBB, 0xBF] + Array("Hi".utf8))), "Hi", "BOM")
let cp1251 = Data([0xCF, 0xF0, 0xE8, 0xE2, 0xE5, 0xF2])   // «Привет» в 1251
eq(BookParsers.decode(cp1251), "Привет", "Windows-1251")
eq(BookParsers.decodeEntities("A &amp; B &#8212; &#x41; &laquo;x&raquo;"), "A & B — A «x»", "HTML-сущности")
eq(BookParsers.htmlParagraphs("<html><head><title>T</title></head><body><h1>Chapter 1</h1><p>First <i>line</i>.</p><p>Second&nbsp;line<br/>third</p><script>x()</script></body></html>"),
   ["Chapter 1", "First line.", "Second line", "third"], "XHTML → абзацы")

let fb2 = """
<?xml version="1.0" encoding="utf-8"?>
<FictionBook><description><title-info><book-title>Тест &amp; книга</book-title></title-info></description>
<body><title><p>Глава 1</p></title><section><p>Первый абзац.</p><empty-line/><p>Второй.</p></section></body>
<body name="notes"><p>Примечание</p></body><binary>AAAA</binary></FictionBook>
"""
let f = BookParsers.fb2(Data(fb2.utf8))
eq(f.title, "Тест & книга", "FB2: название")
eq(f.paragraphs, ["Глава 1", "Первый абзац.", "Второй."], "FB2: текст без примечаний")
var fb1251 = Data("<?xml version=\"1.0\" encoding=\"windows-1251\"?><FictionBook><body><p>".utf8)
fb1251.append(cp1251); fb1251.append(Data("</p></body></FictionBook>".utf8))
eq(BookParsers.fb2(fb1251).paragraphs, ["Привет"], "FB2 в 1251")

let epubFiles: [String: String] = [
    "META-INF/container.xml": #"<container><rootfiles><rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>"#,
    "OEBPS/content.opf": """
    <package><metadata><dc:title>My Book</dc:title></metadata><manifest>
    <item id="c2" href="text/ch%202.xhtml" media-type="application/xhtml+xml"/>
    <item href="text/ch1.xhtml" id="c1" media-type="application/xhtml+xml"/>
    <item id="css" href="style.css"/></manifest>
    <spine><itemref idref="c1"/><itemref idref="c2"/></spine></package>
    """,
    "OEBPS/text/ch1.xhtml": "<html><body><p>One.</p></body></html>",
    "OEBPS/text/ch 2.xhtml": "<html><body><p>Two.</p><p>Three.</p></body></html>",
]
let e = try! BookParsers.epub { epubFiles[$0].map { Data($0.utf8) } }
eq(e.title, "My Book", "EPUB: название")
eq(e.paragraphs, ["One.", "Two.", "Three."], "EPUB: главы по порядку spine")
eq(BookParsers.normalize("OEBPS/text/../images/./x.png"), "OEBPS/images/x.png", "пути в EPUB")
check((try? BookParsers.epub { _ in nil }) == nil, "EPUB без container.xml — ошибка")

let book = try! BookParsers.build(title: "T", language: "en", paragraphs: ["Hello there. Bye.", "—", "Next."])
eq(book.paragraphs, [["Hello there.", "Bye."], ["Next."]], "книга: абзацы → предложения")
eq(book.sentenceCount, 3, "число предложений")
eq(book.flat().map { $0.paragraph }, [0, 0, 1], "плоский список")
check((try? BookParsers.build(title: "T", language: "en", paragraphs: ["…"])) == nil, "пустая книга — ошибка")
eq(BookFormat.from(fileName: "a.EPUB"), .epub, "формат по расширению")

// MARK: словарик

var vocab: [VocabItem] = []
check(Vocabulary.add(VocabItem(kind: .word, text: "castle", translation: "замок", context: "A castle.", book: "B"), to: &vocab), "добавление")
check(!Vocabulary.add(VocabItem(kind: .word, text: "Castle", translation: "крепость"), to: &vocab), "дубль не добавляется")
eq(vocab.count, 1, "одна запись")
eq(vocab[0].translation, "крепость", "перевод обновлён")
eq(vocab[0].context, "A castle.", "пример сохранён")
_ = Vocabulary.add(VocabItem(kind: .phrase, text: "at\tonce", translation: "сразу\n"), to: &vocab)
let tsv = Vocabulary.tsv(vocab)
eq(tsv.components(separatedBy: "\n").first?.components(separatedBy: "\t").count, 9, "TSV: 9 колонок")
check(!tsv.contains("at\tonce"), "табы внутри текста убраны")
let back = Vocabulary.parseTSV("слово\tперевод\n" + tsv)
eq(back.map { $0.text }, ["at once", "castle"], "TSV обратно")
eq(back.map { $0.kind }, [.phrase, .word], "вид записи")

let dir = FileManager.default.temporaryDirectory.appendingPathComponent("echo-tests-\(UUID())")
let store = JSONStore<[VocabItem]>(url: dir.appendingPathComponent("v.json"))
eq(store.load(default: []).count, 0, "пустое хранилище")
try! store.save(vocab)
eq(store.load(default: []), vocab, "хранилище: сохранить/загрузить")

// MARK: файлы модели

eq(ModelFiles.all.count, 16, "6 файлов модели + 10 голосов")
eq(ModelFiles.url(host: ModelFiles.hosts[0], path: "onnx/tts.json").absoluteString,
   "https://huggingface.co/Supertone/supertonic-3/resolve/724fb5abbf5502583fb520898d45929e62f02c0b/onnx/tts.json", "адрес файла")
eq(ModelFiles.missing(in: dir).count, 16, "всё отсутствует")

print("\(passed) проверок прошло, \(failures) не прошло")
exit(failures == 0 ? 0 : 1)
