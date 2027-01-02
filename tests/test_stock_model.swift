import Foundation
import AppKit
@main struct ModelSmoke {
 @MainActor static func main() throws {
    let folder=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
    let imageURL=URL(fileURLWithPath:CommandLine.arguments[2])
    let m=Model()
    m.openProject(folder)
    precondition(m.cinemaEnabled)
    let topics=stockTopics(rows:m.rows,total:m.plan!.total)
    precondition(topics.first?.query=="modern apartment kitchen interior")
    let credit=StockCredit(id:"test-local",title:"Synthetic demo",creator:"ReelCut",source:"Openverse",landing:"https://openverse.org",license:"CC0",licenseURL:"https://creativecommons.org/publicdomain/zero/1.0/")
    let stock=StockImage(credit:credit,preview:imageURL,original:imageURL,width:1280,height:720)
    let topic=topics.first!
    try m.insertStock(stock,topic:topic,data:Data(contentsOf:imageURL))
    precondition(m.cinemaEffects.count==1)
    precondition(m.cinemaEffects[0].start==topic.start)
    precondition(m.cinemaEffects[0].stockCredit != nil)
    precondition(m.stockCredits.count==1)
    precondition(fm.fileExists(atPath: m.stockCredits[0].assetPath))
    let file=folder.appendingPathComponent("Источники иллюстраций.txt")
    let credits=try String(contentsOf:file,encoding:.utf8)
    precondition(credits.contains("CC0"))
    let reloaded=Model();reloaded.openProject(folder)
    precondition(reloaded.stockCredits.count==1)
    if CommandLine.arguments.contains("--delete") {
      reloaded.deleteCinema(reloaded.cinemaEffects[0].id)
      precondition(reloaded.stockCredits.isEmpty)
      let deleted=try String(contentsOf:file,encoding:.utf8)
      precondition(!deleted.contains("CC0"))
    }
    print("Topics, timing, persistence, credits and reopen: OK")
 }
}
