<img src="docs/img/banner.jpg" width="100%" alt="EchoReaderTAT iOS — родное приложение на Swift: нейросетевой голос читает книгу прямо на iPhone">

<div align="center">

[![Скачать IPA](https://img.shields.io/badge/Скачать_IPA-17A89B?style=for-the-badge&logo=apple&logoColor=white)](https://github.com/KhodzhaevN/EchoReaderTAT-iOS/releases/latest)

![iOS 18+](https://img.shields.io/badge/iOS-18+-2F3191?style=flat-square&logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-SwiftUI-2F3191?style=flat-square&logo=swift&logoColor=white)
![ONNX Runtime](https://img.shields.io/badge/ONNX_Runtime-1.24.2-2F3191?style=flat-square&logo=onnx&logoColor=white)
[![MIT](https://img.shields.io/badge/лицензия-MIT-2F3191?style=flat-square)](LICENSE)

**[Возможности](#возможности)** · **[Установка](#установка)** · **[Как устроено](#как-устроено)** · **[Лицензии](#лицензии)**

</div>

Читалка для изучения английского: книга звучит нейросетевым голосом прямо на iPhone, а любое слово переводится одним нажатием
и попадает в словарик.

> [!TIP]
> **Нужна читалка на каждый день?** Возьмите веб-версию **[EchoReader](https://github.com/KhodzhaevN/EchoReaderTAT-Web)**: она ставится
> с сайта и не требует переустановки. Это приложение пригодится, если важно слушать с выключенным экраном.

## Возможности

| | |
|:--|:--|
| 🔊 **Чтение вслух** | голос Supertonic 3 работает на самом iPhone, без интернета: 10 голосов, скорость 0,7–1,6× |
| 🌙 **Фоновое чтение** | звучит с выключенным экраном, управляется с экрана блокировки и наушников |
| ✨ **Подсветка** | звучащее предложение подсвечено, страница идёт за голосом |
| 👆 **Перевод** | слово — нажатием, предложение — в карточке слова, абзац — долгим нажатием |
| 🔁 **Повтор фразы** | повтор → медленно (×0,75) → выключить |
| 📒 **Словарик** | слова и фразы с примером, поиск, выгрузка в TSV и загрузка обратно |
| 📚 **Книги** | EPUB, FB2, PDF, TXT (UTF-8 и Windows-1251), закладка на месте остановки |

Переводит встроенный переводчик iPhone (iOS 18). Когда языки скачаны, интернет не нужен.

## Установка

Mac и платный аккаунт разработчика не нужны. Понадобятся iPhone с iOS 18 или новее, компьютер с Windows, кабель и бесплатный Apple ID.

1. Скачайте `EchoReaderTAT.ipa` из [последнего релиза](https://github.com/KhodzhaevN/EchoReaderTAT-iOS/releases/latest).
2. Установите на компьютер [Sideloadly](https://sideloadly.io) и iTunes.
3. Подключите iPhone, перетащите `EchoReaderTAT.ipa` в Sideloadly, введите Apple ID и нажмите **Start**.
4. На iPhone: **Настройки → Основные → VPN и управление устройством** → ваш Apple ID → **Доверять**.
5. Включите **Настройки → Конфиденциальность и безопасность → Режим разработчика**. Телефон перезагрузится.
6. Откройте приложение и нажмите «Скачать голос» — один раз, лучше по Wi-Fi.

> [!WARNING]
> С бесплатным Apple ID приложение работает **7 дней**. Потом снова нажмите Start в Sideloadly: книги и словарик сохранятся.
> С платным аккаунтом разработчика срок — год.

## Как устроено

```mermaid
flowchart LR
    B[Книга] --> P[Разбор и подготовка<br>текста]
    P --> D[Длительность]
    D --> E[Кодировщик<br>текста]
    E --> N[Шаги<br>расшумления]
    N --> V[Вокодер]
    V --> A((Звук))
```

Озвучка — перенос официального конвейера Supertonic на Swift. Модели запускает ONNX Runtime на процессоре iPhone.

| Папка | Что внутри |
|:--|:--|
| `App/Core` | ядро на чистом Swift: подготовка текста, Supertonic, разбор книг, словарик |
| `App/iOS` | то, что работает только на iPhone: ONNX Runtime, звук, перевод, экраны SwiftUI |
| `Tests` | тесты ядра, запускаются без Xcode и без iPhone: `bash Tests/run.sh` |
| `project.yml` | описание проекта для XcodeGen |

Собирает приложение GitHub Actions на Mac: тесты ядра → XcodeGen → `xcodebuild` без подписи → `EchoReaderTAT.ipa` в релизе.

<details>
<summary><b>Почему ONNX Runtime берётся из копии репозитория</b></summary>
<br>

Официальный пакет `microsoft/onnxruntime-swift-package-manager` Microsoft закрыла 17.11.2026 на время проверки безопасности.
Пока он недоступен, проект берёт копию
[sackheads/onnxruntime-swift-package-manager](https://github.com/sackheads/onnxruntime-swift-package-manager): это оригинальный коммит
Microsoft `b7fb7f7` (февраль 2026) с изменёнными адресами скачивания. Контрольная сумма бинарника та же, что в манифесте Microsoft,
и Xcode проверяет её при сборке. Когда оригинал вернётся, достаточно поменять адрес в `project.yml`.

</details>

## Другие версии и проекты

- **[EchoReader](https://github.com/KhodzhaevN/EchoReaderTAT-Web)** — веб-версия для iPhone
- **[EchoReaderTAT](https://github.com/KhodzhaevN/EchoReaderTAT)** — версия для Android с чтением по ролям
- **[ContexTAT](https://github.com/KhodzhaevN/ContexTAT)** — перевод слов с экрана в играх и программах для Windows

Словарик переносится между ними таблицей TSV.

## Лицензии

- Код приложения — [MIT](LICENSE)
- Модель и голоса [Supertonic 3](https://huggingface.co/Supertone/supertonic-3) — OpenRAIL-M, скачиваются при первом запуске и в приложение не входят
- ONNX Runtime и ZIPFoundation — MIT
