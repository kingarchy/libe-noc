import SwiftUI
import NocCore

struct Dashboard: View {
    let session: TrafficSession
    @Binding var english: Bool
    @Binding var light: Bool
    @Binding var seconds: Int
    var select: (String) -> Void
    var pause: () -> Void
    var export: () -> Void
    @State private var choosing = false

    private var background: Color { light ? Color(red: 0.94, green: 0.96, blue: 0.96) : Color(red: 0.035, green: 0.06, blue: 0.082) }
    private var panel: Color { light ? .white : Color(red: 0.068, green: 0.10, blue: 0.135) }
    private var mint: Color { light ? Color(red: 0, green: 0.42, blue: 0.32) : Color(red: 0.27, green: 0.89, blue: 0.69) }
    private var blue: Color { light ? Color(red: 0.07, green: 0.33, blue: 0.74) : Color(red: 0.41, green: 0.71, blue: 1) }
    private var muted: Color { light ? Color(red: 0.27, green: 0.36, blue: 0.42) : Color(red: 0.63, green: 0.71, blue: 0.77) }
    private var stroke: Color { muted.opacity(0.22) }
    private var history: [TrafficSample] {
        guard let end = session.samples.last?.timestamp else { return [] }
        return session.samples.filter { end.timeIntervalSince($0.timestamp) <= Double(seconds) }
    }

    private func tr(_ ru: String, _ en: String) -> String { english ? en : ru }

    private func value(_ rate: Double?) -> String {
        guard let rate else { return "—" }
        return String(format: "%.1f", locale: Locale(identifier: english ? "en_US" : "ru_RU"), rate)
    }

    private var status: String {
        if session.paused { return tr("Пауза", "Paused") }
        if session.readError { return tr("Ошибка чтения", "Read failed") }
        if session.unavailable { return tr("Нет подключения", "Unavailable") }
        if session.samples.last?.rxMbps == nil && session.samples.last?.txMbps == nil {
            return tr("Ожидание данных", "Waiting for data")
        }
        return tr("Мониторинг", "Monitoring")
    }

    var body: some View {
        VStack(spacing: 18) {
            header
            Divider()
            controls
            HStack(spacing: 16) {
                metric(rx: true, color: mint)
                metric(rx: false, color: blue)
            }
            chart
            HStack {
                Image(systemName: "info.circle")
                Text(tr("Весь трафик интерфейса. Смена интерфейса очищает график.",
                        "All interface traffic. Switching interfaces clears the chart."))
                Spacer()
                Text(tr("Интервал 1 с", "1 s interval")).monospacedDigit()
            }
            .font(.system(size: 12)).foregroundStyle(muted)
        }
        .padding(26)
        .background(background)
        .foregroundStyle(light ? Color(red: 0.07, green: 0.13, blue: 0.17) : Color.white)
        .buttonStyle(.plain)
        .environment(\.colorScheme, light ? .light : .dark)
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "waveform.path.ecg")
                .font(.system(size: 23, weight: .semibold)).foregroundStyle(mint)
                .frame(width: 46, height: 46)
                .background(mint.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
            VStack(alignment: .leading, spacing: 3) {
                Text("LIBE / NOC").font(.system(size: 21, weight: .bold))
                Text("macOS  ·  0.1.0 PREVIEW").font(.system(size: 11, design: .monospaced)).foregroundStyle(muted)
            }
            Spacer()
            HStack(spacing: 2) {
                segment("RU", active: !english) { english = false }
                segment("EN", active: english) { english = true }
            }
            .padding(3).background(panel, in: RoundedRectangle(cornerRadius: 10))
            Button { light.toggle() } label: {
                Image(systemName: light ? "moon" : "sun.max").font(.system(size: 16))
                    .frame(width: 36, height: 36)
                    .background(panel, in: RoundedRectangle(cornerRadius: 10))
            }.help(light ? tr("Тёмная тема", "Dark theme") : tr("Светлая тема", "Light theme"))
        }
    }

    private func segment(_ label: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(active ? mint : muted)
                .padding(.horizontal, 12).frame(height: 30)
                .background(active ? mint.opacity(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }.accessibilityAddTraits(active ? .isSelected : [])
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button { choosing = true } label: {
                HStack(spacing: 10) {
                    Image(systemName: "network")
                    Text(session.name.isEmpty ? tr("Интерфейс", "Interface") : session.name).monospaced()
                    Image(systemName: "chevron.down").font(.caption)
                }
                .padding(.horizontal, 14).frame(height: 36)
                .background(panel, in: RoundedRectangle(cornerRadius: 9))
            }
            .disabled(session.names.isEmpty || session.paused)
            .popover(isPresented: $choosing) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(session.names, id: \.self) { name in
                            Button {
                                choosing = false
                                select(name)
                            } label: {
                                HStack {
                                    Text(name).monospaced()
                                    Spacer()
                                    if session.name == name { Image(systemName: "checkmark") }
                                }.padding(6).contentShape(Rectangle())
                            }
                        }
                    }.padding(12)
                }.frame(width: 220, height: min(320, CGFloat(session.names.count) * 38 + 22))
            }
            Circle().fill(session.paused || session.unavailable ? muted : mint).frame(width: 7, height: 7)
            Text(status).foregroundStyle(muted)
            Spacer()
            Button(action: pause) {
                Label(session.paused ? tr("Продолжить", "Resume") : tr("Пауза", "Pause"),
                      systemImage: session.paused ? "play.fill" : "pause.fill")
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(panel, in: RoundedRectangle(cornerRadius: 9))
            }
            Button(action: export) {
                Label(tr("Экспорт CSV", "Export CSV"), systemImage: "square.and.arrow.up")
                    .foregroundStyle(light ? Color.white : Color.black)
                    .padding(.horizontal, 14).frame(height: 36)
                    .background(mint, in: RoundedRectangle(cornerRadius: 9))
            }
            .disabled(!session.samples.contains { $0.rxMbps != nil || $0.txMbps != nil })
            .keyboardShortcut("s", modifiers: .command)
        }.font(.system(size: 13, weight: .medium))
    }

    private func metric(rx: Bool, color: Color) -> some View {
        let rates = history.compactMap { rx ? $0.rxMbps : $0.txMbps }
        let current = rx ? session.samples.last?.rxMbps : session.samples.last?.txMbps
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: rx ? "arrow.down.left" : "arrow.up.right").foregroundStyle(color)
                Text(rx ? tr("Приём", "Download") : tr("Передача", "Upload")).fontWeight(.semibold)
                Spacer()
                Text(rx ? "RX" : "TX").font(.system(.caption, design: .monospaced)).foregroundStyle(muted)
            }
            HStack(alignment: .lastTextBaseline, spacing: 8) {
                Text(value(current)).font(.system(size: 36, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(color)
                Text(tr("Мбит/с", "Mbps")).foregroundStyle(muted)
                Spacer()
                Text(tr("Пик ", "Peak ") + value(rates.max())).foregroundStyle(muted).monospacedDigit()
            }.lineLimit(1).minimumScaleFactor(0.7)
        }
        .padding(18).background(panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(stroke))
    }

    private var chart: some View {
        let points = history
        let peak = points.reduce(0.0) { max($0, $1.rxMbps ?? 0, $1.txMbps ?? 0) }
        let step = pow(10.0, floor(log10(max(peak, 1))) - 1)
        let top = max(1, ceil(peak / (4 * step)) * 4 * step)
        return VStack(spacing: 16) {
            HStack {
                Text(tr("Трафик", "Traffic")).font(.system(size: 17, weight: .semibold))
                Text(tr("Мбит/с", "Mbps")).font(.caption).foregroundStyle(muted)
                Spacer()
                ForEach([1, 5, 15], id: \.self) { m in
                    segment(String(m) + tr(" мин", " min"), active: seconds == m * 60) { seconds = m * 60 }
                }
            }
            HStack(spacing: 12) {
                VStack(alignment: .trailing, spacing: 0) {
                    ForEach(0..<5, id: \.self) { i in
                        if i > 0 { Spacer() }
                        Text(value(top * Double(4 - i) / 4))
                    }
                }
                Canvas { context, size in
                    for i in 0...4 {
                        let y = CGFloat(i) / 4 * size.height
                        var line = Path()
                        line.move(to: CGPoint(x: 0, y: y))
                        line.addLine(to: CGPoint(x: size.width, y: y))
                        context.stroke(line, with: .color(stroke), lineWidth: 1)
                    }
                    guard let end = points.last?.timestamp else { return }
                    for rx in [true, false] {
                        var path = Path()
                        var last: TrafficSample?
                        for sample in points {
                            guard let rate = rx ? sample.rxMbps : sample.txMbps else {
                                last = nil
                                continue
                            }
                            let age = end.timeIntervalSince(sample.timestamp)
                            let p = CGPoint(x: size.width * (1 - age / Double(seconds)),
                                            y: size.height * (1 - rate / top))
                            if let previous = last, sample.timestamp.timeIntervalSince(previous.timestamp) <= 5 {
                                path.addLine(to: p)
                            } else {
                                path.move(to: p)
                            }
                            last = sample
                        }
                        context.stroke(path, with: .color(rx ? mint : blue),
                                       style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
                    }
                }.padding(.vertical, 7)
            }
            HStack {
                Text("−" + String(seconds/60) + tr(" мин", " min"))
                Spacer()
                Text(session.paused ? tr("Пауза", "Paused") : tr("Сейчас", "Now"))
            }.padding(.leading, 44)
        }
        .font(.system(size: 12, design: .monospaced)).foregroundStyle(muted)
        .padding(20).background(panel, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(stroke))
    }
}
