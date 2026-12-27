import Foundation
import VicAgent
import VicKit

let help = """
macvic-mcp: MacVic for AI agents (MCP) and editors (DAP), over standard input and output.

  macvic-mcp --attach        Drive the Vic in the MacVic window (the app must be open)
  macvic-mcp                 Drive a Vic of its own, without a window
  macvic-mcp --dap           Be a debug adapter, for VS Code and other editors
  macvic-mcp --dap --attach  …debugging in the MacVic window
"""

let arguments = Array(CommandLine.arguments.dropFirst())
func fail(_ s: String) -> Never { FileHandle.standardError.write(Data((s + "\n").utf8)); exit(1) }

if arguments.contains("--help") || arguments.contains("-h") {
    print(help)
} else if arguments.contains("--attach"), arguments.contains("--dap") {
    do { try DAPRelay.run() } catch { fail(error.localizedDescription) }
} else if arguments.contains("--attach") {
    MCPServer(tools: AppConnection(), instructions: agentInstructions).run()
} else {
    do {
        let machine = try HeadlessMachine(roms: AgentPaths.rom("vic.rom").flatMap { try? Data(contentsOf: $0) } ?? { fail("Can’t find the Vic’s ROMs.") }())
        _ = try machine.advance(seconds: 3, input: nil)
        if arguments.contains("--dap") {
            DAPServer(machine: machine).run()
        } else {
            MCPServer(tools: VicTools(machine: machine), instructions: agentInstructions).run()
        }
    } catch { fail(error.localizedDescription) }
}
