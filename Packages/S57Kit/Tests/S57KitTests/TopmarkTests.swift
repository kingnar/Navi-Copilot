import Testing
@testable import S57Kit

@Suite struct TopmarkTests {
    @Test func mapping() {
        #expect(S57Topmark.symbol(topshp: 1, floating: true) == "TOPMAR02")
        #expect(S57Topmark.symbol(topshp: 1, floating: false) == "TOPMAR22")
        #expect(S57Topmark.symbol(topshp: 99, floating: true) == "TMARDEF2")
        #expect(S57Topmark.symbol(topshp: 99, floating: false) == "TMARDEF1")
        #expect(S57Topmark.symbol(topshp: nil, floating: false) == "QUESMRK1")
        #expect(S57Topmark.key(Coord(lon: -122.4, lat: 37.8)) == S57Topmark.key(Coord(lon: -122.4, lat: 37.8)))
    }
}
