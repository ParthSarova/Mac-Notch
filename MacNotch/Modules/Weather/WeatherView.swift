// WeatherView.swift
// Local weather using Open-Meteo (free, no key, attribution required).
// Data source: https://open-meteo.com — open source, GDPR-compliant.

import SwiftUI
import CoreLocation

// MARK: - WeatherService

@MainActor
final class WeatherService: NSObject, ObservableObject, CLLocationManagerDelegate {
    static let shared = WeatherService()

    @Published var current: WeatherData?
    @Published var errorMessage: String?
    @Published var isLoading = false

    private let locationManager = CLLocationManager()
    private var lastLocation: CLLocation?
    private var fetchTask: Task<Void, Never>?

    override private init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyKilometer
    }

    func requestAndFetch() {
        switch locationManager.authorizationStatus {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedAlways:
            locationManager.requestLocation()
        default:
            errorMessage = "Location access denied. Enable in System Settings → Privacy → Location Services."
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else { return }
        Task { @MainActor [weak self] in
            self?.lastLocation = location
            await self?.fetchWeather(lat: location.coordinate.latitude, lon: location.coordinate.longitude)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor [weak self] in
            self?.errorMessage = "Location error: \(error.localizedDescription)"
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            if manager.authorizationStatus == .authorizedAlways {
                manager.requestLocation()
            }
        }
    }

    private func fetchWeather(lat: Double, lon: Double) async {
        isLoading = true
        errorMessage = nil
        fetchTask?.cancel()
        fetchTask = Task {
            do {
                let unit = AppState.shared.weatherUnit == .celsius ? "celsius" : "fahrenheit"
                let url = URL(string: "https://api.open-meteo.com/v1/forecast?latitude=\(lat)&longitude=\(lon)&current_weather=true&temperature_unit=\(unit)&windspeed_unit=kmh")!
                let (data, _) = try await URLSession.shared.data(from: url)
                if let json = try? JSONDecoder().decode(OpenMeteoResponse.self, from: data) {
                    current = WeatherData(
                        temperature: json.current_weather.temperature,
                        windspeed: json.current_weather.windspeed,
                        weatherCode: json.current_weather.weathercode,
                        unit: AppState.shared.weatherUnit
                    )
                }
            } catch {
                if !Task.isCancelled {
                    errorMessage = "Weather fetch failed. Check your internet connection."
                }
            }
            isLoading = false
        }
    }
}

struct OpenMeteoResponse: Codable {
    let current_weather: CurrentWeather
    struct CurrentWeather: Codable {
        let temperature: Double
        let windspeed: Double
        let weathercode: Int
    }
}

struct WeatherData {
    let temperature: Double
    let windspeed: Double
    let weatherCode: Int
    let unit: WeatherUnit

    var unitSymbol: String { unit == .celsius ? "°C" : "°F" }

    var condition: String {
        // WMO weather interpretation codes
        switch weatherCode {
        case 0: return "Clear sky"
        case 1, 2, 3: return "Partly cloudy"
        case 45, 48: return "Foggy"
        case 51...67: return "Drizzle"
        case 71...77: return "Snow"
        case 80...82: return "Rain showers"
        case 85, 86: return "Snow showers"
        case 95: return "Thunderstorm"
        case 96, 99: return "Thunderstorm with hail"
        default: return "Unknown"
        }
    }

    var sfSymbol: String {
        switch weatherCode {
        case 0: return "sun.max.fill"
        case 1, 2, 3: return "cloud.sun.fill"
        case 45, 48: return "cloud.fog.fill"
        case 51...67: return "cloud.drizzle.fill"
        case 71...77: return "cloud.snow.fill"
        case 80...82: return "cloud.rain.fill"
        case 95...99: return "cloud.bolt.rain.fill"
        default: return "cloud.fill"
        }
    }
}

// MARK: - WeatherView

struct WeatherView: View {
    @StateObject private var service = WeatherService.shared
    @EnvironmentObject var appState: AppState

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                if !appState.weatherEnabled {
                    VStack(spacing: 10) {
                        Image(systemName: "cloud.sun")
                            .font(.notch(size: 40))
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
                        Text("Weather is disabled")
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
                        Text("Enable it in Settings to get local weather.")
                            .font(.notch(size: 11))
                            .foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
                            .multilineTextAlignment(.center)
                        Button("Enable Weather") {
                            appState.weatherEnabled = true
                            service.requestAndFetch()
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }
                } else if service.isLoading {
                    ProgressView("Loading weather…")
                        .foregroundStyle(.white.opacity(notchTextOpacity(0.6)))
                } else if let err = service.errorMessage {
                    VStack(spacing: 8) {
                        Image(systemName: "wifi.slash").font(.notch(size: 32)).foregroundStyle(.white.opacity(notchTextOpacity(0.3)))
                        Text(err).font(.notch(size: 12)).foregroundStyle(.white.opacity(notchTextOpacity(0.5))).multilineTextAlignment(.center).padding(.horizontal, 20)
                        Button("Try Again") { service.requestAndFetch() }.buttonStyle(.bordered).controlSize(.small)
                    }
                } else if let w = service.current {
                    weatherContent(w)
                } else {
                    Button("Get Weather") { service.requestAndFetch() }
                        .buttonStyle(.borderedProminent)
                }

                Text("Powered by Open-Meteo.com — open-source, no API key, no tracking.")
                    .font(.notch(size: 9))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.25)))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if appState.weatherEnabled && service.current == nil {
                service.requestAndFetch()
            }
        }
    }

    @ViewBuilder
    private func weatherContent(_ w: WeatherData) -> some View {
        VStack(spacing: 6) {
            Image(systemName: w.sfSymbol)
                .font(.notch(size: 52))
                .foregroundStyle(.yellow.opacity(0.9))
                .symbolRenderingMode(.multicolor)

            Text("\(Int(w.temperature))\(w.unitSymbol)")
                .font(.notch(size: 42, weight: .thin))
                .foregroundStyle(.white)

            Text(w.condition)
                .font(.notch(size: 14))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.7)))

            HStack(spacing: 16) {
                Label("\(Int(w.windspeed)) km/h", systemImage: "wind")
                    .font(.notch(size: 11))
                    .foregroundStyle(.white.opacity(notchTextOpacity(0.5)))
            }

            Button("Refresh") { service.requestAndFetch() }
                .font(.notch(size: 11))
                .foregroundStyle(.white.opacity(notchTextOpacity(0.4)))
                .buttonStyle(.plain)
        }
    }
}
