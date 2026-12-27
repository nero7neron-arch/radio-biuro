import Foundation
import Network
import Security

enum CastError: LocalizedError {
    case connectionFailed(String)
    case protocolError(String)
    case timeout

    var errorDescription: String? {
        switch self {
        case .connectionFailed(let msg): return msg
        case .protocolError(let msg): return msg
        case .timeout: return "Głośnik nie odpowiedział w wymaganym czasie (sprawdź Wi-Fi i IP)"
        }
    }
}

struct CastMessage {
    let sourceId: String
    let destinationId: String
    let namespace: String
    let payloadUtf8: String
    let protocolVersion: Int
    let payloadType: Int

    init(
        sourceId: String,
        destinationId: String,
        namespace: String,
        payloadUtf8: String = "",
        protocolVersion: Int = 0,
        payloadType: Int = 0
    ) {
        self.sourceId = sourceId
        self.destinationId = destinationId
        self.namespace = namespace
        self.payloadUtf8 = payloadUtf8
        self.protocolVersion = protocolVersion
        self.payloadType = payloadType
    }

    func encode() -> Data {
        var out = Data()
        Self.writeVarintField(&out, fieldNumber: 1, value: protocolVersion)
        Self.writeStringField(&out, fieldNumber: 2, text: sourceId)
        Self.writeStringField(&out, fieldNumber: 3, text: destinationId)
        Self.writeStringField(&out, fieldNumber: 4, text: namespace)
        Self.writeVarintField(&out, fieldNumber: 5, value: payloadType)
        Self.writeStringField(&out, fieldNumber: 6, text: payloadUtf8)
        return out
    }

    func payloadJSON() -> [String: Any] {
        guard let data = payloadUtf8.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }
        return obj
    }

    private static func writeVarint(_ out: inout Data, _ value: Int) {
        var v = UInt64(max(0, value))
        while true {
            if (v & ~0x7F) == 0 {
                out.append(UInt8(v))
                return
            }
            out.append(UInt8((v & 0x7F) | 0x80))
            v >>= 7
        }
    }

    private static func writeVarintField(_ out: inout Data, fieldNumber: Int, value: Int) {
        writeVarint(&out, (fieldNumber << 3) | 0)
        writeVarint(&out, value)
    }

    private static func writeStringField(_ out: inout Data, fieldNumber: Int, text: String) {
        let bytes = Data(text.utf8)
        writeVarint(&out, (fieldNumber << 3) | 2)
        writeVarint(&out, bytes.count)
        out.append(bytes)
    }

    static func decode(_ data: Data) throws -> CastMessage {
        var pos = 0
        var protocolVersion = 0
        var sourceId = ""
        var destinationId = ""
        var namespace = ""
        var payloadType = 0
        var payloadUtf8 = ""

        func readVarint() throws -> Int {
            var result: UInt64 = 0
            var shift: UInt64 = 0
            while pos < data.count {
                let b = data[pos]
                pos += 1
                result |= UInt64(b & 0x7F) << shift
                if (b & 0x80) == 0 {
                    return Int(result)
                }
                shift += 7
                if shift > 63 { throw CastError.protocolError("Uszkodzony varint") }
            }
            throw CastError.protocolError("Nieoczekiwany koniec ramki Cast")
        }

        while pos < data.count {
            let tag = try readVarint()
            let fieldNumber = tag >> 3
            let wireType = tag & 0x07
            switch wireType {
            case 0:
                let v = try readVarint()
                if fieldNumber == 1 { protocolVersion = v }
                else if fieldNumber == 5 { payloadType = v }
            case 2:
                let len = try readVarint()
                guard pos + len <= data.count else {
                    throw CastError.protocolError("Obcięte pole CastMessage")
                }
                let slice = data.subdata(in: pos..<(pos + len))
                pos += len
                let str = String(data: slice, encoding: .utf8) ?? ""
                switch fieldNumber {
                case 2: sourceId = str
                case 3: destinationId = str
                case 4: namespace = str
                case 6: payloadUtf8 = str
                default: break
                }
            case 1:
                pos += 8
            case 5:
                pos += 4
            default:
                throw CastError.protocolError("Nieznany wireType \(wireType)")
            }
        }
        return CastMessage(
            sourceId: sourceId,
            destinationId: destinationId,
            namespace: namespace,
            payloadUtf8: payloadUtf8,
            protocolVersion: protocolVersion,
            payloadType: payloadType
        )
    }
}

struct CastSpeakerStatus {
    var reachable: Bool = false
    var isPlaying: Bool = false
    var volumeLevel: Double = 0.5
    var muted: Bool = false
    var mediaTitle: String? = nil
    var error: String? = nil
}

final class CastV2Session {
    private static let nsConnection = "urn:x-cast:com.google.cast.tp.connection"
    private static let nsHeartbeat = "urn:x-cast:com.google.cast.tp.heartbeat"
    private static let nsReceiver = "urn:x-cast:com.google.cast.receiver"
    private static let nsMedia = "urn:x-cast:com.google.cast.media"
    private static let defaultAppId = "CC1AD845"
    private static let senderId = "sender-radiobiuro-ios"
    private static let receiverId = "receiver-0"

    private let host: String
    private let port: UInt16
    private let queue = DispatchQueue(label: "pl.darostep.radiobiuro.castv2")
    private var connection: NWConnection?
    private var reqId = 1

    init(host: String, port: UInt16 = 8009) {
        self.host = host
        self.port = port
    }

    private func nextReqId() -> Int {
        defer { reqId += 1 }
        return reqId
    }

    func connect(timeoutSeconds: Double = 7.0) async throws {
        let tlsOptions = NWProtocolTLS.Options()
        sec_protocol_options_set_verify_block(
            tlsOptions.securityProtocolOptions,
            { _, _, complete in
                // Google Home / Nest uses a device-signed certificate on LAN port 8009
                complete(true)
            },
            queue
        )
        let params = NWParameters(tls: tlsOptions, tcp: NWProtocolTCP.Options())
        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            throw CastError.connectionFailed("Nieprawidłowy port \(port)")
        }
        let conn = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: params)
        self.connection = conn

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            var resumed = false
            let finish: (Result<Void, Error>) -> Void = { result in
                guard !resumed else { return }
                resumed = true
                cont.resume(with: result)
            }

            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    finish(.success(()))
                case .failed(let err):
                    finish(.failure(CastError.connectionFailed("Nie udało się połączyć z \(self.host):\(self.port) (\(err.localizedDescription))")))
                case .cancelled:
                    finish(.failure(CastError.connectionFailed("Połączenie zostało przerwane")))
                default:
                    break
                }
            }
            conn.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeoutSeconds) {
                if !resumed {
                    conn.cancel()
                    finish(.failure(CastError.timeout))
                }
            }
        }

        try await sendConnect(destination: Self.receiverId)
    }

    func close() {
        connection?.cancel()
        connection = nil
    }

    private func sendJSON(destination: String, namespace: String, payload: [String: Any]) async throws {
        guard let conn = connection else { throw CastError.connectionFailed("Brak połączenia") }
        let jsonData = try JSONSerialization.data(withJSONObject: payload)
        let jsonStr = String(data: jsonData, encoding: .utf8) ?? "{}"
        let msg = CastMessage(sourceId: Self.senderId, destinationId: destination, namespace: namespace, payloadUtf8: jsonStr)
        let body = msg.encode()

        var frame = Data(capacity: 4 + body.count)
        var bigLen = UInt32(body.count).bigEndian
        withUnsafeBytes(of: &bigLen) { frame.append(contentsOf: $0) }
        frame.append(body)

        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            conn.send(content: frame, completion: .contentProcessed { err in
                if let err = err {
                    cont.resume(throwing: CastError.connectionFailed("Błąd wysyłania: \(err.localizedDescription)"))
                } else {
                    cont.resume()
                }
            })
        }
    }

    private func sendConnect(destination: String) async throws {
        try await sendJSON(
            destination: destination,
            namespace: Self.nsConnection,
            payload: ["type": "CONNECT", "origin": [:], "userAgent": "RadioBiuro-iOS/1.0"]
        )
    }

    private func readExact(_ count: Int, timeoutSeconds: Double = 8.0) async throws -> Data {
        guard let conn = connection else { throw CastError.connectionFailed("Brak połączenia") }
        var buffer = Data()
        let deadline = Date().addingTimeInterval(timeoutSeconds)

        while buffer.count < count {
            let remaining = count - buffer.count
            let leftTime = deadline.timeIntervalSinceNow
            if leftTime <= 0 { throw CastError.timeout }

            let chunk: Data = try await withCheckedThrowingContinuation { cont in
                var resumed = false
                let finish: (Result<Data, Error>) -> Void = { res in
                    guard !resumed else { return }
                    resumed = true
                    cont.resume(with: res)
                }
                conn.receive(minimumIncompleteLength: 1, maximumLength: remaining) { data, _, isComplete, error in
                    if let error = error {
                        finish(.failure(CastError.connectionFailed(error.localizedDescription)))
                    } else if let data = data, !data.isEmpty {
                        finish(.success(data))
                    } else if isComplete {
                        finish(.failure(CastError.connectionFailed("Głośnik zamknął połączenie")))
                    } else {
                        finish(.failure(CastError.connectionFailed("Brak danych z głośnika")))
                    }
                }
                queue.asyncAfter(deadline: .now() + leftTime) {
                    if !resumed { finish(.failure(CastError.timeout)) }
                }
            }
            buffer.append(chunk)
        }
        return buffer
    }

    private func readMessage(timeoutSeconds: Double = 8.0) async throws -> CastMessage {
        let header = try await readExact(4, timeoutSeconds: timeoutSeconds)
        let length = header.withUnsafeBytes { $0.load(as: UInt32.self).bigEndian }
        guard length > 0 && length <= 1_048_576 else {
            throw CastError.protocolError("Nieprawidłowy rozmiar ramki: \(length)")
        }
        let body = try await readExact(Int(length), timeoutSeconds: timeoutSeconds)
        let msg = try CastMessage.decode(body)
        if msg.namespace == Self.nsHeartbeat && (msg.payloadJSON()["type"] as? String) == "PING" {
            let target = msg.sourceId.isEmpty ? Self.receiverId : msg.sourceId
            try await sendJSON(destination: target, namespace: Self.nsHeartbeat, payload: ["type": "PONG"])
        }
        return msg
    }

    private func waitFor(
        timeoutSeconds: Double = 9.0,
        predicate: (CastMessage, [String: Any]) throws -> Bool
    ) async throws -> (CastMessage, [String: Any]) {
        let deadline = Date().addingTimeInterval(timeoutSeconds)
        while true {
            let left = deadline.timeIntervalSinceNow
            if left <= 0 { throw CastError.timeout }
            let msg = try await readMessage(timeoutSeconds: left)
            let json = msg.payloadJSON()
            if try predicate(msg, json) {
                return (msg, json)
            }
        }
    }

    private func findTransportId(_ status: [String: Any]?) -> String? {
        guard let apps = status?["applications"] as? [[String: Any]] else { return nil }
        for app in apps {
            if (app["appId"] as? String) == Self.defaultAppId,
               let tid = app["transportId"] as? String, !tid.isEmpty {
                return tid
            }
        }
        return nil
    }

    func getReceiverStatus() async throws -> [String: Any] {
        try await sendJSON(
            destination: Self.receiverId,
            namespace: Self.nsReceiver,
            payload: ["type": "GET_STATUS", "requestId": nextReqId()]
        )
        let (_, resp) = try await waitFor { msg, json in
            msg.namespace == Self.nsReceiver && (json["type"] as? String) == "RECEIVER_STATUS"
        }
        return (resp["status"] as? [String: Any]) ?? [:]
    }

    func ensureMediaReceiver() async throws -> String {
        let status = try await getReceiverStatus()
        if let tid = findTransportId(status) { return tid }

        try await sendJSON(
            destination: Self.receiverId,
            namespace: Self.nsReceiver,
            payload: ["type": "LAUNCH", "appId": Self.defaultAppId, "requestId": nextReqId()]
        )

        let (_, resp) = try await waitFor(timeoutSeconds: 10.0) { msg, json in
            guard msg.namespace == Self.nsReceiver else { return false }
            if (json["type"] as? String) == "LAUNCH_ERROR" {
                throw CastError.protocolError("Głośnik odrzucił uruchomienie odtwarzacza")
            }
            return (json["type"] as? String) == "RECEIVER_STATUS"
                && self.findTransportId(json["status"] as? [String: Any]) != nil
        }
        guard let tid = findTransportId(resp["status"] as? [String: Any]) else {
            throw CastError.protocolError("Brak transportId po uruchomieniu Cast")
        }
        return tid
    }

    func play(station: RadioStation, speakerName: String) async throws -> CastSpeakerStatus {
        var candidates: [(String, String)] = [(station.streamURL, station.contentType)]
        if let fb = station.fallbackURL, !fb.isEmpty {
            candidates.append((fb, station.fallbackContentType ?? station.contentType))
        }

        let transportId = try await ensureMediaReceiver()
        try await sendConnect(destination: transportId)

        var lastErr: Error = CastError.protocolError("Nie udało się uruchomić strumienia")
        for (url, ctype) in candidates {
            do {
                let loadPayload: [String: Any] = [
                    "type": "LOAD",
                    "requestId": nextReqId(),
                    "autoplay": true,
                    "media": [
                        "contentId": url,
                        "streamType": "LIVE",
                        "contentType": ctype,
                        "metadata": [
                            "metadataType": 3,
                            "title": station.name,
                            "subtitle": "Na żywo • \(speakerName)"
                        ]
                    ]
                ]
                try await sendJSON(destination: transportId, namespace: Self.nsMedia, payload: loadPayload)
                _ = try await waitFor(timeoutSeconds: 10.0) { msg, json in
                    guard msg.namespace == Self.nsMedia else { return false }
                    let t = (json["type"] as? String) ?? ""
                    if t == "LOAD_FAILED" || t == "LOAD_CANCELLED" || t == "INVALID_REQUEST" {
                        throw CastError.protocolError("Głośnik odrzucił strumień (\(t))")
                    }
                    return t == "MEDIA_STATUS"
                }
                let rStatus = try await getReceiverStatus()
                let vol = rStatus["volume"] as? [String: Any]
                return CastSpeakerStatus(
                    reachable: true,
                    isPlaying: true,
                    volumeLevel: (vol?["level"] as? Double) ?? 0.5,
                    muted: (vol?["muted"] as? Bool) ?? false,
                    mediaTitle: station.name,
                    error: nil
                )
            } catch {
                lastErr = error
            }
        }
        throw lastErr
    }

    func stop() async throws -> CastSpeakerStatus {
        let status = try await getReceiverStatus()
        if let apps = status["applications"] as? [[String: Any]],
           let sessionId = apps.first?["sessionId"] as? String, !sessionId.isEmpty {
            try await sendJSON(
                destination: Self.receiverId,
                namespace: Self.nsReceiver,
                payload: ["type": "STOP", "sessionId": sessionId, "requestId": nextReqId()]
            )
            _ = try await waitFor(timeoutSeconds: 5.0) { msg, json in
                msg.namespace == Self.nsReceiver && (json["type"] as? String) == "RECEIVER_STATUS"
            }
        }
        let vol = status["volume"] as? [String: Any]
        return CastSpeakerStatus(
            reachable: true,
            isPlaying: false,
            volumeLevel: (vol?["level"] as? Double) ?? 0.5,
            muted: (vol?["muted"] as? Bool) ?? false,
            mediaTitle: nil,
            error: nil
        )
    }

    func setVolume(level: Double? = nil, muted: Bool? = nil) async throws -> CastSpeakerStatus {
        var volObj: [String: Any] = [:]
        if let level = level { volObj["level"] = min(1.0, max(0.0, level)) }
        if let muted = muted { volObj["muted"] = muted }
        try await sendJSON(
            destination: Self.receiverId,
            namespace: Self.nsReceiver,
            payload: ["type": "SET_VOLUME", "volume": volObj, "requestId": nextReqId()]
        )
        let (_, resp) = try await waitFor(timeoutSeconds: 5.0) { msg, json in
            msg.namespace == Self.nsReceiver && (json["type"] as? String) == "RECEIVER_STATUS"
        }
        let vol = (resp["status"] as? [String: Any])?["volume"] as? [String: Any]
        return CastSpeakerStatus(
            reachable: true,
            isPlaying: true,
            volumeLevel: (vol?["level"] as? Double) ?? (level ?? 0.5),
            muted: (vol?["muted"] as? Bool) ?? (muted ?? false),
            mediaTitle: nil,
            error: nil
        )
    }
}
