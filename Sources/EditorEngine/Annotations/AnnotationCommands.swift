import Foundation

/// Adds annotations on top.
@MainActor
final class AddAnnotationsCommand: EditorCommand {
    let name: String
    private let annotations: [Annotation]

    init(_ annotations: [Annotation], name: String? = nil) {
        self.annotations = annotations
        self.name = name ?? (annotations.count == 1 ? "Add \(Self.title(of: annotations[0]))" : "Add Annotations")
    }

    private static func title(of annotation: Annotation) -> String {
        switch annotation.shape.shapeType {
        case "rectangle": "Rectangle"
        case "ellipse": "Ellipse"
        case "line": "Line"
        case "curve": "Curved Line"
        case "smartErase": "Erase"
        case "pencil": "Drawing"
        case "highlighter": "Highlight"
        case "fill": "Fill"
        case "spotlight": "Spotlight"
        case "magnifier": "Magnifier"
        case "blur": "Blur"
        case "pixelate": "Pixelate"
        case "callout": "Speech Bubble"
        case "text": "Text"
        case "step": "Step"
        case "redactBrush": "Redaction"
        case "stamp": "Stamp"
        case "measure": "Measurement"
        default: "Annotation"
        }
    }

    func apply(to document: EditorDocument) -> Bool {
        let existing = Set(document.annotations.map(\.id))
        let fresh = annotations.filter { !existing.contains($0.id) }
        guard !fresh.isEmpty else { return false }
        let start = document.annotations.count
        document.insertAnnotations(fresh.enumerated().map { (start + $0.offset, $0.element) })
        return true
    }

    func revert(on document: EditorDocument) {
        document.removeAnnotations(withIDs: Set(annotations.map(\.id)))
    }
}

/// Removes annotations, remembering where each one was so undo puts it back in the same place.
@MainActor
final class RemoveAnnotationsCommand: EditorCommand {
    let name = "Delete"
    private let ids: [UUID]
    private var removed: [(index: Int, annotation: Annotation)] = []

    init(ids: [UUID]) { self.ids = ids }

    func apply(to document: EditorDocument) -> Bool {
        removed = document.annotations.enumerated().filter { ids.contains($0.element.id) }.map { ($0.offset, $0.element) }
        guard !removed.isEmpty else { return false }
        document.removeAnnotations(withIDs: Set(ids))
        return true
    }

    func revert(on document: EditorDocument) {
        document.insertAnnotations(removed)
        document.selectAnnotations(removed.map(\.annotation.id))        // undoing a delete brings the selection back too
    }
}

/// Replaces annotations with new versions: move, resize, restyle.
@MainActor
final class ReplaceAnnotationsCommand: EditorCommand {
    let name: String
    private let old: [Annotation]
    private let new: [Annotation]

    init(name: String, old: [Annotation], new: [Annotation]) {
        self.name = name
        self.old = old
        self.new = new
    }

    func apply(to document: EditorDocument) -> Bool {
        document.replaceAnnotations(new)
        return true
    }

    func revert(on document: EditorDocument) { document.replaceAnnotations(old) }
}

/// Changes the stacking order.
@MainActor
final class ReorderAnnotationsCommand: EditorCommand {
    let name: String
    private let before: [UUID]
    private let after: [UUID]

    init(before: [UUID], after: [UUID], name: String) {
        self.before = before
        self.after = after
        self.name = name
    }

    func apply(to document: EditorDocument) -> Bool {
        document.setAnnotationOrder(after)
        return true
    }

    func revert(on document: EditorDocument) { document.setAnnotationOrder(before) }
}

/// Changes one piece of document state (adjustments, beautify) and puts it back on undo.
@MainActor
final class SetValueCommand<Value>: EditorCommand {
    let name: String
    private let old: Value
    private let new: Value
    private let set: (EditorDocument, Value) -> Void

    init(name: String, old: Value, new: Value, set: @escaping (EditorDocument, Value) -> Void) {
        (self.name, self.old, self.new, self.set) = (name, old, new, set)
    }

    func apply(to document: EditorDocument) -> Bool { set(document, new); return true }
    func revert(on document: EditorDocument) { set(document, old) }
}

/// Sets the measuring scale, and rewrites the label of the targeted measurements to match; undo restores both.
@MainActor
final class SetMeasurementScaleCommand: EditorCommand {
    let name = "Set Scale"
    private let new: MeasurementScale
    private var old = MeasurementScale.pixels
    private let targets: Set<UUID>
    private var before: [Annotation] = []

    private let changesDefault: Bool

    init(new: MeasurementScale, targets: Set<UUID>, changesDefault: Bool = true) { (self.new, self.targets, self.changesDefault) = (new, targets, changesDefault) }

    func apply(to document: EditorDocument) -> Bool {
        old = document.measurementScale
        before = document.annotations.filter { $0.shape is MeasureShape && targets.contains($0.id) }
        if changesDefault { document.applyMeasurementScale(new) }
        document.replaceAnnotations(before.map { annotation in
            var shape = annotation.shape as! MeasureShape
            shape.scale = new
            return Annotation(id: annotation.id, shape: shape, style: annotation.style, rotation: annotation.rotation)
        })
        return true
    }

    func revert(on document: EditorDocument) {
        if changesDefault { document.applyMeasurementScale(old) }
        document.replaceAnnotations(before)
    }
}
