# LIBE NOC

**Windows network observatory for gaming · v0.9.0 · early development**

LIBE NOC is a local Windows tool for tracking connection problems while playing online games. It distinguishes what can be measured by the operating system from statistics provided by the game itself. It is not a game client, VPN or anti-cheat component.

> **ВАЖНО: запускайте LIBE-NOC.exe от имени администратора.**
> Это необходимо для автоматического обнаружения игровых UDP-потоков через Windows ETW. Без повышенных прав доступны общие сетевые измерения, но автоопределение игрового узла не работает.
>
> **Run LIBE-NOC.exe as administrator** to enable automatic game UDP endpoint detection through Windows ETW. Basic probes can run without elevation.

## Network Intelligence · Windows x64

![LIBE NOC demo with synthetic test data](docs/demo.gif)

[Explorer](docs/explorer.png) · [Node details](docs/node.png) · [Route filter](docs/filtered.png) · [Detective](docs/detective.png) · [Blackbox](docs/blackbox.png)

The demo uses test data only. Production builds contain no demo feed. Run a game session or enter a single authorized IP or domain under Network Explorer. Drag to pan, scroll to zoom, click a node for history. Settings controls TTL, samples per hop and Blackbox retention. The native network settings button still selects adapters and probe targets.

Optional offline ownership labels use data/asn.tsv with three tab-separated fields per line (exact IP, ASN, operator). Settings can enable automatic RIPEstat queries for public route IPs. This is off by default. Local labels override cached results. ARP and NDP filters include stale and unreachable entries. The overview shows reachable neighbors. See [architecture and limitations](docs/architecture.md).

## Возможности / Features

- Автоматический поиск активного двустороннего UDP-потока по процессу и показ IP:порт (узел может быть ретранслятором, не конечным сервером).
- RX/TX, PPS, интервалы пакетов, задержка и неудачные сетевые пробы, P95/P99.
- Динамическое обнаружение VPN/TUN, выбранного Windows интерфейса и смены маршрута; отдельные серии измерений при переключении.
- Ограниченная ICMP-трассировка обнаруженного узла с предупреждением о подозрительном синтетическом ответе.
- Графики текущего сеанса и архив: автоматический отчёт, отметки лагов, сравнение двух записей, просмотр сохранённых графиков.
- Опциональный импорт настоящей игровой телеметрии из совместимого CSV; без источника значения не подменяются ICMP.
- Нативное окно Windows с встроенным WebView2, без HTTP-сервера; локальные CSV и журнал событий.

## Запуск / Quick start

1. Use the LIBE-NOC-0.9.0-win-x64.zip or a published version from [Releases](https://github.com/kingarchy/libe-noc/releases). Extract all files into one folder. Alternatively, build from source below.
2. Install Microsoft Edge WebView2 Runtime if it is missing.
3. Right-click LIBE-NOC.exe → **Run as administrator / Запуск от имени администратора**.
4. Start a game session in LIBE NOC and switch to the game. Endpoint detection requires sustained bidirectional UDP activity from the focused process.
5. Mark a lag when it occurs, stop the session when finished, then inspect the report or compare archived records.

## Build from source

Requirements: Windows 10/11 x64, .NET Framework 4.8 Developer Pack, Visual Studio 2022 or a compatible .NET SDK/MSBuild with Windows desktop workload, Microsoft Edge WebView2 Runtime.

```powershell
dotnet restore
dotnet build -c Release
```

Launch `bin/Release/net48/LIBE-NOC.exe` (with the required WebView2 files from its build output) **as administrator**. For a ready-to-run ZIP, see [Releases](https://github.com/kingarchy/libe-noc/releases). The .NET SDK and Developer Pack are needed only for building from source.

## What the measurements mean

- **Probe RTT / jitter / failures** measure ICMP/TCP diagnostic probes; they are not the game's UDP RTT, network jitter or packet loss. ICMP may be blocked or intercepted. A public address answering TTL=1 is suspicious.
- **UDP PPS and intervals** are observed at the local Windows network layer. A gap does not prove that packets were lost, nor does the outbound interval show how packets arrive at a remote server.
- **Game telemetry** is shown only when a compatible source exports it. Current CSV format:
  `unix_ms,game,endpoint,rtt_ms,rx_jitter_ms,tx_jitter_ms,rx_loss_pct,tx_loss_pct,rx_missed_pct,tx_missed_pct`
  No game-specific live exporter is bundled, and the application never reads the HUD, screen, game memory or packet contents.
- VPN/TUN detection is based on Windows routes and identifiable tunnel adapters. A proxy without a visible TUN adapter may not be detected.
- Reports identify observed anomalies and correlations, not definitive root causes. Comparing sessions with different game endpoints or load is not a controlled experiment.

## Privacy and storage

Recorded diagnostics stay on the PC in the local `data/` folder. Settings, logs and CSVs, build artifacts and local test captures are ignored by Git. No account or cloud service is required. Optional RIPEstat lookups transmit eligible IP addresses over HTTPS. ETW uses socket metadata to identify network flows of the foreground application during a user-started session.

## Project status

Experimental, under active development. Feedback on different games, routes and VPN setups is welcome. The portable Windows x64 ZIP is distributed under Releases. No SDK is required for the ZIP; .NET Framework 4.8 Runtime and WebView2 Runtime must be installed.
## Verification and release

Run `bin/Release/net48/LIBE-NOC.exe --test --offline` for local checks or omit `--offline` to include live probes. GitHub Actions builds a portable ZIP and SHA-256 file on manual dispatch or a matching v-prefixed version tag. Download the artifact from Actions. Matching version tags publish the tested package. Manual builds only produce artifacts.

[MIT](LICENSE) applies to project code. Microsoft WebView2 components retain their own license and notices.
