import SwiftUI
import AppKit
@main struct DirectorViewChecks {
    @MainActor static func main()throws {
        // Render the exact production inspector on an isolated test model.
        _=NSApplication.shared
        let m=Model()
        m.openProject(URL(fileURLWithPath:CommandLine.arguments[1]))
        precondition(m.plan != nil,m.error)
        let view=EditorAssistantPanel(m:m,onClose:{},onMediaAdded:{})
            .frame(width:400,height:520).preferredColorScheme(.dark).tint(gold)
        let renderer=ImageRenderer(content:view.environment(\.colorScheme,.dark))
        renderer.scale=1.5
        renderer.proposedSize=ProposedViewSize(width:400,height:520)
        guard let img=renderer.nsImage,let tiff=img.tiffRepresentation,
              let bitmap=NSBitmapImageRep(data:tiff),let png=bitmap.representation(using:.png,properties:[:]) else{fatalError("No native rendering")}
        try png.write(to:URL(fileURLWithPath:CommandLine.arguments[2]))
        print("Native SwiftUI director inspector rendered: \(bitmap.pixelsWide) × \(bitmap.pixelsHigh)")
    }
}
