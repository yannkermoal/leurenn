import Foundation

/// Calculatrice du lanceur : calculs, pourcentages, unités, devises et dates, en français.
enum Calculator {
    struct Result: Equatable {
        /// Ce que l'on a compris (« 3 h 20 min »).
        let input: String
        /// Le résultat affiché (« 200 min »).
        let value: String
        /// Ce qui est copié (« 200 »).
        let copy: String
        /// Précision sous le résultat (« Dans 45 jours », « Taux BCE du 18/12 »).
        var detail: String = ""
    }

    static func evaluate(_ raw: String) -> Result? {
        let q = raw.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, q.count < 200 else { return nil }
        if let r = DateMath.evaluate(q) { return r }
        if let r = Conversion.evaluate(q) { return r }
        return arithmetic(q)
    }

    // MARK: Calcul

    private static func arithmetic(_ q: String) -> Result? {
        // Il faut au moins un opérateur ou une fonction : « 42 » seul n'est pas un calcul.
        let lower = q.lowercased()
        let hasOperator = lower.dropFirst().contains { "+-*/×÷^%x!".contains($0) }
            || ["sqrt", "racine", "√", "sin", "cos", "tan", "ln", "log", "abs", " de ", " of ", "pi", "π"].contains { lower.contains($0) }
        guard hasOperator, lower.contains(where: \.isNumber) || lower.contains("pi") || lower.contains("π") else { return nil }
        var parser = Parser(lower)
        guard let value = parser.parse(), value.value.isFinite else { return nil }
        let n = value.percent ? value.value / 100 : value.value
        return Result(input: q, value: format(n), copy: plain(n))
    }

    private struct Value {
        var value: Double
        var percent = false
    }

    /// Analyseur récursif : + - × ÷ ^ % !, parenthèses, fonctions, « 20 % de 150 », « 150 + 10 % ».
    private struct Parser {
        private let chars: [Character]
        private var i = 0

        init(_ text: String) {
            // Espaces insécables et séparateurs de milliers.
            chars = Array(text.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " "))
        }

        mutating func parse() -> Value? {
            guard let v = expression() else { return nil }
            skipSpaces()
            return i == chars.count ? v : nil
        }

        private mutating func skipSpaces() { while i < chars.count, chars[i] == " " { i += 1 } }

        private mutating func peek(_ s: String) -> Bool {
            skipSpaces()
            let c = Array(s)
            guard i + c.count <= chars.count, Array(chars[i..<i + c.count]) == c else { return false }
            // Un mot (« de », « pi ») ne doit pas être le début d'un autre mot.
            if let last = c.last, last.isLetter, i + c.count < chars.count, chars[i + c.count].isLetter { return false }
            return true
        }

        private mutating func eat(_ s: String) -> Bool {
            guard peek(s) else { return false }
            i += s.count
            return true
        }

        private mutating func expression() -> Value? {
            guard var left = term() else { return nil }
            while true {
                let plus = eat("+"), minus = !plus && eat("-")
                guard plus || minus else { return left }
                guard let right = term() else { return nil }
                let l = left.percent ? left.value / 100 : left.value
                let r: Double = right.percent ? l * right.value / 100 : right.value
                left = Value(value: plus ? l + r : l - r)
            }
        }

        private mutating func term() -> Value? {
            guard var left = power() else { return nil }
            while true {
                if eat("*") || eat("×") || eat("x") || eat("de") || eat("of") {
                    guard let right = power() else { return nil }
                    left = Value(value: number(left) * number(right))
                } else if eat("/") || eat("÷") || eat(":") {
                    guard let right = power(), number(right) != 0 else { return nil }
                    left = Value(value: number(left) / number(right))
                } else {
                    return left
                }
            }
        }

        private func number(_ v: Value) -> Double { v.percent ? v.value / 100 : v.value }

        private mutating func power() -> Value? {
            guard let base = unary() else { return nil }
            if eat("^") || eat("**") {
                guard let exponent = power() else { return nil }
                return Value(value: pow(number(base), number(exponent)))
            }
            return base
        }

        private mutating func unary() -> Value? {
            if eat("-") { return unary().map { Value(value: -$0.value, percent: $0.percent) } }
            if eat("+") { return unary() }
            if eat("√") { return unary().map { Value(value: sqrt(number($0))) } }
            return postfix()
        }

        private mutating func postfix() -> Value? {
            guard var v = primary() else { return nil }
            while true {
                if eat("%") {
                    v.percent = true
                } else if eat("!") {
                    let n = number(v)
                    guard n >= 0, n <= 170, n == n.rounded() else { return nil }
                    v = Value(value: (1...max(1, Int(n))).reduce(1.0) { $0 * Double($1) })
                } else {
                    return v
                }
            }
        }

        private mutating func primary() -> Value? {
            skipSpaces()
            if eat("(") {
                guard let v = expression(), eat(")") else { return nil }
                return v
            }
            if eat("pi") || eat("π") { return Value(value: .pi) }
            let functions: [(String, (Double) -> Double)] = [
                ("sqrt", sqrt), ("racine", sqrt), ("sin", { sin($0 * .pi / 180) }), ("cos", { cos($0 * .pi / 180) }),
                ("tan", { tan($0 * .pi / 180) }), ("ln", log), ("log", log10), ("abs", abs),
                ("arrondi", { $0.rounded() }), ("round", { $0.rounded() }),
            ]
            for (name, f) in functions where peek(name) {
                i += name.count
                guard let v = primary() else { return nil }
                return Value(value: f(number(v)))
            }
            return literal()
        }

        /// Nombre : « 1 234,5 », « 1234.5 », « 2e3 ».
        private mutating func literal() -> Value? {
            skipSpaces()
            var text = ""
            var sawDecimal = false
            while i < chars.count {
                let c = chars[i]
                if c.isNumber {
                    text.append(c)
                    i += 1
                } else if (c == "," || c == "."), !sawDecimal, i + 1 < chars.count, chars[i + 1].isNumber {
                    sawDecimal = true
                    text.append(".")
                    i += 1
                } else if c == " ", !sawDecimal, !text.isEmpty, i + 3 < chars.count + 0,
                          chars[(i + 1)...].prefix(3).allSatisfy(\.isNumber),
                          i + 4 >= chars.count || !chars[i + 4].isNumber {
                    i += 1 // séparateur de milliers « 1 234 »
                } else {
                    break
                }
            }
            if !text.isEmpty, i + 1 < chars.count, chars[i] == "e", chars[i + 1].isNumber || chars[i + 1] == "-" {
                let start = i
                i += 1
                var exp = chars[i] == "-" ? "-" : ""
                if chars[i] == "-" { i += 1 }
                while i < chars.count, chars[i].isNumber { exp.append(chars[i]); i += 1 }
                if exp.isEmpty || exp == "-" { i = start } else { text += "e" + exp }
            }
            guard let value = Double(text) else { return nil }
            return Value(value: value)
        }
    }

    // MARK: Format

    static func format(_ n: Double, maxDigits: Int = 10, minDigits: Int = 0) -> String {
        if n != 0, abs(n) >= 1e15 || abs(n) < 1e-9 {
            let text = String(format: "%.6g", n)
            return AppLanguage.isEnglish ? text : text.replacingOccurrences(of: ".", with: ",")
        }
        let f = NumberFormatter()
        f.locale = Locale(identifier: AppLanguage.isEnglish ? "en_US" : "fr_FR")
        f.numberStyle = .decimal
        f.maximumFractionDigits = maxDigits
        f.minimumFractionDigits = minDigits
        return f.string(from: NSNumber(value: n)) ?? "\(n)"
    }

    /// Valeur à copier : sans séparateur de milliers, virgule décimale.
    static func plain(_ n: Double, maxDigits: Int = 10, minDigits: Int = 0) -> String {
        format(n, maxDigits: maxDigits, minDigits: minDigits).replacingOccurrences(of: "\u{202F}", with: "").replacingOccurrences(of: "\u{00A0}", with: "")
            .replacingOccurrences(of: " ", with: "")
    }
}

// MARK: - Unités et devises

enum Conversion {
    private struct Unit {
        let dimension: String
        let factor: Double
        let symbol: String
    }

    private static let units: [String: Unit] = {
        var u: [String: Unit] = [:]
        func add(_ names: [String], _ dim: String, _ factor: Double) {
            for n in names { u[n] = Unit(dimension: dim, factor: factor, symbol: names[0]) }
        }
        add(["km", "kilomètre", "kilomètres", "kilometre", "kilometres"], "longueur", 1000)
        add(["m", "mètre", "mètres", "metre", "metres"], "longueur", 1)
        add(["cm", "centimètre", "centimètres"], "longueur", 0.01)
        add(["mm", "millimètre", "millimètres"], "longueur", 0.001)
        add(["mi", "mile", "miles"], "longueur", 1609.344)
        add(["ft", "pied", "pieds", "feet", "foot"], "longueur", 0.3048)
        add(["in", "pouce", "pouces", "inch", "inches", "\""], "longueur", 0.0254)
        add(["yd", "yard", "yards"], "longueur", 0.9144)
        add(["t", "tonne", "tonnes"], "masse", 1_000_000)
        add(["kg", "kilo", "kilos", "kilogramme", "kilogrammes"], "masse", 1000)
        add(["g", "gramme", "grammes"], "masse", 1)
        add(["mg", "milligramme", "milligrammes"], "masse", 0.001)
        add(["lb", "lbs", "livre", "livres", "pound", "pounds"], "masse", 453.59237)
        add(["oz", "once", "onces", "ounce", "ounces"], "masse", 28.349523125)
        add(["ms", "milliseconde", "millisecondes"], "temps", 0.001)
        add(["s", "sec", "seconde", "secondes"], "temps", 1)
        add(["min", "minute", "minutes", "mn"], "temps", 60)
        add(["h", "heure", "heures", "hr", "hrs", "hour", "hours"], "temps", 3600)
        add(["j", "jour", "jours", "day", "days"], "temps", 86400)
        add(["sem", "semaine", "semaines", "week", "weeks"], "temps", 604_800)
        add(["mois"], "temps", 2_629_800)
        add(["an", "ans", "année", "années", "year", "years"], "temps", 31_557_600)
        add(["o", "octet", "octets", "b", "byte", "bytes"], "données", 1)
        add(["ko", "kb"], "données", 1e3)
        add(["mo", "mb"], "données", 1e6)
        add(["go", "gb"], "données", 1e9)
        add(["to", "tb"], "données", 1e12)
        add(["kio", "kib"], "données", 1024)
        add(["mio", "mib"], "données", 1_048_576)
        add(["gio", "gib"], "données", 1_073_741_824)
        add(["l", "litre", "litres", "liter", "liters"], "volume", 1)
        add(["cl", "centilitre", "centilitres"], "volume", 0.01)
        add(["ml", "millilitre", "millilitres"], "volume", 0.001)
        add(["gal", "gallon", "gallons"], "volume", 3.785411784)
        add(["km/h", "kmh"], "vitesse", 1 / 3.6)
        add(["m/s"], "vitesse", 1)
        add(["mph"], "vitesse", 0.44704)
        add(["nœud", "nœuds", "noeud", "noeuds", "kn", "kt"], "vitesse", 0.514444)
        add(["°c", "c", "celsius"], "température", 1)
        add(["°f", "f", "fahrenheit"], "température", 1)
        add(["k", "kelvin"], "température", 1)
        return u
    }()

    /// Unité plus petite pour « 3 h 20 », « 1 m 80 », « 5 ft 11 ».
    private static let smaller: [String: String] = ["h": "min", "min": "s", "j": "h", "m": "cm", "km": "m",
                                                     "kg": "g", "ft": "in", "lb": "oz", "l": "cl"]

    private static let currencyAliases: [String: String] = [
        "€": "EUR", "eur": "EUR", "euro": "EUR", "euros": "EUR",
        "$": "USD", "usd": "USD", "dollar": "USD", "dollars": "USD", "us$": "USD",
        "£": "GBP", "gbp": "GBP", "¥": "JPY", "jpy": "JPY", "yen": "JPY", "yens": "JPY",
        "chf": "CHF", "franc suisse": "CHF", "francs suisses": "CHF", "cad": "CAD", "aud": "AUD", "cny": "CNY",
        "yuan": "CNY", "sek": "SEK", "nok": "NOK", "dkk": "DKK", "pln": "PLN", "czk": "CZK", "huf": "HUF",
        "ron": "RON", "try": "TRY", "inr": "INR", "brl": "BRL", "mxn": "MXN", "krw": "KRW", "sgd": "SGD",
        "hkd": "HKD", "nzd": "NZD", "zar": "ZAR", "ils": "ILS", "thb": "THB", "isk": "ISK", "idr": "IDR",
        "php": "PHP", "myr": "MYR",
    ]

    static func evaluate(_ q: String) -> Calculator.Result? {
        let lower = q.lowercased()
        // « X en Y », « X in Y », « X → Y »
        guard let range = lower.range(of: #"\s+(en|in|to|vers)\s+|\s*(→|->|=>)\s*"#, options: .regularExpression,
                                      range: lower.index(after: lower.startIndex)..<lower.endIndex) else { return nil }
        let left = String(lower[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
        let target = String(lower[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        guard !left.isEmpty, !target.isEmpty else { return nil }
        if let r = currency(left, target, original: q) { return r }
        return units(left, target)
    }

    // MARK: Unités

    private static func units(_ left: String, _ target: String) -> Calculator.Result? {
        guard let to = units[target] else { return nil }
        // Paires « nombre unité » : « 3 h 20 », « 1,5 km », « 5ft 11in ».
        let pattern = #"(-?\d+(?:[.,]\d+)?)\s*([a-zA-Zéèûôœ°/"]+)?"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = left as NSString
        let matches = regex.matches(in: left, range: NSRange(location: 0, length: ns.length))
        // Tout le texte doit être couvert par les paires.
        let covered = matches.reduce(0) { $0 + $1.range.length }
        let spaces = left.filter { $0 == " " }.count
        guard !matches.isEmpty, covered + spaces >= ns.length else { return nil }
        var total = 0.0, previous: String?, dimension: String?, parts: [String] = []
        for m in matches {
            guard let n = Double(ns.substring(with: m.range(at: 1)).replacingOccurrences(of: ",", with: ".")) else { return nil }
            var name = m.range(at: 2).location != NSNotFound ? ns.substring(with: m.range(at: 2)) : nil
            if name == nil, let p = previous { name = smaller[p] }
            guard let unitName = name, let unit = units[unitName] else { return nil }
            if let d = dimension, d != unit.dimension { return nil }
            dimension = unit.dimension
            if unit.dimension == "température" {
                guard matches.count == 1 else { return nil }
                total = toKelvin(n, unit.symbol)
            } else {
                total += n * unit.factor
            }
            previous = unit.symbol
            parts.append("\(Calculator.format(n)) \(unit.symbol)")
        }
        guard dimension == to.dimension else { return nil }
        let value = to.dimension == "température" ? fromKelvin(total, to.symbol) : total / to.factor
        let display = ["mo": String(localized: "Mo"), "go": String(localized: "Go"), "to": String(localized: "To"),
                       "o": String(localized: "octets"), "mio": String(localized: "Mio"), "gio": String(localized: "Gio"),
                       "l": "L"][to.symbol] ?? to.symbol
        var shown = "\(Calculator.format(value, maxDigits: 4)) \(display)"
        // « 200 min » → aussi « 3 h 20 min » pour les durées.
        var detail = ""
        if to.dimension == "temps", !["s", "ms", "min"].contains(to.symbol), value.truncatingRemainder(dividingBy: 1) != 0 {
            detail = DurationText.format(seconds: total)
        }
        if to.dimension == "température" { shown = shown.replacingOccurrences(of: "°c", with: "°C").replacingOccurrences(of: "°f", with: "°F") }
        return Calculator.Result(input: String(localized: "\(parts.joined(separator: " ")) en \(to.symbol)"), value: shown,
                                 copy: Calculator.plain(value, maxDigits: 4), detail: detail)
    }

    private static func toKelvin(_ v: Double, _ unit: String) -> Double {
        switch unit { case "°c": return v + 273.15; case "°f": return (v - 32) * 5 / 9 + 273.15; default: return v }
    }

    private static func fromKelvin(_ v: Double, _ unit: String) -> Double {
        switch unit { case "°c": return v - 273.15; case "°f": return (v - 273.15) * 9 / 5 + 32; default: return v }
    }

    // MARK: Devises

    private static func currency(_ left: String, _ target: String, original: String) -> Calculator.Result? {
        guard let to = currencyAliases[target] ?? (target.count == 3 ? target.uppercased() : nil),
              Rates.known.contains(to) || currencyAliases[target] != nil else { return nil }
        // « 150 € », « 150€ », « €150 », « 150 eur », « 1 500,50 dollars »
        let pattern = #"^([€$£¥]?)\s*(\d[\d\s\x{202F}\x{00A0}]*(?:[.,]\d+)?)\s*([a-zA-Z€$£¥ ]*)$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: left, range: NSRange(left.startIndex..., in: left)),
              let numberRange = Range(m.range(at: 2), in: left) else { return nil }
        let prefix = Range(m.range(at: 1), in: left).map { String(left[$0]) } ?? ""
        let suffix = Range(m.range(at: 3), in: left).map { String(left[$0]).trimmingCharacters(in: .whitespaces) } ?? ""
        let symbol = prefix.isEmpty ? suffix : prefix
        guard !symbol.isEmpty, let from = currencyAliases[symbol] ?? (symbol.count == 3 ? symbol.uppercased() : nil) else { return nil }
        let digits = String(left[numberRange]).filter { !$0.isWhitespace && $0 != "\u{202F}" && $0 != "\u{00A0}" }
            .replacingOccurrences(of: ",", with: ".")
        guard let amount = Double(digits) else { return nil }
        let input = String(localized: "\(Calculator.format(amount, maxDigits: 2) + " " + from) en \(to)")
        guard let rates = Rates.current else {
            Rates.load()
            return Calculator.Result(input: input, value: "…", copy: "", detail: String(localized: "Chargement des taux de change de la BCE"))
        }
        guard let a = from == "EUR" ? 1 : rates.values[from], let b = to == "EUR" ? 1 : rates.values[to] else { return nil }
        let value = amount / a * b
        return Calculator.Result(input: input, value: "\(Calculator.format(value, maxDigits: 2, minDigits: 2)) \(to)",
                                 copy: Calculator.plain(value, maxDigits: 2, minDigits: 2),
                                 detail: String(localized: "Taux de la Banque centrale européenne du \(rates.dateText)"))
    }
}

/// Taux de change de référence de la BCE (gratuits, sans compte), gardés une journée.
enum Rates {
    struct Table: Codable {
        var values: [String: Double]
        var date: String
        var fetched: Date
        var dateText: String {
            let parts = date.split(separator: "-")
            return parts.count == 3 ? "\(parts[2])/\(parts[1])/\(parts[0])" : date
        }
    }

    static let known: Set<String> = ["EUR", "USD", "JPY", "BGN", "CZK", "DKK", "GBP", "HUF", "PLN", "RON", "SEK", "CHF",
                                     "ISK", "NOK", "TRY", "AUD", "BRL", "CAD", "CNY", "HKD", "IDR", "ILS", "INR", "KRW",
                                     "MXN", "MYR", "NZD", "PHP", "SGD", "THB", "ZAR"]
    static let didLoad = Notification.Name("TouchPresent.ratesLoaded")
    private static var loading = false

    static var current: Table? {
        guard let data = UserDefaults.standard.data(forKey: "ecbRates"),
              let table = try? JSONDecoder().decode(Table.self, from: data) else { return nil }
        if Date().timeIntervalSince(table.fetched) > 12 * 3600 { load() }
        return table
    }

    static func load() {
        guard !loading, Settings.shared.launcherCurrency else { return }
        loading = true
        var request = URLRequest(url: URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!)
        request.timeoutInterval = 15
        URLSession.shared.dataTask(with: request) { data, _, _ in
            defer { loading = false }
            guard let data, let xml = String(data: data, encoding: .utf8) else { return }
            var values: [String: Double] = [:]
            let regex = try? NSRegularExpression(pattern: #"currency='([A-Z]{3})' rate='([\d.]+)'"#)
            for m in regex?.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) ?? [] {
                if let c = Range(m.range(at: 1), in: xml), let r = Range(m.range(at: 2), in: xml), let v = Double(xml[r]) {
                    values[String(xml[c])] = v
                }
            }
            let date = (try? NSRegularExpression(pattern: #"time='([\d-]+)'"#))?
                .firstMatch(in: xml, range: NSRange(xml.startIndex..., in: xml))
                .flatMap { Range($0.range(at: 1), in: xml) }.map { String(xml[$0]) } ?? ""
            guard !values.isEmpty, let encoded = try? JSONEncoder().encode(Table(values: values, date: date, fetched: Date())) else { return }
            DispatchQueue.main.async {
                UserDefaults.standard.set(encoded, forKey: "ecbRates")
                NotificationCenter.default.post(name: didLoad, object: nil)
            }
        }.resume()
    }
}

enum DurationText {
    /// « 3 h 20 min », « 2 j 4 h ».
    static func format(seconds: Double) -> String {
        var s = Int(seconds.rounded())
        let d = s / 86400; s %= 86400
        let h = s / 3600; s %= 3600
        let m = s / 60; s %= 60
        var parts: [String] = []
        if d > 0 { parts.append(String(localized: "\(d) j")) }
        if h > 0 { parts.append("\(h) h") }
        if m > 0 { parts.append("\(m) min") }
        if s > 0, d == 0 { parts.append("\(s) s") }
        return parts.isEmpty ? "0 s" : parts.joined(separator: " ")
    }
}

// MARK: - Dates

enum DateMath {
    private static let months: [(names: [String], number: Int)] = [
        (["janvier", "janv", "jan"], 1), (["février", "fevrier", "févr", "fevr", "fév", "fev"], 2), (["mars", "mar"], 3),
        (["avril", "avr"], 4), (["mai"], 5), (["juin"], 6), (["juillet", "juil"], 7), (["août", "aout", "aoû"], 8),
        (["septembre", "sept", "sep"], 9), (["octobre", "oct"], 10), (["novembre", "nov"], 11),
        (["décembre", "decembre", "déc", "dec"], 12),
    ]

    private static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.locale = Locale(identifier: "fr_FR")
        c.firstWeekday = 2
        c.minimumDaysInFirstWeek = 4
        return c
    }

    static func evaluate(_ q: String, now: Date = Date()) -> Calculator.Result? {
        let s = q.lowercased().replacingOccurrences(of: "’", with: "'")
            .trimmingCharacters(in: .whitespaces)
        let today = calendar.startOfDay(for: now)

        if ["semaine", "numéro de semaine", "n° de semaine", "quelle semaine"].contains(s) {
            let week = calendar.component(.weekOfYear, from: now)
            return Calculator.Result(input: String(localized: "Semaine en cours"), value: String(localized: "Semaine \(week)"), copy: "\(week)",
                                     detail: long(today))
        }
        // « dans 10 jours », « il y a 3 semaines »
        if let m = match(s, #"^(dans|il y a)\s+(\d+)\s*([a-zéè]+)$"#), let n = Int(m[2]), let unit = unit(m[3]) {
            let date = calendar.date(byAdding: unit, value: m[1] == "dans" ? n : -n, to: today)!
            return result(s, date, today)
        }
        // « jours jusqu'au 25 décembre », « avant noël »
        if let m = match(s, #"^(?:(?:nombre de )?jours?\s+)?(?:jusqu'?(?:à|au|a)|avant(?: le)?)\s+(.+)$"#),
           let date = parseDate(m[1], today: today) {
            let days = calendar.dateComponents([.day], from: today, to: date).day ?? 0
            let count = days == 0 ? String(localized: "0 jour")
                : abs(days) > 1 ? String(localized: "\(days) jours") : String(localized: "\(days) jour")
            return Calculator.Result(input: String(localized: "Jours jusqu'au \(long(date))"), value: count,
                                     copy: "\(days)", detail: long(date))
        }
        // « 22 mars + 45 jours », « aujourd'hui - 2 semaines », « + 3 mois »
        if let m = match(s, #"^(.*?)\s*([+-])\s*(\d+)\s*([a-zéè]+)$"#), let n = Int(m[3]), let unit = unit(m[4]) {
            let base = m[1].isEmpty ? today : parseDate(m[1], today: today)
            guard let base else { return nil }
            let date = calendar.date(byAdding: unit, value: m[2] == "+" ? n : -n, to: base)!
            return result(s, date, today)
        }
        // « 25 décembre », « 14/07/2027 », « demain » : jour de la semaine et écart.
        // (« 10/3 » seul reste une division.)
        if s.contains(where: \.isNumber) || ["demain", "hier", "après-demain", "aujourd'hui", "noël", "noel", "nouvel an"].contains(s),
           match(s, #"^\d{1,2}/\d{1,2}$"#) == nil,
           let date = parseDate(s, today: today) {
            return result(s, date, today)
        }
        return nil
    }

    private static func result(_ input: String, _ date: Date, _ today: Date) -> Calculator.Result {
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0
        let detail: String
        switch days {
        case 0: detail = String(localized: "Aujourd'hui")
        case 1: detail = String(localized: "Demain")
        case -1: detail = String(localized: "Hier")
        case let d where d > 0: detail = String(localized: "Dans \(d) jours · semaine \(calendar.component(.weekOfYear, from: date))")
        default: detail = String(localized: "Il y a \(-days) jours")
        }
        let short = DateFormatter()
        short.dateFormat = "dd/MM/yyyy"
        return Calculator.Result(input: input, value: long(date).capitalizedFirst, copy: short.string(from: date), detail: detail)
    }

    private static func long(_ date: Date) -> String {
        let f = DateFormatter()
        if AppLanguage.isEnglish {
            f.locale = Locale(identifier: "en_US")
            f.setLocalizedDateFormatFromTemplate("EEEEdMMMMyyyy")
            return f.string(from: date)
        }
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "EEEE d MMMM yyyy"
        return f.string(from: date)
    }

    private static func unit(_ word: String) -> Calendar.Component? {
        switch word {
        case "j", "jour", "jours", "d", "day", "days": return .day
        case "sem", "semaine", "semaines", "w", "week", "weeks": return .weekOfYear
        case "mois", "month", "months": return .month
        case "an", "ans", "année", "années", "annee", "annees", "year", "years": return .year
        default: return nil
        }
    }

    /// « aujourd'hui », « demain », « 22 mars », « 22 mars 2027 », « 22/03 », « 22/03/2027 », « noël ».
    static func parseDate(_ text: String, today: Date) -> Date? {
        let s = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "le ", with: "")
        switch s {
        case "aujourd'hui", "auj", "today", "maintenant": return today
        case "demain", "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
        case "après-demain", "apres-demain": return calendar.date(byAdding: .day, value: 2, to: today)
        case "hier", "yesterday": return calendar.date(byAdding: .day, value: -1, to: today)
        case "noël", "noel": return upcoming(day: 25, month: 12, today: today)
        case "nouvel an", "jour de l'an": return upcoming(day: 1, month: 1, today: today)
        default: break
        }
        if let m = match(s, #"^(\d{1,2})[/.-](\d{1,2})(?:[/.-](\d{2,4}))?$"#), let d = Int(m[1]), let mo = Int(m[2]) {
            var y = Int(m[3]) ?? 0
            if y > 0, y < 100 { y += 2000 }
            return y > 0 ? make(d, mo, y) : upcoming(day: d, month: mo, today: today)
        }
        if let m = match(s, #"^(?:[a-zé]+\s+)?(\d{1,2})(?:er)?\s+([a-zéèûô.]+)(?:\s+(\d{4}))?$"#), let d = Int(m[1]) {
            let name = m[2].replacingOccurrences(of: ".", with: "")
            guard let month = months.first(where: { $0.names.contains(name) })?.number else { return nil }
            if let y = Int(m[3]) { return make(d, month, y) }
            return upcoming(day: d, month: month, today: today)
        }
        return nil
    }

    /// Prochaine occurrence (cette année, ou l'an prochain si la date est passée).
    private static func upcoming(day: Int, month: Int, today: Date) -> Date? {
        let year = calendar.component(.year, from: today)
        guard let date = make(day, month, year) else { return nil }
        return date < today ? make(day, month, year + 1) : date
    }

    private static func make(_ d: Int, _ m: Int, _ y: Int) -> Date? {
        guard (1...12).contains(m), (1...31).contains(d) else { return nil }
        let date = calendar.date(from: DateComponents(year: y, month: m, day: d))
        return date.flatMap { calendar.component(.day, from: $0) == d ? $0 : nil }
    }

    private static func match(_ s: String, _ pattern: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (0..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }
}

extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
