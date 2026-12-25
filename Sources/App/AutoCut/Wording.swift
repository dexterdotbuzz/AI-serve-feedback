import Foundation

extension Double {
    /// A position in a video, like 5:13 or 1:02:33.
    var clock: String {
        let seconds = Int(rounded())
        let (h, m, s) = (seconds / 3600, seconds / 60 % 60, seconds % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    /// A length in words, like 「29 秒」 or 「1 小時 5 分」.
    var spoken: String {
        let seconds = Int(rounded())
        if seconds < 60 { return "\(seconds) 秒" }
        if seconds < 3600 { return seconds % 60 == 0 ? "\(seconds / 60) 分鐘" : "\(seconds / 60) 分 \(seconds % 60) 秒" }
        return "\(seconds / 3600) 小時 \(seconds / 60 % 60) 分"
    }
}

extension Date {
    var spoken: String { formatted(.dateTime.month().day().weekday(.abbreviated).hour().minute().locale(Locale(identifier: "zh_TW@hours=h23"))) }
}
