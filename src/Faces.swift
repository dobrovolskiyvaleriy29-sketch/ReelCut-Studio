import Foundation
import Vision

// One array per input frame, bounding boxes in top-left pixel coordinates.
let width = 324, height = 576, bytes = width*height*3
let input = FileHandle.standardInput
let detect = VNDetectFaceRectanglesRequest()
// CPU avoids unavailable Apple Neural Engine models on some macOS installations.
detect.usesCPUOnly = true
let space = CGColorSpaceCreateDeviceRGB()
while true {
    var data = Data()
    while data.count < bytes {
        let part = input.readData(ofLength: bytes-data.count)
        if part.isEmpty {exit(data.isEmpty ? 0 : 1)}
        data.append(part)
    }
    try autoreleasepool {
        let img = CGImage(width:width,height:height,bitsPerComponent:8,bitsPerPixel:24,bytesPerRow:width*3,space:space,bitmapInfo:CGBitmapInfo(rawValue:CGImageAlphaInfo.none.rawValue),provider:CGDataProvider(data:data as CFData)!,decode:nil,shouldInterpolate:false,intent:.defaultIntent)!
        try VNImageRequestHandler(cgImage:img,options:[:]).perform([detect])
        let boxes = (detect.results ?? []).map { face -> [Int] in
            let b=face.boundingBox
            return [Int(b.minX*324),Int((1-b.maxY)*576),Int(b.width*324),Int(b.height*576)]
        }
        var line=try JSONSerialization.data(withJSONObject:boxes)
        line.append(10)
        FileHandle.standardOutput.write(line)
    }
}
