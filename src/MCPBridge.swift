import SwiftUI
import AVKit
import CryptoKit
import Darwin

struct MCPRow:Codable {let start:Int;let end:Int;let text:String;let words:[String];let accents:[Int]}
struct MCPClip:Codable {let id:String;let source:Int;let start:Int;let count:Int;let sourceStart:Int}
struct MCPLayer:Codable {let id:String;let kind:String;let start:Int;let count:Int;let scale:Double;let opacity:Double;let volume:Double}
struct MCPEffect:Codable {let id:String;let kind:String;let start:Int;let end:Int}
struct MCPSnapshot:Codable {
    let version:Int
    let session:String
    let revision:String
    let heartbeat:Double
    let expires:Double
    let pid:Int
    let mode:String
    let totalFrames:Int
    let fps:Int
    let clipCount:Int
    let mediaCount:Int
    let rows:[MCPRow]
    let clips:[MCPClip]
    let media:[MCPLayer]
    let effects:[MCPEffect]
    let candidates:[AssistantCandidate]
}
struct MCPProposal:Codable,Identifiable,Equatable {
    let version:Int;let id:String;let session:String;let revision:String;let created:Double
    let goal:String;let candidateIDs:[Int]
}
struct MCPStatus:Codable {let session:String;let proposal_id:String;let status:String;let message:String;let updated:Double}
struct MCPReview:Identifiable {let proposal:MCPProposal;let edits:[AssistantCandidate];var id:String{proposal.id}}

@MainActor final class MCPBridgeController:ObservableObject {
    @Published private(set) var enabled=false
    @Published private(set) var pending:MCPReview?
    @Published private(set) var message=""
    @Published private(set) var expires=0.0
    private var session=""
    private var job:URL?
    private var opening=false
    private var openedState:AssistantState?
    let directory:URL
    private let encoder:JSONEncoder={let e=JSONEncoder();e.outputFormatting=[.sortedKeys];return e}()
    init(directory:URL=home.appendingPathComponent("Library/Application Support/ReelCut Studio/MCP/bridge",isDirectory:true)){self.directory=directory}
    private var now:Double {Date().timeIntervalSince1970}
    private func revision(_ m:Model)throws->String {
        SHA256.hash(data:try encoder.encode(m.assistantState)).map{String(format:"%02x",$0)}.joined()
    }
    private func verifyDirectory()throws {
        try fm.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let a=try fm.attributesOfItem(atPath:directory.path)
        guard a[.type] as? FileAttributeType == .typeDirectory,
              (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((a[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0 else{throw CocoaError(.fileWriteNoPermission)}
    }
    private func read<T:Decodable>(_ type:T.Type,_ name:String)throws->T? {
        let f=directory.appendingPathComponent(name)
        guard fm.fileExists(atPath:f.path) else{return nil}
        let a=try fm.attributesOfItem(atPath:f.path)
        guard a[.type] as? FileAttributeType == .typeRegular,
              (a[.ownerAccountID] as? NSNumber)?.uint32Value == getuid(),
              ((a[.posixPermissions] as? NSNumber)?.intValue ?? 0o777) & 0o077 == 0,
              ((a[.size] as? NSNumber)?.intValue ?? Int.max)<=512*1024 else{throw CocoaError(.fileReadNoPermission)}
        return try JSONDecoder().decode(type,from:Data(contentsOf:f))
    }
    private func write<T:Encodable>(_ value:T,_ name:String)throws {
        try verifyDirectory()
        let data=try encoder.encode(value)
        guard data.count<=512*1024 else{throw CocoaError(.fileWriteOutOfSpace)}
        let f=directory.appendingPathComponent(name)
        try data.write(to:f,options:.atomic)
        try fm.setAttributes([.posixPermissions:0o600],ofItemAtPath:f.path)
    }
    private func remove(_ name:String) {
        let f=directory.appendingPathComponent(name)
        if fm.fileExists(atPath:f.path) {try? fm.removeItem(at:f)}
    }
    func enable(_ m:Model) {
        guard !enabled,let current=m.job,m.plan != nil,!m.pending,!m.busy,!m.installed else{message="Сначала откройте готовую сборку.";return}
        do {
            try verifyDirectory()
            // Replace only this application-owned bridge, never project data.
            remove("snapshot.json");remove("proposal.json");remove("status.json")
            session=UUID().uuidString;job=current;expires=now+1800;enabled=true
            message="Доступ включён для этой сборки на 30 минут."
            try publish(m)
        }catch{revoke();message="Не удалось открыть локальный MCP: "+error.localizedDescription}
    }
    func revoke() {
        if enabled {
            // This bridge directory only stores ephemeral local communication.
            remove("snapshot.json");remove("proposal.json");remove("status.json")
        }
        enabled=false;pending=nil;session="";job=nil;expires=0;opening=false;openedState=nil;message="Доступ выключен."
    }
    private func publish(_ m:Model)throws {
        let rows=m.rows.map{MCPRow(start:$0.start,end:$0.end,text:String($0.text.prefix(160)),words:$0.words.map{String($0.prefix(100))},accents:$0.selected)}
        let clips=m.timeline?.clips.map{c in MCPClip(id:c.id,source:c.source,start:m.timeline!.position(of:c),count:c.count,sourceStart:c.start)} ?? []
        let layers=m.mediaTracks.items.map{MCPLayer(id:$0.id,kind:$0.kind.rawValue,start:$0.start,count:$0.count,scale:$0.scale,opacity:$0.opacity,volume:$0.volume)}
        let effects=m.cinemaEffects.map{MCPEffect(id:$0.id,kind:$0.kind,start:$0.start,end:$0.end)}
        let snap=MCPSnapshot(version:1,session:session,revision:try revision(m),heartbeat:now,expires:expires,
             pid:Int(ProcessInfo.processInfo.processIdentifier),mode:m.captionsOnly ? "captions":m.cinemaEnabled ? "cinematic":m.options.dynamic == true ? "dynamic":"basic",totalFrames:m.editTotal,fps:30,clipCount:clips.count,mediaCount:layers.count,rows:rows,clips:clips,media:layers,effects:effects,candidates:m.assistantAvailable)
        try write(snap,"snapshot.json")
    }
    func tick(_ m:Model) {
        guard enabled else{return}
        guard m.job==job,now<expires,m.plan != nil,!m.pending,!m.installed else{revoke();return}
        if m.busy {return}
        do {
            try publish(m)
            if opening {return}
            if let p=try read(MCPProposal.self,"proposal.json") {
                let current=try revision(m)
                let available=m.assistantAvailable
                let selected=p.candidateIDs.compactMap{id in available.first{$0.id==id}}
                let valid=p.version==1 && p.session==session && p.revision==current &&
                    UUID(uuidString:p.id) != nil && p.created<=now+5 && now-p.created<1800 &&
                    !p.goal.isEmpty && p.goal.count<=300 && (1...8).contains(p.candidateIDs.count) &&
                    Set(p.candidateIDs).count==p.candidateIDs.count && selected.count==p.candidateIDs.count &&
                    (selected.allSatisfy{!$0.action.externalPanel} || (selected.count==1 && selected[0].action.externalPanel))
                if valid {if pending?.id != p.id {pending=MCPReview(proposal:p,edits:selected);message="Codex предложил правки. Просмотрите их в MCP."}}
                else {finish(p,status:"stale_or_invalid",message:"Лента изменилась или предложение недействительно. Запросите новый план.")}
            } else{pending=nil}
        }catch{message="Ошибка MCP: "+error.localizedDescription;pending=nil;remove("snapshot.json")}
    }
    private func finish(_ p:MCPProposal,status:String,message text:String) {
        try? write(MCPStatus(session:session,proposal_id:p.id,status:status,message:text,updated:now),"status.json")
        // A second writer cannot publish a new file until the old one is gone.
        if let onDisk=try? read(MCPProposal.self,"proposal.json"),onDisk.id==p.id {remove("proposal.json")}
        pending=nil;message=text;opening=false;openedState=nil
    }
    func reject() {if let review=pending{finish(review.proposal,status:"rejected",message:"Предложение отклонено пользователем.")}}
    func approve(_ ids:Set<Int>,reviewedCuts:Set<Int>,model m:Model) {
        guard let review=pending,enabled,!m.busy,!opening,job==m.job,(try? revision(m))==review.proposal.revision else{if let p=pending?.proposal{finish(p,status:"stale_or_invalid",message:"Проект изменился. Запросите новый план.")};return}
        let chosen=review.edits.filter{ids.contains($0.id) && !$0.action.externalPanel}
        guard !chosen.isEmpty,chosen.allSatisfy({!$0.action.cut || reviewedCuts.contains($0.id)})else{message="Выберите правки и прослушайте диапазоны обрезки.";return}
        let before=m.assistantState
        let info=m.applyAssistant(chosen)
        let changed=m.assistantState != before
        finish(review.proposal,status:changed ? "applied":"not_applied",message:info)
        try? publish(m)
    }
    func beginAsset(_ m:Model)->AssistantCandidate? {
        guard let review=pending,enabled,!m.busy,!opening,review.edits.count==1,
              let p=review.edits.first,p.action.externalPanel,(try? revision(m))==review.proposal.revision else{return nil}
        opening=true;openedState=m.assistantState
        message="Открыт графический редактор. Добавьте слой после просмотра."
        return p
    }
    func finishAsset(_ m:Model) {
        guard opening,let review=pending,let before=openedState else{return}
        let changed=m.mediaTracks != before.media || m.options.cinema != before.options.cinema
        finish(review.proposal,status:changed ? "applied":"cancelled",message:changed ? "Выбранный графический материал добавлен.":"Графический материал не добавлен.")
        if enabled {try? publish(m)}
    }
}

struct MCPBridgePanel:View {
    @ObservedObject var m:Model
    @ObservedObject var bridge:MCPBridgeController
    let onClose:()->Void
    @State private var selected=Set<Int>()
    @State private var reviewedCuts=Set<Int>()
    @State private var asset:AssistantCandidate?
    @State private var player:AVPlayer?
    @State private var previewing:AssistantCandidate?
    @State private var playback:Task<Void,Never>?
    var body:some View {
        VStack(alignment:.leading,spacing:13) {
            HStack {
                VStack(alignment:.leading,spacing:3) {
                    Text("Управление из Codex · MCP").font(.title2.bold())
                    Label(bridge.enabled ? "Доступ активен · только этот проект":"Доступ выключен",systemImage:bridge.enabled ? "checkmark.shield.fill":"lock.shield")
                        .font(.caption).foregroundStyle(bridge.enabled ? Color.green:Color.secondary)
                }
                Spacer();Button("Закрыть"){stopPreview();onClose()}
            }
            Text("Подключение позволяет Codex прочитать распознанную речь и таймлайн текущего проекта. Текст может обрабатываться моделью Codex. Сам ролик, другие проекты, API-ключи и пути не передаются. Изменения требуют вашего подтверждения здесь.").font(.callout).foregroundStyle(.secondary)
            HStack {
                if bridge.enabled {
                    Button("Отключить доступ"){bridge.revoke();stopPreview()}.buttonStyle(.bordered)
                    Text("Сеанс до "+Date(timeIntervalSince1970:bridge.expires).formatted(date:.omitted,time:.shortened)).font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Разрешить этому проекту на 30 минут"){bridge.enable(m)}.buttonStyle(.borderedProminent).disabled(m.busy)
                }
                Spacer()
            }
            Divider()
            if let review=bridge.pending {
                Text(review.proposal.goal).font(.headline).lineLimit(2)
                Text("Предложение Codex · \(review.edits.count) правок").font(.caption).foregroundStyle(.secondary)
                HStack(alignment:.top,spacing:12) {
                    ScrollView {
                        VStack(alignment:.leading,spacing:9) {
                            ForEach(review.edits) {p in
                                HStack(alignment:.top,spacing:9) {
                                    Image(systemName:p.action.icon).foregroundStyle(gold).frame(width:24)
                                    VStack(alignment:.leading,spacing:4) {
                                        Text(seconds(p.start)+" · "+p.title).font(.callout.bold())
                                        Text("«"+p.evidence+"»").font(.caption).foregroundStyle(.secondary).lineLimit(3)
                                        if p.action.cut {Text("Удаление: "+seconds(p.start)+" – "+seconds(p.end)).font(.caption).foregroundStyle(.orange)}
                                    }.frame(maxWidth:.infinity,alignment:.leading)
                                    if !p.action.externalPanel {
                                        Button { preview(p) } label:{Image(systemName:"play.circle")}.help("Прослушать диапазон").buttonStyle(.borderless)
                                        Toggle("Выбрать",isOn:Binding(get:{selected.contains(p.id)},set:{v in if v {selected.insert(p.id)}else{selected.remove(p.id)}})).labelsHidden()
                                            .accessibilityLabel("Выбрать "+p.title).disabled(p.action.cut && !reviewedCuts.contains(p.id))
                                    }
                                }.padding(10).background(Color.white.opacity(0.05),in:RoundedRectangle(cornerRadius:9))
                            }
                        }
                    }
                    if let p=previewing {
                        VStack {
                            if let player{VideoPlayer(player:player).frame(width:140,height:249)}else{ProgressView().frame(width:140,height:249)}
                            Text(seconds(p.start)+" — "+seconds(p.end)).font(.caption)
                            Button("Закрыть просмотр"){stopPreview()}
                        }.frame(width:150)
                    }
                }
                HStack {
                    Button("Отклонить"){bridge.reject();stopPreview()}
                    Spacer()
                    if review.edits.first?.action.externalPanel==true {
                        Button("Открыть на проверку"){asset=bridge.beginAsset(m)}.buttonStyle(.borderedProminent).disabled(m.busy)
                    } else {
                        Button("Применить выбранное (\(selected.count))"){bridge.approve(selected,reviewedCuts:reviewedCuts,model:m);stopPreview()}
                            .buttonStyle(.borderedProminent).disabled(selected.isEmpty || m.busy)
                    }
                }
            } else {
                VStack(spacing:10) {
                    Image(systemName:"terminal").font(.system(size:33)).foregroundStyle(.secondary)
                    Text(bridge.enabled ? "Ожидаю предложение из Codex":"Разрешите доступ, когда понадобится монтаж").font(.headline)
                    Text("Например: «Посмотри текущий проект ReelCut, предложи акценты и графику».").font(.callout).multilineTextAlignment(.center).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
            Divider()
            HStack {
                Text(bridge.message).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                Spacer()
                Button("Отменить последнюю правку"){_ = m.undoAssistant()}.disabled(!m.assistantCanUndo || m.busy)
            }
        }.padding(22).frame(width:790,height:560)
          .onChange(of:bridge.pending?.id){_,_ in selected=[];reviewedCuts=[];stopPreview()}
          .onDisappear{stopPreview()}
          .sheet(item:$asset) {p in
              if p.action == .stock {
                  SmartInsertPanel(m:m,onClose:{asset=nil},initialTopic:.init(start:p.start,evidence:p.evidence,label:p.label,query:p.a))
              } else {
                  MotionGraphicsPanel(m:m,initialFrame:p.start,onClose:{asset=nil},initialTemplate:p.action == .payment ? .payment:p.action == .compare ? .compare:.location,initialA:p.a,initialB:p.b)
              }
          }
          .onChange(of:asset){_,v in if v==nil{bridge.finishAsset(m)}}
    }
    private func stopPreview(){playback?.cancel();playback=nil;player?.pause();player=nil;previewing=nil}
    private func preview(_ p:AssistantCandidate) {
        stopPreview();m.player?.pause()
        guard let doc=m.timeline,let sources=m.plan?.clips else{return}
        previewing=p
        playback=Task{
            do {
                let item=try await StudioPlayback.item(for:doc,sources:sources,media:MediaTracksDocument())
                guard !Task.isCancelled else{return}
                let next=AVPlayer(playerItem:item);player=next
                item.forwardPlaybackEndTime=CMTime(value:Int64(min(doc.total,p.end+15)),timescale:30)
                _=await next.seek(to:CMTime(value:Int64(max(0,p.start-15)),timescale:30),toleranceBefore:.zero,toleranceAfter:.zero)
                guard !Task.isCancelled else{return}
                reviewedCuts.insert(p.id);next.play()
            }catch{stopPreview()}
        }
    }
}
