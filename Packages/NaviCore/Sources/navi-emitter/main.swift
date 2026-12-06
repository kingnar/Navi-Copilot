import Foundation
import NaviCore

// 用法：navi-emitter --scenario berthing --port 8888 [--speed 1]
// 本机场景发生器：只用于演示与端到端验证，不是解码正确性的判据。
var scenarioName = "berthing", port: UInt16 = 8888, speed = 1.0
var it = CommandLine.arguments.dropFirst().makeIterator()
while let a = it.next() {
    switch a {
    case "--scenario": scenarioName = it.next() ?? scenarioName
    case "--port": port = UInt16(it.next() ?? "") ?? port
    case "--speed": speed = Double(it.next() ?? "") ?? speed
    default: FileHandle.standardError.write(Data("未知参数 \(a)\n".utf8)); exit(2)
    }
}
guard let sc = Scenario.named(scenarioName) else {
    FileHandle.standardError.write(Data("未知场景 \(scenarioName)（可用：berthing、steady）\n".utf8)); exit(2)
}
let server = try EmitterServer(port: port, scenario: sc, timeScale: speed)
try await server.start()
print("navi-emitter：场景 \(sc.name)，TCP \(server.port)，倍速 \(speed)。Ctrl+C 退出。")
try await Task.sleep(for: .seconds(86_400 * 365))
