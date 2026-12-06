import Testing
@testable import NaviCore

@Test func disclaimerMentionsKeyLimits() {
    #expect(NaviCoreInfo.disclaimer.contains("非型式认可设备"))
    #expect(NaviCoreInfo.disclaimer.contains("ECDIS"))
}
