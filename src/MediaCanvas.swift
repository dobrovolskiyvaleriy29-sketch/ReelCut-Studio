import SwiftUI
import AVFoundation
import AppKit
import ImageIO

// Draft canvas: actual selected local visual layers, at the current frame.
// Exact compositing, color and final limiter are supplied by the render engine.
struct MediaCanvas:View {
 let document:MediaTracksDocument
 let frame:Int
 let playing:Bool
 /// Use the **actual 9:16 monitor rectangle**, not the available
 /// GeometryReader space: a native AVPlayer view may have a wider ideal size.
 let canvas:CGSize
 var handContext:HandTrackingContext?=nil
 private var visibleItems:[MediaTrackItem] {
  document.items.compactMap {item in
   guard item.isVisual,item.start<=frame,frame<item.end else{return nil}
   guard let track=item.handTrack else{return item}
   guard handContext?.allowed==true,handContext?.baseKey==track.baseKey,
         let center=track.position(frame:frame,x:item.x,y:item.y) else{return nil}
   var positioned=item;positioned.x=center.x;positioned.y=center.y;return positioned
  }
 }
 var body:some View {
  ZStack(alignment:.topLeading) {
   Color.clear.frame(width:canvas.width,height:canvas.height)
   ForEach(visibleItems) {item in
    if item.kind == .image {
     MediaCanvasImage(item:item,canvas:canvas)
    } else {
     MediaCanvasVideo(item:item,canvas:canvas,frame:frame,playing:playing)
    }
   }
  }.frame(width:canvas.width,height:canvas.height,alignment:.topLeading).clipped()
   .allowsHitTesting(false).accessibilityHidden(true)
 }
}

private struct MediaCanvasImage:View {
 let item:MediaTrackItem
 let canvas:CGSize
 @State private var image:CGImage?
 var body:some View {
  ZStack {
   Color.clear.frame(width:canvas.width,height:canvas.height)
   if let image=image {
    let w=canvas.width*item.scale
    let h=w*CGFloat(image.height)/CGFloat(max(1,image.width))
    Image(decorative:image,scale:1).resizable().frame(width:w,height:h)
      .opacity(item.opacity).position(x:canvas.width*item.x,y:canvas.height*item.y)
   }
  }.frame(width:canvas.width,height:canvas.height).task(id:item.path) {
   let localPath=item.path
   image = await Task.detached(priority:.utility){() -> CGImage? in
    guard let input=CGImageSourceCreateWithURL(URL(fileURLWithPath:localPath) as CFURL,nil) else{return nil}
    return CGImageSourceCreateThumbnailAtIndex(input,0,[
     kCGImageSourceCreateThumbnailFromImageAlways:true,
     kCGImageSourceCreateThumbnailWithTransform:true,
     kCGImageSourceThumbnailMaxPixelSize:1200
    ] as CFDictionary)
   }.value
  }
 }
}

private final class LayerHost:NSView {
 let videoLayer=AVPlayerLayer()
 init(player:AVPlayer) {
  super.init(frame:.zero);wantsLayer=true
  videoLayer.player=player;videoLayer.videoGravity = .resizeAspect
  layer?.addSublayer(videoLayer)
 }
 required init?(coder:NSCoder){nil}
 override func layout(){super.layout();videoLayer.frame=bounds}
}
private struct MediaVideoSurface:NSViewRepresentable {
 let player:AVPlayer
 func makeNSView(context:Context)->LayerHost {LayerHost(player:player)}
 func updateNSView(_ view:LayerHost,context:Context){view.videoLayer.player=player}
}
private struct MediaCanvasVideo:View {
 let item:MediaTrackItem
 let canvas:CGSize
 let frame:Int
 let playing:Bool
 @State private var player:AVPlayer?
 @State private var aspect:CGFloat=1
 var targetFrame:Int {max(0,item.sourceStart+frame-item.start)}
 var body:some View {
  ZStack {
   Color.clear.frame(width:canvas.width,height:canvas.height)
   if let player=player {
    let w=canvas.width*item.scale
    MediaVideoSurface(player:player).frame(width:w,height:w/max(0.01,aspect))
      .opacity(item.opacity).position(x:canvas.width*item.x,y:canvas.height*item.y)
   }
  }.frame(width:canvas.width,height:canvas.height).task(id:item.path) {
   do {
    let asset=AVURLAsset(url:URL(fileURLWithPath:item.path))
    guard let track=try await asset.loadTracks(withMediaType:.video).first else{return}
    let n=try await track.load(.naturalSize),t=try await track.load(.preferredTransform)
    let rect=CGRect(origin:.zero,size:n).applying(t)
    aspect=rect.width/max(1,rect.height)
    guard !Task.isCancelled else{return}
    let p=AVPlayer(playerItem:AVPlayerItem(asset:asset));p.isMuted=true;player=p
    _ = await p.seek(to:CMTime(value:Int64(targetFrame),timescale:30),toleranceBefore:.zero,toleranceAfter:.zero)
    if playing {p.play()}
   } catch {player=nil}
  }.onChange(of:targetFrame){_,_ in sync()}
   .onChange(of:playing){_,_ in sync()}
   .onDisappear{player?.pause();player=nil}
 }
 private func sync(){
  guard let p=player else{return}
  let seconds=Double(targetFrame)/30
  let actual=p.currentTime().seconds
  if !playing {
   p.pause()
   if !actual.isFinite || abs(actual-seconds)>0.015 {p.seek(to:CMTime(value:Int64(targetFrame),timescale:30),toleranceBefore:.zero,toleranceAfter:.zero)}
  } else {
   if !actual.isFinite || abs(actual-seconds)>0.22 {p.seek(to:CMTime(value:Int64(targetFrame),timescale:30),toleranceBefore:.zero,toleranceAfter:.zero)}
   if p.rate==0 {p.play()}
  }
 }
}
