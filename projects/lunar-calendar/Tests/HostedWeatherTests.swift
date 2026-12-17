#if UNIFIED_DESK
import Foundation
import DeskCore

/// Link against DeskCore with the staged CalendarWeather* and MetWeather sources.
/// This is a separate process using the in-memory home source only.
@main struct HostedWeatherTests {
    @MainActor static func main() async {
        precondition(CommandLine.arguments.contains("--self-test"))
        let signals = DeskSignals.shared
        let weather = CalendarWeatherStore()
        precondition(weather.source == .home)
        weather.start()
        precondition(weather.reading == nil && signals.duckWeather == nil)

        let now = Date().timeIntervalSince1970
        func sample(_ symbol: String, _ stamp: Double) -> DeskWeather {
            DeskWeather(temperature: 7, humidity: 62, pm25: 11,
                        symbol: symbol, condition: "天气", checkedAt: stamp, timezone: "Asia/Shanghai")
        }
        signals.homeWeather = sample("cloud.rain.fill", now)
        precondition(weather.reading?.temperature == 7 && weather.reading?.humidity == 62)
        precondition(signals.duckWeather?.condition == "rainy" && signals.duckWeather?.checkedAt == now)
        signals.homeWeather = sample("snowflake", now)
        precondition(signals.duckWeather?.condition == "snowy")
        signals.homeWeather = sample("snowflake", now - 11_000)
        precondition(weather.reading == nil && signals.duckWeather == nil)
        signals.homeWeather = sample("sun.max.fill", now)
        precondition(signals.duckWeather?.condition == "sunny")
        signals.homeWeather = nil
        precondition(weather.reading == nil && signals.duckWeather == nil)
        weather.stop()
        signals.homeWeather = sample("cloud.bolt.rain.fill", now)
        await Task.yield()
        precondition(weather.reading == nil && signals.duckWeather == nil)
        print("PASS: in-memory Home → Calendar → duck, fresh/expired/missing data and teardown")
    }
}
#endif
