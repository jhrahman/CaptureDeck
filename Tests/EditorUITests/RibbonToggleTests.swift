import AppKit
import CoreModels
import EditorEngine
import Testing
@testable import EditorUI

@MainActor
@Suite struct RibbonToggleTests {
    private var start: String { EditorToolRegistry.defaultToolID }

    private func ribbonTools() -> [EditorToolDescriptor] {
        EditorTab.allCases.flatMap { EditorToolRegistry.ribbon(for: $0).joined() }.compactMap { item in
            if case .tool(let tool) = item { tool } else { nil }
        }
    }

    @Test func clickingAToolPicksItAndClickingItAgainPutsItDown() {
        let d = ToolDriver()
        d.vc.ribbonToolClicked(EditorToolRegistry.arrow)
        #expect(d.tool == "arrow")
        d.vc.ribbonToolClicked(EditorToolRegistry.arrow)
        #expect(d.tool == start, "the second click deselects it, back to the starting tool")
        d.vc.ribbonToolClicked(EditorToolRegistry.arrow)
        #expect(d.tool == "arrow", "and a third click picks it again")
    }

    @Test func everyToolOnTheRibbonBehavesTheSame() {
        let d = ToolDriver()
        var checked = 0
        for tool in ribbonTools() where !EditorToolRegistry.pinned.contains(where: { $0.id == tool.id }) {
            d.reset()
            d.vc.ribbonToolClicked(tool)
            #expect(d.tool == tool.id, "\(tool.id) is picked by one click")
            d.vc.ribbonToolClicked(tool)
            #expect(d.tool == start, "\(tool.id) is put down by the next click")
            checked += 1
        }
        #expect(checked >= 25, "the loop really covered the ribbon (\(checked) tools)")
    }

    @Test func theStartingToolsStayPickedWhenClickedAgain() {
        let d = ToolDriver()
        for tool in EditorToolRegistry.pinned {
            d.vc.ribbonToolClicked(tool)
            #expect(d.tool == tool.id)
            d.vc.ribbonToolClicked(tool)
            #expect(d.tool == tool.id, "\(tool.id) is where the others go back to, so it stays")
        }
    }

    @Test func clickingADifferentToolStillSwitchesDirectly() {
        let d = ToolDriver()
        d.vc.ribbonToolClicked(EditorToolRegistry.arrow)
        d.vc.ribbonToolClicked(EditorToolRegistry.rectangle)
        #expect(d.tool == "rectangle", "no extra click is needed to change tools")
    }

    @Test func panelToolsCloseTheirPanelWhenPutDown() {
        let d = ToolDriver()
        d.vc.ribbonToolClicked(EditorToolRegistry.stamp)
        #expect(d.vc.inspector.panel == .stamps)
        d.vc.ribbonToolClicked(EditorToolRegistry.stamp)
        #expect(d.vc.inspector.panel == nil)
        #expect(d.tool == start)
    }

    @Test func aCutOutInProgressIsNotThrownAwayByAStrayClick() {
        let d = ToolDriver()
        d.vc.ribbonToolClicked(EditorToolRegistry.removeBackground)
        d.vc.inspector.removeBackground.startManually()
        #expect(d.vc.inspector.removeBackground.isEditing)
        d.vc.ribbonToolClicked(EditorToolRegistry.removeBackground)
        #expect(d.tool == "removeBackground", "its own buttons and Esc are the ways out")
        #expect(d.vc.inspector.removeBackground.isEditing)
    }

    @Test func puttingAToolDownKeepsWhatWasDrawn() {
        let d = ToolDriver()
        d.vc.ribbonToolClicked(EditorToolRegistry.rectangle)
        d.drag(from: CGPoint(x: 200, y: 200), to: CGPoint(x: 400, y: 320))
        #expect(d.annotations.count == 1)
        d.vc.ribbonToolClicked(EditorToolRegistry.rectangle)
        #expect(d.annotations.count == 1 && d.tool == start)
    }

    @Test func theTooltipSaysSoOnlyWhereItApplies() {
        #expect(ToolRibbonView.tooltip(EditorToolRegistry.arrow, selected: true).contains("click again to deselect"))
        #expect(!ToolRibbonView.tooltip(EditorToolRegistry.arrow, selected: false).contains("click again"))
        #expect(!ToolRibbonView.tooltip(EditorToolRegistry.pointer, selected: true).contains("click again"))
    }

    @Test func beautifyHasNoSelectionToolsSoNoClickCanThrowYouOutOfIt() {
        for tab in EditorTab.allCases {
            #expect(ToolRibbonView.showsSelectionTools(on: tab) == (tab != .beautify), "\(tab)")
        }
        // Everything else on the Beautify ribbon is a look, never a tool.
        #expect(EditorToolRegistry.ribbon(for: .beautify).isEmpty)
    }

    @Test func stayingOnBeautifyWhileChoosingLooksNeverChangesTheTab() {
        let d = ToolDriver()
        d.vc.selectTab(.beautify)
        #expect(d.vc.activeToolID == "pointer")
        d.vc.inspector.beautify.apply(look: BeautifyStyle.looks[2])
        d.vc.inspector.beautify.apply(look: BeautifyStyle.looks[3])
        #expect(d.vc.tab == .beautify)
    }
}
