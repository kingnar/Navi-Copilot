import Testing
import Foundation
@testable import NaviCore

@Suite struct OfficialTideTests {
    static let dayJSON = ##"{"FollowState":false,"Code":200,"Data":"{\"report\":{\"ID\":4710722309061287084,\"RecordTime\":\"2026-08-28T17:14:08\",\"State\":1,\"SiteCode\":\"T001\",\"Title\":\"丹东\",\"Year\":2026,\"Month\":12,\"Coordinate\":\"   40° 7′N124°24′E\",\"TimeArea\":\"-0800\",\"Benchmark\":\"在平均海面下167cm\",\"Signature\":\"超级管理员\"},\"data\":{\"ID\":4763063709720176555,\"RecordTime\":\"2026-08-28T17:14:08\",\"ReportID\":4710722309061287084,\"Day\":6,\"a0\":152.0,\"a1\":116.0,\"a2\":90.0,\"a3\":69.0,\"a4\":50.0,\"a5\":39.0,\"a6\":80.0,\"a7\":170.0,\"a8\":238.0,\"a9\":236.0,\"a10\":190.0,\"a11\":151.0,\"a12\":118.0,\"a13\":84.0,\"a14\":62.0,\"a15\":50.0,\"a16\":36.0,\"a17\":27.0,\"a18\":74.0,\"a19\":197.0,\"a20\":311.0,\"a21\":344.0,\"a22\":296.0,\"a23\":241.0,\"cs0\":\"04:54\",\"cg0\":39.0,\"cs1\":\"08:28\",\"cg1\":246.0,\"cs2\":\"16:54\",\"cg2\":26.0,\"cs3\":\"20:49\",\"cg3\":345.0,\"cs4\":null,\"cg4\":null,\"cs5\":null,\"cg5\":null,\"CatchSeaStartTime\":\"09:28\",\"CatchSeaEndTime\":\"16:54\"},\"FollowState\":false,\"BathingPlaceName\":null,\"BathingPlaceCode\":null,\"RipCurrent\":\"\",\"Warning\":null}"}"##

    @Test func parsesDay() throws {
        let d = try OfficialTideParser.parseDay(Data(Self.dayJSON.utf8), portCode: "T001", isoDate: "2026-12-06")
        #expect(d.portName == "丹东" && d.benchmark == "在平均海面下167cm" && d.timezoneOffsetMin == 480)
        #expect(d.hourlyCm.count == 24 && d.hourlyCm[0] == 152 && d.hourlyCm[21] == 344)
        #expect(d.extremes.map(\.isHigh) == [false, true, false, true])
        #expect(d.extremes[1].heightCm == 246 && d.extremes[1].hour == 8 + 28.0 / 60)
        #expect(d.coordinate == "40° 7′N124°24′E")
    }
    @Test func limitCodes() {
        #expect(throws: OfficialTideError.limited7Days) { try OfficialTideParser.parseDay(Data(#"{"Code":201}"#.utf8), portCode: "T001", isoDate: "x") }
        #expect(throws: OfficialTideError.limited30Days) { try OfficialTideParser.parseDay(Data(#"{"Code":202}"#.utf8), portCode: "T001", isoDate: "x") }
        #expect(throws: OfficialTideError.noData) { try OfficialTideParser.parseDay(Data(#"{"Code":200,"Data":null}"#.utf8), portCode: "T001", isoDate: "x") }
        #expect(throws: OfficialTideError.formatUnknown) { try OfficialTideParser.parseDay(Data("<html>".utf8), portCode: "T001", isoDate: "x") }
    }
    @Test func timezone() {
        #expect(OfficialTideParser.timezoneOffsetMin(fromTimeArea: "-0800") == 480)
        #expect(OfficialTideParser.timezoneOffsetMin(fromTimeArea: "+0500") == -300)
        #expect(OfficialTideParser.timezoneOffsetMin(fromTimeArea: "") == nil)
    }
    @Test func parsesPortList() throws {
        var html = "<ul>"
        for i in 1...120 { html += "<li><a class=\"a_portlist\" portcode=\"T\(String(format: "%03d", i))\" datatype=\"1\" style=\"cursor:pointer\">站\(i)</a></li>" }
        html += "<li><a class=\"a_portlist\" portcode=\"T001\" datatype=\"1\">重复</a></li></ul>"
        let p = try OfficialTideParser.parsePorts(html: html)
        #expect(p.count == 120 && p[0].code == "T001" && p[0].name == "站1")
        #expect(throws: OfficialTideError.incompletePortList(0)) { try OfficialTideParser.parsePorts(html: "<html></html>") }
    }
    @Test func officialCurve() throws {
        let d = try OfficialTideParser.parseDay(Data(Self.dayJSON.utf8), portCode: "T001", isoDate: "2026-12-06")
        let c = try #require(TideCurve.official(d))
        #expect(c.samples.count == 97 && abs(c.samples[0] - 1.52) < 1e-9 && abs(c.samples[4] - 1.16) < 1e-9)
        #expect(abs(c.height(atHour: 0.5) - 1.34) < 1e-9)   // 0 时 152、1 时 116 的中点
    }
}

@Suite struct ManualTideTests {
    static let pts = [ManualTidePoint(time: "01:45", heightM: 3.52, isHigh: true), ManualTidePoint(time: "08:10", heightM: 0.94, isHigh: false),
                      ManualTidePoint(time: "14:20", heightM: 3.26, isHigh: true), ManualTidePoint(time: "20:40", heightM: 1.12, isHigh: false)]
    @Test func hitsExtremesAndMidpoint() throws {
        let c = try #require(TideCurve.manual(Self.pts, label: "t"))
        #expect(abs(c.height(atHour: 1.75) - 3.52) < 0.02)       // 01:45 附近 = 高潮
        #expect(abs(c.height(atHour: 8.25) - 0.94) < 0.05)
        let mid = (1.75 + 8 + 10.0 / 60) / 2                     // 两个极值时刻的中点 → 两者均值
        #expect(abs(c.height(atHour: mid) - (3.52 + 0.94) / 2) < 0.03)
        #expect(c.extremes.count == 4 && c.extremes[0].isHigh)
    }
    @Test func rejectsTooFewOrBadTimes() {
        #expect(TideCurve.manual([ManualTidePoint(time: "01:45", heightM: 3, isHigh: true)], label: "t") == nil)
        #expect(TideCurve.manual([ManualTidePoint(time: "xx", heightM: 3, isHigh: true), ManualTidePoint(time: "25:00", heightM: 1, isHigh: false)], label: "t") == nil)
    }
    @Test func safeIntervalsSplitFloodEbb() throws {
        let c = try #require(TideCurve.manual(Self.pts, label: "t"))
        let iv = c.safeIntervals(thresholdM: 2.5)
        #expect(!iv.isEmpty && iv.allSatisfy { $0.endHour >= $0.startHour })
        #expect(c.safeIntervals(thresholdM: 9).isEmpty)
    }
}


@Suite struct RelayTideTests {
    static let fixture = #"""
{"ok":true,"port_code":"T001","port_name":"丹东","date":"2026-12-06","coordinate":"40° 7′N124°24′E","time_area_raw":"-0800","timezone_label":"UTC+8","timezone_offset_min":480,"benchmark":"在平均海面下167cm","hourly_cm":[152.0,116.0,90.0,69.0,50.0,39.0,80.0,170.0,238.0,236.0,190.0,151.0,118.0,84.0,62.0,50.0,36.0,27.0,74.0,197.0,311.0,344.0,296.0,241.0],"extremes":[{"time":"04:54","height_cm":39.0,"type":"low"},{"time":"08:28","height_cm":246.0,"type":"high"},{"time":"16:54","height_cm":26.0,"type":"low"},{"time":"20:49","height_cm":345.0,"type":"high"}],"max_cm":344.0,"min_cm":27.0,"catch_sea_start":"09:28","catch_sea_end":"16:54","warning":null,"source":"https://publictide.nmdis.org.cn/Tide/TideData?PortCode=T001&TideType=0&SiteGroup=3&DataType=1","fetched_at":"2026-12-07T07:33:32Z","freshness_badge":"[LIVE 实时]","evidence_tag":"[实测实况/官方预报]"}
"""#

    @Test func relayDayParses() throws {
        let d = try OfficialTideParser.parseRelayDay(Data(Self.fixture.utf8), portCode: "T001", isoDate: "2026-12-06")
        #expect(d.portName == "丹东")
        #expect(d.hourlyCm.count == 24 && d.hourlyCm[21] == 344)
        #expect(d.extremes.count == 4 && d.extremes[0].isHigh == false && d.extremes[1].isHigh == true)
        #expect(d.timezoneOffsetMin == 480)
        #expect(d.benchmark == "在平均海面下167cm")
    }

    @Test func relayHarmonicFallbackIsRejected() {
        let j = #"{"ok":true,"hourly_cm":[1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23,24],"extremes":[],"offline_harmonic":true,"evidence_tag":"[调和推算]"}"#
        #expect(throws: OfficialTideError.relayUnavailableData) { try OfficialTideParser.parseRelayDay(Data(j.utf8), portCode: "T001", isoDate: "2026-12-30") }
    }

    @Test func relayPortsNeedEnoughEntries() throws {
        let items = (0..<120).map { i -> String in
            let code = "T" + String(format: "%03d", i + 1)
            return "{\"code\":\"" + code + "\",\"name\":\"站" + String(i) + "\",\"datatype\":\"1\"}"
        }
        let ok = "{\"ok\":true,\"ports\":[" + items.joined(separator: ",") + "]}"
        #expect(try OfficialTideParser.parseRelayPorts(Data(ok.utf8)).count == 120)
        #expect(throws: OfficialTideError.self) { try OfficialTideParser.parseRelayPorts(Data(#"{"ok":true,"ports":[{"code":"T001","name":"丹东"}]}"#.utf8)) }
    }
}

@Suite struct RelayAuthErrorTests {
    @Test func unauthorizedMessage() {
        #expect(OfficialTideError.relayUnauthorized.errorDescription?.contains("访问口令") == true)
        #expect(OfficialTideError.relayUnauthorized != OfficialTideError.serverCode(401))
    }
}
