import Foundation

/// A small runner for these synchronous, assertion-only tests when the macOS
/// Command Line Tools do not include XCTest. The original test files stay intact.
class XCTestCase {}

enum PortableTests {
    private static var tests = 0
    private static var assertions = 0
    private static var failures = 0

    static func assert(_ condition: Bool, message: String, file: StaticString, line: UInt) {
        assertions += 1
        if !condition {
            failures += 1
            print("  \(file):\(line): \(message)")
        }
    }

    static func run(_ name: String, body: () throws -> Void) {
        tests += 1
        let previousFailures = failures
        do {
            try body()
        } catch {
            failures += 1
            print("  Unhandled error in \(name): \(error)")
        }
        print("\(previousFailures == failures ? "PASS" : "FAIL") \(name)")
    }

    static func finish() -> Never {
        print("\n\(tests) tests, \(assertions) assertions, \(failures) failures")
        exit(tests > 0 && failures == 0 ? EXIT_SUCCESS : EXIT_FAILURE)
    }
}

func XCTAssertEqual<T: Equatable>(
    _ actual: @autoclosure () -> T,
    _ expected: @autoclosure () -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let lhs = actual()
    let rhs = expected()
    PortableTests.assert(lhs == rhs, message: "Expected \(lhs) to equal \(rhs)", file: file, line: line)
}

func XCTAssertEqual<T: BinaryFloatingPoint>(
    _ actual: @autoclosure () -> T,
    _ expected: @autoclosure () -> T,
    accuracy: T,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let lhs = actual()
    let rhs = expected()
    // NaN and negative accuracy fail; matching infinities succeed as in exact equality.
    let matches = accuracy >= 0 && (lhs == rhs || abs(lhs - rhs) <= accuracy)
    PortableTests.assert(matches, message: "Expected \(lhs) to equal \(rhs) ± \(accuracy)", file: file, line: line)
}

func XCTAssertLessThan<T: Comparable>(
    _ actual: @autoclosure () -> T,
    _ expected: @autoclosure () -> T,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let lhs = actual()
    let rhs = expected()
    PortableTests.assert(lhs < rhs, message: "Expected \(lhs) to be less than \(rhs)", file: file, line: line)
}

func XCTAssertTrue(
    _ actual: @autoclosure () -> Bool,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    PortableTests.assert(actual(), message: "Expected true", file: file, line: line)
}

func XCTAssertFalse(
    _ actual: @autoclosure () -> Bool,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    PortableTests.assert(!actual(), message: "Expected false", file: file, line: line)
}

func XCTAssertNil<T>(
    _ actual: @autoclosure () -> T?,
    file: StaticString = #filePath,
    line: UInt = #line
) {
    let value = actual()
    PortableTests.assert(value == nil, message: "Expected nil, received \(String(describing: value))", file: file, line: line)
}

func XCTAssertNotNil<T>(
    _ expression: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath, line: UInt = #line
) {
    let value = try? expression()
    PortableTests.assert(value.flatMap { $0 } != nil, message: "XCTAssertNotNil failed. \(message())", file: file, line: line)
}

func XCTAssertThrowsError<T>(
    _ expression: @autoclosure () throws -> T, _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath, line: UInt = #line
) {
    var threw = false
    do { _ = try expression() } catch { threw = true }
    PortableTests.assert(threw, message: "XCTAssertThrowsError failed. \(message())", file: file, line: line)
}

struct PortableUnwrapError: Error {}

func XCTUnwrap<T>(
    _ expression: @autoclosure () throws -> T?, _ message: @autoclosure () -> String = "",
    file: StaticString = #filePath, line: UInt = #line
) throws -> T {
    let value = try expression()
    PortableTests.assert(value != nil, message: "XCTUnwrap failed. \(message())", file: file, line: line)
    guard let value else { throw PortableUnwrapError() }
    return value
}
