import Foundation
import AppKit
@main struct MCPBridgeChecks {
    @MainActor static func main()throws {
        let project=URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let directory=URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        let python=CommandLine.arguments[3],script=CommandLine.arguments[4]
        let m=Model();m.openProject(project)
        let initial=m.assistantState
        let c=MCPBridgeController(directory:directory)
        func client(_ mode:String)throws {
            let p=Process();p.executableURL=URL(fileURLWithPath:python);p.arguments=[script,directory.path,mode]
            try p.run();p.waitUntilExit();precondition(p.terminationStatus==0,mode)
        }
        c.enable(m);precondition(c.enabled,c.message)
        try client("queue")
        precondition(m.assistantState==initial,"No direct edits from MCP")
        c.tick(m);let review=c.pending!;precondition(review.edits.count==1)
        c.approve(Set([review.edits[0].id]),reviewedCuts:[],model:m)
        precondition(m.assistantState != initial && m.assistantCanUndo,c.message)
        try client("applied")
        _=m.undoAssistant();precondition(m.assistantState==initial)
        c.tick(m);try client("queue")
        m.options.coverTitle="Новый заголовок пользователя" // edit after MCP preview
        let edited=m.assistantState
        c.tick(m);precondition(c.pending==nil && m.assistantState==edited)
        try client("stale_or_invalid")
        c.revoke();try client("off")
        precondition(!fm.fileExists(atPath:directory.appendingPathComponent("snapshot.json").path))
        print("PASS bridge native: apply only after approval, undo, stale rejection, revoke")
    }
}
