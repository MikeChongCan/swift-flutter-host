#if os(Windows)
import Foundation
import WinSDK

/// CoreFoundation is private to Foundation.dll. Its Windows name table is
/// smaller than ICU's and an unsupported setter traps instead of returning nil.
/// These Unicode identifiers round-tripped through Swift 6.4.4's default setter
/// and a new DateFormatter. CI rechecks them against the installed runtime.
enum WindowsFormatterZones {
    static func supported(_ zone: TimeZone) -> TimeZone? {
        let id = zone.identifier
        if names.contains(id) { return zone }
        if id == "Etc/UTC" { return TimeZone(secondsFromGMT: 0) }
        if let fixed = TimeZone(secondsFromGMT: zone.secondsFromGMT()), fixed.identifier == id {
            // Windows CFTimeZoneCreateWithName accepts GMT hours 00...14.
            // Swift accepts a caller's TZFILE as far as GMT+1800.
            return abs(fixed.secondsFromGMT()) < 15 * 3600 ? fixed : nil
        }
        // Use only ICU aliases. Sharing an offset today says nothing about
        // the rules on another date (or on the other side of a transition).
        guard let canonical = canonicalID(id), names.contains(canonical) else { return nil }
        return TimeZone(identifier: canonical)
    }

    private static func canonicalID(_ id: String) -> String? {
        typealias Canonical = @convention(c) (
            UnsafePointer<UInt16>, Int32, UnsafeMutablePointer<UInt16>, Int32,
            UnsafeMutablePointer<Int8>?, UnsafeMutablePointer<Int32>
        ) -> Int32
        let module = "_FoundationICU.dll".withCString(encodedAs: UTF16.self) { GetModuleHandleW($0) }
        guard let module, let function = GetProcAddress(module, "swift_ucal_getCanonicalTimeZoneID") else { return nil }
        var buffer = [UInt16](repeating: 0, count: 128)
        var error: Int32 = 0
        let count = id.withCString(encodedAs: UTF16.self) {
            unsafeBitCast(function, to: Canonical.self)($0, -1, &buffer, 128, nil, &error)
        }
        guard error <= 0, count > 0, count < buffer.count else { return nil }
        return String(decoding: buffer.prefix(Int(count)), as: UTF16.self)
    }

    static let names = Set("""
    Africa/Abidjan Africa/Accra Africa/Addis_Ababa Africa/Algiers Africa/Asmera Africa/Bamako Africa/Bangui
    Africa/Banjul Africa/Bissau Africa/Blantyre Africa/Brazzaville Africa/Bujumbura Africa/Cairo Africa/Casablanca
    Africa/Conakry Africa/Dakar Africa/Dar_es_Salaam Africa/Djibouti Africa/Douala Africa/El_Aaiun Africa/Freetown
    Africa/Gaborone Africa/Harare Africa/Johannesburg Africa/Juba Africa/Kampala Africa/Khartoum Africa/Kigali
    Africa/Kinshasa Africa/Lagos Africa/Libreville Africa/Lome Africa/Luanda Africa/Lubumbashi Africa/Lusaka
    Africa/Malabo Africa/Maputo Africa/Maseru Africa/Mbabane Africa/Mogadishu Africa/Monrovia Africa/Nairobi
    Africa/Ndjamena Africa/Niamey Africa/Nouakchott Africa/Ouagadougou Africa/Porto-Novo Africa/Sao_Tome
    Africa/Tripoli Africa/Tunis Africa/Windhoek America/Adak America/Anchorage America/Anguilla America/Antigua
    America/Araguaina America/Aruba America/Asuncion America/Bahia America/Barbados America/Belize
    America/Blanc-Sablon America/Bogota America/Buenos_Aires America/Cancun America/Caracas America/Cayenne
    America/Cayman America/Chicago America/Chihuahua America/Coral_Harbour America/Costa_Rica America/Cuiaba
    America/Curacao America/Danmarkshavn America/Dawson_Creek America/Denver America/Dominica America/Edmonton
    America/El_Salvador America/Fortaleza America/Godthab America/Grand_Turk America/Grenada America/Guadeloupe
    America/Guatemala America/Guayaquil America/Guyana America/Halifax America/Havana America/Hermosillo
    America/Indianapolis America/Jamaica America/Kralendijk America/La_Paz America/Lima America/Los_Angeles
    America/Lower_Princes America/Managua America/Manaus America/Marigot America/Martinique America/Matamoros
    America/Mexico_City America/Miquelon America/Montevideo America/Montserrat America/Nassau America/New_York
    America/Noronha America/Ojinaga America/Panama America/Paramaribo America/Phoenix America/Port-au-Prince
    America/Port_of_Spain America/Puerto_Rico America/Punta_Arenas America/Regina America/Rio_Branco America/Santiago
    America/Santo_Domingo America/Sao_Paulo America/Scoresbysund America/St_Barthelemy America/St_Johns
    America/St_Kitts America/St_Lucia America/St_Thomas America/St_Vincent America/Tegucigalpa America/Thule
    America/Tijuana America/Toronto America/Tortola America/Vancouver America/Winnipeg Antarctica/Casey
    Antarctica/Davis Antarctica/DumontDUrville Antarctica/Macquarie Antarctica/Mawson Antarctica/McMurdo
    Antarctica/Palmer Antarctica/Rothera Antarctica/Syowa Antarctica/Vostok Arctic/Longyearbyen Asia/Aden Asia/Almaty
    Asia/Amman Asia/Ashgabat Asia/Baghdad Asia/Bahrain Asia/Baku Asia/Bangkok Asia/Barnaul Asia/Beirut Asia/Bishkek
    Asia/Brunei Asia/Calcutta Asia/Chita Asia/Colombo Asia/Damascus Asia/Dhaka Asia/Dili Asia/Dubai Asia/Dushanbe
    Asia/Famagusta Asia/Hebron Asia/Hong_Kong Asia/Hovd Asia/Irkutsk Asia/Jakarta Asia/Jayapura Asia/Jerusalem
    Asia/Kabul Asia/Kamchatka Asia/Karachi Asia/Katmandu Asia/Krasnoyarsk Asia/Kuala_Lumpur Asia/Kuwait Asia/Macau
    Asia/Magadan Asia/Makassar Asia/Manila Asia/Muscat Asia/Novosibirsk Asia/Omsk Asia/Oral Asia/Phnom_Penh
    Asia/Pyongyang Asia/Qatar Asia/Rangoon Asia/Riyadh Asia/Saigon Asia/Sakhalin Asia/Seoul Asia/Shanghai
    Asia/Singapore Asia/Srednekolymsk Asia/Taipei Asia/Tashkent Asia/Tbilisi Asia/Tehran Asia/Thimphu Asia/Tokyo
    Asia/Tomsk Asia/Ulaanbaatar Asia/Urumqi Asia/Vientiane Asia/Vladivostok Asia/Yakutsk Asia/Yekaterinburg
    Asia/Yerevan Atlantic/Azores Atlantic/Bermuda Atlantic/Canary Atlantic/Cape_Verde Atlantic/Faeroe
    Atlantic/Reykjavik Atlantic/South_Georgia Atlantic/St_Helena Atlantic/Stanley Australia/Adelaide
    Australia/Brisbane Australia/Darwin Australia/Eucla Australia/Hobart Australia/Lord_Howe Australia/Perth
    Australia/Sydney Etc/GMT Etc/GMT+1 Etc/GMT+10 Etc/GMT+11 Etc/GMT+12 Etc/GMT+2 Etc/GMT+3 Etc/GMT+4 Etc/GMT+5
    Etc/GMT+6 Etc/GMT+7 Etc/GMT+8 Etc/GMT+9 Etc/GMT-1 Etc/GMT-10 Etc/GMT-11 Etc/GMT-12 Etc/GMT-13 Etc/GMT-14 Etc/GMT-2
    Etc/GMT-3 Etc/GMT-4 Etc/GMT-5 Etc/GMT-6 Etc/GMT-7 Etc/GMT-8 Etc/GMT-9 Europe/Amsterdam Europe/Andorra
    Europe/Astrakhan Europe/Athens Europe/Belgrade Europe/Berlin Europe/Bratislava Europe/Brussels Europe/Bucharest
    Europe/Budapest Europe/Chisinau Europe/Copenhagen Europe/Dublin Europe/Gibraltar Europe/Guernsey Europe/Helsinki
    Europe/Isle_of_Man Europe/Istanbul Europe/Jersey Europe/Kaliningrad Europe/Kiev Europe/Lisbon Europe/Ljubljana
    Europe/London Europe/Luxembourg Europe/Madrid Europe/Malta Europe/Mariehamn Europe/Minsk Europe/Monaco
    Europe/Moscow Europe/Oslo Europe/Paris Europe/Podgorica Europe/Prague Europe/Riga Europe/Rome Europe/Samara
    Europe/San_Marino Europe/Sarajevo Europe/Saratov Europe/Simferopol Europe/Skopje Europe/Sofia Europe/Stockholm
    Europe/Tallinn Europe/Tirane Europe/Vaduz Europe/Vatican Europe/Vienna Europe/Vilnius Europe/Warsaw Europe/Zagreb
    Europe/Zurich GMT Indian/Antananarivo Indian/Chagos Indian/Christmas Indian/Cocos Indian/Comoro Indian/Kerguelen
    Indian/Mahe Indian/Maldives Indian/Mauritius Indian/Mayotte Indian/Reunion Pacific/Apia Pacific/Auckland
    Pacific/Bougainville Pacific/Chatham Pacific/Easter Pacific/Efate Pacific/Enderbury Pacific/Fakaofo Pacific/Fiji
    Pacific/Funafuti Pacific/Galapagos Pacific/Gambier Pacific/Guadalcanal Pacific/Guam Pacific/Honolulu
    Pacific/Johnston Pacific/Kiritimati Pacific/Majuro Pacific/Marquesas Pacific/Midway Pacific/Nauru Pacific/Niue
    Pacific/Norfolk Pacific/Noumea Pacific/Pago_Pago Pacific/Palau Pacific/Pitcairn Pacific/Ponape
    Pacific/Port_Moresby Pacific/Rarotonga Pacific/Saipan Pacific/Tahiti Pacific/Tarawa Pacific/Tongatapu Pacific/Truk
    Pacific/Wake Pacific/Wallis US/Pacific
    """.split(whereSeparator: { $0.isWhitespace }).map(String.init))
}
#endif
