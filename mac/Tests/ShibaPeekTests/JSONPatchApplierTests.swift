import Testing
@testable import ShibaPeek

struct JSONPatchApplierTests {
    @Test func supportsArrayAppendMarker() {
        var root: Any = ["items": [1, 2]]

        #expect(JSONPatchApplier.apply([
            "op": "add",
            "path": ["items", "-"],
            "value": 3
        ], to: &root))

        let object = root as? [String: Any]
        #expect(object?["items"] as? [Int] == [1, 2, 3])
    }

    @Test func supportsRootReplacement() {
        var root: Any = ["status": "running"]

        #expect(JSONPatchApplier.apply([
            "op": "replace",
            "path": [],
            "value": ["status": "idle"]
        ], to: &root))

        let object = root as? [String: Any]
        #expect(object?["status"] as? String == "idle")
    }

    @Test func addCreatesMissingIntermediateContainer() {
        var root: Any = [String: Any]()

        #expect(JSONPatchApplier.apply([
            "op": "add",
            "path": ["turn", "items", 0],
            "value": "message"
        ], to: &root))

        let object = root as? [String: Any]
        let turn = object?["turn"] as? [String: Any]
        #expect(turn?["items"] as? [String] == ["message"])
    }
}
