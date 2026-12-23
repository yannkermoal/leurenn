import AppKit
import CryptoKit
import SwiftUI

// La météo dans le lanceur : « météo Lyon demain » l'affiche sans IA, et l'IA peut la montrer dans ses réponses.
// Elle n'écrit que la ville et le jour ; les chiffres viennent toujours du service météo, jamais du modèle.
//
// Open-Meteo répond sans clé. Apple Weather (WeatherKit) répond avec la clé du compte développeur de la
// personne : Apple n'ouvre WeatherKit aux apps Mac que sur l'App Store, une app distribuée hors App Store
// passe par son service Web.

// MARK: - Le temps qu'il fait

enum Sky: String {
    case clear, partly, cloudy, fog, drizzle, rain, showers, sleet, snow, storm, wind

    var title: String {
        switch self {
        case .clear: return String(localized: "Ciel dégagé")
        case .partly: return String(localized: "Éclaircies")
        case .cloudy: return String(localized: "Couvert")
        case .fog: return String(localized: "Brouillard")
        case .drizzle: return String(localized: "Bruine")
        case .rain: return String(localized: "Pluie")
        case .showers: return String(localized: "Averses")
        case .sleet: return String(localized: "Pluie verglaçante ou neige fondue")
        case .snow: return String(localized: "Neige")
        case .storm: return String(localized: "Orages")
        case .wind: return String(localized: "Vent fort")
        }
    }

    func symbol(day: Bool = true) -> String {
        switch self {
        case .clear: return day ? "sun.max.fill" : "moon.stars.fill"
        case .partly: return day ? "cloud.sun.fill" : "cloud.moon.fill"
        case .cloudy: return "cloud.fill"
        case .fog: return "cloud.fog.fill"
        case .drizzle: return "cloud.drizzle.fill"
        case .rain: return "cloud.rain.fill"
        case .showers: return day ? "cloud.sun.rain.fill" : "cloud.moon.rain.fill"
        case .sleet: return "cloud.sleet.fill"
        case .snow: return "cloud.snow.fill"
        case .storm: return "cloud.bolt.rain.fill"
        case .wind: return "wind"
        }
    }

    var isWet: Bool { [.drizzle, .rain, .showers, .sleet, .storm].contains(self) }

    /// Codes de l'Organisation météorologique mondiale (Open-Meteo).
    init(wmo code: Int) {
        switch code {
        case 0: self = .clear
        case 1, 2: self = .partly
        case 45, 48: self = .fog
        case 51, 53, 55: self = .drizzle
        case 56, 57, 66, 67: self = .sleet
        case 61, 63, 65: self = .rain
        case 71, 73, 75, 77, 85, 86: self = .snow
        case 80, 81, 82: self = .showers
        case 95, 96, 99: self = .storm
        default: self = .cloudy
        }
    }

    /// Codes de WeatherKit.
    init(apple code: String) {
        switch code {
        case "Clear", "MostlyClear", "Hot": self = .clear
        case "PartlyCloudy", "Frigid": self = .partly
        case "Foggy", "Fog", "Haze", "Smoke", "Smoky", "Dust", "BlowingDust": self = .fog
        case "Drizzle": self = .drizzle
        case "Rain", "HeavyRain", "TropicalStorm", "Hurricane": self = .rain
        case "Showers", "ScatteredShowers", "SunShowers": self = .showers
        case "Sleet", "FreezingRain", "FreezingDrizzle", "WintryMix", "MixedRainAndSleet", "MixedRainAndSnow", "MixedRainfall", "MixedSnowAndSleet", "Hail": self = .sleet
        case "Snow", "HeavySnow", "SnowShowers", "ScatteredSnowShowers", "Flurries", "SunFlurries", "Blizzard", "BlowingSnow": self = .snow
        case "Breezy", "Windy": self = .wind
        default: self = code.contains("hunderstorm") || code == "StrongStorms" || code == "Tornado" ? .storm : .cloudy
        }
    }
}

struct WeatherReport {
    struct Now { let temperature, feels, wind, humidity: Double; let sky: Sky; let day: Bool }
    struct Hour: Identifiable { let date: Date; let temperature: Double; let rain: Double; let sky: Sky; let day: Bool; var id: Date { date } }
    struct Day: Identifiable {
        let date: Date; let low, high, rain, amount: Double; let sky: Sky
        let sunrise, sunset: Date?; let uv: Double?
        var id: Date { date }
    }
    let place: WeatherPlace
    let now: Now
    let hours: [Hour]
    let days: [Day]
    let source: WeatherSource
    let read: Date

    var calendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = place.zone
        return calendar
    }

    /// Heures à venir du jour : les 24 prochaines pour aujourd'hui, la journée entière sinon.
    func hours(of day: Int) -> [Hour] {
        guard days.indices.contains(day) else { return [] }
        if day == 0 { return Array(hours.filter { $0.date > read.addingTimeInterval(-3600) }.prefix(24)) }
        return hours.filter { calendar.isDate($0.date, inSameDayAs: days[day].date) }
    }

    func name(of day: Int, long: Bool = false) -> String {
        if day == 0 { return String(localized: "Aujourd'hui") }
        if day == 1 { return String(localized: "Demain") }
        var style = Date.FormatStyle(timeZone: place.zone).weekday(long ? .wide : .abbreviated)
        if long { style = style.day().month(.wide) }
        style.locale = Locale(identifier: AppLanguage.isEnglish ? "en" : "fr")
        let name = days[day].date.formatted(style)
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    func hour(_ date: Date) -> String {
        let h = calendar.component(.hour, from: date)
        guard AppLanguage.isEnglish else { return "\(h)\u{00A0}h" }
        return "\(h % 12 == 0 ? 12 : h % 12)\u{00A0}\(h < 12 ? "AM" : "PM")"
    }

    /// Ce qu'il faut retenir, en une phrase.
    func advice(for day: Int) -> String {
        let ahead = day == 0 ? hours(of: 0) : hours(of: day).filter { (7...22).contains(calendar.component(.hour, from: $0.date)) }
        func percent(_ hour: Hour) -> String { "\(Int((hour.rain * 100).rounded()))\u{00A0}%" }
        // L'heure donnée est la première où la pluie devient probable, pas la pire de la journée.
        if let snow = ahead.first(where: { $0.sky == .snow && $0.rain >= 0.4 }) { return String(localized: "Neige probable vers \(hour(snow.date)) (\(percent(snow))).") }
        if let storm = ahead.first(where: { $0.sky == .storm && $0.rain >= 0.4 }) { return String(localized: "Orages possibles vers \(hour(storm.date)) (\(percent(storm))).") }
        if let rain = ahead.first(where: { $0.rain >= 0.5 }) {
            if day == 0, rain.id == ahead.first?.id, now.sky.isWet { return String(localized: "Il pleut en ce moment : prenez un parapluie.") }
            return String(localized: "Prenez un parapluie : pluie probable vers \(hour(rain.date)) (\(percent(rain))).")
        }
        if let maybe = ahead.max(by: { $0.rain < $1.rain }), maybe.rain >= 0.25 {
            return String(localized: "Petit risque de pluie vers \(hour(maybe.date)) (\(percent(maybe))).")
        }
        if days.indices.contains(day), days[day].low <= 0 { return String(localized: "Pas de pluie prévue, mais il gèle : \(Temperature.text(days[day].low)) au plus froid.") }
        if days.indices.contains(day), days[day].high >= 32 { return String(localized: "Pas de pluie prévue, forte chaleur : \(Temperature.text(days[day].high)) au plus chaud.") }
        return day == 0 ? String(localized: "Pas de pluie prévue dans les prochaines 24 heures.") : String(localized: "Pas de pluie prévue ce jour-là.")
    }

    /// Une ligne pour le lanceur, ou pour une réponse copiée.
    func summary(day: Int) -> String {
        guard days.indices.contains(day) else { return "" }
        let d = days[day], span = "\(Temperature.text(d.low)) / \(Temperature.text(d.high))"
        return day == 0 ? "\(Temperature.text(now.temperature)), \(now.sky.title) · \(span)" : "\(name(of: day)) : \(d.sky.title), \(span)"
    }
}

/// Degrés Celsius ou Fahrenheit, kilomètres ou miles : selon la région réglée sur le Mac.
enum Temperature {
    static var usesFahrenheit = Locale.current.measurementSystem == .us
    static func text(_ celsius: Double) -> String {
        let value = Int((usesFahrenheit ? celsius * 9 / 5 + 32 : celsius).rounded())
        return "\(value)°"
    }
    static func wind(_ kmh: Double) -> String {
        usesFahrenheit ? "\(Int((kmh / 1.609).rounded())) mph" : "\(Int(kmh.rounded()))\u{00A0}km/h"
    }
}

struct WeatherPlace: Codable, Equatable {
    let name: String
    let region: String
    let country: String
    let latitude, longitude: Double
    let timezone: String
    var zone: TimeZone { TimeZone(identifier: timezone) ?? .current }
    var detail: String { [region == name ? "" : region, country].filter { !$0.isEmpty }.joined(separator: ", ") }
}

// MARK: - La demande

struct WeatherQuery: Equatable {
    /// Vide : la ville par défaut.
    var city: String
    /// 0 : aujourd'hui.
    var day = 0

    /// Bloc écrit par l'IA : « ville: Lyon » puis « jour: demain ».
    init(block: String) {
        city = ""
        for line in block.components(separatedBy: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = Fuzzy.fold(line[..<colon].trimmingCharacters(in: .whitespaces))
            let value = line[line.index(after: colon)...].trimmingCharacters(in: CharacterSet(charactersIn: " \t\"'«»"))
            if ["ville", "city", "lieu"].contains(key) { city = value }
            if ["jour", "day", "date"].contains(key) { day = Self.day(value) ?? 0 }
        }
    }

    /// Saisie du lanceur : « météo Lyon demain », « weather in Paris », « quel temps fait-il à Nice ». Nil si ce n'en est pas une.
    init?(typed: String) {
        let text = typed.trimmingCharacters(in: CharacterSet(charactersIn: " ?!."))
        let patterns = [
            "^(?:(?:quelle est|affiche|donne[- ]moi|montre[- ]moi|show me|what'?s|what is)\\s+)?(?:la\\s+|the\\s+)?(?:m[ée]t[ée]o|weather)(?:\\s+(.*))?$",
            "^quel\\s+temps\\s*(?:(?:il\\s+)?(?:fait|fera|va|y a)[- ]?(?:t[- ])?(?:il|faire)?(?:\\s+faire)?)?(?:\\s+(.*))?$",
        ]
        var rest: String?
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { continue }
            rest = Range(match.range(at: 1), in: text).map { String(text[$0]) } ?? ""
            break
        }
        guard var place = rest else { return nil }
        // Le jour, où qu'il soit : « demain à Lyon », « Lyon samedi ».
        for (word, offset) in Self.words {
            guard let range = place.range(of: "(^|\\s)(pour |de |on |this |ce )?\(word)(?=\\s|$)", options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]) else { continue }
            day = offset()
            place.removeSubrange(range)
            break
        }
        place = place.trimmingCharacters(in: .whitespaces)
        while let range = place.range(of: "^(à|a|au|aux|de|du|des|d'|sur|pour|en|in|at|for|la ville de)(\\s+|(?<='))", options: [.regularExpression, .caseInsensitive]) { place.removeSubrange(range) }
        city = place.trimmingCharacters(in: .whitespaces)
        // Une phrase entière n'est pas un nom de ville : elle revient à l'IA.
        guard city.split(separator: " ").count <= 5, city.count <= 60 else { return nil }
    }

    private static let words: [(String, () -> Int)] = {
        var list: [(String, () -> Int)] = [("apr[eè]s[- ]demain", { 2 }), ("day after tomorrow", { 2 }), ("demain", { 1 }), ("tomorrow", { 1 }),
                                           ("aujourd'hui", { 0 }), ("today", { 0 }), ("maintenant", { 0 }), ("now", { 0 }), ("ce soir", { 0 }), ("tonight", { 0 }),
                                           ("week[- ]?end", { until(7) })]
        for (i, names) in [["dimanche", "sunday"], ["lundi", "monday"], ["mardi", "tuesday"], ["mercredi", "wednesday"], ["jeudi", "thursday"], ["vendredi", "friday"], ["samedi", "saturday"]].enumerated() {
            for name in names { list.append((name, { until(i + 1) })) }
        }
        return list
    }()

    /// Jours d'ici au prochain jour de semaine donné (1 : dimanche… 7 : samedi) ; 0 si c'est aujourd'hui.
    static func until(_ weekday: Int, from now: Date = Date()) -> Int { (weekday - Calendar.current.component(.weekday, from: now) + 7) % 7 }

    static func day(_ text: String) -> Int? {
        if let n = Int(text) { return (0...6).contains(n) ? n : nil }
        for (word, offset) in words where text.range(of: word, options: [.regularExpression, .caseInsensitive, .diacriticInsensitive]) != nil { return offset() }
        let parser = DateFormatter()
        parser.locale = Locale(identifier: "en_US_POSIX"); parser.dateFormat = "yyyy-MM-dd"
        guard let date = parser.date(from: text),
              let n = Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: Date()), to: date).day else { return nil }
        return (0...6).contains(n) ? n : nil
    }
}

// MARK: - Les services

enum WeatherSource: String {
    case openMeteo, apple
    var title: String { self == .apple ? "Apple Weather" : "Open-Meteo" }
}

struct WeatherFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
final class WeatherStore: ObservableObject {
    static let shared = WeatherStore()

    /// Météo dans le lanceur et dans les réponses de l'IA (activée par défaut).
    nonisolated static var enabled: Bool { UserDefaults.standard.object(forKey: "weatherEnabled") as? Bool ?? true }
    nonisolated static var source: WeatherSource {
        WeatherSource(rawValue: UserDefaults.standard.string(forKey: "weatherSource") ?? "").flatMap { $0 == .apple && !AppleWeather.ready ? nil : $0 } ?? .openMeteo
    }
    nonisolated static var defaultCity: String { UserDefaults.standard.string(forKey: "weatherCity") ?? "" }

    enum State { case loading, ready(WeatherReport), failed(String) }
    @Published private(set) var states: [String: State] = [:]
    /// Remplace le réseau dans les essais hors ligne : adresse → réponse.
    nonisolated(unsafe) static var override: ((URLRequest) async throws -> Data)?

    nonisolated static func key(_ city: String) -> String {
        let name = city.isEmpty ? defaultCity : city
        return name.isEmpty ? "" : Fuzzy.fold(name) + "|" + source.rawValue
    }

    /// Relevé de moins de dix minutes : pas de nouvel appel.
    func state(_ city: String) -> State? { states[Self.key(city)] }
    func report(_ city: String) -> WeatherReport? {
        if case .ready(let report) = state(city) { return report }
        return nil
    }

    /// Relevé déjà affiché, lisible depuis n'importe quel fil.
    nonisolated static func known(_ city: String, fresh: Bool = false) -> WeatherReport? {
        lock.lock(); defer { lock.unlock() }
        return reports[key(city)].flatMap { fresh && Date().timeIntervalSince($0.read) >= 600 ? nil : $0 }
    }
    nonisolated(unsafe) private static var reports: [String: WeatherReport] = [:]
    nonisolated private static let lock = NSLock()

    func load(_ city: String, remember: Bool = true) async {
        let key = Self.key(city), name = city.isEmpty ? Self.defaultCity : city
        guard !name.isEmpty else { return }
        switch states[key] {
        case .loading: return
        case .ready(let report) where Date().timeIntervalSince(report.read) < 600:
            if remember { Self.keep(name) }
            return
        default: break
        }
        states[key] = .loading
        do {
            let place = try await Self.find(name)
            let report = try await Self.source == .apple ? AppleWeather.report(place) : OpenMeteo.report(place)
            states[key] = .ready(report)
            Self.lock.withLock { Self.reports[key] = report }
            if remember { Self.keep(name) }
        } catch {
            states[key] = .failed((error as? WeatherFailure)?.message ?? String(localized: "Météo injoignable : \(error.localizedDescription)"))
        }
    }

    /// La première ville demandée devient la ville par défaut ; elle se change ensuite dans les réglages.
    nonisolated private static func keep(_ name: String) {
        if defaultCity.isEmpty { UserDefaults.standard.set(name, forKey: "weatherCity") }
    }

    func retry(_ city: String) {
        states[Self.key(city)] = nil
        Task { await load(city) }
    }

    nonisolated static func fetch(_ request: URLRequest) async throws -> (Data, Int) {
        if let override { return (try await override(request), 200) }
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    /// Coordonnées d'une ville. « Lyon, France » : ce qui suit la virgule départage les homonymes.
    nonisolated static func find(_ name: String) async throws -> WeatherPlace {
        let parts = name.components(separatedBy: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard let city = parts.first else { throw WeatherFailure(message: String(localized: "Quelle ville ?")) }
        var address = URLComponents(string: "https://geocoding-api.open-meteo.com/v1/search")!
        address.queryItems = [URLQueryItem(name: "name", value: city), URLQueryItem(name: "count", value: "10"),
                              URLQueryItem(name: "language", value: AppLanguage.isEnglish ? "en" : "fr"), URLQueryItem(name: "format", value: "json")]
        struct Answer: Decodable {
            struct Place: Decodable { let name: String; let latitude, longitude: Double; let country, country_code, admin1, timezone: String? }
            let results: [Place]?
        }
        let (data, status) = try await fetch(URLRequest(url: address.url!, timeoutInterval: 15))
        guard status == 200 else { throw WeatherFailure(message: String(localized: "Recherche de la ville impossible (erreur \(status)).")) }
        let found = try JSONDecoder().decode(Answer.self, from: data).results ?? []
        let hint = parts.count > 1 ? Fuzzy.fold(parts.last!) : ""
        let match = found.first { place in
            !hint.isEmpty && [place.country, place.country_code, place.admin1].compactMap { $0 }.map { Fuzzy.fold($0) }.contains(hint)
        } ?? found.first
        guard let match else { throw WeatherFailure(message: String(localized: "Ville introuvable : « \(name) ».")) }
        return WeatherPlace(name: match.name, region: match.admin1 ?? "", country: match.country ?? "", latitude: match.latitude, longitude: match.longitude,
                            timezone: match.timezone ?? TimeZone.current.identifier)
    }
}

enum OpenMeteo {
    private struct Answer: Decodable {
        struct Current: Decodable { let temperature_2m, apparent_temperature, wind_speed_10m, relative_humidity_2m: Double; let weather_code, is_day: Int }
        struct Hourly: Decodable { let time: [Double]; let temperature_2m, precipitation_probability: [Double?]; let weather_code, is_day: [Int?] }
        struct Daily: Decodable {
            let time: [Double]; let weather_code: [Int?]
            let temperature_2m_max, temperature_2m_min, precipitation_probability_max, precipitation_sum, sunrise, sunset, uv_index_max: [Double?]
        }
        let current: Current; let hourly: Hourly; let daily: Daily
    }

    static func report(_ place: WeatherPlace) async throws -> WeatherReport {
        var address = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        address.queryItems = [
            // Deux décimales : la ville, pas l'adresse.
            URLQueryItem(name: "latitude", value: String(format: "%.2f", place.latitude)), URLQueryItem(name: "longitude", value: String(format: "%.2f", place.longitude)),
            URLQueryItem(name: "current", value: "temperature_2m,apparent_temperature,weather_code,is_day,wind_speed_10m,relative_humidity_2m"),
            URLQueryItem(name: "hourly", value: "temperature_2m,weather_code,precipitation_probability,is_day"),
            URLQueryItem(name: "daily", value: "weather_code,temperature_2m_max,temperature_2m_min,precipitation_probability_max,precipitation_sum,sunrise,sunset,uv_index_max"),
            URLQueryItem(name: "timezone", value: place.timezone), URLQueryItem(name: "forecast_days", value: "7"), URLQueryItem(name: "timeformat", value: "unixtime"),
        ]
        let (data, status) = try await WeatherStore.fetch(URLRequest(url: address.url!, timeoutInterval: 15))
        guard status == 200 else { throw WeatherFailure(message: String(localized: "Open-Meteo ne répond pas (erreur \(status)).")) }
        let answer = try JSONDecoder().decode(Answer.self, from: data)
        let c = answer.current, h = answer.hourly, d = answer.daily
        let hours = h.time.indices.compactMap { i -> WeatherReport.Hour? in
            guard let t = h.temperature_2m[i] else { return nil }
            return .init(date: Date(timeIntervalSince1970: h.time[i]), temperature: t, rain: (h.precipitation_probability[i] ?? 0) / 100, sky: Sky(wmo: h.weather_code[i] ?? 3), day: h.is_day[i] != 0)
        }
        let days = d.time.indices.compactMap { i -> WeatherReport.Day? in
            guard let low = d.temperature_2m_min[i], let high = d.temperature_2m_max[i] else { return nil }
            return .init(date: Date(timeIntervalSince1970: d.time[i]), low: low, high: high, rain: (d.precipitation_probability_max[i] ?? 0) / 100, amount: d.precipitation_sum[i] ?? 0,
                         sky: Sky(wmo: d.weather_code[i] ?? 3), sunrise: d.sunrise[i].map(Date.init(timeIntervalSince1970:)), sunset: d.sunset[i].map(Date.init(timeIntervalSince1970:)), uv: d.uv_index_max[i])
        }
        guard !days.isEmpty else { throw WeatherFailure(message: String(localized: "Open-Meteo n'a pas de prévision pour cette ville.")) }
        return WeatherReport(place: place, now: .init(temperature: c.temperature_2m, feels: c.apparent_temperature, wind: c.wind_speed_10m, humidity: c.relative_humidity_2m / 100,
                                                      sky: Sky(wmo: c.weather_code), day: c.is_day != 0),
                             hours: hours, days: days, source: .openMeteo, read: Date())
    }
}

/// Apple Weather par le service Web de WeatherKit, avec la clé du compte développeur de la personne (500 000 appels par mois inclus).
enum AppleWeather {
    static var team: String { UserDefaults.standard.string(forKey: "weatherAppleTeam") ?? "" }
    static var service: String { UserDefaults.standard.string(forKey: "weatherAppleService") ?? "" }
    static var keyID: String { UserDefaults.standard.string(forKey: "weatherAppleKeyID") ?? "" }
    static var ready: Bool { !team.isEmpty && !service.isEmpty && !keyID.isEmpty && KeyVault.has(.appleWeather) }
    static let legal = URL(string: "https://weatherkit.apple.com/legal-attribution.html")!

    /// Jeton signé sur ce Mac, valable une demi-heure : la clé privée ne part jamais.
    static func token(pem: String, team: String, service: String, keyID: String, now: Date = Date()) throws -> String {
        func part(_ data: Data) -> String {
            data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
        }
        let key = try P256.Signing.PrivateKey(pemRepresentation: pem)
        let head = try JSONSerialization.data(withJSONObject: ["alg": "ES256", "kid": keyID, "id": "\(team).\(service)"], options: .sortedKeys)
        let issued = Int(now.timeIntervalSince1970)
        let body = try JSONSerialization.data(withJSONObject: ["iss": team, "iat": issued, "exp": issued + 1800, "sub": service], options: .sortedKeys)
        let text = part(head) + "." + part(body)
        return text + "." + part(try key.signature(for: Data(text.utf8)).rawRepresentation)
    }

    private struct Answer: Decodable {
        struct Now: Decodable { let temperature, temperatureApparent, windSpeed, humidity: Double; let conditionCode: String; let daylight: Bool? }
        struct Hourly: Decodable {
            struct Hour: Decodable { let forecastStart: Date; let temperature: Double; let precipitationChance: Double?; let conditionCode: String; let daylight: Bool? }
            let hours: [Hour]
        }
        struct Daily: Decodable {
            struct Day: Decodable {
                let forecastStart: Date; let temperatureMin, temperatureMax: Double; let precipitationChance, precipitationAmount, maxUvIndex: Double?
                let conditionCode: String; let sunrise, sunset: Date?
            }
            let days: [Day]
        }
        let currentWeather: Now; let forecastHourly: Hourly; let forecastDaily: Daily
    }

    static func report(_ place: WeatherPlace) async throws -> WeatherReport {
        guard let pem = KeyVault.read(.appleWeather) else { throw WeatherFailure(message: String(localized: "Clé Apple Weather absente du Trousseau.")) }
        return try await report(place, pem: pem, team: team, service: service, keyID: keyID)
    }

    static func report(_ place: WeatherPlace, pem: String, team: String, service: String, keyID: String) async throws -> WeatherReport {
        guard let token = try? token(pem: pem, team: team, service: service, keyID: keyID) else {
            throw WeatherFailure(message: String(localized: "La clé Apple Weather est illisible : importez de nouveau le fichier .p8."))
        }
        let language = AppLanguage.isEnglish ? "en" : "fr", iso = ISO8601DateFormatter()
        var address = URLComponents(string: String(format: "https://weatherkit.apple.com/api/v1/weather/\(language)/%.2f/%.2f", place.latitude, place.longitude))!
        var calendar = Calendar.current
        calendar.timeZone = place.zone
        let start = calendar.startOfDay(for: Date())
        address.queryItems = [URLQueryItem(name: "dataSets", value: "currentWeather,forecastHourly,forecastDaily"), URLQueryItem(name: "timezone", value: place.timezone),
                              URLQueryItem(name: "hourlyStart", value: iso.string(from: start)), URLQueryItem(name: "hourlyEnd", value: iso.string(from: start.addingTimeInterval(7 * 86_400)))]
        var request = URLRequest(url: address.url!, timeoutInterval: 15)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, status) = try await WeatherStore.fetch(request)
        guard status == 200 else {
            throw WeatherFailure(message: status == 401 || status == 403
                ? String(localized: "Apple refuse la clé (erreur \(status)) : vérifiez les trois identifiants et que WeatherKit est activé pour elle. Une clé neuve peut mettre quelques minutes à marcher.")
                : String(localized: "Apple Weather ne répond pas (erreur \(status))."))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let answer = try decoder.decode(Answer.self, from: data), n = answer.currentWeather
        let days = answer.forecastDaily.days.prefix(7).map {
            WeatherReport.Day(date: $0.forecastStart, low: $0.temperatureMin, high: $0.temperatureMax, rain: $0.precipitationChance ?? 0, amount: $0.precipitationAmount ?? 0,
                              sky: Sky(apple: $0.conditionCode), sunrise: $0.sunrise, sunset: $0.sunset, uv: $0.maxUvIndex)
        }
        guard !days.isEmpty else { throw WeatherFailure(message: String(localized: "Apple Weather n'a pas de prévision pour cette ville.")) }
        return WeatherReport(place: place, now: .init(temperature: n.temperature, feels: n.temperatureApparent, wind: n.windSpeed, humidity: n.humidity, sky: Sky(apple: n.conditionCode), day: n.daylight ?? true),
                             hours: answer.forecastHourly.hours.map { .init(date: $0.forecastStart, temperature: $0.temperature, rain: $0.precipitationChance ?? 0, sky: Sky(apple: $0.conditionCode), day: $0.daylight ?? true) },
                             days: Array(days), source: .apple, read: Date())
    }

    /// Bouton « Tester » des réglages : une vraie prévision, pour Paris.
    static func test() async -> (ok: Bool, message: String) {
        guard ready else { return (false, String(localized: "Il manque un identifiant ou la clé.")) }
        do {
            let report = try await report(WeatherPlace(name: "Paris", region: "", country: "", latitude: 48.86, longitude: 2.35, timezone: "Europe/Paris"))
            return (true, String(localized: "Apple Weather répond : \(Temperature.text(report.now.temperature)) à Paris."))
        } catch { return (false, error.localizedDescription) }
    }
}

// MARK: - La carte

struct WeatherCard: View {
    let query: WeatherQuery
    @ObservedObject private var store = WeatherStore.shared
    @ViewState private var chosen: Int?

    var body: some View {
        Group {
            if WeatherStore.key(query.city).isEmpty {
                message("mappin.and.ellipse", String(localized: "Pour quelle ville ? Tapez par exemple « météo Lyon » : elle sera retenue pour la suite."))
            } else {
                switch store.state(query.city) {
                case .ready(let report): card(report, day: min(chosen ?? query.day, report.days.count - 1))
                case .failed(let text):
                    HStack(spacing: 10) {
                        message("exclamationmark.triangle", text)
                        Button("Réessayer") { store.retry(query.city) }.buttonStyle(NacreButtonStyle())
                    }
                default:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Lecture de la météo…").font(.system(size: 12.5)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Ink.surface.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.white.opacity(0.09)))
        .task(id: WeatherStore.key(query.city)) { await store.load(query.city) }
    }

    private func message(_ icon: String, _ text: String) -> some View {
        Label(text, systemImage: icon).font(.system(size: 12.5)).foregroundStyle(Color.white.opacity(0.8)).fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ report: WeatherReport, day: Int) -> some View {
        let d = report.days[day]
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 16) {
                icon(day == 0 ? report.now.sky : d.sky, day == 0 ? report.now.day : true, 42).frame(width: 62)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(report.place.name).font(.system(size: 15, weight: .semibold))
                        Text(report.place.detail).font(.system(size: 11.5)).foregroundStyle(Ink.soft).lineLimit(1)
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(day == 0 ? Temperature.text(report.now.temperature) : Temperature.text(d.high)).font(Nacre.display(34, .semibold)).monospacedDigit()
                        VStack(alignment: .leading, spacing: 1) {
                            Text(day == 0 ? report.now.sky.title : "\(report.name(of: day, long: true)) · \(d.sky.title)").font(.system(size: 12.5, weight: .medium))
                            Text(day == 0 ? String(localized: "Ressenti \(Temperature.text(report.now.feels)) · min \(Temperature.text(d.low)), max \(Temperature.text(d.high))")
                                 : String(localized: "Min \(Temperature.text(d.low)), max \(Temperature.text(d.high))")).font(.system(size: 11.5)).foregroundStyle(Ink.soft)
                        }
                    }
                }
                Spacer(minLength: 8)
                facts(report, day)
            }
            Text(report.advice(for: day)).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true)
            let hours = report.hours(of: day)
            if hours.count > 3 { WeatherHours(report: report, hours: hours) }
            week(report, day)
            credit(report)
        }
    }

    private func facts(_ report: WeatherReport, _ day: Int) -> some View {
        let d = report.days[day]
        return Grid(alignment: .leading, horizontalSpacing: 7, verticalSpacing: 5) {
            fact("umbrella", String(localized: "Pluie"), "\(Int((d.rain * 100).rounded()))\u{00A0}%")
            if day == 0 { fact("wind", String(localized: "Vent"), Temperature.wind(report.now.wind)) }
            if let uv = d.uv { fact("sun.max", String(localized: "Indice UV"), "\(Int(uv.rounded()))") }
            if let up = d.sunrise, let down = d.sunset { fact("sunrise", String(localized: "Soleil"), "\(clock(up, report)) – \(clock(down, report))") }
        }
        .font(.system(size: 11.5))
    }

    private func fact(_ icon: String, _ name: String, _ value: String) -> some View {
        GridRow {
            Image(systemName: icon).font(.system(size: 10.5)).foregroundStyle(Ink.soft)
            Text(name).foregroundStyle(Ink.soft)
            Text(value).monospacedDigit().foregroundStyle(Color.white.opacity(0.92)).gridColumnAlignment(.trailing)
        }
    }

    private func clock(_ date: Date, _ report: WeatherReport) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: report.place.zone)
        style.locale = Locale(identifier: AppLanguage.isEnglish ? (Temperature.usesFahrenheit ? "en_US" : "en_GB") : "fr_FR")
        return date.formatted(style)
    }

    private func week(_ report: WeatherReport, _ day: Int) -> some View {
        HStack(spacing: 6) {
            ForEach(report.days.indices, id: \.self) { i in
                let d = report.days[i], shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
                Button { chosen = i } label: {
                    VStack(spacing: 5) {
                        Text(report.name(of: i)).font(.system(size: 11, weight: i == day ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
                        icon(d.sky, true, 16).frame(height: 20)
                        HStack(spacing: 5) {
                            Text(Temperature.text(d.high)).foregroundStyle(Color.white.opacity(0.95))
                            Text(Temperature.text(d.low)).foregroundStyle(Ink.soft)
                        }
                        .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                    }
                    .padding(.vertical, 8).padding(.horizontal, 4).frame(maxWidth: .infinity)
                    .background(shape.fill(Color.white.opacity(i == day ? 0.12 : 0.04)))
                    .overlay(shape.strokeBorder(Color.white.opacity(i == day ? 0.34 : 0)))
                    .contentShape(shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(report.name(of: i, long: true)), \(d.sky.title), \(Temperature.text(d.low)) / \(Temperature.text(d.high))")
            }
        }
    }

    /// Les deux services demandent que leur nom et leur lien restent visibles.
    private func credit(_ report: WeatherReport) -> some View {
        HStack(spacing: 6) {
            if report.source == .apple {
                Text("\(Image(systemName: "apple.logo")) Weather").fontWeight(.medium)
                Link("Sources des données", destination: AppleWeather.legal).foregroundStyle(Ink.soft).underline()
            } else {
                Link("Données météo d'Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).foregroundStyle(Ink.soft).underline()
            }
            Spacer()
            Text("Relevé à \(clock(report.read, report)), heure locale")
        }
        .font(.system(size: 10.5)).foregroundStyle(Ink.soft)
    }

    private func icon(_ sky: Sky, _ day: Bool, _ size: CGFloat) -> some View {
        Image(systemName: sky.symbol(day: day)).font(.system(size: size)).symbolRenderingMode(.multicolor)
            .foregroundStyle(Color.white.opacity(0.9)).accessibilityLabel(sky.title)
    }
}

/// Température heure par heure (courbe) et probabilité de pluie (barres dessous), chacune sur sa bande.
private struct WeatherHours: View {
    let report: WeatherReport
    let hours: [WeatherReport.Hour]
    @ViewState private var hovered: Int?

    var body: some View {
        let temperatures = hours.map(\.temperature), low = temperatures.min()!, high = temperatures.max()!
        let wet = hours.contains { $0.rain >= 0.1 }
        GeometryReader { geometry in
            let step = geometry.size.width / CGFloat(hours.count)
            let top: CGFloat = 20, curve: CGFloat = 42, rainTop: CGFloat = top + curve + 14, rain: CGFloat = 22
            let points = hours.indices.map { i in
                CGPoint(x: (CGFloat(i) + 0.5) * step, y: top + curve * (1 - CGFloat((temperatures[i] - low) / max(1, high - low))))
            }
            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    var line = Path()
                    line.addLines(points)
                    var area = line
                    area.addLine(to: CGPoint(x: points.last!.x, y: top + curve + 8)); area.addLine(to: CGPoint(x: points[0].x, y: top + curve + 8)); area.closeSubpath()
                    context.fill(area, with: .color(Ink.series[3].opacity(0.10)))
                    context.stroke(line, with: .color(Ink.series[3]), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    for i in hours.indices {
                        if wet, hours[i].rain > 0.02 {
                            let height = max(2, rain * hours[i].rain), width = min(14, step - 3)
                            context.fill(Path(roundedRect: CGRect(x: points[i].x - width / 2, y: rainTop + rain - height, width: width, height: height), cornerRadius: min(3, height / 2)),
                                         with: .color(Ink.series[0].opacity(hovered == nil || hovered == i ? 1 : 0.5)))
                        }
                        // Une étiquette toutes les trois heures.
                        if i % 3 == 0 {
                            context.draw(Text(Temperature.text(temperatures[i])).font(.system(size: 10.5, weight: .medium)).foregroundColor(.white.opacity(hovered == nil ? 0.9 : 0.35)),
                                         at: CGPoint(x: points[i].x, y: points[i].y - 11))
                            context.draw(Text(report.hour(hours[i].date)).font(.system(size: 10.5)).foregroundColor(Ink.soft), at: CGPoint(x: points[i].x, y: size.height - 7))
                        }
                    }
                    if let hovered {
                        let p = points[hovered]
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(Ink.surface))
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(Ink.series[3]))
                    }
                }
                if let hovered {
                    let hour = hours[hovered]
                    Text(verbatim: "\(report.hour(hour.date)) · \(Temperature.text(hour.temperature)) · \(hour.sky.title) · \(String(localized: "pluie \("\(Int((hour.rain * 100).rounded()))\u{00A0}%")"))")
                        .font(.system(size: 11, weight: .medium)).monospacedDigit()
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(Color(red: 0.2, green: 0.2, blue: 0.24)))
                        .fixedSize()
                        .alignmentGuide(.leading) { d in -min(max(0, points[hovered].x - d.width / 2), geometry.size.width - d.width) }
                        .offset(y: -6).allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { hovered = min(hours.count - 1, max(0, Int(p.x / step))) } else { hovered = nil }
            }
        }
        .frame(height: wet ? 118 : 92)
        .accessibilityElement()
        .accessibilityLabel(report.advice(for: 0))
    }
}

// MARK: - Réglages

/// Section « Météo » des réglages du lanceur.
struct WeatherSettings: View {
    @AppStorage("weatherEnabled") private var enabled = true
    @AppStorage("weatherSource") private var source = WeatherSource.openMeteo.rawValue
    @AppStorage("weatherCity") private var city = ""
    @AppStorage("weatherAppleTeam") private var team = ""
    @AppStorage("weatherAppleService") private var service = ""
    @AppStorage("weatherAppleKeyID") private var keyID = ""
    @ViewState private var hasKey = KeyVault.has(.appleWeather)
    @ViewState private var problem: String?
    @StateObject private var test = ProviderTest()

    var body: some View {
        SettingsSection {
            Toggle("Météo dans le lanceur et les réponses de l'IA", isOn: $enabled)
            if enabled {
                LabeledContent("Ville par défaut") {
                    TextField("", text: $city, prompt: Text("Lyon")).labelsHidden().textFieldStyle(.roundedBorder).frame(width: 220)
                }
                LabeledContent("Service") {
                    Picker("", selection: $source) {
                        Text("Open-Meteo, sans clé").tag(WeatherSource.openMeteo.rawValue)
                        Text("Apple Weather, avec votre clé").tag(WeatherSource.apple.rawValue)
                    }
                    .labelsHidden().frame(width: 260)
                }
                if source == WeatherSource.apple.rawValue { apple }
            }
        } header: {
            Text("Météo")
        } footer: {
            Text(source == WeatherSource.apple.rawValue
                 ? "Apple Weather demande un compte développeur Apple payant, qui comprend 500 000 appels par mois. Sur developer.apple.com, dans Certificates, Identifiers & Profiles : créez un identifiant « Services ID », puis une clé avec WeatherKit coché, et téléchargez son fichier .p8. La clé reste dans le Trousseau. Tant qu'il manque un élément, Open-Meteo prend le relais. La ville est toujours cherchée auprès d'Open-Meteo."
                 : "Tapez « météo Lyon » ou « météo samedi » dans le lanceur. Seul le nom de la ville part vers Open-Meteo, jamais votre position. Service gratuit pour un usage non commercial.")
        }
            .settingsAnchor("Météo")
    }

    @ViewBuilder private var apple: some View {
        field("Team ID", $team, "ABCDE12345")
        field("Services ID", $service, String(localized: "com.exemple.meteo"))
        LabeledContent {
            HStack(spacing: 8) {
                if hasKey {
                    Text(keyID.isEmpty ? "••••" : "AuthKey_\(keyID).p8").font(.system(size: 12, design: .monospaced)).foregroundStyle(.secondary)
                    Button("Supprimer", role: .destructive) { KeyVault.delete(.appleWeather); hasKey = false; keyID = "" }
                } else { Button("Choisir le fichier .p8…") { choose() } }
            }
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text("Clé WeatherKit")
                if let problem { Text(problem).font(.system(size: 11)).foregroundStyle(.orange) }
            }
        }
        if hasKey { field("Key ID", $keyID, "XYZ9876543") }
        HStack(spacing: 10) {
            if let result = test.result {
                Label(result.message, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 12)).foregroundStyle(result.ok ? Color.green : Color.orange).fixedSize(horizontal: false, vertical: true)
            } else { Text("Demande une vraie prévision à Apple.").font(.system(size: 12)).foregroundStyle(.secondary) }
            Spacer()
            if test.running { ProgressView().controlSize(.small) }
            Button("Tester") { test.run { await AppleWeather.test() } }.disabled(test.running || !AppleWeather.ready)
        }
    }

    private func field(_ name: String, _ value: Binding<String>, _ example: String) -> some View {
        LabeledContent(name) {
            TextField("", text: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.trimmingCharacters(in: .whitespacesAndNewlines) }), prompt: Text(verbatim: example))
                .labelsHidden().textFieldStyle(.roundedBorder).frame(width: 260)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.message = String(localized: "Choisissez le fichier AuthKey_….p8 téléchargé depuis votre compte développeur Apple.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        problem = Self.importKey(url)
        hasKey = KeyVault.has(.appleWeather)
        if hasKey, let id = Mermaid.groups("^AuthKey_([A-Z0-9]+)\\.p8$", url.lastPathComponent)?[1] { keyID = id }
    }

    /// Range la clé dans le Trousseau ; rend le problème rencontré, ou nil.
    static func importKey(_ url: URL) -> String? {
        guard let pem = try? String(contentsOf: url, encoding: .utf8), (try? P256.Signing.PrivateKey(pemRepresentation: pem)) != nil else {
            return String(localized: "Ce fichier n'est pas une clé .p8 d'Apple.")
        }
        return KeyVault.save(pem, for: .appleWeather) == nil ? String(localized: "Le Trousseau n'a pas accepté la clé.") : nil
    }
}
