# 0.9.0 — Network Intelligence

Explore local gateway and UDP observations alongside sampled ICMP paths. Inspect shared addresses, filter by destination or operator, and compare the latest replies with earlier paths. Network Detective highlights changes in latency, response availability, transfer rates and network context. Blackbox keeps a bounded local timeline with manual notes.

Automatic opt-in RIPEstat enrichment displays the advertised prefix and origin networks. Windows ARP/NDP observations and scored, timestamped directed links distinguish logical peers, inferred paths, gaps and historical evidence.

Tracing now supports cancellation, multiple samples per TTL, adaptive waits and configurable limits. Silent hops no longer end a trace. Existing CSV sessions remain readable.

Windows x64 requires .NET Framework 4.8 and WebView2 Runtime. Elevate only for ETW game detection. Extract into a writable directory. Preserve your existing data folder and settings.ini when upgrading.

Known limitations include sampled history, heuristic VPN classification, partial BGP visibility and no proof of physical links or game packet loss. This build has no code signature.
