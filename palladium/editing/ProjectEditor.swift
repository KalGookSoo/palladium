import CoreMedia
import Foundation
import Observation
import OSLog

/// 편집 창 하나에 열린 프로젝트를 편집한다. 열린 프로젝트·마지막 저장본·마지막 백업을 소유하고,
/// 편집 동작은 모두 이 객체의 커맨드로만 한다. View와 이후 MCP 서버가 같은 커맨드·쿼리를 부르기 위함이다.
/// 선택, 패널 표시처럼 화면에만 필요한 상태는 View가 가진다.
/// 프로젝트를 바꾸는 커맨드는 모두 실행 취소할 수 있다(편집 전 프로젝트 값을 `undoManager`에 남긴다).
@Observable
final class ProjectEditor {
    private(set) var project: Project
    /// 마지막으로 저장한 내용. 지금 프로젝트와 다르면 저장하지 않은 변경이 있다.
    private(set) var savedProject: Project
    /// 마지막으로 백업본에 쓴 내용. 같은 내용을 다시 쓰지 않기 위해 기억한다.
    private var lastBackedUpProject: Project?
    /// 타임라인에 보이고 클립 편집 커맨드가 적용되는 시퀀스.
    private(set) var currentSequenceID: EditSequence.ID
    /// 복사·잘라낸 클립·자막·마스크(#62). 앱 안에서만 쓰고, 프로젝트(편집 창)마다 따로다. 실행 취소 대상이 아니다.
    private(set) var clipboard: TimelineClipboard?
    @ObservationIgnored private let repository: ProjectRepository
    /// 창의 실행 취소 관리자. 메뉴의 실행 취소(⌘Z)·다시 실행(⇧⌘Z)이 이것을 쓴다. 없으면 실행 취소를 남기지 않는다.
    @ObservationIgnored weak var undoManager: UndoManager?

    /// `recoveredContent`가 있으면 백업본에서 복구한 내용으로 열고, 저장하지 않은 변경 상태로 시작한다.
    init(project: Project, recoveredContent: Project? = nil, repository: ProjectRepository) {
        self.project = recoveredContent ?? project
        savedProject = project
        lastBackedUpProject = recoveredContent
        self.repository = repository
        currentSequenceID = (recoveredContent ?? project).sequences[0].id
    }

    // MARK: - Queries

    var hasUnsavedChanges: Bool {
        project != savedProject
    }

    /// 현재 시퀀스가 지워졌거나 실행 취소로 사라졌으면 첫 시퀀스를 현재 시퀀스로 본다.
    var currentSequence: EditSequence {
        project.sequences.first { $0.id == currentSequenceID } ?? project.sequences[0]
    }

    func asset(id: MediaAsset.ID) -> MediaAsset? {
        project.assets.first { $0.id == id }
    }

    func assets(matching filter: MediaFilter) -> [MediaAsset] {
        project.assets.filter(filter.matches)
    }

    // MARK: - Commands

    /// 파일을 가져와 "분류 안 됨"에 추가한다(저장하지 않은 변경이 된다). 이미 가져온 파일은 건너뛴다.
    /// 반환값은 무엇을 가져오고 건너뛰고 실패했는지 알리기 위한 결과다.
    /// `folderID`가 있으면 새로 가져온 원본을 그 폴더 안에 넣는다(미디어 패널의 폴더 위에 놓기). 이미 가져온 파일은 옮기지 않는다.
    func importMedia(from urls: [URL], toFolder folderID: MediaFolder.ID? = nil) async -> MediaImportReport {
        let report = await MediaImporter.importMedia(from: urls, existingAssets: project.assets)
        perform("가져오기") {
            $0.assets.append(contentsOf: report.imported)
            if let folderID, !report.imported.isEmpty {
                $0.moveAssets(report.imported.map(\.id), toFolder: folderID)
            }
        }
        return report
    }

    /// 원본을 프로젝트에서 빼고, 그 원본을 쓰는 모든 시퀀스의 클립도 함께 지운다(#60). 실행 취소 한 번으로 모두 되돌린다.
    /// 디스크의 원본 파일은 지우지 않는다.
    func deleteAssets(_ assetIDs: Set<MediaAsset.ID>) {
        perform("원본 삭제") { $0.deleteAssets(assetIDs) }
    }

    /// 원본을 쓰는 클립 수와 시퀀스 이름. 지우기 전 확인 창에 쓴다.
    func clipUsage(of assetIDs: Set<MediaAsset.ID>) -> (clipCount: Int, sequenceNames: [String]) {
        project.clipUsage(of: assetIDs)
    }

    /// 프로젝트 안에서 쓰는 원본 이름만 바꾼다(원본 파일 이름은 그대로). 비어 있으면 바꾸지 않는다.
    func renameAsset(_ assetID: MediaAsset.ID, to newName: String) {
        updateAssets([assetID], actionName: "이름 변경") { $0.rename(to: newName) }
    }

    /// `nil`이면 색상 레이블을 뗀다.
    func setColorLabel(_ colorLabel: ColorLabel?, for assetIDs: Set<MediaAsset.ID>) {
        updateAssets(assetIDs, actionName: "색상 레이블") { $0.colorLabel = colorLabel }
    }

    // MARK: 클립 편집 창(#81 트림, #85 크롭) — 원본 항목·파일은 바꾸지 않는다

    /// 파생 항목이 쓰는 구간을 바꾼다(클립 편집 창의 "적용"). 원본 범위로 맞추고, 원본 전체면 구간을 없앤다.
    /// `excluded`는 그 구간에서 뺄 구간들이다(#99). `crop`이 있으면 크롭도 함께 바꾼다(실행 취소 한 번). 원본 항목은 바꾸지 않는다.
    func setUsedRange(start: CMTime, end: CMTime, excluded: [CMTimeRange] = [], crop: ClipCrop? = nil, for assetID: MediaAsset.ID) {
        perform("트림") { $0.setUsedRange(CMTimeRange(start: start, end: end), excluded: excluded, crop: crop, for: assetID) }
    }

    /// 같은 파일을 가리키는 파생 항목을 구간·뺀 구간(#99)·크롭과 함께 고른 항목 바로 뒤에 추가한다("새 항목으로 저장"). 새 항목 ID.
    @discardableResult
    func addTrimmedAsset(from assetID: MediaAsset.ID, start: CMTime, end: CMTime, excluded: [CMTimeRange] = [], crop: ClipCrop = ClipCrop()) -> MediaAsset.ID? {
        var newID: MediaAsset.ID?
        perform("새 항목으로 저장") {
            newID = $0.addDerivedAsset(from: assetID, usedRange: CMTimeRange(start: start, end: end), excluded: excluded, crop: crop, after: assetID)
        }
        return newID
    }

    /// 항목을 `start`~`end` 구간으로 보고 `time`(원본 시각)에서 잘라, 앞·뒤 구간을 각각 파생 항목으로 고른 항목 뒤에 추가한다.
    /// 두 항목은 `crop`을 갖는다. 고른 항목은 그대로다. 자를 수 없으면(구간 밖) `nil`.
    func splitAsset(_ assetID: MediaAsset.ID, start: CMTime, end: CMTime, crop: ClipCrop = ClipCrop(), at time: CMTime) -> (front: MediaAsset.ID, back: MediaAsset.ID)? {
        guard let source = asset(id: assetID), source.isTrimmable else { return nil }
        let range = TrimRange.clamped(start: start, end: end, sourceDuration: source.duration)
        guard TrimRange.canSplit(range, at: time) else { return nil }
        var pieces: (front: MediaAsset.ID, back: MediaAsset.ID)?
        perform("자르기") { project in
            guard let front = project.addDerivedAsset(from: assetID, usedRange: CMTimeRange(start: range.start, end: time), crop: crop, after: assetID),
                  let back = project.addDerivedAsset(from: assetID, usedRange: CMTimeRange(start: time, end: range.end), crop: crop, after: front)
            else { return }
            pieces = (front, back)
        }
        return pieces
    }

    /// 타임라인 클립을 원본 `start`~`end` 구간으로 트림한다(클립 편집 창의 "적용", 리플 — 뒤 클립이 따라온다).
    /// `excluded`(#99)가 있으면 그 구간들을 빼고 남은 구간마다 조각을 만들어 맞닿게 놓는다(앞 조각이 원래 ID). 남는 구간이 없으면 바꾸지 않는다.
    /// `crop`이 있으면 크롭도 범위로 맞춰 함께 바꾼다(실행 취소 한 번). 원본 항목은 바꾸지 않는다.
    func commitClipTrim(_ clipID: Clip.ID, start: CMTime, end: CMTime, excluded: [CMTimeRange] = [], crop: ClipCrop? = nil) {
        guard let clip = currentSequence.clip(id: clipID) else { return }
        let range = clip.clampedSourceRange(start: start, end: end, sourceDuration: asset(id: clip.assetID)?.trimmableDuration)
        let kept = RangeExclusion.kept(bounds: range, excluded: excluded)
        guard !kept.isEmpty else { return }
        editCurrentSequence("트림") { sequence in
            Self.setCrop(crop, forClip: clipID, in: &sequence)
            sequence.replaceClip(clipID, withSourceRanges: kept)
        }
    }

    /// 타임라인 클립을 원본 `start`~`end` 구간으로 트림하고 `time`(원본 시각)에서 자른다(클립 편집 창의 "자르기"). 한 번의 편집이다.
    /// `crop`이 있으면 크롭도 반영해 두 조각이 같은 크롭을 갖는다. 앞 조각은 원래 ID를 지킨다. 자를 수 없으면(구간 밖) 바꾸지 않고 `false`.
    @discardableResult
    func splitClip(_ clipID: Clip.ID, start: CMTime, end: CMTime, crop: ClipCrop? = nil, at time: CMTime) -> Bool {
        guard let clip = currentSequence.clip(id: clipID) else { return false }
        let range = clip.clampedSourceRange(start: start, end: end, sourceDuration: asset(id: clip.assetID)?.trimmableDuration)
        guard TrimRange.canSplit(range, at: time) else { return false }
        editCurrentSequence("자르기") { sequence in
            sequence.setSourceRange(range, forClip: clipID)
            Self.setCrop(crop, forClip: clipID, in: &sequence)
            guard let trimmed = sequence.clip(id: clipID) else { return }
            let splitTime = trimmed.timelineStart + trimmed.timelineTime(forSource: time - range.start)
            sequence.split(at: splitTime, clipIDs: [clipID])
        }
        return true
    }

    /// 크롭을 범위로 맞춰 클립에 넣는다. `nil`이면 그대로 둔다.
    private static func setCrop(_ crop: ClipCrop?, forClip clipID: Clip.ID, in sequence: inout EditSequence) {
        guard var crop else { return }
        crop.clamp()
        sequence.updateClips([clipID]) { $0.crop = crop }
    }

    /// 쉼표로 나눈 태그 목록으로 바꾼다.
    func setTags(from text: String, for assetID: MediaAsset.ID) {
        updateAssets([assetID], actionName: "태그 편집") { $0.setTags(from: text) }
    }

    /// 원본을 현재 시퀀스의 트랙에 클립으로 넣는다. 클립 안에 놓으면 가까운 경계로 옮기고 뒤 클립을 민다(삽입만 한다).
    /// `trackID`가 없거나 원본 종류와 맞지 않으면 같은 종류의 첫 트랙에 넣고, 그런 트랙이 하나도 없을 때만 새로 만든다.
    /// 그 밖의 새 트랙은 `addTrack(kind:)`로 사용자가 직접 만든다. 영상 소리는 영상 클립에 포함된다.
    /// 반환값은 새로 만든 클립의 ID이고, 원본이 없거나 놓을 수 없으면 `nil`이다.
    @discardableResult
    func placeAsset(_ assetID: MediaAsset.ID, onTrack trackID: Track.ID?, at time: CMTime) -> Clip.ID? {
        guard let asset = asset(id: assetID) else { return nil }
        // 뺀 구간이 있는 파생 항목(#99)은 남은 구간마다 클립이 생겨 맞닿게 이어 놓는다.
        let clips = asset.makeClips(at: time)
        guard let first = clips.first else { return nil }
        editCurrentSequence("클립 배치") { sequence in
            let matchingTrackID = sequence.tracks.first { $0.id == trackID && $0.kind == asset.trackKind }?.id
                ?? sequence.tracks.first { $0.kind == asset.trackKind }?.id
            let targetTrackID = matchingTrackID ?? sequence.addTrack(kind: asset.trackKind)
            sequence.placeInOrder(clips.map { ($0, asset.trackKind) }, trackIDs: [asset.trackKind: targetTrackID])
        }
        return first.id
    }

    /// 여러 원본을 `time`부터 고른 순서대로 이어 놓는다(#86). 영상·이미지는 영상 트랙에, 오디오는 오디오 트랙에 각각 이어 붙이고,
    /// 트랙은 `preferredTracks`(놓은 높이에서 가장 가까운 그 종류 트랙)를 쓰되 없으면 그 종류의 첫 트랙, 그것도 없을 때만 새로 만든다.
    /// 실행 취소 한 번으로 모두 되돌린다. 반환값은 놓은 클립 ID다.
    @discardableResult
    func placeAssets(_ assetIDs: [MediaAsset.ID], preferredTracks: [TrackKind: Track.ID] = [:], at time: CMTime) -> [Clip.ID] {
        let items = assetIDs.flatMap { id -> [(clip: Clip, kind: TrackKind)] in
            guard let asset = asset(id: id) else { return [] }
            return asset.makeClips(at: time).map { ($0, asset.trackKind) }
        }
        guard !items.isEmpty else { return [] }
        var placed: [Clip.ID] = []
        editCurrentSequence("클립 배치") { sequence in
            var trackIDs: [TrackKind: Track.ID] = [:]
            for kind in Set(items.map(\.kind)) {
                trackIDs[kind] = preferredTracks[kind].flatMap { id in sequence.tracks.first { $0.id == id && $0.kind == kind }?.id }
                    ?? sequence.tracks.first { $0.kind == kind }?.id
                    ?? sequence.addTrack(kind: kind)
            }
            placed = sequence.placeInOrder(items, trackIDs: trackIDs)
        }
        return placed
    }

    /// `time`에 새 타이틀(#76)을 맨 위 영상 트랙에 놓는다(삽입 규칙대로 경계에 끼우고 뒤 클립을 민다). 영상 트랙이 하나도 없을 때만 새로 만든다.
    /// 오프닝 제목처럼 메인 트랙 앞에 넣거나, 사용자가 만든 위 트랙에 겹쳐 얹는다. 새 클립 ID.
    @discardableResult
    func addTitle(at time: CMTime) -> Clip.ID? {
        guard let clip = Clip.makeTitle(at: time) else { return nil }
        editCurrentSequence("타이틀 추가") { sequence in
            let trackID = sequence.tracks.first { $0.kind == .video }?.id ?? sequence.addTrack(kind: .video)
            sequence.place(clip, onTrack: trackID)
        }
        return clip.id
    }

    /// 타이틀의 글자·모양을 바꾼다(#76). 범위를 벗어난 값은 맞춘다. 타이틀이 아닌 클립은 바꾸지 않는다.
    func setTitle(_ title: TitleText, for clipID: Clip.ID) {
        var clamped = title
        clamped.clamp()
        editCurrentSequence("타이틀 편집") { sequence in
            sequence.updateClips([clipID]) { clip in
                if clip.isTitle {
                    clip.title = clamped
                }
            }
        }
    }

    /// 페이드 인·아웃 키프레임을 넣는다(#76, 기본 0.5초). 트랜스폼 키프레임이 이미 있으면 바꾸지 않는다.
    func addFade(to clipID: Clip.ID, duration: CMTime = CMTime(value: 1, timescale: 2)) {
        editCurrentSequence("페이드 인·아웃") { $0.updateClips([clipID]) { $0.addFade(duration: duration) } }
    }

    /// 녹음한 내레이션 파일을 가져와 `time`에 오디오 클립으로 놓는다(#10). 그 구간이 비어 있는 첫 오디오 트랙에 넣고,
    /// 없으면 오디오 트랙을 새로 만들어 기존 클립을 밀지 않는다. 가져오지 못하면 `nil`.
    @discardableResult
    func addNarration(from url: URL, at time: CMTime) async -> Clip.ID? {
        let report = await importMedia(from: [url])
        guard let asset = report.imported.first, let clip = asset.makeClip(at: time) else { return nil }
        editCurrentSequence("내레이션 배치") { sequence in
            let trackID = sequence.audioTrackID(freeDuring: clip.timelineRange) ?? sequence.addTrack(kind: .audio)
            sequence.place(clip, onTrack: trackID)
        }
        return clip.id
    }

    /// 저장소에 저장하고, 더 이상 필요 없는 백업본을 지운다.
    func save() throws {
        try repository.save(project)
        savedProject = project
        discardBackup()
    }

    /// 저장하지 않은 변경이 있고 마지막 백업 이후 또 바뀌었을 때만 백업본을 쓴다.
    func writeBackupIfNeeded() throws {
        guard BackupPolicy.shouldWriteBackup(current: project, saved: savedProject, lastBackedUp: lastBackedUpProject) else { return }
        try repository.writeBackup(of: project)
        lastBackedUpProject = project
    }

    /// 저장했거나 변경을 버릴 때 백업본을 지운다. 지우지 못해도 편집은 계속할 수 있어 기록만 남긴다.
    func discardBackup() {
        do {
            try repository.deleteBackup(for: project.id)
            lastBackedUpProject = nil
        } catch {
            Logger.project.error("백업본 삭제 실패: \(error.localizedDescription, privacy: .public)")
        }
    }

    #if DEBUG
        /// 디버그 메뉴 전용. 편집 기능이 생기기 전에 저장·복구 흐름과 화면을 확인하기 위해 프로젝트를 직접 바꾼다.
        func applyDebugChange(_ change: (inout Project) -> Void) {
            change(&project)
        }
    #endif

    // MARK: - Subtitles

    // MARK: - Masks

    /// 현재 시퀀스의 `time`에 기본 길이(3초) 마스크를 둔다.
    @discardableResult
    func addMask(at time: CMTime) -> Mask.ID {
        var maskID = UUID()
        editCurrentSequence("마스크 추가") { maskID = $0.addMask(at: time) }
        return maskID
    }

    /// 영역·모양·효과·세기를 바꾼다.
    func updateMask(_ mask: Mask) {
        editCurrentSequence("마스크 편집") { $0.updateMask(mask) }
    }

    func setMaskRange(_ maskID: Mask.ID, start: CMTime, end: CMTime) {
        editCurrentSequence("마스크 시간 조정") { $0.setMaskRange(maskID, start: start, end: end) }
    }

    func deleteMask(_ maskID: Mask.ID) {
        editCurrentSequence("마스크 삭제") { $0.removeMask(maskID) }
    }

    /// 현재 시퀀스의 `time`에 기본 길이(3초) 자막을 둔다.
    @discardableResult
    func addSubtitle(at time: CMTime) -> Subtitle.ID {
        var subtitleID = UUID()
        editCurrentSequence("자막 추가") { subtitleID = $0.addSubtitle(at: time) }
        return subtitleID
    }

    func updateSubtitle(_ subtitleID: Subtitle.ID, text: String, style: SubtitleStyle) {
        editCurrentSequence("자막 편집") { $0.updateSubtitle(subtitleID, text: text, style: style) }
    }

    /// 자막 위치를 화면 비율 좌표(0~1)로 바꾼다(#82). 미리보기 끌기·인스펙터 슬라이더·숫자 입력이 쓴다.
    func setSubtitlePosition(_ subtitleID: Subtitle.ID, centerX: Double, centerY: Double) {
        editCurrentSequence("자막 위치") { $0.setSubtitlePosition(subtitleID, centerX: centerX, centerY: centerY) }
    }

    /// 자막을 화면 비율만큼 옮긴다(방향키, #82). 실제로 보이는 자리(가장자리 여백에 맞춘 상자)에서 시작해,
    /// 위·아래 빠른 위치처럼 여백에 붙은 자막도 한 번 누르면 바로 움직인다.
    func nudgeSubtitle(_ subtitleID: Subtitle.ID, dx: Double, dy: Double, renderSize: CGSize) {
        guard let subtitle = currentSequence.subtitles.first(where: { $0.id == subtitleID }) else { return }
        let shown = SubtitleRenderer.frame(for: subtitle, renderSize: renderSize).map { CGPoint(x: $0.midX / renderSize.width, y: $0.midY / renderSize.height) }
        let start = shown ?? CGPoint(x: subtitle.style.centerX, y: subtitle.style.centerY)
        setSubtitlePosition(subtitleID, centerX: start.x + dx, centerY: start.y + dy)
    }

    func setSubtitleRange(_ subtitleID: Subtitle.ID, start: CMTime, end: CMTime) {
        editCurrentSequence("자막 시간 조정") { $0.setSubtitleRange(subtitleID, start: start, end: end) }
    }

    func deleteSubtitle(_ subtitleID: Subtitle.ID) {
        editCurrentSequence("자막 삭제") { $0.removeSubtitle(subtitleID) }
    }

    /// SRT 파일 내용을 읽어 현재 시퀀스에 더한다. 반환값은 더한 자막 개수다.
    @discardableResult
    func importSubtitles(fromSRT text: String) -> Int {
        let subtitles = SubtitleFile.parseSRT(text)
        guard !subtitles.isEmpty else { return 0 }
        editCurrentSequence("자막 가져오기") { $0.addSubtitles(subtitles) }
        return subtitles.count
    }

    /// 현재 시퀀스의 자막을 SRT 형식으로 만든다.
    var currentSubtitlesSRT: String {
        SubtitleFile.makeSRT(currentSequence.subtitles)
    }

    /// 현재 시퀀스의 `time`에 마커를 둔다. 이름이 비어 있으면 "마커 N".
    @discardableResult
    func addMarker(at time: CMTime, named name: String = "") -> Marker.ID {
        var markerID = UUID()
        editCurrentSequence("마커 추가") { markerID = $0.addMarker(at: time, named: name) }
        return markerID
    }

    func renameMarker(_ markerID: Marker.ID, to newName: String) {
        editCurrentSequence("마커 이름 변경") { $0.renameMarker(markerID, to: newName) }
    }

    func deleteMarker(_ markerID: Marker.ID) {
        editCurrentSequence("마커 삭제") { $0.removeMarker(markerID) }
    }

    /// 새 영상 트랙은 기존 영상 트랙 위(오버레이용), 새 오디오 트랙은 맨 아래에 만든다.
    @discardableResult
    func addTrack(kind: TrackKind) -> Track.ID {
        var trackID = UUID()
        editCurrentSequence("트랙 추가") { trackID = $0.addTrack(kind: kind) }
        return trackID
    }

    /// 비어 있는 트랙만 지운다.
    func deleteTrack(_ trackID: Track.ID) {
        editCurrentSequence("트랙 삭제") { $0.removeTrack(trackID) }
    }

    /// 클립을 다른 시각·트랙으로 옮긴다. 원래 자리를 메우고 새 자리 경계에 넣어 뒤 클립을 민다(순서 바꾸기).
    func moveClip(_ clipID: Clip.ID, toTrack trackID: Track.ID, at time: CMTime) {
        editCurrentSequence("클립 이동") { $0.moveClip(clipID, toTrack: trackID, at: time) }
    }

    /// 롤: 클립과 맞닿은 이웃 사이 경계를 옮긴다(`edge`가 `.end`면 뒤 클립과, `.start`면 앞 클립과). 전체 길이는 그대로다(#58).
    func rollClip(_ clipID: Clip.ID, edge: ClipEdge, by delta: CMTime) {
        editCurrentSequence("롤 트림") { $0.roll(clipID, edge: edge, by: delta, sourceDuration: sourceDuration(of:)) }
    }

    /// 슬립: 클립 위치·길이는 두고 원본에서 쓰는 구간만 옮긴다(#58).
    func slipClip(_ clipID: Clip.ID, by delta: CMTime) {
        editCurrentSequence("슬립 트림") { $0.slip(clipID, by: delta, sourceDuration: sourceDuration(of:)) }
    }

    /// 슬라이드: 클립을 옮기며 맞닿은 앞뒤 클립의 경계를 함께 바꾼다. 전체 길이는 그대로다(#58).
    func slideClip(_ clipID: Clip.ID, by delta: CMTime) {
        editCurrentSequence("슬라이드 트림") { $0.slide(clipID, by: delta, sourceDuration: sourceDuration(of:)) }
    }

    /// 재생 속도를 바꾼다(#58). 길이가 바뀐 만큼 뒤 클립이 따라온다.
    func setClipSpeed(_ speed: Double, for clipID: Clip.ID) {
        editCurrentSequence("재생 속도") { $0.setSpeed(speed, forClip: clipID) }
    }

    /// 원본 길이. 이미지는 길이 제한이 없어 `nil`.
    func sourceDuration(of assetID: MediaAsset.ID) -> CMTime? {
        asset(id: assetID)?.trimmableDuration
    }

    /// 클립의 한쪽 끝을 `delta`만큼 옮긴다(리플 트림 — 뒤 클립이 따라온다). 원본 범위를 넘지 않고 최소 한 프레임은 남는다.
    func trimClip(_ clipID: Clip.ID, edge: ClipEdge, by delta: CMTime) {
        guard let clip = currentSequence.clip(id: clipID) else { return }
        let range = clip.trimmedSourceRange(edge: edge, by: delta, sourceDuration: asset(id: clip.assetID)?.trimmableDuration)
        editCurrentSequence("트림") { $0.setSourceRange(range, forClip: clipID) }
    }

    /// 인스펙터에서 원본의 시작·끝 지점을 직접 입력한다. 원본 범위 안으로 맞춘다.
    func setClipSource(_ clipID: Clip.ID, start: CMTime, end: CMTime) {
        guard let clip = currentSequence.clip(id: clipID) else { return }
        let range = clip.clampedSourceRange(start: start, end: end, sourceDuration: asset(id: clip.assetID)?.trimmableDuration)
        editCurrentSequence("트림") { $0.setSourceRange(range, forClip: clipID) }
    }

    /// 클립의 위치·크기·불투명도·회전을 바꾼다. 배율·불투명도는 허용 범위로 맞춘다.
    /// 트랜스폼 키프레임이 있는 클립이면 `time`(재생 헤드, 타임라인 시각)의 키프레임을 두거나 고친다(#67). 없으면 고정 값을 바꾼다.
    func setTransform(_ transform: ClipTransform, for clipID: Clip.ID, at time: CMTime? = nil) {
        var clamped = transform
        clamped.clamp()
        editCurrentSequence("트랜스폼") { $0.updateClips([clipID]) { $0.setTransform(clamped, atTimeline: time) } }
    }

    /// 클립 음량(0~1)과 음소거. 결과물(미리보기·내보내기)에 반영된다. `volume`이 `nil`이면 음소거만 바꾼다.
    /// 음량 키프레임이 있는 클립이면 `time`의 키프레임을 두거나 고친다(#67). 음소거는 늘 클립 전체에 건다.
    func setClipAudio(volume: Double?, isMuted: Bool, for clipID: Clip.ID, at time: CMTime? = nil) {
        editCurrentSequence("클립 음량") { sequence in
            sequence.updateClips([clipID]) { clip in
                if let volume {
                    clip.setVolume(min(max(volume, 0), 1), atTimeline: time)
                }
                clip.isMuted = isMuted
            }
        }
    }

    /// `time`(재생 헤드)에 그 속성의 키프레임이 있으면 지우고 없으면 지금 보이는 값으로 둔다(#67). 실행 취소 한 번.
    func toggleKeyframe(_ property: AnimatedProperty, for clipID: Clip.ID, at time: CMTime) {
        editCurrentSequence("키프레임") { $0.updateClips([clipID]) { $0.toggleKeyframe(property, atTimeline: time) } }
    }

    /// `time`에 있는 키프레임의 보간(선형·감속)을 바꾼다(#67).
    func setKeyframeInterpolation(_ interpolation: KeyframeInterpolation, for property: AnimatedProperty, clipID: Clip.ID, at time: CMTime) {
        editCurrentSequence("키프레임 보간") { $0.updateClips([clipID]) { $0.setKeyframeInterpolation(interpolation, for: property, atTimeline: time) } }
    }

    /// 그 속성의 키프레임을 모두 지운다(#67). `time`에 보이던 값이 고정 값이 된다.
    func clearKeyframes(_ property: AnimatedProperty, for clipID: Clip.ID, at time: CMTime) {
        editCurrentSequence("키프레임 모두 지우기") { $0.updateClips([clipID]) { $0.clearKeyframes(property, atTimeline: time) } }
    }

    /// 앞 클립과의 영상 전환. `nil`이면 없앤다(#8).
    func setTransition(_ transition: ClipTransition?, forClip clipID: Clip.ID) {
        editCurrentSequence(transition == nil ? "전환 제거" : "전환") { $0.setTransition(transition, forClip: clipID) }
    }

    /// 기본 전환(디졸브 1초)을 넣는다(#64, ⇧⌘T). 고른 클립이 있으면 그중 앞 클립과 맞닿은 클립에, 없으면 재생 헤드에서 시작하는 클립에 넣는다.
    /// 실행 취소 한 번으로 되돌린다. 넣은 클립 수를 돌려준다(넣을 곳이 없으면 0).
    @discardableResult
    func addDefaultTransitions(selected clipIDs: Set<Clip.ID>, at playhead: CMTime) -> Int {
        let targets = currentSequence.defaultTransitionTargets(selected: clipIDs, playhead: playhead)
        editCurrentSequence("기본 전환") { sequence in
            for clipID in targets {
                sequence.setTransition(ClipTransition(kind: .dissolve, duration: ClipTransition.defaultDuration), forClip: clipID)
            }
        }
        return targets.count
    }

    /// 앞 클립과의 오디오 크로스페이드. `nil`이면 없앤다(#8).
    func setAudioCrossfade(_ duration: CMTime?, forClip clipID: Clip.ID) {
        editCurrentSequence(duration == nil ? "크로스페이드 제거" : "크로스페이드") { $0.setAudioCrossfade(duration, forClip: clipID) }
    }

    /// 트랙 전체 음량(0~1)과 음소거.
    func setTrackAudio(volume: Double, isMuted: Bool, for trackID: Track.ID) {
        let clampedVolume = min(max(volume, 0), 1)
        editCurrentSequence(isMuted ? "트랙 음소거" : "트랙 음량") { sequence in
            for index in sequence.tracks.indices where sequence.tracks[index].id == trackID {
                sequence.tracks[index].volume = clampedVolume
                sequence.tracks[index].isMuted = isMuted
            }
        }
    }

    /// `ripple`이면 지운 자리 뒤의 클립을 당겨 틈을 메운다(리플 삭제). 그룹(#100)에 속한 클립은 그룹 전체를 지운다.
    func deleteClips(_ clipIDs: Set<Clip.ID>, ripple: Bool) {
        editCurrentSequence(ripple ? "리플 삭제" : "클립 삭제") { $0.removeClips($0.expandedToGroups(clipIDs), ripple: ripple) }
    }

    /// 같은 트랙에서 맞닿은 클립들을 그룹으로 묶는다(#100, 병합). 묶을 수 없으면 바꾸지 않는다. 새 그룹 ID.
    @discardableResult
    func groupClips(_ clipIDs: Set<Clip.ID>) -> UUID? {
        var groupID: UUID?
        editCurrentSequence("병합") { groupID = $0.group(clipIDs) }
        return groupID
    }

    /// 고른 클립이 속한 그룹을 푼다(#100, 병합 해제). 클립은 그대로다.
    func ungroupClips(_ clipIDs: Set<Clip.ID>) {
        editCurrentSequence("병합 해제") { $0.ungroup(clipIDs) }
    }

    /// `time`에서 클립을 나눈다. 고른 클립이 비어 있으면 그 시각에 걸친 모든 클립을 나눈다.
    func splitClips(_ clipIDs: Set<Clip.ID>, at time: CMTime) {
        editCurrentSequence("자르기") { $0.split(at: time, clipIDs: clipIDs.isEmpty ? nil : clipIDs) }
    }

    /// 클립 별칭을 바꾼다(#78). 비우면 별칭을 떼 원본 이름을 보여준다. 원본 이름(`renameAsset`)과는 따로다.
    func renameClip(_ clipID: Clip.ID, to newName: String) {
        editCurrentSequence("클립 이름 변경") { $0.updateClips([clipID]) { $0.rename(to: newName) } }
    }

    /// 고른 클립 모두의 색상 레이블을 바꾼다(#78). `nil`이면 뗀다.
    func setClipColorLabel(_ colorLabel: ColorLabel?, for clipIDs: Set<Clip.ID>) {
        editCurrentSequence("클립 색상 레이블") { $0.updateClips(clipIDs) { $0.colorLabel = colorLabel } }
    }

    /// 고른 클립 모두에 같은 밝기·대비·채도를 넣는다(#61). 범위 밖 값은 범위 안으로 맞춘다.
    func setColorAdjustment(_ adjustment: ColorAdjustment, for clipIDs: Set<Clip.ID>) {
        var clamped = adjustment
        clamped.clamp()
        editCurrentSequence("색보정") { $0.updateClips(clipIDs) { $0.colorAdjustment = clamped } }
    }

    /// 고른 클립 모두의 필터 목록을 바꾼다(#68, 추가·삭제·순서·세기). 세기는 0~1로 맞춘다. 실행 취소 한 번.
    func setFilters(_ filters: [VideoFilter], for clipIDs: Set<Clip.ID>) {
        let clamped = filters.map { filter in
            var filter = filter
            filter.clamp()
            return filter
        }
        editCurrentSequence("필터") { $0.updateClips(clipIDs) { $0.filters = clamped } }
    }

    /// 고른 클립 모두의 크로마키를 바꾼다(#70). `nil`이면 끈다. 값은 범위로 맞춘다.
    func setChromaKey(_ chromaKey: ChromaKey?, for clipIDs: Set<Clip.ID>) {
        var clamped = chromaKey
        clamped?.clamp()
        editCurrentSequence(chromaKey == nil ? "크로마키 끄기" : "크로마키") { $0.updateClips(clipIDs) { $0.chromaKey = clamped } }
    }

    /// 클립 손떨림 보정을 켜고 끄거나 세기를 바꾼다(#71). `nil`이면 끈다. 분석은 화면이 따로 시작한다(`StabilizationAnalyzer`).
    func setStabilization(_ stabilization: ClipStabilization?, for clipID: Clip.ID) {
        var clamped = stabilization
        clamped?.clamp()
        editCurrentSequence(stabilization == nil ? "손떨림 보정 끄기" : "손떨림 보정") { $0.updateClips([clipID]) { $0.stabilization = clamped } }
    }

    /// 클립의 소리 이펙트를 바꾼다(#74, EQ·잔향·게이트·게인). 범위로 맞춘다.
    func setAudioEffects(_ effects: AudioEffects, for clipID: Clip.ID) {
        var clamped = effects
        clamped.clamp()
        editCurrentSequence("오디오 이펙트") { $0.updateClips([clipID]) { $0.audioEffects = clamped } }
    }

    /// 고른 클립 모두에 프리셋을 적용한다(#72). 클립마다 해당하는 부분만 들어간다(오디오 클립엔 오디오 이펙트만). 실행 취소 한 번.
    func applyEffectPreset(_ preset: EffectPreset, to clipIDs: Set<Clip.ID>) {
        let kinds = Dictionary(project.assets.map { ($0.id, $0.kind) }, uniquingKeysWith: { first, _ in first })
        editCurrentSequence("프리셋 적용") { sequence in
            sequence.updateClips(clipIDs) { clip in
                preset.apply(to: &clip, kind: clip.isTitle ? .image : kinds[clip.assetID])
            }
        }
    }

    /// 고른 클립을 클립보드에 담는다(#62). 프로젝트는 바꾸지 않는다. 고른 클립이 없으면 클립보드를 그대로 둔다.
    func copyClips(_ clipIDs: Set<Clip.ID>) {
        // 그룹(#100)은 통째로 복사한다.
        let copied = currentSequence.copiedClips(currentSequence.expandedToGroups(clipIDs))
        if !copied.isEmpty {
            clipboard = .clips(copied)
        }
    }

    func copySubtitle(_ subtitleID: Subtitle.ID) {
        if let subtitle = currentSequence.subtitles.first(where: { $0.id == subtitleID }) {
            clipboard = .subtitle(subtitle)
        }
    }

    func copyMask(_ maskID: Mask.ID) {
        if let mask = currentSequence.masks.first(where: { $0.id == maskID }) {
            clipboard = .mask(mask)
        }
    }

    /// 고른 클립을 클립보드에 담고 지운 뒤 자리를 메운다(리플 삭제).
    func cutClips(_ clipIDs: Set<Clip.ID>) {
        copyClips(clipIDs)
        editCurrentSequence("잘라내기") { $0.removeClips($0.expandedToGroups(clipIDs), ripple: true) }
    }

    /// 클립보드 내용을 현재 시퀀스의 `time`(재생 헤드)에 붙인다. 클립은 삽입 규칙대로 경계에 넣어 뒤 클립을 밀고,
    /// 자막·마스크는 그 시각에 같은 길이로 붙인다(다른 블록을 밀지 않는다). 지운 원본(#60)의 클립은 붙이지 않는다.
    /// 붙인 것이 없으면 `nil`.
    @discardableResult
    func pasteClips(at time: CMTime) -> PastedItems? {
        var pasted: PastedItems?
        switch clipboard {
        case let .clips(copied):
            // 타이틀(#76)은 원본 없이 글자만 있어 그대로 붙인다.
            let available = copied.filter { $0.clip.isTitle || asset(id: $0.clip.assetID) != nil }
            editCurrentSequence("붙여넣기") { sequence in
                let ids = sequence.paste(available, at: time)
                pasted = ids.isEmpty ? nil : .clips(ids)
            }
        case let .subtitle(subtitle):
            editCurrentSequence("붙여넣기") { pasted = .subtitle($0.paste(subtitle, at: time)) }
        case let .mask(mask):
            editCurrentSequence("붙여넣기") { pasted = .mask($0.paste(mask, at: time)) }
        case nil:
            break
        }
        return pasted
    }

    /// 고른 클립을 바로 뒤(고른 클립 중 가장 늦게 끝나는 시각)에 복제한다. 클립보드는 바꾸지 않는다. 반환값은 새 클립 ID.
    @discardableResult
    func duplicateClips(_ clipIDs: Set<Clip.ID>) -> Set<Clip.ID> {
        let expanded = currentSequence.expandedToGroups(clipIDs)
        let copied = currentSequence.copiedClips(expanded)
        guard let end = currentSequence.tracks.flatMap(\.clips).filter({ expanded.contains($0.id) }).map(\.timelineRange.end).max() else { return [] }
        var duplicatedIDs: Set<Clip.ID> = []
        editCurrentSequence("복제") { duplicatedIDs = $0.paste(copied, at: end) }
        return duplicatedIDs
    }

    @discardableResult
    func addFolder(named name: String, in parentID: MediaFolder.ID? = nil) -> MediaFolder.ID {
        var folderID = UUID()
        perform("새 폴더") { folderID = $0.addFolder(named: name, in: parentID) }
        return folderID
    }

    func renameFolder(_ folderID: MediaFolder.ID, to newName: String) {
        perform("폴더 이름 변경") { $0.renameFolder(folderID, to: newName) }
    }

    /// 안에 있던 원본은 "분류 안 됨"으로 돌아간다.
    func deleteFolder(_ folderID: MediaFolder.ID) {
        perform("폴더 삭제") { $0.deleteFolder(folderID) }
    }

    /// `folderID`가 `nil`이면 "분류 안 됨"으로 뺀다. `beforeAssetID`가 주어지면 그 원본 앞에 넣는다.
    /// 미디어 패널 복사·붙여넣기(#104). 원본들의 사본을 `folderID` 폴더(`nil`이면 맨 위)에 만든다(실행 취소 한 번).
    @discardableResult
    func duplicateAssets(_ assetIDs: [MediaAsset.ID], toFolder folderID: MediaFolder.ID?) -> [MediaAsset.ID] {
        var copiedIDs: [MediaAsset.ID] = []
        perform("원본 붙여넣기") { copiedIDs = $0.duplicateAssets(assetIDs, toFolder: folderID) }
        return copiedIDs
    }

    /// 고른 원본을 각자 있던 폴더에 복제한다(#116, ⌘D). 실행 취소 한 번. 사본 ID.
    @discardableResult
    func duplicateAssetsInPlace(_ assetIDs: [MediaAsset.ID]) -> [MediaAsset.ID] {
        var copiedIDs: [MediaAsset.ID] = []
        perform("원본 복제") { copiedIDs = $0.duplicateAssetsInPlace(assetIDs) }
        return copiedIDs
    }

    /// 고른 원본·폴더를 담은 새 폴더를 그 자리에 만든다(#110, ⌃⌘N). 실행 취소 한 번. 새 폴더 ID.
    @discardableResult
    func addFolder(containing assetIDs: [MediaAsset.ID], folderIDs: [MediaFolder.ID]) -> MediaFolder.ID? {
        var folderID: MediaFolder.ID?
        perform("선택 항목으로 새 폴더") { folderID = $0.addFolder(containing: assetIDs, folderIDs: folderIDs) }
        return folderID
    }

    /// 폴더를 다른 폴더 안(`nil`이면 맨 위)으로 옮긴다(#93). 자기 아래로는 옮기지 않아 편집이 남지 않는다.
    func moveFolder(_ folderID: MediaFolder.ID, into parentID: MediaFolder.ID?) {
        perform("폴더 이동") { $0.moveFolder(folderID, into: parentID) }
    }

    func moveAssets(_ assetIDs: [MediaAsset.ID], toFolder folderID: MediaFolder.ID?, before beforeAssetID: MediaAsset.ID? = nil) {
        perform("폴더로 이동") { $0.moveAssets(assetIDs, toFolder: folderID, before: beforeAssetID) }
    }

    /// 빈 시퀀스를 만들고 현재 시퀀스로 바꾼다. 이름이 비어 있으면 "시퀀스 N".
    @discardableResult
    func addSequence(named name: String) -> EditSequence.ID {
        var newSequenceID = currentSequenceID
        perform("새 시퀀스") { newSequenceID = $0.addSequence(named: name) }
        currentSequenceID = newSequenceID
        return newSequenceID
    }

    /// 프로젝트 이름을 바꾼다(#132). 다른 편집처럼 저장하지 않은 변경이 되고 ⌘S로 저장하며, 실행 취소할 수 있다.
    func renameProject(to newName: String) {
        perform("프로젝트 이름 변경") { $0.rename(to: newName) }
    }

    func renameSequence(_ sequenceID: EditSequence.ID, to newName: String) {
        perform("시퀀스 이름 변경") { $0.renameSequence(sequenceID, to: newName) }
    }

    /// 마지막 남은 시퀀스는 지우지 않는다. 현재 시퀀스를 지우면 첫 시퀀스로 바꾼다.
    func deleteSequence(_ sequenceID: EditSequence.ID) {
        perform("시퀀스 삭제") { $0.deleteSequence(sequenceID) }
        if sequenceID == currentSequenceID {
            currentSequenceID = project.sequences[0].id
        }
    }

    /// 타임라인에 보일 시퀀스를 바꾼다. 프로젝트 내용은 바뀌지 않는다.
    func switchToSequence(_ sequenceID: EditSequence.ID) {
        guard project.sequences.contains(where: { $0.id == sequenceID }) else { return }
        currentSequenceID = sequenceID
    }

    private func editCurrentSequence(_ actionName: String, _ change: (inout EditSequence) -> Void) {
        let sequenceID = currentSequence.id
        perform(actionName) { project in
            guard let index = project.sequences.firstIndex(where: { $0.id == sequenceID }) else { return }
            change(&project.sequences[index])
        }
    }

    private func updateAssets(_ assetIDs: Set<MediaAsset.ID>, actionName: String, _ change: (inout MediaAsset) -> Void) {
        perform(actionName) { project in
            for index in project.assets.indices where assetIDs.contains(project.assets[index].id) {
                change(&project.assets[index])
            }
        }
    }

    // MARK: - Undo

    /// 프로젝트를 바꾸고, 바뀌었으면 바꾸기 전 값으로 되돌리는 실행 취소를 남긴다.
    private func perform(_ actionName: String, _ change: (inout Project) -> Void) {
        let previous = project
        change(&project)
        if project != previous {
            registerUndo(restoring: previous, actionName: actionName)
        }
    }

    /// 실행 취소 중에 남긴 실행 취소는 실행 관리자가 다시 실행으로 쓴다.
    private func registerUndo(restoring previous: Project, actionName: String) {
        undoManager?.registerUndo(withTarget: self) { editor in
            let current = editor.project
            editor.project = previous
            editor.registerUndo(restoring: current, actionName: actionName)
        }
        undoManager?.setActionName(actionName)
    }
}
