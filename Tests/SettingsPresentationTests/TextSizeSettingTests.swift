import Testing
import ReaderPresentation
@testable import SettingsPresentation

/// Settings → Text Size (story 126): the same 0.1 grid and 0.5–3.0 range as the reader.
struct TextSizeSettingTests {
  @Test func stepsMatchTheReaderControlAndClamp() {
    #expect(TextSizeSetting.larger(than: 1.0) == 1.1)
    #expect(TextSizeSetting.smaller(than: 1.0) == 0.9)
    #expect(TextSizeSetting.larger(than: 3.0) == 3.0)
    #expect(TextSizeSetting.smaller(than: 0.5) == 0.5)
    #expect(TextSizeSetting.larger(than: 1.0) == ReaderStylesheet.adjustedTextSize(1.0, by: 1))
  }

  @Test func theControlStopsAtEachEnd() {
    #expect(!TextSizeSetting.canEnlarge(3.0))
    #expect(TextSizeSetting.canEnlarge(2.9))
    #expect(!TextSizeSetting.canShrink(0.5))
    #expect(TextSizeSetting.canShrink(0.6))
  }

  @Test func valueReadsAsAPercentage() {
    #expect(TextSizeSetting.percentText(1.0) == "100%")
    #expect(TextSizeSetting.percentText(1.2) == "120%")
    #expect(TextSizeSetting.percentText(0.5) == "50%")
    #expect(TextSizeSetting.percentText(.nan) == "100%")
  }

  @Test func defaultIsOneHundredPercent() {
    #expect(TextSizeSetting.defaultValue == 1.0)
    #expect(TextSizeSetting.isDefault(1.0))
    #expect(!TextSizeSetting.isDefault(1.1))
  }
}
