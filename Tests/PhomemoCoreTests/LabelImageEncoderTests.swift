import Foundation
import Testing

@testable import PhomemoCore

@Suite("LabelImageEncoder")
struct LabelImageEncoderTests {
    @Test("Encodes sample image to expected raster bytes")
    func exampleImageMatchesReferencePayload() throws {
        let encoder = LabelImageEncoder()

        let imageURL = try #require(
            Bundle.module.url(
                forResource: "example-image",
                withExtension: "png"
            )
        )
        let expectedURL = try #require(
            Bundle.module.url(
                forResource: "example-image",
                withExtension: "bin"
            )
        )

        let actual = try encoder.encode(imageAt: imageURL)
        let expected = try Data(contentsOf: expectedURL)

        #expect(actual == expected)
    }
}
