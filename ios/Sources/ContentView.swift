import SwiftUI
import UIKit

@MainActor
final class RadioViewModel: ObservableObject {
    @Published var speakerName: String
    @Published var speakerHost: String
    @Published var speakerPort: Int
    @Published var stations: [RadioStation] = StationCatalog.defaultStations
    @Published var status = CastSpeakerStatus()
    @Published var activeStationId: String? = nil
    @Published var loadingStationId: String? = nil
    @Published var volumeSlider: Double = 0.5
    @Published var bannerText: String? = nil

    private let defaults = UserDefaults.standard

    init() {
        self.speakerName = UserDefaults.standard.string(forKey: "speakerName") ?? "Biuro"
        self.speakerHost = UserDefaults.standard.string(forKey: "speakerHost") ?? "192.168.68.100"
        let savedPort = UserDefaults.standard.integer(forKey: "speakerPort")
        self.speakerPort = savedPort > 0 ? savedPort : 8009
    }

    func saveSpeaker(name: String, host: String, port: Int) {
        speakerName = name.isEmpty ? "Biuro" : name
        speakerHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        speakerPort = port > 0 ? port : 8009
        defaults.set(speakerName, forKey: "speakerName")
        defaults.set(speakerHost, forKey: "speakerHost")
        defaults.set(speakerPort, forKey: "speakerPort")
        Task { await refreshStatus() }
    }

    func togglePreset(_ preset: RadioStation) {
        if let idx = stations.firstIndex(where: { $0.id == preset.id }) {
            if stations.count > 1 { stations.remove(at: idx) }
        } else {
            stations.append(preset)
        }
    }

    func refreshStatus() async {
        let session = CastV2Session(host: speakerHost, port: UInt16(clamping: speakerPort))
        defer { session.close() }
        do {
            try await session.connect()
            let rStatus = try await session.getReceiverStatus()
            let vol = rStatus["volume"] as? [String: Any]
            let apps = rStatus["applications"] as? [[String: Any]] ?? []
            let level = (vol?["level"] as? Double) ?? volumeSlider
            let muted = (vol?["muted"] as? Bool) ?? false
            status = CastSpeakerStatus(
                reachable: true,
                isPlaying: !apps.isEmpty && activeStationId != nil,
                volumeLevel: level,
                muted: muted,
                mediaTitle: status.mediaTitle,
                error: nil
            )
            volumeSlider = level
        } catch {
            status.reachable = false
            status.error = error.localizedDescription
        }
    }

    func play(_ station: RadioStation) {
        guard loadingStationId == nil else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        loadingStationId = station.id
        bannerText = "Wysyłanie \(station.name) na \(speakerName) (\(speakerHost))…"

        Task {
            let session = CastV2Session(host: speakerHost, port: UInt16(clamping: speakerPort))
            defer { session.close() }
            do {
                try await session.connect()
                let newStatus = try await session.play(station: station, speakerName: speakerName)
                status = newStatus
                activeStationId = station.id
                volumeSlider = newStatus.volumeLevel
                bannerText = "Gra \(station.name) na głośniku \(speakerName)"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } catch {
                bannerText = error.localizedDescription
                UINotificationFeedbackGenerator().notificationOccurred(.error)
            }
            loadingStationId = nil
        }
    }

    func stop() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        Task {
            let session = CastV2Session(host: speakerHost, port: UInt16(clamping: speakerPort))
            defer { session.close() }
            do {
                try await session.connect()
                status = try await session.stop()
                activeStationId = nil
                bannerText = "Zatrzymano głośnik \(speakerName)"
            } catch {
                bannerText = error.localizedDescription
            }
        }
    }

    func commitVolume(_ level: Double) {
        Task {
            let session = CastV2Session(host: speakerHost, port: UInt16(clamping: speakerPort))
            defer { session.close() }
            do {
                try await session.connect()
                let updated = try await session.setVolume(level: level)
                status.volumeLevel = updated.volumeLevel
                status.reachable = true
            } catch {
                bannerText = error.localizedDescription
            }
        }
    }
}

struct ContentView: View {
    @StateObject private var vm = RadioViewModel()
    @State private var showSettings = false

    private let columns = [
        GridItem(.flexible(), spacing: 14),
        GridItem(.flexible(), spacing: 14)
    ]

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: 0x172554), Color(hex: 0x090D16)],
                startPoint: .topLeading,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 16) {
                headerBar

                if let banner = vm.bannerText {
                    Text(banner)
                        .font(.footnote.weight(.semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.1))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .onTapGesture { vm.bannerText = nil }
                }

                ScrollView {
                    LazyVGrid(columns: columns, spacing: 14) {
                        ForEach(vm.stations) { st in
                            tileView(st)
                        }
                    }
                    .padding(.bottom, 12)
                }

                bottomDock
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
        }
        .preferredColorScheme(.dark)
        .task { await vm.refreshStatus() }
        .sheet(isPresented: $showSettings) {
            SettingsSheet(vm: vm)
        }
    }

    private var headerBar: some View {
        HStack {
            Button {
                Task { await vm.refreshStatus() }
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(vm.status.reachable ? Color.green : Color.orange)
                        .frame(width: 10, height: 10)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(vm.speakerName)
                            .font(.subheadline.bold())
                            .foregroundColor(.white)
                        Text("\(vm.speakerHost):\(vm.speakerPort)")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.65))
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.08))
                .clipShape(Capsule())
            }

            Spacer()

            Button {
                showSettings = true
            } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 42, height: 42)
                    .background(Color.white.opacity(0.08))
                    .clipShape(Circle())
            }
        }
    }

    private func tileView(_ station: RadioStation) -> some View {
        let isActive = vm.status.isPlaying && vm.activeStationId == station.id
        let isLoading = vm.loadingStationId == station.id

        return Button {
            vm.play(station)
        } label: {
            VStack(alignment: .leading) {
                HStack {
                    Text(station.shortBadge)
                        .font(.caption.weight(.heavy))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.black.opacity(0.25))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    Spacer()
                    ZStack {
                        Circle()
                            .fill(Color.black.opacity(0.25))
                            .frame(width: 28, height: 28)
                        if isLoading {
                            ProgressView().tint(.white).scaleEffect(0.75)
                        } else {
                            Image(systemName: isActive ? "waveform" : "play.fill")
                                .font(.caption.bold())
                        }
                    }
                }

                Spacer()

                Text(station.name)
                    .font(.title3.weight(.heavy))
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)

                Text(station.subtitle)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)

                if isActive {
                    Text("● GRA NA \(vm.speakerName.uppercased())")
                        .font(.system(size: 10, weight: .heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.24))
                        .clipShape(Capsule())
                        .padding(.top, 4)
                }
            }
            .foregroundColor(.white)
            .padding(16)
            .frame(maxWidth: .infinity)
            .aspectRatio(0.96, contentMode: .fit)
            .background(
                LinearGradient(
                    colors: [Color(hex: station.colorStartHex), Color(hex: station.colorEndHex)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(isActive ? Color.white : Color.white.opacity(0.2), lineWidth: isActive ? 3 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private var bottomDock: some View {
        VStack(spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(vm.status.isPlaying ? "GRA NA GŁOŚNIKU \(vm.speakerName.uppercased())" : "GŁOŚNIK \(vm.speakerName.uppercased())")
                        .font(.caption2.bold())
                        .foregroundColor(.white.opacity(0.6))
                    Text(vm.stations.first(where: { $0.id == vm.activeStationId })?.name ?? "Kliknij kafelek stacji")
                        .font(.subheadline.bold())
                        .foregroundColor(.white)
                }
                Spacer()
                Button {
                    vm.stop()
                } label: {
                    Text("STOP")
                        .font(.caption.weight(.heavy))
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(vm.status.isPlaying ? Color.red : Color.white.opacity(0.15))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }

            HStack(spacing: 10) {
                Image(systemName: "speaker.wave.2.fill")
                    .foregroundColor(.white.opacity(0.7))
                Slider(value: $vm.volumeSlider, in: 0...1) { editing in
                    if !editing { vm.commitVolume(vm.volumeSlider) }
                }
                .tint(.white)
                Text("\(Int(vm.volumeSlider * 100))%")
                    .font(.caption.bold().monospacedDigit())
                    .foregroundColor(.white.opacity(0.8))
                    .frame(width: 38, alignment: .trailing)
            }
        }
        .padding(14)
        .background(Color(hex: 0x141B2D))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }
}

struct SettingsSheet: View {
    @ObservedObject var vm: RadioViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var name = ""
    @State private var host = ""
    @State private var port = "8009"

    var body: some View {
        NavigationStack {
            Form {
                Section("Głośnik Google Nest (Wi-Fi Cast)") {
                    TextField("Nazwa (np. Biuro)", text: $name)
                    TextField("Adres IP (np. 192.168.68.100)", text: $host)
                        .keyboardType(.decimalPad)
                    TextField("Port Cast (8009)", text: $port)
                        .keyboardType(.numberPad)
                }
                Section("Dodatkowe stacje") {
                    ForEach(StationCatalog.extraPresets) { preset in
                        let added = vm.stations.contains(where: { $0.id == preset.id })
                        Button {
                            vm.togglePreset(preset)
                        } label: {
                            HStack {
                                Text(preset.name)
                                Spacer()
                                Image(systemName: added ? "checkmark.circle.fill" : "plus.circle")
                                    .foregroundColor(added ? .green : .blue)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Ustawienia")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Anuluj") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Zapisz") {
                        vm.saveSpeaker(name: name, host: host, port: Int(port) ?? 8009)
                        dismiss()
                    }
                }
            }
            .onAppear {
                name = vm.speakerName
                host = vm.speakerHost
                port = String(vm.speakerPort)
            }
        }
    }
}
