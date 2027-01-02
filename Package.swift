// swift-tools-version: 5.9
import PackageDescription
let package = Package(
 name: "ReelCutKit",
 platforms: [.macOS(.v14), .iOS(.v17)],
 products: [.library(name:"ReelCutKit",targets:["ReelCutKit"])],
 targets: [
  .target(name:"ReelCutKit",path:"src",exclude:["AssistantCore.swift", "Cinematic.swift", "EditorAssistant.swift", "Faces.swift", "HandPose.swift", "HandTracking.swift", "MCPBridge.swift", "Mask.swift", "MediaCanvas.swift", "MediaTrackEditor.swift", "MotionGraphics.swift", "Order.swift", "Panels.swift", "Pauses.swift", "RealMap.swift", "ReelCut.swift", "SmartInserts.swift", "StockSearch.swift", "StudioUI.swift", "StyleGallery.swift", "StyleLibrary.swift", "TimelineEditor.swift", "icon.py"],sources:["TimelineCore.swift","StudioPlayback.swift","MediaTracks.swift"])
 ]
)
