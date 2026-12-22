import Foundation

/// Device values the card service needs for 3-D Secure. The sheet is not a
/// browser, so they describe the device.
public struct DeviceInfo: Sendable, Equatable {
    /// Screen size in points.
    public var screenWidth: Int
    public var screenHeight: Int
    /// `en-LK`.
    public var language: String
    /// Minutes the device is ahead of UTC (Sri Lanka: 330).
    public var timeZoneOffsetMinutes: Int

    public init(screenWidth: Int, screenHeight: Int, language: String, timeZoneOffsetMinutes: Int) {
        self.screenWidth = screenWidth
        self.screenHeight = screenHeight
        self.language = language
        self.timeZoneOffsetMinutes = timeZoneOffsetMinutes
    }

    /// Locale and time zone of the device, with a desktop-sized screen until
    /// the UI layer supplies the real one.
    public static func current(screenWidth: Int = 0, screenHeight: Int = 0, now: Date = Date()) -> DeviceInfo {
        let locale = Locale.current
        let code = locale.languageCode ?? "en"
        let region = locale.regionCode
        return DeviceInfo(
            screenWidth: screenWidth,
            screenHeight: screenHeight,
            language: region.map { "\(code)-\($0)" } ?? code,
            timeZoneOffsetMinutes: TimeZone.current.secondsFromGMT(for: now) / 60
        )
    }

    var json: JSON {
        .object([
            ("browser", "MOZILLA/4.0"),
            ("browserDetails", .object([
                ("javaEnabled", false),
                ("javaScriptEnabled", true),
                ("language", .string(language)),
                ("screenHeight", .int(screenHeight > 0 ? screenHeight : 864)),
                ("screenWidth", .int(screenWidth > 0 ? screenWidth : 1536)),
                ("timeZone", .int(timeZoneOffsetMinutes)),
                ("colorDepth", 24),
                ("3DSecureChallengeWindowSize", "FULL_SCREEN"),
            ])),
        ])
    }
}
