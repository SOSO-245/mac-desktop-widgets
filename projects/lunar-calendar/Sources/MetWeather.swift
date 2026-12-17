import Foundation

enum CalendarWeatherProvider:String,CaseIterable {
    case openMeteo,metNo
    var title:String {self == .metNo ? "Met.no（与 HA 相同）":"Open-Meteo"}
}
struct MetWeatherForecast {
    let reading:CalendarWeatherReading
    let trend:WeatherTemperatureTrend
    static func presentation(_ symbol:String)->(String,String,Int) {
        let name=String(symbol.split(separator:"_").first ?? "")
        let night=symbol.hasSuffix("_night") || symbol.hasSuffix("_polartwilight")
        if name.contains("thunder") {return ("cloud.bolt.rain.fill","雷雨",95)}
        if name.contains("sleet") {return ("cloud.sleet.fill","雨夹雪",71)}
        if name.contains("snow") {return ("cloud.snow.fill","雪",73)}
        if name.contains("rain") {return ("cloud.rain.fill","雨",63)}
        switch name {
        case "clearsky":return (night ? "moon.stars.fill":"sun.max.fill","晴",0)
        case "fair","partlycloudy":return (night ? "cloud.moon.fill":"cloud.sun.fill","多云",2)
        case "cloudy":return ("cloud.fill","阴",3)
        case "fog":return ("cloud.fog.fill","雾",45)
        default:return ("cloud","天气",-1)
        }
    }
    static func parse(_ bytes:Data,now:Date=Date(),timezone:TimeZone = .current)throws->Self {
        guard let root=try JSONSerialization.jsonObject(with:bytes) as? [String:Any],let properties=root["properties"] as? [String:Any],let meta=properties["meta"] as? [String:Any],let units=meta["units"] as? [String:String],units["air_temperature"]=="celsius",let rows=properties["timeseries"] as? [[String:Any]],rows.count<=500 else {throw URLError(.cannotParseResponse)}
        let formatter=ISO8601DateFormatter()
        var samples:[(Date,[String:Any],String)]=[]
        for row in rows {
            guard let text=row["time"] as? String,let date=formatter.date(from:text),abs(date.timeIntervalSince(now))<12*86400,let data=row["data"] as? [String:Any],let instant=data["instant"] as? [String:Any],let details=instant["details"] as? [String:Any] else{continue}
            let period=(data["next_1_hours"] ?? data["next_6_hours"] ?? data["next_12_hours"]) as? [String:Any]
            let symbol=(period?["summary"] as? [String:Any])?["symbol_code"] as? String ?? ""
            samples.append((date,details,symbol))
        }
        samples.sort{$0.0<$1.0}
        // The latest hourly forecast at/before now is the current estimate, never an arbitrary future day.
        guard let current=samples.last(where:{$0.0<=now}),now.timeIntervalSince(current.0)<=10800 else{throw URLError(.cannotParseResponse)}
        let display=presentation(current.2)
        var reading=CalendarWeatherReading(temperature:current.1["air_temperature"] as? Double,humidity:units["relative_humidity"]=="%" ? current.1["relative_humidity"] as? Double:nil,pm25:nil,symbol:display.0,condition:display.1,checkedAt:current.0.timeIntervalSince1970)
        reading.windSpeedMs=units["wind_speed"]=="m/s" ? current.1["wind_speed"] as? Double:nil
        guard let valid=reading.validated(now:now) else{throw URLError(.cannotParseResponse)}
        var seen=Set<Double>()
        let points=samples.compactMap {sample->WeatherTemperaturePoint? in
            let time=sample.0.timeIntervalSince1970
            guard let temp=CalendarWeatherReading.number(sample.1["air_temperature"] as? Double,range:-100...65),seen.insert(time).inserted else{return nil}
            return WeatherTemperaturePoint(time:time,temperature:temp)
        }
        var calendar=Calendar(identifier:.gregorian);calendar.timeZone=timezone
        let today=calendar.startOfDay(for:now)
        var days:[WeatherForecastDay]=[]
        for offset in 0..<7 {
            guard let start=calendar.date(byAdding:.day,value:offset,to:today),let end=calendar.date(byAdding:.day,value:1,to:start) else{continue}
            let group=samples.filter{$0.0>=start && $0.0<end}
            let temperatures=group.compactMap{CalendarWeatherReading.number($0.1["air_temperature"] as? Double,range:-100...65)}
            guard let minimum=temperatures.min(),let maximum=temperatures.max() else{continue}
            let midday=start.addingTimeInterval(12*3600)
            let symbol=group.min{abs($0.0.timeIntervalSince(midday))<abs($1.0.timeIntervalSince(midday))}?.2 ?? ""
            days.append(WeatherForecastDay(time:start.timeIntervalSince1970,minimum:minimum,maximum:maximum,code:presentation(symbol).2,rainProbability:nil))
        }
        return Self(reading:valid,trend:WeatherTemperatureTrend(points:points,loadedAt:now,days:days,timezone:timezone.identifier))
    }
}
actor MetWeatherClient {
    static let shared=MetWeatherClient()
    #if UNIFIED_DESK
    private var stopped = false
    func stop() {
        stopped = true
        tasks.values.forEach { $0.cancel() }
    }
    #endif
    private struct Cache:Codable {var data:Data;var expires:Date;var modified:String?}
    private var cache:[String:Cache]=[:]
    private var tasks:[String:Task<Data,Error>]=[:]
    private let folder=FileManager.default.urls(for:.cachesDirectory,in:.userDomainMask)[0].appendingPathComponent("LunarCalendar/MetWeather")
    static func coordinate(_ value:Double)->String {String(format:"%.4f",locale:Locale(identifier:"en_US_POSIX"),(value*10000).rounded(.towardZero)/10000)}
    private func expiry(_ response:HTTPURLResponse,now:Date)->Date {
        let formatter=DateFormatter();formatter.locale=Locale(identifier:"en_US_POSIX");formatter.timeZone=TimeZone(secondsFromGMT:0);formatter.dateFormat="EEE, dd MMM yyyy HH:mm:ss zzz"
        let server=response.value(forHTTPHeaderField:"Expires").flatMap{formatter.date(from:$0)} ?? now
        return max(server,now.addingTimeInterval(3600))
    }
    func forecast(_ city:WeatherCity) async throws->MetWeatherForecast {
        #if UNIFIED_DESK
        guard !stopped else { throw CancellationError() }
        #endif
        guard city.valid else{throw URLError(.badURL)}
        let key=Self.coordinate(city.latitude)+"_"+Self.coordinate(city.longitude)
        let file=folder.appendingPathComponent(key+".json")
        if cache[key]==nil,let data=try? Data(contentsOf:file),data.count<2_000_000 {cache[key]=try? JSONDecoder().decode(Cache.self,from:data)}
        if let entry=cache[key],entry.expires>Date() {return try MetWeatherForecast.parse(entry.data)}
        if let task=tasks[key] {return try MetWeatherForecast.parse(await task.value)}
        let previous=cache[key]
        let url=CalendarWeatherAPI.url("https://api.met.no/weatherapi/locationforecast/2.0/compact",[.init(name:"lat",value:Self.coordinate(city.latitude)),.init(name:"lon",value:Self.coordinate(city.longitude))])
        let task=Task<Data,Error> {
            var request=URLRequest(url:url);request.setValue("MacDesktopWidgets-LunarCalendar/1.5.0 https://github.com/SOSO-245/mac-desktop-widgets",forHTTPHeaderField:"User-Agent")
            if let modified=previous?.modified {request.setValue(modified,forHTTPHeaderField:"If-Modified-Since")}
            let configuration=URLSessionConfiguration.ephemeral;configuration.timeoutIntervalForRequest=18;configuration.timeoutIntervalForResource=25
            let session=URLSession(configuration:configuration,delegate:WeatherRedirectPolicy(),delegateQueue:nil);defer{session.invalidateAndCancel()}
            let (bytes,response)=try await session.data(for:request)
            guard let http=response as? HTTPURLResponse,[200,304].contains(http.statusCode),bytes.count<1_000_000 else{throw URLError(.badServerResponse)}
            let data:Data
            if http.statusCode==304 {guard let previous else{throw URLError(.badServerResponse)};data=previous.data} else{data=bytes}
            _ = try MetWeatherForecast.parse(data)
            let entry=Cache(data:data,expires:self.expiry(http,now:Date()),modified:http.value(forHTTPHeaderField:"Last-Modified") ?? previous?.modified)
            self.cache[key]=entry
            try? FileManager.default.createDirectory(at:self.folder,withIntermediateDirectories:true)
            if let bytes=try? JSONEncoder().encode(entry) {try? bytes.write(to:file,options:.atomic);try? FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)}
            return data
        }
        tasks[key]=task
        defer{tasks[key]=nil}
        return try MetWeatherForecast.parse(await task.value)
    }
}
