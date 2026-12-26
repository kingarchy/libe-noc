# LIBE NOC for Mac · 0.1.0 Preview

[Скачать для macOS / Download for macOS](https://github.com/kingarchy/libe-noc/releases/tag/macOS-0.1.0-preview) · [Сайт / Website](https://kingarchy.github.io/libe-noc/#mac) · [Windows](https://github.com/kingarchy/libe-noc/releases/latest)

## Русский

Приложение для **macOS 13 и новее** показывает общую скорость приёма и передачи данных на одном сетевом интерфейсе. В одном архиве есть сборки для Apple Silicon и Intel.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../docs/shots/ru-dark/mac.png">
  <img src="../docs/shots/ru-light/mac.png" width="100%" alt="Мониторинг выбранного интерфейса в LIBE NOC на тестовых данных">
</picture>

1. Скачайте `LIBE-NOC-macOS-universal.zip`, распакуйте и откройте `LIBE NOC.app`. Сборка не прошла нотариализацию Apple и не подписана сертификатом Developer ID. macOS может заблокировать запуск. Ниже есть команды для самостоятельной сборки в Xcode.
2. Выберите интерфейс по имени. Первым в списке может быть `en0`, даже если трафик идёт через другой интерфейс. Первое показание появится после двух отсчётов.
3. Выберите интервал графика 1, 5 или 15 минут. Для обеих линий используется одна шкала в Мбит/с. Пиковые значения соответствуют выбранному интервалу.
4. Нажмите **Экспорт CSV** или **⌘S**, чтобы сохранить все накопленные отсчёты за последние 15 минут. Смена интерфейса очищает график, поэтому экспортируйте нужные данные заранее.

**Что измеряется.** Программа раз в секунду читает системные счётчики интерфейса, без активных проб и чтения пакетов. Она не выделяет трафик конкретной игры, не измеряет задержку или потерю пакетов и не строит маршруты. При разрыве соединения, сбросе счётчика, длительном перерыве или выходе из паузы на графике появляются пропуски. Короткие интервалы могут давать приблизительную оценку скорости.

Язык, тема и выбранный вручную интерфейс сохраняются в настройках приложения. История остаётся в памяти до экспорта. CSV содержит только время и скорости приёма и передачи.

## English

**macOS 13 or later** is required. The universal ZIP supports Apple Silicon and Intel. Unpack it and open `LIBE NOC.app`. The app has an ad hoc signature only, without Developer ID or Apple notarization. macOS may block it. You can also build from source with Xcode.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../docs/shots/en-dark/mac.png">
  <img src="../docs/shots/en-light/mac.png" width="100%" alt="LIBE NOC for Mac showing synthetic download and upload rates">
</picture>

Choose an interface by name. The first entry may be `en0` even if your traffic uses another interface. The first rate appears after two samples. Choose a 1, 5 or 15 minute window to compare receive and transmit rates and their peaks on the same Mbps scale. **Export CSV** or **⌘S** saves the entire buffer, up to 15 minutes. Export before switching interfaces, which clears the graph.

The app reads aggregate interface counters once a second. It sends no probes, reads no packet payloads and cannot isolate a game's traffic, measure latency or loss, or trace a route. Sampling gaps, disconnects, counter resets and pauses leave missing values. Short intervals are approximate. Language, theme and the manually selected interface are saved locally. Samples stay in memory until you export them.

## Сборка и тесты / Build and test

Xcode 15+ · Swift 5.9+ · macOS. Run from the repository root.

```sh
cd macOS
swift test
bash package.sh
open "dist/LIBE NOC.app"
```

The tests use synthetic samples and one passive system snapshot. Dashboard tests render both languages and themes under `.build/previews/`. The packaging script builds both CPU architectures, checks the ad hoc signature and writes the ZIP and SHA-256 checksum under `dist/`.

The CSV header matches the Windows traffic file. Missing rates are blank.

```csv
unix_ms,rx_mbps,tx_mbps
```
