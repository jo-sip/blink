import Foundation

/// Answers as you type: "20% of 80", "5 km in miles", "3pm london", "days until march 3". All worked out on this Mac.
final class AnswersProvider: Provider {
    let name = "Answers"
    struct Answer: Equatable { let text: String; let detail: String }

    private let now: () -> Date
    private let zone: TimeZone
    private let locale: Locale

    init(now: @escaping () -> Date = Date.init, zone: TimeZone = .autoupdatingCurrent, locale: Locale = .autoupdatingCurrent) {
        self.now = now
        self.zone = zone
        self.locale = locale
    }

    func search(_ query: String) -> [Item] {
        guard let a = answer(query) else { return [] }
        return [Item(id: "calc.answer", title: a.text, subtitle: a.detail, icon: .symbol("equal.square.fill"), score: 10_000, action: .copy(a.text))]
    }

    func answer(_ query: String) -> Answer? {
        guard query.count <= 60 else { return nil }
        let q = query.lowercased().trimmingCharacters(in: CharacterSet.whitespaces.union(.init(charactersIn: "?=")))
            .split(separator: " ").joined(separator: " ")
        // Nearly everything typed is an app's name; get out of its way quickly.
        guard q.contains(" ") else { return nil }
        if let f = q.first, f.isNumber || f == "-" || f == "." || f == "$" {
            if let a = percent(q) ?? units(q) ?? time(q) ?? days(q) { return a }
        }
        return time(q) ?? days(q)
    }

    private static var patterns: [String: NSRegularExpression] = [:]
    /// The bracketed parts of `pattern`, if all of `s` fits it.
    private func parts(_ pattern: String, _ s: String) -> [String]? {
        let re = AnswersProvider.patterns[pattern] ?? (try! NSRegularExpression(pattern: "^(?:" + pattern + ")$"))
        AnswersProvider.patterns[pattern] = re
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { Range(m.range(at: $0), in: s).map { String(s[$0]) } ?? "" }
    }

    // MARK: Numbers

    private static let num = "([-]?[0-9][0-9.,]*|[-]?\\.[0-9]+)"

    /// "1,500" and "1.5" and "5,5".
    static func number(_ s: String) -> Double? {
        if s.contains(","), s.range(of: "^-?[0-9]{1,3}(,[0-9]{3})+(\\.[0-9]+)?$", options: .regularExpression) == nil {
            return s.contains(".") ? nil : Double(s.replacingOccurrences(of: ",", with: "."))
        }
        return Double(s.replacingOccurrences(of: ",", with: ""))
    }

    private func show(_ v: Double, digits: Int = 2) -> String {
        let f = NumberFormatter()
        f.locale = locale
        f.numberStyle = .decimal
        // Small results keep their first few digits instead of rounding to 0.
        f.maximumFractionDigits = v != 0 && abs(v) < 1 ? min(10, digits + 1 + Int(-log10(abs(v)))) : digits
        return f.string(from: NSNumber(value: v)) ?? String(v)
    }

    private func percent(_ q: String) -> Answer? {
        let n = AnswersProvider.num
        func two(_ p: String) -> (Double, Double)? {
            guard let m = parts(p, q), let a = AnswersProvider.number(m[0]), let b = AnswersProvider.number(m[1]) else { return nil }
            return (a, b)
        }
        let copy = "Press ↩ to copy"
        if let (p, of) = two("\(n) ?(?:%|percent) of \\$?\(n)") { return Answer(text: show(p / 100 * of), detail: copy) }
        if let (p, of) = two("\(n) ?(?:%|percent) off \\$?\(n)") { return Answer(text: show(of * (1 - p / 100)), detail: "You save \(show(p / 100 * of))") }
        if let (v, p) = two("\\$?\(n) ?\\+ ?\(n) ?%") { return Answer(text: show(v * (1 + p / 100)), detail: "\(show(v * p / 100)) more") }
        if let (v, p) = two("\\$?\(n) ?- ?\(n) ?%") { return Answer(text: show(v * (1 - p / 100)), detail: "\(show(v * p / 100)) less") }
        if let (a, b) = two("\(n) (?:is what % of|is what percent of|as a % of|as % of) \(n)"), b != 0 { return Answer(text: show(a / b * 100) + "%", detail: copy) }
        return nil
    }

    // MARK: Units

    private static let unitNames: [(Dimension, String, String)] = [
        (UnitLength.millimeters, "mm", "mm millimeter millimeters millimetre millimetres"),
        (UnitLength.centimeters, "cm", "cm centimeter centimeters centimetre centimetres"),
        (UnitLength.meters, "m", "m meter meters metre metres"),
        (UnitLength.kilometers, "km", "km kms kilometer kilometers kilometre kilometres"),
        (UnitLength.inches, "in", "in inch inches \""), (UnitLength.feet, "ft", "ft foot feet '"),
        (UnitLength.yards, "yd", "yd yard yards"), (UnitLength.miles, "mi", "mi mile miles"),
        (UnitLength.nauticalMiles, "nmi", "nmi"),
        (UnitMass.milligrams, "mg", "mg milligram milligrams"), (UnitMass.grams, "g", "g gram grams"),
        (UnitMass.kilograms, "kg", "kg kgs kilo kilos kilogram kilograms"), (UnitMass.metricTons, "t", "t tonne tonnes"),
        (UnitMass.ounces, "oz", "oz ounce ounces"), (UnitMass.pounds, "lb", "lb lbs pound pounds"), (UnitMass.stones, "st", "st stone stones"),
        (UnitTemperature.celsius, "°C", "c °c celsius"), (UnitTemperature.fahrenheit, "°F", "f °f fahrenheit"), (UnitTemperature.kelvin, "K", "k kelvin"),
        (UnitVolume.milliliters, "ml", "ml milliliter milliliters millilitre millilitres"),
        (UnitVolume.liters, "l", "l liter liters litre litres"), (UnitVolume.gallons, "gal", "gal gallon gallons"),
        (UnitVolume.quarts, "qt", "qt quart quarts"), (UnitVolume.pints, "pt", "pt pint pints"),
        (UnitVolume(symbol: "cup", converter: UnitConverterLinear(coefficient: 0.2365882365)), "cups", "cup cups"),
        (UnitVolume.fluidOunces, "fl oz", "floz"), (UnitVolume.tablespoons, "tbsp", "tbsp tablespoon tablespoons"),
        (UnitVolume.teaspoons, "tsp", "tsp teaspoon teaspoons"),
        (UnitSpeed.kilometersPerHour, "km/h", "kmh kph km/h"), (UnitSpeed.milesPerHour, "mph", "mph"),
        (UnitSpeed.metersPerSecond, "m/s", "m/s"), (UnitSpeed.knots, "knots", "knot knots kn"),
        (UnitDuration(symbol: "ms", converter: UnitConverterLinear(coefficient: 0.001)), "ms", "ms millisecond milliseconds"),
        (UnitDuration.seconds, "seconds", "s sec secs second seconds"), (UnitDuration.minutes, "minutes", "min mins minute minutes"),
        (UnitDuration.hours, "hours", "h hr hrs hour hours"),
        (UnitDuration(symbol: "d", converter: UnitConverterLinear(coefficient: 86_400)), "days", "d day days"),
        (UnitDuration(symbol: "w", converter: UnitConverterLinear(coefficient: 604_800)), "weeks", "week weeks"),
        (UnitInformationStorage.bytes, "bytes", "b byte bytes"), (UnitInformationStorage.kilobytes, "KB", "kb"),
        (UnitInformationStorage.megabytes, "MB", "mb"), (UnitInformationStorage.gigabytes, "GB", "gb"),
        (UnitInformationStorage.terabytes, "TB", "tb"), (UnitInformationStorage.mebibytes, "MiB", "mib"),
        (UnitInformationStorage.gibibytes, "GiB", "gib"), (UnitInformationStorage.megabits, "Mbit", "mbit mbits"),
        (UnitArea.squareMeters, "m²", "m2 sqm m²"), (UnitArea.squareFeet, "ft²", "ft2 sqft ft²"), (UnitArea.hectares, "ha", "ha hectare hectares"),
        (UnitArea.acres, "acres", "acre acres"), (UnitArea.squareKilometers, "km²", "km2 km²"), (UnitArea.squareMiles, "mi²", "mi2 mi²"),
        (UnitEnergy.kilocalories, "kcal", "kcal cal calories"), (UnitEnergy.kilojoules, "kJ", "kj"), (UnitEnergy.kilowattHours, "kWh", "kwh"),
        (UnitPower.kilowatts, "kW", "kw"), (UnitPower.horsepower, "hp", "hp"),
        (UnitPressure.bars, "bar", "bar"), (UnitPressure.poundsForcePerSquareInch, "psi", "psi"),
    ]
    private static let unitsByName: [String: (unit: Dimension, symbol: String)] = Dictionary(
        unitNames.flatMap { u in u.2.split(separator: " ").map { (String($0), (u.0, u.1)) } }, uniquingKeysWith: { a, _ in a })

    private func units(_ q: String) -> Answer? {
        // "6 ft 2 in cm", "6'2 in cm"
        if let m = parts("([0-9]+) ?(?:ft|feet|foot|') ?([0-9.]+) ?(?:in|inch|inches|\")? (?:in|to|as) ([a-z]+)", q),
           let ft = Double(m[0]), let inch = Double(m[1]), let to = AnswersProvider.unitsByName[m[2]], to.unit is UnitLength {
            let v = Measurement(value: ft * 12 + inch, unit: UnitLength.inches as Dimension).converted(to: to.unit).value
            return Answer(text: "\(show(v)) \(to.symbol)", detail: "\(m[0]) ft \(m[1]) in")
        }
        guard let m = parts(AnswersProvider.num + " ?([^0-9 ]+[23]?|fl oz) (?:in|to|as|into) ([^ ]+|fl oz)", q), let v = AnswersProvider.number(m[0]),
              let from = AnswersProvider.unitsByName[m[1].replacingOccurrences(of: "fl oz", with: "floz")],
              let to = AnswersProvider.unitsByName[m[2].replacingOccurrences(of: "fl oz", with: "floz")],
              type(of: from.unit).baseUnit() == type(of: to.unit).baseUnit(), from.unit != to.unit else { return nil }
        let out = Measurement(value: v, unit: from.unit).converted(to: to.unit).value
        let space = to.symbol.hasPrefix("°") ? "" : " ", fromSpace = from.symbol.hasPrefix("°") ? "" : " "
        return Answer(text: show(out) + space + to.symbol, detail: "\(show(v, digits: 6))\(fromSpace)\(from.symbol)")
    }

    // MARK: Time zones

    /// Cities people type that aren't in the system's list, and short names.
    private static let places: [String: String] = [
        "san francisco": "America/Los_Angeles", "sf": "America/Los_Angeles", "la": "America/Los_Angeles", "seattle": "America/Los_Angeles",
        "san diego": "America/Los_Angeles", "las vegas": "America/Los_Angeles", "california": "America/Los_Angeles", "portland": "America/Los_Angeles",
        "nyc": "America/New_York", "ny": "America/New_York", "boston": "America/New_York", "washington": "America/New_York", "miami": "America/New_York",
        "atlanta": "America/New_York", "philadelphia": "America/New_York", "montreal": "America/Toronto", "austin": "America/Chicago",
        "dallas": "America/Chicago", "houston": "America/Chicago", "texas": "America/Chicago", "rio": "America/Sao_Paulo",
        "mumbai": "Asia/Kolkata", "delhi": "Asia/Kolkata", "new delhi": "Asia/Kolkata", "bangalore": "Asia/Kolkata", "india": "Asia/Kolkata",
        "beijing": "Asia/Shanghai", "shenzhen": "Asia/Shanghai", "china": "Asia/Shanghai", "osaka": "Asia/Tokyo", "japan": "Asia/Tokyo",
        "kyiv": "Europe/Kiev", "geneva": "Europe/Zurich", "barcelona": "Europe/Madrid", "milan": "Europe/Rome", "munich": "Europe/Berlin",
        "frankfurt": "Europe/Berlin", "hamburg": "Europe/Berlin", "edinburgh": "Europe/London", "uk": "Europe/London", "abu dhabi": "Asia/Dubai",
        "tel aviv": "Asia/Jerusalem", "hawaii": "Pacific/Honolulu", "cape town": "Africa/Johannesburg", "bali": "Asia/Makassar",
        "utc": "UTC", "gmt": "UTC", "pst": "America/Los_Angeles", "pdt": "America/Los_Angeles", "pt": "America/Los_Angeles",
        "mst": "America/Denver", "mt": "America/Denver", "cst": "America/Chicago", "cdt": "America/Chicago", "ct": "America/Chicago",
        "est": "America/New_York", "edt": "America/New_York", "et": "America/New_York", "bst": "Europe/London",
        "cet": "Europe/Paris", "cest": "Europe/Paris", "eet": "Europe/Athens", "ist": "Asia/Kolkata", "jst": "Asia/Tokyo", "aest": "Australia/Sydney",
    ]
    private static let zones: [String: String] = {
        var z: [String: String] = [:]
        for id in TimeZone.knownTimeZoneIdentifiers where id.contains("/") {
            z[id.split(separator: "/").last!.replacingOccurrences(of: "_", with: " ").lowercased()] = id
        }
        return z.merging(places) { $1 }
    }()

    static func zone(_ name: String) -> TimeZone? { zones[name].flatMap(TimeZone.init(identifier:)) }

    private func format(_ d: Date, _ template: String, _ z: TimeZone) -> String {
        let f = DateFormatter()
        f.locale = locale
        f.timeZone = z
        f.setLocalizedDateFormatFromTemplate(template)
        return f.string(from: d)
    }

    private func called(_ name: String) -> String { name.count <= 4 && AnswersProvider.places[name] != nil ? name.uppercased() : name.capitalized }

    private func time(_ q: String) -> Answer? {
        if let m = parts("(?:what )?(?:time|time is it|what time is it) in (.+)", q) ?? parts("(.+) time", q), let z = AnswersProvider.zone(m[0]) {
            let gap = Double(z.secondsFromGMT(for: now()) - zone.secondsFromGMT(for: now())) / 3600
            let away = gap == 0 ? "same time as you" : "\(show(abs(gap))) hour\(abs(gap) == 1 ? "" : "s") \(gap > 0 ? "ahead of" : "behind") you"
            return Answer(text: format(now(), "jmm", z), detail: "\(format(now(), "EEEEMMMd", z)) in \(called(m[0])), \(away)")
        }
        // "3pm london", "15:30 in tokyo", "3pm london in tokyo"
        guard let m = parts("([0-9]{1,2})(?:[:.]([0-9]{2}))? ?(am|pm)? (?:in )?([a-z][a-z ]*?)(?: (?:in|to) ([a-z][a-z ]*))?", q),
              !m[1].isEmpty || !m[2].isEmpty, var hour = Int(m[0]), let from = AnswersProvider.zone(m[3]) else { return nil }
        let minute = Int(m[1]) ?? 0
        if !m[2].isEmpty {
            guard (1...12).contains(hour) else { return nil }
            hour = hour % 12 + (m[2] == "pm" ? 12 : 0)
        }
        guard hour < 24, minute < 60 else { return nil }
        var to = zone, place = "Your time"
        if !m[4].isEmpty {
            guard let z = AnswersProvider.zone(m[4]) else { return nil }
            to = z
            place = "In " + called(m[4])
        }
        var there = Calendar(identifier: .gregorian), here = there
        there.timeZone = from
        here.timeZone = to
        guard let at = there.date(bySettingHour: hour, minute: minute, second: 0, of: now()) else { return nil }
        let a = there.dateComponents([.year, .month, .day], from: at), b = here.dateComponents([.year, .month, .day], from: at)
        let shift = a == b ? "" : (b.year!, b.month!, b.day!) > (a.year!, a.month!, a.day!) ? ", the next day" : ", the day before"
        return Answer(text: format(at, "jmm", to), detail: "\(place)\(shift), when it’s \(format(at, "jmm", from)) in \(called(m[3]))")
    }

    // MARK: Dates

    private static let holidays: [String: (Int, Int)] = [
        "christmas": (12, 25), "christmas eve": (12, 24), "new year": (1, 1), "new years": (1, 1), "new year's": (1, 1),
        "new year's eve": (12, 31), "new years eve": (12, 31), "valentine's day": (2, 14), "valentines day": (2, 14), "valentines": (2, 14), "halloween": (10, 31),
    ]

    /// "march 3", "3 march 2027", "2027-03-03", "christmas". Without a year: the next one (or the last, looking back).
    private func date(_ s: String, back: Bool, _ cal: Calendar) -> Date? {
        let today = cal.startOfDay(for: now())
        func near(_ month: Int, _ day: Int) -> Date? {
            let year = cal.component(.year, from: today)
            let all = (year - 4...year + 4).compactMap { y -> Date? in
                let d = cal.date(from: DateComponents(year: y, month: month, day: day))
                return d.flatMap { cal.component(.day, from: $0) == day ? $0 : nil }  // Feb 29
            }
            return back ? all.last { $0 <= today } : all.first { $0 >= today }
        }
        if let h = AnswersProvider.holidays[s] { return near(h.0, h.1) }
        let clean = s.replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "([0-9])(st|nd|rd|th)\\b", with: "$1", options: .regularExpression)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = cal.timeZone
        for (pattern, hasYear) in [("yyyy-MM-dd", true), ("MMM d yyyy", true), ("d MMM yyyy", true), ("MMM d", false), ("d MMM", false)] {
            f.dateFormat = pattern
            f.isLenient = false
            guard let d = f.date(from: clean) else { continue }
            if hasYear { return cal.component(.year, from: d) >= 1000 ? d : nil }
            let c = cal.dateComponents([.month, .day], from: d)
            return near(c.month!, c.day!)
        }
        // "feb 29" isn't a date in the year the formatter assumes.
        return clean.range(of: "^(feb(ruary)? 29|29 feb(ruary)?)$", options: .regularExpression) != nil ? near(2, 29) : nil
    }

    private func days(_ q: String) -> Answer? {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = zone
        let today = cal.startOfDay(for: now())
        func long(_ d: Date) -> String { format(d, "EEEEMMMMdyyyy", zone) }
        if let m = parts("(?:how many )?(days|weeks) (?:until|till|til|to|since) (.+)", q) {
            let back = q.contains(" since ")
            guard let d = date(m[1], back: back, cal), let n = cal.dateComponents([.day], from: today, to: d).day else { return nil }
            let count = back ? -n : n
            guard count >= 0 else { return nil }
            if m[0] == "weeks" { return Answer(text: "\(show(Double(count) / 7, digits: 1)) weeks", detail: long(d)) }
            return Answer(text: count == 1 ? "1 day" : "\(show(Double(count))) days", detail: long(d))
        }
        let span = "([0-9]{1,5}) (day|week|month|year)s?"
        let unit: [String: Calendar.Component] = ["day": .day, "week": .weekOfYear, "month": .month, "year": .year]
        if let m = parts(span + " (?:from now|from today)", q) ?? parts("in " + span, q), let n = Int(m[0]), let d = cal.date(byAdding: unit[m[1]]!, value: n, to: today) {
            return Answer(text: long(d), detail: "\(n) \(m[1])\(n == 1 ? "" : "s") from today")
        }
        if let m = parts(span + " ago", q), let n = Int(m[0]), let d = cal.date(byAdding: unit[m[1]]!, value: -n, to: today) {
            return Answer(text: long(d), detail: "\(n) \(m[1])\(n == 1 ? "" : "s") ago")
        }
        return nil
    }
}
