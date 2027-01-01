import SwiftUI
import AVKit

struct QueuePanel:View {
 @ObservedObject var m:Model
 var body:some View {
  VStack(alignment:.leading,spacing:14){
   Text("Порядок клипов").font(.title.bold())
   Picker("Сортировка",selection:Binding(get:{m.queue.mode},set:{m.sort($0)})){
    ForEach(Ordering.allCases,id:\.self){o in Text(o.rawValue).tag(o)}
   }.labelsHidden().pickerStyle(.segmented)
   if m.readingDates {ProgressView("Читаю даты съёмки…")}
   else if m.queue.mode == .date {
    Text("От ранних к поздним. Файлы без даты съёмки идут в конце по имени.").foregroundStyle(.secondary)
   } else {
    Text(m.queue.mode == .name ? "Числа в имени учитываются по порядку, например IMG_2 перед IMG_10." : "Перетащите строку или воспользуйтесь стрелками. Порядок сохранится при переключении режимов.").foregroundStyle(.secondary)
   }
   List {
    ForEach(Array(m.paths.enumerated()),id:\.element){i,path in
     HStack(spacing:12){
      Text(String(i+1)).monospacedDigit().frame(width:35,alignment:.trailing).foregroundStyle(gold)
      if m.queue.mode == .manual {Image(systemName:"line.3.horizontal").foregroundStyle(.secondary)}
      Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).help(path)
      Spacer()
      if m.queue.mode == .date {
       if let date=m.queue.dates[path]{Text(date.formatted(date:.numeric,time:.standard)).monospacedDigit().foregroundStyle(.secondary)}
       else {Text("Без даты").foregroundStyle(.secondary)}
      }
      if m.queue.mode == .manual {
       Button{m.queue.move(i,i-1)}label:{Image(systemName:"arrow.up")}.disabled(i==0)
       Button{m.queue.move(i,i+1)}label:{Image(systemName:"arrow.down")}.disabled(i==m.paths.count-1)
      }
      Button{m.queue.remove(path)}label:{Image(systemName:"xmark.circle")}.help("Убрать из списка")
     }.buttonStyle(.borderless).padding(.vertical,6).moveDisabled(m.queue.mode != .manual)
    }.onMove{indices,destination in
     guard m.queue.mode == .manual else{return}
     var list=m.paths;list.move(fromOffsets:indices,toOffset:destination)
     m.queue.manual=list;m.queue.paths=list
    }
   }.listStyle(.inset).clipShape(RoundedRectangle(cornerRadius:10)).disabled(m.readingDates)
  }.padding(24).frame(maxWidth:.infinity,maxHeight:.infinity)
 }
}

struct TakesPanel:View {
 @ObservedObject var m:Model
 var body:some View {
  HStack(spacing:20){
   VStack(alignment:.leading,spacing:12){
    Text("Похожие дубли").font(.title.bold())
    Text("Сравните видео и выберите по одному варианту. Для разных фраз можно оставить все.").foregroundStyle(.secondary)
    ScrollView {
     ForEach(m.groups.indices,id:\.self){g in
      VStack(alignment:.leading,spacing:10){
       HStack{
        Text("Группа \(g+1)").font(.headline)
        Spacer()
        Button(m.choices[g]==0 ? "✓ Оставить все" : "Оставить все"){m.choices[g]=0}.tint(m.choices[g]==0 ? gold:Color.gray)
       }
       ForEach(m.groups[g].indices,id:\.self){i in
        let t=m.groups[g][i]
        HStack{
         Button {m.audition(t)} label:{Image(systemName:"play.circle.fill").font(.title2)}.buttonStyle(.plain).foregroundStyle(gold).accessibilityLabel("Смотреть дубль \(i+1)")
         VStack(alignment:.leading,spacing:4){
          Text((t.path as NSString).lastPathComponent+"   ·   "+seconds(Int(t.source*30))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          Text(t.text).fixedSize(horizontal:false,vertical:true)
         }
         Spacer()
         Button(m.choices[g]==i+1 ? "✓ Выбран":"Оставить"){m.choices[g]=i+1}.tint(m.choices[g]==i+1 ? gold:Color.gray)
        }.padding(10).background(m.choices[g]==i+1 ? gold.opacity(0.13):Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
       }
      }.padding(.bottom,18)
     }
    }
   }
   VStack {
    Text(m.showing).font(.caption).lineLimit(1)
    if let p=m.player {VideoPlayer(player:p).frame(height:420).clipShape(RoundedRectangle(cornerRadius:11))}
    Text("Оригинальный звук").foregroundStyle(.secondary)
   }.frame(width:236)
  }.padding(20)
 }
}
