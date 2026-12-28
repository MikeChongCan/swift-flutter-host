import Foundation

for id in CommandLine.arguments.dropFirst() {
    let locale = Locale(identifier: id)
    let date = DateFormatter()
    date.locale = locale
    date.timeZone = TimeZone(secondsFromGMT: 0)!
    date.dateStyle = .full
    date.timeStyle = .long
    print(id, date.string(from: Date(timeIntervalSince1970: 1577976132)))
    for style in [NumberFormatter.Style.decimal, .currency, .percent, .spellOut] {
        let number = NumberFormatter()
        number.locale = locale
        number.numberStyle = style
        print(id, number.string(from: -1234.56)!)
    }
}
