import RESTService
import Testing

@Suite("RESTService: transfer progress")
struct TransferProgressTests {
    @Test("The fraction completed is the bytes so far over the total")
    func fractionOfTotal() {
        let sut = TransferProgress(completedUnitCount: 3, totalUnitCount: 12)
        let expected: Double = 0.25

        let actual = sut.fractionCompleted

        #expect(actual == expected)
    }

    @Test("Every byte transferred is a fraction of 1")
    func wholeBody() {
        let sut = TransferProgress(completedUnitCount: 12, totalUnitCount: 12)
        let expected: Double = 1

        let actual = sut.fractionCompleted

        #expect(actual == expected)
    }

    @Test("A body known to be empty is wholly transferred")
    func emptyBody() {
        let sut = TransferProgress(completedUnitCount: 0, totalUnitCount: 0)
        let expected: Double = 1

        let actual = sut.fractionCompleted

        #expect(actual == expected)
    }

    @Test("Without a total there is no fraction")
    func unknownTotal() {
        let sut = TransferProgress(completedUnitCount: 12, totalUnitCount: nil)

        let actual = sut.fractionCompleted

        #expect(actual == nil)
    }
}
