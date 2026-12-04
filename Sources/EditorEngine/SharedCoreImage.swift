import CoreImage

/// One Core Image context for the whole app, made the first time it is needed. Each context keeps its own GPU resources, so sharing
/// one keeps memory low, and an app that never adjusts or cuts out a picture never makes it at all.
public enum SharedCoreImage {
    public static let context = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
}
