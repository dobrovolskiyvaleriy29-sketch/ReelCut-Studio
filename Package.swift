// swift-tools-version: 5.9
import PackageDescription
let package = Package(
 name: "ReelCutKit",
 platforms: [.macOS(.v14), .iOS(.v17)],
 products: [.library(name:"ReelCutKit",targets:["ReelCutKit"])],
 targets: [
  .target(name:"ReelCutKit",path:"src",exclude:["Cinematic.swift","Faces.swift","Mask.swift","Order.swift","Panels.swift","Pauses.swift","ReelCut.swift","StudioUI.swift","StyleGallery.swift","TimelineEditor.swift","MediaTrackEditor.swift","MediaCanvas.swift","icon.py"],sources:["TimelineCore.swift","StudioPlayback.swift","MediaTracks.swift"])
 ]
)
