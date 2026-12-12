import AppKit
import CoreImage.CIFilterBuiltins

@MainActor final class DesktopTools {
    var phone: [String: Any] = [:]
    var paused = false

    func phoneInfo() -> [String: Any] {
        var state = phone
        state["paused"] = paused
        if let link = state.removeValue(forKey: "qr") as? String, !link.isEmpty {
            let filter = CIFilter.qrCodeGenerator()
            filter.message = Data(link.utf8)
            if let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)),
               let png = CIContext().pngRepresentation(of: image, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB()) {
                state["image"] = png.base64EncodedString()
            }
        }
        return state
    }

    nonisolated static func usage(_ records: [TokenRecord], _ period: TokenPeriod, _ aliases: [String: String]) -> [String: Any] {
        let t = TokenSummary.make(records, period: period, aliases: aliases)
        func group(_ items: [TokenBreakdown]) -> [[String: Any]] {
            items.map { ["name": $0.name, "total": $0.total, "input": $0.input, "output": $0.output,
                         "estimate": $0.pricedTokens > 0 ? $0.pricing.amount : ""] }
        }
        let raw = Set(records.filter { !$0.model.isEmpty }.map { $0.provider + "|" + $0.model })
        return ["total": t.total, "input": t.input, "output": t.output, "cached": t.cached,
                "agents": group(t.agents), "models": group(t.models), "channels": group(t.channels),
                "estimate": t.pricedTokens > 0 ? t.pricing.amount : "", "priced": t.pricedTokens,
                "days": t.days.map { ["date": $0.date.timeIntervalSince1970, "total": $0.total] },
                "mappings": raw.sorted().map { ["key": $0, "value": aliases[$0] ?? ""] }]
    }
}
