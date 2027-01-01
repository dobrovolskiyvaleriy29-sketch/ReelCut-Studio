import Foundation
import AVFoundation
import CoreGraphics

// Playback adapter for macOS and future AVFoundation clients. The portable
// TimelineDocument stores frame ranges only. The host resolves source media.
@MainActor public enum StudioPlayback {
 public static func item(for document:TimelineDocument,sources:[TimelineSourceClip],media:MediaTracksDocument=MediaTracksDocument()) async throws -> AVPlayerItem {
  guard document.valid(for:sources) else{throw NSError(domain:"ReelCut.Timeline",code:1,userInfo:[NSLocalizedDescriptionKey:"Монтажная лента не соответствует исходникам."])}
  let composition=AVMutableComposition()
  guard let picture=composition.addMutableTrack(withMediaType:.video,preferredTrackID:kCMPersistentTrackID_Invalid),
        let audio=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{throw NSError(domain:"ReelCut.Timeline",code:2)}
  var instructions:[AVMutableVideoCompositionInstruction]=[]
  let output=CGSize(width:540,height:960)
  var start=CMTime.zero
  for clip in document.clips {
   try Task.checkCancellation()
   let source=sources[clip.source]
   let asset=AVURLAsset(url:URL(fileURLWithPath:source.path))
   let videos=try await asset.loadTracks(withMediaType:.video)
   guard let video=videos.first else{throw NSError(domain:"ReelCut.Timeline",code:3,userInfo:[NSLocalizedDescriptionKey:"Не найден видеопоток исходника."])}
   let duration=CMTime(value:Int64(clip.count),timescale:30)
   let range=CMTimeRange(start:CMTime(seconds:source.start+Double(clip.start)/30,preferredTimescale:600),duration:duration)
   try picture.insertTimeRange(range,of:video,at:start)
   if let sound=try await asset.loadTracks(withMediaType:.audio).first {
    // Different streams can end a fraction earlier than the video.
    let available=try await sound.load(.timeRange)
    let intersection=CMTimeRangeGetIntersection(range,otherRange:available)
    if intersection.duration.isNumeric && intersection.duration.seconds>0 {
     try audio.insertTimeRange(intersection,of:sound,at:start+intersection.start-range.start)
    }
   }
   let natural=try await video.load(.naturalSize)
   let t=try await video.load(.preferredTransform)
   let oriented=CGRect(origin:.zero,size:natural).applying(t)
   let scale=max(output.width/max(1,oriented.width),output.height/max(1,oriented.height))*CGFloat(max(1,source.z ?? 1))
   let placement=t.concatenating(CGAffineTransform(translationX:-oriented.minX,y:-oriented.minY))
    .concatenating(CGAffineTransform(scaleX:scale,y:scale))
    .concatenating(CGAffineTransform(translationX:(output.width-oriented.width*scale)/2,y:(output.height-oriented.height*scale)/2))
   let layer=AVMutableVideoCompositionLayerInstruction(assetTrack:picture)
   layer.setTransform(placement,at:start)
   let instruction=AVMutableVideoCompositionInstruction()
   instruction.timeRange=CMTimeRange(start:start,duration:duration);instruction.layerInstructions=[layer]
   instructions.append(instruction)
   start=start+duration
  }
  try Task.checkCancellation()
  let vc=AVMutableVideoComposition()
  vc.renderSize=output;vc.frameDuration=CMTime(value:1,timescale:30);vc.instructions=instructions
  // Native draft audio mixer. The final rendering engine additionally
  // applies requested normalization, sound accents and the peak guard.
  var params=[AVMutableAudioMixInputParameters]()
  let base=AVMutableAudioMixInputParameters(track:audio);base.setVolume(1,at:.zero);params.append(base)
  for mediaItem in media.clamped(to:document.total).items where mediaItem.kind != .image && mediaItem.volume>0 {
   try Task.checkCancellation()
   let asset=AVURLAsset(url:URL(fileURLWithPath:mediaItem.path))
   guard let sourceAudio=try? await asset.loadTracks(withMediaType:.audio).first,
         let extra=composition.addMutableTrack(withMediaType:.audio,preferredTrackID:kCMPersistentTrackID_Invalid) else{continue}
   let range=CMTimeRange(start:CMTime(value:Int64(mediaItem.sourceStart),timescale:30),duration:CMTime(value:Int64(mediaItem.count),timescale:30))
   let target=CMTime(value:Int64(mediaItem.start),timescale:30)
   guard let available=try? await sourceAudio.load(.timeRange) else{continue}
   let intersection=CMTimeRangeGetIntersection(range,otherRange:available)
   guard intersection.duration.isNumeric,intersection.duration.seconds>0 else{continue}
   do {
    try extra.insertTimeRange(intersection,of:sourceAudio,at:target+intersection.start-range.start)
    let volume=AVMutableAudioMixInputParameters(track:extra);volume.setVolume(Float(mediaItem.volume),at:.zero);params.append(volume)
   } catch {continue}
  }
  try Task.checkCancellation()
  let mix=AVMutableAudioMix();mix.inputParameters=params
  let result=AVPlayerItem(asset:composition);result.videoComposition=vc;result.audioMix=mix
  return result
 }
}
