import Foundation
import Security
import ImageIO
import UniformTypeIdentifiers
import AppKit

struct StockCredit: Codable, Equatable {
    let id: String
    let title: String
    let creator: String
    let source: String
    let landing: String
    let license: String
    let licenseURL: String
    var assetPath: String = ""
    var creditLine: String {
        let name = creator.isEmpty ? "Unknown creator" : creator
        return "\(title) — \(name) / \(source) · \(license)\n\(landing)\n\(licenseURL)\nИспользовано как иллюстрация; кадрирование и анимация возможны."
    }
    var imageLabel: String {
        if source == "Pexels" { return String("Иллюстрация · \(creator) / Pexels".prefix(180)) }
        return String("Иллюстрация · \(creator) · \(license)".prefix(180))
    }
}
struct StockImage: Identifiable, Equatable {
    var id: String { credit.id }
    let credit: StockCredit
    let preview: URL
    let original: URL
    let width: Int
    let height: Int
}
enum StockProvider: String, CaseIterable, Identifiable {
    case both = "Оба", openverse = "Openverse", pexels = "Pexels"
    var id: String { rawValue }
}
enum StockError: LocalizedError {
    case response, denied, rate, tooLarge, badImage, noKey, invalidURL, keychain
    var errorDescription: String? {
        switch self {
        case .response: return "Сервис не ответил. Повторите поиск."
        case .denied: return "API-ключ не принят. Проверьте настройки Pexels."
        case .rate: return "Лимит запросов исчерпан. Попробуйте позже."
        case .tooLarge: return "Изображение превышает допустимый размер."
        case .badImage: return "Не удалось открыть безопасное изображение JPEG/PNG."
        case .noKey: return "Добавьте API-ключ Pexels."
        case .invalidURL: return "Источник изображения не поддерживается."
        case .keychain: return "Не удалось сохранить ключ в Связке ключей macOS."
        }
    }
}
enum StockKey {
    private static var query: [String: Any] {
        [kSecClass as String:kSecClassGenericPassword,
         kSecAttrService as String:(Bundle.main.bundleIdentifier ?? "org.reelcut.studio")+".stock.pexels",
         kSecAttrAccount as String:"api"]
    }
    @MainActor static func load() -> String {
        var q=query; q[kSecReturnData as String]=true; q[kSecMatchLimit as String]=kSecMatchLimitOne
        var result: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary,&result)==errSecSuccess,
              let data=result as? Data, let key=String(data:data,encoding:.utf8) else { return "" }
        return key
    }
    @MainActor static func save(_ key:String) throws {
        let value=key.trimmingCharacters(in:.whitespacesAndNewlines)
        guard value.count <= 256, !value.contains("\n"), !value.contains("\r") else { throw StockError.keychain }
        let q=query
        if value.isEmpty {
            let r=SecItemDelete(q as CFDictionary)
            guard r==errSecSuccess || r==errSecItemNotFound else {throw StockError.keychain};return
        }
        let data=Data(value.utf8)
        let r=SecItemUpdate(q as CFDictionary,[kSecValueData as String:data] as CFDictionary)
        if r==errSecItemNotFound {
            var add=q; add[kSecValueData as String]=data
            guard SecItemAdd(add as CFDictionary,nil)==errSecSuccess else {throw StockError.keychain}
        } else if r != errSecSuccess {throw StockError.keychain}
    }
}
// Reject redirects, cookies, local addresses, arbitrary URLs, tracking and unbounded responses.
private final class StockRedirectGuard: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session:URLSession,task:URLSessionTask,willPerformHTTPRedirection response:HTTPURLResponse,newRequest request:URLRequest,completionHandler:@escaping (URLRequest?)->Void){completionHandler(nil)}
}
enum StockSearch {
    static let userAgent="ReelCut Studio/0.11.1 (https://github.com/dobrovolskiyvaleriy29-sketch/ReelCut-Studio)"
    private static let guardDelegate=StockRedirectGuard()
    private static let session:URLSession = {
        let c=URLSessionConfiguration.ephemeral; c.timeoutIntervalForRequest=15;c.timeoutIntervalForResource=30
        c.httpShouldSetCookies=false;c.httpCookieStorage=nil;c.urlCache=nil;c.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration:c,delegate:guardDelegate,delegateQueue:nil)
    }()
    static func trusted(_ url:URL,hosts:Set<String>) -> Bool {
        guard url.scheme?.lowercased()=="https",url.user==nil,url.password==nil,url.port==nil || url.port==443,
              let host=url.host?.lowercased() else {return false}
        return hosts.contains(host)
    }
    static let imageHosts:Set<String>=["live.staticflickr.com","upload.wikimedia.org","images.pexels.com","api.openverse.org"]
    static let pageHosts:Set<String>=["www.flickr.com","flickr.com","commons.wikimedia.org","www.pexels.com","pexels.com"]
    static func remote(_ req:URLRequest,limit:Int,expectedImage:Bool=false) async throws -> Data {
        let (bytes,response)=try await session.bytes(for:req)
        guard let http=response as? HTTPURLResponse else {throw StockError.response}
        switch http.statusCode {case 200...299:break;case 401,403:throw StockError.denied;case 429:throw StockError.rate;default:throw StockError.response}
        if expectedImage {
            let mime=http.mimeType?.lowercased() ?? ""
            guard ["image/jpeg","image/png"].contains(mime) else {throw StockError.badImage}
        }
        guard response.expectedContentLength <= Int64(limit) else {throw StockError.tooLarge}
        var data=Data();data.reserveCapacity(min(limit,max(0,Int(response.expectedContentLength))))
        for try await byte in bytes {
            if data.count>=limit {throw StockError.tooLarge}
            data.append(byte)
        }
        return data
    }
    private static func request(_ url:URL) -> URLRequest {
        var r=URLRequest(url:url);r.setValue(userAgent,forHTTPHeaderField:"User-Agent");r.timeoutInterval=15;return r
    }
    private static func obj(_ d:Data)throws->[String:Any] {
        guard let dict=try JSONSerialization.jsonObject(with:d) as? [String:Any] else {throw StockError.response}
        return dict
    }
    static func openverse(_ query:String) async throws->[StockImage] {
        var c=URLComponents(string:"https://api.openverse.org/v1/images/")!
        c.queryItems=[.init(name:"q",value:String(query.prefix(120))),.init(name:"license",value:"cc0,pdm,by"),
                      .init(name:"page_size",value:"20"),.init(name:"mature",value:"false"),.init(name:"size",value:"medium,large")]
        let data=try await remote(request(c.url!),limit:3_000_000)
        return parseOpenverse(try obj(data))
    }
    static func parseOpenverse(_ json:[String:Any])->[StockImage] {
        let rows=json["results"] as? [[String:Any]] ?? []
        return Array(rows.compactMap{ r -> StockImage? in
            guard let id=r["id"] as? String,UUID(uuidString:id) != nil,
                  let license=r["license"] as? String,["cc0","pdm","by"].contains(license),
                  let link=r["license_url"] as? String,let lu=URL(string:link),
                  trusted(lu,hosts:["creativecommons.org","www.creativecommons.org"]),
                  let image=r["url"] as? String,let url=URL(string:image),trusted(url,hosts:imageHosts.subtracting(["api.openverse.org"])),
                  let page=r["foreign_landing_url"] as? String,let landing=URL(string:page),trusted(landing,hosts:pageHosts),
                  let width=r["width"] as? Int,let height=r["height"] as? Int,width>=480,height>=320,
                  width<=12000,height<=12000,width*height<=45_000_000,
                  (r["mature"] as? Bool) != true else {return nil}
            let creator=r["creator"] as? String ?? ""
            if license=="by" && creator.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty {return nil}
            let expected = license=="by" ? "/licenses/by/" : license=="cc0" ? "/publicdomain/zero/" : "/publicdomain/mark/"
            guard lu.path.hasPrefix(expected) else {return nil}
            let version=r["license_version"] as? String ?? ""
            let name=license=="by" ? "CC BY "+version : license=="cc0" ? "CC0" : "Public Domain Mark"
            let thumb=URL(string:"https://api.openverse.org/v1/images/\(id)/thumb/")!
            let credit=StockCredit(id:"ov-"+id,title:String((r["title"] as? String ?? "Untitled").prefix(200)),
                                  creator:String(creator.prefix(120)),source:"Openverse",landing:page,license:name,licenseURL:link)
            return StockImage(credit:credit,preview:thumb,original:url,width:width,height:height)
        }.prefix(6))
    }
    static func pexels(_ query:String,key:String) async throws->[StockImage] {
        guard !key.isEmpty else {throw StockError.noKey}
        var c=URLComponents(string:"https://api.pexels.com/v1/search")!
        c.queryItems=[.init(name:"query",value:String(query.prefix(120))),.init(name:"per_page",value:"8"),.init(name:"locale",value:"en-US")]
        var req=request(c.url!);req.setValue(key,forHTTPHeaderField:"Authorization")
        return parsePexels(try obj(await remote(req,limit:1_500_000)))
    }
    static func parsePexels(_ json:[String:Any])->[StockImage] {
        Array((json["photos"] as? [[String:Any]] ?? []).compactMap{r -> StockImage? in
            guard let id=r["id"] as? Int,id>0,let page=r["url"] as? String,
                  let landing=URL(string:page),trusted(landing,hosts:["www.pexels.com","pexels.com"]),
                  let ch=r["photographer"] as? String,!ch.isEmpty,
                  let src=r["src"] as? [String:String],let medium=src["medium"],let large=src["large2x"] ?? src["large"],
                  let thumb=URL(string:medium),let original=URL(string:large),
                  trusted(thumb,hosts:["images.pexels.com"]),trusted(original,hosts:["images.pexels.com"]),
                  let w=r["width"] as? Int,let h=r["height"] as? Int,w>=480,h>=320 else{return nil}
            let credit=StockCredit(id:"px-\(id)",title:String((r["alt"] as? String ?? "Photo (\(id))").prefix(200)),creator:String(ch.prefix(120)),
                                  source:"Pexels",landing:page,license:"Pexels License",licenseURL:"https://www.pexels.com/license/")
            return StockImage(credit:credit,preview:thumb,original:original,width:w,height:h)
        }.prefix(6))
    }
    static func imageData(_ url:URL,preview:Bool) async throws -> Data {
        guard trusted(url,hosts:imageHosts) else {throw StockError.invalidURL}
        let data=try await remote(request(url),limit:preview ? 3_000_000 : 20_000_000,expectedImage:true)
        guard let source=CGImageSourceCreateWithData(data as CFData,nil),CGImageSourceGetCount(source)==1,
              let type=CGImageSourceGetType(source) as String?,["public.jpeg","public.png"].contains(type),
              let props=CGImageSourceCopyPropertiesAtIndex(source,0,nil) as? [CFString:Any],
              let w=props[kCGImagePropertyPixelWidth] as? NSNumber,let h=props[kCGImagePropertyPixelHeight] as? NSNumber,
              w.doubleValue>0,h.doubleValue>0,w.doubleValue*h.doubleValue<=45_000_000,
              let cg=CGImageSourceCreateThumbnailAtIndex(source,0,[kCGImageSourceCreateThumbnailFromImageAlways:true,kCGImageSourceCreateThumbnailWithTransform:true,kCGImageSourceThumbnailMaxPixelSize:preview ? 360:1920] as CFDictionary)
        else {throw StockError.badImage}
        let result=NSMutableData()
        guard let dest=CGImageDestinationCreateWithData(result,UTType.jpeg.identifier as CFString,1,nil) else {throw StockError.badImage}
        CGImageDestinationAddImage(dest,cg,[kCGImageDestinationLossyCompressionQuality:0.90] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else {throw StockError.badImage}
        return result as Data
    }
}
