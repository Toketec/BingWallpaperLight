import Foundation

struct WallpaperDate: Codable, Comparable, Hashable, Sendable {
    let year: Int
    let month: Int
    let day: Int

    init?(year: Int, month: Int, day: Int) {
        guard (1...9999).contains(year), (1...12).contains(month), (1...31).contains(day) else {
            return nil
        }

        let calendar = Self.chinaCalendar
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components),
              calendar.dateComponents([.year, .month, .day], from: date) == components else {
            return nil
        }

        self.year = year
        self.month = month
        self.day = day
    }

    init?(bingDate: String) {
        let bytes = Array(bingDate.utf8)
        guard bytes.count == 8, bytes.allSatisfy({ (48...57).contains($0) }),
              let year = Int(String(decoding: bytes[0..<4], as: UTF8.self)),
              let month = Int(String(decoding: bytes[4..<6], as: UTF8.self)),
              let day = Int(String(decoding: bytes[6..<8], as: UTF8.self)) else {
            return nil
        }
        self.init(year: year, month: month, day: day)
    }

    var isoDate: String {
        String(format: "%04d-%02d-%02d", year, month, day)
    }

    private static var chinaCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return calendar
    }

    static func inChina(containing date: Date) -> WallpaperDate {
        let components = chinaCalendar.dateComponents([.year, .month, .day], from: date)
        return WallpaperDate(year: components.year!, month: components.month!, day: components.day!)!
    }

    func addingDays(_ days: Int) -> WallpaperDate? {
        let calendar = Self.chinaCalendar
        let components = DateComponents(year: year, month: month, day: day)
        guard let date = calendar.date(from: components),
              let shifted = calendar.date(byAdding: .day, value: days, to: date) else {
            return nil
        }

        let result = calendar.dateComponents([.year, .month, .day], from: shifted)
        return WallpaperDate(year: result.year!, month: result.month!, day: result.day!)
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        (lhs.year, lhs.month, lhs.day) < (rhs.year, rhs.month, rhs.day)
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        guard let date = WallpaperDate(bingDate: value) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid wallpaper date.")
        }
        self = date
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(String(format: "%04d%02d%02d", year, month, day))
    }
}

struct WallpaperID: Codable, Hashable, Sendable {
    let date: WallpaperDate
    var market: String { "zh-CN" }
}

struct Wallpaper: Codable, Equatable, Identifiable, Sendable {
    let id: WallpaperID
    let imageID: String
    let title: String?
    let copyright: String?
}
