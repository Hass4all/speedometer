import SwiftUI
import WebKit
import CoreLocation
import UserNotifications
import AVFoundation

@main
struct SpeedometerApp: App {
    @StateObject private var engine = LocationEngine()
    var body: some Scene {
        WindowGroup {
            WebView(engine: engine)
                .ignoresSafeArea()
                .onAppear { engine.start() }
        }
    }
}

struct WebView: UIViewRepresentable {
    let engine: LocationEngine
    func makeUIView(context: Context) -> WKWebView {
        let cfg = WKWebViewConfiguration()
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = []
        let web = WKWebView(frame: .zero, configuration: cfg)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.backgroundColor = .black
        engine.webView = web
        if let url = Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "www") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
        return web
    }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct Camera: Decodable {
    let lat: Double; let lon: Double; let type: Int; let name: String
    init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        lat = try c.decode(Double.self); lon = try c.decode(Double.self)
        type = try c.decode(Int.self); name = try c.decode(String.self)
    }
}

final class LocationEngine: NSObject, ObservableObject, CLLocationManagerDelegate {
    weak var webView: WKWebView?
    private let manager = CLLocationManager()
    private var cameras: [Camera] = []
    private var lastHeading: Double? = nil
    private var warnedKey: String? = nil
    private var closeKey: String? = nil
    private var repeatAt = Date.distantPast
    private var player: AVAudioPlayer?

    override init() {
        super.init()
        if let url = Bundle.main.url(forResource: "cameras", withExtension: "json"),
           let data = try? Data(contentsOf: url),
           let list = try? JSONDecoder().decode([Camera].self, from: data) {
            cameras = list
        }
    }

    func start() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.distanceFilter = kCLDistanceFilterNone
        manager.activityType = .automotiveNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        // Always is required for reliable background warnings.
        manager.requestAlwaysAuthorization()
        manager.startUpdatingLocation()
        manager.startUpdatingHeading()
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        if manager.authorizationStatus == .authorizedAlways || manager.authorizationStatus == .authorizedWhenInUse {
            manager.startUpdatingLocation()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        if loc.course >= 0 && loc.speed > 1 { lastHeading = loc.course }
        feedWeb(loc)
        checkCameras(loc)
    }

    private func feedWeb(_ loc: CLLocation) {
        let speed = loc.speed >= 0 ? String(loc.speed) : "null"
        let heading = loc.course >= 0 ? String(loc.course) : "null"
        let ts = Int(loc.timestamp.timeIntervalSince1970 * 1000)
        let js = "if(window.onPosition){onPosition({coords:{latitude:\(loc.coordinate.latitude),longitude:\(loc.coordinate.longitude),accuracy:\(max(loc.horizontalAccuracy,0)),speed:\(speed),heading:\(heading)},timestamp:\(ts)});}"
        DispatchQueue.main.async { self.webView?.evaluateJavaScript(js, completionHandler: nil) }
    }

    private func bearing(_ a: CLLocationCoordinate2D, _ b: CLLocationCoordinate2D) -> Double {
        let dLon = (b.longitude - a.longitude) * .pi / 180
        let lat1 = a.latitude * .pi / 180, lat2 = b.latitude * .pi / 180
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(y, x) * 180 / .pi + 360).truncatingRemainder(dividingBy: 360)
    }

    private func checkCameras(_ loc: CLLocation) {
        var best: Camera? = nil
        var bestD = Double.greatestFiniteMagnitude
        for cam in cameras {
            let dLat = (cam.lat - loc.coordinate.latitude) * 111320
            let dLon = (cam.lon - loc.coordinate.longitude) * 69000
            if dLat * dLat + dLon * dLon > 400 * 400 { continue }
            let d = loc.distance(from: CLLocation(latitude: cam.lat, longitude: cam.lon))
            if d >= bestD { continue }
            // Ahead only (last known heading counts even when stopped), same rule as web.
            if let h = lastHeading, d > 40 {
                let diff = abs((bearing(loc.coordinate, CLLocationCoordinate2D(latitude: cam.lat, longitude: cam.lon)) - h + 540).truncatingRemainder(dividingBy: 360) - 180)
                if diff > 75 { continue }
            }
            bestD = d; best = cam
        }
        guard let cam = best, bestD <= 200 else {
            if bestD > 350 { warnedKey = nil; closeKey = nil }
            return
        }
        let key = "\(cam.name)|\(cam.lat)"
        let types = ["Speed camera","Dual speed camera","Red-light & speed camera","Average speed camera","Red-light camera"]
        let typeName = types.indices.contains(cam.type) ? types[cam.type] : "Camera"
        if bestD <= 200 && warnedKey != key {
            warnedKey = key
            alert(title: "⚠ \(typeName) ahead", body: "\(Int(bestD)) m — \(cam.name.capitalized)", strong: false)
        }
        if bestD <= 100 {
            if closeKey != key {
                closeKey = key; repeatAt = Date().addingTimeInterval(15)
                alert(title: "⚠ Very close — \(typeName)", body: "\(Int(bestD)) m — \(cam.name.capitalized)", strong: true)
            } else if Date() > repeatAt {
                repeatAt = Date().addingTimeInterval(15)
                alert(title: "⚠ Very close — \(typeName)", body: "\(Int(bestD)) m — \(cam.name.capitalized)", strong: true)
            }
        }
    }

    private func alert(title: String, body: String, strong: Bool) {
        // Sound even in background (audio background mode + playback session).
        try? AVAudioSession.sharedInstance().setCategory(.playback, options: [.mixWithOthers, .duckOthers])
        try? AVAudioSession.sharedInstance().setActive(true)
        playTone(strong: strong)
        let content = UNMutableNotificationContent()
        content.title = title; content.body = body; content.sound = .default
        content.interruptionLevel = .timeSensitive
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    private func playTone(strong: Bool) {
        // Generate a short two-beep WAV in memory.
        let rate = 44100.0
        let beeps: [(Double, Double)] = strong ? [(880,0.15),(0,0.08),(880,0.15),(0,0.08),(1320,0.25)] : [(660,0.14),(0,0.06),(990,0.2)]
        var samples: [Int16] = []
        for (freq, dur) in beeps {
            let n = Int(rate * dur)
            for i in 0..<n {
                let t = Double(i) / rate
                let env = min(1.0, Double(i) / 400.0) * min(1.0, Double(n - i) / 400.0)
                samples.append(freq == 0 ? 0 : Int16(sin(2 * .pi * freq * t) * 0.5 * env * 32767))
            }
        }
        var data = Data()
        let byteCount = samples.count * 2
        func append32(_ v: UInt32) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 4)) }
        func append16(_ v: UInt16) { var x = v.littleEndian; data.append(Data(bytes: &x, count: 2)) }
        data.append("RIFF".data(using: .ascii)!); append32(UInt32(36 + byteCount))
        data.append("WAVEfmt ".data(using: .ascii)!); append32(16); append16(1); append16(1)
        append32(UInt32(rate)); append32(UInt32(rate) * 2); append16(2); append16(16)
        data.append("data".data(using: .ascii)!); append32(UInt32(byteCount))
        samples.withUnsafeBufferPointer { data.append(Data(buffer: $0)) }
        player = try? AVAudioPlayer(data: data)
        player?.volume = 1.0
        player?.play()
    }
}
