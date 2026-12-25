# 0.10.0 — Русский и английский · Light and dark themes

**Windows 10/11 x64** · .NET Framework 4.8 · Microsoft Edge WebView2 Runtime

Скачайте `LIBE-NOC-0.10.0-win-x64.zip` и распакуйте в папку с правом записи. Сохраните `data/` и `settings.ini` при обновлении. Для автоматического поиска игрового узла запустите `LIBE-NOC.exe` от имени администратора. Для ручной трассировки достаточно обычных прав.

- Переключайте **RU / EN** и тему в верхней панели без остановки сеанса. Выбор сохраняется в `data/appearance.ini`.
- Откройте `docs/index.html` из ZIP, чтобы посмотреть интерфейс на тестовых данных без запуска приложения.
- Исправлено предупреждение о подозрительном ответе при TTL=1. Из диапазона 169.x.x.x локальным считается только 169.254.x.x. IPv4-адреса в формате IPv6 проверяются так же, как обычные IPv4.
- В сравнении сеансов появилась подсказка, если режимы VPN различаются или адрес узла неизвестен.

**English**

Extract the portable ZIP to a writable folder and preserve `data/` and `settings.ini` when upgrading. Run as administrator for automatic game detection via ETW. Manual tracing works with standard permissions.

- Switch between Russian and English or light and dark themes in the dashboard header without stopping a session. Preferences persist locally.
- Open `docs/index.html` for an offline gallery of five screens in each language and theme.
- Fixed suspicious TTL=1 reply detection for 169/8 and IPv4-mapped addresses. The warning excludes multicast and unspecified destinations.
- Session comparisons now flag differing VPN modes and missing endpoints.

The experimental Windows build is unsigned. ICMP and TCP probes cannot establish game UDP latency or packet loss. See the included README for limitations and privacy settings.

<details>
<summary>Previous release · 0.9.0</summary>

# 0.9.0 — Network Intelligence

Explore local gateway and UDP observations alongside sampled ICMP paths. Inspect shared addresses, filter by destination or operator, and compare the latest replies with earlier paths. Network Detective highlights changes in latency, response availability, transfer rates and network context. Blackbox keeps a bounded local timeline with manual notes.

Automatic opt-in RIPEstat enrichment displays the advertised prefix and origin networks. Windows ARP/NDP observations and scored, timestamped directed links distinguish logical peers, inferred paths, gaps and historical evidence.

Tracing now supports cancellation, multiple samples per TTL, adaptive waits and configurable limits. Silent hops no longer end a trace. Existing CSV sessions remain readable.

Windows x64 requires .NET Framework 4.8 and WebView2 Runtime. Elevate only for ETW game detection. Extract into a writable directory. Preserve your existing data folder and settings.ini when upgrading.

Known limitations include sampled history, heuristic VPN classification, partial BGP visibility and no proof of physical links or game packet loss. This build has no code signature.

</details>
