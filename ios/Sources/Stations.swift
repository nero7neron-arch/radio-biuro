import SwiftUI

struct RadioStation: Identifiable, Codable, Equatable {
    let id: String
    let name: String
    let shortBadge: String
    let subtitle: String
    let streamURL: String
    let contentType: String
    let fallbackURL: String?
    let fallbackContentType: String?
    let colorStartHex: UInt32
    let colorEndHex: UInt32
}

extension Color {
    init(hex: UInt32) {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}

enum StationCatalog {
    static let defaultStations: [RadioStation] = [
        RadioStation(
            id: "radio-zet",
            name: "Radio ZET",
            shortBadge: "ZET",
            subtitle: "Siła Muzyki",
            streamURL: "https://r.dcs.redcdn.pl/sc/o2/Eurozet/live/audio.livx?audio=5",
            contentType: "audio/mpeg",
            fallbackURL: "https://playerservices.streamtheworld.com/api/livestream-redirect/RADIO_ZET_SC",
            fallbackContentType: "audio/mpeg",
            colorStartHex: 0xE11D48,
            colorEndHex: 0x9F1239
        ),
        RadioStation(
            id: "rmf-fm",
            name: "RMF FM",
            shortBadge: "RMF",
            subtitle: "Najlepsza Muzyka",
            streamURL: "https://rs6-krk2.rmfstream.pl/rmf_fm",
            contentType: "audio/mpeg",
            fallbackURL: "http://195.150.20.7/rmf_fm",
            fallbackContentType: "audio/mpeg",
            colorStartHex: 0xF59E0B,
            colorEndHex: 0xB45309
        ),
        RadioStation(
            id: "radio-eska",
            name: "Radio ESKA",
            shortBadge: "ESKA",
            subtitle: "Hity na Czasie",
            streamURL: "https://ic1.smcdn.pl/2380-1.mp3",
            contentType: "audio/mpeg",
            fallbackURL: "https://waw.ic.smcdn.pl/2380-1.mp3",
            fallbackContentType: "audio/mpeg",
            colorStartHex: 0xFF5A1F,
            colorEndHex: 0xC81E1E
        ),
        RadioStation(
            id: "radio-rekord",
            name: "Radio Rekord",
            shortBadge: "REKORD",
            subtitle: "106,2 FM • Radom",
            streamURL: "https://stream3.nadaje.com:8007/radom2",
            contentType: "audio/aac",
            fallbackURL: "http://stream2.nadaje.com:8108/",
            fallbackContentType: "audio/aac",
            colorStartHex: 0x0EA5E9,
            colorEndHex: 0x1D4ED8
        )
    ]

    static let extraPresets: [RadioStation] = [
        RadioStation(
            id: "radio-rekord-kielce",
            name: "Rekord Kielce",
            shortBadge: "REKORD",
            subtitle: "100,8 FM • Świętokrzyskie",
            streamURL: "https://stream4.nadaje.com:9855/test",
            contentType: "audio/aac",
            fallbackURL: "http://stream4.nadaje.com:9854/test",
            fallbackContentType: "audio/aac",
            colorStartHex: 0x0284C7,
            colorEndHex: 0x1E40AF
        ),
        RadioStation(
            id: "rmf-maxx",
            name: "RMF MAXX",
            shortBadge: "MAXX",
            subtitle: "Na Maxxxa",
            streamURL: "https://rs6-krk2.rmfstream.pl/rmf_maxxx",
            contentType: "audio/mpeg",
            fallbackURL: nil,
            fallbackContentType: nil,
            colorStartHex: 0x7C3AED,
            colorEndHex: 0x4C1D95
        ),
        RadioStation(
            id: "antyradio",
            name: "Antyradio",
            shortBadge: "ANTY",
            subtitle: "Najlepszy Rock",
            streamURL: "https://playerservices.streamtheworld.com/api/livestream-redirect/ANTYRADIO_SC",
            contentType: "audio/mpeg",
            fallbackURL: nil,
            fallbackContentType: nil,
            colorStartHex: 0x334155,
            colorEndHex: 0x0F172A
        ),
        RadioStation(
            id: "radio-357",
            name: "Radio 357",
            shortBadge: "357",
            subtitle: "Bez reklam",
            streamURL: "https://stream.rcs.revma.com/ye5kghkgcm0uv",
            contentType: "audio/aac",
            fallbackURL: nil,
            fallbackContentType: nil,
            colorStartHex: 0xEC4899,
            colorEndHex: 0x9D174D
        )
    ]
}
