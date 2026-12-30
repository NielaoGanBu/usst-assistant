import CoreBluetooth
import CoreLocation
import Foundation

/// 雷达点名用的定位和教室蓝牙。只在签到页打开时工作。
@MainActor final class RadarSensor: NSObject, ObservableObject {
    @Published private(set) var fix: RadarFix?
    @Published private(set) var locationNote = "正在定位…"
    @Published private(set) var bluetoothNote = "正在等待教室信号…"
    @Published private var hits: [Int64: BeaconHit] = [:]
    private var manager: CLLocationManager?
    private var central: CBCentralManager?

    func locate() {
        guard manager == nil else { return }
        let next = CLLocationManager()
        manager = next
        next.delegate = self
        next.desiredAccuracy = kCLLocationAccuracyBest
        next.requestWhenInUseAuthorization()
    }

    func listen() { if central == nil { central = CBCentralManager(delegate: self, queue: .main) } }

    /// 广播只在短时间内有效，过期的不能再拿去签到。
    func hit(_ id: Int64) -> BeaconHit? { hits[id].flatMap { Date().timeIntervalSince($0.at) < 30 ? $0 : nil } }

    func stop() {
        manager?.stopUpdatingLocation()
        manager = nil
        central?.stopScan()
        central = nil
    }

    fileprivate func authorized(_ status: CLAuthorizationStatus) {
        switch status {
        case .authorizedAlways, .authorizedWhenInUse: manager?.startUpdatingLocation()
        case .denied, .restricted: locationNote = "没有定位权限，请到系统设置里允许"
        default: break
        }
    }

    fileprivate func moved(_ place: CLLocation) {
        guard place.horizontalAccuracy >= 0, Date().timeIntervalSince(place.timestamp) < 30 else { return }
        fix = RadarFix(latitude: place.coordinate.latitude, longitude: place.coordinate.longitude, accuracy: place.horizontalAccuracy,
                       altitude: place.verticalAccuracy > 0 ? place.altitude : nil, altitudeAccuracy: place.verticalAccuracy > 0 ? place.verticalAccuracy : nil,
                       heading: place.course >= 0 ? place.course : nil, speed: place.speed >= 0 ? place.speed : nil)
    }

    fileprivate func bluetooth(_ state: CBManagerState) {
        switch state {
        case .poweredOn: central?.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: true])
        case .poweredOff: bluetoothNote = "请打开手机蓝牙"
        case .unauthorized: bluetoothNote = "没有蓝牙权限，请到系统设置里允许"
        case .unsupported: bluetoothNote = "这台设备不支持蓝牙"
        default: break
        }
    }

    fileprivate func heard(_ data: Data?, _ name: String?) {
        if let hit = BeaconHit(manufacturer: data, name: name, at: Date()), hit.rollcallId > 0 { hits[hit.rollcallId] = hit }
    }
}

extension RadarSensor: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in authorized(status) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let place = locations.last else { return }
        Task { @MainActor in moved(place) }
    }
    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        guard (error as? CLError)?.code != .locationUnknown else { return }
        Task { @MainActor in if fix == nil, manager.authorizationStatus != .denied { locationNote = "暂时定位不到，请靠近窗边再试" } }
    }
}

extension RadarSensor: CBCentralManagerDelegate {
    nonisolated func centralManagerDidUpdateState(_ central: CBCentralManager) {
        let state = central.state
        Task { @MainActor in bluetooth(state) }
    }
    nonisolated func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let data = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data, name = advertisementData[CBAdvertisementDataLocalNameKey] as? String
        Task { @MainActor in heard(data, name) }
    }
}
