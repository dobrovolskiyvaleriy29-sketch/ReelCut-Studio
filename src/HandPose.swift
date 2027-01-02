import Foundation
import CoreGraphics
import Vision
// stdin: packed RGB24, 360×640. stdout: one JSON array of palm candidates per frame.
// No access to paths, network, or the user's project.
private let w=360,h=640,frameBytes=w*h*3
private let input=FileHandle.standardInput,output=FileHandle.standardOutput
private struct Palm: Codable {
    let x:Double, y:Double, confidence:Double
}
private let color=CGColorSpaceCreateDeviceRGB()
private func fullFrame()->Data? {
    var d=Data();d.reserveCapacity(frameBytes)
    while d.count<frameBytes {
        let x=input.readData(ofLength:frameBytes-d.count)
        if x.isEmpty {return nil};d.append(x)
    }
    return d
}
let request=VNDetectHumanHandPoseRequest()
request.maximumHandCount=2
request.usesCPUOnly=true
let joints:[VNHumanHandPoseObservation.JointName]=[.wrist,.indexMCP,.middleMCP,.ringMCP,.littleMCP]
while let data=fullFrame() {
    let ok:Bool = autoreleasepool {
        guard let provider=CGDataProvider(data:data as CFData),
              let image=CGImage(width:w,height:h,bitsPerComponent:8,bitsPerPixel:24,bytesPerRow:w*3,space:color,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.none.rawValue),provider:provider,decode:nil,shouldInterpolate:false,intent:.defaultIntent) else{return false}
        do {
            try VNImageRequestHandler(cgImage:image,orientation:.up,options:[:]).perform([request])
            let detected=(request.results ?? []).compactMap { hand -> Palm? in
                let points=joints.compactMap{try? hand.recognizedPoint($0)}.filter{$0.confidence>=0.35 && $0.location.x.isFinite && $0.location.y.isFinite && (0...1).contains($0.location.x) && (0...1).contains($0.location.y)}
                guard points.count>=3 else{return nil}
                let x=points.reduce(0.0){$0+Double($1.location.x)}/Double(points.count)
                let y=1-points.reduce(0.0){$0+Double($1.location.y)}/Double(points.count)
                let confidence=points.reduce(0.0){$0+Double($1.confidence)}/Double(points.count)
                guard confidence>=0.45 else{return nil}
                return Palm(x:x,y:y,confidence:confidence)
            }.sorted{$0.x<$1.x}
            var msg=try JSONEncoder().encode(detected);msg.append(10);output.write(msg)
            return true
        } catch {
            FileHandle.standardError.write(Data("HandPose Vision failed\n".utf8));return false
        }
    }
    if !ok {exit(2)}
}
