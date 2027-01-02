import SwiftUI
import AVKit
import UniformTypeIdentifiers

let studioBackground = Color(red:0.064,green:0.072,blue:0.082)
let studioPanel = Color(red:0.104,green:0.115,blue:0.129)
let studioLine = Color.white.opacity(0.085)

struct StudioChoice: View {
 let icon: String
 let title: String
 let detail: String
 let selected: Bool
 let action: () -> Void
 @State private var hovered = false
 var body: some View {
  Button(action:action) {
   HStack(spacing:10) {
    Image(systemName:icon).font(.system(size:17,weight:.medium))
     .foregroundStyle(selected ? gold : .secondary)
     .frame(width:27,height:30)
    VStack(alignment:.leading,spacing:3) {
     Text(title).font(.system(size:12,weight:.semibold))
     Text(detail).font(.system(size:10)).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    }
    Spacer(minLength:0)
    if selected {Image(systemName:"checkmark.circle.fill").foregroundStyle(gold).font(.caption)}
   }.padding(9).frame(maxWidth:.infinity,alignment:.leading)
    .background(selected ? gold.opacity(0.105) : hovered ? Color.white.opacity(0.07) : Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:9))
    .overlay {RoundedRectangle(cornerRadius:9).strokeBorder(selected ? gold.opacity(0.7):studioLine,lineWidth:1)}
  }.buttonStyle(.plain).onHover{hovered=$0}
   .accessibilityValue(selected ? "Выбрано" : "Не выбрано")
 }
}

struct GradeGallery: View {
 @Binding var selected:String
 @State private var hover:String?
 struct Grade:Identifiable {
  let id:String;let title:String;let swatches:[Color];let description:String
 }
 private let grades:[Grade]=[
  .init(id:"none",title:"Исходный",swatches:[Color(red:0.23,green:0.29,blue:0.31),Color(red:0.53,green:0.56,blue:0.57),Color(red:0.86,green:0.85,blue:0.82)],description:"Без коррекции"),
  .init(id:"lamp",title:"Дома с лампой",swatches:[Color(red:0.17,green:0.10,blue:0.07),Color(red:0.62,green:0.35,blue:0.20),Color(red:0.96,green:0.82,blue:0.62)],description:"Тёплые тени · кремовый свет"),
  .init(id:"bright",title:"Светлый интерьер",swatches:[Color(red:0.30,green:0.35,blue:0.36),Color(red:0.70,green:0.74,blue:0.73),Color(red:0.97,green:0.96,blue:0.91)],description:"Светлее · мягкие полутона"),
  .init(id:"soft",title:"Мягкий контраст",swatches:[Color(red:0.13,green:0.17,blue:0.18),Color(red:0.56,green:0.60,blue:0.61),Color(red:0.91,green:0.91,blue:0.87)],description:"Глубже тени · спокойный цвет")
 ]
 var body: some View {
  VStack(alignment:.leading,spacing:8) {
   Text("Цветокоррекция").font(.subheadline.weight(.semibold))
   LazyVGrid(columns:[GridItem(.flexible(),spacing:7),GridItem(.flexible(),spacing:7)],spacing:8) {
    ForEach(grades) {g in
     Button {selected=g.id} label:{
      VStack(alignment:.leading,spacing:5) {
       GeometryReader {geo in
        HStack(spacing:0) {
         ForEach(Array(g.swatches.enumerated()),id:\.offset) {_,c in Rectangle().fill(c)}
        }
        .overlay(alignment:.center) {
         RoundedRectangle(cornerRadius:2).strokeBorder(g.swatches[2].opacity(0.85),lineWidth:1)
          .frame(width:geo.size.width*0.45,height:geo.size.height*0.72)
        }
       }.frame(height:34).clipShape(RoundedRectangle(cornerRadius:5))
       Text(g.title).font(.system(size:10,weight:.medium)).lineLimit(2).frame(maxWidth:.infinity,alignment:.leading)
      }.padding(5)
       .background(hover==g.id ? Color.white.opacity(0.085):Color.white.opacity(0.035),in:RoundedRectangle(cornerRadius:7))
       .overlay {RoundedRectangle(cornerRadius:7).strokeBorder(selected==g.id ? gold:studioLine,lineWidth:1)}
     }.buttonStyle(.plain).onHover{over in hover=over ? g.id : (hover==g.id ? nil:hover)}
      .help(g.description).accessibilityValue(selected==g.id ? "Выбрано":"Не выбрано")
    }
   }
   Text(grades.first(where:{$0.id==(hover ?? selected)})?.description ?? "").font(.caption2).foregroundStyle(.secondary)
  }
 }
}

struct StudioRecent:Identifiable {
 let folder:URL
 let title:String
 let date:Date
 var id:URL{folder}
 static func read()->[StudioRecent] {
  let list=(try? FileManager.default.contentsOfDirectory(at:movies,includingPropertiesForKeys:[.contentModificationDateKey],options:[.skipsHiddenFiles])) ?? []
  return list.compactMap{url -> StudioRecent? in
   guard FileManager.default.fileExists(atPath:url.appendingPathComponent("plan.json").path),
    let data=try? Data(contentsOf:url.appendingPathComponent("config.json")),
    let config=try? JSONDecoder().decode(Config.self,from:data) else{return nil}
   let name=config.paths.count==1 ? (config.paths[0] as NSString).lastPathComponent : "Проект · \(config.paths.count) клипов"
   return StudioRecent(folder:url,title:name,date:(try? url.resourceValues(forKeys:[.contentModificationDateKey]))?.contentModificationDate ?? .distantPast)
  }.sorted{$0.date>$1.date}.prefix(5).map{$0}
 }
}

struct StudioWelcome: View {
 @ObservedObject var m:Model
 @State private var target=false
 @State private var recents:[StudioRecent]=[]
 var body:some View {
  ScrollView {
   VStack(alignment:.leading,spacing:24) {
    VStack(alignment:.leading,spacing:7) {
     Text(m.paths.isEmpty ? "Начните новый монтаж" : "Материал выбран").font(.system(size:31,weight:.bold)).tracking(-0.8)
     Text(m.paths.isEmpty ? "Добавьте видео, настройте стиль и соберите ролик на своём компьютере." : "Проверьте исходник и параметры слева. Затем запустите разбор речи.").font(.callout).foregroundStyle(.secondary)
    }
    if m.paths.count==1, let player=m.player, m.showing=="Исходник" {
     HStack(alignment:.top,spacing:24) {
      VideoPlayer(player:player).aspectRatio(9.0/16.0,contentMode:.fit).frame(maxWidth:234,maxHeight:390)
       .clipShape(RoundedRectangle(cornerRadius:10))
      VStack(alignment:.leading,spacing:12) {
       Label(m.label,systemImage:"film").font(.headline).fixedSize(horizontal:false,vertical:true)
       Label("Исходный файл не изменяется",systemImage:"lock").font(.caption).foregroundStyle(.secondary)
       Button(m.captionsOnly ? "Создать субтитры":"Разобрать речь"){m.go("analyze")}
        .buttonStyle(.borderedProminent).controlSize(.large)
        .disabled(m.readingDates || (m.trialMode && !m.options.validTrialTitles))
       Button("Заменить видео…"){m.choose(0)}
      }.frame(maxWidth:.infinity,alignment:.leading)
     }.frame(maxWidth:.infinity,alignment:.leading)
    } else {
     VStack(spacing:14) {
      Image(systemName:"film.stack").font(.system(size:42,weight:.ultraLight)).foregroundStyle(gold)
      Text("Перетащите видео сюда").font(.title2.weight(.semibold))
      Text("MP4, MOV и другие видеофайлы · до 5 минут, со сценарием до 10").font(.callout).foregroundStyle(.secondary)
      Button {m.choose(0)} label:{Label("Выбрать видео",systemImage:"plus").padding(.horizontal,10)}
       .buttonStyle(.borderedProminent).controlSize(.large)
      Text("или откройте готовую сборку").font(.caption).foregroundStyle(.secondary)
     }.frame(maxWidth:.infinity,minHeight:255)
      .background(target ? gold.opacity(0.06):studioPanel,in:RoundedRectangle(cornerRadius:14))
      .overlay {RoundedRectangle(cornerRadius:14).strokeBorder(target ? gold:studioLine,style:StrokeStyle(lineWidth:target ? 2:1,dash:[6,5]))}
      .dropDestination(for:URL.self){urls,_ in m.acceptMedia(urls)} isTargeted:{target=$0}
    }
    HStack(spacing:13) {
     Label("Обработка на устройстве",systemImage:"lock.shield").foregroundStyle(.secondary)
     Spacer()
     Label("Вертикальный ролик · 9:16",systemImage:"rectangle.portrait").foregroundStyle(.secondary)
    }.font(.caption)
    Divider()
    HStack {
     Text("Недавние проекты").font(.headline)
     Spacer()
     Button {m.choose(2)} label:{Label("Открыть другой",systemImage:"folder")}.buttonStyle(.borderless)
    }
    if recents.isEmpty {Text("Здесь будут ваши сохранённые сборки.").foregroundStyle(.secondary).font(.callout)}
    else {
     VStack(spacing:1) {
      ForEach(recents) {recent in
       Button {m.openProject(recent.folder)} label:{
        HStack(spacing:11) {
         Image(systemName:"film").font(.system(size:17,weight:.light)).foregroundStyle(.secondary).frame(width:30)
         VStack(alignment:.leading,spacing:4) {
          Text(recent.title).font(.callout.weight(.medium)).lineLimit(1)
          Text(recent.date.formatted(date:.abbreviated,time:.shortened)).font(.caption2).foregroundStyle(.secondary)
         }
         Spacer()
         Image(systemName:"chevron.right").font(.caption).foregroundStyle(.secondary)
        }.padding(9).contentShape(Rectangle())
       }.buttonStyle(.plain)
       Divider().opacity(0.45)
      }
     }.background(studioPanel,in:RoundedRectangle(cornerRadius:9))
    }
   }.padding(28).frame(maxWidth:820,alignment:.leading).frame(maxWidth:.infinity,alignment:.top)
  }.onAppear{recents=StudioRecent.read()}
 }
}
