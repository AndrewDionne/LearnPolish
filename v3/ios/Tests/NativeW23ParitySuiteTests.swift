#if DEBUG
import XCTest
@testable import PathToPolish

final class NativeW23ParitySuiteTests: XCTestCase {
    private let digest = String(repeating:"a",count:64)
    private func fixture() -> [String:Any] {
        let row = Array(repeating:log(1.0/3),count:3)
        let items = NativeAcousticParitySuite.names.sorted().map { name in
            ["name":name,"pcm16":Array(repeating:0,count:1520),
             "expected":[row,row]] as [String:Any]
        }
        return ["schema":2,"model_revision":NativeAcousticEncoder.revision,
            "adapter_sha256":digest,"classes":3,"production_enabled":false,"fixtures":items]
    }
    func testFixtureIdentityAndDimensionsFailClosed() throws {
        let original = fixture()
        func bytes(_ value: [String:Any]) throws -> Data {
            try JSONSerialization.data(withJSONObject:value)
        }
        XCTAssertEqual(try NativeW23ParitySuite.validatedInput(bytes(original),digest:digest).fixtures.count,13)
        XCTAssertThrowsError(try NativeW23ParitySuite.validatedInput(bytes(original),digest:String(repeating:"b",count:64)))
        for (key,value) in [("schema",1),("classes",4),("production_enabled",true)] as [(String,Any)] {
            var changed = original
            changed[key] = value
            XCTAssertThrowsError(try NativeW23ParitySuite.validatedInput(bytes(changed),digest:digest),key)
        }
        var changed = original
        var rows = try XCTUnwrap(original["fixtures"] as? [[String:Any]])
        rows.removeLast()
        changed["fixtures"] = rows
        XCTAssertThrowsError(try NativeW23ParitySuite.validatedInput(bytes(changed),digest:digest))
    }
}
#endif
