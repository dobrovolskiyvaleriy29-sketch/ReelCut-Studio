import Foundation
import Vision
import CoreVideo
let w=432, h=768
let req=VNGeneratePersonSegmentationRequest()
req.qualityLevel = .balanced
req.usesCPUOnly = true
req.outputPixelFormat = kCVPixelFormatType_OneComponent8
let handler=VNSequenceRequestHandler()
let file=FileHandle.standardInput
while true {
 var data=Data()
 while data.count<w*h*4 {
   let next=file.readData(ofLength:w*h*4-data.count)
   if next.isEmpty { exit(0) }
   data.append(next)
 }
 try autoreleasepool {
 var pix:CVPixelBuffer?
 CVPixelBufferCreate(nil,w,h,kCVPixelFormatType_32BGRA,nil,&pix)
 let pb=pix!
 CVPixelBufferLockBaseAddress(pb,[])
 let base=CVPixelBufferGetBaseAddress(pb)!
 data.withUnsafeBytes { (b:UnsafeRawBufferPointer) in
  for y in 0..<h { memcpy(base.advanced(by:y*CVPixelBufferGetBytesPerRow(pb)), b.baseAddress!.advanced(by:y*w*4),w*4) }
 }
 CVPixelBufferUnlockBaseAddress(pb,[])
 try handler.perform([req], on:pb)
 let mask=req.results!.first!.pixelBuffer
 CVPixelBufferLockBaseAddress(mask,.readOnly)
 let ww=CVPixelBufferGetWidth(mask),hh=CVPixelBufferGetHeight(mask)
 var out=Data("\(ww) \(hh)\n".utf8)
 for y in 0..<hh {out.append(CVPixelBufferGetBaseAddress(mask)!.advanced(by:y*CVPixelBufferGetBytesPerRow(mask)).assumingMemoryBound(to:UInt8.self),count:ww)}
 FileHandle.standardOutput.write(out)
 CVPixelBufferUnlockBaseAddress(mask,.readOnly)
 }
}
