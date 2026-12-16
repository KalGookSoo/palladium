import AppKit
import CoreMedia
@testable import palladium
import SwiftUI
import Testing

/// 미디어 패널에서 타임라인으로 끌어다 놓기(#134). 실제 끌기 대신 놓기를 받는 뷰에 끌기 정보를 직접 넘긴다.
@MainActor
struct TimelineAssetDropTests {
    @Test("원본 ID를 다 읽기 전에 놓아도 배치하고 끌기 상태를 남기지 않는다")
    func dropBeforeAssetIDsLoad() async throws {
        let host = TimelineHost()
        let target = try #require(host.dropTarget)
        let drag = DragInfo(window: host.window, location: host.firstTrackLocation, text: host.asset.id.uuidString)

        _ = target.draggingEntered(drag)
        #expect(target.performDragOperation(drag))
        try await Task.sleep(for: .seconds(0.5))

        #expect(host.state.droppedAssetIDs == [[host.asset.id]])
        #expect(!host.state.isDragging)
    }

    @Test("원본 ID를 읽기 전에 타임라인 밖으로 나가면 미리보기를 만들지 않는다")
    func exitBeforeAssetIDsLoad() async throws {
        let host = TimelineHost()
        let target = try #require(host.dropTarget)
        let drag = DragInfo(window: host.window, location: host.firstTrackLocation, text: host.asset.id.uuidString)

        _ = target.draggingEntered(drag)
        target.draggingExited(drag)
        try await Task.sleep(for: .seconds(0.5))

        #expect(host.state.droppedAssetIDs.isEmpty)
        #expect(!host.state.isDragging)
    }
}

@MainActor
private final class TimelineHost {
    final class State {
        var droppedAssetIDs: [[MediaAsset.ID]] = []
        var isDragging = false
    }

    let state = State()
    let asset = SampleData.bRollVideo
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 260), styleMask: [.titled], backing: .buffered, defer: false)

    init() {
        window.isReleasedWhenClosed = false
        let state = state
        window.contentView = NSHostingView(rootView: TimelineEditorView(
            sequence: SampleData.mainSequence,
            assets: SampleData.project.assets,
            selectedClipIDs: .constant([]),
            selectedSubtitleID: .constant(nil),
            selectedMaskID: .constant(nil),
            playheadTime: .constant(.zero),
            scale: .constant(TimelineScale(pointsPerSecond: 20)),
            isDragging: Binding(get: { state.isDragging }, set: { state.isDragging = $0 }),
            actions: TimelineActions(dropAssets: { assetIDs, _, _ in state.droppedAssetIDs.append(assetIDs) })
        ))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    /// 놓기를 받는 뷰(눈금자부터 트랙까지).
    var dropTarget: NSView? {
        func find(_ view: NSView) -> NSView? {
            view.registeredDraggedTypes.isEmpty ? view.subviews.lazy.compactMap(find).first : view
        }
        return window.contentView.flatMap(find)
    }

    /// 첫 트랙의 첫 클립 위(창 좌표).
    var firstTrackLocation: NSPoint {
        let frame = dropTarget.map { $0.convert($0.bounds, to: nil) } ?? .zero
        let rowMiddle = TimelineMetrics.rulerHeight + TimelineMetrics.rangeLaneHeight * 2 + TimelineMetrics.trackHeight / 2
        return NSPoint(x: frame.minX + 40, y: frame.maxY - rowMiddle)
    }
}

@MainActor
private final class DragInfo: NSObject, NSDraggingInfo {
    let draggingDestinationWindow: NSWindow?
    let draggingLocation: NSPoint
    let draggingPasteboard = NSPasteboard.withUniqueName()
    let draggingSourceOperationMask: NSDragOperation = .copy
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    let draggedImage: NSImage? = nil
    let springLoadingHighlight = NSSpringLoadingHighlight.none
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1

    var draggedImageLocation: NSPoint {
        draggingLocation
    }

    init(window: NSWindow, location: NSPoint, text: String) {
        draggingDestinationWindow = window
        draggingLocation = location
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.setString(text, forType: .string)
    }

    func slideDraggedImage(to _: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(
        options _: NSDraggingItemEnumerationOptions,
        for _: NSView?,
        classes _: [AnyClass],
        searchOptions _: [NSPasteboard.ReadingOptionKey: Any],
        using _: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
}
