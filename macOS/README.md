# LIBE NOC for Mac

[Русский](#русский) · [English](#english) · [Скачать 0.1.0 Preview / Download 0.1.0 Preview](https://github.com/kingarchy/libe-noc/releases/tag/macOS-0.1.0-preview) · [Сайт / Website](https://kingarchy.github.io/libe-noc/#mac) · [Windows](https://github.com/kingarchy/libe-noc/releases/latest)

## Русский

**macOS 13+ · Apple Silicon и Intel.** Опубликованная **0.1.0 Preview** показывает трафик и экспортирует CSV. Полная панель с трассировкой и игровыми сеансами разрабатывается в **0.2.0**. Для её проверки [соберите эту версию из исходников](#build).

Распакуйте `LIBE-NOC-macOS-universal.zip` и откройте `LIBE NOC.app`. Сборка имеет локальную подпись ad hoc. Сертификата Developer ID и нотариализации Apple нет, поэтому macOS может заблокировать запуск.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../docs/shots/ru-dark/mac.png">
  <img src="../docs/shots/ru-light/mac.png" width="100%" alt="Компактный монитор трафика на тестовых данных">
</picture>

### Как пользоваться 0.2.0

**При запуске активные пробы выключены.** В компактном режиме SwiftUI выберите интерфейс. Первые значения появятся через два отсчёта. График показывает суммарную скорость приёма и передачи за 1, 5 или 15 минут. **Экспорт CSV** или **⌘S** сохраняет до 15 минут истории. Смена интерфейса очищает график. Выбор интерфейса для счётчиков не меняет системный маршрут проб.

В полной панели WKWebView три действия независимо запускают проверки.

| Действие | Что произойдёт |
| --- | --- |
| Включить **Фоновые пробы** | Проверки ICMP до шлюза и, если указан, вышестоящего шлюза. Раз в 10 секунд приложение проверяет TLS на `1.1.1.1`, `8.8.8.8` и `ya.ru` через порт 443. |
| **Карта сети → Исследовать** | Укажите один разрешённый IP или домен. Приложение выполнит трассировку ICMP. Пропущенный ответ промежуточного узла сам по себе не доказывает потерю трафика. |
| **Мониторинг → Начать сеанс** | Приложение проверяет шлюз по ICMP и `1.1.1.1:443` по TCP. Для указанного вручную IPv4 или обнаруженного игрового узла запускаются ICMP и трассировка. Для автоматического поиска переключитесь в игру. Пока сеанс активен, трассировка повторяется через 90 секунд после завершения предыдущей. |

При задержке нажмите **Отметить лаг**, после матча — **Остановить сеанс**. В разделе **Сеансы** сравните задержку до шлюза и время TCP-подключения за три секунды до и после отметки. Чтобы закончить все проверки, отдельно остановите сеанс, ручную трассировку и фоновые пробы.

### Сравнение с Windows

| Возможность | Windows 0.10.0 | macOS 0.2.0 в разработке |
| --- | --- | --- |
| Панель | WebView2, русский и английский, обе темы | Та же панель в WKWebView и отдельный компактный монитор |
| Маршруты и события | Карта, диагностика, журнал, VPN/TUN | Системная трассировка, таблицы ARP/NDP, предупреждения и журнал. VPN оценивается по маршрутам и именам интерфейсов |
| Игровой узел | ETW отслеживает двусторонний UDP с правами администратора | `lsof` ищет единственный видимый подключённый UDP-узел активного приложения. При нескольких кандидатах укажите IPv4 вручную |
| Скорость UDP, пакеты в секунду и интервалы | Доступны при регистрации трафика ETW | Средняя скорость и частота пакетов доступны, когда `netstat` выдаёт счётчики нужного сокета. Интервалы между пакетами недоступны |
| Отчёты и телеметрия | Отметки, сравнение сеансов, импорт CSV | Отметки, сравнение сеансов и тот же формат входного CSV. Архив Mac хранится в JSONL |

### Данные и конфиденциальность

История хранится в `~/Library/Application Support/LIBE NOC/`. Файл `monitor.json` содержит измерения, маршруты и журнал до 4096 событий. В **Настройках** срок хранения журнала и маршрутов задаётся от 1 до 365 дней, по умолчанию 7. В папке `Recordings/` хранится до 100 сеансов, каждый до 7200 отсчётов и 200 отметок. Перед отправкой отчёта проверьте IP-адреса, имена приложений и заметки. Программа не читает содержимое игровых пакетов или экран.

**RIPEstat выключен по умолчанию.** После включения автоматического ASN/BGP в настройках приложение отправляет подходящие публичные IP по HTTPS в RIPEstat и сохраняет ответы в `origins-v1.json`. Для локальных подписей поместите в ту же папку `asn.tsv` с точным IP, ASN и названием оператора в каждой строке. Разделитель — табуляция. Локальные подписи имеют приоритет.

Игровые RTT, джиттер и потери требуют данных от самой игры. В разделе **Мониторинг → Выбрать CSV** укажите файл, который обновляет совместимый внешний источник. Экспортёр не входит в поставку. Программа принимает строки текущего сеанса не старше минуты. [Формат CSV](#csv).

## English

**macOS 13+ · Apple Silicon and Intel.** The published **0.1.0 Preview** monitors interface traffic and exports CSV. The full dashboard with traceroute and game sessions is in development for **0.2.0**. [Build this version from source](#build) to try it.

Unpack `LIBE-NOC-macOS-universal.zip` and open `LIBE NOC.app`. The app has an ad hoc signature only, without Developer ID or Apple notarization. macOS may block it.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="../docs/shots/en-dark/mac.png">
  <img src="../docs/shots/en-light/mac.png" width="100%" alt="Compact traffic monitor with synthetic data">
</picture>

### Using 0.2.0

**Active probes are off at launch.** In the compact SwiftUI monitor, choose an interface. The first rate appears after two samples. The chart shows aggregate receive and transmit rates over 1, 5 or 15 minutes. **Export CSV** or **⌘S** saves up to 15 minutes of history. Switching interfaces clears the chart. The interface selection affects counters only. Probes follow the system route.

In the full WKWebView dashboard, three controls independently start network checks.

| Action | Network activity |
| --- | --- |
| Enable **Background probes** | ICMP checks to the gateway and optional upstream gateway. Every 10 seconds, the app checks TLS on port 443 at `1.1.1.1`, `8.8.8.8` and `ya.ru`. |
| **Network Explorer → Explore** | Enter one IP or domain you have permission to test. The app runs an ICMP traceroute. An intermediate hop skipping a reply does not establish traffic loss. |
| **Live Monitor → Start session** | The app checks the gateway over ICMP and `1.1.1.1:443` over TCP. It pings and traces the manually entered IPv4 address or detected game host. Switch to your game for automatic detection. While a session is active, tracing repeats 90 seconds after each trace finishes. |

Click **Mark lag** during a slowdown, then **Stop session** after playing. In **Sessions**, compare gateway latency and TCP connection time within three seconds either side of the marker. To end all checks, stop the session, manual trace and background probes separately.

### Windows comparison

| Feature | Windows 0.10.0 | macOS 0.2.0 in development |
| --- | --- | --- |
| Dashboard | WebView2, English and Russian, both themes | Shared dashboard in WKWebView and a separate compact monitor |
| Routes and events | Network Explorer, Network Detective, Blackbox, VPN/TUN | System traceroute, ARP/NDP tables, alerts and event log. VPN detection relies on routes and interface names |
| Game host | ETW observes bidirectional UDP with administrator privileges | `lsof` looks for a single visible connected UDP peer of the foreground app. Enter IPv4 manually if several peers match |
| UDP bitrate, packets per second and packet gaps | Available when ETW captures traffic metadata | Average bitrate and packets per second require matching `netstat` socket counters. Packet gaps are unavailable |
| Reports and telemetry | Markers, session comparison and CSV import | Markers, session comparison and the same CSV input format. Mac archives use JSONL |

### Data and privacy

History lives in `~/Library/Application Support/LIBE NOC/`. The `monitor.json` file contains measurements, paths and up to 4,096 events. **Settings** controls how long to keep events and paths, from 1 to 365 days, with a default of 7. The `Recordings/` folder holds up to 100 sessions, each with up to 7,200 samples and 200 markers. Review IP addresses, app names and notes before sharing reports. The app reads neither game packet payloads nor the screen.

**RIPEstat is off by default.** Enabling automatic ASN/BGP in Settings sends eligible public IPs over HTTPS to RIPEstat and caches results in `origins-v1.json`. For local labels, place `asn.tsv` in the same folder with one exact IP, ASN and operator name per line, separated by tabs. Local labels take priority.

Game RTT, jitter and loss require game telemetry. Under **Live Monitor → Choose CSV**, select a file updated by a compatible external source. No exporter is bundled. The app accepts rows from the current session up to one minute old.

<a id="csv"></a>
### CSV

**Игровая телеметрия · вход / Game telemetry · input**

```csv
unix_ms,game,endpoint,rtt_ms,rx_jitter_ms,tx_jitter_ms,rx_loss_pct,tx_loss_pct,rx_missed_pct,tx_missed_pct
```

**Компактный монитор · экспорт / Compact monitor · export**

```csv
unix_ms,rx_mbps,tx_mbps
```

Пропущенные измерения остаются пустыми. Missing measurements stay blank.

<a id="build"></a>
## Сборка и тесты / Build and test

Xcode 15+ · Swift 5.9+ · macOS. Запустите из корня репозитория. Run from the repository root.

```sh
cd macOS
swift test
bash package.sh
open "dist/LIBE NOC.app"
```

Тесты используют локальные примеры и пассивное чтение системных счётчиков. Внешние узлы не проверяются. Снимки компактного монитора сохраняются в `.build/previews/`. Скрипт проверяет подпись универсальной сборки и создаёт ZIP и контрольную сумму SHA-256 в `dist/`.

Tests use local fixtures and a passive system counter snapshot without probing external hosts. Compact monitor screenshots go to `.build/previews/`. The packaging script verifies the universal app signature and writes the ZIP and SHA-256 checksum under `dist/`.
