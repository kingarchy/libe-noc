import Foundation
import NetworkCounters

public enum LocalInterfaces {
    /// Reads one passive snapshot. Ordering is a display preference, not route detection.
    public static func read() throws -> [InterfaceTotals] {
        var rows: [InterfaceTotals] = []
        let error = withUnsafeMutablePointer(to: &rows) { pointer in
            noc_read_counters(pointer) { context, name, index, rx, tx, speed in
                guard let context, let name else { return }
                context.assumingMemoryBound(to: [InterfaceTotals].self).pointee.append(
                    InterfaceTotals(name: String(cString: name), index: index, rx: rx, tx: tx, bitsPerSecond: speed)
                )
            }
        }
        guard error == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(error))
        }
        return rows.sorted {
            let lhs = priority($0.name), rhs = priority($1.name)
            if lhs != rhs { return lhs < rhs }
            return $0.name.compare($1.name, options: .numeric) == .orderedAscending
        }
    }

    private static func priority(_ name: String) -> Int {
        if name == "en0" { return 0 }
        if name.hasPrefix("en") { return 1 }
        if name.hasPrefix("utun") { return 2 }
        return 3
    }
}
