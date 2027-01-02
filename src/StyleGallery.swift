import SwiftUI

// Stable identifiers, shared with the renderer. Native font names are
// deliberately separate so a future iOS/Android renderer can map them.
// Do not bundle fonts from the user's computer.
struct CaptionFontChoice: Identifiable {
 let id:String
 let name:String
 let regular:String
 let bold:String
 static let all:[Self] = [
  .init(id:"auto",name:"По стилю",regular:"HelveticaNeue",bold:"HelveticaNeue-Bold"),
  .init(id:"helvetica",name:"Helvetica Neue",regular:"HelveticaNeue",bold:"HelveticaNeue-Bold"),
  .init(id:"avenir",name:"Avenir Next",regular:"AvenirNext-Regular",bold:"AvenirNext-Bold"),
  .init(id:"narrow",name:"Arial Narrow",regular:"ArialNarrow",bold:"ArialNarrow-Bold"),
  .init(id:"din",name:"DIN Condensed",regular:"DINCondensed-Bold",bold:"DINCondensed-Bold"),
  .init(id:"georgia",name:"Georgia",regular:"Georgia",bold:"Georgia-Bold"),
  .init(id:"times",name:"Times New Roman",regular:"TimesNewRomanPSMT",bold:"TimesNewRomanPS-BoldMT"),
  .init(id:"verdana",name:"Verdana",regular:"Verdana",bold:"Verdana-Bold"),
  .init(id:"courier",name:"Courier New",regular:"CourierNewPSMT",bold:"CourierNewPS-BoldMT"),
  .init(id:"georgiaItalic",name:"Georgia Italic",regular:"Georgia-Italic",bold:"Georgia-BoldItalic")
 ]
 static func face(_ id:String?,size:CGFloat,bold:Bool,script:Bool=false)->Font {
  if (id == nil || id == "auto") && script {
   // The renderer uses Bella Script CYR only if already present locally.
   #if os(macOS)
   if let f=NSFont(name:"Bella Script CYR",size:size){return Font(f)}
   #endif
   return .custom("Georgia-BoldItalic",fixedSize:size)
  }
  let choice=all.first{$0.id==id} ?? all[0]
  return .custom(bold ? choice.bold:choice.regular,fixedSize:size)
 }
}
struct CaptionPreset:Identifiable {
 let id:String
 let name:String
 let compactName:String
 let summary:String
 static let all:[Self] = [
  .init(id:"ordinary",name:"Обычные",compactName:"Обычные",summary:"Белая речь · крупные янтарные акценты"),
  .init(id:"cinematic",name:"Кинематографичные",compactName:"Кино",summary:"Белый набор · красный рукописный акцент"),
  .init(id:"lamp",name:"Контрастные",compactName:"Контраст",summary:"Короткая фраза · оранжевое слово")
 ]
}

// A native, vector-only sample demonstrates type on a neutral editor canvas.
// No private clip or stock footage is included.
struct CaptionDemo:View {
 let style:String
 let captionFont:String?
 let accentFont:String?
 var phase:Double=0.8
 var moving:Bool=false
 var body:some View {
  GeometryReader {g in
   let w=g.size.width, h=g.size.height
   let s=w/92
   ZStack(alignment:.topLeading) {
    Color(red:0.16,green:0.18,blue:0.21)
    Path {p in
     p.move(to:CGPoint(x:0,y:h*0.38));p.addLine(to:CGPoint(x:w,y:h*0.27))
     p.move(to:CGPoint(x:0,y:h*0.57));p.addLine(to:CGPoint(x:w,y:h*0.46))
     p.move(to:CGPoint(x:w*0.20,y:0));p.addLine(to:CGPoint(x:w*0.55,y:h))
    }.stroke(.white.opacity(0.12),lineWidth:0.7)
    Rectangle()
     .fill(.white.opacity(0.035))
     .frame(width:w*0.32,height:h*0.61)
     .rotationEffect(.degrees(17))
     .offset(x:w*0.56,y:h*0.08)
    RoundedRectangle(cornerRadius:2).fill(.black.opacity(0.22)).frame(height:h*0.26).frame(maxHeight:.infinity,alignment:.bottom)
    HStack(spacing:3) {
     Circle().fill(Color.white.opacity(0.68)).frame(width:3,height:3)
     Text("ПРИМЕР").font(.system(size:max(5,6*s),weight:.semibold)).tracking(0.4).foregroundStyle(.white.opacity(0.80))
    }.padding(6*s)
    demoText(scale:s)
     .frame(width:w*0.92,height:h*0.42)
     .position(x:w/2,y:h*0.59)
     .shadow(color:.black.opacity(0.75),radius:2*s,x:0,y:1*s)
    if moving {
     Capsule().fill(.white.opacity(0.3)).frame(width:w-12*s,height:1.5*s).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottom).padding(.bottom,5*s)
     Capsule().fill(gold).frame(width:max(2,w*phase-12*s),height:1.5*s).frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.bottomLeading).padding(.bottom,5*s).padding(.leading,6*s)
    }
   }.clipped()
  }
 }
 @ViewBuilder func demoText(scale s:CGFloat)->some View {
  let strong=accentFont ?? captionFont
  // In hover mode, make the entrance visible, then hold the readable state.
  // Approximate the real renderer's punch / fade rather than adding decorative motion.
  let fade=moving ? min(1,max(0.22,(phase-0.20)*9)) : 1
  if style=="lamp" {
   (Text("Это ").font(CaptionFontChoice.face(captionFont,size:11*s,bold:true)).foregroundColor(.white)
    + Text("важно").font(CaptionFontChoice.face(strong,size:11*s,bold:true)).foregroundColor(Color(red:1,green:80/255,blue:0)))
    .lineLimit(1).minimumScaleFactor(0.62).opacity(moving ? max(0.55,min(1,phase*5)) : 1)
  } else if style=="cinematic" {
   VStack(spacing:-1*s) {
    Text("ЭТО").font(CaptionFontChoice.face(captionFont,size:10*s,bold:true)).foregroundStyle(.white)
     .opacity(moving ? max(0.35,min(1,phase*7)):1)
    Text("важно").font(CaptionFontChoice.face(accentFont,size:35*s,bold:true,script:true))
     .foregroundStyle(Color(red:171/255,green:25/255,blue:37/255))
     .shadow(color:Color(red:1,green:239/255,blue:232/255),radius:0.5*s,x:0,y:0)
     .opacity(fade).offset(y:moving ? 4*s*pow(max(0,1-phase*3),3):0)
   }.lineLimit(1).minimumScaleFactor(0.58)
  } else {
   VStack(spacing:-1*s) {
    Text("ЭТО").font(CaptionFontChoice.face(captionFont,size:11*s,bold:true)).foregroundStyle(.white)
    Text("ВАЖНО").font(CaptionFontChoice.face(strong,size:21*s,bold:true)).foregroundStyle(LinearGradient(colors:[Color(red:1,green:0.96,blue:0.63),Color(red:1,green:0.78,blue:0.14),Color(red:0.96,green:0.59,blue:0.02)],startPoint:.top,endPoint:.bottom))
     .opacity(fade).offset(y:moving ? 3*s*pow(max(0,1-phase*3),3):0)
   }.lineLimit(1).minimumScaleFactor(0.58)
  }
 }
}
struct CaptionPresetTile:View {
 let preset:CaptionPreset
 let selected:Bool
 let captionFont:String?
 let accentFont:String?
 let onPick:()->Void
 @State private var hoverStart=Date()
 @State private var hovering=false
 @Environment(\.accessibilityReduceMotion) var reduceMotion
 var body:some View {
  Button(action:onPick) {
   VStack(alignment:.center,spacing:5) {
    TimelineView(.animation(minimumInterval:1.0/20.0,paused:!hovering || reduceMotion)) {context in
     let elapsed=max(0,context.date.timeIntervalSince(hoverStart))
     CaptionDemo(style:preset.id,captionFont:captionFont,accentFont:accentFont,phase:hovering && !reduceMotion ? (elapsed.truncatingRemainder(dividingBy:2.6)/2.6):0.8,moving:hovering && !reduceMotion)
    }
     .aspectRatio(0.76,contentMode:.fit)
     .clipShape(RoundedRectangle(cornerRadius:6))
     .overlay(RoundedRectangle(cornerRadius:6).stroke(selected ? gold : (hovering ? Color.white.opacity(0.5):Color.white.opacity(0.12)),lineWidth:selected ? 1.8:1))
     .overlay(alignment:.topTrailing) {
      if selected {Image(systemName:"checkmark.circle.fill").symbolRenderingMode(.palette).foregroundStyle(.black,gold).font(.system(size:12,weight:.bold)).padding(4)}
     }
    Text(preset.compactName).font(.system(size:10,weight:selected ? .semibold:.regular))
     .foregroundStyle(selected ? gold:Color.primary)
     .lineLimit(1).minimumScaleFactor(0.72)
   }.frame(maxWidth:.infinity)
  }
   .buttonStyle(.plain)
   .help(preset.name+" — "+preset.summary)
   .accessibilityLabel(preset.name)
   .accessibilityHint(preset.summary)
   .accessibilityAddTraits(selected ? [.isSelected]:[])
   .onHover {v in
    if v && !hovering {hoverStart=Date()}
    hovering=v
   }
 }
}
struct CaptionStyleGallery:View {
 @Binding var selection:String
 let captionFont:String?
 let accentFont:String?
 var body:some View {
  VStack(alignment:.leading,spacing:7){
   HStack{
    Text("Стиль титров").font(.headline)
    Spacer()
    Image(systemName:"cursorarrow.motionlines").font(.caption).foregroundStyle(.secondary).help("Наведите на стиль для предпросмотра")
   }
   HStack(alignment:.top,spacing:7) {
    ForEach(CaptionPreset.all){preset in
     CaptionPresetTile(preset:preset,selected:selection==preset.id,captionFont:captionFont,accentFont:accentFont) {selection=preset.id}
    }
   }
   if let p=CaptionPreset.all.first(where:{$0.id==selection}) {
    Text(p.summary).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
   }
  }
 }
}

struct CaptionFontPicker:View {
 @Binding var captionFont:String?
 @Binding var accentFont:String?
 let style:String
 @State private var expanded=false
 func row(_ title:String,_ field:Binding<String?>,script:Bool)->some View{
  VStack(alignment:.leading,spacing:3){
   Text(title).font(.caption).foregroundStyle(.secondary)
   Picker(title,selection:Binding(get:{field.wrappedValue ?? "auto"},set:{field.wrappedValue=$0=="auto" ? nil:$0})){
    ForEach(CaptionFontChoice.all){f in
     Text(f.name).tag(f.id)
    }
   }.labelsHidden().pickerStyle(.menu).accessibilityLabel(title)
   Text("Мой стиль · Аа 123").font(CaptionFontChoice.face(field.wrappedValue,size:19,bold:true,script:script))
    .foregroundStyle(script ? Color(red:0.85,green:0.30,blue:0.34):Color.primary)
    .frame(maxWidth:.infinity,alignment:.leading).lineLimit(1).minimumScaleFactor(0.75)
    .padding(7).background(.white.opacity(0.045),in:RoundedRectangle(cornerRadius:5))
  }
 }
 var body:some View {
  DisclosureGroup(isExpanded:$expanded) {
   VStack(alignment:.leading,spacing:11){
    row("Основной шрифт",$captionFont,script:false)
    row("Акцентный шрифт",$accentFont,script:style=="cinematic")
    if captionFont != nil || accentFont != nil {
     Button("Вернуть шрифты стиля"){captionFont=nil;accentFont=nil}.buttonStyle(.link)
    }
    Text("Шрифты применяются к титрам и заголовкам. Если символ недоступен, используется Helvetica Neue.").font(.caption).foregroundStyle(.secondary).fixedSize(horizontal:false,vertical:true)
   }.padding(.top,7)
  } label:{
   HStack {
    Text("Шрифты").font(.headline)
    Spacer()
    if captionFont != nil || accentFont != nil {Text("Свои").font(.caption).foregroundStyle(gold)}
   }
  }
 }
}
