import Testing
@testable import NaviCore

@Suite struct TrackRecorderTests {
    @Test func adaptiveSamplingRejectsJitterAndAcceptsMotionOrTime() {
        var rec = TrackRecorder(hours: 6)
        let ok0 = rec.append(lat: 31.20000, lon: 121.50000, at: 0)
        #expect(ok0)
        // 仅 1 m 漂移且仅过 5 s → 拒绝
        let ok1 = rec.append(lat: 31.20001, lon: 121.50000, at: 5)
        #expect(!ok1)
        // 5 m（≥ 3 m）且过 30 s → 采纳
        let ok2 = rec.append(lat: 31.20005, lon: 121.50000, at: 35)
        #expect(ok2)
        // 20 m（≥ 15 m）即使只有 2 s → 采纳
        let ok3 = rec.append(lat: 31.20025, lon: 121.50000, at: 37)
        #expect(ok3)
        #expect(rec.totalPoints == 3)
    }

    @Test func splitsSegmentOnMMSIChangeOrLargeJump() {
        var rec = TrackRecorder(hours: 6)
        #expect(rec.append(lat: 31.2, lon: 121.5, mmsi: 413000001, at: 0) == true)
        let a1 = rec.append(lat: 31.201, lon: 121.5, mmsi: 413000001, at: 10)
        #expect(a1)
        #expect(rec.segments.count == 1)
        // 换船（MMSI 变更）→ 新分段
        let a2 = rec.append(lat: 31.202, lon: 121.5, mmsi: 413000002, at: 20)
        #expect(a2)
        #expect(rec.segments.count == 2)
        // 同船跳变 > 2 nm → 新分段
        let a3 = rec.append(lat: 31.300, lon: 121.5, mmsi: 413000002, at: 30)
        #expect(a3)
        #expect(rec.segments.count == 3)
    }

    @Test func enforcesMaxPointCapAndSixMinuteBuckets() {
        var rec = TrackRecorder(hours: 24, maxPoints: 5)
        for i in 0..<8 {
            _ = rec.append(lat: 31.2 + Double(i) * 0.001, lon: 121.5, at: Double(i) * 200)
        }
        #expect(rec.totalPoints == 5)
        let dots = rec.sixMinuteDots()
        #expect(dots.count >= 2 && dots.count <= 5)
        #expect(!rec.fadedChunks().isEmpty)
    }
}
