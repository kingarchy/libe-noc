<picture>
  <source media="(prefers-color-scheme: dark)" srcset="banner.svg">
  <img src="banner-light.svg" alt="LIBE NOC — network monitoring for Windows and macOS" width="100%">
</picture>

<p align="center">
  <a href="../README.md">Русский</a> · <strong>English</strong> &nbsp; | &nbsp;
  <strong><a href="https://kingarchy.github.io/libe-noc/">LIBE NOC website</a></strong> ·
  <strong><a href="https://github.com/kingarchy/libe-noc/releases/latest">Windows x64</a></strong> ·
  <strong><a href="https://github.com/kingarchy/libe-noc/releases/tag/macOS-0.2.0-preview">macOS Preview</a></strong> ·
  <a href="architecture.md">Architecture</a>
</p>

**LIBE NOC** shows how network traffic changes on your computer. Both versions support English and Russian, with light and dark themes.

| Windows 0.10.0 · Windows 10/11 x64 | macOS 0.2.0 Preview · macOS 13+ · Apple Silicon and Intel |
| --- | --- |
| <picture><source media="(prefers-color-scheme: dark)" srcset="shots/en-dark/explorer.png"><img src="shots/en-light/explorer.png" width="100%" alt="Windows Network Explorer with test data"></picture> | <picture><source media="(prefers-color-scheme: dark)" srcset="shots/en-dark/mac.png"><img src="shots/en-light/mac.png" width="100%" alt="Mac traffic chart with test data"></picture> |
| Mark a stutter during a match. Afterwards, check whether a route change, a traffic gap or a spike in gateway latency coincided with it. | Trace routes, mark lag spikes and compare sessions. Switch to the compact traffic view for live rates and CSV export. |

**macOS Preview limitations.** Auto-detection requires a single visible connected UDP peer. Packet gaps are unavailable. Game metrics require a telemetry CSV. It has no Developer ID signature or Apple notarization. [Read the Mac guide](../macOS/README.md).

## Windows interface and setup

<p align="center">
  <em>v0.10.0 · Synthetic data</em> &nbsp; · &nbsp;
  <a href="shots/en-dark/explorer.png">Map</a> ·
  <a href="shots/en-dark/node.png">Node</a> ·
  <a href="shots/en-dark/filtered.png">Filter</a> ·
  <a href="shots/en-dark/detective.png">Alerts</a> ·
  <a href="shots/en-dark/blackbox.png">Log</a> ·
  <a href="demo.gif">GIF v0.9.0</a>
</p>

Open [`docs/index.html`](index.html) from the extracted Windows ZIP in a browser to preview the app locally. The project page shows all four combinations of Russian or English with a light or dark theme.

### Start a session

1. On Windows 10 or 11 x64, install .NET Framework 4.8 and Microsoft Edge WebView2 Runtime if needed.
2. Extract the [portable ZIP](https://github.com/kingarchy/libe-noc/releases/latest) into a writable folder. Keep all files together. When upgrading, preserve `data/` and `settings.ini`. The experimental 0.10.0 build is unsigned.
3. Choose how to launch `LIBE-NOC.exe` based on what you want to measure.

| Task | How to start |
| --- | --- |
| Trace a route manually | Open the app with normal permissions. In **Network Explorer**, enter an IP or domain you have permission to probe and click **Explore**. |
| Detect a game endpoint automatically | Right-click the executable and choose **Run as administrator**. In **Live Monitor**, click **Start session**, then switch to your game and join a match. |

Use **RU / EN** and the theme switch in the header to choose your language and light or dark mode. The app saves these choices in `data/appearance.ini`, separately from network settings.

Windows ETW needs sustained two-way UDP traffic from the foreground process. A game menu may generate too little traffic. The detected endpoint may be a relay.

## Explore the evidence

- In **Live Monitor**, click **Mark lag** when the game stutters, then **Stop session** after the match.
- In **Sessions**, select a recording and click **Open session**. For the three seconds before and after each marker, compare peak gateway ICMP and reference TCP latency with the longest gaps in incoming and outgoing UDP traffic. Review P95 and P99 for the full session or compare two sessions.
- **Network Explorer** shows gateways, neighbors and sampled ICMP paths. Drag to pan, scroll to zoom and select a node for history. A line between hops is an inference. Multiple paths can appear in the same trace.
- **Network Detective** flags changes in probe latency, response rates, throughput and network context. **Blackbox** keeps a local timeline of observations and notes.
- **Settings** controls the TTL limit, samples per hop and Blackbox retention. Click **Network** in the header to select adapters and probe targets.

A silent hop can mean ICMP filtering. A public destination answering at TTL=1 may indicate interception. Probe RTT, jitter and failures describe ICMP or TCP probes. They cannot establish game UDP latency or packet loss. Windows observes packet intervals locally, so a gap alone cannot prove loss or show when the server received a packet.

VPN detection depends on Windows routes and visible tunnel adapters. Some proxies may go undetected. Differences in endpoints and load can affect session comparisons. Treat alerts as clues and see the [measurement limits](architecture.md) before drawing conclusions.

## Data and privacy

Records stay in `data/` on your PC. ETW uses socket metadata during sessions you start. LIBE NOC reads no packet payloads, game memory or screen content. No account is required.

For offline labels, put one exact IP, ASN and operator per line in `data/asn.tsv`, separated by tabs. Local labels take precedence. **RIPEstat lookups are off by default.** Enabling them sends eligible public route IPs to RIPEstat over HTTPS.

<details>
<summary><strong>Connect a game telemetry CSV</strong></summary>

In **Live Monitor**, click **Choose CSV** to select a file updated by a compatible external exporter. None is bundled. Samples older than a minute are ignored. Missing game metrics stay empty. Use this column order.

```csv
unix_ms,game,endpoint,rtt_ms,rx_jitter_ms,tx_jitter_ms,rx_loss_pct,tx_loss_pct,rx_missed_pct,tx_missed_pct
```

</details>

<details>
<summary><strong>Build and test locally</strong></summary>

Install the .NET Framework 4.8 Developer Pack and Visual Studio 2022 or a compatible .NET SDK with Windows desktop build tools. From the repository root, run the following in PowerShell.

```powershell
dotnet restore
dotnet build LibeNoc.csproj -c Release
& .\bin\Release\net48\LIBE-NOC.exe --test --offline | Out-Host
```

Keep the WebView2 files beside the executable. Omitting `--offline` enables live probes.

To test the interface, install Node.js, Playwright and Microsoft Edge, then run `node tests/dashboard.cjs` from the repository root. The test simulates WebView2 messaging without contacting external hosts.

The [release workflow](../.github/workflows/release.yml) packages a ZIP and SHA-256 checksum. Manual runs produce artifacts. Matching version tags such as `v0.10.0` also publish a release.

</details>

---

[Changelog](../CHANGELOG.md) · [MIT license](../LICENSE) · Microsoft WebView2 components retain their own license and notices.
