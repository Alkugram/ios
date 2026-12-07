import Foundation

enum LoomCompilerResources {
    #if SWIFT_PACKAGE
    static let bundle: Bundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("Loom_LoomCompiler.bundle")) } ?? Bundle.module
    #else
    // Built without SwiftPM (Bazel): no resource bundle; loom: modules come from LoomEmbeddedModules, docs are absent.
    static let bundle: Bundle = Bundle.main.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("Loom_LoomCompiler.bundle")) } ?? Bundle.main
    #endif
}
