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

    private var tint: Color { NotchTab.weather.accent }

    var body: some View {
        VStack(spacing: 8) {
            if !appState.weatherEnabled {
                VStack(spacing: 12) {
                    NotchEmptyState(
                        systemName: "cloud.sun.fill",
                        title: "Weather is off",
                        message: "Turn it on to see local conditions. Uses Open-Meteo: no account, no tracking.",
                        tint: tint
                    )
                    .frame(maxHeight: 150)
                    Button {
                        appState.weatherEnabled = true
                        service.requestAndFetch()
                    } label: {
                        Text("Turn on Weather")
                            .font(.notch(size: 12, weight: .bold))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 16)
                            .frame(height: 30)
                            .background(Capsule().fill(Color.white))
                    }
                    .buttonStyle(PressableButtonStyle())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if service.current == nil && (service.isLoading || service.errorMessage == nil) {
                // Still waiting for location or the forecast; only a real error shows the error state.
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let w = service.current {
                weatherContent(w)
            } else {
                VStack(spacing: 12) {
                    NotchEmptyState(
                        systemName: "wifi.slash",
                        title: "Couldn’t load the weather",
                        message: service.errorMessage,
                        tint: tint
                    )
                    .frame(maxHeight: 150)
                    Button("Try Again") { service.requestAndFetch() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear {
            if appState.weatherEnabled && service.current == nil {
                service.requestAndFetch()
            }
        }
    }

    @ViewBuilder
    private func weatherContent(_ w: WeatherData) -> some View {
        let sky = w.skyColors
        HStack(spacing: 18) {
            VStack(alignment: .leading, spacing: 2) {
                SectionLabel(text: "Now", tint: .white.opacity(0.8))
                HStack(alignment: .top, spacing: 2) {
                    Text("\(Int(w.temperature.rounded()))")
                        .font(.notch(size: 58, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text(w.unitSymbol)
                        .font(.notch(size: 20, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.8))
                        .padding(.top, 10)
                }
                Text(w.condition)
                    .font(.notch(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                HStack(spacing: 10) {
                    Label("\(Int(w.windspeed.rounded())) km/h", systemImage: "wind")
                    Button {
                        service.requestAndFetch()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Refresh weather")
                }
                .font(.notch(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
                .padding(.top, 4)
            }
            Spacer(minLength: 0)
            Image(systemName: w.sfSymbol)
                .font(.notch(size: 70))
                .symbolRenderingMode(.multicolor)
                .shadow(color: sky.last?.opacity(0.8) ?? .clear, radius: 24)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            // Sky gradient that follows the conditions.
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(LinearGradient(colors: sky, startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(Color.white.opacity(0.15), lineWidth: 0.7)
                )
        }
        .overlay(alignment: .bottomTrailing) {
            Text("Open-Meteo")
                .font(.notch(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.6))
                .padding(10)
        }
        .accessibilityElement(children: .combine)
    }
}

extension WeatherData {
    /// Background gradient for the conditions (WMO weather codes).
    var skyColors: [Color] {
        switch weatherCode {
        case 0:
            return [Color(red: 0.13, green: 0.45, blue: 0.95), Color(red: 0.36, green: 0.78, blue: 1.0)]
        case 1, 2, 3:
            return [Color(red: 0.22, green: 0.40, blue: 0.72), Color(red: 0.52, green: 0.66, blue: 0.86)]
        case 45, 48:
            return [Color(red: 0.32, green: 0.36, blue: 0.42), Color(red: 0.55, green: 0.59, blue: 0.64)]
        case 51...67, 80...82:
            return [Color(red: 0.16, green: 0.22, blue: 0.42), Color(red: 0.30, green: 0.44, blue: 0.64)]
        case 71...77:
            return [Color(red: 0.42, green: 0.55, blue: 0.75), Color(red: 0.78, green: 0.86, blue: 0.96)]
        case 95...99:
            return [Color(red: 0.18, green: 0.12, blue: 0.36), Color(red: 0.42, green: 0.30, blue: 0.62)]
        default:
            return [Color(red: 0.25, green: 0.32, blue: 0.45), Color(red: 0.45, green: 0.52, blue: 0.64)]
        }
    }
}
