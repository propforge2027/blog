import Foundation
import Combine
import CoreLocation

/// 给碎念自动填写地点：定位 + 反向地理编码，失败时提示手动填写。
final class LocationProvider: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var place = ""
    @Published var message = ""
    @Published var isLocating = false

    private let manager = CLLocationManager()
    private let geocoder = CLGeocoder()

    override init() {
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
    }

    func requestLocation() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.isLocating else { return }
            self.isLocating = true
            self.message = ""

            switch self.manager.authorizationStatus {
            case .notDetermined:
                self.manager.requestWhenInUseAuthorization()
            case .authorizedWhenInUse, .authorizedAlways:
                self.manager.requestLocation()
            case .denied, .restricted:
                self.isLocating = false
                self.message = "定位权限未开启，可以手动填写地点"
            @unknown default:
                self.isLocating = false
                self.message = "定位不可用，可以手动填写地点"
            }
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            switch manager.authorizationStatus {
            case .authorizedWhenInUse, .authorizedAlways:
                if self.isLocating { manager.requestLocation() }
            case .denied, .restricted:
                self.isLocating = false
                self.message = "定位权限未开启，可以手动填写地点"
            default:
                break
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.first else { return }
        geocoder.reverseGeocodeLocation(location, preferredLocale: Locale(identifier: "zh_CN")) { [weak self] placemarks, _ in
            DispatchQueue.main.async {
                guard let self else { return }
                if let mark = placemarks?.first {
                    let formatted = Self.format(mark)
                    if formatted.isEmpty {
                        self.message = "没有解析到地址，可以手动填写"
                    } else {
                        self.place = formatted
                    }
                } else {
                    self.message = "没有解析到地址，可以手动填写"
                }
                self.isLocating = false
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async { [weak self] in
            self?.isLocating = false
            self?.message = "定位失败，可以手动填写地点"
        }
    }

    private static func format(_ mark: CLPlacemark) -> String {
        var parts: [String] = []
        for value in [mark.locality, mark.subLocality, mark.name] {
            guard let value, !value.isEmpty, !parts.contains(value) else { continue }
            parts.append(value)
        }
        if parts.isEmpty, let area = mark.administrativeArea, !area.isEmpty {
            parts.append(area)
        }
        return parts.joined(separator: " · ")
    }
}
