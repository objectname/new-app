import Foundation

enum DeviceInfo {
    /// Hardware model identifier, e.g. "iPhone17,1".
    static var identifier: String {
        var info = utsname()
        uname(&info)
        return withUnsafePointer(to: &info.machine) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: Int(_SYS_NAMELEN)) {
                String(cString: $0)
            }
        }
    }

    private static var major: Int {
        let digits = identifier.drop { !$0.isNumber }.prefix { $0.isNumber }
        return Int(digits) ?? 0
    }

    /// iPhone 15 Pro (iPhone16,x, A17 Pro) and every later iPhone decode AV1 in hardware.
    /// iPhone 15 / 15 Plus (iPhone15,4 / 15,5, A16) do not.
    static var supportsAV1: Bool {
        let id = identifier
        if id.hasPrefix("iPhone") {
            return major >= 16
        }
        if id.hasPrefix("iPad") {
            // iPad mini A17 Pro and iPad Pro M4 (iPad16,x), iPad Air M3 (iPad15,3-6).
            return major >= 16 || ["iPad15,3", "iPad15,4", "iPad15,5", "iPad15,6"].contains(id)
        }
        return false
    }

    static var marketingName: String {
        let names: [String: String] = [
            "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro",
            "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16",
            "iPhone17,4": "iPhone 16 Plus",
            "iPhone17,5": "iPhone 16e",
            "iPhone15,4": "iPhone 15",
            "iPhone15,5": "iPhone 15 Plus"
        ]
        return names[identifier] ?? identifier
    }

    static var summary: String {
        "\(marketingName) · AV1 hardware decode: \(supportsAV1 ? "yes" : "no")"
    }
}
