import Testing
import CoreAudio
@testable import SoundControl

private let browser = Source(id: "app:org.example.Browser", name: "Browser", iconPath: nil,
    processes: [
        AudioClient(object: 101, pid: 1, bundle: "org.example.Browser", playing: false),
        AudioClient(object: 102, pid: 2, bundle: "org.example.Browser.helper", playing: true),
        AudioClient(object: 103, pid: 3, bundle: "com.apple.WebKit.GPU", playing: true)
    ])
private let music = Source(id: "app:org.example.Player", name: "Player", iconPath: nil)

@Test func multipleMutes() {
    var selection = MuteSelection()
    selection.toggle(browser.id)
    selection.toggle(music.id)
    #expect(selection.muted(browser.id))
    #expect(selection.muted(music.id))
    selection.toggle(browser.id)
    #expect(!selection.muted(browser.id))
    #expect(selection.muted(music.id))
    let route = Route(selection: selection, sources: [music, browser])
    #expect(route?.global == false)
    #expect(route?.objects == [])
    #expect(route?.bundles == ["org.example.Player"])
}

@Test func exceptionsAndRestore() throws {
    var selection = MuteSelection()
    selection.toggle(browser.id)
    let before = selection
    selection.toggleAll()
    #expect(selection.muted("future client"))
    #expect(selection.muted(music.id))
    let all = try #require(Route(selection: selection, sources: []))
    #expect(all.global && all.objects.isEmpty && all.bundles.isEmpty)
    selection.toggle(browser.id)
    #expect(!selection.muted(browser.id))
    #expect(selection.muted(music.id))
    let route = try #require(Route(selection: selection, sources: [browser, music]))
    #expect(route.global)
    #expect(route.objects == [101, 102, 103])
    #expect(route.bundles == ["org.example.Browser", "org.example.Browser.helper"])
    selection.toggleAll()
    #expect(selection == before)
    selection.toggleAll()
    #expect(selection.muted(browser.id))
}

@Test func noStaleMute() {
    var selection = MuteSelection()
    selection.toggle(music.id)
    #expect(Route(selection: selection, sources: [browser]) == nil)
    #expect(Route(selection: MuteSelection(), sources: [browser]) == nil)
}

@Test func groupHelpers() {
    let clients = browser.processes
    #expect(ProcessList.owner(of: clients[1], name: nil, among: [music, browser])?.id == browser.id)
    #expect(ProcessList.owner(of: clients[2], name: "Browser Graphics and Media", among: [browser])?.id == browser.id)
    #expect(ProcessList.owner(of: clients[2], name: "Other Graphics and Media", among: [browser]) == nil)
}

@Test func stereoPeakAndReset() {
    let peak = Peak()
    peak.accumulate([0, -0.75, 0.3, 0.12], count: 4)
    peak.accumulate([0.5], count: 1)
    #expect(peak.drain() == 0.75)
    #expect(peak.drain() == 0)
}

@Test func coreAudioDescription() {
    let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [101, 102])
    desc.bundleIDs = ["org.example.Browser"]
    #expect(desc.processes == [101, 102])
    #expect(desc.isExclusive)
    #expect(desc.bundleIDs == ["org.example.Browser"])
}
