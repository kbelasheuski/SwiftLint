import Foundation
import SwiftLintCore
import TestHelpers
import Testing
import Yams

@Suite
struct YamlSwiftLintTests {
    @Test(arguments: ["dictionary1", "dictionary2"])
    func flattenYaml(dictionary key: String) throws {
        let yamlDict = try #require(try Yams.load(yaml: try getTestYaml()) as? [String: Any])

        let dictionary = try #require(yamlDict[key] as? [String: Any])
        expectScalarValues(in: dictionary)
        let array = try #require(dictionary["array"] as? [Any])
        try #require(array.count > 4)
        #expect(array[0] as? Bool == true)
        #expect(array[1] as? Int == 1)
        #expect(array[2] as? Double == 1.0)
        #expect(array[3] as? String == "string")
        let nested = try #require(array[4] as? [String: Any])
        expectScalarValues(in: nested)
    }

    private func expectScalarValues(in dictionary: [String: Any]) {
        #expect(dictionary["bool"] as? Bool == true)
        #expect(dictionary["int"] as? Int == 1)
        #expect(dictionary["double"] as? Double == 1.0)
        #expect(dictionary["string"] as? String == "string")
    }

    private func getTestYaml() throws -> String {
        try String(
            contentsOf: TestResources.path().appending(path: "test.yml", directoryHint: .notDirectory),
            encoding: .utf8
        )
    }
}
