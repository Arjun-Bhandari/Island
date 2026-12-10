import XCTest
@testable import Island

final class ResourceBundleFixupTests: XCTestCase {
    private func makeTempAppLayout() throws -> (appRoot: URL, resourcesDir: URL) {
        let appRoot = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let resourcesDir = appRoot.appendingPathComponent("Contents/Resources")
        try FileManager.default.createDirectory(at: resourcesDir, withIntermediateDirectories: true)
        return (appRoot, resourcesDir)
    }

    func testCopiesBundleFromResourcesToAppRootWhenMissing() throws {
        let (appRoot, resourcesDir) = try makeTempAppLayout()
        defer { try? FileManager.default.removeItem(at: appRoot) }

        let name = "Fake.bundle"
        let source = resourcesDir.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try "marker".write(to: source.appendingPathComponent("Info.plist"), atomically: true, encoding: .utf8)

        ResourceBundleFixup.copyBundleIfNeeded(name: name, appRoot: appRoot, resourcesDir: resourcesDir)

        let destination = appRoot.appendingPathComponent(name)
        XCTAssertTrue(FileManager.default.fileExists(atPath: destination.path))
        let copiedContent = try String(contentsOf: destination.appendingPathComponent("Info.plist"), encoding: .utf8)
        XCTAssertEqual(copiedContent, "marker")
    }

    func testDoesNothingWhenAlreadyPresentAtAppRoot() throws {
        let (appRoot, resourcesDir) = try makeTempAppLayout()
        defer { try? FileManager.default.removeItem(at: appRoot) }

        let name = "Fake.bundle"
        try FileManager.default.createDirectory(at: resourcesDir.appendingPathComponent(name), withIntermediateDirectories: true)

        // Something else already at the destination — must not be touched/replaced.
        let destination = appRoot.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        try "untouched".write(to: destination.appendingPathComponent("marker.txt"), atomically: true, encoding: .utf8)

        ResourceBundleFixup.copyBundleIfNeeded(name: name, appRoot: appRoot, resourcesDir: resourcesDir)

        let content = try String(contentsOf: destination.appendingPathComponent("marker.txt"), encoding: .utf8)
        XCTAssertEqual(content, "untouched")
    }

    func testDoesNothingWhenSourceIsMissing() throws {
        let (appRoot, resourcesDir) = try makeTempAppLayout()
        defer { try? FileManager.default.removeItem(at: appRoot) }

        ResourceBundleFixup.copyBundleIfNeeded(name: "DoesNotExist.bundle", appRoot: appRoot, resourcesDir: resourcesDir)

        XCTAssertFalse(FileManager.default.fileExists(atPath: appRoot.appendingPathComponent("DoesNotExist.bundle").path))
    }
}
