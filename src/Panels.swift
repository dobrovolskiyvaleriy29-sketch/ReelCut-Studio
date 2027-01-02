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
    Text(m.hasScript ? "Дубли по сценарию":"Похожие дубли").font(.title.bold())
    Text(m.hasScript ? "Рекомендуемый дубль выбирается по полноте и совпадению с текстом сценария. Проверьте произношение и сохраните нужный вариант." : "Сравните видео и выберите по одному варианту. Для разных фраз можно оставить все.").foregroundStyle(.secondary)
    ScrollView {
     ForEach(m.groups.indices,id:\.self){g in
      VStack(alignment:.leading,spacing:10){
       HStack{
        Text("Группа \(g+1)").font(.headline)
        Spacer()
        Button(m.choices[g]==0 ? "✓ Оставить все" : "Оставить все"){m.choices[g]=0}.tint(m.choices[g]==0 ? gold:Color.gray)
       }
       if let match=m.groups[g].first(where:{$0.recommended == true})?.scriptMatch {
        Text("По сценарию: "+match).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
       }
       ForEach(m.groups[g].indices,id:\.self){i in
        let t=m.groups[g][i]
        HStack{
         Button {m.audition(t)} label:{Image(systemName:"play.circle.fill").font(.title2)}.buttonStyle(.plain).foregroundStyle(gold).accessibilityLabel("Смотреть дубль \(i+1)")
         VStack(alignment:.leading,spacing:4){
          Text((t.path as NSString).lastPathComponent+"   ·   "+seconds(Int(t.source*30))).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
          if t.recommended == true {Label("Рекомендуемый дубль",systemImage:"checkmark.seal").font(.caption.weight(.medium)).foregroundStyle(gold)}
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

/// Reference text is intentionally separate from captions and export.
struct ScriptInputPanel:View {
 @ObservedObject var m:Model
 @State private var editing=false
 @State private var draft=""
 var body:some View {
  VStack(alignment:.leading,spacing:7) {
   Label("Сценарий ролика",systemImage:"doc.text").font(.headline)
   if m.hasScript {
    Label("Загружен · "+String(m.scriptText.split(whereSeparator:{$0.isWhitespace}).count)+" слов",systemImage:"checkmark.circle.fill").font(.caption).foregroundStyle(gold)
    Text(m.scriptText).font(.caption).foregroundStyle(.secondary).lineLimit(3)
    HStack {
     Button("Изменить"){draft=m.scriptText;editing=true}
     Button("Убрать"){m.scriptText=""}.buttonStyle(.link)
    }.controlSize(.small)
   } else {
    Text("Необязательно. Помогает отличить повторные дубли от живой речи.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
    Button{draft=m.scriptText;editing=true}label:{Label("Добавить сценарий",systemImage:"plus").frame(maxWidth:.infinity)}
   }
   Button{m.chooseScript()}label:{Label("Загрузить TXT / MD",systemImage:"doc.badge.plus").frame(maxWidth:.infinity)}
   Text("Текст сверяется локально. Не заменяет распознанные слова.").font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
  }.padding(.vertical,4)
  .sheet(isPresented:$editing) {
   VStack(alignment:.leading,spacing:14) {
    Text("Сценарий ролика").font(.title2.bold())
    Text("Вставьте только текст речи. Ремарки и заголовки лучше убрать.").foregroundStyle(.secondary)
    TextEditor(text:$draft).font(.body).scrollContentBackground(.hidden).padding(8)
     .background(Color.white.opacity(0.045),in:RoundedRectangle(cornerRadius:8))
     .frame(minHeight:240).accessibilityLabel("Текст сценария")
    HStack {
     Text("\(draft.count) / 30 000").font(.caption.monospacedDigit()).foregroundStyle(draft.count>30000 ? Color.red:.secondary)
     Spacer()
     Button("Отмена"){editing=false}.keyboardShortcut(.cancelAction)
     Button("Сохранить"){m.scriptText=draft.trimmingCharacters(in:.whitespacesAndNewlines);editing=false}
      .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(draft.count>30000)
    }
   }.padding(22).frame(width:570,height:380)
  }
 }
}
