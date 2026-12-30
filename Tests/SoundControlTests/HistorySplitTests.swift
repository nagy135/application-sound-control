import Testing
@testable import SoundControl

@Test func historyListGrowsWithWindowAndKeepsDraggedProportion() {
    let split = HistorySplit(height: 716, fraction: 0.46)
    #expect(split.listHeight(translation: 0) == 322)
    #expect(split.listHeight(translation: -98) == 420)
    let saved = split.fraction(after: -98)
    #expect(saved == 0.6)
    let larger = HistorySplit(height: 916, fraction: saved)
    #expect(larger.listHeight(translation: 0) == 540)
    #expect(larger.listHeight(translation: 84) == 456)
}

@Test func historyDividerStopsAtBothLimitsAndReversesImmediately() {
    let split = HistorySplit(height: 516, fraction: 0.85)
    #expect(split.listHeight(translation: -1000) == 250)
    #expect(split.listHeight(translation: 1) == 249)
    #expect(split.listHeight(translation: 1000) == 135)
    let small = HistorySplit(height: HistorySplit.minimumHeight, fraction: 0.2)
    #expect(small.listHeight(translation: -1000) == small.listHeight(translation: 1000))
}

@Test func compactHistoryLeavesRoomForPlotAndList() {
    let split = HistorySplit(height: 320, fraction: 0.46)
    let smallestList = split.listHeight(translation: 1000)
    let largestList = split.listHeight(translation: -1000)
    #expect(smallestList >= 84)
    #expect(largestList > smallestList)
    #expect(320 - HistorySplit.dividerHeight - largestList >= 184)
}
