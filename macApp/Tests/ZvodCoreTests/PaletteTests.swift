import Testing
@testable import ZvodCore

@Suite struct PaletteTests {
    @Test func allWordsRequired() {
        #expect(PaletteMatch.score("зібр зар", "Зібрати зараз") > 0)
        #expect(PaletteMatch.score("зібр хвости", "Зібрати зараз") == 0)
    }

    @Test func prefixBeatsMiddle() {
        #expect(PaletteMatch.score("баз", "База") > PaletteMatch.score("баз", "Пошук по базі"))
    }

    @Test func ignoresApostrophesAndCase() {
        #expect(PaletteMatch.score("ревю", "Ревʼю архітектури") > 0)
        #expect(PaletteMatch.score("PEOPLE olena", "people/olena-koval.md") > 0)
    }

    @Test func emptyQueryMatchesAll() {
        #expect(PaletteMatch.score("  ", "що завгодно") > 0)
    }
}
