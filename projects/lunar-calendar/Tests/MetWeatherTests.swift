import Foundation
@main struct MetWeatherTests {
 @MainActor static func main() async throws {
  let now=Date(timeIntervalSince1970:1780012800);let iso=ISO8601DateFormatter()
  var count=0
  func check(_ value:Bool,_ label:String) {count+=1;precondition(value,label)}
  var rows:[[String:Any]]=[]
  for hour in -1...175 {
   rows.append(["time":iso.string(from:now.addingTimeInterval(Double(hour)*3600)),"data":["instant":["details":["air_temperature":Double(12+hour%8),"relative_humidity":67,"wind_speed":2.3]],"next_1_hours":["summary":["symbol_code":hour==0 ? "rain_night":"partlycloudy_day"]]]])
  }
  var properties:[String:Any]=["meta":["units":["air_temperature":"celsius","relative_humidity":"%","wind_speed":"m/s"]],"timeseries":rows]
  func data()throws->Data {try JSONSerialization.data(withJSONObject:["properties":properties])}
  let parsed=try MetWeatherForecast.parse(data(),now:now,timezone:TimeZone(secondsFromGMT:0)!)
  check(parsed.reading.temperature==12,"current uses current hour")
  check(parsed.reading.condition=="雨","current rain summary")
  check(parsed.reading.humidity==67 && parsed.reading.windSpeedMs==2.3,"humidity/wind units")
  check(parsed.reading.pm25==nil,"MET never invents air quality")
  check(parsed.trend.samples(.day,now:now).count==25,"future 24h")
  check(parsed.trend.samples(.nextWeek,now:now).count==169,"future week")
  check(parsed.trend.days.count==7,"seven days")
  check(parsed.trend.days.allSatisfy{$0.rainProbability==nil},"no fabricated precipitation probability")
  check(MetWeatherForecast.presentation("heavyrainandthunder_day").2==95,"storm")
  check(MetWeatherForecast.presentation("lightsnowshowers_night").2==73,"snow")
  check(MetWeatherForecast.presentation("clearsky_night").0=="moon.stars.fill","night")
  check(MetWeatherForecast.presentation("sleet_day").1=="雨夹雪","sleet")
  check(MetWeatherForecast.presentation("unknown_day").2 == -1,"unknown not sunny")
  check(MetWeatherClient.coordinate(36.123456)=="36.1234","coordinate 4 decimals")
  check(MetWeatherClient.coordinate(-36.123456)=="-36.1234","negative coordinate")
  properties["meta"]=["units":["air_temperature":"fahrenheit"]]
  check((try? MetWeatherForecast.parse(data(),now:now))==nil,"reject Fahrenheit")
  properties["meta"]=["units":["air_temperature":"celsius"]]
  properties["timeseries"]=Array(rows.dropFirst(3))
  check((try? MetWeatherForecast.parse(data(),now:now))==nil,"future-only data is not current")
  properties["timeseries"]=Array(rows.prefix(1))
  check((try? MetWeatherForecast.parse(data(),now:now.addingTimeInterval(4*3600)))==nil,"stale forecast rejected")
  if CommandLine.arguments.contains("--live") {
   let city=WeatherCity(id:0,name:"济南市中区",latitude:36.65,longitude:117,admin1:nil,country:nil)
   let live=try await MetWeatherClient.shared.forecast(city)
   check(live.reading.temperature != nil && live.reading.humidity != nil,"live current")
   check(live.trend.samples(.day).count>=20 && live.trend.days.count==7,"live forecast")
   let cached=try await MetWeatherClient.shared.forecast(city)
   check(cached.reading.checkedAt==live.reading.checkedAt,"cached result reused")
   print("Live Met.no: \(live.reading.condition), \(live.reading.temperature ?? -999)°C; \(live.trend.days.count) days")
  }
  print("\(count) Met.no checks passed")
 }
}
