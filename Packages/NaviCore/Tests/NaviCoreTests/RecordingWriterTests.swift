import Foundation
import Testing
@testable import NaviCore

private func tempDir() -> URL {
    let d = FileManager.default.temporaryDirectory.appending(path: "navi-rec-\(UUID().uuidString)", directoryHint: .isDirectory)
    try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
    return d
}

@Suite struct RecordingFileNameTests {
    @Test func baseNameIsUTCStamped() {
        let d = Date(timeIntervalSince1970: 1_765_000_000)      // 2025-12-06T05:46:40Z
        #expect(RecordingFileName.baseName(for: d) == "NaviCopilot_20251206_054640Z")
    }

    @Test func parsesPartsOnlyForNativeExtension() {
        #expect(RecordingFileName.parse("NaviCopilot_X.nmealog")! == ("NaviCopilot_X", 1, true))
        #expect(RecordingFileName.parse("NaviCopilot_X_p3.nmealog")! == ("NaviCopilot_X", 3, true))
        #expect(RecordingFileName.parse("NaviCopilot_X_2.nmealog")! == ("NaviCopilot_X_2", 1, true))     // `_2` 是去重后缀不是分卷
        #expect(RecordingFileName.parse("trip_p2.log")! == ("trip_p2", 1, false))                       // 导入文件不拆分卷
        #expect(RecordingFileName.parse("notes.pdf") == nil)
    }

    @Test func sanitizedStripsPathCharacters() {
        #expect(RecordingFileName.sanitized("  a/b:c  ") == "a_b_c")
        #expect(RecordingFileName.sanitized("...") == nil)
        #expect(RecordingFileName.sanitized("") == nil)
    }
}

@Suite struct RecordingFileWriterTests {
    private func writer(_ dir: URL, maxBytes: UInt64 = 20 * 1024 * 1024, minFree: Int64 = 0) -> RecordingFileWriter {
        RecordingFileWriter(config: .init(directory: dir, maxFileBytes: maxBytes, flushEveryLines: 20, flushInterval: 0.05, minFreeBytes: minFree, appVersion: "t"))
    }

    private func readAll(_ dir: URL) -> [RecordLine] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "nmealog" }
            .sorted { (RecordingFileName.parse($0.lastPathComponent)?.part ?? 0) < (RecordingFileName.parse($1.lastPathComponent)?.part ?? 0) }
        return files.flatMap { Recording.parse((try? String(contentsOf: $0, encoding: .utf8)) ?? "").lines }
    }

    @Test func fewerThanFlushThresholdStillPersistedOnStop() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = writer(dir)
        try w.start(baseName: "NaviCopilot_T")
        for i in 0..<7 { w.write(monotonic: Double(i), source: "plug", raw: "$GPHDT,\(i).0,T*00") }
        let st = w.stop()
        #expect(st.lines == 7 && st.fileName == nil)
        let got = readAll(dir)
        #expect(got.map(\.monotonic) == (0..<7).map(Double.init))
        #expect(got.allSatisfy { $0.source == "plug" })
    }

    @Test func timerFlushesIdleBufferWithoutStop() async throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = writer(dir)
        try w.start(baseName: "NaviCopilot_T")
        w.write(monotonic: 1, source: "p", raw: "$GPHDT,1.0,T*00")
        try await Task.sleep(for: .milliseconds(400))
        #expect(readAll(dir).count == 1)       // 不满 20 行也会在 flushInterval 后落盘
        w.stop()
    }

    @Test func rotatesIntoPartsAndKeepsOrder() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = writer(dir, maxBytes: 600)
        try w.start(baseName: "NaviCopilot_R")
        for i in 0..<200 { w.write(monotonic: Double(i), source: "plug", raw: "$GPGGA,\(i),3100.0000,N,12100.0000,E,1,08,0.9,1.0,M,0.0,M,,*57") }
        let st = w.stop()
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).sorted()
        #expect(names.count >= 3)
        #expect(names.contains("NaviCopilot_R.nmealog") && names.contains("NaviCopilot_R_p2.nmealog"))
        #expect(st.part == names.count)
        #expect(readAll(dir).map(\.monotonic) == (0..<200).map(Double.init))      // 分卷不丢行、不乱序
    }

    @Test func sameSecondRestartDoesNotOverwrite() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = writer(dir)
        let a = try w.start(baseName: "NaviCopilot_S")
        w.write(monotonic: 1, source: "p", raw: "$GPHDT,1.0,T*00"); w.stop()
        let b = try w.start(baseName: "NaviCopilot_S")
        w.write(monotonic: 2, source: "p", raw: "$GPHDT,2.0,T*00"); w.stop()
        #expect(a == "NaviCopilot_S" && b == "NaviCopilot_S_2")
        #expect(readAll(dir).count == 2)
    }

    @Test func lowDiskSpaceRefusesToStart() {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = writer(dir, minFree: Int64.max)
        #expect(throws: RecordingFileWriter.WriterError.self) { try w.start(baseName: "NaviCopilot_D") }
        #expect(w.status.isOpen == false)
    }

    @Test func writesAfterStopAreIgnored() throws {
        let dir = tempDir(); defer { try? FileManager.default.removeItem(at: dir) }
        let w = writer(dir)
        try w.start(baseName: "NaviCopilot_Z")
        w.stop()
        w.write(monotonic: 9, source: "p", raw: "$GPHDT,9.0,T*00")
        w.sync()
        #expect(readAll(dir).isEmpty)
    }
}
