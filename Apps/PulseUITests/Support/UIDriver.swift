import XCTest

/// Drives one launched app for a UI test in a way that holds up on a slow, loaded simulator
/// (AUR-82): every state is waited for, never read once; a tap waits until its target can take it;
/// and a tap that the system drops can be retried, but only where a test says that is safe.
///
/// Budgets: a plain wait gets `timeout`. A tap step (find the target, wait until it can take a
/// tap, tap, see the outcome, maybe tap again) gets one deadline of `2 × timeout`, the same as
/// the two waits a step had before (target exists, then outcome exists), not one per stage.
/// A retap is a new tap, so its outcome gets a plain wait (`timeout`) from the retap: on a
/// loaded simulator one snapshot can take most of the step, and the outcome would otherwise be
/// checked once, with no time left, right after the second tap.
@MainActor
struct UIDriver {
  let app: XCUIApplication
  let timeout: TimeInterval
  private let testCase: XCTestCase

  init(app: XCUIApplication, testCase: XCTestCase, timeout: TimeInterval = 15) {
    self.app = app
    self.testCase = testCase
    self.timeout = timeout
  }

  /// Where a step was called from, so its failure is reported on the test's line.
  struct CallSite {
    let file: StaticString
    let line: UInt
  }

  func element(_ identifier: String) -> XCUIElement {
    app.descendants(matching: .any)[identifier].firstMatch
  }

  // MARK: Waiting

  /// Waits for `element` to exist.
  @discardableResult
  func waitFor(
    _ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line
  ) -> XCUIElement {
    waitUntil(element, "exists == true", message, file: file, line: line)
    return element
  }

  /// Waits until `predicate` (an `NSPredicate` format over the element, e.g. `isEnabled == true`)
  /// holds.
  func waitUntil(
    _ element: XCUIElement, _ predicate: String, _ message: String,
    file: StaticString = #filePath, line: UInt = #line
  ) {
    let site = CallSite(file: file, line: line)
    if !wait(NSPredicate(format: predicate), on: element, by: deadline(timeout)) { fail(message, at: site) }
  }

  /// Waits for `element` to go away (a dismissed step can still be in the tree mid-transition).
  func waitUntilGone(
    _ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    waitUntil(element, "exists == false", message, file: file, line: line)
  }

  // MARK: Tapping

  /// Taps `element` once, once it can take a tap, then waits until `outcome` matches `predicate`.
  /// For a control where a second tap would do something (a toggle, a counter, anything not
  /// guarded by the screen's state), or when a dropped tap should fail the test.
  func tap(
    _ element: XCUIElement, _ name: String, until outcome: XCUIElement, is predicate: String = "exists == true",
    _ message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let site = CallSite(file: file, line: line)
    let step = deadline(2 * timeout)
    guard tapWhenReady(element, name, by: step, at: site) else { return }
    if !wait(NSPredicate(format: predicate), on: outcome, by: step) { fail(message, at: site) }
  }

  /// As `tap`, but if `outcome` hasn't come by half the step's budget and `element` can still take
  /// a tap, taps it once more: under heavy load the system can drop a synthesized tap outright
  /// (screen unchanged 20 s later). Only for controls where a second tap is harmless, e.g. a
  /// button whose action the screen ignores once it has moved on. Every retap is logged
  /// (`AUR82-RETAP`) and fails the test unless `RetapPolicy` allows it.
  func tapRetryingIfDropped(
    _ element: XCUIElement, _ name: String, until outcome: XCUIElement, is predicate: String = "exists == true",
    _ message: String, file: StaticString = #filePath, line: UInt = #line
  ) {
    let site = CallSite(file: file, line: line)
    let step = deadline(2 * timeout)
    guard tapWhenReady(element, name, by: step, at: site) else { return }
    let expected = NSPredicate(format: predicate)
    if wait(expected, on: outcome, by: halfway(to: step)) { return }
    var by = step
    if isTappable(element) { retap(element, name, at: site); by = deadline(timeout) }
    if !wait(expected, on: outcome, by: by) { fail(message, at: site) }
  }

  /// Selects a toggle row (`isSelected`). Taps it, and taps again only while it is still
  /// unselected: a late first tap never gets undone by a blind second one. Retaps are logged and
  /// policed as in `tapRetryingIfDropped`.
  func select(_ toggle: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
    let site = CallSite(file: file, line: line)
    let step = deadline(2 * timeout)
    guard tapWhenReady(toggle, name, by: step, at: site) else { return }
    let selected = NSPredicate(format: "isSelected == true")
    if wait(selected, on: toggle, by: halfway(to: step)) { return }
    var by = step
    if !toggle.isSelected, isTappable(toggle) { retap(toggle, name, at: site); by = deadline(timeout) }
    if !wait(selected, on: toggle, by: by) { fail("\(name) not selected", at: site) }
  }

  /// Gives `field` keyboard focus before typing: the keyboard can come up well after the tap
  /// under load, and `typeText` with no focused element fails outright. Tapping a text field
  /// twice is harmless.
  func focus(_ field: XCUIElement, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
    let keyboard = app.keyboards.firstMatch
    if keyboard.exists { return }
    tapRetryingIfDropped(field, name, until: keyboard, "\(name): no keyboard", file: file, line: line)
  }

  // MARK: Failure

  /// Attaches the hierarchy and a screenshot, then fails at `site`.
  func fail(_ message: String, at site: CallSite) {
    let hierarchy = XCTAttachment(string: app.debugDescription)
    hierarchy.name = "hierarchy"
    hierarchy.lifetime = .keepAlways
    testCase.add(hierarchy)
    let screenshot = XCTAttachment(screenshot: app.screenshot())
    screenshot.lifetime = .keepAlways
    testCase.add(screenshot)
    XCTFail(message, file: site.file, line: site.line)
  }

  // MARK: Private

  /// The one wait every helper uses: `predicate` over `object`, until `deadline`.
  private func wait(_ predicate: NSPredicate, on object: Any?, by deadline: Date) -> Bool {
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: object)
    return XCTWaiter.wait(for: [expectation], timeout: max(0, deadline.timeIntervalSinceNow)) == .completed
  }

  /// Waits until `element` can take a tap, scrolling it up into view if it sits below the
  /// screen (a list row on a small phone), then taps it.
  ///
  /// On a loaded simulator `isHittable` can stay false for the whole step with the target
  /// enabled and sitting still on screen (a settled sheet). A frame unchanged across one poll
  /// (2 s or more) means the transition is over, so the centre is tapped by coordinate, which
  /// asks for no hit point. A dropped tap is still caught by the step's outcome wait.
  private func tapWhenReady(_ element: XCUIElement, _ name: String, by step: Date, at site: CallSite) -> Bool {
    let app = app
    let tappable = NSPredicate { _, _ in MainActor.assumeIsolated { Self.isTappable(element, in: app) } }
    var lastFrame: CGRect?
    while !wait(tappable, on: nil, by: min(step, deadline(2))) {
      guard Date() < step else {
        fail(element.exists ? "\(name) not enabled and hittable" : "\(name) missing", at: site)
        return false
      }
      if isBelowScreen(element) {
        app.swipeUp(velocity: .slow)
        lastFrame = nil
        continue
      }
      let frame = Self.onScreenFrame(element, in: app)
      if let frame, frame == lastFrame {
        element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        return true
      }
      lastFrame = frame
    }
    element.tap()
    return true
  }

  private func retap(_ element: XCUIElement, _ name: String, at site: CallSite) {
    let policy = RetapPolicy.current()
    let note = "AUR82-RETAP \(name): no effect, tapping again (\(policy.description))"
    print(note)
    XCTContext.runActivity(named: note) { _ in element.tap() }
    if !policy.allowsRetaps { fail("\(name) needed a second tap with retaps disallowed (\(policy.description))", at: site) }
  }

  private func isTappable(_ element: XCUIElement) -> Bool { Self.isTappable(element, in: app) }

  /// Enabled, with its centre on screen, and hittable. Asking `isHittable` of an element with no
  /// on-screen point (a sheet still sliding in) records a test failure rather than answering
  /// false, so the frame is checked first. Even with its frame on screen, an element
  /// mid-transition can have no hit point yet ("Activation point invalid"). That means "not yet",
  /// so the question is asked inside a non-strict expected failure that matches only that issue,
  /// and the poll goes on; a real miss still fails at the step deadline.
  private static func isTappable(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
    guard onScreenFrame(element, in: app) != nil else { return false }
    let options = XCTExpectedFailure.Options()
    options.isStrict = false
    options.issueMatcher = { $0.compactDescription.contains("hittability") }
    return XCTExpectFailure("hit point not ready yet (AUR-82)", options: options) { element.isHittable }
  }

  /// The frame of `element` if it exists, is enabled, and has its centre on screen.
  private static func onScreenFrame(_ element: XCUIElement, in app: XCUIApplication) -> CGRect? {
    guard element.exists, element.isEnabled else { return nil }
    let frame = element.frame
    guard !frame.isEmpty, app.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) else { return nil }
    return frame
  }

  private func isBelowScreen(_ element: XCUIElement) -> Bool {
    guard element.exists else { return false }
    let frame = element.frame
    return !frame.isEmpty && frame.midY > app.frame.maxY
  }

  private func deadline(_ seconds: TimeInterval) -> Date { Date().addingTimeInterval(seconds) }

  private func halfway(to deadline: Date) -> Date {
    Date().addingTimeInterval(max(0, deadline.timeIntervalSinceNow) / 2)
  }
}
