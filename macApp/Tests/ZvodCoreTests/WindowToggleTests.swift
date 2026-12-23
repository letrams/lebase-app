import Testing
@testable import ZvodCore

@Suite struct WindowToggleTests {
    @Test func fullScreenHidesAppNotWindow() {
        #expect(WindowToggle.action(visible: true, key: true, fullScreen: true, toggleHides: true) == .hideApp)
        #expect(WindowToggle.action(visible: true, key: true, fullScreen: false, toggleHides: true) == .hideWindow)
        #expect(WindowToggle.action(visible: true, key: true, fullScreen: true, toggleHides: false) == .focus)
        #expect(WindowToggle.action(visible: true, key: false, fullScreen: true, toggleHides: true) == .show)
        #expect(WindowToggle.action(visible: false, key: false, fullScreen: false, toggleHides: true) == .show)
    }
}
