import Foundation
// arg1: mode, arg2: identifier
let mode = CommandLine.arguments[1]
let id = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : ""
func fmt(_ tz: TimeZone?) -> DateFormatter {
    let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "MMM d, h:mma"
    if let tz { f.timeZone = tz }
    f.defaultDate = Date(timeIntervalSince1970: 946684800)
    return f
}
switch mode {
case "explicit":
    guard let tz = TimeZone(identifier: id) else { print("nil", id); exit(0) }
    print("ok", tz.identifier, fmt(tz).date(from: "Dec 25, 3:00pm") as Any)
case "current":
    let tz = TimeZone.current
    print("current id:", tz.identifier, tz.secondsFromGMT())
    print("string", fmt(tz).string(from: Date(timeIntervalSince1970: 1798211000)))
case "default":
    print("current id:", TimeZone.current.identifier, TimeZone.current.secondsFromGMT())
    print("string", fmt(nil).string(from: Date(timeIntervalSince1970: 1798211000)))
case "calendar":
    guard let tz = TimeZone(identifier: id) else { print("nil", id); exit(0) }
    var c = Calendar(identifier: .gregorian); c.timeZone = tz
    print("cal", id, c.dateComponents([.year,.month,.day,.hour,.minute], from: Date(timeIntervalSince1970: 1798211000)))
case "iso":
    guard let tz = TimeZone(identifier: id) else { print("nil", id); exit(0) }
    let f = ISO8601DateFormatter(); f.timeZone = tz
    print("iso", f.string(from: Date(timeIntervalSince1970: 1798211000)))
default: break
}
